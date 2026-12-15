import CoreGraphics

func drawIcon(in context: CGContext, size: CGFloat, monochrome: Bool) {
    context.scaleBy(x: size / 100, y: size / 100)
    if monochrome {
        drawMonochromeIcon(in: context)
    } else {
        drawColorIcon(in: context, unit: size / 100)
    }
}

private func makeSquirclePath(in rect: CGRect, radiusFactor: CGFloat) -> CGPath {
    let (x, y, w, h) = (rect.minX, rect.minY, rect.width, rect.height)
    let r = min(w, h) * radiusFactor
    let (k, c) = (r * 1.28, r * 0.42)
    let path = CGMutablePath()
    path.move(to: CGPoint(x: x + k, y: y))
    path.addLine(to: CGPoint(x: x + w - k, y: y))
    path.addCurve(
        to: CGPoint(x: x + w, y: y + k), control1: CGPoint(x: x + w - c, y: y), control2: CGPoint(x: x + w, y: y + c))
    path.addLine(to: CGPoint(x: x + w, y: y + h - k))
    path.addCurve(
        to: CGPoint(x: x + w - k, y: y + h), control1: CGPoint(x: x + w, y: y + h - c),
        control2: CGPoint(x: x + w - c, y: y + h))
    path.addLine(to: CGPoint(x: x + k, y: y + h))
    path.addCurve(
        to: CGPoint(x: x, y: y + h - k), control1: CGPoint(x: x + c, y: y + h), control2: CGPoint(x: x, y: y + h - c))
    path.addLine(to: CGPoint(x: x, y: y + k))
    path.addCurve(to: CGPoint(x: x + k, y: y), control1: CGPoint(x: x, y: y + c), control2: CGPoint(x: x + c, y: y))
    path.closeSubpath()
    return path
}

private func drawMonochromeIcon(in context: CGContext) {
    context.addPath(makeSquirclePath(in: CGRect(x: 9, y: 9, width: 82, height: 82), radiusFactor: 0.23))
    context.setStrokeColor(gray: 0, alpha: 1)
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

private func fillGradient(
    in context: CGContext, path: CGPath, space: CGColorSpace,
    colors: [(CGFloat, CGFloat, CGFloat, CGFloat)], top: CGFloat, bottom: CGFloat
) {
    context.saveGState()
    context.addPath(path)
    context.clip()
    let cgColors = colors.compactMap { CGColor(colorSpace: space, components: [$0.0, $0.1, $0.2, $0.3]) } as CFArray
    let gradient = CGGradient(colorsSpace: space, colors: cgColors, locations: [0.0, 0.55, 1.0])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 50, y: top), end: CGPoint(x: 50, y: bottom), options: [])
    context.restoreGState()
}

private func drawColorIcon(in context: CGContext, unit: CGFloat) {
    let space = CGColorSpaceCreateDeviceRGB()
    let outerPath = makeSquirclePath(in: CGRect(x: 8.5, y: 8.5, width: 83, height: 83), radiusFactor: 0.228)
    let facePath = makeSquirclePath(in: CGRect(x: 16.5, y: 20.5, width: 67, height: 63.5), radiusFactor: 0.215)

    for (path, offsetY, blur, alpha, fill) in [
        (outerPath, -0.9, 2.1, 0.40, CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1)),
        (facePath, -0.8, 1.2, 0.55, CGColor(red: 0.16, green: 0.18, blue: 0.21, alpha: 1)),
    ] as [(CGPath, CGFloat, CGFloat, CGFloat, CGColor)] {
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: offsetY * unit), blur: blur * unit, color: CGColor(gray: 0, alpha: alpha))
        context.addPath(path)
        context.setFillColor(fill)
        context.fillPath()
        context.restoreGState()
        if path === outerPath {
            fillGradient(
                in: context, path: outerPath, space: space,
                colors: [(0.23, 0.25, 0.29, 1), (0.12, 0.135, 0.165, 1), (0.065, 0.072, 0.09, 1)],
                top: 91.5, bottom: 8.5)
        } else {
            fillGradient(
                in: context, path: facePath, space: space,
                colors: [(0.25, 0.275, 0.32, 1), (0.175, 0.195, 0.23, 1), (0.135, 0.15, 0.18, 1)],
                top: 84, bottom: 20.5)
        }
    }

    for (path, color) in [
        (facePath, CGColor(red: 0.78, green: 0.83, blue: 0.90, alpha: 0.22)),
        (outerPath, CGColor(red: 0.65, green: 0.70, blue: 0.78, alpha: 0.28)),
    ] {
        context.addPath(path)
        context.setStrokeColor(color)
        context.setLineWidth(1.1)
        context.strokePath()
    }

    let showEscape = unit >= 0.48
    if showEscape {
        context.saveGState()
        let center = CGPoint(x: 32.0, y: 69.0)
        let r: CGFloat = 5.8
        let diag: CGFloat = 0.7071067811865475
        let tip = CGPoint(x: center.x - diag * r * 0.08, y: center.y + diag * r * 0.08)
        let head = r * 0.56
        context.setStrokeColor(CGColor(red: 0.60, green: 0.68, blue: 0.78, alpha: 0.92))
        context.setLineWidth(2.0)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addArc(
            center: center, radius: r, startAngle: 172 * .pi / 180, endAngle: 98 * .pi / 180, clockwise: false)
        context.strokePath()
        context.move(to: CGPoint(x: center.x - diag * r * 1.28, y: center.y + diag * r * 1.28))
        context.addLine(to: tip)
        context.strokePath()
        context.move(to: CGPoint(x: tip.x - head, y: tip.y))
        context.addLine(to: tip)
        context.addLine(to: CGPoint(x: tip.x, y: tip.y + head))
        context.strokePath()
        context.restoreGState()
    }

    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -0.45 * unit), blur: 0.8 * unit, color: CGColor(gray: 0, alpha: 0.50))
    let (baseY, peakY): (CGFloat, CGFloat) = showEscape ? (40.5, 56.5) : (43.0, 59.5)
    context.move(to: CGPoint(x: 34.5, y: baseY))
    context.addLine(to: CGPoint(x: 50, y: peakY))
    context.addLine(to: CGPoint(x: 65.5, y: baseY))
    context.setStrokeColor(CGColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1))
    context.setLineWidth(showEscape ? 8.2 : 9.4)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.strokePath()
    context.restoreGState()
}
