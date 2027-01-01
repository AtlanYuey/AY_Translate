#if canImport(CoreML) && canImport(CoreGraphics)
import CoreGraphics
@preconcurrency import CoreML
import Foundation

/// Finds and reads lines of Japanese and Chinese lettering with two small
/// models that are part of the app (PP-OCRv6_manga, see NOTICE and
/// tools/convert-text-models.py). On comic pages they read more exactly than
/// the system's recognizer, in a fraction of the time.
nonisolated final class TextLineReader: Sendable {
    private let detector: Library
    private let recognizer: Library
    private let vocabulary: [String]

    private static let detectorSizes: [(height: Int, width: Int)] = [(960, 704), (704, 960), (960, 960), (1216, 576), (576, 1216)]
    private static let lineHeight = 48, lineWidths = [320, 640, 1280]

    private init(detector: Library, recognizer: Library, vocabulary: [String]) {
        self.detector = detector; self.recognizer = recognizer; self.vocabulary = vocabulary
    }

    // MARK: Loading

    /// One reader per process, loaded on first use.
    private actor Store {
        private var task: Task<TextLineReader, Error>?
        func reader() async throws -> TextLineReader {
            let running = task ?? Task.detached(priority: .userInitiated) { try await TextLineReader.load() }
            task = running
            do { return try await running.value } catch { task = nil; throw error }
        }
        func release() { task = nil }
    }
    private static let store = Store()
    static func shared() async throws -> TextLineReader { try await store.reader() }
    static func release() async { await store.release() }

    /// Load what a picture of these proportions (height by width) will need,
    /// and the size nearly every line of a comic fits in.
    static func prepare(ratio: CGFloat) async {
        guard let reader = try? await shared() else { return }
        _ = try? await reader.detector.function(name(detectorSize(ratio)))
        await reader.load([lineWidths[0]])
    }

    private func load(_ widths: Set<Int>) async {
        await withTaskGroup(of: Void.self) { group in
            for width in widths { group.addTask { _ = try? await self.recognizer.function("w\(width)") } }
        }
    }

    private static func lineWidth(_ crop: CGRect) -> (wanted: Int, width: Int) {
        let wanted = max(16, Int((CGFloat(lineHeight) * max(crop.width, crop.height) / max(1, min(crop.width, crop.height))).rounded()))
        return (wanted, lineWidths.first { $0 >= wanted } ?? lineWidths[lineWidths.count - 1])
    }

    private static func detectorSize(_ ratio: CGFloat) -> (height: Int, width: Int) {
        func distance(_ size: (height: Int, width: Int)) -> Double { abs(log(Double(size.height) / Double(size.width) / ratio)) }
        return detectorSizes.min { distance($0) < distance($1) } ?? (960, 960)
    }
    private static func name(_ size: (height: Int, width: Int)) -> String { "h\(size.height)w\(size.width)" }

    private static func load() async throws -> TextLineReader {
        guard let file = resource("TextLineVocabulary", "txt") else { throw CocoaError(.fileNoSuchFile) }
        async let detector = compiled("TextLineDetector")
        async let recognizer = compiled("TextLineRecognizer")
        return try await TextLineReader(detector: Library(detector), recognizer: Library(recognizer),
                                        vocabulary: TextLineDecoding.vocabulary(Data(contentsOf: file)))
    }

    private static func compiled(_ name: String) async throws -> URL {
        if let compiled = resource(name, "mlmodelc") { return compiled }
        // The Swift package used for tests carries the models as they are.
        guard let source = resource(name, "mlpackage") else { throw CocoaError(.fileNoSuchFile) }
        return try await MLModel.compileModel(at: source)
    }

    /// The asynchronous predictions may run side by side, although the class
    /// itself is not marked as safe to share.
    private struct Model: @unchecked Sendable { let core: MLModel }

    /// One model file. Every input size is a function with a fixed shape,
    /// loaded when it is first needed: with flexible shapes Core ML stops the
    /// process (see tools/convert-text-models.py).
    private actor Library {
        private let file: URL
        private var functions: [String: Task<Model, Error>] = [:]
        init(_ file: URL) { self.file = file }

        func function(_ name: String) async throws -> Model {
            let file = file
            let task = functions[name] ?? Task.detached(priority: .userInitiated) {
                let configuration = MLModelConfiguration()
                // Small enough for the processor cores. The Neural Engine would
                // first spend seconds on preparing every input size after an
                // installation, and both it and the graphics cores cost the
                // Share extension memory.
                configuration.computeUnits = .cpuOnly
                configuration.functionName = name
                return Model(core: try await MLModel.load(contentsOf: file, configuration: configuration))
            }
            functions[name] = task
            do { return try await task.value } catch { functions[name] = nil; throw error }
        }
    }

    private static func resource(_ name: String, _ type: String) -> URL? {
        #if SWIFT_PACKAGE
        return Bundle.module.url(forResource: name, withExtension: type, subdirectory: "TextReader")
        #else
        // Only the app carries the models; its Share extension reads them there.
        let main = Bundle.main
        let app = main.bundleURL.pathExtension == "appex"
            ? Bundle(url: main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()) ?? main : main
        return app.url(forResource: name, withExtension: type)
        #endif
    }

    // MARK: Reading

    /// Lines found on a page, before they are read.
    struct Findings: Sendable {
        /// In page pixels, origin at the top left.
        fileprivate let lines: [(crop: CGRect, lettering: CGRect)]
        /// Most of the lettering runs from top to bottom.
        let isVertical: Bool
        /// The lettering in normalized page coordinates, origin at the
        /// bottom left like every recognized block.
        func writing(on image: CGImage) -> [CGRect] {
            let w = CGFloat(image.width), h = CGFloat(image.height)
            return lines.map { CGRect(x: $0.crop.minX / w, y: 1 - $0.crop.maxY / h, width: $0.crop.width / w, height: $0.crop.height / h) }
        }
        var isEmpty: Bool { lines.isEmpty }
        /// What the system's reader, which found `blocks`, leaves to this one:
        /// columns, and lettering that it did not see.
        func leftOut(of blocks: [CGRect], in image: CGImage) -> Findings {
            let w = CGFloat(image.width), h = CGFloat(image.height)
            let seen = blocks.map { CGRect(x: $0.minX * w, y: (1 - $0.maxY) * h, width: $0.width * w, height: $0.height * h) }
            return Findings(lines: lines.filter { line in
                let area = line.lettering
                let common = seen.reduce(0) { sum, block in
                    let part = block.intersection(area)
                    return part.isNull ? sum : sum + part.width * part.height
                }
                return area.height > area.width * 1.5 || common < area.width * area.height * 0.5
            }, isVertical: isVertical)
        }
    }

    func find(in image: CGImage) async throws -> Findings {
        let page = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var lines: [(crop: CGRect, lettering: CGRect)] = []
        for window in TextLineDecoding.windows(width: image.width, height: image.height) {
            try Task.checkCancellation()
            let size = Self.detectorSize(window.height / window.width)
            guard let input = Self.input(width: size.width, height: size.height, mean: (0.485, 0.456, 0.406), deviation: (0.229, 0.224, 0.225), draw: { context in
                      guard let part = image.cropping(to: window) else { return }
                      context.draw(part, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
                  }) else { continue }
            let output = try await detector.function(Self.name(size)).core.prediction(from: input)
            guard let map = output.featureValue(for: "map")?.multiArrayValue else { continue }
            let sx = window.width / CGFloat(size.width), sy = window.height / CGFloat(size.height)
            func placed(_ r: CGRect) -> CGRect {
                CGRect(x: window.minX + r.minX * sx, y: window.minY + r.minY * sy, width: r.width * sx, height: r.height * sy).intersection(page)
            }
            for area in TextLineDecoding.areas(MLShapedArray<Float>(converting: map).scalars, width: size.width, height: size.height) {
                let crop = placed(area.grown(1.5)), lettering = placed(area.grown(1.1))
                guard !crop.isNull, !lettering.isNull, min(crop.width, crop.height) >= 4 else { continue }
                lines.append((crop.integral.intersection(page), lettering))
            }
        }
        let vertical = lines.filter { $0.crop.height > $0.crop.width * 1.5 }.reduce(CGFloat(0)) { $0 + $1.crop.height / $1.crop.width }
        let horizontal = lines.filter { $0.crop.width > $0.crop.height * 1.5 }.reduce(CGFloat(0)) { $0 + $1.crop.width / $1.crop.height }
        return Findings(lines: lines, isVertical: vertical > horizontal)
    }

    /// Read the lines that were found, several at a time.
    func read(_ findings: Findings, in image: CGImage, parallel: Int = 3) async throws -> [RecognizedBlock] {
        // All sizes at once, rather than each when its first line comes up.
        await load(Set(findings.lines.map { Self.lineWidth($0.crop).width }))
        return try await withThrowingTaskGroup(of: RecognizedBlock?.self) { group in
            var waiting = findings.lines[...], blocks: [RecognizedBlock] = []
            func next() {
                guard let line = waiting.popFirst() else { return }
                group.addTask { try await self.read(line.crop, lettering: line.lettering, in: image) }
            }
            for _ in 0..<max(1, parallel) { next() }
            while let block = try await group.next() {
                if let block { blocks.append(block) }
                try Task.checkCancellation()
                next()
            }
            return blocks
        }
    }

    private func read(_ crop: CGRect, lettering: CGRect, in image: CGImage) async throws -> RecognizedBlock? {
        guard let part = image.cropping(to: crop) else { return nil }
        // A column is turned on its side; the recognizer knows it that way.
        let turned = part.height > part.width
        let (wanted, width) = Self.lineWidth(CGRect(x: 0, y: 0, width: part.width, height: part.height))
        let used = min(wanted, width)
        guard let input = Self.input(width: width, height: Self.lineHeight, mean: (0.5, 0.5, 0.5), deviation: (0.5, 0.5, 0.5), draw: { context in
            let height = CGFloat(Self.lineHeight)
            if turned {
                context.translateBy(x: CGFloat(used), y: 0)
                context.rotate(by: .pi / 2)
                context.draw(part, in: CGRect(x: 0, y: 0, width: height, height: CGFloat(used)))
            } else {
                context.draw(part, in: CGRect(x: 0, y: 0, width: CGFloat(used), height: height))
            }
        }) else { return nil }
        let output = try await recognizer.function("w\(width)").core.prediction(from: input)
        guard let symbols = output.featureValue(for: "symbol")?.multiArrayValue, let scores = output.featureValue(for: "confidence")?.multiArrayValue else { return nil }
        let line = TextLineDecoding.line(symbols: MLShapedArray<Int32>(converting: symbols).scalars.map(Int.init),
                                         confidences: MLShapedArray<Float>(converting: scores).scalars, vocabulary: vocabulary)
        let text = TextLineDecoding.restoringLongVowels(line.text.trimmingCharacters(in: .whitespaces))
        guard line.confidence >= 0.6, !text.isEmpty else { return nil }
        return block(text, line: line, lettering: lettering, crop: crop, turned: turned, share: Double(width) / Double(used), image: image)
    }

    private func block(_ text: String, line: TextLineDecoding.Line, lettering: CGRect, crop: CGRect, turned: Bool, share: Double, image: CGImage) -> RecognizedBlock {
        let W = CGFloat(image.width), H = CGFloat(image.height)
        func normalized(_ r: CGRect) -> CGRect { CGRect(x: r.minX / W, y: 1 - r.maxY / H, width: r.width / W, height: r.height / H) }
        let count = CGFloat(max(1, text.filter { !$0.isWhitespace }.count))
        let thickness = turned ? lettering.width : lettering.height, length = turned ? lettering.height : lettering.width
        let cell = turned ? min(thickness, length / count) : thickness
        let advance = min(thickness * 1.1, length / count)
        let glyphs = line.positions.prefix(256).map { position -> CGRect in
            let center = CGFloat(min(1, position * share)) * (turned ? crop.height : crop.width)
            return normalized((turned
                ? CGRect(x: lettering.minX, y: crop.minY + center - advance / 2, width: lettering.width, height: advance)
                : CGRect(x: crop.minX + center - advance / 2, y: lettering.minY, width: advance, height: lettering.height)).intersection(lettering))
        }.filter { $0.width > 0 && $0.height > 0 && $0.width.isFinite }
        let vertical = turned && VerticalTextLayout.supports(text)
        // Below about 0.8 a reading is a guess, which the rest of the app
        // expects to see as less than one half. A single character is the
        // easiest thing to see in a drawing.
        let sure: Float = TextLineDecoding.isSingle(text) ? 0.9 : 0.8
        return RecognizedBlock(id: UUID(), original: text, translation: text, boundingBox: normalized(lettering),
            confidence: line.confidence < sure ? line.confidence * 0.55 : line.confidence,
            sourceLineHeight: (vertical ? cell : lettering.height) / H, flow: vertical ? .vertical : .horizontal,
            sourceColumnWidth: vertical ? cell / W : nil, sourceGlyphBoxes: glyphs.isEmpty ? nil : glyphs)
    }

    /// Draw into a white bitmap and hand it over as blue, green and red planes.
    private static func input(width: Int, height: Int, mean: (Float, Float, Float), deviation: (Float, Float, Float),
                              draw: (CGContext) -> Void) -> MLDictionaryFeatureProvider? {
        autoreleasepool {
            var bytes = [UInt8](repeating: 255, count: width * height * 4)
            let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                context.interpolationQuality = .high
                draw(context)
                return true
            }
            guard drawn, let array = try? MLMultiArray(shape: [1, 3, NSNumber(value: height), NSNumber(value: width)], dataType: .float32) else { return nil }
            let count = width * height
            array.withUnsafeMutableBufferPointer(ofType: Float.self) { target, _ in
                bytes.withUnsafeBufferPointer { source in
                    for (plane, (channel, mean, deviation)) in [(2, mean.0, deviation.0), (1, mean.1, deviation.1), (0, mean.2, deviation.2)].enumerated() {
                        let scale = 1 / (255 * deviation), offset = mean / deviation
                        for pixel in 0..<count { target[plane * count + pixel] = Float(source[pixel * 4 + channel]) * scale - offset }
                    }
                }
            }
            return try? MLDictionaryFeatureProvider(dictionary: ["x": array])
        }
    }
}
#endif
