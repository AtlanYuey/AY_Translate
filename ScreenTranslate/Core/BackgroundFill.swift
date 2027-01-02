import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Paints over removed letters with what surrounds them: a smooth continuation
/// on plain or shaded paper, real pieces of the surroundings on artwork.
nonisolated enum BackgroundFill {
    typealias Tone = SIMD3<Float>

    /// Replaces the `hole` pixels. On a bubble's `paper` the surface is simply
    /// continued, and its outline and what lies beyond are left out of it.
    /// Returns how many pixels were painted.
    @discardableResult
    static func fill(_ pixels: inout [UInt8], width: Int, height: Int, hole: [Bool], glyphs: [CGRect], glyphSize: Double, neighbors: [CGRect] = [], paper: Bool) -> Int {
        var hole = hole
        guard hole.contains(true) else { return 0 }
        var even = false
        let ground = pixels.withUnsafeBufferPointer { bytes -> Tone? in
            guard let ground = commonest(bytes, width: width, height: height, hole: hole, glyphs: glyphs) else { return nil }
            func apart(_ i: Int) -> Float { LetteringAnalysis.distance(LetteringAnalysis.tone(bytes, i), ground) }
            let inside = LetteringAnalysis.zones(width: width, height: height, glyphs: glyphs, glyphSize: 0, neighbors: [])
            let far = DistanceMap.squared(to: hole, width: width, height: height)
            var same = 0, close = 0, known = 0, apartSame = 0, apartKnown = 0
            for i in inside.indices where inside[i] == 1 && !hole[i] {
                let d = apart(i), isSame = d < 14
                known += 1; if isSame { same += 1 }; if d < 40 { close += 1 }
                if far[i] > 9 { apartKnown += 1; if isSame { apartSame += 1 } }
            }
            // Right beside the letters there is the noise of compression: a few
            // pixels further out tell whether the background itself is even.
            let share = paper ? 85 : 95, isApartEven = apartKnown >= 60 && apartKnown * 5 >= known && apartSame * 100 >= apartKnown * share
            guard same * 100 >= known * share || isApartEven, close * 100 >= known * 96 else { return ground }
            even = true
            // On an even background that noise goes too: without the letters it
            // would show as their shadow.
            let halo = max(4, Float(glyphSize) * 0.35)
            // Noise stays near the letters. What goes on beyond them, like the
            // white beside a light grey panel, is the picture itself.
            // Lines of text close by have noise of their own.
            let others = LetteringAnalysis.zones(width: width, height: height, glyphs: neighbors.map { $0.insetBy(dx: -glyphSize * 0.2, dy: -glyphSize * 0.2) }, glyphSize: 0, neighbors: [])
            var picture = [Bool](repeating: false, count: hole.count), stack: [Int] = []
            func visit(_ i: Int) { if !picture[i], !hole[i], others[i] == 0, apart(i) >= 12 { picture[i] = true; stack.append(i) } }
            for i in far.indices where far[i] > halo * halo { visit(i) }
            while let i = stack.popLast() {
                let x = i % width
                if x > 0 { visit(i - 1) }
                if x + 1 < width { visit(i + 1) }
                if i >= width { visit(i - width) }
                if i + width < hole.count { visit(i + width) }
            }
            for i in far.indices where far[i] > 0 && far[i] <= halo * halo && apart(i) < 40 && !picture[i] { hole[i] = true }
            return ground
        }
        // Large lettering is repaired at a smaller size first; the pieces are
        // then copied at full size.
        let scale = max(1, min(6, Int((glyphSize / 36).rounded())))
        var page = Layer(width: width, height: height)
        for i in 0..<width * height {
            page.tone[i] = Tone(Float(pixels[i * 4]), Float(pixels[i * 4 + 1]), Float(pixels[i * 4 + 2]))
            page.state[i] = hole[i] ? 1 : 0
        }
        let plain = paper || even
        if plain, let ground {
            let limit: Float = even ? 12 : 80
            for i in page.state.indices where page.state[i] == 0 && LetteringAnalysis.distance(page.tone[i], ground) > limit { page.state[i] = 2 }
        }
        guard page.state.contains(0) else { return 0 }
        smooth(&page)
        if !plain {
            var levels = [page]
            if scale > 1 { levels.append(shrink(page, scale)) }
            while let last = levels.last, min(last.width, last.height) >= 28, levels.count < 6, work(last) > 1_500_000 { levels.append(shrink(last, 2)) }
            // `page` holds the smooth surface now: pieces may stray from it only
            // as far as the surroundings give reason to. Otherwise hair beside
            // a white space would grow on into the white.
            var offsets: [SIMD2<Int32>]? = nil, previous: Layer? = nil
            for n in levels.indices.reversed() where n > 0 || scale == 1 {
                var layer = levels[n]
                let surface = layer.tone
                if let previous, let known = offsets { offsets = enlarge(known, from: previous, to: layer); paint(&layer, offsets!) } else { offsets = peel(&layer, surface) }
                match(&layer, &offsets, surface, rounds: n == 0 ? 2 : 4)
                levels[n] = layer; previous = layer
            }
            if scale > 1, let previous, let known = offsets {
                let full = enlarge(known, from: previous, to: page)
                copyPieces(&page, full)
            } else { page = levels[0] }
        }
        var painted = 0
        for i in 0..<width * height where hole[i] {
            painted += 1
            for c in 0..<3 { pixels[i * 4 + c] = UInt8(min(255, max(0, page.tone[i][c].rounded()))) }
        }
        return painted
    }

    /// The commonest colour between the letters.
    static func commonest(_ pixels: UnsafeBufferPointer<UInt8>, width: Int, height: Int, hole: [Bool], glyphs: [CGRect]) -> Tone? {
        let zones = LetteringAnalysis.zones(width: width, height: height, glyphs: glyphs, glyphSize: 0, neighbors: [])
        var counts = [Int: (sum: Tone, count: Float)]()
        for i in zones.indices where zones[i] == 1 && !hole[i] {
            let t = LetteringAnalysis.tone(pixels, i), bin = (Int(t.x) >> 5) << 6 | (Int(t.y) >> 5) << 3 | Int(t.z) >> 5
            let old = counts[bin] ?? (.zero, 0)
            counts[bin] = (old.sum + t, old.count + 1)
        }
        return counts.max { $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count < $1.value.count }.map { $0.value.sum / $0.value.count }
    }

    private static func work(_ layer: Layer) -> Int {
        let hole = layer.state.reduce(0) { $0 + ($1 == 1 ? 1 : 0) }
        return hole * (layer.state.count - hole)
    }

    struct Layer {
        let width: Int, height: Int
        var tone: [Tone]
        /// 0 known, 1 to be painted, 2 present but not to be copied.
        var state: [UInt8]
        init(width: Int, height: Int) {
            self.width = width; self.height = height
            tone = [Tone](repeating: .zero, count: width * height)
            state = [UInt8](repeating: 0, count: width * height)
        }
    }

    static func shrink(_ layer: Layer, _ factor: Int) -> Layer {
        var small = Layer(width: (layer.width + factor - 1) / factor, height: (layer.height + factor - 1) / factor)
        for y in 0..<small.height { for x in 0..<small.width {
            var sum = Tone.zero, all = Tone.zero, known: Float = 0, count: Float = 0, avoid = false
            for yy in y * factor..<min(layer.height, (y + 1) * factor) { for xx in x * factor..<min(layer.width, (x + 1) * factor) {
                let i = yy * layer.width + xx
                all += layer.tone[i]; count += 1
                if layer.state[i] == 0 { sum += layer.tone[i]; known += 1 } else if layer.state[i] == 2 { avoid = true }
            } }
            let i = y * small.width + x
            small.state[i] = known == count ? 0 : known * 2 >= count && !avoid ? 0 : avoid && known + 0 >= 0 && !holeMajority(layer, x, y, factor) ? 2 : 1
            small.tone[i] = known > 0 ? sum / known : all / count
        } }
        return small
    }

    private static func holeMajority(_ layer: Layer, _ x: Int, _ y: Int, _ factor: Int) -> Bool {
        var hole = 0, count = 0
        for yy in y * factor..<min(layer.height, (y + 1) * factor) { for xx in x * factor..<min(layer.width, (x + 1) * factor) {
            count += 1; if layer.state[yy * layer.width + xx] == 1 { hole += 1 }
        } }
        return hole * 2 >= count
    }

    /// Fill the hole with a smooth surface through its edge: average down to a
    /// small picture, take the missing values back up from it, then relax.
    static func smooth(_ layer: inout Layer) {
        var sizes: [(w: Int, h: Int, tone: [Tone], weight: [Float])] = [(layer.width, layer.height,
            zip(layer.tone, layer.state).map { $1 == 0 ? $0 : .zero }, layer.state.map { $0 == 0 ? 1 : 0 })]
        while let last = sizes.last, last.w > 1 || last.h > 1 {
            let w = (last.w + 1) / 2, h = (last.h + 1) / 2
            var tone = [Tone](repeating: .zero, count: w * h), weight = [Float](repeating: 0, count: w * h)
            for y in 0..<last.h { for x in 0..<last.w {
                let i = y * last.w + x, j = y / 2 * w + x / 2
                tone[j] += last.tone[i] * last.weight[i]; weight[j] += last.weight[i]
            } }
            for j in weight.indices where weight[j] > 0 { tone[j] /= weight[j]; weight[j] = min(1, weight[j]) }
            sizes.append((w, h, tone, weight))
        }
        for n in sizes.indices.dropLast().reversed() {
            let coarse = sizes[n + 1], w = sizes[n].w, h = sizes[n].h
            for y in 0..<h { for x in 0..<w where sizes[n].weight[y * w + x] < 1 {
                let fx = (Float(x) - 0.5) / 2, fy = (Float(y) - 0.5) / 2
                let x0 = max(0, Int(fx.rounded(.down))), y0 = max(0, Int(fy.rounded(.down)))
                let x1 = min(coarse.w - 1, x0 + 1), y1 = min(coarse.h - 1, y0 + 1)
                let tx = min(1, max(0, fx - Float(x0))), ty = min(1, max(0, fy - Float(y0)))
                let top = coarse.tone[y0 * coarse.w + x0] * (1 - tx) + coarse.tone[y0 * coarse.w + x1] * tx
                let bottom = coarse.tone[y1 * coarse.w + x0] * (1 - tx) + coarse.tone[y1 * coarse.w + x1] * tx
                let i = y * w + x, own = sizes[n].weight[i]
                sizes[n].tone[i] = sizes[n].tone[i] * own + (top * (1 - ty) + bottom * ty) * (1 - own)
            } }
        }
        let w = layer.width, h = layer.height
        let holes = layer.state.indices.filter { layer.state[$0] == 1 }
        for i in holes { layer.tone[i] = sizes[0].tone[i] }
        let state = layer.state
        layer.tone.withUnsafeMutableBufferPointer { tone in
            for _ in 0..<24 { for i in holes {
                let x = i % w, y = i / w
                var sum = Tone.zero, count: Float = 0
                if x > 0, state[i - 1] != 2 { sum += tone[i - 1]; count += 1 }
                if x + 1 < w, state[i + 1] != 2 { sum += tone[i + 1]; count += 1 }
                if y > 0, state[i - w] != 2 { sum += tone[i - w]; count += 1 }
                if y + 1 < h, state[i + w] != 2 { sum += tone[i + w]; count += 1 }
                if count > 0 { tone[i] = sum / count }
            } }
        }
    }

    // MARK: Matching pieces

    private static let radius = 3
    /// How strongly a piece is held to the smooth surface.
    private static let pull: Float = 0.06

    static func enlarge(_ offsets: [SIMD2<Int32>], from small: Layer, to large: Layer) -> [SIMD2<Int32>] {
        let fx = Int((Float(large.width) / Float(small.width)).rounded()), fy = Int((Float(large.height) / Float(small.height)).rounded())
        let factor = Int32(max(1, max(fx, fy)))
        var result = [SIMD2<Int32>](repeating: .zero, count: large.width * large.height)
        for y in 0..<large.height { for x in 0..<large.width where large.state[y * large.width + x] == 1 {
            let sx = min(small.width - 1, x / Int(factor)), sy = min(small.height - 1, y / Int(factor))
            result[y * large.width + x] = offsets[sy * small.width + sx] &* factor
        } }
        return result
    }

    /// The first guess at the smallest size: from the edge inwards, each
    /// missing pixel takes the known place that continues its surroundings
    /// best. Lines and patterns run on into the hole this way.
    static func peel(_ layer: inout Layer, _ surface: [Tone]) -> [SIMD2<Int32>]? {
        let w = layer.width, h = layer.height, r = radius
        guard w > 2 * r + 2, h > 2 * r + 2 else { return nil }
        let source = copyable(layer), places = source.indices.filter { source[$0] }
        guard places.count >= 16 else { return nil }
        let depth = DistanceMap.squared(to: layer.state.map { $0 == 0 }, width: w, height: h)
        let order = layer.state.indices.filter { layer.state[$0] == 1 }.sorted { depth[$0] < depth[$1] }
        var known = layer.state.map { $0 == 0 }, field = [SIMD2<Int32>](repeating: .zero, count: w * h)
        layer.tone.withUnsafeMutableBufferPointer { tone in
            for i in order {
                let x = i % w, y = i / w
                var spots: [(offset: Int, tone: Tone)] = []
                for dy in -r...r { for dx in -r...r {
                    let xx = x + dx, yy = y + dy
                    if xx >= 0, yy >= 0, xx < w, yy < h, known[yy * w + xx] { spots.append((dy * w + dx, tone[yy * w + xx])) }
                } }
                spots.sort { abs($0.offset % w) + abs($0.offset / w) < abs($1.offset % w) + abs($1.offset / w) }
                var best = Float.infinity, place = places[0]
                for s in places {
                    let stray = tone[s] - surface[i]
                    var sum = (stray * stray).sum() * Float(spots.count) * pull
                    for spot in spots { let d = tone[s + spot.offset] - spot.tone; sum += (d * d).sum(); if sum >= best { break } }
                    if sum < best { best = sum; place = s }
                }
                tone[i] = tone[place]; known[i] = true
                field[i] = SIMD2(Int32(place % w - x), Int32(place / w - y))
            }
        }
        return field
    }

    /// Places with nothing missing in the piece around them.
    static func copyable(_ layer: Layer) -> [Bool] {
        let w = layer.width, h = layer.height, r = radius
        var table = [Int32](repeating: 0, count: (w + 1) * (h + 1)), result = [Bool](repeating: false, count: w * h)
        for y in 0..<h { var row: Int32 = 0; for x in 0..<w { row += layer.state[y * w + x] == 0 ? 0 : 1; table[(y + 1) * (w + 1) + x + 1] = table[y * (w + 1) + x + 1] + row } }
        for y in r..<h - r { for x in r..<w - r {
            let a = (y - r) * (w + 1), b = (y + r + 1) * (w + 1)
            result[y * w + x] = table[b + x + r + 1] - table[b + x - r] - table[a + x + r + 1] + table[a + x - r] == 0
        } }
        return result
    }

    private static func paint(_ layer: inout Layer, _ field: [SIMD2<Int32>]) {
        let w = layer.width, source = layer.tone
        for i in layer.state.indices where layer.state[i] == 1 {
            let sx = i % w + Int(field[i].x), sy = i / w + Int(field[i].y)
            if sx >= 0, sy >= 0, sx < w, sy < layer.height, layer.state[sy * w + sx] == 0 { layer.tone[i] = source[sy * w + sx] }
        }
    }

    /// Find for every missing pixel the known place whose surroundings look
    /// most alike (PatchMatch) and repaint the pixel from those places.
    static func match(_ layer: inout Layer, _ offsets: inout [SIMD2<Int32>]?, _ surface: [Tone], rounds: Int) {
        let w = layer.width, h = layer.height, r = radius
        guard w > 2 * r + 2, h > 2 * r + 2 else { return }
        let source = copyable(layer), places = source.indices.filter { source[$0] }
        guard places.count >= 16 else { return }
        var near = [Bool](repeating: false, count: w * h)
        let targets = layer.state.indices.filter { layer.state[$0] == 1 }
        for i in targets { near[i] = true }
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func random(_ bound: Int) -> Int { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Int(seed % UInt64(max(1, bound))) }
        var field = offsets ?? [SIMD2<Int32>](repeating: .zero, count: w * h)
        for i in targets {
            let x = i % w, y = i / w, sx = x + Int(field[i].x), sy = y + Int(field[i].y)
            if sx < 0 || sy < 0 || sx >= w || sy >= h || !source[sy * w + sx] {
                let p = places[random(places.count)]; field[i] = SIMD2(Int32(p % w - x), Int32(p / w - y))
            }
        }
        var cost = [Float](repeating: .infinity, count: w * h)
        let state = layer.state
        for round in 0..<rounds {
            layer.tone.withUnsafeBufferPointer { tone in
                /// Difference of the pieces round target `i` and place `s`, given up once above `best`.
                func difference(_ i: Int, _ s: Int, _ best: Float) -> Float {
                    let x = i % w, y = i / w, stray = tone[s] - surface[i], held = (stray * stray).sum() * pull
                    var sum: Float = 0, count: Float = 0
                    for dy in -r...r {
                        let yy = y + dy
                        guard yy >= 0, yy < h else { continue }
                        for dx in -r...r {
                            let xx = x + dx
                            guard xx >= 0, xx < w else { continue }
                            let j = yy * w + xx
                            guard state[j] != 2 else { continue }
                            let d = tone[j] - tone[s + dy * w + dx]
                            // Trust what was there over what was painted.
                            let weight: Float = state[j] == 0 ? 2 : 1
                            sum += (d * d).sum() * weight; count += weight
                        }
                        if sum > best * 147 { return .infinity }
                    }
                    return count > 0 ? sum / count + held : .infinity
                }
                for i in targets { let s = i + Int(field[i].y) * w + Int(field[i].x); cost[i] = difference(i, s, .infinity) }
                for pass in 0..<2 {
                    let forward = (pass + round) % 2 == 0
                    for k in targets.indices {
                        let i = targets[forward ? k : targets.count - 1 - k], x = i % w, y = i / w
                        func attempt(_ offset: SIMD2<Int32>) {
                            let sx = x + Int(offset.x), sy = y + Int(offset.y)
                            guard sx >= 0, sy >= 0, sx < w, sy < h, source[sy * w + sx], offset != field[i] else { return }
                            let value = difference(i, sy * w + sx, cost[i])
                            if value < cost[i] { cost[i] = value; field[i] = offset }
                        }
                        let d = forward ? -1 : 1
                        if x + d >= 0, x + d < w, near[i + d] { attempt(field[i + d]) }
                        if y + d >= 0, y + d < h, near[i + d * w] { attempt(field[i + d * w]) }
                        var span = max(w, h)
                        while span >= 1 {
                            attempt(SIMD2(field[i].x + Int32(random(2 * span + 1) - span), field[i].y + Int32(random(2 * span + 1) - span)))
                            span /= 3
                        }
                    }
                }
            }
            // Repaint from every piece that covers the pixel, close matches first.
            let old = layer.tone
            for i in targets {
                let x = i % w, y = i / w
                var sum = Tone.zero, total: Float = 0
                for dy in -r...r { for dx in -r...r {
                    let xx = x + dx, yy = y + dy
                    guard xx >= 0, yy >= 0, xx < w, yy < h, near[yy * w + xx] else { continue }
                    let j = yy * w + xx, s = i + Int(field[j].y) * w + Int(field[j].x)
                    let weight = 1 / (1 + cost[j] * cost[j] * 0.01)
                    sum += old[s] * weight; total += weight
                } }
                if total > 0 { layer.tone[i] = sum / total }
            }
        }
        offsets = field
    }

    /// Full-size pixels from the places found at the smaller size.
    static func copyPieces(_ layer: inout Layer, _ field: [SIMD2<Int32>]) {
        let w = layer.width, h = layer.height, source = layer.tone, state = layer.state
        for i in state.indices where state[i] == 1 {
            let x = i % w, y = i / w
            var sum = Tone.zero, total: Float = 0
            for dy in -1...1 { for dx in -1...1 {
                let xx = x + dx * 2, yy = y + dy * 2
                guard xx >= 0, yy >= 0, xx < w, yy < h, state[yy * w + xx] == 1 else { continue }
                let offset = field[yy * w + xx], sx = x + Int(offset.x), sy = y + Int(offset.y)
                guard sx >= 0, sy >= 0, sx < w, sy < h, state[sy * w + sx] == 0 else { continue }
                let weight: Float = dx == 0 && dy == 0 ? 2 : 1
                sum += source[sy * w + sx] * weight; total += weight
            } }
            if total > 0 { layer.tone[i] = sum / total }
        }
    }
}
