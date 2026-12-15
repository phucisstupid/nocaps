"""Losslessly optimize PNG artwork in an iconutil-generated ICNS or standalone PNG."""

import struct
import sys
import zlib
from pathlib import Path

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
COLOR_CHUNKS = (b"sRGB", b"iCCP", b"gAMA", b"cHRM")
_MASKS = {}


def _masks(length):
    masks = _MASKS.get(length)
    if masks is None:
        m7f = int.from_bytes(b"\x7f" * length, "little")
        m80 = int.from_bytes(b"\x80" * length, "little")
        masks = (m7f, m80)
        _MASKS[length] = masks
    return masks


def bytes_add(a, b):
    length = len(a)
    m7f, m80 = _masks(length)
    ia = int.from_bytes(a, "little")
    ib = int.from_bytes(b, "little")
    res = ((ia & m7f) + (ib & m7f)) ^ ((ia ^ ib) & m80)
    return res.to_bytes(length, "little")


def bytes_sub(a, b):
    length = len(a)
    m7f, m80 = _masks(length)
    ia = int.from_bytes(a, "little")
    ib = int.from_bytes(b, "little")
    res = ((ia | m80) - (ib & m7f)) ^ ((ia ^ ~ib) & m80)
    return res.to_bytes(length, "little")


def make_chunk(kind, payload):
    checksum = zlib.crc32(payload, zlib.crc32(kind)) & 0xFFFFFFFF
    return struct.pack(">I4s", len(payload), kind) + payload + struct.pack(">I", checksum)


def paeth(a, b, c):
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    return b if pb <= pc else c


def zlib_best(raw, strategies=None, mem_levels=(9,)):
    if strategies is None:
        strategies = (zlib.Z_DEFAULT_STRATEGY, zlib.Z_FILTERED) if len(raw) <= 524_288 else (zlib.Z_DEFAULT_STRATEGY,)
    best = None
    for mem_level in mem_levels:
        for strategy in strategies:
            comp = zlib.compressobj(9, zlib.DEFLATED, 15, mem_level, strategy)
            data = comp.compress(raw) + comp.flush()
            if best is None or len(data) < len(best):
                best = data
    return best


def recompress_idat(png):
    chunks = [PNG_SIGNATURE]
    image_data = bytearray()
    first_image_chunk = None
    offset = len(PNG_SIGNATURE)
    while offset < len(png):
        length, kind = struct.unpack_from(">I4s", png, offset)
        end = offset + 12 + length
        if end > len(png):
            raise ValueError("Truncated PNG chunk in app icon")
        if kind == b"IDAT":
            if first_image_chunk is None:
                first_image_chunk = len(chunks)
            image_data.extend(png[offset + 8 : end - 4])
        elif kind in (b"IHDR", b"PLTE", b"tRNS", b"IEND") or kind in COLOR_CHUNKS:
            chunks.append(png[offset:end])
        offset = end

    if first_image_chunk is None:
        raise ValueError("PNG in app icon has no image data")
    data = zlib_best(zlib.decompress(image_data))
    chunks.insert(first_image_chunk, make_chunk(b"IDAT", data))
    compressed = b"".join(chunks)
    return compressed if len(compressed) < len(png) else png


def decode_png(png):
    offset = len(PNG_SIGNATURE)
    image_data = bytearray()
    color_chunks = {}
    ihdr = None
    while offset < len(png):
        length, kind = struct.unpack_from(">I4s", png, offset)
        end = offset + 12 + length
        if end > len(png):
            raise ValueError("Truncated PNG chunk in app icon")
        payload = png[offset + 8 : end - 4]
        if kind == b"IHDR":
            ihdr = struct.unpack(">IIBBBBB", payload)
        elif kind == b"IDAT":
            image_data.extend(payload)
        elif kind in COLOR_CHUNKS:
            color_chunks[kind] = payload
        elif kind == b"tRNS":
            return None
        offset = end

    if ihdr is None or not image_data:
        raise ValueError("PNG in app icon has no image data")
    width, height, bit_depth, color_type, compression, filter_method, interlace = ihdr
    if bit_depth != 8 or color_type not in (2, 6) or compression != 0 or filter_method != 0 or interlace != 0:
        return None

    bpp = 4 if color_type == 6 else 3
    stride = width * bpp
    raw = zlib.decompress(image_data)
    if len(raw) != height * (stride + 1):
        raise ValueError("Unexpected decompressed PNG size")

    zero_row = bytes(stride)
    prev = zero_row
    rows = []
    pos = 0
    for _ in range(height):
        filter_type = raw[pos]
        pos += 1
        chunk = raw[pos : pos + stride]
        pos += stride
        if filter_type == 0:
            row = chunk
        elif filter_type == 2:
            row = prev if chunk == zero_row else bytes_add(chunk, prev)
        elif filter_type == 1:
            buf = bytearray(chunk)
            for i in range(bpp, stride):
                buf[i] = (buf[i] + buf[i - bpp]) & 0xFF
            row = bytes(buf)
        elif filter_type == 3:
            buf = bytearray(chunk)
            for i in range(stride):
                a = buf[i - bpp] if i >= bpp else 0
                buf[i] = (buf[i] + ((a + prev[i]) >> 1)) & 0xFF
            row = bytes(buf)
        elif filter_type == 4:
            buf = bytearray(chunk)
            for i in range(stride):
                a = buf[i - bpp] if i >= bpp else 0
                c = prev[i - bpp] if i >= bpp else 0
                buf[i] = (buf[i] + paeth(a, prev[i], c)) & 0xFF
            row = bytes(buf)
        else:
            raise ValueError(f"Unsupported PNG filter {filter_type}")
        rows.append(row)
        prev = row
    return width, height, color_type, rows, color_chunks


