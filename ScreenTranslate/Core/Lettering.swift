import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// How a piece of lettering is coloured, RGB 0–1.
nonisolated struct Lettering: Hashable, Sendable {
    var fill: [Double]
    /// The contrasting edge drawn round the letters, if they have one.
    var outline: [Double]? = nil
    /// Hearts, notes and similar marks set in another colour than the words.
    var mark: [Double]? = nil

    /// The fill when it is a colour of its own, not black, grey or white.
    var color: [Double]? { Self.isColored(fill) ? fill : nil }

    /// The look of lines set as one text: that of the first, and a mark from any.
    static func joined(_ lines: [Lettering?]) -> Lettering? {
        let known = lines.compactMap { $0 }
        guard var result = known.first else { return nil }
        result.mark = result.mark ?? known.compactMap(\.mark).first
        return result
    }

    /// Characters that take the `mark` colour.
    static let marks: Set<Character> = ["♥", "♡", "❤", "❥", "♪", "♫", "♬", "★", "☆", "✿", "❀"]

    /// How a translation is drawn in place of this lettering. Coloured and
    /// outlined letters keep their look; plain black, grey or white ones, and
    /// unknown ones, take the strongest contrast with the background.
    static func replacing(_ lettering: Lettering?, on background: SampledColor) -> Lettering {
        let black = [0.0, 0, 0], white = [1.0, 1, 1]
        var result = background.usesDarkText ? Lettering(fill: black, outline: white) : Lettering(fill: white, outline: black)
        // On one even colour an outline would only look like a leftover halo.
        if background.isEven { result.outline = [background.red, background.green, background.blue] }
        guard let lettering else { return result }
        /// Compression turns black and white a little grey.
        func pure(_ color: [Double]) -> [Double] {
            guard !isColored(color) else { return color }
            return color.reduce(0, +) < 1.05 ? black : color.reduce(0, +) > 2.4 ? white : color
        }
        if let outline = lettering.outline {
            if BackgroundSampling.contrast(lettering.fill, outline) >= 2 { result.fill = pure(lettering.fill); result.outline = pure(outline) }
        } else if let color = lettering.color {
            result.fill = BackgroundSampling.readableInk(color, on: background)
        }
        result.mark = lettering.mark
        return result
    }

    private static func isColored(_ color: [Double]) -> Bool { (color.max() ?? 0) - (color.min() ?? 0) >= 0.16 }
}

