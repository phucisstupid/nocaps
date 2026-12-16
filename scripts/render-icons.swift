import CoreGraphics
import Foundation
import zlib

@main
enum RenderIcons {
    private static let windowsAppSizes = [16, 20, 24, 28, 32, 40, 48, 64, 128, 256]
    private static let windowsTraySizes = [16, 20, 24, 28, 32, 40, 48]
    private static let icoPNGThreshold = 48

    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    private static let icnsMagic: [UInt8] = [0x69, 0x63, 0x6E, 0x73]
    private static let icnsPNGFilenames: [String: String] = [
        "icp4": "icon_16x16.png",
        "ic11": "icon_16x16@2x.png",
        "icp5": "icon_32x32.png",
        "ic12": "icon_32x32@2x.png",
        "ic07": "icon_128x128.png",
        "ic13": "icon_128x128@2x.png",
        "ic08": "icon_256x256.png",
        "ic14": "icon_256x256@2x.png",
        "ic09": "icon_512x512.png",
        "ic10": "icon_512x512@2x.png",
    ]

    static func main() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.count == 1 && !args[0].hasPrefix("-") {
            try renderIconset(to: URL(fileURLWithPath: args[0], isDirectory: true))
            return
        }
        if args.count == 3 && args[0] == "--repack-icns" {
            try repackICNS(
                at: URL(fileURLWithPath: args[1]),
                fromIconset: URL(fileURLWithPath: args[2], isDirectory: true))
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
              render-icons --repack-icns <icon.icns> <iconset-directory>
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
                    png = try renderPNG(
                        pixels: pixels, paused: false, colorSpace: colorSpace, bitmapInfo: bitmapInfo,
                        highPrecision: true)
                    rendered[pixels] = png
                }
                let suffix = scale == 2 ? "@2x" : ""
                try png.write(to: iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
            }
        }
    }

    private static func repackICNS(at icnsURL: URL, fromIconset iconsetURL: URL) throws {
        let source = try Data(contentsOf: icnsURL)
        guard source.count >= 8, source.prefix(4).elementsEqual(icnsMagic) else {
            throw NSError(
                domain: "RenderIcons", code: 7,
                userInfo: [NSLocalizedDescriptionKey: "Invalid ICNS header in \(icnsURL.path)"])
        }
        let declaredSize = Int(readBE32(source, at: 4))
        guard declaredSize == source.count else {
            throw NSError(
                domain: "RenderIcons", code: 8,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "ICNS length mismatch in \(icnsURL.path): header=\(declaredSize), file=\(source.count)"
                ])
        }

        var repacked = Data(capacity: source.count)
        repacked.append(contentsOf: icnsMagic)
        appendBE(&repacked, UInt32(0))  // Placeholder for final file length.

        var offset = 8
        var matchedPNGCount = 0
        while offset < source.count {
            guard offset + 8 <= source.count else {
                throw NSError(
                    domain: "RenderIcons", code: 9,
                    userInfo: [NSLocalizedDescriptionKey: "Truncated ICNS chunk header at offset \(offset)"])
            }
            let typeBytes = source[offset..<(offset + 4)]
            let chunkLength = Int(readBE32(source, at: offset + 4))
            guard chunkLength >= 8, offset + chunkLength <= source.count else {
                throw NSError(
                    domain: "RenderIcons", code: 10,
                    userInfo: [
                        NSLocalizedDescriptionKey: "Invalid ICNS chunk length \(chunkLength) at offset \(offset)"
                    ])
            }
            var payload = source[(offset + 8)..<(offset + chunkLength)]
            offset += chunkLength

            if let typeName = String(bytes: typeBytes, encoding: .ascii),
                let filename = icnsPNGFilenames[typeName],
                payload.count >= 24,
                payload.prefix(8).elementsEqual(pngSignature)
            {
                let replacement = try Data(contentsOf: iconsetURL.appendingPathComponent(filename))
                let ihdrEnd = payload.startIndex + 24
                guard replacement.count >= 24,
                    replacement.prefix(8).elementsEqual(pngSignature),
                    replacement[12..<24].elementsEqual(payload[(payload.startIndex + 12)..<ihdrEnd])
                else {
                    throw NSError(
                        domain: "RenderIcons", code: 11,
                        userInfo: [
                            NSLocalizedDescriptionKey:
                                "Iconset PNG \(filename) does not match ICNS \(typeName) IHDR header"
                        ])
                }
                matchedPNGCount += 1
                if replacement.count < payload.count {
                    payload = replacement
                }
            }

            guard payload.count <= Int(UInt32.max) - 8 else {
                throw NSError(
                    domain: "RenderIcons", code: 12,
                    userInfo: [NSLocalizedDescriptionKey: "ICNS chunk payload exceeds 32-bit length limit"])
            }
            repacked.append(typeBytes)
            appendBE(&repacked, UInt32(8 + payload.count))
            repacked.append(payload)
        }

        guard matchedPNGCount > 0 else {
            throw NSError(
                domain: "RenderIcons", code: 13,
                userInfo: [NSLocalizedDescriptionKey: "No PNG entries found to repack in \(icnsURL.path)"])
        }
        guard repacked.count <= Int(UInt32.max) else {
            throw NSError(
                domain: "RenderIcons", code: 14,
                userInfo: [NSLocalizedDescriptionKey: "Repacked ICNS exceeds 32-bit length limit"])
        }
        var totalLengthBE = UInt32(repacked.count).bigEndian
        withUnsafeBytes(of: &totalLengthBE) { repacked.replaceSubrange(4..<8, with: $0) }
        try repacked.write(to: icnsURL, options: .atomic)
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
        let rgba = try renderPremultipliedRGBA(
            pixels: pixels, paused: paused, colorSpace: colorSpace, bitmapInfo: bitmapInfo, label: "DIB")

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
                let a = rgba[srcOffset + 3]
                let (r, g, b) = unpremultiply(rgba[srcOffset], rgba[srcOffset + 1], rgba[srcOffset + 2], alpha: a)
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

    private static func renderPNG(
        pixels: Int, paused: Bool, colorSpace: CGColorSpace, bitmapInfo: UInt32, highPrecision: Bool = false
    ) throws -> Data {
        var rgba: [UInt8]
        if highPrecision {
            rgba = try renderHighPrecisionStraightRGBA(
                pixels: pixels, paused: paused, colorSpace: colorSpace, label: "PNG")
        } else {
            rgba = try renderPremultipliedRGBA(
                pixels: pixels, paused: paused, colorSpace: colorSpace, bitmapInfo: bitmapInfo, label: "PNG")
            for offset in stride(from: 0, to: rgba.count, by: 4) {
                let (r, g, b) = unpremultiply(
                    rgba[offset], rgba[offset + 1], rgba[offset + 2], alpha: rgba[offset + 3])
                rgba[offset] = r
                rgba[offset + 1] = g
                rgba[offset + 2] = b
            }
        }

        let adaptive = filterScanlinesAdaptive(rgba: rgba, width: pixels, height: pixels)
        let paeth = filterScanlinesPaeth(rgba: rgba, width: pixels, height: pixels)
        let sub = filterScanlinesSub(rgba: rgba, width: pixels, height: pixels)
        var compressed = try deflateZlib(adaptive, strategy: Z_FILTERED)
        for (scanlines, strategy) in [
            (adaptive, Z_DEFAULT_STRATEGY),
            (paeth, Z_FILTERED),
            (paeth, Z_DEFAULT_STRATEGY),
            (sub, Z_FILTERED),
            (sub, Z_DEFAULT_STRATEGY),
        ] {
            let candidate = try deflateZlib(scanlines, strategy: strategy)
            if candidate.count < compressed.count {
                compressed = candidate
            }
        }

        var ihdr = Data(capacity: 13)
        appendBE(&ihdr, UInt32(pixels))
        appendBE(&ihdr, UInt32(pixels))
        ihdr.append(contentsOf: [8, 6, 0, 0, 0])  // 8-bit RGBA, deflate, adaptive filter, non-interlaced

        var png = Data(capacity: 8 + 25 + 12 + compressed.count + 12)
        png.append(contentsOf: pngSignature)
        try appendPNGChunk(&png, type: Array("IHDR".utf8), payload: ihdr)
        try appendPNGChunk(&png, type: Array("IDAT".utf8), payload: compressed)
        try appendPNGChunk(&png, type: Array("IEND".utf8), payload: Data())
        return png
    }

    private static func renderPremultipliedRGBA(
        pixels: Int, paused: Bool, colorSpace: CGColorSpace, bitmapInfo: UInt32, label: String
    ) throws -> [UInt8] {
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
                userInfo: [
                    NSLocalizedDescriptionKey: "Could not create graphics context for \(pixels)px \(label) icon"
                ])
        }
        return rgba
    }

    // Float32 compositing avoids CoreGraphics's 8-bit gradient dithering noise so large macOS ICNS PNGs compress ~2-3x smaller.
    private static func renderHighPrecisionStraightRGBA(
        pixels: Int, paused: Bool, colorSpace: CGColorSpace, label: String
    ) throws -> [UInt8] {
        var floats = [Float](repeating: 0, count: pixels * pixels * 4)
        let floatBitmapInfo =
            CGBitmapInfo.floatComponents.rawValue
            | CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue
        let rendered = floats.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: pixels, height: pixels, bitsPerComponent: 32,
                    bytesPerRow: pixels * 16, space: colorSpace, bitmapInfo: floatBitmapInfo
                )
            else { return false }
            drawIcon(in: context, size: CGFloat(pixels), monochrome: false, paused: paused)
            return true
        }
        guard rendered else {
            throw NSError(
                domain: "RenderIcons", code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey: "Could not create float32 graphics context for \(pixels)px \(label) icon"
                ])
        }
        var rgba = [UInt8](repeating: 0, count: pixels * pixels * 4)
        for offset in stride(from: 0, to: floats.count, by: 4) {
            let clampedA = min(Float(1.0), max(Float(0.0), floats[offset + 3]))
            let alpha = UInt8((clampedA * 255.0).rounded())
            rgba[offset + 3] = alpha
            if alpha == 0 {
                rgba[offset] = 0
                rgba[offset + 1] = 0
                rgba[offset + 2] = 0
            } else {
                let invA = Float(1.0) / clampedA
                rgba[offset] = UInt8((min(Float(1.0), max(Float(0.0), floats[offset] * invA)) * 255.0).rounded())
                rgba[offset + 1] = UInt8(
                    (min(Float(1.0), max(Float(0.0), floats[offset + 1] * invA)) * 255.0).rounded())
                rgba[offset + 2] = UInt8(
                    (min(Float(1.0), max(Float(0.0), floats[offset + 2] * invA)) * 255.0).rounded())
            }
        }
        return rgba
    }

    private static func unpremultiply(
        _ rPremul: UInt8, _ gPremul: UInt8, _ bPremul: UInt8, alpha a: UInt8
    ) -> (UInt8, UInt8, UInt8) {
        if a == 0 {
            return (0, 0, 0)
        }
        if a == 255 {
            return (rPremul, gPremul, bPremul)
        }
        let alpha = Int(a)
        let half = alpha / 2
        return (
            UInt8(min(255, (Int(rPremul) * 255 + half) / alpha)),
            UInt8(min(255, (Int(gPremul) * 255 + half) / alpha)),
            UInt8(min(255, (Int(bPremul) * 255 + half) / alpha))
        )
    }

    private static func paethPredictor(_ a: UInt8, _ b: UInt8, _ c: UInt8) -> UInt8 {
        let ia = Int(a)
        let ib = Int(b)
        let ic = Int(c)
        let p = ia + ib - ic
        let pa = abs(p - ia)
        let pb = abs(p - ib)
        let pc = abs(p - ic)
        if pa <= pb && pa <= pc { return a }
        if pb <= pc { return b }
        return c
    }

    private static func filterScanlinesPaeth(rgba: [UInt8], width: Int, height: Int) -> [UInt8] {
        let bpp = 4
        let stride = width * bpp
        var output = [UInt8](repeating: 0, count: height * (1 + stride))
        rgba.withUnsafeBufferPointer { src in
            output.withUnsafeMutableBufferPointer { dst in
                for y in 0..<height {
                    let rowStart = y * stride
                    let prevStart = (y - 1) * stride
                    let dstStart = y * (1 + stride)
                    dst[dstStart] = 4
                    for i in 0..<stride {
                        let a: UInt8 = i >= bpp ? src[rowStart + i - bpp] : 0
                        let b: UInt8 = y > 0 ? src[prevStart + i] : 0
                        let c: UInt8 = (y > 0 && i >= bpp) ? src[prevStart + i - bpp] : 0
                        dst[dstStart + 1 + i] = src[rowStart + i] &- paethPredictor(a, b, c)
                    }
                }
            }
        }
        return output
    }

    private static func filterScanlinesSub(rgba: [UInt8], width: Int, height: Int) -> [UInt8] {
        let bpp = 4
        let stride = width * bpp
        var output = [UInt8](repeating: 0, count: height * (1 + stride))
        rgba.withUnsafeBufferPointer { src in
            output.withUnsafeMutableBufferPointer { dst in
                for y in 0..<height {
                    let rowStart = y * stride
                    let dstStart = y * (1 + stride)
                    dst[dstStart] = 1
                    for i in 0..<bpp {
                        dst[dstStart + 1 + i] = src[rowStart + i]
                    }
                    for i in bpp..<stride {
                        dst[dstStart + 1 + i] = src[rowStart + i] &- src[rowStart + i - bpp]
                    }
                }
            }
        }
        return output
    }

    private static func filterScanlinesAdaptive(rgba: [UInt8], width: Int, height: Int) -> [UInt8] {
        let bpp = 4
        let stride = width * bpp
        var output = [UInt8](repeating: 0, count: height * (1 + stride))
        var candidate = [UInt8](repeating: 0, count: stride)
        var bestRow = [UInt8](repeating: 0, count: stride)

        rgba.withUnsafeBufferPointer { src in
            for y in 0..<height {
                let rowStart = y * stride
                let prevStart = (y - 1) * stride
                var bestFilter: UInt8 = 0
                var bestScore = Int.max

                // Filter 0: None
                var score = 0
                candidate.withUnsafeMutableBufferPointer { cand in
                    for i in 0..<stride {
                        let v = src[rowStart + i]
                        cand[i] = v
                        score += v < 128 ? Int(v) : 256 - Int(v)
                    }
                }
                bestScore = score
                swap(&bestRow, &candidate)

                // Filter 1: Sub
                score = 0
                candidate.withUnsafeMutableBufferPointer { cand in
                    for i in 0..<stride {
                        let a: UInt8 = i >= bpp ? src[rowStart + i - bpp] : 0
                        let v = src[rowStart + i] &- a
                        cand[i] = v
                        score += v < 128 ? Int(v) : 256 - Int(v)
                        if score >= bestScore { break }
                    }
                }
                if score < bestScore {
                    bestScore = score
                    bestFilter = 1
                    swap(&bestRow, &candidate)
                }

                // Filter 2: Up
                if y > 0 {
                    score = 0
                    candidate.withUnsafeMutableBufferPointer { cand in
                        for i in 0..<stride {
                            let v = src[rowStart + i] &- src[prevStart + i]
                            cand[i] = v
                            score += v < 128 ? Int(v) : 256 - Int(v)
                            if score >= bestScore { break }
                        }
                    }
                    if score < bestScore {
                        bestScore = score
                        bestFilter = 2
                        swap(&bestRow, &candidate)
                    }
                }

                // Filter 3: Average
                score = 0
                candidate.withUnsafeMutableBufferPointer { cand in
                    for i in 0..<stride {
                        let a: UInt8 = i >= bpp ? src[rowStart + i - bpp] : 0
                        let b: UInt8 = y > 0 ? src[prevStart + i] : 0
                        let v = src[rowStart + i] &- UInt8((Int(a) + Int(b)) >> 1)
                        cand[i] = v
                        score += v < 128 ? Int(v) : 256 - Int(v)
                        if score >= bestScore { break }
                    }
                }
                if score < bestScore {
                    bestScore = score
                    bestFilter = 3
                    swap(&bestRow, &candidate)
                }

                // Filter 4: Paeth (for y == 0, Paeth equals Sub, so skip redundant pass).
                if y > 0 {
                    score = 0
                    candidate.withUnsafeMutableBufferPointer { cand in
                        for i in 0..<stride {
                            let a: UInt8 = i >= bpp ? src[rowStart + i - bpp] : 0
                            let b = src[prevStart + i]
                            let c: UInt8 = i >= bpp ? src[prevStart + i - bpp] : 0
                            let v = src[rowStart + i] &- paethPredictor(a, b, c)
                            cand[i] = v
                            score += v < 128 ? Int(v) : 256 - Int(v)
                            if score >= bestScore { break }
                        }
                    }
                    if score < bestScore {
                        bestScore = score
                        bestFilter = 4
                        swap(&bestRow, &candidate)
                    }
                }

                let dstStart = y * (1 + stride)
                output[dstStart] = bestFilter
                output.replaceSubrange((dstStart + 1)..<(dstStart + 1 + stride), with: bestRow)
            }
        }
        return output
    }

    private static func deflateZlib(_ input: [UInt8], strategy: Int32) throws -> Data {
        guard input.count <= Int(UInt32.max) else {
            throw NSError(
                domain: "RenderIcons", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "PNG scanline buffer exceeds zlib input limit"])
        }
        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_BEST_COMPRESSION,
            Z_DEFLATED,
            MAX_WBITS,
            9,
            strategy,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw NSError(
                domain: "RenderIcons", code: 3,
                userInfo: [NSLocalizedDescriptionKey: "zlib deflateInit2 failed with status \(initStatus)"])
        }
        defer { _ = deflateEnd(&stream) }

        let bound = Int(deflateBound(&stream, uLong(input.count)))
        guard bound <= Int(UInt32.max) else {
            throw NSError(
                domain: "RenderIcons", code: 4,
                userInfo: [NSLocalizedDescriptionKey: "zlib deflateBound exceeds output buffer limit"])
        }
        var output = [UInt8](repeating: 0, count: bound)
        let deflateStatus: Int32 = input.withUnsafeBufferPointer { src in
            output.withUnsafeMutableBufferPointer { dst in
                stream.next_in = UnsafeMutablePointer(mutating: src.baseAddress)
                stream.avail_in = uInt(src.count)
                stream.next_out = dst.baseAddress
                stream.avail_out = uInt(dst.count)
                return deflate(&stream, Z_FINISH)
            }
        }
        guard deflateStatus == Z_STREAM_END, stream.avail_in == 0 else {
            throw NSError(
                domain: "RenderIcons", code: 5,
                userInfo: [NSLocalizedDescriptionKey: "zlib deflate failed with status \(deflateStatus)"])
        }
        return Data(output.prefix(Int(stream.total_out)))
    }

    private static func appendPNGChunk(_ png: inout Data, type: [UInt8], payload: Data) throws {
        precondition(type.count == 4)
        guard payload.count <= Int(Int32.max) else {
            throw NSError(
                domain: "RenderIcons", code: 6,
                userInfo: [NSLocalizedDescriptionKey: "PNG chunk payload exceeds 31-bit PNG length limit"])
        }
        appendBE(&png, UInt32(payload.count))
        png.append(contentsOf: type)
        png.append(payload)
        var crc = crc32(0, nil, 0)
        crc = type.withUnsafeBufferPointer { crc32(crc, $0.baseAddress, uInt($0.count)) }
        if !payload.isEmpty {
            crc = payload.withUnsafeBytes { bytes in
                guard let base = bytes.bindMemory(to: UInt8.self).baseAddress else { return crc }
                return crc32(crc, base, uInt(bytes.count))
            }
        }
        appendBE(&png, UInt32(truncatingIfNeeded: crc))
    }

    private static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    private static func appendBE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var big = value.bigEndian
        withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
    }

    private static func readBE32(_ data: Data, at offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return (UInt32(data[base]) << 24)
            | (UInt32(data[base + 1]) << 16)
            | (UInt32(data[base + 2]) << 8)
            | UInt32(data[base + 3])
    }
}
