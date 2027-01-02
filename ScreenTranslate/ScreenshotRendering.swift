import CoreText
import SwiftUI
import UIKit

@MainActor
enum ScreenshotRendering {
    struct TextLayout {
        let sourceRect: CGRect
        let textRect: CGRect
        let fontSize: CGFloat
        let lineLimit: Int
        let coverPadding: CGFloat
        let vertical: VerticalTextLayout?
        let canRender: Bool
        /// Bubble text is centred in the bubble, like lettered dialogue.
        var centered: Bool = false
        /// Empty line spacing included in `textRect`.
        var leading: CGFloat = 0
        var ink: CGRect { textRect.insetBy(dx: 0, dy: leading / 2) }
    }

    /// Keep manual enlargement within free space around neighboring source
    /// regions. Compute once for the page and share with screen/export drawing.
    static func textLayouts(for blocks: [RecognizedBlock], canvasSize: CGSize, textScale: Double) -> [UUID: TextLayout] {
        let positioned = blocks.filter { $0.placement == .overlay }
        let reference = dialogueGlyphSize(positioned, canvasSize: canvasSize)
        let givesWay = Set(positioned.filter { block in
            block.confidence < 0.5 || reference.map { sourceGlyph(block, canvasSize: canvasSize) > $0 * OverlayArrangement.loudness } == true
        }.map(\.id))
        let areas = OverlayArrangement.reducedAreas(positioned.map { block in
            let source = sourceRect(block, canvasSize: canvasSize)
            return OverlayArrangement.Item(id: block.id, source: source, area: bubbleRect(block, canvasSize: canvasSize).map { $0.union(source) } ?? source,
                                           size: sourceGlyph(block, canvasSize: canvasSize), givesWay: givesWay.contains(block.id))
        })
        func layout(_ block: RecognizedBlock, _ scale: Double) -> TextLayout {
            textLayout(for: block, canvasSize: canvasSize, textScale: scale, reference: reference, reduced: areas[block.id])
        }
        let bases = Dictionary(uniqueKeysWithValues: positioned.map { ($0.id, layout($0, min(1, textScale))) })
        let scaled = Dictionary(uniqueKeysWithValues: positioned.map { block in
            let base = bases[block.id]!
            guard textScale > 1 else { return (block.id, base) }
            // Split the available gap equally, so two enlarged neighboring
            // translations cannot each consume all of the same free space.
            func collides(_ layout: TextLayout) -> Bool {
                let expanded = layout.textRect.insetBy(dx: -layout.fontSize * 0.08, dy: -layout.fontSize * 0.08)
                return bases.contains { id, other in
                    guard id != block.id, !base.sourceRect.intersects(other.sourceRect) else { return false }
                    let horizontalGap = max(other.sourceRect.minX - base.sourceRect.maxX, base.sourceRect.minX - other.sourceRect.maxX)
                    let verticalGap = max(other.sourceRect.minY - base.sourceRect.maxY, base.sourceRect.minY - other.sourceRect.maxY)
                    if horizontalGap > 0 && verticalGap <= 0 {
                        return expanded.minX < base.sourceRect.minX - horizontalGap / 2 && other.sourceRect.midX < base.sourceRect.midX
                            || expanded.maxX > base.sourceRect.maxX + horizontalGap / 2 && other.sourceRect.midX > base.sourceRect.midX
                    }
                    if verticalGap > 0 && horizontalGap <= 0 {
                        return expanded.minY < base.sourceRect.minY - verticalGap / 2 && other.sourceRect.midY < base.sourceRect.midY
                            || expanded.maxY > base.sourceRect.maxY + verticalGap / 2 && other.sourceRect.midY > base.sourceRect.midY
                    }
                    return false
                }
            }
            let requested = layout(block, textScale)
            guard collides(requested) else { return (block.id, requested) }
            var low = 1.0, high = textScale, best = base
            for _ in 0..<6 {
                let middle = (low + high) / 2
                let candidate = layout(block, middle)
                if collides(candidate) { high = middle }
                else { low = middle; best = candidate }
            }
            return (block.id, best)
        })
        return separatingOverlaps(scaled, blocks: positioned, givingWay: givesWay, canvasSize: canvasSize, textScale: textScale)
    }

