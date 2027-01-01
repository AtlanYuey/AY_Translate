import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Turns the raw output of the two text line models into lines and characters.
/// Kept apart from Core ML so that it runs, and is tested, anywhere.
nonisolated enum TextLineDecoding {
    /// Written from top to bottom, the long-vowel mark ー looks like the
    /// character 一 (one). It is ー after katakana unless a number makes sense
    /// there ("パン一つ", "ペン一本"), in front of "！" or "っ", and in a row.
    static func restoringLongVowels(_ text: String) -> String {
        let characters = Array(text)
        guard characters.contains("一") else { return text }
        func isIn(_ range: ClosedRange<UInt32>, _ c: Character?) -> Bool { c?.unicodeScalars.first.map { range.contains($0.value) } ?? false }
        return String(characters.indices.map { index -> Character in
            guard characters[index] == "一" else { return characters[index] }
            let before = index > 0 ? characters[index - 1] : nil, after = index + 1 < characters.count ? characters[index + 1] : nil
            let counts = after == "つ" || after?.isNumber == true || isIn(0x4E00...0x9FFF, after)
            let isMark = before == "一" || after == "一"
                || (isIn(0x30A1...0x30FC, before) && !counts)
                || (isIn(0x3041...0x3096, before) && after.map { "!?！？っッ〜ー".contains($0) } == true)
            return isMark ? "ー" : "一"
        })
    }

    static func isSingle(_ text: String) -> Bool { text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count <= 1 }

    /// The core of one line of text on the detector's map, in map pixels with
    /// the origin at the top left. The detector marks less than the lettering:
    /// grow the area before using it.
    struct Area: Equatable, Sendable {
        let core: CGRect
        let score: Float

        /// The detector was trained with areas shrunk by a share of their size
        /// over their outline. 1.5 covers the lettering with a margin, as the
        /// recognizer wants it; 1.1 is the lettering itself.
        func grown(_ ratio: CGFloat) -> CGRect {
            let margin = core.width * core.height * ratio / (2 * (core.width + core.height))
            return core.insetBy(dx: -margin, dy: -margin)
        }
    }

    /// Connected areas of text on the map.
    static func areas(_ map: [Float], width: Int, height: Int, threshold: Float = 0.15, minimumScore: Float = 0.25) -> [Area] {
        guard width > 0, height > 0, map.count == width * height else { return [] }
        var pending = map.map { $0 > threshold }
        var result: [Area] = [], stack: [Int] = []
        for start in map.indices where pending[start] {
            var left = width, right = 0, top = height, bottom = 0, count = 0, sum: Float = 0
            pending[start] = false
            stack.append(start)
            while let index = stack.popLast() {
                let x = index % width, y = index / width
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
                count += 1; sum += map[index]
                for ny in max(0, y - 1)...min(height - 1, y + 1) {
                    for nx in max(0, x - 1)...min(width - 1, x + 1) where pending[ny * width + nx] {
                        pending[ny * width + nx] = false
                        stack.append(ny * width + nx)
                    }
                }
            }
            let score = sum / Float(count)
            guard count >= 4, score >= minimumScore else { continue }
            result.append(Area(core: CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1), score: score))
        }
        return result
    }

    struct Line: Equatable, Sendable {
        var text = ""
        /// Mean and lowest probability of the characters.
        var confidence: Float = 0
        var lowest: Float = 0
        /// Where each character sits along the line, 0…1 of the model's width.
        var positions: [Double] = []
    }

    /// The best symbol per position, with repeats and blanks (0) removed.
    static func line(symbols: [Int], confidences: [Float], vocabulary: [String]) -> Line {
        var line = Line(), previous = 0, scores: [Float] = []
        for (position, symbol) in symbols.enumerated() {
            defer { previous = symbol }
            guard symbol != 0, symbol != previous, vocabulary.indices.contains(symbol), confidences.indices.contains(position) else { continue }
            line.text += vocabulary[symbol]
            scores.append(confidences[position])
            line.positions.append((Double(position) + 0.5) / Double(symbols.count))
        }
        guard !scores.isEmpty else { return line }
        line.confidence = scores.reduce(0, +) / Float(scores.count)
        line.lowest = scores.min() ?? 0
        return line
    }

    /// Symbol 0 is the blank and the last one a space, around the file's lines.
    static func vocabulary(_ file: Data) -> [String] {
        var symbols = file.split(separator: 0x0A, omittingEmptySubsequences: false).map { String(decoding: $0.last == 0x0D ? $0.dropLast() : $0, as: UTF8.self) }
        if symbols.last == "" { symbols.removeLast() }
        return [""] + symbols + [" "]
    }

    /// Windows of a page for the detector, in page pixels. A page more than
    /// about twice as long as it is wide is read in overlapping parts, so its
    /// lettering is not shrunk away.
    static func windows(width: Int, height: Int) -> [CGRect] {
        let short = Double(min(width, height)), long = Double(max(width, height))
        guard short > 0 else { return [] }
        guard long > short * 2.4 else { return [CGRect(x: 0, y: 0, width: width, height: height)] }
        let size = short * 2, count = Int((((long - size) / (size * 0.85)).rounded(.up))) + 1
        return (0..<count).map { index in
            let start = (Double(index) * (long - size) / Double(count - 1)).rounded(.down)
            return height >= width ? CGRect(x: 0, y: start, width: short, height: size) : CGRect(x: start, y: 0, width: size, height: short)
        }
    }
}
