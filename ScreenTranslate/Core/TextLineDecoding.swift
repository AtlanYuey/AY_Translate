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
        /// Set for a line that clearly leans.
        var lean: Lean? = nil

        /// The detector was trained with areas shrunk by a share of their size
        /// over their outline. 1.5 covers the lettering with a margin, as the
        /// recognizer wants it; 1.1 is the lettering itself.
        func grown(_ ratio: CGFloat) -> CGRect {
            let margin = core.width * core.height * ratio / (2 * (core.width + core.height))
            return core.insetBy(dx: -margin, dy: -margin)
        }
    }

    /// The direction of a line that runs neither level nor upright, and its
    /// core along and across that direction. An upright box round such a line
    /// holds much else, and its letters stand askew in it.
    struct Lean: Equatable, Sendable {
        struct Direction: Equatable, Sendable { let dx: CGFloat, dy: CGFloat }
        var center: CGPoint
        /// Towards the end of the line, as a unit vector (y downwards).
        let direction: Direction
        let length: CGFloat, thickness: CGFloat

        func margin(_ ratio: CGFloat) -> CGFloat { length * thickness * ratio / (2 * (length + thickness)) }

        /// `pixels` holds the centres of the line's pixels.
        init?(pixels: [CGPoint], pixel: CGSize) {
            guard pixels.count >= 12 else { return nil }
            let n = CGFloat(pixels.count)
            let middle = CGPoint(x: pixels.reduce(0) { $0 + $1.x } / n, y: pixels.reduce(0) { $0 + $1.y } / n)
            var xx: CGFloat = 0, yy: CGFloat = 0, xy: CGFloat = 0
            for p in pixels { let x = p.x - middle.x, y = p.y - middle.y; xx += x * x; yy += y * y; xy += x * y }
            let angle = atan2(2 * xy, xx - yy) / 2
            // To the right for a row, down for a column.
            var along = Direction(dx: cos(angle), dy: sin(angle))
            let steep = abs(along.dy) > abs(along.dx)
            if steep ? along.dy < 0 : along.dx < 0 { along = Direction(dx: -along.dx, dy: -along.dy) }
            let slope = atan2(steep ? abs(along.dx) : abs(along.dy), steep ? abs(along.dy) : abs(along.dx))
            guard slope > 4 * .pi / 180, slope < 32 * .pi / 180 else { return nil }
            var low = CGPoint(x: CGFloat.infinity, y: .infinity), high = CGPoint(x: -CGFloat.infinity, y: -.infinity)
            for p in pixels {
                let x = p.x - middle.x, y = p.y - middle.y, u = x * along.dx + y * along.dy, v = y * along.dx - x * along.dy
                low = CGPoint(x: min(low.x, u), y: min(low.y, v)); high = CGPoint(x: max(high.x, u), y: max(high.y, v))
            }
            length = high.x - low.x + pixel.width; thickness = high.y - low.y + pixel.height
            guard length >= thickness * 1.8 else { return nil }
            direction = along
            let u = (low.x + high.x) / 2, v = (low.y + high.y) / 2
            center = CGPoint(x: middle.x + u * along.dx - v * along.dy, y: middle.y + u * along.dy + v * along.dx)
        }

        /// The place at a share (0…1) of the line with its margin.
        func point(at share: CGFloat, ratio: CGFloat) -> CGPoint {
            let way = (share - 0.5) * (length + 2 * margin(ratio))
            return CGPoint(x: center.x + direction.dx * way, y: center.y + direction.dy * way)
        }

        /// The upright box round the line with its margin.
        func bounds(_ ratio: CGFloat) -> CGRect {
            let m = margin(ratio), l = length + 2 * m, t = thickness + 2 * m
            let w = abs(direction.dx) * l + abs(direction.dy) * t, h = abs(direction.dy) * l + abs(direction.dx) * t
            return CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
        }
    }

    /// Connected areas of text on the map. `pixel` is the size of a map pixel
    /// on the page; directions are measured there.
    static func areas(_ map: [Float], width: Int, height: Int, threshold: Float = 0.15, minimumScore: Float = 0.25, pixel: CGSize = CGSize(width: 1, height: 1)) -> [Area] {
        guard width > 0, height > 0, map.count == width * height else { return [] }
        var pending = map.map { $0 > threshold }
        var result: [Area] = [], stack: [Int] = [], members: [CGPoint] = []
        for start in map.indices where pending[start] {
            var left = width, right = 0, top = height, bottom = 0, count = 0, sum: Float = 0
            pending[start] = false
            stack.append(start); members.removeAll(keepingCapacity: true)
            while let index = stack.popLast() {
                let x = index % width, y = index / width
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
                count += 1; sum += map[index]
                members.append(CGPoint(x: (CGFloat(x) + 0.5) * pixel.width, y: (CGFloat(y) + 0.5) * pixel.height))
                for ny in max(0, y - 1)...min(height - 1, y + 1) {
                    for nx in max(0, x - 1)...min(width - 1, x + 1) where pending[ny * width + nx] {
                        pending[ny * width + nx] = false
                        stack.append(ny * width + nx)
                    }
                }
            }
            let score = sum / Float(count)
            guard count >= 4, score >= minimumScore else { continue }
            result.append(Area(core: CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1), score: score,
                               lean: Lean(pixels: members, pixel: pixel)))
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

    /// Quarters of a window, overlapping in the middle, for a closer look.
    static func quarters(of window: CGRect) -> [CGRect] {
        let size = CGSize(width: (window.width * 0.56).rounded(), height: (window.height * 0.56).rounded())
        return [window.minY, window.maxY - size.height].flatMap { y in [window.minX, window.maxX - size.width].map { CGRect(origin: CGPoint(x: $0, y: y), size: size) } }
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
