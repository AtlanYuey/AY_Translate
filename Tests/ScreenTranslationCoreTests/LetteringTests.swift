import XCTest
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import ScreenTranslationCore

/// Letters are drawn here as bars with an outline, on backgrounds that used to
/// keep a halo, a shadow or the whole letter.
final class LetteringTests: XCTestCase {
    private typealias Tone = (Double, Double, Double)
    private let width = 200, height = 260, glyph = 36.0
    private let boxes = [CGRect(x: 82, y: 40, width: 36, height: 180)]

    /// The letters' fill: four blocks of three strokes each.
    private var strokes: [Bool] {
        var mask = [Bool](repeating: false, count: width * height)
        for n in 0..<4 {
            let top = 44 + n * 44
            for (x, y, w, h) in [(86, top, 28, 6), (97, top, 6, 34), (86, top + 28, 28, 6)] {
                for yy in y..<y + h { for xx in x..<x + w { mask[yy * width + xx] = true } }
            }
        }
        return mask
    }

    private func picture(_ background: (Int, Int) -> Tone, fill: Tone? = nil, outline: Tone? = nil, outlineWidth: Float = 4, heart: Tone? = nil) -> [UInt8] {
        let far = DistanceMap.squared(to: strokes, width: width, height: height)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height { for x in 0..<width {
            let i = y * width + x
            var tone = background(x, y)
            func blend(_ over: Tone, _ share: Double) { tone = (tone.0 + (over.0 - tone.0) * share, tone.1 + (over.1 - tone.1) * share, tone.2 + (over.2 - tone.2) * share) }
            if let outline { blend(outline, Double(min(1, max(0, outlineWidth + 0.5 - far[i].squareRoot())))) }
            if let fill { blend(heart != nil && y > 170 ? heart! : fill, Double(min(1, max(0, 1 - far[i].squareRoot())))) }
            pixels[i * 4] = UInt8(tone.0.rounded()); pixels[i * 4 + 1] = UInt8(tone.1.rounded()); pixels[i * 4 + 2] = UInt8(tone.2.rounded())
        } }
        return pixels
    }

    private func analysis(_ pixels: [UInt8]) throws -> LetteringAnalysis {
        try XCTUnwrap(LetteringAnalysis(pixels: pixels, width: width, height: height, glyphs: boxes, glyphSize: glyph))
    }

    private func cleared(_ pixels: [UInt8], paper: Bool) -> [UInt8] {
        LetteringRemoval.clear(pixels: pixels, width: width, height: height, source: boxes[0], glyphs: boxes, glyphSize: glyph, neighbors: [], paper: paper).pixels
    }

    private func assertColor(_ color: [Double]?, _ tone: Tone, _ message: String, line: UInt = #line) {
        guard let color else { return XCTFail("No colour: " + message, line: line) }
        for (value, expected) in zip(color, [tone.0, tone.1, tone.2]) { XCTAssertEqual(value * 255, expected, accuracy: 24, message, line: line) }
    }

    /// The largest difference, per channel, from the picture without letters.
    private func remains(_ result: [UInt8], _ clean: [UInt8]) -> Int {
        zip(result, clean).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
    }

    func testHaloInATranslucentBubbleGoesWithTheLettersAndTheHeartKeepsItsColour() throws {
        // The drawing shines through the bubble, so its paper is not even.
        let paper = { (x: Int, y: Int) -> Tone in (206 + Double(y) / 12, 214 + Double(y) / 14, 232) }
        let page = picture(paper, fill: (18, 18, 22), outline: (255, 255, 255), heart: (238, 70, 110))
        let found = try analysis(page)
        assertColor(found.lettering.fill, (18, 18, 22), "Black letters")
        assertColor(found.lettering.outline, (255, 255, 255), "White halo")
        assertColor(found.lettering.mark, (238, 70, 110), "Red heart")
        XCTAssertLessThanOrEqual(remains(cleared(page, paper: true), picture(paper)), 8, "Neither halo nor shadow stays")
    }

