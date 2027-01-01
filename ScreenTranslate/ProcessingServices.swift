import Foundation
import UIKit

/// Injectable boundaries keep the local route independent of cloud services and
/// let simulator tests exercise cancellation/failures without paid API calls.
@MainActor
struct ProcessingServices {
    var vision: (UIImage, AppLanguage) async throws -> [RecognizedBlock]
    var aiOCR: (UIImage, [RecognizedBlock], AIServiceConfiguration, String) async throws -> OCRResult
    var aiTranslation: ([RecognizedBlock], AppLanguage, AppLanguage, AIServiceConfiguration, String) async throws -> [UUID: String]
    /// Called while the image is still on its way: load what recognition needs.
    var prepare: () -> Void = {}
    /// Local-only judgement: does this on-device reading look unreliable
    /// enough for a cloud recognizer to be worth asking?
    var needsAssist: (UIImage, [RecognizedBlock]) async -> Bool = { _, _ in false }
    /// The live translator also reports the tokens it used.
    var aiTranslationMetered: (([RecognizedBlock], AppLanguage, AppLanguage, AIServiceConfiguration, String, UsageMeter, @escaping Arrival) async throws -> [UUID: String])? = nil
    /// One request that reads the picture and translates it, for a service
    /// that does both jobs. Takes the paragraphs the device read.
    var aiReadAndTranslate: ((UIImage, [RecognizedBlock], AppLanguage, AppLanguage, AIServiceConfiguration, String, UsageMeter, @escaping Arrival) async throws -> OCRResult)? = nil
    /// Called with every region that is finished while the rest of the answer
    /// is still on its way.
    typealias Arrival = @Sendable (UUID, String) -> Void

    private static func prompt(_ source: AppLanguage) -> String { source == .automatic ? "auto-detect" : source.name }
    private static func prompt(target: AppLanguage) -> String { target.name + " (" + target.rawValue + ")" }

    static var live: ProcessingServices {
        // Reuse the ephemeral connection pool for OCR, translation and retries;
        // keep cookies/cache disabled without repeating TLS setup per operation.
        let client = OpenAIClient()
        return ProcessingServices(
            vision: { try await ScreenReader.recognize(in: $0, source: $1) },
            aiOCR: { image, anchors, configuration, key in
                async let encoded = screenshotJPEG(image)
                async let evidence = PageEvidence.measure(image, blocks: anchors)
                let (data, page) = try await (encoded, evidence)
                let meter = UsageMeter()
                var result = try await client.recognize(imageData: data, anchors: anchors + page.unread, configuration: configuration, apiKey: key, locator: page.locator, meter: meter)
                result.usage = meter.usage
                // Text only the model found joins its bubble and keeps its
                // lettering colour, exactly like locally recognized lines.
                result.blocks = await page.finishing(OCRReconciler.separatingRuby(result.blocks))
                return result
            },
            aiTranslation: { blocks, source, target, configuration, key in
                try await client.translate(blocks, source: prompt(source), target: prompt(target: target), configuration: configuration, apiKey: key)
            },
            prepare: {
                // Most pictures are screenshots of this device.
                let ratio: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 1.36 : 2.1
                Task.detached(priority: .userInitiated) { await TextLineReader.prepare(ratio: ratio) }
            },
            needsAssist: { image, blocks in
                // The cheap evidence (nothing read, hesitant or misread lines)
                // needs no pixels; unread bubble text needs the bubbles.
                if OCRAssist.isNeeded(blocks: blocks, bubbles: [], imageSize: .zero) { return true }
                guard let upright = try? ScreenshotInput.bounded(image).cgImage else { return false }
                let needed = await Task.detached(priority: .userInitiated) { () -> Bool in
                    guard let raster = VisionTextRecognizer.grayscaleImage(upright, maximum: 2048) else { return false }
                    let bubbles = BubbleDetector.bubbles(grayscale: raster.bytes, width: raster.width, height: raster.height)
                        .filter { !$0.isDialogue || !VisionTextRecognizer.isSkinToned(upright, region: $0.bounds) }
                    let size = CGSize(width: upright.width, height: upright.height)
                    guard OCRAssist.isNeeded(blocks: blocks, bubbles: bubbles, imageSize: size) else { return false }
                    // Unread ink is mostly drawing: it has to look like
                    // writing to the line finder too.
                    guard let found = try? await TextLineReader.shared().find(in: upright) else { return true }
                    return OCRAssist.isNeeded(blocks: blocks, bubbles: bubbles, imageSize: size, writing: found.writing(on: upright))
                }.value
                if ProcessingMemory.isExtension { await TextLineReader.release() }
                return needed
            },
            aiTranslationMetered: { blocks, source, target, configuration, key, meter, arrived in
                try await client.translate(blocks, source: prompt(source), target: prompt(target: target), configuration: configuration, apiKey: key, meter: meter, arrived: arrived)
            },
            aiReadAndTranslate: { image, paragraphs, source, target, configuration, key, meter, arrived in
                async let encoded = screenshotJPEG(image)
                async let evidence = PageEvidence.measure(image, blocks: paragraphs)
                let (data, page) = try await (encoded, evidence)
                var result = try await client.readAndTranslate(imageData: data, regions: paragraphs, unread: page.unread, source: prompt(source), target: prompt(target: target),
                    configuration: configuration, apiKey: key, locator: page.locator, meter: meter, arrived: arrived)
                // The device's paragraphs are finished already; only text the
                // model added still needs its bubble and lettering colour.
                let known = Set(paragraphs.map(\.id))
                let added = result.blocks.filter { !known.contains($0.id) }
                if !added.isEmpty { result.blocks = result.blocks.filter { known.contains($0.id) } + (await page.finishing(added)) }
                return result
            }
        )
    }