    /// Two translations must never be painted over each other. Confine both
    /// to their own source regions; if those overlap too, keep the dialogue
    /// (or else the larger region) and leave the other region's original
    /// visible (its translation stays available by tapping and in Full Text).
    private static func separatingOverlaps(_ layouts: [UUID: TextLayout], blocks: [RecognizedBlock], givingWay: Set<UUID>, canvasSize: CGSize, textScale: Double) -> [UUID: TextLayout] {
        func area(_ r: CGRect) -> CGFloat { max(0, r.width) * max(0, r.height) }
        func overlaps(_ a: TextLayout, _ b: TextLayout) -> Bool {
            // Fonts differ a lot in line spacing, which covers nothing.
            let shared = a.ink.intersection(b.ink)
            return !shared.isNull && area(shared) > min(area(a.ink), area(b.ink)) * 0.15
        }
        var result = layouts
        let ordered = blocks.sorted { a, b in
            let first = givingWay.contains(a.id), second = givingWay.contains(b.id)
            return first == second ? area(a.boundingBox) > area(b.boundingBox) : second
        }
        for (index, first) in ordered.enumerated() {
            for second in ordered[(index + 1)...] {
                guard let a = result[first.id], let b = result[second.id], a.canRender, b.canRender, overlaps(a, b) else { continue }
                var plainFirst = first, plainSecond = second
                plainFirst.container = nil; plainSecond.container = nil
                let confinedFirst = textLayout(for: plainFirst, canvasSize: canvasSize, textScale: min(1, textScale))
                let confinedSecond = textLayout(for: plainSecond, canvasSize: canvasSize, textScale: min(1, textScale))
                if confinedFirst.canRender && confinedSecond.canRender && !overlaps(confinedFirst, confinedSecond) {
                    result[first.id] = confinedFirst; result[second.id] = confinedSecond
                } else {
                    result[second.id] = TextLayout(sourceRect: b.sourceRect, textRect: b.textRect, fontSize: b.fontSize, lineLimit: b.lineLimit,
                                                   coverPadding: b.coverPadding, vertical: b.vertical, canRender: false, centered: b.centered)
                }
            }
        }
        return result
    }

    /// Typical glyph size of the page's bubble dialogue (canvas points), so a
    /// single odd estimate does not make one bubble much smaller or larger.
    /// Every character counts: sound effects are many, but short.
    static func dialogueGlyphSize(_ blocks: [RecognizedBlock], canvasSize: CGSize) -> CGFloat? {
        let inBubbles = blocks.filter { $0.container != nil }
        guard inBubbles.count >= 2 else { return nil }
        return OverlayArrangement.ordinarySize(inBubbles) { sourceGlyph($0, canvasSize: canvasSize) }
    }

    private static func sourceRect(_ block: RecognizedBlock, canvasSize: CGSize) -> CGRect { canvasRect(block.boundingBox, canvasSize) }
    private static func bubbleRect(_ block: RecognizedBlock, canvasSize: CGSize) -> CGRect? { block.container.map { canvasRect($0, canvasSize) } }
    private static func canvasRect(_ r: CGRect, _ size: CGSize) -> CGRect {
        CGRect(x: r.minX * size.width, y: (1 - r.maxY) * size.height, width: r.width * size.width, height: r.height * size.height)
    }

    private static func sourceGlyph(_ block: RecognizedBlock, canvasSize: CGSize) -> CGFloat {
        block.flow == .vertical ? block.originalColumnWidth * canvasSize.width * 0.94 : block.originalLineHeight * canvasSize.height * 0.8
    }