def build_png(width, height, bit_depth, color_type, color_chunks, idat, plte=None):
    parts = [PNG_SIGNATURE, make_chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, bit_depth, color_type, 0, 0, 0))]
    for kind in COLOR_CHUNKS:
        if kind in color_chunks:
            parts.append(make_chunk(kind, color_chunks[kind]))
    if plte is not None:
        parts.append(make_chunk(b"PLTE", plte))
    parts.append(make_chunk(b"IDAT", idat))
    parts.append(make_chunk(b"IEND", b""))
    return b"".join(parts)


def filter_none(rows):
    return b"".join(b"\x00" + row for row in rows)


def filter_sub(rows, bpp):
    out = bytearray()
    for row in rows:
        out.append(1)
        out.extend(row[:bpp])
        if len(row) > bpp:
            out.extend(bytes_sub(row[bpp:], row[:-bpp]))
    return bytes(out)


def filter_up(rows):
    out = bytearray()
    zero_row = bytes(len(rows[0]))
    prev = zero_row
    for row in rows:
        out.append(2)
        out.extend(zero_row if row == prev else bytes_sub(row, prev))
        prev = row
    return bytes(out)


def filter_adaptive_none_up(rows):
    out = bytearray()
    zero_row = bytes(len(rows[0]))
    prev = zero_row
    for row in rows:
        if row == prev:
            out.append(2)
            out.extend(zero_row)
        else:
            f0 = b"\x00" + row
            f2 = b"\x02" + bytes_sub(row, prev)
            out.extend(f2 if len(zlib.compress(f2, 1)) < len(zlib.compress(f0, 1)) else f0)
        prev = row
    return bytes(out)


def pack_indices(idx_rows, bit_depth):
    if bit_depth == 8:
        return idx_rows
    shift_init = 8 - bit_depth
    packed = []
    for row in idx_rows:
        out = bytearray()
        acc = 0
        shift = shift_init
        for value in row:
            acc |= value << shift
            if shift == 0:
                out.append(acc)
                acc = 0
                shift = shift_init
            else:
                shift -= bit_depth
        if shift != shift_init:
            out.append(acc)
        packed.append(bytes(out))
    return packed


