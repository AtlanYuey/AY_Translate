import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import ScreenTranslationCore

final class TextLineDecodingTests: XCTestCase {
    func testLinesOnTheMapStayApartAndGrowBackToTheirLettering() {
        let width = 40, height = 30
        var map = [Float](repeating: 0, count: width * height)
        func fill(_ rect: (x: Int, y: Int, w: Int, h: Int), _ value: Float) {
            for y in rect.y..<(rect.y + rect.h) { for x in rect.x..<(rect.x + rect.w) { map[y * width + x] = value } }
        }
        fill((5, 4, 4, 20), 0.9); fill((15, 4, 4, 20), 0.8)
        fill((30, 2, 6, 6), 0.2) // seen, but not clearly enough
        let areas = TextLineDecoding.areas(map, width: width, height: height)
        XCTAssertEqual(areas.map(\.core), [CGRect(x: 5, y: 4, width: 4, height: 20), CGRect(x: 15, y: 4, width: 4, height: 20)])
        XCTAssertEqual(areas[0].grown(1.5), CGRect(x: 2.5, y: 1.5, width: 9, height: 25))
    }

    func testALeaningLineKeepsItsDirectionAndSize() throws {
        // A column 60 long and 8 thick, its foot 15 degrees to the left. Map
        // pixels are twice as wide on the page as they are high.
        let width = 50, height = 100, angle = 15 * Double.pi / 180
        var map = [Float](repeating: 0, count: width * height)
        for y in 0..<height { for x in 0..<width {
            let px = (Double(x) + 0.5) * 2 - 50, py = Double(y) + 0.5 - 50
            let along = py * cos(angle) - px * sin(angle), across = px * cos(angle) + py * sin(angle)
            if abs(along) <= 30, abs(across) <= 4 { map[y * width + x] = 0.9 }
        } }
        let lean = try XCTUnwrap(TextLineDecoding.areas(map, width: width, height: height, pixel: CGSize(width: 2, height: 1)).first?.lean)
        XCTAssertEqual(lean.direction.dx, -sin(angle), accuracy: 0.03)
        XCTAssertEqual(lean.direction.dy, cos(angle), accuracy: 0.03)
        XCTAssertEqual(lean.length, 60, accuracy: 4)
        XCTAssertEqual(lean.thickness, 8, accuracy: 3)
        let head = lean.point(at: 0, ratio: 0)
        XCTAssertEqual(head.x, 50 + 30 * sin(angle), accuracy: 3)
        XCTAssertEqual(head.y, 50 - 30 * cos(angle), accuracy: 3)
    }

    func testRepeatedSymbolsAreOneCharacterUnlessABlankSeparatesThem() {
        let vocabulary = TextLineDecoding.vocabulary(Data("あ\n\u{3000}\nい\n".utf8))
        XCTAssertEqual(vocabulary, ["", "あ", "\u{3000}", "い", " "])
        let line = TextLineDecoding.line(symbols: [0, 1, 1, 0, 1, 3, 3, 0], confidences: [1, 0.9, 0.2, 1, 0.8, 0.7, 0.1, 1], vocabulary: vocabulary)
        XCTAssertEqual(line.text, "ああい")
        XCTAssertEqual(line.confidence, 0.8, accuracy: 0.001)
        XCTAssertEqual(line.positions, [1.5 / 8, 4.5 / 8, 5.5 / 8])
    }

    func testAVerticalLongVowelMarkIsNotTheNumberOne() {
        for (read, meant) in [("このケ一キは", "このケーキは"), ("コ一ヒ一を", "コーヒーを"), ("しかし一一", "しかしーー"), ("ねえ一！", "ねえー！"),
                              ("パン一つ", "パン一つ"), ("ペン一本", "ペン一本"), ("もう一度", "もう一度"), ("一口だけ", "一口だけ"), ("その一", "その一")] {
            XCTAssertEqual(TextLineDecoding.restoringLongVowels(read), meant)
        }
    }

    func testTheBundledVocabularyMatchesTheModel() throws {
        let file = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../ScreenTranslate/Core/TextReader/TextLineVocabulary.txt").standardizedFileURL
        // 19,053 characters, the blank and the space.
        XCTAssertEqual(TextLineDecoding.vocabulary(try Data(contentsOf: file)).count, 19_055)
    }

    func testALongPageIsReadInOverlappingParts() {
        XCTAssertEqual(TextLineDecoding.windows(width: 1290, height: 2796).count, 1)
        let parts = TextLineDecoding.windows(width: 500, height: 3000)
        XCTAssertEqual(parts.first?.minY, 0)
        XCTAssertEqual(parts.last?.maxY, 3000)
        for (a, b) in zip(parts, parts.dropFirst()) { XCTAssertGreaterThanOrEqual(a.maxY - b.minY, 100) }
    }
}
