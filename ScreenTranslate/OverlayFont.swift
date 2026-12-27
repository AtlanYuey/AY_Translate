import CoreText
import SwiftUI
import UIKit

/// The typeface translations are drawn in, as it is saved in the preferences.
nonisolated enum OverlayFont: Hashable, Sendable {
    case system
    /// AtlanYuey Sans (https://github.com/AtlanYuey/AY-Fonts), part of the app.
    case atlanYuey(rounded: Bool)
    /// A font of the system, by PostScript name.
    case apple(String)
    /// A file the user added; collections hold several faces.
    case file(String, face: Int)

    init(saved: String?) {
        let parts = (saved ?? "").split(separator: ":", maxSplits: 2).map(String.init)
        switch parts.first {
        case "atlanyuey": self = .atlanYuey(rounded: parts.last == "rounded")
        case "apple" where parts.count == 2: self = .apple(parts[1])
        case "file" where parts.count == 3: self = .file(parts[2], face: Int(parts[1]) ?? 0)
        default: self = .system
        }
    }

    var saved: String {
        switch self {
        case .system: "system"
        case .atlanYuey(let rounded): rounded ? "atlanyuey:rounded" : "atlanyuey"
        case .apple(let name): "apple:" + name
        case .file(let name, let face): "file:\(face):" + name
        }
    }
}

/// Turns the choice into the font that measures and draws every translation.
@MainActor
enum OverlayTypeface {
    private static var selected: CTFont?
    private static var cache: [OverlayFont: CTFont] = [:]

    /// Without a choice, or when its file is gone, the system font is used.
    static func select(_ font: OverlayFont) { selected = resolve(font) }

    static func font(_ size: CGFloat) -> UIFont { sized(selected, size) }
    static func font(_ font: OverlayFont, size: CGFloat) -> UIFont { sized(resolve(font), size) }

    private static func sized(_ font: CTFont?, _ size: CGFloat) -> UIFont {
        guard let font else { return .systemFont(ofSize: size, weight: .semibold) }
        return CTFontCreateCopyWithAttributes(font, size, nil, nil) as UIFont
    }

    static func forget(file: String) {
        for font in cache.keys {
            if case .file(let name, _) = font, name == file { cache[font] = nil }
        }
    }

    /// nil stands for the system font.
    static func resolve(_ font: OverlayFont) -> CTFont? {
        if let known = cache[font] { return known }
        guard let descriptor = descriptor(of: font) else { return nil }
        let result = prepared(descriptor)
        cache[font] = result
        return result
    }

    private static func descriptor(of font: OverlayFont) -> CTFontDescriptor? {
        switch font {
        case .system: return nil
        case .atlanYuey(let rounded): return atlanYueyFile(rounded: rounded).flatMap { faces(in: $0).first }
        case .apple(let name): return AppleFonts.isAvailable(name) ? UIFontDescriptor(name: name, size: 0) as CTFontDescriptor : nil
        case .file(let name, let face):
            let faces = faces(in: ImportedFonts.folder.appendingPathComponent(name))
            return faces.indices.contains(face) ? faces[face] : nil
        }
    }

    static func name(_ font: OverlayFont) -> String? {
        switch font {
        case .system: nil
        case .atlanYuey(let rounded): rounded ? "AtlanYuey Sans R" : "AtlanYuey Sans"
        case .apple, .file: resolve(font).map { CTFontCopyLocalizedName($0, kCTFontFullNameKey, nil) as String? ?? CTFontCopyFullName($0) as String }
        }
    }

    /// Fonts stay on disk and are read as needed, so that even a large file
    /// hardly counts against the Share extension's memory. They are not
    /// registered: two files with the same font name cannot get in each other's way.
    static func faces(in file: URL) -> [CTFontDescriptor] {
        CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor] ?? []
    }

    /// The Share extension reads the copy inside the app that contains it.
    static func atlanYueyFile(rounded: Bool) -> URL? {
        let main = Bundle.main
        let app = main.bundleURL.pathExtension == "appex"
            ? Bundle(url: main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()) ?? main : main
        let name = rounded ? "AtlanYueySansRSC-SemiBold" : "AtlanYueySansSC-SemiBold"
        return app.url(forResource: name, withExtension: "ttf") ?? app.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts")
    }

    private static func prepared(_ descriptor: CTFontDescriptor) -> CTFont {
        // Characters the font lacks come from the system font in the same weight.
        let fallback = UIFont.systemFont(ofSize: 100, weight: .semibold).fontDescriptor as CTFontDescriptor
        var attributes: [CFString: Any] = [kCTFontCascadeListAttribute: [fallback]]
        let weight = 0x7767_6874 // 'wght'
        let axes = CTFontCopyVariationAxes(CTFontCreateWithFontDescriptor(descriptor, 100, nil)) as? [[String: Any]] ?? []
        if let axis = axes.first(where: { $0[kCTFontVariationAxisIdentifierKey as String] as? Int == weight }),
           let low = axis[kCTFontVariationAxisMinimumValueKey as String] as? Double,
           let high = axis[kCTFontVariationAxisMaximumValueKey as String] as? Double {
            attributes[kCTFontVariationAttribute] = [weight: min(high, max(low, 600))]
        }
        return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(descriptor, attributes as CFDictionary), 100, nil)
    }
}

/// Font files the user added, kept where the Share extension can read them.
@MainActor
enum ImportedFonts {
    struct Face: Identifiable {
        let font: OverlayFont
        let file: String
        let name: String
        var id: OverlayFont { font }
    }
    enum Failure: LocalizedError {
        case unreadable
        var errorDescription: String? { "This file is not a font that iOS can read. Use a TTF, OTF or TTC file." }
    }

