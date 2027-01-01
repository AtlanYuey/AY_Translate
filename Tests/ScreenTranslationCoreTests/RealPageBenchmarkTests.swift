#if canImport(Vision) && canImport(CoreGraphics) && canImport(ImageIO)
import Foundation
import CoreGraphics
import ImageIO
@preconcurrency import Vision
import XCTest
@testable import ScreenTranslationCore

/// Reads real, human-transcribed comic pages that are not part of this
/// repository (`READING_PAGES`: a folder of images) and writes every line found
/// by each reader to `READING_OUTPUT` for scoring. Skipped without the pages.
final class RealPageBenchmarkTests: XCTestCase {
    private struct Line: Codable { let box: [Double]; let text: String; let vertical: Bool; let confidence: Float }
    private struct Reading: Codable { let seconds: Double; let lines: [Line] }

    func testReadersOnRealPages() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["READING_PAGES"], let output = environment["READING_OUTPUT"] else {
            throw XCTSkip("No pages were given")
        }
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)
            .filter { ["jpg", "png"].contains($0.pathExtension) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var results: [String: [String: Reading]] = [:]
        for file in files {
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            var readings: [String: Reading] = [:]
            func measure(_ name: String, _ read: () async throws -> [Line]) async {
                let start = ContinuousClock.now
                let lines = (try? await read()) ?? []
                let time = start.duration(to: .now).components
                readings[name] = Reading(seconds: Double(time.seconds) + Double(time.attoseconds) / 1e18, lines: lines)
            }
            await measure("app") { try await VisionTextRecognizer.recognize(image, language: "ja").map(Self.line) }
            if #available(macOS 26.0, *) {
                await measure("document") { try await VisionTextRecognizer.readDocument(image, language: "ja", preferCPU: true).map(Self.line) }
                await measure("new") { try await Self.readNew(image) }
                await measure("old") { try Self.readOld(image) }
            }
            results[file.deletingPathExtension().lastPathComponent] = readings
        }
        try JSONEncoder().encode(results).write(to: URL(fileURLWithPath: output))
        XCTAssertFalse(results.isEmpty)
    }

    private static func line(_ block: RecognizedBlock) -> Line {
        Line(box: corners(block.boundingBox), text: block.original, vertical: block.flow == .vertical, confidence: block.confidence)
    }

    /// Top-left based x0, y0, x1, y1.
    private static func corners(_ box: CGRect) -> [Double] { [box.minX, 1 - box.maxY, box.maxX, 1 - box.minY].map(Double.init) }

    @available(macOS 26.0, *)
    private static func readNew(_ image: CGImage) async throws -> [Line] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.automaticallyDetectsLanguage = false
        request.recognitionLanguages = [Locale.Language(identifier: "ja-JP")]
        request.minimumTextHeightFraction = 0.0025
        return try await request.perform(on: image).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let box = observation.boundingBox.cgRect
            return Line(box: corners(box), text: candidate.string, vertical: box.height * CGFloat(image.height) > box.width * CGFloat(image.width) * 1.8, confidence: candidate.confidence)
        }
    }

    private static func readOld(_ image: CGImage) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["ja-JP"]
        request.minimumTextHeight = 0.0025
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let box = observation.boundingBox
            return Line(box: corners(box), text: candidate.string, vertical: box.height * CGFloat(image.height) > box.width * CGFloat(image.width) * 1.8, confidence: candidate.confidence)
        }
    }
}
#endif