    /// Lay a bubble's translation out in the free area around its original
    /// text, centred. Chinese is usually shorter than the Japanese it
    /// replaces: use that space for a larger, readable size. The text size
    /// setting moves the target size, but the text always stays inside the
    /// bubble: it shrinks until it fits rather than spill onto the artwork.
    private static func bubbleLayout(for block: RecognizedBlock, text: String, rect: CGRect, area: CGRect, canvasSize: CGSize,
                                     scale: CGFloat, reference: CGFloat?) -> TextLayout {
        let source = max(0.001, sourceGlyph(block, canvasSize: canvasSize))
        // A too-small estimate is raised toward the page's dialogue size;
        // emphasised (large) lettering keeps its own size.
        let anchor = reference.map { max(source, $0 * 0.8) } ?? source
        // Sound effects are large already.
        let isLoud = reference.map { source > $0 * OverlayArrangement.loudness } == true
        let target = anchor * (isLoud ? 1 : 1.3) * scale
        let minimum = min(target, anchor * 0.45)
        if block.flow == .vertical && VerticalTextLayout.supports(text) {
            // As few, evenly filled columns as the bubble's height allows: a
            // one-column caption stays one column, and no column is left with
            // a lone character or only its closing punctuation.
            let layout = VerticalTextLayout.fitting(text, in: area.size, target: target, minimum: minimum)
            return TextLayout(sourceRect: rect, textRect: area, fontSize: layout.fontSize, lineLimit: 1,
                              coverPadding: layout.fontSize * 0.06, vertical: layout, canRender: layout.fits, centered: true)
        }
        let metrics = glyphMetrics(for: text)
        func measured(_ size: CGFloat) -> CGRect {
            (text as NSString).boundingRect(with: CGSize(width: max(0.0001, area.width), height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: OverlayTypeface.font(size)], context: nil)
        }
        func fits(_ size: CGFloat) -> Bool {
            let bounds = measured(size)
            return bounds.height <= area.height + size * 0.01 && bounds.width <= area.width + size * 0.01
        }
        var size = target
        while !fits(size) && size * 0.92 >= minimum { size *= 0.92 }
        let used = min(area.height, measured(size).height + size * 0.02)
        let textRect = CGRect(x: area.minX, y: area.midY - used / 2, width: area.width, height: used)
        return TextLayout(sourceRect: rect, textRect: textRect, fontSize: size,
                          lineLimit: max(1, Int((used + size * 0.001) / (size * metrics.lineHeightRatio))),
                          coverPadding: block.originalLineHeight * canvasSize.height * 0.06, vertical: nil, canRender: fits(size), centered: true)
    }

