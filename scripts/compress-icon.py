"""Recompress the PNG scanlines in an iconutil-generated ICNS without changing its artwork."""

import struct
import sys
import zlib
from pathlib import Path

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"


def compress_png(png):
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
        else:
            chunks.append(png[offset:end])
        offset = end

    if first_image_chunk is None:
        raise ValueError("PNG in app icon has no image data")
    data = zlib.compress(zlib.decompress(image_data), level=9)
    checksum = zlib.crc32(data, zlib.crc32(b"IDAT"))
    chunks.insert(first_image_chunk, struct.pack(">I4s", len(data), b"IDAT") + data + struct.pack(">I", checksum))
    compressed = b"".join(chunks)
    return compressed if len(compressed) < len(png) else png


def compress_icon(icon):
    if struct.unpack_from(">4sI", icon) != (b"icns", len(icon)):
        raise ValueError("Invalid app icon header")
    resources = bytearray()
    offset = 8
    while offset < len(icon):
        kind, length = struct.unpack_from(">4sI", icon, offset)
        if length < 8 or offset + length > len(icon):
            raise ValueError("Invalid resource length in app icon")
        if kind == b"TOC ":
            return icon  # Leave the table of contents' resource lengths intact.
        payload = icon[offset + 8 : offset + length]
        if payload.startswith(PNG_SIGNATURE):
            payload = compress_png(payload)
        resources.extend(struct.pack(">4sI", kind, len(payload) + 8))
        resources.extend(payload)
        offset += length
    return struct.pack(">4sI", b"icns", len(resources) + 8) + resources


if __name__ == "__main__":
    path = Path(sys.argv[1])
    path.write_bytes(compress_icon(path.read_bytes()))
