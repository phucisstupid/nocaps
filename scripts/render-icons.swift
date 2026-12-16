import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
enum RenderIcons {
    private static let windowsAppSizes = [16, 20, 24, 28, 32, 40, 48, 64, 128, 256]
    private static let windowsTraySizes = [16, 20, 24, 28, 32, 40, 48]
    private static let icoPNGThreshold = 48

    static func main() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.count == 1 && !args[0].hasPrefix("-") {
            try renderIconset(to: URL(fileURLWithPath: args[0], isDirectory: true))
            return
        }
        if args.count == 2 {
            switch args[0] {
            case "--ico":
                try renderICO(paused: false).write(to: URL(fileURLWithPath: args[1]), options: .atomic)
                return
            case "--ico-paused":
                try renderICO(paused: true).write(to: URL(fileURLWithPath: args[1]), options: .atomic)
                return
            case "--windows-icons":
                let directory = URL(fileURLWithPath: args[1], isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try renderICO(paused: false).write(
                    to: directory.appendingPathComponent("NoCaps.ico"), options: .atomic)
                try renderICO(paused: true).write(
                    to: directory.appendingPathComponent("NoCapsPaused.ico"), options: .atomic)
                return
            default:
                break
            }
        }
        let usage = """
            Usage:
              render-icons <iconset-directory>
              render-icons --ico <output.ico>
              render-icons --ico-paused <output.ico>
              render-icons --windows-icons <output-directory>
            """
        FileHandle.standardError.write(Data((usage + "\n").utf8))
        exit(2)
    }