    @concurrent private nonisolated static func screenshotJPEG(_ image: UIImage) async throws -> Data {
        try autoreleasepool {
        let maxDimension: CGFloat = 2_048
        guard image.size.width > 0, image.size.height > 0 else { throw ScreenReadingError.invalidImage }
        let factor = min(1, maxDimension / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * factor, height: image.size.height * factor)
        let format = UIGraphicsImageRendererFormat()
        format.preferredRange = .standard
        format.scale = 1
        format.opaque = true
        let normalized = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let data = normalized.jpegData(compressionQuality: 0.88) else { throw ScreenReadingError.invalidImage }
        return data
        }
    }
}

/// What the page itself shows, measured on a small grayscale copy: where ink
/// is, which areas are speech bubbles, and which of those hold writing the
/// device could not read.
private nonisolated struct PageEvidence: Sendable {
    /// Lets text found only by the model (often handwriting) be placed where
    /// local pixels show ink.
    var locator: InkLocator?
    /// Bubble text the on-device recognizer could not read, sent as empty
    /// regions: the model reads it, the position is local.
    var unread: [RecognizedBlock] = []
    private var bubbles: [SpeechBubble] = []
    private let page: CGImage?

    @concurrent static func measure(_ image: UIImage, blocks: [RecognizedBlock]) async -> PageEvidence {
        PageEvidence(page: (try? ScreenshotInput.bounded(image))?.cgImage, blocks: blocks)
    }

    private init(page: CGImage?, blocks: [RecognizedBlock]) {
        self.page = page
        guard let page, let raster = VisionTextRecognizer.grayscaleImage(page, maximum: 2048) else { return }
        locator = InkLocator(pixels: raster.bytes, width: raster.width, height: raster.height)
        bubbles = BubbleDetector.bubbles(grayscale: raster.bytes, width: raster.width, height: raster.height)
        // Enclosed skin (a face, a hand) is not a bubble to read.
        let paper = bubbles.filter { !$0.isDialogue || !VisionTextRecognizer.isSkinToned(page, region: $0.bounds) }
        unread = BubbleText.unreadAnchors(bubbles: paper, blocks: blocks, imageSize: CGSize(width: page.width, height: page.height))
    }

    @concurrent func finishing(_ blocks: [RecognizedBlock]) async -> [RecognizedBlock] {
        guard let page else { return OCRNoise.suppress(blocks) }
        let placed = BubbleText.assignContainers(blocks, bubbles: bubbles, imageSize: CGSize(width: page.width, height: page.height))
        return VisionTextRecognizer.annotatingInk(page, blocks: OCRNoise.suppress(placed))
    }
}
