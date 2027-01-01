import Foundation

nonisolated enum TranslationCoverage {
    static func needsRetry(original: String, translation: String, target: String) -> Bool {
        // Do not treat numbers, Chinese source labels or Katakana names as
        // missing translations. Only a verbatim Japanese sentence in Chinese.
        guard isChinese(target) else { return false }
        // Wrong-language output is a rejected response, never an automatic
        // second translation. This repair path is only for missing source text.
        if hasWrongTargetScript(original: original, translation: translation, target: target) { return false }
        func compact(_ value: String) -> String { value.filter { !$0.isWhitespace } }
        let source = compact(original)
        return source == compact(translation) && source.count >= 4
            && source.unicodeScalars.contains { (0x3041...0x3096).contains($0.value) }
    }

    /// The text of a region that may be shown before the whole answer is in.
    static func accepted(_ translation: String?, original: String, target: String) -> String? {
        guard let text = translation?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              !hasWrongTargetScript(original: original, translation: text, target: target),
              !needsRetry(original: original, translation: text, target: target),
              !isUntranslatedJapanese(text, target: target) else { return nil }
        return text
    }

    /// A Chinese "translation" that is still Japanese: hiragana never occurs
    /// in Chinese text, while a kept katakana name or kanji does. Kanji alone
    /// cannot tell the two languages apart, so they are not counted.
    static func isUntranslatedJapanese(_ translation: String, target: String) -> Bool {
        guard isChinese(target) else { return false }
        let scalars = translation.unicodeScalars
        let hiragana = scalars.filter { (0x3041...0x3096).contains($0.value) }.count
        let letters = scalars.filter { CharacterSet.letters.contains($0) }.count
        return hiragana >= 3 && hiragana * 4 >= letters
    }

    static func isChinese(_ target: String) -> Bool {
        target.localizedCaseInsensitiveContains("Chinese") || target.contains("中文") || target.hasPrefix("zh")
    }

    /// A whole English sentence is not a Chinese translation. Do not reject
    /// preserved Latin product names, numbers, URLs or short romanized names.
    static func hasWrongTargetScript(original: String, translation: String, target: String) -> Bool {
        guard isChinese(target) else { return false }
        let scalars = translation.unicodeScalars
        if scalars.contains(where: { (0x3400...0x9FFF).contains($0.value) || (0x20000...0x323AF).contains($0.value) }) { return false }
        let latin = scalars.filter { (65...90).contains($0.value) || (97...122).contains($0.value) }.count
        let words = translation.split { !$0.isLetter }.filter { !$0.isEmpty }.count
        return latin >= 12 && words >= 3 && translation.trimmingCharacters(in: .whitespacesAndNewlines) != original.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
