import SwiftUI
import Translation
import UIKit

struct TranslationResultView: View {
    var onClose: (() -> Void)? = nil
    /// Set by the Share extension: leave the overlay and open the app itself.
    var onOpenApp: (() -> Void)? = nil
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var mode: ResultDisplayMode = .overlay
    @State private var selectedBlock: RecognizedBlock?
    @State private var showsSettings = false
    @State private var showsNotice = false
    @State private var resetZoom = UUID()
    @State private var bannerMessage: String?
    @State private var palette: [UUID: SampledColor] = [:]
    @State private var restorations: [UUID: ScreenshotRendering.RestoredRegion] = [:]
    @State private var imageZoom: CGFloat = 1
    @State private var isClosing = false
    @State private var showsRecovery = false
    @State private var settingsAfterRecovery = false
    /// Regions of this page whose colours and background are ready.
    @State private var prepared = PreparedRegions()
    private struct PreparedRegions { var document: UUID?; var ids: Set<UUID> = [] }
    private struct NeededRegions: Equatable { let document: UUID; let ids: [UUID] }
    /// The regions this page needs prepared. While a translation is on its way
    /// any region may turn out to need it; afterwards only those that are drawn.
    private var neededRegions: NeededRegions? {
        guard [.translating, .preparing, .ready].contains(appState.phase), let document = appState.document else { return nil }
        return NeededRegions(document: document.id, ids: document.blocks.filter {
            appState.phase == .ready ? $0.shouldOverlay(showUnchanged: settings.showsUnchangedText) : $0.placement == .overlay
        }.map(\.id))
    }
    private var missingRegions: [UUID] {
        guard let needed = neededRegions else { return [] }
        return prepared.document == needed.document ? needed.ids.filter { !prepared.ids.contains($0) } : needed.ids
    }

    private var showsImage: Bool { appState.displayedDocument != nil && (mode != .text || appState.document == nil) }
    private var preparingImage: Bool { appState.phase == .ready && !missingRegions.isEmpty }
    private var processing: Bool { appState.isProcessing || preparingImage }
    private var usesRootDismissGesture: Bool { !processing && !showsImage && mode != .text && imageZoom <= 1.01 }

