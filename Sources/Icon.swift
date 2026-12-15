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
    let x = rect.minX
    let y = rect.minY
    let w = rect.width
    let h = rect.height
    let r = min(w, h) * radiusFactor
    let k = r * 1.28
    let c = r * 0.42
    let path = CGMutablePath()
    path.move(to: CGPoint(x: x + k, y: y))
    path.addLine(to: CGPoint(x: x + w - k, y: y))
    path.addCurve(
        to: CGPoint(x: x + w, y: y + k),
        control1: CGPoint(x: x + w - c, y: y),
        control2: CGPoint(x: x + w, y: y + c)
    )
    path.addLine(to: CGPoint(x: x + w, y: y + h - k))
    path.addCurve(
        to: CGPoint(x: x + w - k, y: y + h),
        control1: CGPoint(x: x + w, y: y + h - c),
        control2: CGPoint(x: x + w - c, y: y + h)
    )
    path.addLine(to: CGPoint(x: x + k, y: y + h))
    path.addCurve(
        to: CGPoint(x: x, y: y + h - k),
        control1: CGPoint(x: x + c, y: y + h),
        control2: CGPoint(x: x, y: y + h - c)
    )
    path.addLine(to: CGPoint(x: x, y: y + k))
    path.addCurve(
        to: CGPoint(x: x + k, y: y),
        control1: CGPoint(x: x, y: y + c),
        control2: CGPoint(x: x + c, y: y)
    )
    path.closeSubpath()
    return path
}

private func drawMonochromeIcon(in context: CGContext) {
    let cap = makeSquirclePath(in: CGRect(x: 9, y: 9, width: 82, height: 82), radiusFactor: 0.23)
    context.addPath(cap)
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

private func makeGradient(
    space: CGColorSpace,
    colors: [(CGFloat, CGFloat, CGFloat, CGFloat)],
    locations: [CGFloat]
) -> CGGradient {
    let cgColors =
        colors.compactMap {
            CGColor(colorSpace: space, components: [$0.0, $0.1, $0.2, $0.3])
        } as CFArray
    return CGGradient(colorsSpace: space, colors: cgColors, locations: locations)!
}

private func drawEscapeGlyph(
    in context: CGContext, center: CGPoint, radius: CGFloat, lineWidth: CGFloat, color: CGColor
) {
    context.saveGState()
    context.setStrokeColor(color)
    context.setLineWidth(lineWidth)
    context.setLineCap(.round)
    context.setLineJoin(.round)

    let startAngle: CGFloat = 172 * .pi / 180
    let endAngle: CGFloat = 98 * .pi / 180
    context.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
    context.strokePath()

    // Upper-left diagonal unit vector (135 deg in CoreGraphics +y-up coordinates).
    let diag: CGFloat = 0.7071067811865475
    let tail = CGPoint(x: center.x - diag * radius * 1.28, y: center.y + diag * radius * 1.28)
    let tip = CGPoint(x: center.x - diag * radius * 0.08, y: center.y + diag * radius * 0.08)
    context.move(to: tail)
    context.addLine(to: tip)
    context.strokePath()

    let headLength = radius * 0.56
    context.move(to: CGPoint(x: tip.x - headLength, y: tip.y))
    context.addLine(to: tip)
    context.addLine(to: CGPoint(x: tip.x, y: tip.y + headLength))
    context.strokePath()
    context.restoreGState()
}

private func drawColorIcon(in context: CGContext, unit: CGFloat) {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let outerRect = CGRect(x: 8.5, y: 8.5, width: 83, height: 83)
    let outerPath = makeSquirclePath(in: outerRect, radiusFactor: 0.228)

    // Outer ambient drop shadow (scaled proportionally to target pixel resolution).
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -0.9 * unit),
        blur: 2.1 * unit,
        color: CGColor(gray: 0, alpha: 0.40)
    )
    context.addPath(outerPath)
    context.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1))
    context.fillPath()
    context.restoreGState()

    // Sculpted dark anodized keycap body.
    context.saveGState()
    context.addPath(outerPath)
    context.clip()
    let bodyGradient = makeGradient(
        space: colorSpace,
        colors: [(0.23, 0.25, 0.29, 1), (0.12, 0.135, 0.165, 1), (0.065, 0.072, 0.09, 1)],
        locations: [0.0, 0.55, 1.0]
    )
    context.drawLinearGradient(bodyGradient, start: CGPoint(x: 50, y: 91.5), end: CGPoint(x: 50, y: 8.5), options: [])
    context.restoreGState()

    // Raised inner keycap top deck.
    let faceRect = CGRect(x: 16.5, y: 20.5, width: 67, height: 63.5)
    let facePath = makeSquirclePath(in: faceRect, radiusFactor: 0.215)
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -0.8 * unit),
        blur: 1.2 * unit,
        color: CGColor(gray: 0, alpha: 0.55)
    )
    context.addPath(facePath)
    context.setFillColor(CGColor(red: 0.16, green: 0.18, blue: 0.21, alpha: 1))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(facePath)
    context.clip()
    let faceGradient = makeGradient(
        space: colorSpace,
        colors: [(0.25, 0.275, 0.32, 1), (0.175, 0.195, 0.23, 1), (0.135, 0.15, 0.18, 1)],
        locations: [0.0, 0.55, 1.0]
    )
    context.drawLinearGradient(faceGradient, start: CGPoint(x: 50, y: 84), end: CGPoint(x: 50, y: 20.5), options: [])
    context.restoreGState()

    // Specular edge highlights on inner deck and outer shell.
    context.addPath(facePath)
    context.setStrokeColor(CGColor(red: 0.78, green: 0.83, blue: 0.90, alpha: 0.22))
    context.setLineWidth(1.1)
    context.strokePath()

    context.addPath(outerPath)
    context.setStrokeColor(CGColor(red: 0.65, green: 0.70, blue: 0.78, alpha: 0.28))
    context.setLineWidth(1.1)
    context.strokePath()

    // Escape glyph (⎋) in the upper-left corner at 64 px and above where it stays crisp.
    let showEscape = unit >= 0.48
    if showEscape {
        drawEscapeGlyph(
            in: context,
            center: CGPoint(x: 32.0, y: 69.0),
            radius: 5.8,
            lineWidth: 2.0,
            color: CGColor(red: 0.60, green: 0.68, blue: 0.78, alpha: 0.92)
        )
    }

    // Bold luminous Control chevron (⌃), optically centered when the small-size escape glyph is omitted.
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -0.45 * unit),
        blur: 0.8 * unit,
        color: CGColor(gray: 0, alpha: 0.50)
    )
    let chevronBaseY: CGFloat = showEscape ? 40.5 : 43.0
    let chevronPeakY: CGFloat = showEscape ? 56.5 : 59.5
    context.move(to: CGPoint(x: 34.5, y: chevronBaseY))
    context.addLine(to: CGPoint(x: 50, y: chevronPeakY))
    context.addLine(to: CGPoint(x: 65.5, y: chevronBaseY))
    context.setStrokeColor(CGColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1))
    context.setLineWidth(showEscape ? 8.2 : 9.4)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.strokePath()
    context.restoreGState()
}
