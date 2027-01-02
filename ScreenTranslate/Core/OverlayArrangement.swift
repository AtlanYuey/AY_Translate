import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Who gives way when translations compete for the same place. A page is read
/// for its dialogue: sound effects and guesses take the room that is left.
nonisolated enum OverlayArrangement {
    /// Lettering this many times the ordinary size is a sound effect, a shout
    /// or a title.
    static let loudness: CGFloat = 1.7

    /// The size most of the surely read characters are set in.
    static func ordinarySize(_ blocks: [RecognizedBlock], size: (RecognizedBlock) -> CGFloat) -> CGFloat? {
        var read: [(size: CGFloat, count: Int)] = []
        for block in blocks where block.placement == .overlay && block.confidence >= 0.5 {
            let line = (size: size(block), count: block.original.filter(\.isLetter).count)
            if line.size > 0 && line.count > 0 { read.append(line) }
        }
        read.sort { $0.size < $1.size }
        let total = read.reduce(0) { $0 + $1.count }
        var passed = 0
        for line in read {
            passed += line.count
            if passed * 2 >= total { return line.size }
        }
        return nil
    }

    struct Item: Sendable {
        let id: UUID
        /// Where the original is, and where its translation may go.
        let source: CGRect, area: CGRect
        let size: CGFloat
        /// Loud lettering or a guess.
        let givesWay: Bool
    }

    /// The areas that had to become smaller. An empty one means that there is
    /// no room: the original stays as it is.
    static func reducedAreas(_ items: [Item]) -> [UUID: CGRect] {
        var taken = items.filter { !$0.givesWay }.map(\.area)
        var result: [UUID: CGRect] = [:]
        // Small lettering has the least room to give away.
        for item in items.filter(\.givesWay).sorted(by: { $0.source.width * $0.source.height < $1.source.width * $1.source.height }) {
            var area = item.area
            for other in taken {
                let shared = area.intersection(other)
                guard !shared.isNull, min(shared.width, shared.height) > item.size * 0.1 else { continue }
                area = [CGRect(x: area.minX, y: area.minY, width: other.minX - area.minX, height: area.height),
                        CGRect(x: other.maxX, y: area.minY, width: area.maxX - other.maxX, height: area.height),
                        CGRect(x: area.minX, y: area.minY, width: area.width, height: other.minY - area.minY),
                        CGRect(x: area.minX, y: other.maxY, width: area.width, height: area.maxY - other.maxY)]
                    .filter { $0.size.width > 0 && $0.size.height > 0 }
                    .max { $0.width * $0.height < $1.width * $1.height } ?? .zero
            }
            if min(area.width, area.height) < item.size * 0.45 { area = .zero }
            if area != item.area { result[item.id] = area }
            taken.append(area == .zero ? item.source : area)
        }
        return result
    }

    /// Lettering that stays on the page (not translated, or without room for
    /// its translation). Clearing the text beside it must not touch it.
    static func kept(_ blocks: [RecognizedBlock], drawn: Set<UUID>) -> [CGRect] {
        func glyphs(_ block: RecognizedBlock) -> [CGRect] { block.sourceGlyphBoxes?.isEmpty == false ? block.sourceGlyphBoxes! : [block.boundingBox] }
        let positioned = blocks.filter { $0.placement == .overlay }
        let cleared = positioned.filter { drawn.contains($0.id) }
        return positioned.filter { !drawn.contains($0.id) }.flatMap { block -> [CGRect] in
            let beside = cleared.filter { $0.boundingBox.intersects(block.boundingBox) }.flatMap(glyphs)
            // Where both readings claim the same ink, the drawn one has it.
            return glyphs(block).filter { glyph in
                !beside.contains { other in
                    let shared = other.intersection(glyph)
                    return !shared.isNull && shared.width * shared.height > glyph.width * glyph.height * 0.35
                }
            }
        }
    }
}