    var body: some View {
        let requestID = appState.appleRequestID
        GeometryReader { geometry in
            ZStack(alignment: .bottomTrailing) {
                // Before the shared image arrives, keep the host visible. An
                // opaque black loading canvas was the flash after screenshot.
                if appState.hasSourceImage || (appState.phase != .idle && appState.phase != .loading) { Color.black }
                else { Color.clear }
                resultContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if processing { ProcessingEdgeGlow() }
                // Questions and notes sit near the bottom, clear of the
                // Dynamic Island and the status area at the top.
                if appState.phase == .awaitingAssist {
                    assistPrompt
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.horizontal, 24)
                        .padding(.bottom, max(geometry.safeAreaInsets.bottom, 8) + 84)
                }
                VStack(alignment: .leading, spacing: 8) {
                    if let bannerMessage {
                        Text(verbatim: bannerMessage).font(.footnote).lineLimit(2)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .glassEffect(.regular, in: Capsule())
                            .allowsHitTesting(false)
                    }
                    status
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.leading, 14).padding(.trailing, 130)
                .padding(.bottom, max(geometry.safeAreaInsets.bottom, 8) + 14)
                controls
                    .padding(.trailing, 12)
                    .padding(.bottom, max(geometry.safeAreaInsets.bottom, 8) + 6)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("result.canvas")
            .accessibilityValue(Text(processing ? "Processing…" : "Ready"))
            .simultaneousGesture(DragGesture(minimumDistance: 45).onEnded { value in
                // The image handles its own drag to avoid competing parent and
                // child recognizers. This fallback also lets loading/error
                // screens be dismissed from their bottom margin.
                if usesRootDismissGesture,
                   value.startLocation.y > geometry.size.height - 110,
                   value.translation.height < -100,
                   abs(value.translation.width) < abs(value.translation.height) * 0.65 {
                    close()
                }
            }, including: usesRootDismissGesture ? .all : .subviews)
        }
        .ignoresSafeArea()
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .environment(\.locale, settings.interfaceLocale)
        .translationTask(appState.translationConfiguration) { session in
            await appState.translate(using: session, processID: requestID)
        }
        .sheet(item: $selectedBlock) { block in
            TextDetailSheet(block: block, isRTL: appState.document?.target.isRightToLeft ?? false)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showsSettings) {
            NavigationStack {
                SettingsView().toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { showsSettings = false } }
                }
            }
        }
        .sheet(isPresented: $showsRecovery, onDismiss: {
            if settingsAfterRecovery && !isClosing { showsSettings = true }
            settingsAfterRecovery = false
        }) {
            if case .failed(let message) = appState.phase {
                failureView(message).presentationDetents([.medium, .large])
            }
        }
        .task(id: appState.fallbackMessage) {
            // "Switched to …": shown for a few seconds, kept in the note.
            bannerMessage = appState.fallbackMessage
            guard bannerMessage != nil else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            bannerMessage = nil
        }
        .alert("Recognition Note", isPresented: $showsNotice) { Button("OK", role: .cancel) {} } message: {
            Text(settings.text(appState.notice ?? ""))
        }
        .onChange(of: appState.document?.id, initial: true) { _, _ in
            palette = [:]
            restorations = [:]
            prepared = PreparedRegions()
            imageZoom = 1
            guard appState.document != nil else { return }
            mode = settings.defaultResultMode
        }
        // Vision/model decoding and inpainting must not allocate their largest
        // buffers at the same time inside the Share extension: this waits until
        // recognition has finished.
        .task(id: neededRegions) { await prepareRegions() }
        .onChange(of: preparingImage, initial: true) { _, preparing in
            guard appState.phase == .ready, let id = appState.document?.id else { return }
            if preparing { appState.beginRendering(id: id) } else { appState.finishRendering(id: id) }
        }
    }

    /// Make the colours and backgrounds a few regions at a time. One task does
    /// them all: restarting it through its `id` for every step looks simpler,
    /// but SwiftUI drops the third change of an id within one frame, and on a
    /// fast device the remaining regions were then never prepared.
    private func prepareRegions() async {
        while !Task.isCancelled, let document = appState.document {
            let missing = missingRegions
            guard !missing.isEmpty else { return }
            let portion = Array(missing.prefix(ProcessingMemory.isExtension ? 2 : 6))
            async let patches = ScreenshotRendering.restorationsAsync(for: document, regions: Set(portion))
            let sampled = portion.allSatisfy { palette[$0] != nil } ? palette : await ScreenshotRendering.paletteAsync(for: document)
            let restored = await patches
            guard !Task.isCancelled, appState.document?.id == document.id else { return }
            palette = sampled
            restorations = ScreenshotRendering.retaining(restorations, and: restored)
            if prepared.document != document.id { prepared = PreparedRegions(document: document.id) }
            prepared.ids.formUnion(portion)
            // State of a view that has gone no longer changes.
            guard missingRegions != missing else { return }
        }
    }

    private var assistPrompt: some View {
        VStack(spacing: 12) {
            Text("On-device recognition may be incomplete here. Use AI to help?")
                .font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("On-Device Only") { appState.resolveAssist(useAI: false) }.buttonStyle(.bordered)
                Button("Use AI") { appState.resolveAssist(useAI: true) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(maxWidth: 420)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
    }

    /// One block of figures in the menu: a heading and its rows.
    private struct InfoGroup: Identifiable {
        let id: String
        let title: String
        let rows: [String]
    }

    /// Timing and token use of this result, listed directly in the menu:
    /// input and output tokens on their own rows, cost in the heading.
    private var infoGroups: [InfoGroup] {
        var groups: [InfoGroup] = []
        let language = settings.interfaceLanguage
        if appState.recognitionSeconds > 0 {
            groups.append(InfoGroup(id: "time", title: settings.text("Time"), rows: [
                AppLocalization.formatted("Recognition %.2f s", appState.recognitionSeconds, language: language),
                AppLocalization.formatted("Translation %.2f s", appState.translationSeconds, language: language)
            ]))
        }
        func usage(_ id: String, _ label: String, _ entry: UsageReport.Line) {
            guard !entry.usage.isEmpty else { return }
            var title: String = settings.text(label) + " · " + entry.services.joined(separator: " → ")
            if entry.priced {
                let amount: String = entry.cost.formatted(.number.precision(.fractionLength(0...4)))
                title += " · " + entry.symbol + amount
            }
            groups.append(InfoGroup(id: id, title: title, rows: [
                AppLocalization.formatted("Input %@ tokens", entry.usage.input.formatted(), language: language),
                AppLocalization.formatted("Output %@ tokens", entry.usage.output.formatted(), language: language)
            ]))
        }
        usage("ocr", "Usage · OCR", appState.usageReport.recognition)
        usage("translation", "Usage · Translation", appState.usageReport.translation)
        return groups
    }

    @ViewBuilder private var resultContent: some View {
        if let document = appState.displayedDocument, appState.phase != .awaitingConsent {
            if mode == .text && appState.document != nil {
                FullTextContent(document: document).contentMargins(.bottom, 90)
            } else {
                ZoomableScreenshot(document: document, showsOriginal: mode == .original, prepared: processing ? prepared.ids : nil, appearance: settings.appearance,
                                   textScale: settings.overlayTextScale, fontRevision: settings.overlayFontRevision, showUnchanged: settings.showsUnchangedText, allowsTextDetails: settings.showsTextDetailsOnTap, palette: palette, restorations: restorations, resetZoom: resetZoom,
                                   zoomChanged: { imageZoom = $0 }, allowsDismiss: !processing, dismissAction: { if !processing { close() } }) { selectedBlock = $0 }
                    .id(document.id)
            }
        } else {
            switch appState.phase {
            case .awaitingConsent: consentView
            case .failed(let message): failureView(message)
            case .idle: EmptyView()
            default: ProgressView()
            }
        }
    }

    /// What is being done, or what went wrong, over the picture.
    @ViewBuilder private var status: some View {
        if let document = appState.displayedDocument {
            switch appState.phase {
            case .ready where preparingImage: progress("Preparing image…")
            case .failed:
                Button { showsRecovery = true } label: {
                    Label("Translation incomplete · Original preserved", systemImage: "exclamationmark.circle")
                        .font(.footnote).padding(.horizontal, 12).padding(.vertical, 8)
                }.buttonStyle(.plain).glassEffect(.regular.interactive(), in: Capsule())
            case .loading, .reading, .translating, .preparing:
                progress(appState.phase == .reading ? "Reading screen…" : "Translating…", target: document.target.nativeName)
            default: EmptyView()
            }
        }
    }

    private func progress(_ text: LocalizedStringKey, target: String? = nil) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).font(.footnote)
            if let target { Text(verbatim: "→ " + target).font(.footnote.weight(.medium)) }
        }
        .lineLimit(1)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .glassEffect(.regular, in: Capsule())
        .allowsHitTesting(false)
    }

    private var controls: some View {
        HStack(spacing: 2) {
            if appState.document != nil {
                Menu {
                    resultMenu
                } label: {
                    Image(systemName: mode == .original ? "text.viewfinder" : "rectangle.on.rectangle").floatingResultIcon()
                } primaryAction: {
                    mode = mode == .original ? .overlay : .original
                }
                .menuOrder(.fixed)
                .accessibilityLabel(LocalizedStringKey(mode == .original ? "Show Translation" : "Show Original"))
                .accessibilityHint("Touch and hold for copy, engines and settings")
                .accessibilityIdentifier("result.original")
            } else {
                Menu { resultMenu } label: { Image(systemName: "ellipsis").floatingResultIcon() }
                    .menuOrder(.fixed)
                    .accessibilityLabel("More Actions").accessibilityIdentifier("result.more")
            }
            Button(action: close) { Image(systemName: "xmark").floatingResultIcon() }
                .accessibilityLabel("Close").accessibilityIdentifier("result.close")
        }
        .padding(3)
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Capsule())
    }

    /// Top to bottom as written (the menus keep this order): the figures for
    /// this result first, copy last, nearest the finger.
    @ViewBuilder private var resultMenu: some View {
        ForEach(infoGroups) { group in
            Section(group.title) { ForEach(group.rows, id: \.self) { Text(verbatim: $0) } }
        }
        Section {
            if let onOpenApp { Button("Open AY Translate", systemImage: "arrow.up.forward.app") { onOpenApp() } }
            if appState.notice != nil { Button("Recognition Note", systemImage: "info.circle") { showsNotice = true } }
            if case .failed = appState.phase {
                Button("Translation Details", systemImage: "exclamationmark.circle") { showsRecovery = true }
                Button("Try Again", systemImage: "arrow.clockwise") { appState.retry() }
            }
        }
        Section {
            Menu {
                ForEach(AppLanguage.targetLanguages) { language in
                    Button(language.nativeName) { settings.target = language; appState.retry() }
                }
            } label: { Label("Target Language", systemImage: "globe") }
            if let document = appState.document {
                Button(LocalizedStringKey(mode == .text ? "Translated" : "Full Text"), systemImage: "text.alignleft") { mode = mode == .text ? .overlay : .text }
                Menu {
                    Button("Copy Translation") { UIPasteboard.general.string = document.translatedText }
                    Button("Copy Original") { UIPasteboard.general.string = document.originalText }
                } label: { Label("Copy", systemImage: "doc.on.doc") }
            }
        }
    }

    private func close() {
        guard !isClosing else { return }
        isClosing = true
        appState.closeResult()
        if let onClose { onClose() } else { dismiss() }
    }

    private var consentView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Label("Use your selected AI service?", systemImage: "cloud").font(.title2.bold())
                Text("Only the AI engines you selected send data. Your provider may charge for requests and apply its own retention policy.")
                ForEach(appState.consentDestinations, id: \.self) { Text($0).font(.callout.weight(.medium)) }
                Text("Permission is remembered for this endpoint and model. You can revoke it in Privacy settings.").font(.footnote).foregroundStyle(.secondary)
                Button("Continue with AI") { appState.allowCloudProcessing() }.buttonStyle(.borderedProminent)
                Button("Use Free Apple Engines") { appState.useAppleEngines() }.buttonStyle(.bordered)
            }.padding(28).padding(.vertical, 70)
        }.background(Color(uiColor: .systemBackground))
    }

    private func failureView(_ message: String) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.secondary)
                Text(settings.text(message)).font(.headline).multilineTextAlignment(.center)
                if appState.hasSourceImage {
                    Button("Try Again") { showsRecovery = false; appState.retry() }.buttonStyle(.borderedProminent)
                    Button("Use Free Apple Engines") { showsRecovery = false; appState.useAppleEngines() }
                }
                if appState.document != nil {
                    Button("Read Recognized Text") { showsRecovery = false; mode = .text; appState.viewRecognizedText() }
                }
                Button("Configure Engines") {
                    if showsRecovery { settingsAfterRecovery = true; showsRecovery = false }
                    else { showsSettings = true }
                }
            }.padding(30).padding(.vertical, 70)
        }.background(Color(uiColor: .systemBackground))
    }
}

