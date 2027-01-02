import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

nonisolated struct SampledColor: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    /// One colour all round the text, so nothing has to set letters off.
    var isEven = false

    var usesDarkText: Bool {
        func linear(_ channel: Double) -> Double { channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue) > 0.179
    }
}

/// RGBA bitmap rows run from the top edge; Vision regions use a bottom-left
/// origin. Convert that boundary explicitly before sampling the perimeter.
nonisolated enum BackgroundSampling {
    /// WCAG contrast of two colours (RGB, 0–1).
    static func contrast(_ a: [Double], _ b: [Double]) -> Double {
        func luminance(_ c: [Double]) -> Double {
            func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c[0]) + 0.7152 * linear(c[1]) + 0.0722 * linear(c[2])
        }
        let first = luminance(a), second = luminance(b)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    /// Keep the lettering hue but darken it (on a dark background: lighten it)
    /// until it reads clearly on the background it is drawn over.
    static func readableInk(_ ink: [Double], on background: SampledColor) -> [Double] {
        let paper = [background.red, background.green, background.blue]
        var color = ink
        for _ in 0..<12 where contrast(color, paper) < 4.5 {
            color = color.map { background.usesDarkText ? $0 * 0.85 : 1 - (1 - $0) * 0.85 }
        }
        return color
    }

    /// The light "paper" of a region (Vision-normalized) is skin-coloured
    /// rather than white or a flat tint: an enclosed face, hand or body, whose
    /// features must not be read as lettering.
    static func isSkinTone(pixels: [UInt8], width: Int, height: Int, region: CGRect) -> Bool {
        guard width > 0, height > 0, pixels.count >= width * height * 4 else { return false }
        let left = max(0, Int(region.minX * Double(width))), right = min(width - 1, Int(region.maxX * Double(width)))
        let top = max(0, Int((1 - region.maxY) * Double(height))), bottom = min(height - 1, Int((1 - region.minY) * Double(height)))
        guard left <= right, top <= bottom else { return false }
        let step = max(1, Int(Double((right - left + 1) * (bottom - top + 1)).squareRoot() / 60))
        var light = 0, skin = 0
        for y in stride(from: top, through: bottom, by: step) { for x in stride(from: left, through: right, by: step) {
            let i = (y * width + x) * 4
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            let luminance = (r * 299 + g * 587 + b * 114) / 1000
            guard luminance >= 170 else { continue }
            light += 1
            // Warm and ordered R > G > B, clearly away from neutral paper.
            if r - g >= 9 && g - b >= 7 && r - b >= 26 { skin += 1 }
        } }
        return light >= 12 && skin * 2 >= light
    }

    /// Ink colours of two text regions that clearly differ (speaker colours).
    static func inksDiffer(_ a: [Double]?, _ b: [Double]?) -> Bool {
        guard let a, let b, a.count == 3, b.count == 3 else { return false }
        let dr = a[0] - b[0], dg = a[1] - b[1], db = a[2] - b[2]
        let distance: Double = (dr * dr + dg * dg + db * db).squareRoot()
        return distance > 0.22
    }

    static func sample(pixels: [UInt8], width: Int, height: Int, region: CGRect) -> SampledColor {
        guard width > 0, height > 0, pixels.count >= width * height * 4 else {
            return SampledColor(red: 1, green: 1, blue: 1)
        }
        let left = Int(region.minX * Double(width)), right = Int(region.maxX * Double(width))
        let firstRow = Int((1 - region.maxY) * Double(height))
        let lastRow = Int((1 - region.minY) * Double(height))
        var points: [(Int, Int)] = []
        for step in 0...10 {
            let x = left + (right - left) * step / 10
            let y = firstRow + (lastRow - firstRow) * step / 10
            points += [(x, firstRow - 2), (x, lastRow + 2), (left - 2, y), (right + 2, y)]
        }
        var bins: [Int: [(Int, Int, Int)]] = [:]
        for (x, y) in points where x >= 0 && x < width && y >= 0 && y < height {
            let i = (y * width + x) * 4
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            let bin = (r / 16) * 256 + (g / 16) * 16 + b / 16
            bins[bin, default: []].append((r, g, b))
        }
        guard let dominant = bins.max(by: { $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count < $1.value.count })?.value, !dominant.isEmpty else {
            return SampledColor(red: 1, green: 1, blue: 1)
        }
        let count = Double(dominant.count)
        let r = Double(dominant.reduce(0) { $0 + $1.0 }) / count, g = Double(dominant.reduce(0) { $0 + $1.1 }) / count, b = Double(dominant.reduce(0) { $0 + $1.2 }) / count
        let all = bins.values.joined()
        let same = all.filter { abs(Double($0.0) - r) <= 12 && abs(Double($0.1) - g) <= 12 && abs(Double($0.2) - b) <= 12 }.count
        return SampledColor(red: r / 255, green: g / 255, blue: b / 255, isEven: same * 10 >= all.count * 9)
    }
}
