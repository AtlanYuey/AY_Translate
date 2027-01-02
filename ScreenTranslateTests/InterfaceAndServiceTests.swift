import XCTest
import CoreText
import SwiftUI
import UIKit
@testable import ScreenTranslate

@MainActor
final class InterfaceAndServiceTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private var keys: ServiceTestKeys!
    private var settings: AppSettings!

    override func setUp() async throws {
        suite = "ScreenTranslate.interface." + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)!
        keys = ServiceTestKeys()
        settings = AppSettings(defaults: defaults, keyStore: keys)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func service(_ name: String, url: String = "https://example.test/v1") -> SavedAIService {
        SavedAIService(name: name, configuration: .init(baseURL: url, model: "test-model"))
    }

    func testUnchangedChineseOverlayIsOptInAndPreservesDocumentText() throws {
        XCTAssertFalse(settings.showsUnchangedText)
        let block = RecognizedBlock(id: UUID(), original: "请稍等", translation: "请稍等",
            boundingBox: CGRect(x: 0.2, y: 0.7, width: 0.3, height: 0.04), confidence: 1)
        let document = TranslationDocument(id: UUID(), image: image(), blocks: [block], source: .chinese, target: .chinese, createdAt: Date())
        let off = ScreenshotRendering.translatedImage(document, palette: [:], textScale: 1)
        let empty = TranslationDocument(id: document.id, image: document.image, blocks: [], source: .chinese, target: .chinese, createdAt: Date())
        let untouched = ScreenshotRendering.translatedImage(empty, palette: [:], textScale: 1)
        XCTAssertEqual(off.pngData(), untouched.pngData())
        let on = ScreenshotRendering.translatedImage(document, palette: [:], textScale: 1, showUnchanged: true)
        XCTAssertNotEqual(on.pngData(), untouched.pngData(), "Recognized target-language text must visibly draw when enabled")
        XCTAssertEqual(document.blocks[0].translation, "请稍等")
        settings.showsUnchangedText = true
        XCTAssertTrue(AppSettings(defaults: defaults, keyStore: keys).showsUnchangedText)
    }

    func testBubbleTranslationsUseTheBubbleAndAConsistentReadableSize() throws {
        let canvas = CGSize(width: 390, height: 844)
        // A short Chinese translation in a roomy bubble whose source column
        // was measured narrow, next to a bubble with a typical column width.
        let small = RecognizedBlock(id: UUID(), original: "こちらこそ", translation: "我也一样",
            boundingBox: CGRect(x: 0.70, y: 0.60, width: 0.03, height: 0.12), confidence: 1, sourceLineHeight: 0.014, flow: .vertical,
            sourceColumnWidth: 0.03, container: CGRect(x: 0.62, y: 0.56, width: 0.20, height: 0.20))
        let typical = RecognizedBlock(id: UUID(), original: "無理はしなくて", translation: "不用勉强自己",
            boundingBox: CGRect(x: 0.20, y: 0.60, width: 0.12, height: 0.16), confidence: 1, sourceLineHeight: 0.022, flow: .vertical,
            sourceColumnWidth: 0.05, container: CGRect(x: 0.15, y: 0.56, width: 0.22, height: 0.22))
        let layouts = ScreenshotRendering.textLayouts(for: [small, typical], canvasSize: canvas, textScale: 1)
        let a = try XCTUnwrap(layouts[small.id]), b = try XCTUnwrap(layouts[typical.id])
        XCTAssertTrue(a.canRender && b.canRender && a.centered)
        XCTAssertGreaterThan(a.fontSize, 0.03 * canvas.width * 0.94 * 1.2, "Free bubble space makes a short translation larger")
        XCTAssertLessThan(max(a.fontSize, b.fontSize) / min(a.fontSize, b.fontSize), 1.6, "Bubbles on one page keep similar sizes")
        XCTAssertGreaterThanOrEqual(a.textRect.width, 0.20 * canvas.width - 0.5, "The whole bubble is available")
        XCTAssertEqual(a.vertical?.glyphs.count, 4)

        // Two regions whose sources overlap must never be painted together.
        let first = RecognizedBlock(id: UUID(), original: "そうですね", translation: "是啊是啊是啊",
            boundingBox: CGRect(x: 0.40, y: 0.20, width: 0.05, height: 0.20), confidence: 1, flow: .vertical, sourceColumnWidth: 0.05)
        let second = RecognizedBlock(id: UUID(), original: "そうですね", translation: "没错没错没错",
            boundingBox: CGRect(x: 0.41, y: 0.22, width: 0.05, height: 0.20), confidence: 1, flow: .vertical, sourceColumnWidth: 0.05)
        let overlapping = ScreenshotRendering.textLayouts(for: [first, second], canvasSize: canvas, textScale: 1)
        let drawn = [first, second].compactMap { overlapping[$0.id] }.filter(\.canRender)
        XCTAssertEqual(drawn.count, 1, "One translation is kept; the other region shows its original")
    }

    func testASoundEffectNeverReplacesTheDialogueBesideIt() throws {
        let canvas = CGSize(width: 390, height: 844)
        let dialogue = [0.50, 0.20].map { y in
            RecognizedBlock(id: UUID(), original: "ほらもっと聞かせてよ", translation: "来，再让我多听听", boundingBox: CGRect(x: 0.74, y: y, width: 0.09, height: 0.09), confidence: 1,
                sourceLineHeight: 0.02, flow: .vertical, sourceColumnWidth: 0.04, container: CGRect(x: 0.73, y: y - 0.01, width: 0.11, height: 0.11))
        }
        // Lettering drawn across the panel, larger than the bubble it touches.
        let effect = RecognizedBlock(id: UUID(), original: "ざわざわ", translation: "沙沙沙沙", boundingBox: CGRect(x: 0.35, y: 0.47, width: 0.45, height: 0.14), confidence: 0.9,
            sourceLineHeight: 0.12, container: CGRect(x: 0.35, y: 0.47, width: 0.47, height: 0.14))
        let layouts = ScreenshotRendering.textLayouts(for: [effect] + dialogue, canvasSize: canvas, textScale: 1)
        let drawn = try ([effect] + dialogue).map { try XCTUnwrap(layouts[$0.id]) }
        XCTAssertTrue(drawn.allSatisfy(\.canRender), "Both are translated")
        XCTAssertFalse(drawn[0].textRect.intersects(drawn[1].textRect.insetBy(dx: 1, dy: 1)))
        XCTAssertEqual(drawn[1].fontSize, drawn[2].fontSize, accuracy: 0.01, "The dialogue is set as if it were alone")
    }

    func testBubbleTranslationNeverLeavesItsBubbleAtAnyTextSize() throws {
        let canvas = CGSize(width: 390, height: 844)
        let container = CGRect(x: 0.40, y: 0.50, width: 0.20, height: 0.22)
        let block = RecognizedBlock(id: UUID(), original: "でも今日は勉強してきたから", translation: "不过今天我可是做了功课才来的",
            boundingBox: CGRect(x: 0.44, y: 0.53, width: 0.10, height: 0.17), confidence: 1, sourceLineHeight: 0.02, flow: .vertical,
            sourceColumnWidth: 0.045, container: container)
        let area = CGRect(x: container.minX * canvas.width, y: (1 - container.maxY) * canvas.height,
                          width: container.width * canvas.width, height: container.height * canvas.height)
        var sizes: [CGFloat] = []
        for scale in [0.8, 1.0, 1.4, 1.8] {
            let layout = try XCTUnwrap(ScreenshotRendering.textLayouts(for: [block], canvasSize: canvas, textScale: scale)[block.id])
            XCTAssertTrue(layout.canRender, "Scale \(scale) must shrink to fit, not hide the translation")
            XCTAssertTrue(area.insetBy(dx: -0.5, dy: -0.5).contains(layout.textRect), "Scale \(scale): \(layout.textRect) left \(area)")
            let glyphs = try XCTUnwrap(layout.vertical?.glyphs)
            XCTAssertEqual(glyphs.count, block.translation.count)
            for glyph in glyphs {
                XCTAssertTrue(glyph.center.x >= 0 && glyph.center.x <= area.width && glyph.center.y >= 0 && glyph.center.y <= area.height)
            }
            sizes.append(layout.fontSize)
        }
        XCTAssertLessThanOrEqual(sizes[0], sizes[1], "The size setting still moves the target size")
        XCTAssertLessThanOrEqual(sizes[1], sizes[3])
    }

    func testEnlargedAdjacentVerticalTranslationsDoNotOverlap() throws {
        let blocks = [0.3, 0.335].map { x in
            RecognizedBlock(id: UUID(), original: "これは何ですか", translation: "这是什么东西", boundingBox: CGRect(x: x, y: 0.4, width: 0.03, height: 0.25), confidence: 1,
                sourceLineHeight: 0.02, flow: .vertical, sourceColumnWidth: 0.03)
        }
        let layouts = ScreenshotRendering.textLayouts(for: blocks, canvasSize: CGSize(width: 390, height: 844), textScale: 1.8)
        let first = try XCTUnwrap(layouts[blocks[0].id]), second = try XCTUnwrap(layouts[blocks[1].id])
        XCTAssertTrue(first.canRender && second.canRender)
        let a = first.textRect.insetBy(dx: -first.fontSize * 0.08, dy: -first.fontSize * 0.08)
        let b = second.textRect.insetBy(dx: -second.fontSize * 0.08, dy: -second.fontSize * 0.08)
        XCTAssertFalse(a.intersects(b), "Both translations must fit in their own space, including their outlines")
        XCTAssertEqual(first.vertical?.glyphs.count, blocks[0].translation.count)
        XCTAssertEqual(second.vertical?.glyphs.count, blocks[1].translation.count)
    }

    private func image() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 390, height: 780)).image { renderer in
            UIColor.white.setFill(); renderer.fill(CGRect(x: 0, y: 0, width: 390, height: 390))
            UIColor(red: 0.05, green: 0.12, blue: 0.22, alpha: 1).setFill()
            renderer.fill(CGRect(x: 0, y: 390, width: 390, height: 390))
        }
    }

    private func region() -> RecognizedBlock {
        RecognizedBlock(id: UUID(), original: "Hello World", translation: "你好，世界", boundingBox: CGRect(x: 0.1, y: 0.7, width: 0.7, height: 0.04), confidence: 1)
    }

    private func services(_ regions: [RecognizedBlock]) -> ProcessingServices {
        ProcessingServices(vision: { _, _ in regions }, aiOCR: { _, _, _, _ in XCTFail("Unexpected cloud OCR"); throw AIServiceError.transport }, aiTranslation: { _, _, _, _, _ in XCTFail("Unexpected cloud translation"); throw AIServiceError.transport })
    }

    func testActivityBorderSurvivesRoundedDisplayMasksInBothOrientations() throws {
        for size in [CGSize(width: 393, height: 852), CGSize(width: 852, height: 393), CGSize(width: 744, height: 1133)] {
            let renderer = ImageRenderer(content: Color.black.overlay { ProcessingEdgeGlow(frameTime: 0, cornerRadius: 64) }
                .frame(width: size.width, height: size.height))
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.uiImage)
            let cg = try XCTUnwrap(image.cgImage)
            let width = cg.width, height = cg.height
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            try bytes.withUnsafeMutableBytes { raw in
                let context = try XCTUnwrap(CGContext(data: raw.baseAddress, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(cg, in: CGRect(origin: .zero, size: size))
            }
            let mask = RoundedRectangle(cornerRadius: 64, style: .continuous).path(in: CGRect(origin: .zero, size: size)).cgPath
            // At 1×, a correctly clipped curve still covers part of a pixel
            // whose center lies outside the path. Permit only that 1 px fringe.
            let antialiasFringe = mask.copy(strokingWithWidth: 2, lineCap: .round, lineJoin: .round, miterLimit: 1)
            var corners = [Int](repeating: 0, count: 4), clipped = 0
            for y in 0..<height { for x in 0..<width {
                guard (0..<3).contains(where: { bytes[(y * width + x) * 4 + $0] > 45 }) else { continue }
                let point = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
                if !mask.contains(point) && !antialiasFringe.contains(point) { clipped += 1 }
                if (x < 115 || x >= width - 115) && (y < 115 || y >= height - 115) {
                    corners[(x < 115 ? 0 : 1) + (y < 115 ? 0 : 2)] += 1
                }
            } }
            XCTAssertEqual(clipped, 0, "No glow may extend beyond the 1 px antialias fringe")
            for (x, y) in [(0, height / 2), (width - 1, height / 2), (width / 2, 0), (width / 2, height - 1)] {
                XCTAssertGreaterThan(bytes[(y * width + x) * 4 ..< (y * width + x) * 4 + 3].max() ?? 0, 100, "Light must reach the outermost edge without an inset gap")
            }
            XCTAssertEqual(bytes[(height / 2 * width + width / 2) * 4], 0, "The center remains untouched")
            XCTAssertTrue(corners.allSatisfy { $0 > 100 }, "All four corners must contain a continuous visible arc: \(corners)")
            let attachment = XCTAttachment(image: image)
            attachment.name = "贴外缘的动态光晕-\(Int(size.width))x\(Int(size.height))"
            attachment.lifetime = .keepAlways; add(attachment)
        }
    }

    func testEdgeLightAnimatesAndAllocatesOnlyPerimeterTiles() throws {
        let size = CGSize(width: 393, height: 852)
        let tiles = ProcessingEdgeGlow.tiles(size: size, radius: 64)
        XCTAssertLessThan(tiles.reduce(0) { $0 + $1.width * $1.height }, size.width * size.height * 0.25)
        for i in tiles.indices { for j in tiles.indices where j > i {
            XCTAssertTrue(tiles[i].intersection(tiles[j]).isEmpty, "Tiles must not double-paint seams")
        } }
        var samples: [Data] = []
        for time in [0.0, 2.0] {
            for background in [Color.black, Color.white] {
                let renderer = ImageRenderer(content: background.overlay { ProcessingEdgeGlow(frameTime: time, cornerRadius: 64) }.frame(width: size.width, height: size.height))
                renderer.scale = 1
                let image = try XCTUnwrap(renderer.uiImage)
                samples.append(try XCTUnwrap(image.pngData()))
                let attachment = XCTAttachment(image: image)
                attachment.name = "外缘光晕-时间\(time)-背景\(samples.count)"
                attachment.lifetime = .keepAlways; add(attachment)
            }
        }
        XCTAssertNotEqual(samples[0], samples[2], "The light must flow over time")
    }

    func testShareLoadingCanvasKeepsTheInvokingImageVisibleInsteadOfBlack() throws {
        let state = AppState(settings: settings, history: HistoryStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)), services: services([]))
        state.beginImport()
        XCTAssertTrue(state.isProcessing)
        let renderer = ImageRenderer(content: ZStack {
            Color.green
            TranslationResultView().environmentObject(state).environmentObject(settings).environmentObject(state.history)
        }.frame(width: 393, height: 852))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.uiImage?.cgImage)
        // The center contains ProgressView. Sample unobstructed background,
        // not the UIKit progress view's ImageRenderer placeholder.
        for point in [CGPoint(x: 100, y: 200), CGPoint(x: 290, y: 200), CGPoint(x: 100, y: 600), CGPoint(x: 290, y: 600)] {
            var pixel = [UInt8](repeating: 0, count: 4)
            try pixel.withUnsafeMutableBytes { raw in
                let context = try XCTUnwrap(CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.translateBy(x: -point.x, y: -point.y)
                context.draw(image, in: CGRect(x: 0, y: 0, width: 393, height: 852))
            }
            XCTAssertGreaterThan(pixel[1], 100, "The host remains visible until the screenshot arrives")
            XCTAssertGreaterThan(pixel[1], pixel[0])
        }
        let attachment = XCTAttachment(image: UIImage(cgImage: image))
        attachment.name = "导入中-透明背景与进度提示"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testTextDetailsAreOptInAndPersistAcrossSettingsReload() {
        XCTAssertFalse(settings.showsTextDetailsOnTap)
        settings.showsTextDetailsOnTap = true
        XCTAssertTrue(AppSettings(defaults: defaults, keyStore: keys).showsTextDetailsOnTap)
        XCTAssertTrue(SharedPreferenceKeys.contains("showsTextDetailsOnTap"))
        XCTAssertTrue(CloudSettingsRecord.allowedKeys.contains("showsTextDetailsOnTap"))
    }

    func testRefreshingPreferencesIsReadOnlyAndPreservesSelectedChineseTarget() throws {
        let bridged = AppSettings(defaults: defaults, keyStore: keys, syncThroughKeychain: true)
        bridged.target = .chinese
        let writes = keys.sharedWrites
        bridged.refreshSharedPreferences()
        bridged.refreshSharedPreferences()
        XCTAssertEqual(bridged.target, .chinese)
        XCTAssertEqual(keys.sharedWrites, writes, "Refreshing must not republish default properties")
    }

    func testNativeZoomKeepsTheRequestedFocalPointAndSurvivesContentUpdates() throws {
        let controller = ZoomScrollController(root: Color.white)
        let window = UIWindow(windowScene: try XCTUnwrap(scene))
        window.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        window.rootViewController = controller; window.makeKeyAndVisible()
        controller.view.frame = window.bounds; controller.view.layoutIfNeeded()
        let reset = UUID()
        controller.update(size: CGSize(width: 400, height: 600), resetID: reset)
        controller.view.layoutIfNeeded()
        controller.scroll.zoom(to: CGRect(x: 170, y: 150, width: 160, height: 320), animated: false)
        controller.view.layoutIfNeeded()
        let center = controller.scroll.convert(CGPoint(x: controller.scroll.bounds.midX, y: controller.scroll.bounds.midY), to: controller.host.view)
        XCTAssertEqual(controller.scroll.zoomScale, 2.5, accuracy: 0.02)
        XCTAssertEqual(center.x, 250, accuracy: 1)
        XCTAssertEqual(center.y, 310, accuracy: 1)
        let offset = controller.scroll.contentOffset
        controller.host.rootView = AnyView(Color.black)
        controller.update(size: CGSize(width: 400, height: 600), resetID: reset)
        XCTAssertEqual(controller.scroll.zoomScale, 2.5, accuracy: 0.02)
        XCTAssertEqual(controller.scroll.contentOffset, offset)
        window.isHidden = true
    }

    func testDismantledZoomControllerReleasesItsCapturedImageEvenIfHostRetainsController() async throws {
        weak var captured: UIImage?
        var controller: ZoomScrollController<Image>?
        autoreleasepool {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 2600)).image { context in
                UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 1200, height: 2600))
            }
            captured = image
            controller = ZoomScrollController(root: Image(uiImage: image))
            controller?.loadViewIfNeeded()
            controller?.onDismiss = { _ = image.size }
        }
        XCTAssertNotNil(captured)
        controller?.releaseImageResources()
        // Let UIKit drain its autoreleased drawing/view work.
        for _ in 0..<30 where captured != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(controller, "The system may retain a dismissed controller")
        XCTAssertNil(captured, "Its image and callbacks must not survive until the next invocation")
        XCTAssertTrue(controller?.children.isEmpty == true)
        XCTAssertNil(controller?.scroll.delegate)
    }

    func testBottomDismissUsesTouchOriginAndIsDisabledDuringProcessingOrZoom() {
        let controller = ZoomScrollController(root: Color.white)
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        controller.view.layoutIfNeeded()
        controller.update(size: CGSize(width: 400, height: 600), resetID: UUID())
        let gesture = SampledBottomPan()
        // The first delivered move has already left the bottom 110pt strip.
        gesture.point = CGPoint(x: 48, y: 590)
        gesture.movement = CGPoint(x: 0, y: -160)
        gesture.speed = CGPoint(x: 0, y: -700)
        XCTAssertTrue(controller.shouldBeginBottomDismiss(gesture))
        controller.allowsDismiss = false
        XCTAssertFalse(controller.shouldBeginBottomDismiss(gesture), "Processing must not be dismissed by an incidental drag")
        controller.allowsDismiss = true
        controller.scroll.setZoomScale(2, animated: false)
        XCTAssertFalse(controller.shouldBeginBottomDismiss(gesture), "Dragging an enlarged image pans it instead")
        controller.scroll.setZoomScale(1, animated: false)
        gesture.movement = CGPoint(x: 0, y: -20)
        XCTAssertFalse(controller.shouldBeginBottomDismiss(gesture), "A drag starting in the image centre must not close it")
        gesture.movement = CGPoint(x: 0, y: -160)
        gesture.speed = CGPoint(x: 700, y: -100)
        XCTAssertFalse(controller.shouldBeginBottomDismiss(gesture), "A horizontal gesture must not close the image")
    }

    func testEveryPackagedProviderMarkHasVisibleArtwork() throws {
        for preset in AIProviderPreset.allCases where preset != .other {
            let image = try XCTUnwrap(UIImage(named: preset.iconName))
            var bytes = [UInt8](repeating: 255, count: 64 * 64 * 4)
            try bytes.withUnsafeMutableBytes { raw in
                let context = try XCTUnwrap(CGContext(data: raw.baseAddress, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 64 * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.setFillColor(UIColor.white.cgColor); context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
                context.draw(try XCTUnwrap(image.cgImage), in: CGRect(x: 0, y: 0, width: 64, height: 64))
            }
            let visible = stride(from: 0, to: bytes.count, by: 4).filter { min(bytes[$0], min(bytes[$0+1], bytes[$0+2])) < 180 }.count
            XCTAssertGreaterThan(visible, 160, "Missing/clipped mark: " + preset.rawValue)
        }
    }

    func testCloudSyncBootstrapsAutomaticallyButNewerRemoteEditsWin() throws {
        defaults.set("en", forKey: "defaultTargetLanguage")
        let cloud = MemoryCloudSettings()
        var imported: [String: Any] = [:]
        let sync = CloudSettingsSync(defaults: defaults, store: cloud, apply: { changes in
            imported.merge(changes) { _, new in new }; return true
        }, status: { _ in })
        sync.start()
        defer { sync.stop() }
        let outgoing = "ay.settings.v2." + (try XCTUnwrap(defaults.string(forKey: "icloud.device"))) + ".defaultTargetLanguage"
        let initial = try JSONDecoder().decode(CloudSettingsRecord.self, from: XCTUnwrap(cloud.data(forKey: outgoing)))
        XCTAssertEqual(initial.timestamp, 1, "Existing saved settings seed automatically at migration priority")
        let remote = try CloudSettingsRecord(value: "ja", timestamp: 100, device: "other")
        cloud.set(try JSONEncoder().encode(remote), forKey: "ay.settings.v1.defaultTargetLanguage")
        sync.merge()
        XCTAssertEqual(imported["defaultTargetLanguage"] as? String, "ja")
        sync.changed("es", key: "defaultTargetLanguage")
        let sent = try JSONDecoder().decode(CloudSettingsRecord.self, from: XCTUnwrap(cloud.data(forKey: outgoing)))
        XCTAssertEqual(sent.decodedValue(for: "defaultTargetLanguage") as? String, "es")
        sync.changed("private", key: "APIKey")
        sync.changed(true, key: "saveTranslationHistory")
        XCTAssertNil(cloud.data(forKey: "ay.settings.v1.APIKey"))
        XCTAssertNil(cloud.data(forKey: "ay.settings.v1.saveTranslationHistory"))
    }

    func testAPIKeysSyncOnlyAfterOptInAndANewDeviceAddsToThemInsteadOfReplacing() throws {
        let cloud = MemoryCloudSettings()
        let payload = try JSONEncoder().encode(SyncedCredentials(keys: ["service": "secret"], consents: [:]))
        let first = CloudSettingsSync(defaults: defaults, store: cloud, apply: { _ in true }, status: { _ in },
                                      credentials: { payload }, applyCredentials: { _ in true })
        first.start()
        defer { first.stop() }
        let otherSuite = "ScreenTranslate.tests." + UUID().uuidString
        let other = try XCTUnwrap(UserDefaults(suiteName: otherSuite))
        defer { other.removePersistentDomain(forName: otherSuite) }
        var enabled = false
        var received: [Data] = []
        let second = CloudSettingsSync(defaults: other, store: cloud, apply: { _ in true }, status: { _ in },
                                       credentials: { enabled ? try? JSONEncoder().encode(SyncedCredentials()) : nil },
                                       applyCredentials: { received.append($0); return true })
        second.start()
        defer { second.stop() }
        second.merge()
        XCTAssertTrue(received.isEmpty, "Keys stay out of reach until this device opts in")
        enabled = true
        second.enableCredentials()
        let incoming = try JSONDecoder().decode(SyncedCredentials.self, from: XCTUnwrap(received.last))
        XCTAssertEqual(incoming.keys["service"], "secret", "The other device's key is taken before this device uploads its own, empty set")
        second.removeCredentials()
        XCTAssertFalse(cloud.values.keys.contains { $0.hasSuffix(CloudSettingsRecord.credentialsKey) }, "Turning the option off removes every copy")
    }

    func testCloudSyncAutomaticallyFlushesEditsAndResumesExtensionChanges() async throws {
        let cloud = MemoryCloudSettings()
        let sync = CloudSettingsSync(defaults: defaults, store: cloud, apply: { _ in true }, status: { _ in })
        sync.start()
        let outgoing = "ay.settings.v2." + (try XCTUnwrap(defaults.string(forKey: "icloud.device"))) + ".defaultTargetLanguage"
        let initialCalls = cloud.syncCalls
        defaults.set("zh-Hans", forKey: "defaultTargetLanguage")
        sync.changed("zh-Hans", key: "defaultTargetLanguage")
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertGreaterThan(cloud.syncCalls, initialCalls)
        defaults.set("ja", forKey: "defaultTargetLanguage") // Share extension edit while app suspended.
        sync.resume()
        let record = try JSONDecoder().decode(CloudSettingsRecord.self, from: XCTUnwrap(cloud.data(forKey: outgoing)))
        XCTAssertEqual(record.decodedValue(for: "defaultTargetLanguage") as? String, "ja")
        sync.stop()
        sync.changed("es", key: "defaultTargetLanguage")
        let stopped = try JSONDecoder().decode(CloudSettingsRecord.self, from: XCTUnwrap(cloud.data(forKey: outgoing)))
        XCTAssertEqual(stopped, record)
    }

    func testFirstCloudDownloadCannotBeOverwrittenByAnotherDevicesBaseline() throws {
        defaults.set("en", forKey: "defaultTargetLanguage")
        let cloud = MemoryCloudSettings()
        var imported: String?
        let sync = CloudSettingsSync(defaults: defaults, store: cloud, apply: { changes in
            imported = changes["defaultTargetLanguage"] as? String
            return true
        }, status: { _ in })
        sync.start(); defer { sync.stop() }
        let ownSlots = Set(cloud.values.keys)
        let remoteKey = "ay.settings.v2.other-device.defaultTargetLanguage"
        let remote = try CloudSettingsRecord(value: "zh-Hans", timestamp: 100, device: "other-device")
        let bytes = try JSONEncoder().encode(remote)
        cloud.set(bytes, forKey: remoteKey) // Delayed first download.
        sync.merge()
        XCTAssertEqual(imported, "zh-Hans")
        XCTAssertEqual(cloud.data(forKey: remoteKey), bytes)
        XCTAssertTrue(ownSlots.isDisjoint(with: [remoteKey]))
    }

    func testChangingTranslationServiceReusesLocalRecognitionAndClosingClearsTheCache() async throws {
        settings.source = .english; settings.target = .english
        var calls = 0
        let state = AppState(settings: settings, history: HistoryStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
            services: ProcessingServices(vision: { _, _ in calls += 1; return [self.region()] },
                aiOCR: { _, _, _, _ in throw AIServiceError.transport }, aiTranslation: { _, _, _, _, _ in throw AIServiceError.transport }))
        let original = image()
        state.process(original)
        for _ in 0..<100 where state.phase != .ready { try await Task.sleep(for: .milliseconds(10)) }
        state.retry()
        for _ in 0..<100 where state.phase != .ready { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(calls, 1)
        state.closeResult()
        state.process(original)
        for _ in 0..<100 where state.phase != .ready { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(calls, 2, "Closing must release the screenshot and its recognition cache")
        state.closeResult()
    }

    func testOCRFailureStillDisplaysTheOriginalScreenshotInDarkMode() async throws {
        let state = AppState(settings: settings, history: HistoryStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
            services: ProcessingServices(vision: { _, _ in throw ScreenReadingError.noText }, aiOCR: { _, _, _, _ in throw AIServiceError.transport }, aiTranslation: { _, _, _, _, _ in throw AIServiceError.transport }))
        state.process(image())
        for _ in 0..<100 { if case .failed = state.phase { break }; try await Task.sleep(for: .milliseconds(10)) }
        guard case .failed = state.phase else { return XCTFail("Expected OCR failure") }
        let screenshot = try await attach(TranslationResultView().environmentObject(state).environmentObject(settings).environmentObject(state.history).preferredColorScheme(.dark), name: "识别失败仍然保留原图")
        let cg = try XCTUnwrap(screenshot.cgImage)
        var pixels = [UInt8](repeating: 0, count: 64 * 128 * 4)
        let fraction = try pixels.withUnsafeMutableBytes { bytes -> Double in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 64, height: 128, bitsPerComponent: 8, bytesPerRow: 64 * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(cg, in: CGRect(x: 0, y: 0, width: 64, height: 128))
            let raw = bytes.bindMemory(to: UInt8.self)
            return Double(stride(from: 0, to: raw.count, by: 4).filter { raw[$0] > 220 && raw[$0 + 1] > 220 && raw[$0 + 2] > 220 }.count) / (64 * 128)
        }
        XCTAssertGreaterThan(fraction, 0.25, "The white half of the original must remain visible, rather than a black error page")
        state.closeResult()
    }

    func testResultAdaptsToNarrowWideAndTabletWindows() async throws {
        settings.source = .english; settings.target = .english
        let state = AppState(settings: settings, history: HistoryStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)), services: services([region()]))
        state.process(image())
        for _ in 0..<100 where state.phase != .ready { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(state.phase, .ready)
        for size in [CGSize(width: 320, height: 740), CGSize(width: 744, height: 1133), CGSize(width: 1024, height: 768), CGSize(width: 507, height: 768)] {
            let image = try await attach(TranslationResultView().environmentObject(state).environmentObject(settings).environmentObject(state.history).preferredColorScheme(.dark),
                name: "译图窗口-\(Int(size.width))x\(Int(size.height))", size: size)
            XCTAssertEqual(image.size, size)
        }
        state.closeResult()
    }

    func testSharedKeychainSynchronizesTwoIndependentPreferencesSuites() throws {
        let otherName = suite + ".extension", other = UserDefaults(suiteName: otherName)!
        defer { other.removePersistentDomain(forName: otherName) }
        let main = AppSettings(defaults: defaults, keyStore: keys, syncThroughKeychain: true)
        let a = service("Feather 自签服务")
        try main.saveService(a, keyReplacement: "fixture-key-shared")
        try main.selectService(a.id, for: .translation)
        main.target = .japanese; main.overlayTextScale = 1.2; main.showsUnchangedText = true
        let extensionSettings = AppSettings(defaults: other, keyStore: keys, syncThroughKeychain: true)
        XCTAssertEqual(extensionSettings.serviceCatalog, main.serviceCatalog)
        XCTAssertEqual(extensionSettings.translationEngine, .ai)
        XCTAssertEqual(extensionSettings.target, .japanese)
        XCTAssertEqual(extensionSettings.overlayTextScale, 1.2)
        XCTAssertTrue(extensionSettings.showsUnchangedText)
        XCTAssertEqual(try extensionSettings.readAPIKey(for: .translation), "fixture-key-shared")
        try keys.save("", for: .sharedPreferences)
        main.refreshSharedPreferences()
        XCTAssertEqual(main.serviceCatalog.services.count, 1, "A missing mirror after re-signing must not wipe local providers")
        try main.removeService(a.id)
        extensionSettings.refreshSharedPreferences()
        XCTAssertTrue(extensionSettings.serviceCatalog.services.isEmpty)
        XCTAssertEqual(extensionSettings.translationEngine, .apple)
        XCTAssertFalse(defaults.dictionaryRepresentation().description.contains("fixture-key-shared"))
        XCTAssertFalse(other.dictionaryRepresentation().description.contains("fixture-key-shared"))
    }

    func testExplicitTransferWorksWhenBothSharedEntitlementsAreMissing() throws {
        let a = service("本地导入服务")
        try settings.saveService(a, keyReplacement: "fixture-transfer-key")
        try settings.selectService(a.id, for: .translation)
        settings.grantConsent(for: .translation)
        settings.interfaceLanguage = .korean
        let now = Date(), token = try settings.configurationTransfer(now: now)
        let otherName = suite + ".isolated", other = UserDefaults(suiteName: otherName)!
        defer { other.removePersistentDomain(forName: otherName) }
        let isolated = AppSettings(defaults: other, keyStore: ServiceTestKeys())
        try isolated.importConfiguration(token, now: now.addingTimeInterval(20))
        XCTAssertEqual(isolated.serviceCatalog, settings.serviceCatalog)
        XCTAssertEqual(isolated.interfaceLanguage, .korean)
        XCTAssertEqual(try isolated.readAPIKey(for: .translation), "fixture-transfer-key")
        XCTAssertFalse(isolated.hasConsent(for: .translation), "Transfer must not silently authorize cloud uploads")
        XCTAssertFalse(other.dictionaryRepresentation().description.contains("fixture-transfer-key"))
        XCTAssertThrowsError(try isolated.importConfiguration(token, now: now.addingTimeInterval(61)))
        XCTAssertThrowsError(try isolated.importConfiguration("wrong token"))
    }

    func testAlreadyChineseScreensDoNotStartAnUnsupportedIdentitySession() {
        XCTAssertTrue(AppState.alreadyInTargetLanguage("请打开设置并选择你需要的翻译语言。", target: .chinese))
        XCTAssertTrue(AppState.alreadyInTargetLanguage("10:22 90%", target: .chinese))
        XCTAssertFalse(AppState.alreadyInTargetLanguage("This delicious cake is made with fresh fruit.", target: .chinese))
    }

    func testVerticalOverlayUsesOriginalGlyphWidthAndNeverPaintsTruncatedText() throws {
        let block = RecognizedBlock(id: UUID(), original: "面白い形ですね", translation: "形状很有趣呢", boundingBox: CGRect(x: 0.6, y: 0.5, width: 0.03, height: 0.2), confidence: 1, sourceLineHeight: 0.02, flow: .vertical, sourceColumnWidth: 0.03)
        let layout = ScreenshotRendering.textLayout(for: block, canvasSize: CGSize(width: 390, height: 844), textScale: 1)
        XCTAssertLessThan(layout.fontSize, 12)
        XCTAssertNotNil(layout.vertical)
        XCTAssertTrue(layout.canRender)
        let enlarged = ScreenshotRendering.textLayout(for: block, canvasSize: CGSize(width: 390, height: 844), textScale: 1.4)
        XCTAssertEqual(enlarged.fontSize, layout.fontSize * 1.4, accuracy: 0.001)
        XCTAssertTrue(enlarged.canRender, "Manual size must not silently hide a complete vertical translation")
        XCTAssertEqual(enlarged.sourceRect, layout.sourceRect)
        XCTAssertEqual(enlarged.textRect.width, layout.textRect.width * 1.4, accuracy: 0.001)
        var long = block; long.translation = String(repeating: "这是一段非常长的译文", count: 50)
        let cannotFit = ScreenshotRendering.textLayout(for: long, canvasSize: CGSize(width: 390, height: 844), textScale: 1)
        XCTAssertFalse(cannotFit.canRender)
        let document = TranslationDocument(id: UUID(), image: image(), blocks: [long], source: .japanese, target: .chinese, createdAt: Date())
        let rendered = ScreenshotRendering.translatedImage(document, palette: [:], textScale: 1)
        let baseline = ScreenshotRendering.translatedImage(TranslationDocument(id: document.id, image: document.image, blocks: [], source: .japanese, target: .chinese, createdAt: Date()), palette: [:], textScale: 1)
        XCTAssertEqual(rendered.pngData(), baseline.pngData(), "An unrenderable translation must leave every original pixel unchanged")
    }

    func testRealVisionReadsSmallUprightJapaneseVerticalColumns() async throws {
        executionTimeAllowance = 180
        let size = CGSize(width: 900, height: 1600)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let originals = ["このケーキは", "おいしいです", "一口食べますか"]
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            UIColor.white.setFill(); renderer.fill(CGRect(origin: .zero, size: size))
            for (index, text) in originals.enumerated() {
                for (row, glyph) in text.enumerated() {
                    (String(glyph) as NSString).draw(at: CGPoint(x: 640 - index * 44, y: 180 + row * 34), withAttributes: [.font: UIFont.systemFont(ofSize: 28), .foregroundColor: UIColor.black])
                }
            }
        }
        let attachment = XCTAttachment(image: image); attachment.name = "竖排日文小字原图"; attachment.lifetime = .keepAlways; add(attachment)
        let blocks = try await ScreenReader.recognize(in: image, source: .automatic)
        let text = blocks.map(\.original).joined()
        let recognized = XCTAttachment(string: text); recognized.name = "真实Vision竖排识别"; recognized.lifetime = .keepAlways; add(recognized)
        XCTAssertTrue(text.contains("ケーキ"), text)
        XCTAssertTrue(text.contains("おいしい"), text)
        XCTAssertTrue(blocks.contains { $0.flow == .vertical }, text)
        let paragraphs = TranslationPlanner.paragraphs(blocks)
        var translated = paragraphs
        for index in translated.indices where translated[index].flow == .vertical { translated[index].translation = "这块蛋糕真好吃" }
        let document = TranslationDocument(id: UUID(), image: image, blocks: translated, source: .japanese, target: .chinese, createdAt: Date())
        let result = ScreenshotRendering.translatedImage(document, palette: ScreenshotRendering.palette(for: document), textScale: 1)
        let output = XCTAttachment(image: result); output.name = "竖排译文完整字形覆盖"; output.lifetime = .keepAlways; add(output)
        for block in translated where block.flow == .vertical {
            let layout = ScreenshotRendering.textLayout(for: block, canvasSize: size, textScale: 1)
            XCTAssertLessThan(layout.fontSize, 40, "Column height must not become font size")
        }
    }

    func testSystemLanguageIsTheDefaultAndSelectionIsPersistent() {
        XCTAssertEqual(settings.interfaceLanguage, .system)
        settings.interfaceLanguage = .english
        XCTAssertEqual(AppSettings(defaults: defaults, keyStore: keys).interfaceLanguage, .english)
        settings.interfaceLanguage = .system
        XCTAssertEqual(AppSettings(defaults: defaults, keyStore: keys).interfaceLanguage, .system)
    }

    func testBundledInterfaceResourcesHaveRealChineseAndEnglishValues() {
        XCTAssertEqual(AppLocalization.text("Settings", language: .simplifiedChinese), "设置")
        XCTAssertEqual(AppLocalization.text("Chinese", language: .simplifiedChinese), "中文（简体）")
        XCTAssertEqual(AppLocalization.text("Show Original", language: .simplifiedChinese), "显示原图")
        XCTAssertEqual(AppLocalization.text("Settings", language: .traditionalChinese), "設定")
        XCTAssertEqual(AppLocalization.text("Settings", language: .english), "Settings")
    }

    func testSwitchingNamedProvidersRetainsTheirIndependentKeysAndConsent() throws {
        let a = service("日常"), b = service("高质量")
        try settings.saveService(a, keyReplacement: "test-key-A")
        try settings.saveService(b, keyReplacement: "test-key-B")
        try settings.selectService(a.id, for: .translation)
        settings.grantConsent(for: .translation)
        try settings.selectService(b.id, for: .translation)
        XCTAssertEqual(try settings.readAPIKey(for: .translation), "test-key-B")
        XCTAssertFalse(settings.hasConsent(for: .translation))
        try settings.selectService(a.id, for: .translation)
        XCTAssertEqual(try settings.readAPIKey(for: .translation), "test-key-A")
        XCTAssertTrue(settings.hasConsent(for: .translation))
        let restored = AppSettings(defaults: defaults, keyStore: keys)
        XCTAssertEqual(restored.serviceCatalog.services.count, 2)
        XCTAssertEqual(try restored.readAPIKey(for: .translation), "test-key-A")
    }

    func testDeletingOneServiceDoesNotRemoveAnotherCredential() throws {
        let a = service("A"), b = service("B")
        try settings.saveService(a, keyReplacement: "test-A"); try settings.saveService(b, keyReplacement: "test-B")
        try settings.selectService(a.id, for: .ocr); try settings.selectService(b.id, for: .translation)
        try settings.removeService(a.id)
        XCTAssertEqual(settings.ocrEngine, .appleVision)
        XCTAssertEqual(try keys.read(.service(a.id)), "")
        XCTAssertEqual(try settings.readAPIKey(for: .translation), "test-B")
    }

    func testEndpointChangeClearsOnlyTheEditedServicesCredential() throws {
        var a = service("A"); let b = service("B")
        try settings.saveService(a, keyReplacement: "test-A"); try settings.saveService(b, keyReplacement: "test-B")
        a.configuration.baseURL = "https://other.test/v1"
        try settings.saveService(a, keyReplacement: nil)
        XCTAssertEqual(try keys.read(.service(a.id)), "")
        XCTAssertEqual(try keys.read(.service(b.id)), "test-B")
    }

    func testLegacyProfilesMigrateWithoutLosingKeysOrConfigurations() throws {
        defaults.removeObject(forKey: "ai.catalog.initialized")
        defaults.removeObject(forKey: "ai.services.v1")
        let config = AIServiceConfiguration(baseURL: "https://legacy.test/v1", model: "legacy-model")
        defaults.set(try JSONEncoder().encode(config), forKey: "ai.ocr")
        defaults.set(try JSONEncoder().encode(config), forKey: "ai.translation")
        try keys.save("legacy-ocr-test", for: .ocr)
        try keys.save("legacy-translation-test", for: .translation)
        let migrated = AppSettings(defaults: defaults, keyStore: keys)
        XCTAssertEqual(migrated.serviceCatalog.services.count, 2)
        XCTAssertEqual(migrated.configuration(for: .ocr), config)
        XCTAssertEqual(try migrated.readAPIKey(for: .ocr), "legacy-ocr-test")
        XCTAssertEqual(try migrated.readAPIKey(for: .translation), "legacy-translation-test")
        XCTAssertEqual(try keys.read(.ocr), "")
        let data = try XCTUnwrap(defaults.data(forKey: "ai.services.v1"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("legacy-ocr-test"))
        XCTAssertEqual(AppSettings(defaults: defaults, keyStore: keys).serviceCatalog.services.count, 2)
    }

    func testLockedKeychainMigrationCanResumeWithoutErasingLegacyKey() throws {
        defaults.removeObject(forKey: "ai.catalog.initialized")
        defaults.removeObject(forKey: "ai.services.v1")
        defaults.set(try JSONEncoder().encode(AIServiceConfiguration(baseURL: "https://legacy.test/v1", model: "m")), forKey: "ai.ocr")
        try keys.save("protected-test-key", for: .ocr)
        keys.failServiceWrites = true
        let migrated = AppSettings(defaults: defaults, keyStore: keys)
        XCTAssertNotNil(migrated.serviceMigrationError)
        XCTAssertEqual(try keys.read(.ocr), "protected-test-key")
        keys.failServiceWrites = false
        XCTAssertEqual(try migrated.readAPIKey(for: .ocr), "protected-test-key")
        XCTAssertEqual(try keys.read(.ocr), "")
    }

    func testRestorationErasesOnlySourceInkAtTheCorrectImageOrigin() async throws {
        let size = CGSize(width: 200, height: 400)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let source = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            UIColor.white.setFill(); renderer.fill(CGRect(origin: .zero, size: size))
            UIColor.blue.setFill(); renderer.fill(CGRect(x: 0, y: 200, width: 200, height: 200))
            UIColor.black.setFill(); renderer.fill(CGRect(x: 90, y: 40, width: 3, height: 23))
        }
        let region = CGRect(x: 0.2, y: 1 - 104.0/400, width: 0.35, height: 64.0/400)
        let glyph = CGRect(x: 89.0/200, y: 1 - 64.0/400, width: 5.0/200, height: 24.0/400)
        let block = RecognizedBlock(id: UUID(), original: "IIII", translation: "好", boundingBox: region, confidence: 1, sourceGlyphBoxes: [glyph])
        let document = TranslationDocument(id: UUID(), image: source, blocks: [block], source: .english, target: .chinese, createdAt: Date())
        let patches = await ScreenshotRendering.restorationsAsync(for: document)
        XCTAssertNotNil(patches[block.id])
        let restored = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            source.draw(at: .zero)
            ScreenshotRendering.drawRestoration(patches[block.id], canvas: size, in: renderer.cgContext)
        }
        // CGImage crops use the same top-left coordinates as the source drawing.
        func red(_ image: UIImage, x: Int, y: Int) throws -> UInt8 {
            let crop = try XCTUnwrap(image.cgImage?.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
            var bytes = [UInt8](repeating: 0, count: 4)
            try bytes.withUnsafeMutableBytes { raw in
                let context = try XCTUnwrap(CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return bytes[0]
        }
        XCTAssertLessThan(try red(source, x: 91, y: 50), 20)
        XCTAssertGreaterThan(try red(restored, x: 91, y: 50), 230)
        XCTAssertEqual(try red(restored, x: 91, y: 300), try red(source, x: 91, y: 300))
        let attachment = XCTAttachment(image: restored); attachment.name = "笔画恢复-上下坐标与背景保护"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testColouredLetteringKeepsItsLookAndLeavesNothingBehind() async throws {
        // Pink letters with a white outline and blue ones without, on a shaded
        // scene, and black ones on a light grey panel beside white.
        let size = CGSize(width: 800, height: 900), pink = UIColor(red: 0.93, green: 0.2, blue: 0.5, alpha: 1), blue = UIColor(red: 0.1, green: 0.25, blue: 0.75, alpha: 1)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true; format.preferredRange = .standard
        let font = UIFont.systemFont(ofSize: 64, weight: .heavy)
        let texts: [(text: String, translation: String, at: CGPoint, color: UIColor, outline: UIColor?)] = [
            ("ちょっと待って", "等一下嘛", CGPoint(x: 60, y: 60), pink, .white), ("そうですね", "是这样呢", CGPoint(x: 60, y: 300), blue, nil), ("静かにして", "安静一点", CGPoint(x: 60, y: 640), .black, nil)]
        func page(lettered: Bool) -> UIImage {
            UIGraphicsImageRenderer(size: size, format: format).image { renderer in
                for y in 0..<560 {
                    UIColor(red: 0.62 + Double(y) / 2600, green: 0.78 - Double(y) / 3200, blue: 0.72, alpha: 1).setFill()
                    renderer.fill(CGRect(x: 0, y: y, width: 800, height: 1))
                }
                UIColor.white.setFill(); renderer.fill(CGRect(x: 0, y: 560, width: 800, height: 340))
                UIColor(white: 0.92, alpha: 1).setFill(); renderer.fill(CGRect(x: 48, y: 600, width: 700, height: 160))
                guard lettered else { return }
                for t in texts {
                    if let outline = t.outline { (t.text as NSString).draw(at: t.at, withAttributes: [.font: font, .strokeColor: outline, .strokeWidth: 20]) }
                    (t.text as NSString).draw(at: t.at, withAttributes: [.font: font, .foregroundColor: t.color])
                }
            }
        }
        let source = page(lettered: true), clean = page(lettered: false)
        let image = try XCTUnwrap(source.cgImage)
        let blocks = texts.map { t -> RecognizedBlock in
            let drawn = (t.text as NSString).size(withAttributes: [.font: font]), step = drawn.width / CGFloat(t.text.count)
            func normalized(_ r: CGRect) -> CGRect { CGRect(x: r.minX / size.width, y: 1 - r.maxY / size.height, width: r.width / size.width, height: r.height / size.height) }
            let top = t.at.y + font.ascender - font.capHeight - 6, height = font.capHeight + 14
            return RecognizedBlock(id: UUID(), original: t.text, translation: t.translation, boundingBox: normalized(CGRect(x: t.at.x, y: top, width: drawn.width, height: height)), confidence: 1, sourceLineHeight: height / size.height,
                                   sourceGlyphBoxes: t.text.indices.enumerated().map { n, _ in normalized(CGRect(x: t.at.x + CGFloat(n) * step, y: top, width: step, height: height)) })
        }
        let document = TranslationDocument(id: UUID(), image: source, blocks: VisionTextRecognizer.annotatingInk(image, blocks: blocks), source: .japanese, target: .chinese, createdAt: Date())
        func bytes(_ image: UIImage) throws -> [UInt8] {
            var result = [UInt8](repeating: 0, count: 800 * 900 * 4)
            try result.withUnsafeMutableBytes { raw in
                let context = try XCTUnwrap(CGContext(data: raw.baseAddress, width: 800, height: 900, bitsPerComponent: 8, bytesPerRow: 3200, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(try XCTUnwrap(image.cgImage), in: CGRect(origin: .zero, size: size))
            }
            return result
        }
        XCTAssertEqual(document.blocks.compactMap { $0.lettering?.mark }.count, 0, "The soft edge of the letters is not a colour of its own")
        // Without the translations nothing of the letters, their outline or the panel's edge may differ.
        let patches = await ScreenshotRendering.restorationsAsync(for: document)
        let cleared = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            source.draw(at: .zero)
            for block in document.blocks { ScreenshotRendering.drawRestoration(patches[block.id], canvas: size, in: renderer.cgContext) }
        }
        let remains = zip(try bytes(cleared), try bytes(clean)).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 14 ? 1 : 0) }
        XCTAssertLessThan(remains, 60, "Letters were left behind")
        let result = ScreenshotRendering.translatedImage(document, palette: ScreenshotRendering.palette(for: document), textScale: 1), drawn = try bytes(result)
        func count(_ rows: Range<Int>, _ matches: (Int, Int, Int) -> Bool) -> Int {
            var n = 0
            for i in stride(from: rows.lowerBound * 3200, to: rows.upperBound * 3200, by: 4) where matches(Int(drawn[i]), Int(drawn[i + 1]), Int(drawn[i + 2])) { n += 1 }
            return n
        }
        XCTAssertGreaterThan(count(40..<160) { r, g, b in r > 210 && g < 90 && b > 90 && b < 165 }, 1500, "Pink letters")
        XCTAssertGreaterThan(count(40..<160) { r, g, b in min(r, g, b) > 235 }, 600, "Their white outline")
        XCTAssertGreaterThan(count(280..<400) { r, g, b in r < 70 && g < 95 && b > 140 }, 1500, "Blue letters")
        XCTAssertEqual(count(600..<760) { r, g, b in min(r, g, b) > 242 }, 100 * 160, accuracy: 600, "No white halo on the grey panel")
        for (name, picture) in [("彩色字-原图", source), ("彩色字-擦除后", cleared), ("彩色字-译图", result)] {
            let attachment = XCTAttachment(image: picture); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        }
    }

    func testPaletteMatchesTopAndBottomImageCoordinatesWithoutGrayMaterial() throws {
        let top = region()
        let bottom = RecognizedBlock(id: UUID(), original: "Bottom", translation: "底部", boundingBox: CGRect(x: 0.1, y: 0.2, width: 0.7, height: 0.04), confidence: 1)
        let document = TranslationDocument(id: UUID(), image: image(), blocks: [top, bottom], source: .english, target: .chinese, createdAt: Date())
        let colors = ScreenshotRendering.palette(for: document)
        XCTAssertTrue(try XCTUnwrap(colors[top.id]).usesDarkText)
        XCTAssertFalse(try XCTUnwrap(colors[bottom.id]).usesDarkText)
        XCTAssertEqual(try XCTUnwrap(colors[top.id]).red, 1, accuracy: 0.02)
        let rendered = ScreenshotRendering.translatedImage(document, palette: colors, textScale: 1)
        XCTAssertEqual(rendered.size.width, 390)
    }

    func testLandscapeMenuKeepsTitleAndSmallBodyAtTheirOriginalRelativeSizes() {
        let imageSize = CGSize(width: 2048, height: 1152)
        let canvas = ImageViewport.fittedSize(image: imageSize, container: CGSize(width: 393, height: 852))
        let body = RecognizedBlock(id: UUID(), original: "YOGUR O FRUTA", translation: "酸奶或水果",
                                   boundingBox: CGRect(x: 0.1, y: 0.4, width: 0.2, height: 20 / 1152.0), confidence: 1)
        let title = RecognizedBlock(id: UUID(), original: "MENU SEMANA", translation: "每周菜单",
                                    boundingBox: CGRect(x: 0.1, y: 0.8, width: 0.6, height: 40 / 1152.0), confidence: 1)
        let bodyLayout = ScreenshotRendering.textLayout(for: body, canvasSize: canvas, textScale: 1)
        let titleLayout = ScreenshotRendering.textLayout(for: title, canvasSize: canvas, textScale: 1)
        XCTAssertLessThan(bodyLayout.fontSize, 6, "Zoomed-out photo text must not be inflated to a 12pt minimum")
        XCTAssertEqual(titleLayout.fontSize / bodyLayout.fontSize, 2, accuracy: 0.15)
        XCTAssertEqual(bodyLayout.sourceRect.height, 20 * canvas.width / imageSize.width, accuracy: 0.0001)
        let largerCanvas = CGSize(width: canvas.width * 2, height: canvas.height * 2)
        XCTAssertEqual(ScreenshotRendering.textLayout(for: body, canvasSize: largerCanvas, textScale: 1).fontSize,
                       bodyLayout.fontSize * 2, accuracy: 0.1)
    }

    func testLongTranslationFitsRelativeToSourceBeforeApplyingUserMultiplier() {
        var block = region()
        block.translation = String(repeating: "这段译文保留上下文。", count: 5)
        let canvas = CGSize(width: 390, height: 780)
        let short = ScreenshotRendering.textLayout(for: block, canvasSize: canvas, textScale: 1, text: "你好")
        let normal = ScreenshotRendering.textLayout(for: block, canvasSize: canvas, textScale: 1)
        let enlarged = ScreenshotRendering.textLayout(for: block, canvasSize: canvas, textScale: 1.6)
        let reduced = ScreenshotRendering.textLayout(for: block, canvasSize: canvas, textScale: 0.8)
        XCTAssertLessThan(normal.fontSize, short.fontSize)
        XCTAssertGreaterThanOrEqual(normal.fontSize, short.fontSize * 0.70)
        XCTAssertEqual(enlarged.fontSize, normal.fontSize * 1.6, accuracy: 0.0001)
        XCTAssertEqual(reduced.fontSize, normal.fontSize * 0.8, accuracy: 0.0001)
        XCTAssertEqual(enlarged.sourceRect, normal.sourceRect, "Font scaling must not enlarge the original cover region")
        let singleLine = ScreenshotRendering.textLayout(for: block, canvasSize: canvas, textScale: 1.8, text: "你好")
        XCTAssertGreaterThanOrEqual(singleLine.textRect.height + 0.0001,
                                    UIFont.systemFont(ofSize: singleLine.fontSize, weight: .medium).lineHeight,
                                    "Manual enlargement must keep an entire glyph line visible")
    }

    func testShortTranslationUsesOriginalLineHeightForLatinAndCJKFonts() {
        for text in ["Menu", "菜单", "メニュー", "메뉴"] {
            for height in [CGFloat(220), CGFloat(1152)] {
                let block = RecognizedBlock(id: UUID(), original: "MENU", translation: text,
                                            boundingBox: CGRect(x: 0.1, y: 0.5, width: 0.6, height: 20 / 1152.0), confidence: 1)
                let layout = ScreenshotRendering.textLayout(for: block, canvasSize: CGSize(width: height * 16 / 9, height: height), textScale: 1)
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                    .font: UIFont.systemFont(ofSize: layout.fontSize, weight: .medium)
                ]) as CFAttributedString)
                let ink = CTLineGetImageBounds(line, nil)
                let originalHeight = block.boundingBox.height * height
                var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
                CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
                let fontHeight = UIFont.systemFont(ofSize: layout.fontSize, weight: .medium).lineHeight
                XCTAssertEqual(max(fontHeight, ascent + descent + leading), originalHeight, accuracy: originalHeight * 0.03,
                               "OCR line height must produce the matching typographic line, not an oversized ink box")
                XCTAssertGreaterThan(ink.height, 0)
                XCTAssertGreaterThanOrEqual(layout.textRect.height + originalHeight * 0.02, ascent + descent + leading)
            }
        }
    }

    func testJoinedParagraphKeepsItsOriginalLineSizeInBothRenderers() {
        let first = RecognizedBlock(id: UUID(), original: "This is a sentence wrapping", translation: "内容",
                                    boundingBox: CGRect(x: 0.1, y: 0.8, width: 0.7, height: 0.02), confidence: 1)
        let second = RecognizedBlock(id: UUID(), original: "onto the next line", translation: "内容",
                                     boundingBox: CGRect(x: 0.1, y: 0.775, width: 0.7, height: 0.02), confidence: 1)
        var paragraph = TranslationPlanner.paragraphs([first, second])[0]
        paragraph.translation = "内容"
        let canvas = CGSize(width: 390, height: 844)
        let line = ScreenshotRendering.textLayout(for: first, canvasSize: canvas, textScale: 1)
        let joined = ScreenshotRendering.textLayout(for: paragraph, canvasSize: canvas, textScale: 1)
        XCTAssertEqual(joined.fontSize, line.fontSize, accuracy: 0.0001)
        XCTAssertGreaterThan(joined.sourceRect.height, line.sourceRect.height * 2)
    }

    func testRealVisionKeepsLargeTitleAndSmallBodySizesInALandscapePhoto() async throws {
        let size = CGSize(width: 2048, height: 1152)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            UIColor.white.setFill(); renderer.fill(CGRect(origin: .zero, size: size))
            ("MENU SEMANA" as NSString).draw(at: CGPoint(x: 400, y: 140), withAttributes: [
                .font: UIFont.systemFont(ofSize: 44, weight: .bold), .foregroundColor: UIColor.black
            ])
            ("YOGUR O FRUTA" as NSString).draw(at: CGPoint(x: 200, y: 420), withAttributes: [
                .font: UIFont.systemFont(ofSize: 22, weight: .bold), .foregroundColor: UIColor.black
            ])
        }
        let recognized = try await ScreenReader.recognize(in: image, source: .spanish)
        var title = try XCTUnwrap(recognized.first { $0.original.contains("MENU") })
        var body = try XCTUnwrap(recognized.first { $0.original.contains("YOGUR") })
        title.translation = "每周菜单"; body.translation = "酸奶水果"
        let canvas = ImageViewport.fittedSize(image: size, container: CGSize(width: 393, height: 852))
        let large = ScreenshotRendering.textLayout(for: title, canvasSize: canvas, textScale: 1)
        let small = ScreenshotRendering.textLayout(for: body, canvasSize: canvas, textScale: 1)
        XCTAssertGreaterThan(large.fontSize / small.fontSize, 1.7)
        XCTAssertLessThan(small.fontSize, 6)
        let document = TranslationDocument(id: UUID(), image: image, blocks: [title, body], source: .spanish, target: .chinese, createdAt: Date())
        let rendered = ScreenshotRendering.translatedImage(document, palette: [:], textScale: 1)
        let restorations = await ScreenshotRendering.restorationsAsync(for: document)
        let cleanFormat = UIGraphicsImageRendererFormat(); cleanFormat.scale = rendered.scale; cleanFormat.opaque = true
        let cleaned = UIGraphicsImageRenderer(size: rendered.size, format: cleanFormat).image { renderer in
            image.draw(in: CGRect(origin: .zero, size: rendered.size))
            for block in document.blocks {
                ScreenshotRendering.drawRestoration(restorations[block.id], canvas: rendered.size, in: renderer.cgContext)
            }
        }
        XCTAssertTrue(try inkRowHeights(cleaned, threshold: 230).isEmpty,
                      "Resizing the restoration must not leave the old letters as gray outlines")
        let originalInk = try inkRowHeights(image)
        let translatedInk = try inkRowHeights(rendered)
        let pixelScale = CGFloat(try XCTUnwrap(rendered.cgImage).width) / CGFloat(try XCTUnwrap(image.cgImage).width)
        let measurements = "original ink: \(originalInk); translated ink: \(translatedInk); pixel scale: \(pixelScale); OCR title/body heights: \(title.originalLineHeight * size.height), \(body.originalLineHeight * size.height); font sizes: \(large.fontSize), \(small.fontSize)"
        let data = XCTAttachment(string: measurements); data.name = "真实Vision字号像素对照"; data.lifetime = .keepAlways; add(data)
        XCTAssertEqual(originalInk.count, 2)
        XCTAssertEqual(translatedInk.count, 2)
        for (original, translated) in zip(originalInk, translatedInk) {
            let expected = CGFloat(original) * pixelScale
            XCTAssertEqual(CGFloat(translated), expected, accuracy: max(1, expected * 0.20), measurements)
        }
        for (name, screenshot) in [("横屏原图-44与22字号", image),
                                    ("横屏背景恢复-无缩放残边", cleaned),
                                    ("横屏译图-保留标题正文比例", rendered)] {
            let attachment = XCTAttachment(image: screenshot)
            attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        }
    }

    /// Measure actual rendered pixels independently of the layout calculation.
    /// The fixture has two black text rows on white, with no borders or graphics.
    private func inkRowHeights(_ image: UIImage, threshold: UInt8 = 128) throws -> [Int] {
        let cgImage = try XCTUnwrap(image.cgImage)
        let width = cgImage.width, height = cgImage.height
        let rowBytes = (width + 15) / 16 * 16
        var pixels = [UInt8](repeating: 255, count: rowBytes * height)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: width, height: height,
                                                  bitsPerComponent: 8, bytesPerRow: rowBytes,
                                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var ranges: [ClosedRange<Int>] = []
        for row in 0..<height where pixels[(row * rowBytes)..<(row * rowBytes + width)].contains(where: { $0 < threshold }) {
            if let previous = ranges.last, row - previous.upperBound <= 3 {
                ranges[ranges.count - 1] = previous.lowerBound...row
            } else { ranges.append(row...row) }
        }
        return ranges.map { $0.upperBound - $0.lowerBound + 1 }.sorted(by: >)
    }

    private func signIn(_ session: ChatGPTSession) async throws {
        let attempt = try session.newAttempt(port: 54321, as: session.account.registrations.first)
        let answer = try XCTUnwrap(URLComponents(url: ChatGPTFixture.answer(to: attempt), resolvingAgainstBaseURL: false))
        let callback = try XCTUnwrap(attempt.callback(answer.path + "?" + (answer.percentEncodedQuery ?? ""))).get()
        try await session.complete(attempt, with: callback)
    }

    func testTheChatGPTSignInIsVerifiedRenewedOnceAndEndedOnlyWhenOpenAISaysSo() async throws {
        let server = ChatGPTFixture(), impostor = ChatGPTFixture()
        // A token signed with a key OpenAI does not publish is refused.
        let fooled = ChatGPTSession(keys: ServiceTestKeys(), defaults: defaults) { request in
            request.url == ChatGPTPlan.keysURL ? try await impostor.respond(to: request) : try await server.respond(to: request)
        }
        do { try await signIn(fooled); XCTFail("A foreign signature was accepted") } catch {}
        XCTAssertFalse(fooled.isSignedIn)

        let app = ChatGPTSession(keys: keys, defaults: defaults, transport: server.respond)
        server.scope = "openid"
        do { try await signIn(app); XCTFail("Signed in without plan access") } catch { XCTAssertTrue(error is ChatGPTSignInError) }
        XCTAssertFalse(app.isSignedIn)
        server.scope = ChatGPTPlan.scope
        server.lifetime = 60
        try await signIn(app)
        XCTAssertEqual(app.account.session?.registration.email, "reader@example.com")

        // Two requests at once, then the Share extension: one renewal for all.
        server.lifetime = 3600
        async let first = app.accessToken()
        async let second = app.accessToken()
        let tokens = try await [first, second]
        let share = ChatGPTSession(keys: keys, defaults: defaults, transport: server.respond)
        let shared = try await share.accessToken()
        XCTAssertEqual(Set(tokens + [shared]).count, 1)
        XCTAssertEqual(server.renewals, 1)

        server.lifetime = 60
        try await signIn(app)
        let offline = ChatGPTSession(keys: keys, defaults: defaults) { _ in throw URLError(.notConnectedToInternet) }
        do { _ = try await offline.accessToken(); XCTFail("Renewed without a network") } catch { XCTAssertEqual(error as? AIServiceError, .transport) }
        XCTAssertTrue(offline.isSignedIn, "A passing problem must not sign anyone out")
        server.refusesRenewal = true
        do { _ = try await app.accessToken(); XCTFail("Used a session that was ended") } catch { XCTAssertEqual(error as? AIServiceError, .chatGPTSignIn) }
        XCTAssertFalse(app.isSignedIn)
        XCTAssertEqual(app.account.registrations.count, 1, "Signing in again reuses the registration")
    }

    func testTranslationsUseTheChosenAppleAYOrImportedFont() async throws {
        defer { settings.overlayFont = .system }
        /// The fonts CoreText really draws a text with.
        func fonts(_ text: String) -> Set<String> {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: OverlayTypeface.font(20)]))
            return Set((CTLineGetGlyphRuns(line) as! [CTRun]).map { run in
                let attributes = CTRunGetAttributes(run) as! [String: Any]
                return CTFontCopyPostScriptName(attributes[kCTFontAttributeName as String] as! CTFont) as String
            })
        }
        for (rounded, name) in [(false, "AtlanYueySansSC-SemiBold"), (true, "AtlanYueySansRSC-SemiBold")] {
            settings.overlayFont = .atlanYuey(rounded: rounded)
            XCTAssertEqual(fonts("你好，世界 Hello 123"), [name])
            let korean = fonts("한국어")
            XCTAssertFalse(korean.contains(name) || korean.contains("LastResort"), "Missing characters come from the system: \(korean)")
        }

        // A dense page must not become slow with a large font file.
        let blocks = (0..<40).map { index in
            RecognizedBlock(id: UUID(), original: "Line", translation: "第\(index)处译文，字数不多也不少，应该很快排好。",
                boundingBox: CGRect(x: 0.05 + 0.5 * Double(index % 2), y: 0.95 - 0.045 * Double(index / 2), width: 0.4, height: 0.03), confidence: 1, sourceLineHeight: 0.015)
        }
        let canvas = CGSize(width: 390, height: 844)
        func seconds(_ font: OverlayFont) -> Double {
            settings.overlayFont = font
            let start = CFAbsoluteTimeGetCurrent()
            _ = UIGraphicsImageRenderer(size: canvas).image { renderer in
                let layouts = ScreenshotRendering.textLayouts(for: blocks, canvasSize: canvas, textScale: 1)
                for block in blocks { ScreenshotRendering.drawText(block.translation, layout: layouts[block.id]!, lettering: Lettering(fill: [0, 0, 0], outline: [1, 1, 1]), isRTL: false, in: renderer.cgContext) }
            }
            return CFAbsoluteTimeGetCurrent() - start
        }
        let choices: [OverlayFont] = [.system, .atlanYuey(rounded: false), .atlanYuey(rounded: true)]
        let first = choices.map(seconds), again = choices.map(seconds)
        let speed = XCTAttachment(string: "40 texts; system, AtlanYuey Sans, R\nfirst: \(first)\nagain: \(again)")
        speed.name = "字体排版耗时"; speed.lifetime = .keepAlways; add(speed)
        XCTAssertLessThan(again[1...].max()!, again[0] * 4 + 0.1, "\(first) \(again)")

        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let file = temporary.appendingPathComponent("My: Font \(UUID().uuidString.prefix(6)).ttf"), broken = temporary.appendingPathComponent("Broken.ttf")
        try FileManager.default.copyItem(at: XCTUnwrap(OverlayTypeface.atlanYueyFile(rounded: true)), to: file)
        try Data("not a font".utf8).write(to: broken)
        XCTAssertThrowsError(try ImportedFonts.add(broken))
        let added = try ImportedFonts.add(file)
        XCTAssertTrue(ImportedFonts.faces().contains { $0.font == added })
        XCTAssertFalse(ImportedFonts.faces().contains { $0.file == "Broken.ttf" })
        settings.overlayFont = added
        XCTAssertEqual(fonts("你好"), ["AtlanYueySansRSC-SemiBold"])
        XCTAssertEqual(AppSettings(defaults: defaults, keyStore: keys).overlayFont, added, "The choice is kept")
        try ImportedFonts.remove(file.lastPathComponent)
        settings.reloadOverlayFont()
        XCTAssertEqual(OverlayTypeface.font(20), .systemFont(ofSize: 20, weight: .semibold), "A deleted file leaves the system font")

        let chinese = await Task.detached { AppleFonts.writing("请保留原来的排版", language: "zh-Hans") }.value
        let english = await Task.detached { AppleFonts.writing("Keep the layout", language: "en") }.value
        let list = XCTAttachment(string: "zh-Hans\n" + chinese.map { "\($0.name) \($0.id) \($0.needsDownload)" }.joined(separator: "\n") + "\n\nen\n" + english.map { "\($0.name) \($0.id) \($0.needsDownload)" }.joined(separator: "\n"))
        list.name = "苹果字体列表"; list.lifetime = .keepAlways; add(list)
        let downloads = chinese.filter(\.needsDownload)
        XCTAssertGreaterThan(downloads.count, 10, "Apple offers many Chinese fonts for download")
        // Apple's server decides whether this works, so it is only recorded.
        if let kaiti = downloads.first(where: { $0.id.hasPrefix("STKaiti") }) {
            let answered = XCTestExpectation(description: "download")
            let download = Task {
                let usable = await AppleFonts.activate(kaiti.id)
                answered.fulfill()
                return usable
            }
            var result = "no answer"
            if await XCTWaiter().fulfillment(of: [answered], timeout: 90) == .completed { result = await download.value ? "usable" : "failed" }
            if result == "usable" {
                settings.overlayFont = .apple(kaiti.id)
                XCTAssertEqual(fonts("你好"), [kaiti.id])
            }
            let note = XCTAttachment(string: kaiti.id + ": " + result)
            note.name = "苹果字体下载"; note.lifetime = .keepAlways; add(note)
        }
        let pingFang = try XCTUnwrap(chinese.first { $0.id.hasPrefix("PingFangSC") })
        XCTAssertGreaterThan(english.count, 20)
        settings.overlayFont = .apple(pingFang.id)
        XCTAssertEqual(fonts("你好"), [pingFang.id])
    }

    func testChineseFullScreenAndSettingsSnapshots() async throws {
        settings.interfaceLanguage = .simplifiedChinese
        try await attach(Color.black.overlay { ProcessingEdgeGlow() }, name: "处理中-彩色边缘提示")
        try await attach(NavigationStack {
            AIRequestOptionsView(options: .constant(AIRequestOptions(preset: .deepSeekFast, bodyJSON: #"{"temperature":0.2}"#)))
        }.environmentObject(settings).environment(\.locale, settings.interfaceLocale), name: "中文-模型预设与自定义参数")
        try await attach(LazyVGrid(columns: Array(repeating: GridItem(), count: 5), spacing: 12) {
            ForEach(AIProviderPreset.allCases) { preset in
                VStack { ProviderIcon(preset: preset).frame(width: 32, height: 32); Text(preset.name).font(.caption2).lineLimit(1) }
            }
        }.padding().preferredColorScheme(.dark), name: "服务商品牌标志-完整显示")
        try await attach(NavigationStack { ServicePresetPicker() }.environmentObject(settings).environment(\.locale, settings.interfaceLocale), name: "中文-选择服务商")

        executionTimeAllowance = 120
        settings.interfaceLanguage = .simplifiedChinese
        settings.source = .english; settings.target = .chinese
        let fixture = snapshotFixture()
        let provider = service("本地测试替身")
        try settings.saveService(provider, keyReplacement: nil)
        try settings.selectService(provider.id, for: .translation)
        settings.grantConsent(for: .translation)
        var injected = services(fixture.blocks)
        injected.aiTranslation = { blocks, _, _, _, _ in
            Dictionary(uniqueKeysWithValues: blocks.map { ($0.id, fixture.translations[$0.id]!) })
        }
        let state = AppState(settings: settings, history: HistoryStore(), services: injected)
        state.process(fixture.image)
        for _ in 0..<100 where state.phase != .ready { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(state.phase, .ready)
        XCTAssertEqual(state.document?.blocks.count, fixture.blocks.count)
        try settings.removeService(provider.id)
        try await attach(TranslationResultView().environmentObject(state).environmentObject(settings).environmentObject(state.history), name: "中文-全屏结果-无导航栏与底栏")
        let original = XCTAttachment(image: fixture.image)
        original.name = "中文-译图-原图"; original.lifetime = .keepAlways; add(original)
        for (rounded, name) in [(false, "黑体"), (true, "圆体")] {
            settings.overlayFont = .atlanYuey(rounded: rounded)
            let document = try XCTUnwrap(state.document)
            let image = XCTAttachment(image: ScreenshotRendering.translatedImage(document, palette: ScreenshotRendering.palette(for: document), textScale: 1))
            image.name = "中文-译图-AY-" + name; image.lifetime = .keepAlways; add(image)
        }
        try await attach(NavigationStack { OverlayFontView() }.environmentObject(settings).environment(\.locale, settings.interfaceLocale), name: "中文-译文字体")
        settings.overlayFont = .system
        try await attach(NavigationStack { SettingsView() }.environmentObject(settings).environmentObject(state.history).environment(\.locale, settings.interfaceLocale), name: "中文-设置")
        try await attach(NavigationStack { SettingsView() }.environmentObject(settings).environmentObject(state.history).environment(\.locale, settings.interfaceLocale).preferredColorScheme(.dark), name: "中文-深色设置")
        let a = SavedAIService(name: "DeepSeek 日常翻译", preset: .deepSeek, configuration: .init(baseURL: AIProviderPreset.deepSeek.baseURL, model: "deepseek-v4-flash"))
        let b = SavedAIService(name: "Gemini 图像识别", preset: .gemini, configuration: .init(baseURL: AIProviderPreset.gemini.baseURL, model: "gemini-3.8-flash"))
        try settings.saveService(a, keyReplacement: nil); try settings.saveService(b, keyReplacement: nil)
        for service in [a, b] { settings.grantConsent(for: .translation, service: service) }
        try settings.setChain([a.id, b.id], for: .translation)
        try await attach(NavigationStack { EngineSelectionView(profile: .translation) }.environmentObject(settings).environment(\.locale, settings.interfaceLocale), name: "中文-翻译使用顺序")
        try await attach(NavigationStack { AIServicesView() }.environmentObject(settings).environment(\.locale, settings.interfaceLocale).preferredColorScheme(.dark), name: "中文-多服务管理")
        try await attach(NavigationStack { AIServiceEditor(service: b) }.environmentObject(settings).environment(\.locale, settings.interfaceLocale).preferredColorScheme(.dark), name: "中文-自定义服务名称与接口")
        let plan = SavedAIService(preset: .chatGPT, configuration: .init(baseURL: AIProviderPreset.chatGPT.baseURL, model: ""))
        let server = ChatGPTFixture()
        settings.chatGPT = ChatGPTSession(keys: ServiceTestKeys(), defaults: defaults, transport: server.respond)
        try await attach(NavigationStack { ServiceEditor(service: plan) }.environmentObject(settings).environment(\.locale, settings.interfaceLocale), name: "中文-ChatGPT-未登录")
        try await signIn(settings.chatGPT)
        try await attach(NavigationStack { ServiceEditor(service: plan) }.environmentObject(settings).environment(\.locale, settings.interfaceLocale).preferredColorScheme(.dark), name: "中文-ChatGPT-已登录")
        state.closeResult()
        // The pictures of the READMEs, in each README's language.
        let onboarded = UserDefaults.standard.object(forKey: "hasCompletedOnboarding")
        UserDefaults.standard.set(true, forKey: "hasCompletedOnboarding")
        defer { UserDefaults.standard.set(onboarded, forKey: "hasCompletedOnboarding") }
        for service in [a, b] {
            var plain = service
            plain.name = service.preset.name
            try settings.saveService(plain, keyReplacement: nil)
        }
        settings.source = .automatic
        settings.overlayFont = .atlanYuey(rounded: true)
        for (language, target) in [(InterfaceLanguage.simplifiedChinese, AppLanguage.chinese), (.english, .english), (.spanish, .spanish), (.japanese, .japanese), (.korean, .korean)] {
            settings.interfaceLanguage = language; settings.target = target
            func picture(_ content: some View, _ name: String) async throws {
                try await attach(content.environmentObject(settings).environmentObject(state).environmentObject(state.history)
                    .environment(\.locale, settings.interfaceLocale), name: "README-\(language.rawValue)-\(name)")
            }
            try settings.setChain([], for: .translation)
            try await picture(ContentView(), "home")
            try await picture(NavigationStack { OverlayFontView() }, "font")
            try await picture(NavigationStack { ServicePresetPicker() }, "providers")
            try settings.setChain([a.id, b.id], for: .translation)
            try await picture(NavigationStack { EngineSelectionView(profile: .translation) }, "order")
        }
        settings.overlayFont = .system
    }

    private func snapshotFixture() -> (image: UIImage, blocks: [RecognizedBlock], translations: [UUID: String]) {
        let lines: [(String, String, CGFloat, CGFloat)] = [
            ("A clearer view", "看见，即理解", 110, 30),
            ("Translate with context, keep the layout.", "理解上下文，保留原有布局。", 178, 16),
            ("On-device by default:", "默认在设备本地处理", 290, 23),
            ("Free. No account. No ads.", "免费使用，无需账号，没有广告。", 344, 16),
            ("Your providers, your choice:", "服务由你自由选择", 592, 24),
            ("Keep multiple AI services ready.", "保存多个 AI 服务，随点随用。", 650, 16)
        ]
        var blocks: [RecognizedBlock] = [], translations: [UUID: String] = [:]
        let image = UIGraphicsImageRenderer(size: CGSize(width: 390, height: 844)).image { renderer in
            UIColor.white.setFill(); renderer.fill(CGRect(x: 0, y: 0, width: 390, height: 844))
            UIColor(red: 0.05, green: 0.12, blue: 0.22, alpha: 1).setFill()
            renderer.fill(CGRect(x: 0, y: 480, width: 390, height: 364))
            for (original, translated, y, size) in lines {
                let font = UIFont.systemFont(ofSize: size, weight: .medium)
                let rect = CGRect(x: 24, y: y, width: 342, height: size * 1.5)
                (original as NSString).draw(in: rect, withAttributes: [
                    .font: font,
                    .foregroundColor: y < 480 ? UIColor.black : UIColor.white
                ])
                let block = RecognizedBlock(id: UUID(), original: original, translation: original,
                    boundingBox: CGRect(x: rect.minX / 390, y: 1 - rect.maxY / 844, width: rect.width / 390, height: rect.height / 844), confidence: 1,
                    sourceLineHeight: font.lineHeight / 844)
                blocks.append(block); translations[block.id] = translated
            }
        }
        return (image, blocks, translations)
    }

    private var scene: UIWindowScene? { UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first }

    @discardableResult private func attach<Content: View>(_ content: Content, name: String, size: CGSize = CGSize(width: 390, height: 844)) async throws -> UIImage {
        // Hosting in a real window also captures List/Form/NavigationStack, whose
        // UIKit-backed views aren't drawn by SwiftUI's ImageRenderer.
        let scene = try XCTUnwrap(scene), previousWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        let host = UIHostingController(rootView: content)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previousWindow?.makeKeyAndVisible() }
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(250))
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
        var drawn = false
        let image = renderer.image { _ in drawn = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        XCTAssertTrue(drawn, "The native window must render successfully for interface review")
        let attachment = XCTAttachment(image: image)
        attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
        return image
    }
}

@MainActor
private final class SampledBottomPan: UIPanGestureRecognizer {
    var point = CGPoint.zero
    var movement = CGPoint.zero
    var speed = CGPoint.zero
    override func location(in view: UIView?) -> CGPoint { point }
    override func translation(in view: UIView?) -> CGPoint { movement }
    override func velocity(in view: UIView?) -> CGPoint { speed }
}

@MainActor
private final class ServiceTestKeys: APIKeyStoring {
    private var values: [APIKeySlot: String] = [:]
    var sharedWrites = 0
    var failServiceWrites = false
    func read(_ slot: APIKeySlot) throws -> String { values[slot] ?? "" }
    func save(_ key: String, for slot: APIKeySlot) throws {
        if slot == .sharedPreferences { sharedWrites += 1 }
        if case .service = slot, failServiceWrites { throw KeychainError(status: -25308) }
        values[slot] = key
    }
}

@MainActor
private final class MemoryCloudSettings: CloudKeyValueStoring {
    var values: [String: Any] = [:]
    var dictionaryRepresentation: [String: Any] { values }
    var syncCalls = 0
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func synchronize() -> Bool { syncCalls += 1; return true }
}
