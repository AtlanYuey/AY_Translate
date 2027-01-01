import SwiftUI
import UIKit
import XCTest
@testable import ScreenTranslate

/// Temporary measurement, removed again after one run: does a task that
/// restarts itself through its own id always start?
@MainActor
final class ChainExperiment: XCTestCase {
    final class Log { var reached = 0; var seconds: [Double] = []; let start = ContinuousClock.now
        func step() { reached += 1; let d = start.duration(to: .now); seconds.append(Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18) }
    }

    struct Minimal: View {
        let log: Log, goal: Int, pause: Duration?, animated: Bool
        @State private var n = 0
        var body: some View {
            ZStack {
                if animated { ProcessingEdgeGlow() }
                Text(verbatim: String(n))
            }
            .task(id: n) {
                guard n < goal else { return }
                if let pause { try? await Task.sleep(for: pause) }
                guard !Task.isCancelled else { return }
                n += 1
                log.step()
            }
        }
    }

    struct OldChain: View {
        let document: TranslationDocument, log: Log, size: Int
        @State private var palette: [UUID: SampledColor] = [:]
        @State private var restorations: [UUID: ScreenshotRendering.RestoredRegion] = [:]
        @State private var prepared: Set<UUID> = []
        private var next: [UUID]? {
            let missing = document.blocks.filter { !prepared.contains($0.id) }
            return missing.isEmpty ? nil : missing.prefix(size).map(\.id)
        }
        var body: some View {
            let layouts = ScreenshotRendering.textLayouts(for: document.blocks, canvasSize: CGSize(width: 390, height: 844), textScale: 1)
            ZStack {
                Image(uiImage: document.image).resizable()
                ProcessingEdgeGlow()
                Text(verbatim: String(layouts.count + prepared.count))
            }
            .task(id: next) {
                guard let portion = next else { return }
                async let patches = ScreenshotRendering.restorationsAsync(for: document, regions: Set(portion))
                let sampled = portion.allSatisfy { palette[$0] != nil } ? palette : await ScreenshotRendering.paletteAsync(for: document)
                let restored = await patches
                guard !Task.isCancelled else { return }
                palette = sampled
                restorations = ScreenshotRendering.retaining(restorations, and: restored)
                prepared.formUnion(portion)
                log.step()
            }
        }
    }

    private func show(_ view: some View, for time: Duration) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.keyWindow, window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        try await Task.sleep(for: time)
        window.isHidden = true
        previous?.makeKeyAndVisible()
    }

    private func text(_ log: Log) -> String { log.seconds.map { String(format: "%.1f", $0 * 1000) }.joined(separator: " ") }

    func testMinimalChain() async throws {
        for animated in [false, true] {
            for pause in [nil, Duration.microseconds(100), .milliseconds(1), .milliseconds(3), .milliseconds(20)] {
                let log = Log()
                try await show(Minimal(log: log, goal: 30, pause: pause, animated: animated), for: .seconds(2))
                print("CHAIN minimal animated=\(animated) pause=\(pause.map { "\($0)" } ?? "none") reached \(log.reached) of 30 at ms: \(text(log))")
            }
        }
    }

    func testOldPreparation() async throws {
        let size = CGSize(width: 1206, height: 2622)
        var blocks: [RecognizedBlock] = []
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            UIColor.gray.setFill(); renderer.fill(CGRect(origin: .zero, size: size))
            for index in 0..<13 {
                let bubble = CGRect(x: 60 + 380 * Double(index % 3), y: 300 + 420 * Double(index / 3), width: 300, height: 360)
                UIColor.white.setFill(); renderer.cgContext.fillEllipse(in: bubble)
                let box = CGRect(x: bubble.midX - 50, y: bubble.midY - 110, width: 100, height: 220)
                for column in 0..<3 { for (row, glyph) in "眠れないん".enumerated() {
                    (String(glyph) as NSString).draw(at: CGPoint(x: box.minX + 35 * Double(column), y: box.minY + 42 * Double(row)), withAttributes: [.font: UIFont.systemFont(ofSize: 32), .foregroundColor: UIColor.black])
                } }
                func normalized(_ r: CGRect) -> CGRect { CGRect(x: r.minX / size.width, y: 1 - r.maxY / size.height, width: r.width / size.width, height: r.height / size.height) }
                blocks.append(RecognizedBlock(id: UUID(), original: "眠れないん眠れないん眠れないん", translation: "我睡不着啊，你呢？", boundingBox: normalized(box), confidence: 1,
                    sourceLineHeight: 0.013, flow: .vertical, sourceColumnWidth: 0.028, container: normalized(bubble.insetBy(dx: 40, dy: 50))))
            }
        }
        let document = TranslationDocument(id: UUID(), image: image, blocks: blocks, source: .japanese, target: .chinese, createdAt: Date())
        for size in [2, 2, 2, 2, 2, 1, 1, 1] {
            let log = Log()
            try await show(OldChain(document: document, log: log, size: size), for: .seconds(3))
            print("CHAIN old size=\(size) did \(log.reached) of \((blocks.count + size - 1) / size) steps at ms: \(text(log))")
        }
    }
}