    /// Recover a font size from each OCR line's typographic height, not the
    /// paragraph union or a fixed viewport size. Include fallback-font leading.
    /// All distances scale with the image; there is no viewport-point minimum.
    static func textLayout(for block: RecognizedBlock, canvasSize: CGSize, textScale: Double, text: String? = nil, reference: CGFloat? = nil, reduced: CGRect? = nil) -> TextLayout {
        let text = text ?? block.translation
        let rect = sourceRect(block, canvasSize: canvasSize)
        let lineHeight = max(0.0001, block.originalLineHeight * canvasSize.height)
        let scale = textScale.isFinite && textScale > 0 ? CGFloat(textScale) : 1
        if let reduced {
            guard !reduced.isEmpty else {
                return TextLayout(sourceRect: rect, textRect: rect, fontSize: lineHeight, lineLimit: 1, coverPadding: 0, vertical: nil, canRender: false)
            }
            return bubbleLayout(for: block, text: text, rect: rect, area: reduced, canvasSize: canvasSize, scale: scale, reference: reference)
        }
        if let bubble = bubbleRect(block, canvasSize: canvasSize) {
            return bubbleLayout(for: block, text: text, rect: rect, area: bubble.union(rect), canvasSize: canvasSize, scale: scale, reference: reference)
        }
        if block.flow == .vertical && VerticalTextLayout.supports(text) {
            let preferred = max(0.001, block.originalColumnWidth * canvasSize.width * 0.94)
            let base = VerticalTextLayout(text: text, size: rect.size, preferred: preferred, scale: min(1, scale))
            let layout = scale > 1 ? VerticalTextLayout(scaling: base, by: scale) : base
            // Manual enlargement must not silently turn a complete vertical
            // translation back into the original. Grow its text area around
            // the same anchor; the background still covers only the source.
            let textRect = scale > 1 ? CGRect(x: rect.midX - rect.width * scale / 2, y: rect.midY - rect.height * scale / 2,
                width: rect.width * scale, height: rect.height * scale) : rect
            return TextLayout(sourceRect: rect, textRect: textRect, fontSize: layout.fontSize, lineLimit: 1,
                              coverPadding: layout.fontSize * 0.06, vertical: layout, canRender: layout.fits)
        }
        let metrics = glyphMetrics(for: text)
        let preferred = block.flow == .vertical ? block.originalColumnWidth * canvasSize.width * 0.94 : lineHeight / metrics.lineHeightRatio
        let fitted = fittedFontSize(for: text, in: rect, preferred: preferred, metrics: metrics)
        // Fit at 100% first. Fitting again after this multiplication would undo
        // the user's enlargement whenever a translated region is already full.
        let fontSize = fitted * scale
        let fontLineHeight = fontSize * metrics.lineHeightRatio
        let leading = max(0, fontLineHeight - fontSize * metrics.inkRatio)
        // Manual enlargement may exceed a single original line's ink box.
        // Keep a complete line visible while the background still covers only
        // the original region; clipping the enlarged glyph defeats the slider.
        let textHeight = max(rect.height, fontSize * metrics.inkRatio) + leading
        let textRect = CGRect(x: rect.minX, y: rect.midY - textHeight / 2, width: rect.width, height: textHeight)
        let bounds = (text as NSString).boundingRect(with: CGSize(width: max(0.0001, textRect.width), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: OverlayTypeface.font(fontSize)], context: nil)
        return TextLayout(sourceRect: rect, textRect: textRect, fontSize: fontSize,
                          lineLimit: max(1, Int((textRect.height + fontSize * 0.001) / fontLineHeight)),
                          coverPadding: lineHeight * 0.06, vertical: nil,
                          canRender: bounds.height <= textRect.height + fontSize * 0.01 && bounds.width <= textRect.width + fontSize * 0.01, leading: leading)
    }

    private struct GlyphMetrics {
        let inkRatio: CGFloat
        let lineHeightRatio: CGFloat
    }

