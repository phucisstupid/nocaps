import CoreGraphics
import Foundation

private func renderIconPixels(size: Int, monochrome: Bool, paused: Bool = false) -> [UInt8] {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    var rgba = [UInt8](repeating: 0, count: size * size * 4)
    let ok = rgba.withUnsafeMutableBytes { buffer -> Bool in
        guard
            let context = CGContext(
                data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8,
                bytesPerRow: size * 4, space: colorSpace, bitmapInfo: bitmapInfo
            )
        else { return false }
        drawIcon(in: context, size: CGFloat(size), monochrome: monochrome, paused: paused)
        return true
    }
    assert(ok)
    return rgba
}

private func alphaStats(_ rgba: [UInt8]) -> (sum: Int, max: UInt8) {
    var sum = 0
    var peak: UInt8 = 0
    for i in stride(from: 3, to: rgba.count, by: 4) {
        let a = rgba[i]
        sum += Int(a)
        if a > peak { peak = a }
    }
    return (sum, peak)
}

private func escapeRegionWarmScore(_ rgba: [UInt8], size: Int) -> Int {
    // CG user space Escape glyph is around (x: 32.5%, y: 68.5%), so top-down buffer y is around 31.5%.
    let x0 = Int(Double(size) * 0.20)
    let x1 = Int(Double(size) * 0.45)
    let y0 = Int(Double(size) * 0.18)
    let y1 = Int(Double(size) * 0.44)
    var score = 0
    for y in y0..<y1 {
        for x in x0..<x1 {
            let offset = (y * size + x) * 4
            let r = Int(rgba[offset])
            let b = Int(rgba[offset + 2])
            let a = rgba[offset + 3]
            if a > 0 && r > b + 40 {
                score += r - b
            }
        }
    }
    return score
}

func checkIcon() {
    // Monochrome menu bar icon (active and paused) renders pure black strokes with transparent corners.
    for size in [18, 36] {
        let active = renderIconPixels(size: size, monochrome: true, paused: false)
        let paused = renderIconPixels(size: size, monochrome: true, paused: true)
        assert(active[3] == 0 && active[active.count - 1] == 0)
        assert(paused[3] == 0 && paused[paused.count - 1] == 0)
        for i in stride(from: 0, to: active.count, by: 4) {
            assert(active[i] == 0 && active[i + 1] == 0 && active[i + 2] == 0)
            assert(paused[i] == 0 && paused[i + 1] == 0 && paused[i + 2] == 0)
        }
        let activeStats = alphaStats(active)
        let pausedStats = alphaStats(paused)
        assert(activeStats.max > 200 && activeStats.sum > 0)
        assert(pausedStats.max > 0 && pausedStats.max < activeStats.max)
        assert(pausedStats.sum > 0 && pausedStats.sum < activeStats.sum)
    }

    // Color icon below 48 px omits the Escape glyph for small-size legibility.
    for size in [16, 20, 24, 32, 40] {
        let active = renderIconPixels(size: size, monochrome: false, paused: false)
        let paused = renderIconPixels(size: size, monochrome: false, paused: true)
        assert(active[3] == 0 && active[active.count - 1] == 0)
        assert(paused[3] == 0 && paused[paused.count - 1] == 0)
        let activeStats = alphaStats(active)
        let pausedStats = alphaStats(paused)
        assert(activeStats.max == 255 && activeStats.sum > 0)
        assert(pausedStats.max > 100 && pausedStats.max < 200)
        assert(pausedStats.sum > 0 && pausedStats.sum < activeStats.sum)
        assert(active != paused)
        assert(escapeRegionWarmScore(paused, size: size) == 0)
    }

    // Color icon at >= 48 px renders the luminous amber Escape glyph; paused variant dims and desaturates it.
    for size in [48, 64, 128] {
        let active = renderIconPixels(size: size, monochrome: false, paused: false)
        let paused = renderIconPixels(size: size, monochrome: false, paused: true)
        assert(active[3] == 0 && active[active.count - 1] == 0)
        assert(paused[3] == 0 && paused[paused.count - 1] == 0)
        let activeStats = alphaStats(active)
        let pausedStats = alphaStats(paused)
        assert(activeStats.max == 255 && pausedStats.max > 100 && pausedStats.max < 200)
        assert(pausedStats.sum < activeStats.sum)
        assert(active != paused)
        let activeWarm = escapeRegionWarmScore(active, size: size)
        let pausedWarm = escapeRegionWarmScore(paused, size: size)
        assert(activeWarm > 0 && pausedWarm == 0)
    }

    // Escape glyph presence scales sharply across the 48 px threshold.
    let warm32 = escapeRegionWarmScore(renderIconPixels(size: 32, monochrome: false, paused: false), size: 32)
    let warm64 = escapeRegionWarmScore(renderIconPixels(size: 64, monochrome: false, paused: false), size: 64)
    assert(warm64 > warm32 * 4)

    print("Icon rendering: monochrome, small/large color, Escape threshold, and paused variant passed")
}