    private static func renderIconset(to iconset: URL) throws {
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
                    png = try renderPNG(pixels: pixels, paused: false, colorSpace: colorSpace, bitmapInfo: bitmapInfo)
                    rendered[pixels] = png
                }
                let suffix = scale == 2 ? "@2x" : ""
                try png.write(to: iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
            }
        }
    }

    private static func renderICO(paused: Bool) throws -> Data {
        let sizes = paused ? windowsTraySizes : windowsAppSizes
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        var frames: [(pixels: Int, payload: Data)] = []
        frames.reserveCapacity(sizes.count)

        for pixels in sizes {
            let payload: Data
            if pixels >= icoPNGThreshold {
                payload = try renderPNG(pixels: pixels, paused: paused, colorSpace: colorSpace, bitmapInfo: bitmapInfo)
            } else {
                payload = try renderDIB(pixels: pixels, paused: paused, colorSpace: colorSpace, bitmapInfo: bitmapInfo)
            }
            frames.append((pixels: pixels, payload: payload))
        }

        let directorySize = 6 + frames.count * 16
        let totalSize = directorySize + frames.reduce(0) { $0 + $1.payload.count }
        var ico = Data(capacity: totalSize)

        // ICONDIR header: reserved = 0, type = 1 (ICO), count = frames.count.
        appendLE(&ico, UInt16(0))
        appendLE(&ico, UInt16(1))
        appendLE(&ico, UInt16(frames.count))

        var offset = UInt32(directorySize)
        for frame in frames {
            let dim: UInt8 = frame.pixels >= 256 ? 0 : UInt8(frame.pixels)
            ico.append(dim)  // bWidth
            ico.append(dim)  // bHeight
            ico.append(0)  // bColorCount
            ico.append(0)  // bReserved
            appendLE(&ico, UInt16(1))  // wPlanes
            appendLE(&ico, UInt16(32))  // wBitCount
            appendLE(&ico, UInt32(frame.payload.count))  // dwBytesInRes
            appendLE(&ico, offset)  // dwImageOffset
            offset += UInt32(frame.payload.count)
        }

        for frame in frames {
            ico.append(frame.payload)
        }
        return ico
    }

    private static func renderDIB(pixels: Int, paused: Bool, colorSpace: CGColorSpace, bitmapInfo: UInt32) throws
        -> Data
    {
        var rgba = [UInt8](repeating: 0, count: pixels * pixels * 4)
        let rendered = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: pixels, height: pixels, bitsPerComponent: 8,
                    bytesPerRow: pixels * 4, space: colorSpace, bitmapInfo: bitmapInfo
                )
            else { return false }
            drawIcon(in: context, size: CGFloat(pixels), monochrome: false, paused: paused)
            return true
        }
        guard rendered else {
            throw NSError(
                domain: "RenderIcons", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not create graphics context for \(pixels)px DIB icon"])
        }

        let xorSize = pixels * pixels * 4
        let andRowBytes = ((pixels + 31) / 32) * 4
        let andSize = andRowBytes * pixels
        var dib = Data(capacity: 40 + xorSize + andSize)

        // BITMAPINFOHEADER (40 bytes); biHeight is doubled for XOR + 1-bpp AND mask.
        appendLE(&dib, UInt32(40))  // biSize
        appendLE(&dib, Int32(pixels))  // biWidth
        appendLE(&dib, Int32(pixels * 2))  // biHeight
        appendLE(&dib, UInt16(1))  // biPlanes
        appendLE(&dib, UInt16(32))  // biBitCount
        appendLE(&dib, UInt32(0))  // biCompression (BI_RGB)
        appendLE(&dib, UInt32(xorSize + andSize))  // biSizeImage
        appendLE(&dib, Int32(0))  // biXPelsPerMeter
        appendLE(&dib, Int32(0))  // biYPelsPerMeter
        appendLE(&dib, UInt32(0))  // biClrUsed
        appendLE(&dib, UInt32(0))  // biClrImportant

        // XOR bitmap: bottom-up rows, straight (un-premultiplied) 32-bit BGRA.
        var xorRow = [UInt8](repeating: 0, count: pixels * 4)
        for dstRow in 0..<pixels {
            let srcRow = pixels - 1 - dstRow
            for x in 0..<pixels {
                let srcOffset = (srcRow * pixels + x) * 4
                let rPremul = rgba[srcOffset]
                let gPremul = rgba[srcOffset + 1]
                let bPremul = rgba[srcOffset + 2]
                let a = rgba[srcOffset + 3]
                let r: UInt8
                let g: UInt8
                let b: UInt8
                if a == 0 {
                    (r, g, b) = (0, 0, 0)
                } else if a == 255 {
                    (r, g, b) = (rPremul, gPremul, bPremul)
                } else {
                    let alpha = Int(a)
                    let half = alpha / 2
                    r = UInt8(min(255, (Int(rPremul) * 255 + half) / alpha))
                    g = UInt8(min(255, (Int(gPremul) * 255 + half) / alpha))
                    b = UInt8(min(255, (Int(bPremul) * 255 + half) / alpha))
                }
                let dstOffset = x * 4
                xorRow[dstOffset] = b
                xorRow[dstOffset + 1] = g
                xorRow[dstOffset + 2] = r
                xorRow[dstOffset + 3] = a
            }
            dib.append(contentsOf: xorRow)
        }

        // AND mask: bottom-up 1-bpp rows padded to 32-bit boundaries; 1 marks fully transparent pixels.
        var andRow = [UInt8](repeating: 0, count: andRowBytes)
        for dstRow in 0..<pixels {
            let srcRow = pixels - 1 - dstRow
            for i in 0..<andRowBytes { andRow[i] = 0 }
            for x in 0..<pixels {
                if rgba[(srcRow * pixels + x) * 4 + 3] == 0 {
                    andRow[x >> 3] |= UInt8(0x80 >> (x & 7))
                }
            }
            dib.append(contentsOf: andRow)
        }
        return dib
    }

    private static func renderPNG(pixels: Int, paused: Bool, colorSpace: CGColorSpace, bitmapInfo: UInt32) throws
        -> Data
    {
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
        drawIcon(in: context, size: CGFloat(pixels), monochrome: false, paused: paused)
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

    private static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }
}
