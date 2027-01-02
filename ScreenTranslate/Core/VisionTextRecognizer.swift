#if canImport(Vision) && canImport(CoreGraphics)
import Foundation
import CoreGraphics
import CoreML
@preconcurrency import Vision

/// The same local recognizer runs in the app, Share extension and native macOS
/// regression tests. Callers normalize image orientation before this boundary.
nonisolated enum VisionTextRecognizer {
    private static let workGate = SerialWorkGate()

    static func recognize(_ cgImage: CGImage, language: String?, memoryLimited: Bool = false, underPressure: Bool = false,
                          resourcePolicy: (@Sendable () async -> OCRResourcePolicy)? = nil,
                          checkpoint: (@Sendable (String) async -> Void)? = nil) async throws -> [RecognizedBlock] {
        try await workGate.run {
            // Recheck after queued work drains; a snapshot taken before waiting
            // would miss pressure left by the preceding screenshot.
            let policy = await resourcePolicy?() ?? OCRResourcePolicy(memoryLimited: memoryLimited, recentWarning: underPressure)
            return try await recognizeSerial(cgImage, language: language, policy: policy, resourcePolicy: resourcePolicy, checkpoint: checkpoint)
        }
    }

    private static func recognizeSerial(_ image: CGImage, language: String?, policy: OCRResourcePolicy,
                                        resourcePolicy: (@Sendable () async -> OCRResourcePolicy)?,
                                        checkpoint: (@Sendable (String) async -> Void)?) async throws -> [RecognizedBlock] {
        try Task.checkCancellation()
        // Japanese and Chinese lettering has a reader of its own. A page that
        // is mostly vertical (a comic) needs nothing else.
        var lines: [RecognizedBlock] = []
        var screen: (reader: TextLineReader, found: TextLineReader.Findings)?
        let usesLineReader = language == nil || language == "ja" || language?.hasPrefix("zh") == true
        if usesLineReader {
            await checkpoint?("lines_begin")
            do {
                let reader = try await TextLineReader.shared()
                let found = try await reader.find(in: image)
                await checkpoint?("lines_found")
                if found.isVertical {
                    lines = OCRReconciler.merge(try await reader.read(found, in: image, parallel: policy.prefersCPU ? 2 : 3, closer: true))
                    await checkpoint?("lines_end")
                    if isSure(lines) {
                        // A doubtful single character is speech inside a bubble
                        // ("あ") and a piece of the drawing anywhere else.
                        return finished(lines, image: image, language: language)
                            .filter { $0.container != nil || $0.confidence >= 0.5 || !TextLineDecoding.isSingle($0.original) }
                    }
                } else {
                    screen = (reader, found)
                }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                await checkpoint?("lines_failed")
            }
        }
        var blocks = try await readTiles(image, language: language, policy: policy, resourcePolicy: resourcePolicy, checkpoint: checkpoint)
        try Task.checkCancellation()
        // The system reads rows well. On a screen the line reader only adds
        // the columns and the rows that were left out.
        if let screen {
            let missing = screen.found.leftOut(of: blocks.map(\.boundingBox), in: image)
            if !missing.isEmpty {
                lines = OCRReconciler.merge((try? await screen.reader.read(missing, in: image, parallel: policy.prefersCPU ? 2 : 3)) ?? [])
                try Task.checkCancellation()
                await checkpoint?("lines_end")
            }
        }
        let columns = lines.filter { $0.flow == .vertical && $0.confidence >= 0.8 }
        if !columns.isEmpty {
            blocks.removeAll { block in columns.contains { covers($0.boundingBox, block.boundingBox) } }
            blocks += columns.filter { column in !blocks.contains { covers($0.boundingBox, column.boundingBox) } }
        }
        let rows = lines.filter { line in
            line.confidence >= 0.8 && line.original.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count >= 2 && !columns.contains { $0.id == line.id }
        }
        blocks = OCRReconciler.supplement(blocks, with: rows)
        if !usesLineReader || blocks.isEmpty {
            await checkpoint?("independent_read_begin")
            let current = await resourcePolicy?() ?? policy
            let working = boundedWorkingImage(image, maximum: current.memoryLimited ? min(1600, current.tileDimension) : 2048) ?? image
            let cpuOnly = policy.prefersCPU || current.prefersCPU
            if let additional = try? await readText(working, language: language, preferCPU: cpuOnly) { blocks = OCRReconciler.supplement(blocks, with: additional) }
            try Task.checkCancellation()
            await checkpoint?("independent_read_end")
        }
        guard !blocks.isEmpty else { throw ScreenReadingError.noText }
        return finished(OCRReconciler.merge(blocks), image: image, language: language)
    }

    /// Enough was read, and little of it is a guess.
    private static func isSure(_ lines: [RecognizedBlock]) -> Bool {
        let total = lines.reduce(0) { $0 + $1.original.count }
        let guessed = lines.filter { $0.confidence < 0.5 }.reduce(0) { $0 + $1.original.count }
        return total >= 4 && guessed * 5 < total
    }

    private static func covers(_ a: CGRect, _ b: CGRect) -> Bool {
        let common = a.intersection(b)
        return !common.isNull && common.width * common.height >= b.width * b.height * 0.5
    }

    /// Group the lines of each speech bubble, set ruby and noise aside, and
    /// note the lettering colours.
    private static func finished(_ blocks: [RecognizedBlock], image: CGImage, language: String?) -> [RecognizedBlock] {
        var result = OCRReconciler.droppingContainedFragments(OCRReconciler.separatingRuby(blocks))
        // Thin outlines and small lettering need more pixels than the line
        // finder: a phone screenshot is kept near full size.
        if language == nil || language == "ja" || language?.hasPrefix("zh") == true, let raster = grayscaleImage(image, maximum: 2048) {
            let bubbles = BubbleDetector.bubbles(grayscale: raster.bytes, width: raster.width, height: raster.height)
            result = BubbleText.assignContainers(result, bubbles: bubbles, imageSize: CGSize(width: image.width, height: image.height))
        }
        return annotatingInk(image, blocks: OCRNoise.suppress(result))
    }

    /// The system's document reader, on tiles at full resolution so that small
    /// print survives.
    private static func readTiles(_ image: CGImage, language: String?, policy: OCRResourcePolicy,
                                  resourcePolicy: (@Sendable () async -> OCRResourcePolicy)?,
                                  checkpoint: (@Sendable (String) async -> Void)?) async throws -> [RecognizedBlock] {
        let size = CGSize(width: image.width, height: image.height)
        var blocks: [RecognizedBlock] = [], completed: [CGRect] = []
        var regions = policy.regions(for: size), dimension = policy.tileDimension, index = 0
        while !regions.isEmpty {
            try Task.checkCancellation()
            // Pressure can arrive during the first request. Do not keep
            // scheduling all subsequent requests at the earlier, larger size.
            let current = await resourcePolicy?() ?? policy
            if current.memoryLimited && current.tileDimension < dimension {
                regions = current.regions(for: size).filter { candidate in !completed.contains { $0.contains(candidate) } }
                dimension = current.tileDimension
                await checkpoint?("document_windows_reduced")
            }
            guard !regions.isEmpty else { break }
            let region = regions.removeFirst()
            // Re-evaluate the compute device per tile: headroom can shrink
            // after the first accelerated request, never the other way round.
            let preferCPU = policy.prefersCPU || current.prefersCPU
            await checkpoint?(preferCPU ? "document_cpu_\(index + 1)_begin" : "document_\(index + 1)_begin")
            do {
                // The scoped helper releases each crop and all document
                // observations before the next tile is allocated.
                blocks = OCRReconciler.merge(blocks + (try await readDocumentRegion(image, region: region, language: language, preferCPU: preferCPU)))
                completed.append(region)
            } catch { try Task.checkCancellation() }
            await checkpoint?("document_\(index + 1)_end")
            index += 1
        }
        return blocks
    }

    private static func readDocumentRegion(_ image: CGImage, region: CGRect, language: String?, preferCPU: Bool) async throws -> [RecognizedBlock] {
        let pixel = CGRect(x: region.minX * CGFloat(image.width), y: (1 - region.maxY) * CGFloat(image.height),
                           width: region.width * CGFloat(image.width), height: region.height * CGFloat(image.height))
            .integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let crop = image.cropping(to: pixel) else { return [] }
        let actual = CGRect(x: pixel.minX / CGFloat(image.width), y: 1 - pixel.maxY / CGFloat(image.height),
                            width: pixel.width / CGFloat(image.width), height: pixel.height / CGFloat(image.height))
        return try await readDocument(crop, language: language, preferCPU: preferCPU).map { block in
            func box(_ local: CGRect) -> CGRect {
                CGRect(x: actual.minX + local.minX * actual.width, y: actual.minY + local.minY * actual.height,
                       width: local.width * actual.width, height: local.height * actual.height)
            }
            return RecognizedBlock(id: block.id, original: block.original, translation: block.translation,
                boundingBox: box(block.boundingBox), confidence: block.confidence, placement: block.placement,
                sourceLineHeight: block.originalLineHeight * actual.height, flow: block.flow,
                sourceColumnWidth: block.sourceColumnWidth.map { $0 * actual.width }, sourceGlyphBoxes: block.sourceGlyphBoxes?.map(box))
        }
    }

    private static func boundedWorkingImage(_ image: CGImage, maximum: Int) -> CGImage? {
        guard max(image.width, image.height) > maximum else { return image }
        return autoreleasepool {
            let factor = Double(maximum) / Double(max(image.width, image.height))
            let width = max(1, Int(Double(image.width) * factor)), height = max(1, Int(Double(image.height) * factor))
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage()
        }
    }

    /// Record the colours each region's text is set in. Speaker colours keep
    /// lines apart when grouping, and the translation is drawn in them.
    nonisolated static func annotatingInk(_ image: CGImage, blocks: [RecognizedBlock]) -> [RecognizedBlock] {
        let W = CGFloat(image.width), H = CGFloat(image.height)
        func pixels(_ box: CGRect) -> CGRect { CGRect(x: box.minX * W, y: (1 - box.maxY) * H, width: box.width * W, height: box.height * H) }
        return blocks.map { block in
            guard block.placement == .overlay else { return block }
            var result = block
            // Punctuation, symbols or numbers alone ("…", "!", "13:21") need
            // no overlay; keep them for Full Text instead of painting them.
            if OCRNoise.isLetterless(block.original) {
                result.placement = .textOnly
                return result
            }
            guard block.lettering == nil else { return result }
            // Judge the region itself at (up to) source resolution, with its
            // surroundings: thin strokes wash out in a downscaled page copy.
            let glyph = block.flow == .vertical ? block.originalColumnWidth * W : block.originalLineHeight * H
            let area = pixels(block.boundingBox).insetBy(dx: -glyph * 0.7 - 2, dy: -glyph * 0.7 - 2).integral.intersection(CGRect(x: 0, y: 0, width: W, height: H))
            result.lettering = autoreleasepool { () -> Lettering? in
                guard !area.isEmpty, let crop = image.cropping(to: area) else { return nil }
                let factor = min(1, (390_000 / Double(crop.width * crop.height)).squareRoot())
                let width = max(1, Int(Double(crop.width) * factor)), height = max(1, Int(Double(crop.height) * factor))
                var bytes = [UInt8](repeating: 255, count: width * height * 4)
                let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
                    guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                    context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
                    return true
                }
                guard drawn else { return nil }
                let sx = Double(width) / area.width, sy = Double(height) / area.height
                func local(_ box: CGRect) -> CGRect {
                    let r = pixels(box)
                    return CGRect(x: (r.minX - area.minX) * sx, y: (r.minY - area.minY) * sy, width: r.width * sx, height: r.height * sy)
                }
                let others = blocks.filter { $0.id != block.id && $0.placement == .overlay }.map { local($0.boundingBox) }
                return LetteringAnalysis(pixels: bytes, width: width, height: height, glyphs: (block.sourceGlyphBoxes ?? [block.boundingBox]).map(local),
                                         glyphSize: glyph * min(sx, sy), neighbors: others)?.lettering
            }
            return result
        }
    }

    /// Whether the light interior of a region (Vision-normalized) is skin
    /// rather than paper, judged on a small RGBA copy of that region.
    nonisolated static func isSkinToned(_ image: CGImage, region: CGRect) -> Bool {
        let W = CGFloat(image.width), H = CGFloat(image.height)
        let pixel = CGRect(x: region.minX * W, y: (1 - region.maxY) * H, width: region.width * W, height: region.height * H)
        let area = pixel.integral.intersection(CGRect(x: 0, y: 0, width: W, height: H))
        return autoreleasepool { () -> Bool in
            guard area.width >= 4, area.height >= 4, let crop = image.cropping(to: area) else { return false }
            let factor = min(1, 96 / Double(max(crop.width, crop.height)))
            let width = max(1, Int(Double(crop.width) * factor)), height = max(1, Int(Double(crop.height) * factor))
            var pixels = [UInt8](repeating: 255, count: width * height * 4)
            let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return false }
            return BackgroundSampling.isSkinTone(pixels: pixels, width: width, height: height, region: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
    }

    static func readDocument(_ image: CGImage, language: String?, preferCPU: Bool = false) async throws -> [RecognizedBlock] {
        var request = RecognizeDocumentsRequest()
        if preferCPU {
            for (stage, devices) in request.supportedComputeStageDevices {
                if let cpu = devices.first(where: { if case .cpu = $0 { return true }; return false }) {
                    request.setComputeDevice(cpu, for: stage)
                }
            }
        }
        request.barcodeDetectionOptions.enabled = false
        request.textRecognitionOptions.maximumCandidateCount = 1
        request.textRecognitionOptions.minimumTextHeightFraction = 0.0025
        request.textRecognitionOptions.useLanguageCorrection = true
        request.textRecognitionOptions.automaticallyDetectLanguage = language == nil
        let languages = candidates(language, supported: request.supportedRecognitionLanguages)
        if !languages.isEmpty { request.textRecognitionOptions.recognitionLanguages = languages }
        let observations = try await request.perform(on: image)
        try Task.checkCancellation()
        // Bounding-box bridging creates temporary framework objects per glyph.
        // Drain them for each tile instead of retaining them across the page.
        return autoreleasepool { observations.flatMap { observation in
            observation.document.text.lines.compactMap { line -> RecognizedBlock? in
                guard let candidate = line.topCandidates(1).first,
                      !candidate.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                let box = line.boundingRegion.boundingBox.cgRect
                let vertical = line.textDirection == .topToBottom || (VerticalTextLayout.supports(candidate.string)
                    && box.height * CGFloat(image.height) > box.width * CGFloat(image.width) * 2.2 && candidate.string.count >= 3)
                return block(candidate, box: box, vertical: vertical)
            }
        } }
    }

    /// The system's line reader: a second opinion for languages the line
    /// models do not know, and the last resort for a page nothing else read.
    static func readText(_ image: CGImage, language: String?, preferCPU: Bool = false) async throws -> [RecognizedBlock] {
        var request = RecognizeTextRequest()
        if preferCPU || alwaysOnCPU {
            for (stage, devices) in request.supportedComputeStageDevices {
                if let cpu = devices.first(where: { if case .cpu = $0 { return true }; return false }) { request.setComputeDevice(cpu, for: stage) }
            }
        }
        request.recognitionLevel = .accurate
        request.minimumTextHeightFraction = 0.0025 // Vision's 1/32 default drops small print.
        request.usesLanguageCorrection = false
        request.automaticallyDetectsLanguage = language == nil
        let languages = candidates(language, supported: request.supportedRecognitionLanguages)
        if !languages.isEmpty { request.recognitionLanguages = languages }
        return try await request.perform(on: image).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first,
                  !candidate.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let box = observation.boundingBox.cgRect
            let vertical = VerticalTextLayout.supports(candidate.string) && candidate.string.count >= 2
                && box.height * CGFloat(image.height) > box.width * CGFloat(image.width) * 1.8
            return block(candidate, box: box, vertical: vertical)
        }
    }

    /// Automatic detection still needs a multilingual candidate list; the
    /// framework's initial languages can otherwise favor English.
    private static func candidates(_ language: String?, supported: [Locale.Language]) -> [Locale.Language] {
        let desired = language.map { [$0] } ?? (Locale.preferredLanguages + ["ja", "zh-Hans", "zh-Hant", "en", "ko", "es", "fr", "de", "it", "pt", "ru", "ar"])
        var languages: [Locale.Language] = []
        for code in desired {
            if let match = supported.first(where: { $0.minimalIdentifier == Locale.Language(identifier: code).minimalIdentifier }),
               !languages.contains(match) { languages.append(match) }
        }
        return languages
    }

    /// Glyph boxes are guidance. Background restoration still segments the
    /// actual ink within them instead of erasing the rectangles.
    private static func block(_ candidate: RecognizedText, box: CGRect, vertical: Bool) -> RecognizedBlock {
        let glyphs = candidate.string.indices.prefix(256).compactMap { index -> CGRect? in
            guard !candidate.string[index].isWhitespace else { return nil }
            return candidate.boundingBox(for: index..<candidate.string.index(after: index))?.boundingBox.cgRect
        }
        let widths = glyphs.map(\.width).filter { $0 > 0 }.sorted()
        let heights = glyphs.map(\.height).filter { $0 > 0 }.sorted()
        let width = widths.isEmpty ? box.width : widths[widths.count / 2]
        let height = heights.isEmpty ? box.height : heights[heights.count / 2]
        return RecognizedBlock(id: UUID(), original: candidate.string, translation: candidate.string,
            boundingBox: box, confidence: candidate.confidence, sourceLineHeight: vertical ? height : box.height,
            flow: vertical ? .vertical : .horizontal, sourceColumnWidth: vertical ? width : nil,
            sourceGlyphBoxes: glyphs.isEmpty ? nil : glyphs)
    }

    /// Simulators and the Mac test runs have no dependable GPU for Vision.
    private nonisolated static var alwaysOnCPU: Bool {
        #if targetEnvironment(simulator) || os(macOS)
        true
        #else
        false
        #endif
    }

    static func grayscaleImage(_ image: CGImage, maximum: Double = 1600) -> (bytes: [UInt8], width: Int, height: Int)? {
        let factor = min(1, maximum / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * factor)), height = max(1, Int(Double(image.height) * factor))
        var bytes = [UInt8](repeating: 255, count: width * height)
        let rendered = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return rendered ? (bytes, width, height) : nil
    }
}

#endif