/// Tells letters from what they stand on by colour: the colours of letters are
/// common inside the text's boxes and rare just outside them.
nonisolated struct LetteringAnalysis {
    typealias Tone = SIMD3<Float>

    let lettering: Lettering
    /// Pixels: how far the outline reaches beyond the fill (0 without one).
    let outlineWidth: Float
    let fill: Tone
    let outline: Tone?
    let mark: Tone?

    static func distance(_ a: Tone, _ b: Tone) -> Float { let d = a - b; return (d * d).sum().squareRoot() }

    static func tone(_ pixels: UnsafeBufferPointer<UInt8>, _ index: Int) -> Tone {
        Tone(Float(pixels[index * 4]), Float(pixels[index * 4 + 1]), Float(pixels[index * 4 + 2]))
    }

    /// 1 inside the text's boxes, 2 in the band that shows their surroundings,
    /// 0 elsewhere. The gap between them holds outlines that stick out.
    static func zones(width: Int, height: Int, glyphs: [CGRect], glyphSize: Double, neighbors: [CGRect]) -> [UInt8] {
        var zones = [UInt8](repeating: 0, count: width * height)
        func paint(_ rects: [CGRect], _ margin: Double, _ value: UInt8) {
            for rect in rects {
                let r = rect.insetBy(dx: -margin, dy: -margin)
                let x0 = max(0, Int(r.minX.rounded())), x1 = min(width, Int(r.maxX.rounded()))
                let y0 = max(0, Int(r.minY.rounded())), y1 = min(height, Int(r.maxY.rounded()))
                guard x0 < x1, y0 < y1 else { continue }
                for y in y0..<y1 { for x in x0..<x1 { zones[y * width + x] = value } }
            }
        }
        paint(glyphs, glyphSize * 0.6, 2)
        paint(glyphs, glyphSize * 0.2, 0)
        paint(neighbors, glyphSize * 0.1, 0)
        paint(glyphs, 0, 1)
        return zones
    }

    init?(pixels: UnsafeBufferPointer<UInt8>, width: Int, height: Int, glyphs: [CGRect], glyphSize: Double, neighbors: [CGRect] = []) {
        guard width > 4, height > 4, pixels.count >= width * height * 4, glyphSize >= 5 else { return nil }
        let zones = Self.zones(width: width, height: height, glyphs: glyphs, glyphSize: glyphSize, neighbors: neighbors)
        struct Bin { var sum = Tone.zero; var inside: Float = 0; var around: Float = 0 }
        var bins = [Bin](repeating: Bin(), count: 4096)
        var insideCount: Float = 0, aroundCount: Float = 0
        for index in zones.indices where zones[index] != 0 {
            let color = Self.tone(pixels, index)
            let bin = (Int(color.x) >> 4) << 8 | (Int(color.y) >> 4) << 4 | Int(color.z) >> 4
            bins[bin].sum += color
            if zones[index] == 1 { bins[bin].inside += 1; insideCount += 1 } else { bins[bin].around += 1; aroundCount += 1 }
        }
        guard insideCount >= 40, aroundCount >= 20 else { return nil }
        let used = bins.filter { $0.inside + $0.around > 0 }.map { (tone: $0.sum / ($0.inside + $0.around), inside: $0.inside / insideCount, around: $0.around / aroundCount) }
        func share(_ tone: Tone, within radius: Float) -> (inside: Float, around: Float) {
            var inside: Float = 0, around: Float = 0
            for bin in used where Self.distance(bin.tone, tone) <= radius { inside += bin.inside; around += bin.around }
            return (inside, around)
        }
        // Colours the surroundings are made of: blends with them are only the
        // soft edge of a letter, not a colour of its own.
        let paper = used.filter { $0.around >= 0.04 }.sorted { $0.around > $1.around }.prefix(6).map(\.tone)
        func isBlend(_ tone: Tone, _ a: Tone, _ b: Tone) -> Bool {
            let line = b - a, length = (line * line).sum()
            guard length > 1 else { return false }
            let t = ((tone - a) * line).sum() / length
            return t > 0.1 && t < 0.9 && Self.distance(tone, a + line * t) < 26
        }
        var found: [(tone: Tone, excess: Float)] = []
        let candidates = used.filter { $0.inside >= 0.004 }.sorted { $0.inside > $1.inside }.prefix(60).map { bin -> (tone: Tone, excess: Float) in
            let near = share(bin.tone, within: 42)
            return (bin.tone, near.inside >= near.around * 1.8 ? near.inside - near.around : 0)
        }.sorted { $0.excess > $1.excess }
        for candidate in candidates where candidate.excess >= 0.05 && found.count < 3 {
            guard !found.contains(where: { Self.distance($0.tone, candidate.tone) < 62 }) else { continue }
            let others = found.map(\.tone) + paper
            let blend = found.contains { chosen in others.contains { Self.distance($0, chosen.tone) > 1 && isBlend(candidate.tone, chosen.tone, $0) } }
            if !blend { found.append(candidate) }
        }
        guard var best = found.first?.tone else { return nil }
        // Thin letters are mostly soft edge. Follow the line away from the
        // surroundings to the letter's full colour.
        func extreme(_ tone: Tone) -> Tone {
            guard let ground = paper.first else { return tone }
            let away = tone - ground, length = (away * away).sum()
            guard length > 900 else { return tone }
            var result = tone, reach: Float = 1
            for bin in used where bin.inside >= 0.012 && bin.inside > bin.around * 2 {
                let t = ((bin.tone - ground) * away).sum() / length
                if t > reach, Self.distance(bin.tone, ground + away * t) < 30 { reach = t; result = bin.tone }
            }
            return result
        }
        best = extreme(best)

        /// Share of the ring just outside `a`'s pixels that is of colour `b`, and how far `b` reaches.
        let soft = max(1, Float(glyphSize) * 0.03)
        func surrounded(_ a: Tone, by b: Tone) -> (share: Float, width: Float) {
            var mask = [Bool](repeating: false, count: width * height)
            for index in mask.indices where zones[index] == 1 {
                let color = Self.tone(pixels, index), d = Self.distance(color, a)
                mask[index] = d < 70 && d < Self.distance(color, b)
            }
            let far = DistanceMap.squared(to: mask, width: width, height: height)
            let layers = max(4, Int(glyphSize * 0.3))
            var total = [Float](repeating: 0, count: layers + 1), matching = total
            for index in far.indices where far[index] > 0 {
                let layer = Int(far[index].squareRoot().rounded())
                guard layer >= 1, layer <= layers else { continue }
                total[layer] += 1
                let color = Self.tone(pixels, index)
                if Self.distance(color, b) < 48 { matching[layer] += 1 }
            }
            var top: Float = 0, reach = 0
            for layer in 1...layers where total[layer] > 0 {
                let value = matching[layer] / total[layer]
                top = max(top, value)
                if value >= 0.5 { reach = layer } else if reach > 0 { break }
            }
            // It has to end: what goes on and on is the paper, not an outline.
            return (reach >= layers - 1 ? 0 : top, Float(reach))
        }
        var outline: Tone?, reach: Float = 0
        for other in found.dropFirst() where outline == nil {
            let out = surrounded(best, by: other.tone), into = surrounded(other.tone, by: best)
            guard max(out.share, into.share) >= 0.6 else { continue }
            if out.share >= into.share { outline = other.tone; reach = out.width } else { outline = best; best = other.tone; reach = into.width }
        }
        // An outline of a colour the surroundings have as well, white letters'
        // edges beside a cloud, is known by where it is: all round the fill.
        if outline == nil {
            let common = candidates.map(\.tone).filter { tone in Self.distance(tone, best) >= 90 && !paper.contains { Self.distance($0, tone) > 40 && isBlend(tone, best, $0) } }
            var tried: [Tone] = [], top: Float = 0.58
            for tone in common.sorted(by: { share($0, within: 42).inside > share($1, within: 42).inside }) where tried.count < 3 && !tried.contains(where: { Self.distance($0, tone) < 50 }) {
                guard share(tone, within: 42).inside >= 0.08 else { break }
                tried.append(tone)
                let out = surrounded(best, by: tone)
                if out.share > top, out.width > 0 { top = out.share; outline = tone; reach = out.width }
            }
        }
        // A fill close to the surroundings (dark red on a dark scene) does not
        // stand out by itself, but its outline does, and encloses it.
        if outline == nil, let inner = Self.enclosed(by: best, pixels: pixels, width: width, height: height, zones: zones),
           !used.contains(where: { $0.around >= 0.02 && Self.distance($0.tone, inner) < 30 }) {
            let out = surrounded(inner, by: best)
            if out.share >= 0.45 { outline = best; best = inner; reach = max(1, out.width) }
        }
        fill = best
        self.outline = outline
        outlineWidth = outline == nil ? 0 : reach + soft

        // A heart is a small share of a long line: look for it by itself.
        func chroma(_ tone: Tone) -> Float { tone.max() - tone.min() }
        var mark: Tone?, most: Float = 0
        let least = Float(glyphSize * glyphSize) * 0.12 / insideCount
        for bin in used where chroma(bin.tone) >= 64 && Self.distance(bin.tone, best) >= 80 && outline.map({ Self.distance(bin.tone, $0) >= 60 }) != false {
            let near = share(bin.tone, within: 36)
            if near.inside > most, near.inside >= least, near.around * 4 < near.inside, !paper.contains(where: { Self.distance($0, bin.tone) < 75 }),
               // The soft edge of coloured letters is no colour of its own.
               !(paper + (outline.map { [$0] } ?? [])).contains(where: { isBlend(bin.tone, best, $0) }) { most = near.inside; mark = bin.tone }
        }
        self.mark = mark
        func unit(_ tone: Tone) -> [Double] { [Double(tone.x) / 255, Double(tone.y) / 255, Double(tone.z) / 255] }
        lettering = Lettering(fill: unit(best), outline: outline.map(unit), mark: mark.map(unit))
    }

    /// The main colour of what `tone` closes in completely, if it is one colour
    /// and enough to be strokes rather than the eye of a letter.
    private static func enclosed(by tone: Tone, pixels: UnsafeBufferPointer<UInt8>, width: Int, height: Int, zones: [UInt8]) -> Tone? {
        let count = width * height
        // Flood from the edge of the picture through everything else.
        var open = [Bool](repeating: false, count: count), stack: [Int] = []
        func visit(_ i: Int) { if !open[i], distance(Self.tone(pixels, i), tone) >= 48 { open[i] = true; stack.append(i) } }
        for x in 0..<width { visit(x); visit(count - width + x) }
        for y in 0..<height { visit(y * width); visit(y * width + width - 1) }
        while let i = stack.popLast() {
            let x = i % width
            if x > 0 { visit(i - 1) }
            if x + 1 < width { visit(i + 1) }
            if i >= width { visit(i - width) }
            if i + width < count { visit(i + width) }
        }
        var bins = [Int: (sum: Tone, count: Float)](), total: Float = 0, boxed: Float = 0
        for i in 0..<count where zones[i] == 1 {
            boxed += 1
            let color = Self.tone(pixels, i)
            guard !open[i], distance(color, tone) >= 48 else { continue }
            total += 1
            let old = bins[(Int(color.x) >> 5) << 6 | (Int(color.y) >> 5) << 3 | Int(color.z) >> 5] ?? (.zero, 0)
            bins[(Int(color.x) >> 5) << 6 | (Int(color.y) >> 5) << 3 | Int(color.z) >> 5] = (old.sum + color, old.count + 1)
        }
        guard total >= 12, total >= boxed * 0.06, let main = bins.max(by: { $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count < $1.value.count })?.value else { return nil }
        let center = main.sum / main.count
        let same = bins.values.reduce(Float(0)) { $0 + (distance($1.sum / $1.count, center) < 45 ? $1.count : 0) }
        return same >= total * 0.5 ? center : nil
    }

    /// Large lettering is judged on a smaller copy: same colours, far less work.
    init?(pixels: [UInt8], width: Int, height: Int, glyphs: [CGRect], glyphSize: Double, neighbors: [CGRect] = []) {
        let factor = max(1, min(8, Int(glyphSize / 26)))
        guard factor > 1, pixels.count >= width * height * 4 else {
            guard let found = pixels.withUnsafeBufferPointer({ LetteringAnalysis(pixels: $0, width: width, height: height, glyphs: glyphs, glyphSize: glyphSize, neighbors: neighbors) }) else { return nil }
            self = found
            return
        }
        let w = width / factor, h = height / factor
        // Picked, not averaged: averaging would invent colours at every edge.
        var small = [UInt8](repeating: 255, count: max(0, w * h * 4))
        for y in 0..<h { for x in 0..<w {
            let from = ((y * factor + factor / 2) * width + x * factor + factor / 2) * 4, to = (y * w + x) * 4
            for c in 0..<3 { small[to + c] = pixels[from + c] }
        } }
        func scaled(_ r: CGRect) -> CGRect { let f = Double(factor); return CGRect(x: r.minX / f, y: r.minY / f, width: r.width / f, height: r.height / f) }
        guard let found = small.withUnsafeBufferPointer({ LetteringAnalysis(pixels: $0, width: w, height: h, glyphs: glyphs.map(scaled), glyphSize: glyphSize / Double(factor), neighbors: neighbors.map(scaled)) }) else { return nil }
        lettering = found.lettering; fill = found.fill; outline = found.outline; mark = found.mark
        outlineWidth = found.outlineWidth * Float(factor)
    }
}