private extension Image {
    func floatingResultIcon() -> some View {
        self.font(.system(size: 17, weight: .medium))
            .foregroundStyle(.primary).frame(width: 44, height: 44).contentShape(Rectangle())
    }
}

private struct ProcessingView: View {
    let phase: AppState.Phase
    let completed: Int
    let total: Int
    var body: some View {
        VStack(spacing: 18) {
            if phase == .translating && total > 0 {
                ProgressView(value: Double(completed), total: Double(total)).frame(width: 180)
            } else { ProgressView().controlSize(.large) }
            Text(LocalizedStringKey(phase == .reading ? "Reading screen…" : "Translating…")).font(.title3.weight(.semibold))
            Text(LocalizedStringKey(phase == .reading ? "Finding text and its position" : "Preserving meaning and the original layout"))
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

private struct ZoomableScreenshot: View {
    let document: TranslationDocument
    let showsOriginal: Bool
    /// Set while the page is still being made: show only these regions.
    let prepared: Set<UUID>?
    let appearance: TranslationAppearance
    let textScale: Double
    /// Not read here: a new value means the shared typeface has changed, and
    /// everything has to be measured and drawn again.
    let fontRevision: Int
    let showUnchanged: Bool
    let allowsTextDetails: Bool
    let palette: [UUID: SampledColor]
    let restorations: [UUID: ScreenshotRendering.RestoredRegion]
    let resetZoom: UUID
    let zoomChanged: (CGFloat) -> Void
    let allowsDismiss: Bool
    let dismissAction: () -> Void
    let select: (RecognizedBlock) -> Void

    var body: some View {
        GeometryReader { proxy in
            let fitted = ImageViewport.fittedSize(image: document.image.size, container: proxy.size)
            let layouts = ScreenshotRendering.textLayouts(for: document.blocks, canvasSize: fitted, textScale: textScale)
            let overlays = document.blocks.filter { $0.shouldOverlay(showUnchanged: showUnchanged && prepared == nil) && prepared?.contains($0.id) != false }
            let kept = OverlayArrangement.kept(document.blocks, drawn: Set(overlays.filter { layouts[$0.id]?.canRender == true }.map(\.id)))
            NativeZoomScroll(size: fitted, resetID: resetZoom, zoomChanged: zoomChanged, allowsDismiss: allowsDismiss, dismissAction: dismissAction) {
                ZStack(alignment: .topLeading) {
                    Image(uiImage: document.image).resizable().frame(width: fitted.width, height: fitted.height)
                    if !showsOriginal {
                        Canvas { context, _ in
                            context.withCGContext { cg in
                                for block in overlays {
                                    guard let layout = layouts[block.id] else { continue }
                                    guard layout.canRender else { continue }
                                    if appearance == .natural {
                                        ScreenshotRendering.drawRestoration(restorations[block.id], keeping: kept, canvas: fitted, in: cg)
                                    } else if appearance == .readable {
                                        cg.setFillColor(UIColor.black.cgColor)
                                        cg.fill(layout.sourceRect.insetBy(dx: -layout.coverPadding, dy: -layout.coverPadding))
                                    }
                                }
                            }
                        }.frame(width: fitted.width, height: fitted.height).allowsHitTesting(false)
                        ForEach(overlays) { block in
                            if let layout = layouts[block.id] {
                            OverlayTextView(block: block, layout: layout, canvasSize: fitted, appearance: appearance, isRTL: document.target.isRightToLeft, textScale: textScale, fontRevision: fontRevision, color: palette[block.id] ?? SampledColor(red: 1, green: 1, blue: 1), restoration: restorations[block.id]) { select(block) }
                                .allowsHitTesting(allowsTextDetails)
                            }
                        }
                    }
                }.frame(width: fitted.width, height: fitted.height)
            }
        }
    }
}

private struct OverlayTextView: View {
    let block: RecognizedBlock
    let layout: ScreenshotRendering.TextLayout
    let canvasSize: CGSize
    let appearance: TranslationAppearance
    let isRTL: Bool
    let textScale: Double
    let fontRevision: Int
    let color: SampledColor
    let restoration: ScreenshotRendering.RestoredRegion?
    let onTap: () -> Void

    var body: some View {
        let drawingRect = layout.textRect.insetBy(dx: -layout.fontSize * 0.08, dy: -layout.fontSize * 0.08)
        Canvas { context, _ in
            guard layout.canRender else { return }
            context.withCGContext { cg in
                cg.translateBy(x: -drawingRect.minX, y: -drawingRect.minY)
                ScreenshotRendering.drawText(block.translation, layout: layout,
                    lettering: ScreenshotRendering.lettering(for: block, on: color, appearance: appearance), isRTL: isRTL, in: cg)
            }
        }
        .frame(width: drawingRect.width, height: drawingRect.height)
        .contentShape(Rectangle())
        .position(x: drawingRect.midX, y: drawingRect.midY)
        .onTapGesture(perform: onTap)

        .accessibilityLabel("\(block.original), \(block.translation)")
        .accessibilityHint("Tap to read and copy the full translation")
    }

    @ViewBuilder private var background: some View {
        switch appearance {
        case .natural: Color(red: color.red, green: color.green, blue: color.blue)
        case .readable: Color.black.opacity(0.88)
        case .minimal: Color.clear
        }
    }
}

private struct TextDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let block: RecognizedBlock
    let isRTL: Bool
    var body: some View {
        NavigationStack {
            Form {
                Section("Original") {
                    Text(block.original).textSelection(.enabled)
                    Button("Copy Original") { UIPasteboard.general.string = block.original }
                }
                Section("Translation") {
                    Text(block.translation).textSelection(.enabled).frame(maxWidth: .infinity, alignment: isRTL ? .trailing : .leading)
                        .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight)
                    Button("Copy Translation") { UIPasteboard.general.string = block.translation }
                }
            }
            .navigationTitle("Full Translation").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct FullTextContent: View {
    let document: TranslationDocument
    var body: some View {
        List {
            Section("Original") { Text(document.originalText).textSelection(.enabled) }
            Section("Translation") {
                Text(document.translatedText).textSelection(.enabled)
                    .environment(\.layoutDirection, document.target.isRightToLeft ? .rightToLeft : .leftToRight)
            }
        }
    }
}
