import CoreGraphics

@_silgen_name("CGContextMoveToPoint")
private func cgContextMoveToPoint(_ context: CGContext, _ x: CGFloat, _ y: CGFloat)
@_silgen_name("CGContextAddLineToPoint")
private func cgContextAddLineToPoint(_ context: CGContext, _ x: CGFloat, _ y: CGFloat)

func drawIcon(in context: CGContext, size: CGFloat, monochrome: Bool) {
    context.scaleBy(x: size / 100, y: size / 100)
    if !monochrome {
        context.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        context.setFillColor(CGColor(red: 0.15, green: 0.17, blue: 0.20, alpha: 1))
    }

    let keycap = CGPath(
        roundedRect: CGRect(x: 9, y: 9, width: 82, height: 82),
        cornerWidth: 16, cornerHeight: 16, transform: nil
    )
    context.addPath(keycap)
    if monochrome {
        context.setStrokeColor(gray: 0, alpha: 1)
    } else {
        context.setStrokeColor(CGColor(red: 0.45, green: 0.48, blue: 0.53, alpha: 1))
    }
    context.setLineWidth(5.5)
    context.drawPath(using: monochrome ? .stroke : .fillStroke)

    cgContextMoveToPoint(context, 32, 43)
    cgContextAddLineToPoint(context, 50, 61)
    cgContextAddLineToPoint(context, 68, 43)
    if !monochrome {
        context.setStrokeColor(CGColor(gray: 0.95, alpha: 1))
    }
    context.setLineWidth(10)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.strokePath()
}