/// Exact squared Euclidean distance to the nearest set pixel (Felzenszwalb).
nonisolated enum DistanceMap {
    static func squared(to mask: [Bool], width: Int, height: Int) -> [Float] {
        let limit: Float = 1e12
        var map = mask.map { $0 ? 0 : limit }
        let longest = max(width, height)
        var line = [Float](repeating: 0, count: longest), result = line, bounds = [Float](repeating: 0, count: longest + 1)
        var apex = [Int](repeating: 0, count: longest)
        func transform(_ count: Int) {
            var k = 0
            apex[0] = 0; bounds[0] = -.infinity; bounds[1] = .infinity
            for q in 1..<max(1, count) {
                func crossing() -> Float { ((line[q] + Float(q * q)) - (line[apex[k]] + Float(apex[k] * apex[k]))) / Float(2 * q - 2 * apex[k]) }
                var s = crossing()
                while s <= bounds[k], k > 0 { k -= 1; s = crossing() }
                k += 1
                apex[k] = q; bounds[k] = s; bounds[k + 1] = .infinity
            }
            k = 0
            for q in 0..<count {
                while bounds[k + 1] < Float(q) { k += 1 }
                result[q] = Float((q - apex[k]) * (q - apex[k])) + line[apex[k]]
            }
        }
        for x in 0..<width {
            for y in 0..<height { line[y] = map[y * width + x] }
            transform(height)
            for y in 0..<height { map[y * width + x] = result[y] }
        }
        for y in 0..<height {
            for x in 0..<width { line[x] = map[y * width + x] }
            transform(width)
            for x in 0..<width { map[y * width + x] = result[x] }
        }
        return map
    }

    /// The mask widened by `radius` pixels in every direction.
    static func widened(_ mask: [Bool], by radius: Float, width: Int, height: Int) -> [Bool] {
        squared(to: mask, width: width, height: height).map { $0 <= radius * radius }
    }
}
