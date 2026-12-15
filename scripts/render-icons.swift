import AppKit

@main
enum RenderIcons {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            fatalError("Usage: render-icons <iconset-directory>")
        }
        let iconset = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
        var rendered: [Int: Data] = [:]
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = size * scale
                let png: Data
                if let cached = rendered[pixels] {
                    png = cached
                } else {
                    let context = CGContext(
                        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    )!
                    drawIcon(in: context, size: CGFloat(pixels), monochrome: false)
                    let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
                    png = bitmap.representation(using: .png, properties: [:])!
                    rendered[pixels] = png
                }
                let suffix = scale == 2 ? "@2x" : ""
                try png.write(to: iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
            }
        }
    }
}