def decode_rgba(png):
    if not png.startswith(PNG_SIGNATURE):
        raise ValueError("Invalid PNG signature")
    offset = len(PNG_SIGNATURE)
    image_data = bytearray()
    ihdr = None
    plte = None
    trns = None
    saw_iend = False
    while offset < len(png):
        length, kind = struct.unpack_from(">I4s", png, offset)
        end = offset + 12 + length
        if end > len(png):
            raise ValueError("Truncated PNG chunk")
        payload = png[offset + 8 : end - 4]
        expected_crc = struct.unpack_from(">I", png, end - 4)[0]
        actual_crc = zlib.crc32(payload, zlib.crc32(kind)) & 0xFFFFFFFF
        if actual_crc != expected_crc:
            raise ValueError(f"CRC mismatch in PNG chunk {kind!r}")
        if kind == b"IHDR":
            ihdr = struct.unpack(">IIBBBBB", payload)
        elif kind == b"PLTE":
            plte = payload
        elif kind == b"tRNS":
            trns = payload
        elif kind == b"IDAT":
            image_data.extend(payload)
        elif kind == b"IEND":
            saw_iend = True
            offset = end
            break
        offset = end
    if ihdr is None or not image_data or not saw_iend or offset != len(png):
        raise ValueError("Incomplete PNG structure")

    width, height, bit_depth, color_type, compression, filter_method, interlace = ihdr
    if compression != 0 or filter_method != 0 or interlace != 0:
        raise ValueError("Unsupported PNG header parameters")
    if color_type == 3:
        if bit_depth not in (1, 2, 4, 8) or plte is None or len(plte) % 3 != 0:
            raise ValueError("Invalid indexed PNG palette")
        stride = (width * bit_depth + 7) // 8
        bpp = 1
    elif color_type in (2, 6):
        if bit_depth != 8:
            raise ValueError("Unsupported truecolor bit depth")
        bpp = 4 if color_type == 6 else 3
        stride = width * bpp
    else:
        raise ValueError(f"Unsupported PNG color type {color_type}")

    raw = zlib.decompress(image_data)
    if len(raw) != height * (stride + 1):
        raise ValueError("Unexpected decompressed PNG size")

    prev = bytes(stride)
    rows = []
    pos = 0
    for _ in range(height):
        filter_type = raw[pos]
        pos += 1
        chunk = raw[pos : pos + stride]
        pos += stride
        if filter_type == 0:
            row = chunk
        elif filter_type == 1:
            buf = bytearray(chunk)
            for i in range(bpp, stride):
                buf[i] = (buf[i] + buf[i - bpp]) & 0xFF
            row = bytes(buf)
        elif filter_type == 2:
            row = bytes_add(chunk, prev)
        elif filter_type == 3:
            buf = bytearray(chunk)
            for i in range(stride):
                a = buf[i - bpp] if i >= bpp else 0
                buf[i] = (buf[i] + ((a + prev[i]) >> 1)) & 0xFF
            row = bytes(buf)
        elif filter_type == 4:
            buf = bytearray(chunk)
            for i in range(stride):
                a = buf[i - bpp] if i >= bpp else 0
                c = prev[i - bpp] if i >= bpp else 0
                buf[i] = (buf[i] + paeth(a, prev[i], c)) & 0xFF
            row = bytes(buf)
        else:
            raise ValueError(f"Unsupported PNG filter {filter_type}")
        rows.append(row)
        prev = row

    if color_type == 6:
        return width, height, b"".join(rows)
    if color_type == 2:
        out = bytearray(width * height * 4)
        out[3::4] = b"\xff" * (width * height)
        flat = b"".join(rows)
        out[0::4] = flat[0::3]
        out[1::4] = flat[1::3]
        out[2::4] = flat[2::3]
        return width, height, bytes(out)

    palette_rgba = [
        plte[i : i + 3] + bytes((trns[i // 3] if trns is not None and i // 3 < len(trns) else 255,))
        for i in range(0, len(plte), 3)
    ]
    out = bytearray()
    if bit_depth == 8:
        for row in rows:
            for idx in row[:width]:
                out.extend(palette_rgba[idx])
    else:
        mask = (1 << bit_depth) - 1
        for row in rows:
            emitted = 0
            for byte in row:
                for shift in range(8 - bit_depth, -1, -bit_depth):
                    if emitted == width:
                        break
                    out.extend(palette_rgba[(byte >> shift) & mask])
                    emitted += 1
    return width, height, bytes(out)


def verify_lossless_png(original_png, compressed_png):
    if compressed_png == original_png:
        return
    if decode_rgba(compressed_png) != decode_rgba(original_png):
        raise ValueError("Compressed PNG did not match original RGBA pixels")


def compress_png(png, optimize_for_zip=False):
    decoded = decode_png(png)
    if decoded is None:
        return recompress_idat(png)

    width, height, color_type, rows, color_chunks = decoded
    opaque_drop = color_type == 6 and all(row[3::4] == b"\xff" * width for row in rows)
    if opaque_drop:
        rgb_rows = []
        for row in rows:
            rgb = bytearray(width * 3)
            rgb[0::3] = row[0::4]
            rgb[1::3] = row[1::4]
            rgb[2::3] = row[2::4]
            rgb_rows.append(bytes(rgb))
        target_ct, target_rows, bpp = 2, rgb_rows, 3
    else:
        target_ct, target_rows, bpp = color_type, rows, (4 if color_type == 6 else 3)

    candidates = [png]
    if not opaque_drop:
        candidates.append(recompress_idat(png))

    counts = None
    if target_ct == 2:
        counts = {}
        for row in target_rows:
            for i in range(0, len(row), 3):
                color = row[i : i + 3]
                if color in counts:
                    counts[color] += 1
                elif len(counts) == 256:
                    counts = None
                    break
                else:
                    counts[color] = 1
            if counts is None:
                break

    if counts is not None:
        ncolors = len(counts)
        bit_depth = 1 if ncolors <= 2 else (2 if ncolors <= 4 else (4 if ncolors <= 16 else 8))
        base_palette = list(counts)
        base_index = {color: i for i, color in enumerate(base_palette)}
        base_idx_rows = [bytes(base_index[row[i : i + 3]] for i in range(0, len(row), 3)) for row in target_rows]
        orderings = (
            sorted(counts, key=lambda c: (-counts[c], c)),
            sorted(counts, key=lambda c: (c[0] * 299 + c[1] * 587 + c[2] * 114, c)),
            sorted(counts),
        )
        best_order = None
        for palette in orderings:
            new_index = {color: i for i, color in enumerate(palette)}
            table = bytearray(256)
            for old_i, color in enumerate(base_palette):
                table[old_i] = new_index[color]
            idx_rows = [row.translate(table) for row in base_idx_rows]
            packed = pack_indices(idx_rows, bit_depth)
            plte = b"".join(palette)
            cand = build_png(width, height, bit_depth, 3, color_chunks, zlib_best(filter_none(packed)), plte=plte)
            candidates.append(cand)
            if best_order is None or len(cand) < best_order[0]:
                best_order = (len(cand), packed, plte)
        _, packed, plte = best_order
        for raw in (filter_adaptive_none_up(packed), filter_sub(packed, 1), filter_up(packed)):
            candidates.append(build_png(width, height, bit_depth, 3, color_chunks, zlib_best(raw), plte=plte))
    else:
        # Truecolor RGB/RGBA: try Filter 0 (None) and adaptive None/Up
        mem_levels = (9,) if optimize_for_zip else (4, 6, 9)
        candidates.append(
            build_png(width, height, 8, target_ct, color_chunks, zlib_best(filter_none(target_rows), mem_levels=mem_levels))
        )
        candidates.append(
            build_png(
                width,
                height,
                8,
                target_ct,
                color_chunks,
                zlib_best(filter_adaptive_none_up(target_rows), mem_levels=mem_levels),
            )
        )

    # Include recompress_idat fallback if no direct encoding shrank the PNG
    best_raw = min(candidates, key=len)
    if len(best_raw) >= len(png) and opaque_drop:
        candidates.append(recompress_idat(png))

    if optimize_for_zip:
        # Pick the candidate minimizing compressed zip contribution while staying <= original size
        min_len = min(len(c) for c in candidates)
        valid = [c for c in candidates if len(c) <= len(png) and len(c) <= min_len * 5 // 4]
        best = min(valid, key=lambda c: (len(zlib.compress(c, 9)), len(c)))
    else:
        best = min(candidates, key=len)
    verify_lossless_png(png, best)
    return best


def compress_icon(icon):
    if struct.unpack_from(">4sI", icon) != (b"icns", len(icon)):
        raise ValueError("Invalid app icon header")
    entries = []
    toc_index = None
    toc_kinds = None
    offset = 8
    while offset < len(icon):
        kind, length = struct.unpack_from(">4sI", icon, offset)
        if length < 8 or offset + length > len(icon):
            raise ValueError("Invalid resource length in app icon")
        payload = icon[offset + 8 : offset + length]
        if kind == b"TOC ":
            if toc_index is not None or len(payload) % 8 != 0:
                return icon
            toc_index = len(entries)
            toc_kinds = [struct.unpack_from(">4sI", payload, i)[0] for i in range(0, len(payload), 8)]
        entries.append([kind, payload])
        offset += length

    if toc_index is not None:
        following_kinds = [kind for kind, _ in entries[toc_index + 1 :]]
        if toc_kinds != following_kinds:
            return icon

    cache = {}
    for entry in entries:
        payload = entry[1]
        if payload.startswith(PNG_SIGNATURE):
            if payload not in cache:
                cache[payload] = compress_png(payload, optimize_for_zip=True)
            entry[1] = cache[payload]

    if toc_index is not None:
        toc_payload = bytearray()
        for kind, payload in entries[toc_index + 1 :]:
            toc_payload.extend(struct.pack(">4sI", kind, len(payload) + 8))
        entries[toc_index][1] = bytes(toc_payload)

    resources = bytearray()
    for kind, payload in entries:
        resources.extend(struct.pack(">4sI", kind, len(payload) + 8))
        resources.extend(payload)
    compressed = struct.pack(">4sI", b"icns", len(resources) + 8) + resources
    return compressed if len(compressed) < len(icon) else icon


if __name__ == "__main__":
    for argument in sys.argv[1:]:
        path = Path(argument)
        data = path.read_bytes()
        if data.startswith(PNG_SIGNATURE):
            path.write_bytes(compress_png(data, optimize_for_zip=False))
        else:
            path.write_bytes(compress_icon(data))
