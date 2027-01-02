import XCTest
@testable import ScreenTranslationCore

final class OverlayArrangementTests: XCTestCase {
    private func item(_ area: CGRect, size: CGFloat, givesWay: Bool) -> OverlayArrangement.Item {
        OverlayArrangement.Item(id: UUID(), source: area, area: area, size: size, givesWay: givesWay)
    }

    func testASoundEffectTakesTheRoomTheDialogueLeaves() throws {
        let dialogue = item(CGRect(x: 100, y: 40, width: 60, height: 100), size: 15, givesWay: false)
        let effect = item(CGRect(x: 0, y: 0, width: 130, height: 200), size: 60, givesWay: true)
        let covered = item(CGRect(x: 105, y: 50, width: 40, height: 40), size: 40, givesWay: true)
        let areas = OverlayArrangement.reducedAreas([effect, dialogue, covered])
        XCTAssertNil(areas[dialogue.id], "The dialogue keeps its place")
        XCTAssertEqual(areas[effect.id], CGRect(x: 0, y: 0, width: 100, height: 200))
        XCTAssertEqual(areas[covered.id], .zero, "Nothing is left: the original stays")
    }

    func testClearingLeavesTheNeighbourThatIsNotTranslated() {
        func block(_ x: Double, _ width: Double) -> RecognizedBlock {
            RecognizedBlock(id: UUID(), original: "あい", translation: "", boundingBox: CGRect(x: x, y: 0.2, width: width, height: 0.4), confidence: 0.9, flow: .vertical,
                            sourceGlyphBoxes: [0.4, 0.2].map { CGRect(x: x, y: $0, width: width, height: 0.2) })
        }
        let drawn = block(0.1, 0.2), beside = block(0.28, 0.1), same = block(0.12, 0.1)
        XCTAssertEqual(OverlayArrangement.kept([drawn, beside, same], drawn: [drawn.id]), beside.sourceGlyphBoxes)
    }
}
