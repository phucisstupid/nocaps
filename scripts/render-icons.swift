import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
enum RenderIcons {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            FileHandle.standardError.write(Data("Usage: render-icons <iconset-directory>\n".utf8))
            exit(2)
        }
        let iconset = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        var rendered: [Int: Data] = [:]

        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = size * scale
                let png: Data
                if let cached = rendered[pixels] {
                    png = cached
                } else {
                    png = try renderPNG(pixels: pixels, colorSpace: colorSpace, bitmapInfo: bitmapInfo)
                    rendered[pixels] = png
                }
                let suffix = scale == 2 ? "@2x" : ""
                try png.write(to: iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
            }
        }
    }

    private static func renderPNG(pixels: Int, colorSpace: CGColorSpace, bitmapInfo: UInt32) throws -> Data {
        guard
            let context = CGContext(
                data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: bitmapInfo
            )
        else {
            throw NSError(
                domain: "RenderIcons", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not create graphics context for \(pixels)px icon"])
        }
        drawIcon(in: context, size: CGFloat(pixels), monochrome: false)
        guard let image = context.makeImage() else {
            throw NSError(
                domain: "RenderIcons", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Could not render image for \(pixels)px icon"])
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(
                domain: "RenderIcons", code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Could not create PNG destination for \(pixels)px icon"])
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(
                domain: "RenderIcons", code: 4,
                userInfo: [NSLocalizedDescriptionKey: "Could not finalize PNG for \(pixels)px icon"])
        }
        return data as Data
    }
}