    func testDarkOutlinedLettersOnADarkSceneAreFoundAndCleared() throws {
        let scene = { (x: Int, y: Int) -> Tone in (36 + Double(y) / 8, 30, 50 + Double(x) / 10) }
        let page = picture(scene, fill: (118, 16, 44), outline: (255, 255, 255))
        let found = try analysis(page)
        assertColor(found.lettering.fill, (118, 16, 44), "Dark red, though close to the scene")
        assertColor(found.lettering.outline, (255, 255, 255), "White outline")
        XCTAssertLessThanOrEqual(remains(cleared(page, paper: false), picture(scene)), 12)
    }

    func testClearingBesideArtworkOnWhiteDoesNotContinueTheArtwork() {
        let side = { (x: Int, y: Int) -> Tone in x < 64 ? ((x / 3 + y / 7) % 3 == 0 ? (20, 20, 20) : (200, 200, 200)) : (255, 255, 255) }
        XCTAssertLessThanOrEqual(remains(cleared(picture(side, fill: (10, 10, 10)), paper: false), picture(side)), 6)
    }

    func testClearingOnAPanelLeavesItsEdgeAlone() {
        // A light grey panel is nearly as bright as the white beside it.
        let panel = { (x: Int, y: Int) -> Tone in x < 76 ? (255, 255, 255) : (235, 235, 235) }
        XCTAssertLessThanOrEqual(remains(cleared(picture(panel, fill: (10, 10, 10)), paper: false), picture(panel)), 4)
    }

    func testTranslationsTakeTheOriginalLookAndStayReadable() throws {
        let white = SampledColor(red: 1, green: 1, blue: 1), night = SampledColor(red: 0.1, green: 0.08, blue: 0.16)
        // Black letters on white that compression turned a little grey.
        let plain = Lettering.replacing(Lettering(fill: [0.07, 0.07, 0.09]), on: white)
        XCTAssertEqual(plain, Lettering(fill: [0, 0, 0], outline: [1, 1, 1]))
        XCTAssertEqual(Lettering.replacing(nil, on: night), Lettering(fill: [1, 1, 1], outline: [0, 0, 0]))
        // On an even background nothing is drawn round letters that had no outline.
        let grey = SampledColor(red: 0.92, green: 0.92, blue: 0.92, isEven: true)
        XCTAssertEqual(Lettering.replacing(Lettering(fill: [0.1, 0.1, 0.1]), on: grey), Lettering(fill: [0, 0, 0], outline: [0.92, 0.92, 0.92]))
        // An outline makes dark red readable on a dark scene: keep both.
        let effect = Lettering.replacing(Lettering(fill: [0.46, 0.06, 0.17], outline: [0.99, 0.99, 0.99]), on: night)
        XCTAssertEqual(effect, Lettering(fill: [0.46, 0.06, 0.17], outline: [1, 1, 1]))
        // Without one, a pale colour is darkened on white, a dark one lightened at night.
        let pale = Lettering.replacing(Lettering(fill: [0.85, 0.65, 0.62], mark: [1, 0.4, 0.5]), on: white)
        XCTAssertGreaterThan(pale.fill[0], pale.fill[2], "The hue stays")
        XCTAssertLessThan(pale.fill[0], 0.62)
        XCTAssertEqual(pale.mark, [1, 0.4, 0.5])
        let blue = Lettering.replacing(Lettering(fill: [0.15, 0.2, 0.6]), on: night)
        XCTAssertGreaterThan(blue.fill[2], blue.fill[0])
        XCTAssertGreaterThanOrEqual(BackgroundSampling.contrast(blue.fill, [night.red, night.green, night.blue]), 4.5)
        // Speaker colours keep lines apart; black and unknown ones never do.
        XCTAssertTrue(BackgroundSampling.inksDiffer([0.62, 0.28, 0.24], [0.22, 0.28, 0.68]))
        XCTAssertFalse(BackgroundSampling.inksDiffer([0.62, 0.28, 0.24], [0.60, 0.30, 0.25]))
        XCTAssertFalse(BackgroundSampling.inksDiffer(Lettering(fill: [0.07, 0.07, 0.09]).color, [0.22, 0.28, 0.68]))
        // Thin brown pen strokes with a washed-out fringe: the core counts.
        let brown = try analysis(picture({ _, _ in (255, 255, 255) }, fill: (158, 71, 61)))
        assertColor(brown.lettering.color, (158, 71, 61), "Brown pen")
        XCTAssertNil(brown.lettering.outline)
    }
}
