import CoreGraphics
import Darwin

private typealias Stop = (CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)

func drawIcon(in context: CGContext, size: CGFloat, monochrome: Bool, paused: Bool = false) {
    let unit = size / 100
    context.scaleBy(x: unit, y: unit)
    if monochrome {
        drawMonochromeIcon(in: context, paused: paused)
    } else {
        drawColorIcon(in: context, unit: unit, paused: paused)
    }
}

private func makeSquirclePath(in rect: CGRect, exponent: CGFloat) -> CGPath {
    let (cx, cy, rx, ry) = (rect.midX, rect.midY, rect.width / 2, rect.height / 2)
    let power = 2.0 / exponent
    let steps = 160
    let path = CGMutablePath()
    for i in 0..<steps {
        let theta = CGFloat(i) * (2.0 * .pi / CGFloat(steps))
        let ct = cos(theta)
        let st = sin(theta)
        let point = CGPoint(
            x: cx + rx * (ct >= 0 ? 1 : -1) * pow(abs(ct), power),
            y: cy + ry * (st >= 0 ? 1 : -1) * pow(abs(st), power))
        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    path.closeSubpath()
    return path
}

private func drawMonochromeIcon(in context: CGContext, paused: Bool) {
    context.addPath(makeSquirclePath(in: CGRect(x: 9, y: 9, width: 82, height: 82), exponent: 4.5))
    context.setStrokeColor(gray: 0, alpha: paused ? 0.45 : 1)
    context.setLineWidth(7.2)
    context.strokePath()

    context.move(to: CGPoint(x: 31, y: 41))
    context.addLine(to: CGPoint(x: 50, y: 60))
    context.addLine(to: CGPoint(x: 69, y: 41))
    context.setLineWidth(10)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.strokePath()
}

private func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1, in space: CGColorSpace) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

private func makeGradient(space: CGColorSpace, stops: [Stop]) -> CGGradient {
    let colors = stops.map { rgba($0.1, $0.2, $0.3, $0.4, in: space) } as CFArray
    return CGGradient(colorsSpace: space, colors: colors, locations: stops.map(\.0))!
}

