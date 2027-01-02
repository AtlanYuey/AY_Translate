import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Takes lettering off artwork as a whole: its fill, its outline and the soft
/// edge between them, found by colour (see `LetteringAnalysis`).
nonisolated enum LetteringRemoval {
    /// The picture without this text. `paper` is set for text in a bubble.
    static func clear(pixels: [UInt8], width: Int, height: Int, source: CGRect, glyphs: [CGRect], glyphSize: Double, neighbors: [CGRect], paper: Bool) -> TextInkRestoration.Patch {
        let analysis = LetteringAnalysis(pixels: pixels, width: width, height: height, glyphs: glyphs, glyphSize: glyphSize, neighbors: neighbors)
        let outlined = analysis?.outline != nil
        func colored() -> [Bool]? {
            analysis.flatMap { mask(pixels: pixels, width: width, height: height, glyphs: glyphs, glyphSize: glyphSize, neighbors: neighbors, paper: paper, analysis: $0) }
        }
        // Without an outline, whatever stands alone on the background is text.
        func islands() -> [Bool]? {
            TextInkRestoration.islands(pixels: pixels, width: width, height: height, source: source, glyphSize: glyphSize, slack: paper ? 0.8 : 0.3, neighbors: neighbors)
        }
        var hole = outlined ? colored() : islands() ?? colored()
        // With an outline the colours lead; a stroke they missed stands alone.
        if let analysis, outlined, let more = islands() {
            hole = hole.map { missing(more, from: $0, of: analysis, pixels: pixels, width: width, height: height, speck: Int(glyphSize * glyphSize * 0.06)) } ?? more
        }
        if let hole {
            var result = pixels
            let changed = BackgroundFill.fill(&result, width: width, height: height, hole: hole, glyphs: glyphs, glyphSize: glyphSize, neighbors: neighbors, paper: paper)
            return TextInkRestoration.Patch(pixels: result, width: width, height: height, changedPixels: changed)
        }
        return TextInkRestoration.restore(pixels: pixels, width: width, height: height, glyphs: glyphs.map { $0.insetBy(dx: -1, dy: -1) }, glyphSize: glyphSize)
    }

    /// `hole` and the pieces of `more` beside it that have the letters' colour or are specks.
    private static func missing(_ more: [Bool], from hole: [Bool], of analysis: LetteringAnalysis, pixels: [UInt8], width: Int, height: Int, speck: Int) -> [Bool] {
        var result = hole, seen = hole, stack: [Int] = [], piece: [Int] = []
        pixels.withUnsafeBufferPointer { bytes in
            for start in more.indices where more[start] && !seen[start] {
                piece.removeAll(keepingCapacity: true); stack.append(start); seen[start] = true
                var inked = 0
                while let i = stack.popLast() {
                    piece.append(i)
                    if LetteringAnalysis.distance(LetteringAnalysis.tone(bytes, i), analysis.fill) < 60 { inked += 1 }
                    let x = i % width
                    for j in [x > 0 ? i - 1 : i, x + 1 < width ? i + 1 : i, i >= width ? i - width : i, i + width < hole.count ? i + width : i] where more[j] && !seen[j] { seen[j] = true; stack.append(j) }
                }
                if inked * 5 >= piece.count || piece.count <= speck { for i in piece { result[i] = true } }
            }
        }
        return result
    }

    /// Pixels of letters, or nil when they cannot be told from the artwork.
    static func mask(pixels: [UInt8], width: Int, height: Int, glyphs: [CGRect], glyphSize: Double, neighbors: [CGRect], paper: Bool, analysis: LetteringAnalysis) -> [Bool]? {
        let count = width * height
        let reach = LetteringAnalysis.zones(width: width, height: height, glyphs: glyphs.map { $0.insetBy(dx: -glyphSize * 0.3, dy: -glyphSize * 0.3) }, glyphSize: 0, neighbors: neighbors)
        let inside = LetteringAnalysis.zones(width: width, height: height, glyphs: glyphs, glyphSize: 0, neighbors: [])
        return pixels.withUnsafeBufferPointer { bytes -> [Bool]? in
            // 1 the letters' own colour, 2 that of hearts and other marks.
            var ink = [UInt8](repeating: 0, count: count)
            for i in 0..<count {
                let tone = LetteringAnalysis.tone(bytes, i), d = LetteringAnalysis.distance(tone, analysis.fill)
                if let outline = analysis.outline { ink[i] = d < 120 && d < LetteringAnalysis.distance(tone, outline) * 0.9 ? 1 : 0 }
                else { ink[i] = d < 62 ? 1 : 0 }
                if let mark = analysis.mark, LetteringAnalysis.distance(tone, mark) < min(50, d) { ink[i] = 2 }
            }
            // Keep connected pieces that are letters: inside the text's
            // boxes, and ringed by the outline when there is one.
            var seen = [Bool](repeating: false, count: count), letters = [Bool](repeating: false, count: count)
            var kept = 0, boxed = 0
            for i in 0..<count where inside[i] == 1 { boxed += 1 }
            let ring = max(1, Int((analysis.outlineWidth * 0.5).rounded()))
            var stack: [Int] = [], piece: [Int] = []
            for start in 0..<count where ink[start] != 0 && !seen[start] && reach[start] == 1 {
                piece.removeAll(keepingCapacity: true); stack.append(start); seen[start] = true
                var edge = false, within = 0
                while let i = stack.popLast() {
                    piece.append(i)
                    let x = i % width, y = i / width
                    if x == 0 || y == 0 || x == width - 1 || y == height - 1 { edge = true }
                    if reach[i] == 1 { within += 1 }
                    for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 {
                        let xx = x + dx, yy = y + dy
                        guard xx >= 0, yy >= 0, xx < width, yy < height else { continue }
                        let j = yy * width + xx
                        if ink[j] == ink[start], !seen[j] { seen[j] = true; stack.append(j) }
                    } }
                }
                guard within * 10 >= piece.count * 7, !(edge && (paper || piece.count > Int(glyphSize * glyphSize))) else { continue }
                if let outline = analysis.outline {
                    var rim = 0, matching = 0
                    for i in piece {
                        let x = i % width, y = i / width
                        for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                            let nx = x + dx, ny = y + dy
                            guard nx >= 0, ny >= 0, nx < width, ny < height, ink[ny * width + nx] != ink[start] else { continue }
                            rim += 1
                            // The soft edge comes first, the outline after it.
                            for step in 1...(ring + 2) {
                                let xx = x + dx * step, yy = y + dy * step
                                guard xx >= 0, yy >= 0, xx < width, yy < height else { break }
                                if LetteringAnalysis.distance(LetteringAnalysis.tone(bytes, yy * width + xx), outline) < 60 { matching += 1; break }
                            }
                        }
                    }
                    guard matching * 10 >= rim * 6 else { continue }
                }
                for i in piece { letters[i] = true; if inside[i] == 1 { kept += 1 } }
            }
            guard boxed > 0, kept * 100 >= boxed * 5, kept * 10 <= boxed * 7 else { return nil }
            return DistanceMap.widened(letters, by: analysis.outlineWidth + 1.2 + Float(glyphSize) * 0.055, width: width, height: height)
        }
    }
}