    static var folder: URL {
        (SharedAppContainer.url ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]).appendingPathComponent("Fonts", isDirectory: true)
    }

    static func faces() -> [Face] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.filter { !$0.hasPrefix(".") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.flatMap { file in
            OverlayTypeface.faces(in: folder.appendingPathComponent(file)).enumerated().map { index, descriptor in
                let name = CTFontDescriptorCopyLocalizedAttribute(descriptor, kCTFontDisplayNameAttribute, nil) as? String
                return Face(font: .file(file, face: index), file: file, name: name ?? file)
            }
        }
    }

    /// A file with the same name replaces the earlier one, such as a new version.
    static func add(_ source: URL) throws -> OverlayFont {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default, name = source.lastPathComponent
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let incoming = folder.appendingPathComponent("." + UUID().uuidString + "." + source.pathExtension)
        defer { try? manager.removeItem(at: incoming) }
        try manager.copyItem(at: source, to: incoming)
        guard !OverlayTypeface.faces(in: incoming).isEmpty else { throw Failure.unreadable }
        let destination = folder.appendingPathComponent(name)
        try? manager.removeItem(at: destination)
        try manager.moveItem(at: incoming, to: destination)
        OverlayTypeface.forget(file: name)
        return .file(name, face: 0)
    }

    static func remove(_ file: String) throws {
        try FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        OverlayTypeface.forget(file: file)
    }
}

/// The fonts that come with iOS, and those Apple offers for download.
nonisolated enum AppleFonts {
    struct Entry: Identifiable, Sendable {
        /// PostScript name of the face closest to the weight translations use.
        let id: String
        let name: String
        let needsDownload: Bool
    }

    static func isAvailable(_ name: String) -> Bool { UIFont(name: name, size: 12)?.fontName == name }

    /// Only fonts that can write `sample`: any other would leave the
    /// translation looking the same.
    static func writing(_ sample: String, language: String) -> [Entry] {
        let installed = Set(UIFont.familyNames)
        var result: [String: Entry] = [:]
        let query = CTFontDescriptorCreateWithAttributes([kCTFontDownloadableAttribute: true] as CFDictionary)
        for font in CTFontDescriptorCreateMatchingFontDescriptors(query, nil) as? [CTFontDescriptor] ?? [] {
            guard let family = CTFontDescriptorCopyAttribute(font, kCTFontFamilyNameAttribute) as? String, isDownload(family, for: language),
                  let id = CTFontDescriptorCopyAttribute(font, kCTFontNameAttribute) as? String else { continue }
            let ready = isAvailable(id)
            guard ready || !installed.contains(family), weightRank(id) < result[family].map({ weightRank($0.id) }) ?? .max else { continue }
            let name = CTFontDescriptorCopyLocalizedAttribute(font, kCTFontFamilyNameAttribute, nil) as? String
            result[family] = Entry(id: id, name: name ?? family, needsDownload: !ready)
        }
        let characters = Array(sample.filter { !$0.isWhitespace }.utf16)
        for family in installed where result[family] == nil {
            let descriptor = UIFontDescriptor(fontAttributes: [.family: family, .traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.semibold]])
            let font = UIFont(descriptor: descriptor, size: 12)
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            guard font.familyName == family, CTFontGetGlyphsForCharacters(font as CTFont, characters, &glyphs, characters.count) else { continue }
            let name = CTFontCopyLocalizedName(font as CTFont, kCTFontFamilyNameKey, nil) as String?
            result[family] = Entry(id: font.fontName, name: name ?? family, needsDownload: false)
        }
        return result.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Before its download a font tells neither its languages nor its
    /// characters, only its name. iOS itself comes with few fonts for these
    /// languages and with dozens for the others.
    private static func isDownload(_ family: String, for language: String) -> Bool {
        func starts(_ names: [String]) -> Bool { names.contains { family.hasPrefix($0) } }
        switch language.prefix(2) {
        case "zh": return family.hasSuffix(" SC") || ["Hiragino Sans GB", "STFangsong", "SimSong"].contains(family)
        case "ja": return starts(["BIZ UD", "Klee", "Osaka", "Toppan Bunkyu", "Tsukushi", "YuGothic", "YuKyokasho", "YuMincho"])
        case "ko": return starts(["AppleMyungjo", "BM ", "GungSeo", "HeadLineA", "Nanum", "PCMyungjo", "PilGi"])
        default: return false
        }
    }

    /// Lower is closer to the semibold weight of translations.
    private static func weightRank(_ name: String) -> Int {
        if name.localizedCaseInsensitiveContains("extra") || name.contains("Black") || name.contains("Heavy") || name.contains("Mono") { return 100 }
        return ["Semibold", "Demibold", "-DB", "Bold", "W6", "W5", "Medium", "Regular"].firstIndex { name.contains($0) } ?? 50
    }

    /// Makes a downloadable font usable in this process. iOS keeps the file
    /// after the first time, but every launch has to ask for it again.
    static func activate(_ name: String) async -> Bool {
        if isAvailable(name) { return true }
        await withCheckedContinuation { continuation in
            let once = Once(continuation)
            let descriptor = UIFontDescriptor(name: name, size: 0) as CTFontDescriptor
            let started = CTFontDescriptorMatchFontDescriptorsWithProgressHandler([descriptor] as CFArray, nil) { @Sendable state, _ in
                if state == .didFinish || state == .didFailWithError { once.finish() }
                return true
            }
            if !started { once.finish() }
        }
        return isAvailable(name)
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Never>?
        init(_ continuation: CheckedContinuation<Void, Never>) { self.continuation = continuation }
        func finish() {
            lock.lock()
            defer { lock.unlock() }
            continuation?.resume()
            continuation = nil
        }
    }
}