private func fillLinear(
    in context: CGContext, path: CGPath, space: CGColorSpace, stops: [Stop], start: CGPoint, end: CGPoint
) {
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.drawLinearGradient(
        makeGradient(space: space, stops: stops), start: start, end: end,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()
}

private func fillRadial(
    in context: CGContext, clipPath: CGPath, space: CGColorSpace, stops: [Stop], center: CGPoint, radius: CGFloat
) {
    context.saveGState()
    context.addPath(clipPath)
    context.clip()
    context.drawRadialGradient(
        makeGradient(space: space, stops: stops), startCenter: center, startRadius: 0, endCenter: center,
        endRadius: radius, options: [])
    context.restoreGState()
}

private func strokeLinear(
    in context: CGContext, path: CGPath, lineWidth: CGFloat, cap: CGLineCap = .butt, join: CGLineJoin = .miter,
    space: CGColorSpace, stops: [Stop], start: CGPoint, end: CGPoint
) {
    context.saveGState()
    context.addPath(path)
    context.setLineWidth(lineWidth)
    context.setLineCap(cap)
    context.setLineJoin(join)
    context.replacePathWithStrokedPath()
    context.clip()
    context.drawLinearGradient(
        makeGradient(space: space, stops: stops), start: start, end: end,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()
}

private func drawColorIcon(in context: CGContext, unit: CGFloat, paused: Bool) {
    let space = CGColorSpaceCreateDeviceRGB()
    let outerPath = makeSquirclePath(in: CGRect(x: 8.5, y: 8.5, width: 83, height: 83), exponent: 4.5)
    let facePath = makeSquirclePath(in: CGRect(x: 16.0, y: 20.0, width: 68, height: 64.5), exponent: 4.4)

    if paused {
        context.saveGState()
        context.setAlpha(0.58)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
    }
    defer {
        if paused {
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    // Outer Liquid Glass tile shadow and smoked charcoal slab with internal refractive glows.
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -1.4 * unit), blur: 3.2 * unit,
        color: rgba(0, 0, 0, paused ? 0.30 : 0.45, in: space))
    context.addPath(outerPath)
    context.setFillColor(rgba(0.04, 0.05, 0.07, 1, in: space))
    context.fillPath()
    context.restoreGState()

    fillLinear(
        in: context, path: outerPath, space: space,
        stops: paused
            ? [
                (0.0, 0.24, 0.24, 0.26, 0.96),
                (0.48, 0.145, 0.145, 0.16, 0.97),
                (1.0, 0.09, 0.09, 0.105, 0.99),
            ]
            : [
                (0.0, 0.21, 0.21, 0.23, 0.96),
                (0.48, 0.10, 0.105, 0.12, 0.97),
                (1.0, 0.048, 0.050, 0.06, 0.99),
            ],
        start: CGPoint(x: 34, y: 91.5), end: CGPoint(x: 66, y: 8.5))
    if !paused {
        fillRadial(
            in: context, clipPath: outerPath, space: space,
            stops: [(0.0, 1.0, 0.62, 0.24, 0.24), (0.50, 0.85, 0.40, 0.12, 0.08), (1.0, 0.40, 0.15, 0.05, 0.0)],
            center: CGPoint(x: 22, y: 82), radius: 46)
    }
    fillRadial(
        in: context, clipPath: outerPath, space: space,
        stops: paused
            ? [(0.0, 0.65, 0.67, 0.72, 0.12), (0.55, 0.40, 0.42, 0.46, 0.04), (1.0, 0.15, 0.16, 0.18, 0.0)]
            : [(0.0, 0.78, 0.84, 0.95, 0.22), (0.55, 0.45, 0.52, 0.65, 0.06), (1.0, 0.15, 0.18, 0.24, 0.0)],
        center: CGPoint(x: 78, y: 14), radius: 44)

    // Recessed well shadow and floating sculpted glass keycap deck.
    context.saveGState()
    context.addPath(outerPath)
    context.clip()
    context.setShadow(
        offset: CGSize(width: 0, height: -2.0 * unit), blur: 3.6 * unit,
        color: rgba(0, 0, 0, paused ? 0.45 : 0.68, in: space))
    context.addPath(facePath)
    context.setFillColor(rgba(0.04, 0.05, 0.08, 1, in: space))
    context.fillPath()
    context.restoreGState()

    fillLinear(
        in: context, path: facePath, space: space,
        stops: paused
            ? [
                (0.0, 0.31, 0.31, 0.33, 0.88),
                (0.35, 0.21, 0.21, 0.23, 0.86),
                (0.76, 0.15, 0.15, 0.165, 0.90),
                (1.0, 0.19, 0.19, 0.21, 0.92),
            ]
            : [
                (0.0, 0.34, 0.34, 0.37, 0.86),
                (0.35, 0.19, 0.195, 0.22, 0.84),
                (0.76, 0.115, 0.12, 0.138, 0.88),
                (1.0, 0.175, 0.175, 0.20, 0.90),
            ],
        start: CGPoint(x: 42, y: 84.5), end: CGPoint(x: 58, y: 20.0))
    fillRadial(
        in: context, clipPath: facePath, space: space,
        stops: [(0.0, 0.05, 0.05, 0.065, 0.36), (0.62, 0.08, 0.08, 0.10, 0.12), (1.0, 0.60, 0.60, 0.65, 0.0)],
        center: CGPoint(x: 50, y: 49), radius: 34)
    fillRadial(
        in: context, clipPath: facePath, space: space,
        stops: paused
            ? [(0.0, 0.85, 0.85, 0.88, 0.12), (0.45, 0.72, 0.72, 0.75, 0.04), (1.0, 0.60, 0.60, 0.65, 0.0)]
            : [(0.0, 1.0, 0.98, 0.96, 0.22), (0.45, 0.85, 0.84, 0.88, 0.07), (1.0, 0.65, 0.65, 0.70, 0.0)],
        center: CGPoint(x: 48, y: 92), radius: 40)
    if !paused {
        fillRadial(
            in: context, clipPath: facePath, space: space,
            stops: [(0.0, 1.0, 0.56, 0.16, 0.28), (0.55, 1.0, 0.45, 0.10, 0.08), (1.0, 0.8, 0.3, 0.05, 0.0)],
            center: CGPoint(x: 31, y: 70), radius: 22)
    }
    fillLinear(
        in: context, path: facePath, space: space,
        stops: paused
            ? [
                (0.0, 1.0, 1.0, 1.0, 0.06), (0.38, 1.0, 1.0, 1.0, 0.015), (0.50, 1.0, 1.0, 1.0, 0.0), (1.0, 1, 1, 1, 0),
            ]
            : [
                (0.0, 1.0, 1.0, 1.0, 0.12), (0.38, 1.0, 1.0, 1.0, 0.03), (0.50, 1.0, 1.0, 1.0, 0.0), (1.0, 1, 1, 1, 0),
            ],
        start: CGPoint(x: 16, y: 86), end: CGPoint(x: 78, y: 28))

    // Directional specular glass rims clipped inside each deck + subtle outer hairline.
    context.saveGState()
    context.addPath(facePath)
    context.clip()
    strokeLinear(
        in: context, path: facePath, lineWidth: 2.2, space: space,
        stops: paused
            ? [
                (0.0, 0.82, 0.83, 0.86, 0.44),
                (0.28, 0.72, 0.73, 0.76, 0.16),
                (0.55, 0.46, 0.47, 0.50, 0.06),
                (0.82, 0.62, 0.63, 0.67, 0.14),
                (1.0, 0.74, 0.75, 0.78, 0.26),
            ]
            : [
                (0.0, 1.0, 0.99, 0.97, 0.78),
                (0.28, 0.88, 0.86, 0.88, 0.25),
                (0.55, 0.48, 0.48, 0.54, 0.08),
                (0.82, 0.72, 0.74, 0.80, 0.20),
                (1.0, 0.88, 0.88, 0.92, 0.42),
            ],
        start: CGPoint(x: 26, y: 84.5), end: CGPoint(x: 74, y: 20.0))
    context.restoreGState()

    context.saveGState()
    context.addPath(outerPath)
    context.clip()
    strokeLinear(
        in: context, path: outerPath, lineWidth: 2.4, space: space,
        stops: paused
            ? [
                (0.0, 0.80, 0.81, 0.84, 0.40),
                (0.25, 0.68, 0.69, 0.72, 0.16),
                (0.55, 0.42, 0.43, 0.46, 0.08),
                (0.85, 0.58, 0.60, 0.64, 0.14),
                (1.0, 0.72, 0.73, 0.77, 0.26),
            ]
            : [
                (0.0, 1.0, 0.97, 0.94, 0.72),
                (0.25, 0.86, 0.82, 0.80, 0.26),
                (0.55, 0.42, 0.42, 0.48, 0.10),
                (0.85, 0.68, 0.72, 0.80, 0.22),
                (1.0, 0.84, 0.86, 0.92, 0.42),
            ],
        start: CGPoint(x: 20, y: 91.5), end: CGPoint(x: 80, y: 8.5))
    context.restoreGState()

    context.addPath(outerPath)
    context.setStrokeColor(rgba(0, 0, 0, 0.35, in: space))
    context.setLineWidth(0.75)
    context.strokePath()

    // Luminous amber Escape glyph (omitted below 48 px for small-size legibility; muted slate when paused).
    let showEscape = unit >= 0.48
    if showEscape {
        let center = CGPoint(x: 32.5, y: 68.5)
        let r: CGFloat = 5.4
        let diag: CGFloat = 0.7071067811865475
        let tip = CGPoint(x: center.x - diag * r * 0.06, y: center.y + diag * r * 0.06)
        let head = r * 0.56
        let escPath = CGMutablePath()
        escPath.addArc(
            center: center, radius: r, startAngle: 170 * .pi / 180, endAngle: 96 * .pi / 180, clockwise: false)
        escPath.move(to: CGPoint(x: center.x - diag * r * 1.32, y: center.y + diag * r * 1.32))
        escPath.addLine(to: tip)
        escPath.move(to: CGPoint(x: tip.x - head, y: tip.y))
        escPath.addLine(to: tip)
        escPath.addLine(to: CGPoint(x: tip.x, y: tip.y + head))

        if !paused {
            let escGlow = rgba(1.0, 0.58, 0.18, 0.82, in: space)
            context.saveGState()
            context.setShadow(offset: .zero, blur: 2.2 * unit, color: escGlow)
            context.addPath(escPath)
            context.setStrokeColor(escGlow)
            context.setLineWidth(2.1)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokePath()
            context.restoreGState()
        }

        strokeLinear(
            in: context, path: escPath, lineWidth: 2.1, cap: .round, join: .round, space: space,
            stops: paused
                ? [(0.0, 0.70, 0.71, 0.74, 0.90), (1.0, 0.54, 0.55, 0.58, 0.85)]
                : [(0.0, 1.0, 0.84, 0.52, 1.0), (1.0, 1.0, 0.56, 0.20, 0.96)],
            start: CGPoint(x: center.x, y: center.y + r * 1.4), end: CGPoint(x: center.x, y: center.y - r * 1.1))
    }

    // Luminous etched Control chevron with contact shadow and subtle backlit halo (subdued when paused).
    let (baseY, peakY): (CGFloat, CGFloat) = showEscape ? (39.5, 56.5) : (42.5, 60.0)
    let ctrlPath = CGMutablePath()
    ctrlPath.move(to: CGPoint(x: 34.0, y: baseY))
    ctrlPath.addLine(to: CGPoint(x: 50.0, y: peakY))
    ctrlPath.addLine(to: CGPoint(x: 66.0, y: baseY))
    let ctrlWidth: CGFloat = showEscape ? 8.0 : 9.4

    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -0.9 * unit), blur: 1.6 * unit,
        color: rgba(0, 0, 0, paused ? 0.35 : 0.60, in: space))
    context.addPath(ctrlPath)
    context.setStrokeColor(paused ? rgba(0.68, 0.69, 0.72, 0.92, in: space) : rgba(0.95, 0.97, 1.0, 1.0, in: space))
    context.setLineWidth(ctrlWidth)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.strokePath()
    context.restoreGState()

    if !paused {
        let ctrlGlow = rgba(1.0, 0.98, 0.95, 0.40, in: space)
        context.saveGState()
        context.setShadow(offset: .zero, blur: 3.4 * unit, color: ctrlGlow)
        context.addPath(ctrlPath)
        context.setStrokeColor(ctrlGlow)
        context.setLineWidth(ctrlWidth * 0.92)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
        context.restoreGState()
    }

    strokeLinear(
        in: context, path: ctrlPath, lineWidth: ctrlWidth, cap: .round, join: .round, space: space,
        stops: paused
            ? [(0.0, 0.74, 0.75, 0.78, 0.95), (0.65, 0.66, 0.67, 0.70, 0.92), (1.0, 0.56, 0.57, 0.60, 0.88)]
            : [(0.0, 1.0, 1.0, 1.0, 1.0), (0.65, 0.95, 0.95, 0.97, 0.98), (1.0, 0.82, 0.83, 0.87, 0.94)],
        start: CGPoint(x: 50, y: peakY + 4), end: CGPoint(x: 50, y: baseY - 4))
}
