import CoreText
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Chooses the typeface translations are drawn in: Apple's fonts, AtlanYuey
/// Sans, or font files the user adds.
struct OverlayFontView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var imported: [ImportedFonts.Face] = []
    @State private var importing = false
    @State private var error: String?

    var body: some View {
        list
            .navigationTitle("Translation Font").navigationBarTitleDisplayMode(.inline)
            .onAppear { imported = ImportedFonts.faces() }
            #if !SCREEN_TRANSLATE_SHARE_EXTENSION
            .fileImporter(isPresented: $importing, allowedContentTypes: [.font], allowsMultipleSelection: true, onCompletion: add)
            #endif
            .alert("Could Not Import Font", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { error = nil }
            } message: { Text(settings.text(error ?? "")) }
    }

    private var list: some View {
        List {
            Section {
                row(.system, name: settings.text("System Default"))
                if case .apple = settings.overlayFont, let name = OverlayTypeface.name(settings.overlayFont) { row(settings.overlayFont, name: name) }
                NavigationLink("More Apple Fonts") { AppleFontList() }.accessibilityIdentifier("font.more")
            } header: { Text("Apple Fonts") }
            Section {
                row(.atlanYuey(rounded: false), name: "AtlanYuey Sans")
                row(.atlanYuey(rounded: true), name: "AtlanYuey Sans R")
                Link("AY-Fonts on GitHub", destination: URL(string: "https://github.com/AtlanYuey/AY-Fonts")!)
            } header: { Text(verbatim: "AY-Fonts") } footer: {
                Text("The Simplified Chinese edition is built in; R is the rounded design. Download other regions or weights from GitHub and import them below.")
            }
            Section {
                ForEach(imported) { face in
                    row(face.font, name: face.name)
                        .swipeActions { Button("Delete", role: .destructive) { remove(face.file) } }
                }
                #if SCREEN_TRANSLATE_SHARE_EXTENSION
                Text("Open AY Translate to import a font file.").foregroundStyle(.secondary)
                #else
                Button { importing = true } label: { Label("Import Font File…", systemImage: "plus") }.accessibilityIdentifier("font.import")
                #endif
            } header: { Text("Imported Fonts") } footer: {
                Text("TTF, OTF and TTC files. They stay on this device. Characters a font lacks are drawn in the system font.")
            }
        }
    }

    private func row(_ font: OverlayFont, name: String) -> some View {
        FontRow(name: name, preview: OverlayTypeface.font(font, size: 20), selected: settings.overlayFont == font) { settings.overlayFont = font }
            .accessibilityIdentifier("font." + font.saved)
    }

    private func add(_ result: Result<[URL], Error>) {
        do {
            for file in try result.get() { settings.overlayFont = try ImportedFonts.add(file) }
        } catch { self.error = error.localizedDescription }
        // The file may have replaced the one in use.
        settings.reloadOverlayFont()
        imported = ImportedFonts.faces()
    }

    private func remove(_ file: String) {
        do {
            try ImportedFonts.remove(file)
            if case .file(let name, _) = settings.overlayFont, name == file { settings.overlayFont = .system }
        } catch { self.error = error.localizedDescription }
        imported = ImportedFonts.faces()
    }
}

private struct FontRow: View {
    @EnvironmentObject private var settings: AppSettings
    let name: String
    /// nil while the font is not on this device yet.
    let preview: UIFont?
    let selected: Bool
    var busy = false
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: name).font(.footnote).foregroundStyle(.secondary)
                    if let preview {
                        Text(verbatim: TranslationProbe.sample(for: settings.target.rawValue) ?? settings.target.nativeName)
                            .font(Font(preview as CTFont)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if busy { ProgressView() }
                else if selected { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint) }
                else if preview == nil { Image(systemName: "icloud.and.arrow.down").foregroundStyle(.tint) }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct AppleFontList: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var fonts: [AppleFonts.Entry] = []
    @State private var loading = true
    @State private var downloading: String?
    @State private var failed = false

    var body: some View {
        List {
            Section {
                ForEach(fonts) { font in
                    FontRow(name: font.name, preview: isReady(font) ? OverlayTypeface.font(.apple(font.id), size: 20) : nil,
                            selected: settings.overlayFont == .apple(font.id), busy: downloading == font.id) { choose(font) }
                }
            } footer: {
                if !loading { Text("Fonts that can write the target language. Those with a cloud are downloaded from Apple when you choose them.") }
            }
        }
        .overlay { if loading { ProgressView() } }
        .navigationTitle("Apple Fonts").navigationBarTitleDisplayMode(.inline)
        .task(id: settings.target) {
            let language = settings.target.rawValue, sample = TranslationProbe.sample(for: language) ?? settings.target.nativeName
            fonts = await Task.detached { AppleFonts.writing(sample, language: language) }.value
            loading = false
        }
        .alert("The font could not be downloaded. Check the network and try again.", isPresented: $failed) { Button("OK", role: .cancel) {} }
    }

    private func isReady(_ font: AppleFonts.Entry) -> Bool { !font.needsDownload || AppleFonts.isAvailable(font.id) }

    private func choose(_ font: AppleFonts.Entry) {
        guard !isReady(font) else {
            downloading = nil
            settings.overlayFont = .apple(font.id)
            return
        }
        downloading = font.id
        Task {
            let ready = await AppleFonts.activate(font.id)
            // Another font may have been chosen meanwhile.
            guard downloading == font.id else { return }
            if ready { settings.overlayFont = .apple(font.id) } else { failed = true }
            downloading = nil
        }
    }
}