    private static func glyphMetrics(for text: String) -> GlyphMetrics {
        // CTLine includes actual fallback glyphs (e.g. Chinese/Japanese), unlike
        // capHeight alone. Bound measurement work on long model responses.
        let sample = String(text.prefix(256)).replacingOccurrences(of: "\n", with: " ")
        let referenceFont = OverlayTypeface.font(100)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: sample, attributes: [
            .font: referenceFont
        ]) as CFAttributedString)
        let height = CTLineGetImageBounds(line, nil).height
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        let inkRatio = height.isFinite && height > 0 ? min(1.5, max(0.5, height / 100)) : 1
        // Fallback CJK/Arabic fonts can have different ascent and descent from
        // the chosen font. Measure the actual text, including those runs.
        // Text/NSString also reserve the primary font's line height when every
        // visible glyph comes from a fallback font. Use the larger of the two.
        let lineHeight = max(referenceFont.lineHeight, ascent + descent + leading) / 100
        return GlyphMetrics(inkRatio: inkRatio, lineHeightRatio: lineHeight.isFinite ? max(inkRatio, lineHeight) : 1.5)
    }

    private static func fittedFontSize(for text: String, in rect: CGRect, preferred: CGFloat, metrics: GlyphMetrics) -> CGFloat {
        func fits(_ size: CGFloat) -> Bool {
            let font = OverlayTypeface.font(size)
            let leading = max(0, size * (metrics.lineHeightRatio - metrics.inkRatio))
            let bounds = (text as NSString).boundingRect(
                with: CGSize(width: max(0.0001, rect.width), height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font], context: nil)
            return bounds.height <= rect.height + leading + size * 0.001 && bounds.width <= rect.width + size * 0.001
        }
        if fits(preferred) { return preferred }
        // Long translations can shrink moderately relative to their own source,
        // never relative to a fixed global font. Tap still reveals the full text.
        var lower = preferred * 0.75, upper = preferred
        for _ in 0..<8 {
            let middle = (lower + upper) / 2
            if fits(middle) { lower = middle } else { upper = middle }
        }
        return lower
    }

    static func palette(for document: TranslationDocument) -> [UUID: SampledColor] {
        guard let image = uprightImage(for: document) else { return [:] }
        return sampledPalette(image: image, blocks: document.blocks)
    }

    static func paletteAsync(for document: TranslationDocument) async -> [UUID: SampledColor] {
        guard let image = uprightImage(for: document) else { return [:] }
        let blocks = document.blocks
        return await Task.detached(priority: .userInitiated) {
            sampledPalette(image: image, blocks: blocks)
        }.value
    }

    private static func uprightImage(for document: TranslationDocument) -> CGImage? {
        guard document.image.size.width > 0, document.image.size.height > 0 else { return nil }
        let factor = min(1, 640 / max(document.image.size.width, document.image.size.height))
        let size = CGSize(width: max(1, floor(document.image.size.width * factor)), height: max(1, floor(document.image.size.height * factor)))
        let format = UIGraphicsImageRendererFormat()
        format.preferredRange = .standard
        format.scale = 1
        format.opaque = true
        let upright = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            UIColor.white.setFill(); renderer.fill(CGRect(origin: .zero, size: size))
            document.image.draw(in: CGRect(origin: .zero, size: size))
        }
        return upright.cgImage
    }

    private nonisolated static func sampledPalette(image: CGImage, blocks: [RecognizedBlock]) -> [UUID: SampledColor] {
        // The bitmap is at most 640px on its longest edge. CPU rendering avoids
        // compiling a Metal pipeline on the extension's UI thread for this copy.
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return [:] }
        return Dictionary(uniqueKeysWithValues: blocks.filter { $0.placement == .overlay }.map { block in
            (block.id, BackgroundSampling.sample(pixels: bytes, width: width, height: height, region: block.boundingBox))
        })
    }

    nonisolated struct RestoredRegion: Sendable {
        let image: CGImage
        /// Normalized top-left image coordinates, including sampling margin.
        let rect: CGRect
    }

    /// Clean backgrounds for these regions, or for every region that is drawn.
    /// They are made side by side: the caller bounds how many it asks for.
    static func restorationsAsync(for document: TranslationDocument, regions: Set<UUID>? = nil) async -> [UUID: RestoredRegion] {
        guard let image = restorationImage(document.image) else { return [:] }
        let blocks = document.blocks.filter { $0.placement == .overlay && (regions?.contains($0.id) ?? $0.shouldOverlay(showUnchanged: false)) }
        return await restore(image, blocks: blocks, among: document.blocks)
    }

    /// Bound the accumulated patches too, not only each temporary crop.
    static func retaining(_ known: [UUID: RestoredRegion], and new: [UUID: RestoredRegion]) -> [UUID: RestoredRegion] {
        var result = known
        var pixels = known.values.reduce(0) { $0 + $1.image.width * $1.image.height }
        for (id, patch) in new where pixels + patch.image.width * patch.image.height <= 4_000_000 {
            result[id] = patch
            pixels += patch.image.width * patch.image.height
        }
        return result
    }

    private static func restorationImage(_ image: UIImage) -> CGImage? {
        // Imported images are already upright. Keep that storage and downsample
        // only individual text patches, not another full 2048px bitmap.
        if image.imageOrientation == .up { return image.cgImage }
        return try? ScreenshotInput.bounded(image).cgImage
    }

    private nonisolated static func restore(_ image: CGImage, blocks: [RecognizedBlock], among all: [RecognizedBlock]) async -> [UUID: RestoredRegion] {
        await withTaskGroup(of: (UUID, RestoredRegion?).self) { group in
            for block in blocks {
                let others = neighbors(of: block, among: all)
                group.addTask(priority: .userInitiated) {
                    (block.id, autoreleasepool { restoreRegion(image, block: block, neighbors: others) })
                }
            }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
    }

    private nonisolated static func neighbors(of block: RecognizedBlock, among all: [RecognizedBlock]) -> [CGRect] {
        all.filter { $0.placement == .overlay && $0.id != block.id }.map(\.boundingBox)
    }

    private nonisolated static func restoreRegion(_ image: CGImage, block: RecognizedBlock, neighbors: [CGRect]) -> RestoredRegion? {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let font = block.flow == .vertical ? block.originalColumnWidth * width : block.originalLineHeight * height
        let source = CGRect(x: block.boundingBox.minX * width, y: (1 - block.boundingBox.maxY) * height,
                            width: block.boundingBox.width * width, height: block.boundingBox.height * height)
        let rect = source.insetBy(dx: -font, dy: -font).integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !rect.isEmpty, let crop = image.cropping(to: rect) else { return nil }
        let factor = min(1, 2048 / max(width, height), sqrt(390_000 / (rect.width * rect.height)))
        let w = max(1, Int(ceil(rect.width * factor))), h = max(1, Int(ceil(rect.height * factor)))
        let sx = CGFloat(w) / rect.width, sy = CGFloat(h) / rect.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let rendered = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let cg = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            cg.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard rendered, !Task.isCancelled else { return nil }
        func local(_ box: CGRect) -> CGRect {
            CGRect(x: (box.minX * width - rect.minX) * sx, y: ((1 - box.maxY) * height - rect.minY) * sy, width: box.width * width * sx, height: box.height * height * sy)
        }
        let patch = LetteringRemoval.clear(pixels: bytes, width: w, height: h, source: local(block.boundingBox),
                                           glyphs: (block.sourceGlyphBoxes ?? [block.boundingBox]).map(local), glyphSize: font * min(sx, sy),
                                           neighbors: neighbors.map(local), paper: block.container != nil)
        guard patch.changedPixels > 0, !Task.isCancelled else { return nil }
        let transparent = TextInkRestoration.compositingPixels(original: bytes, patch: patch)
        guard let provider = CGDataProvider(data: Data(transparent) as CFData),
              let restored = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
                decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return RestoredRegion(image: restored, rect: CGRect(x: rect.minX / width, y: rect.minY / height, width: rect.width / width, height: rect.height / height))
    }

    /// The colours to draw a translation in. Natural style keeps those of the
    /// original text; the other styles use plain contrast.
    static func lettering(for block: RecognizedBlock, on background: SampledColor, appearance: TranslationAppearance) -> Lettering {
        switch appearance {
        case .natural: Lettering.replacing(block.lettering, on: background)
        case .readable: Lettering(fill: [1, 1, 1], outline: [0, 0, 0])
        case .minimal: Lettering.replacing(nil, on: background)
        }
    }

    /// `keeping`: lettering that stays (see `OverlayArrangement.kept`).
    static func drawRestoration(_ restored: RestoredRegion?, keeping: [CGRect] = [], canvas: CGSize, in context: CGContext) {
        guard let restored else { return }
        let r = restored.rect
        let rect = CGRect(x: r.minX * canvas.width, y: r.minY * canvas.height, width: r.width * canvas.width, height: r.height * canvas.height)
        context.saveGState()
        for box in keeping.map({ canvasRect($0, canvas) }) where box.intersects(rect) {
            context.addRect(rect.union(box).insetBy(dx: -1, dy: -1))
            context.addRect(box)
            context.clip(using: .evenOdd)
        }
        context.translateBy(x: rect.minX, y: rect.maxY); context.scaleBy(x: 1, y: -1)
        context.draw(restored.image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    /// Render an already processed document without repeating OCR or translation.
    static func translatedImage(_ document: TranslationDocument, palette: [UUID: SampledColor], textScale: Double, showUnchanged: Bool = false) -> UIImage {
        let width: CGFloat = 390
        let naturalSize = CGSize(width: width, height: width * document.image.size.height / max(1, document.image.size.width))
        let format = UIGraphicsImageRendererFormat()
        format.preferredRange = .standard
        format.scale = min(3, 2560 / max(naturalSize.width, naturalSize.height))
        format.opaque = true
        // The renderer rounds fractional pixel dimensions up. Draw through the
        // same pixel boundary so an opaque canvas cannot leave a black last row.
        let size = CGSize(width: ceil(naturalSize.width * format.scale) / format.scale,
                          height: ceil(naturalSize.height * format.scale) / format.scale)
        var restorations: [UUID: RestoredRegion] = [:]
        if let image = restorationImage(document.image) {
            for block in document.blocks where block.shouldOverlay(showUnchanged: showUnchanged) {
                let restored = autoreleasepool { restoreRegion(image, block: block, neighbors: neighbors(of: block, among: document.blocks)) }
                if let restored { restorations = retaining(restorations, and: [block.id: restored]) }
            }
        }
        let layouts = textLayouts(for: document.blocks, canvasSize: size, textScale: textScale)
        let kept = OverlayArrangement.kept(document.blocks, drawn: Set(document.blocks.filter { $0.shouldOverlay(showUnchanged: showUnchanged) && layouts[$0.id]?.canRender == true }.map(\.id)))
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            document.image.draw(in: CGRect(origin: .zero, size: size))
            for block in document.blocks where block.shouldOverlay(showUnchanged: showUnchanged) {
                guard let layout = layouts[block.id] else { continue }
                if layout.canRender { drawRestoration(restorations[block.id], keeping: kept, canvas: size, in: renderer.cgContext) }
            }
            for block in document.blocks where block.shouldOverlay(showUnchanged: showUnchanged) {
                guard let layout = layouts[block.id] else { continue }
                guard layout.canRender else { continue } // Keep the original intact rather than paint a fragment/ellipsis.
                let color = palette[block.id] ?? SampledColor(red: 1, green: 1, blue: 1)
                drawText(block.translation, layout: layout, lettering: lettering(for: block, on: color, appearance: .natural),
                         isRTL: document.target.isRightToLeft, in: renderer.cgContext)
            }
        }
    }

    /// Shared by the interactive Canvas and exported image, so neither path can
    /// silently substitute a fixed font or truncate a vertical translation.
    static func drawText(_ text: String, layout: TextLayout, lettering: Lettering, isRTL: Bool, in context: CGContext) {
        guard layout.canRender else { return }
        context.saveGState()
        context.clip(to: layout.textRect.insetBy(dx: -layout.fontSize * 0.08, dy: -layout.fontSize * 0.08))
        UIGraphicsPushContext(context)
        func color(_ tone: [Double]) -> UIColor { UIColor(red: tone[0], green: tone[1], blue: tone[2], alpha: 1) }
        let font = OverlayTypeface.font(layout.fontSize)
        let fill = color(lettering.fill), mark = lettering.mark.map(color)
        func inked(_ text: String, _ paragraph: NSParagraphStyle? = nil) -> NSMutableAttributedString {
            var base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fill]
            if let paragraph { base[.paragraphStyle] = paragraph }
            let result = NSMutableAttributedString(string: text, attributes: base)
            guard let mark else { return result }
            for index in text.indices where Lettering.marks.contains(text[index]) {
                result.addAttribute(.foregroundColor, value: mark, range: NSRange(index...index, in: text))
            }
            return result
        }
        // A single negative strokeWidth fills first, then paints a centered
        // outline over the glyph. At small image-relative sizes that can erase
        // thin CJK strokes. Paint the outline first and the intact fill last.
        let outline: [NSAttributedString.Key: Any] = [.strokeColor: color(lettering.outline ?? [1, 1, 1]), .strokeWidth: 10]
        for outlined in [true, false] {
            func prepared(_ text: NSMutableAttributedString) -> NSAttributedString {
                if outlined { text.addAttributes(outline, range: NSRange(location: 0, length: text.length)) }
                return text
            }
            if let vertical = layout.vertical {
                for glyph in vertical.glyphs {
                    let text = inked(glyph.text), size = text.size()
                    prepared(text).draw(at: CGPoint(x: layout.textRect.minX + glyph.center.x - size.width / 2,
                                                    y: layout.textRect.minY + glyph.center.y - size.height / 2))
                }
            } else {
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = layout.centered ? .center : (isRTL ? .right : .left)
                paragraph.lineBreakMode = .byWordWrapping
                prepared(inked(text, paragraph)).draw(with: layout.textRect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            }
        }
        UIGraphicsPopContext()
        context.restoreGState()
    }
}
