#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
shopt -s nullglob

xcrun swift-format lint --strict --recursive Sources Tests scripts/render-icons.swift

for script in scripts/*.sh Tests/*.sh; do
    bash -n "$script"
done

py_scripts=(scripts/*.py)
if ((${#py_scripts[@]} > 0)); then
    xcrun python3 -c '
import ast, pathlib, sys
for path in sys.argv[1:]:
    ast.parse(pathlib.Path(path).read_text(encoding="utf-8"), path)
' "${py_scripts[@]}"
fi

plutil -lint Info.plist

bash scripts/lint-site.sh

xcrun python3 -c '
import json, pathlib, xml.etree.ElementTree as ET

json.loads(pathlib.Path(".swift-format").read_text(encoding="utf-8"))
ET.parse("Windows/NoCaps.manifest")
'

if command -v ruby >/dev/null 2>&1; then
    ruby -ryaml -e '
abort("No workflow YAML files found") if ARGV.empty?
ARGV.each do |path|
  doc = YAML.safe_load(File.read(path))
  has_trigger = doc.is_a?(Hash) && (doc.key?("on") || doc.key?(true))
  abort("Invalid workflow YAML: #{path}") unless doc.is_a?(Hash) && has_trigger && doc.key?("permissions") && doc.key?("jobs")
  if path.end_with?("/release.yml") || path == "release.yml"
    run_script = doc.dig("jobs", "release", "steps")&.find { |s| s["name"] == "Publish release" }&.dig("run")
    abort("Missing Publish release step in #{path}") unless run_script.is_a?(String)
    match = run_script.match(/cat > release-notes\.md <<\x27NOTES\x27\n(.*?)\nNOTES/m)
    abort("Missing release-notes.md heredoc in #{path}") unless match
    lines = match[1].lines.map(&:chomp)
    abort("Release notes must be non-empty bullet items only in #{path}") if lines.empty? || lines.any? { |l| !l.start_with?("- ") }
  end
end
' .github/workflows/*.yml .github/workflows/*.yaml
elif [[ "${CI:-}" == "true" || "${CI:-}" == "1" ]]; then
    echo "Error: ruby is required in CI to validate workflow YAML files." >&2
    exit 1
else
    echo "Warning: ruby not found; skipping workflow YAML checks." >&2
fi

if xcrun --find clang++ >/dev/null 2>&1; then
    win_tests_bin="$(mktemp "${TMPDIR:-/tmp}/nocaps-win-tests.XXXXXX")"
    trap 'rm -f "$win_tests_bin"' EXIT
    xcrun clang++ -std=c++17 -Wall -Wextra -Wpedantic -Werror -UNDEBUG Windows/Tests.cpp -o "$win_tests_bin"
    "$win_tests_bin"
elif [[ "${CI:-}" == "true" || "${CI:-}" == "1" ]]; then
    echo "Error: clang++ is required in CI to run Windows/Tests.cpp checks." >&2
    exit 1
else
    echo "Warning: clang++ not found; skipping Windows/Tests.cpp checks." >&2
fi

xcrun python3 -c '
import pathlib, struct, sys, zlib

REQUIRED_SIZES = [16, 20, 24, 28, 32, 40, 48, 64, 128, 256]
PNG_SIG = b"\x89PNG\r\n\x1a\n"

def validate_png(payload, expected_size, label):
    assert payload.startswith(PNG_SIG), f"{label}: invalid PNG signature"
    pos = 8
    saw_ihdr = False
    saw_idat = False
    saw_iend = False
    while pos < len(payload):
        assert pos + 12 <= len(payload), f"{label}: truncated PNG chunk header"
        length, chunk_type = struct.unpack_from(">I4s", payload, pos)
        pos += 8
        assert pos + length + 4 <= len(payload), f"{label}: truncated PNG chunk {chunk_type!r}"
        chunk_data = payload[pos : pos + length]
        pos += length
        (expected_crc,) = struct.unpack_from(">I", payload, pos)
        pos += 4
        actual_crc = zlib.crc32(chunk_type + chunk_data) & 0xFFFFFFFF
        assert actual_crc == expected_crc, f"{label}: CRC mismatch in PNG chunk {chunk_type!r}"
        if not saw_ihdr:
            assert chunk_type == b"IHDR" and length == 13, f"{label}: first PNG chunk must be 13-byte IHDR"
            w, h, bit_depth, color_type, comp, flt, interlace = struct.unpack(">IIBBBBB", chunk_data)
            assert (w, h) == (expected_size, expected_size), (
                f"{label}: PNG dimensions {w}x{h} != {expected_size}x{expected_size}"
            )
            assert bit_depth in (1, 2, 4, 8, 16), f"{label}: invalid PNG bit depth {bit_depth}"
            assert color_type in (0, 2, 3, 4, 6), f"{label}: invalid PNG color type {color_type}"
            assert comp == 0 and flt == 0 and interlace in (0, 1), f"{label}: invalid PNG IHDR flags"
            saw_ihdr = True
        elif chunk_type == b"IHDR":
            raise AssertionError(f"{label}: duplicate PNG IHDR chunk")
        elif chunk_type == b"IDAT":
            saw_idat = True
        elif chunk_type == b"IEND":
            assert length == 0, f"{label}: non-empty PNG IEND chunk"
            assert pos == len(payload), f"{label}: trailing bytes after PNG IEND"
            saw_iend = True
    assert saw_ihdr and saw_idat and saw_iend, f"{label}: incomplete PNG (IHDR={saw_ihdr}, IDAT={saw_idat}, IEND={saw_iend})"

def validate_dib(payload, expected_size, label):
    assert len(payload) >= 40, f"{label}: truncated BITMAPINFOHEADER ({len(payload)} bytes)"
    (
        bi_size,
        bi_width,
        bi_height,
        bi_planes,
        bi_bit_count,
        bi_compression,
        bi_size_image,
        _xppm,
        _yppm,
        bi_clr_used,
        _clr_important,
    ) = struct.unpack_from("<IiiHHIIiiII", payload, 0)
    assert bi_size == 40, f"{label}: unexpected DIB header size {bi_size} (expected 40)"
    assert bi_width == expected_size, f"{label}: DIB width {bi_width} != {expected_size}"
    assert bi_height == expected_size * 2, f"{label}: DIB height {bi_height} != {expected_size * 2}"
    assert bi_planes == 1, f"{label}: DIB planes {bi_planes} != 1"
    assert bi_bit_count == 32, f"{label}: DIB bit count {bi_bit_count} != 32"
    assert bi_compression == 0, f"{label}: DIB compression {bi_compression} != 0 (BI_RGB)"
    assert bi_clr_used == 0, f"{label}: unexpected DIB palette count {bi_clr_used} for 32bpp"
    xor_bytes = expected_size * expected_size * 4
    and_stride = ((expected_size + 31) // 32) * 4
    and_bytes = and_stride * expected_size
    expected_len = bi_size + xor_bytes + and_bytes
    assert len(payload) == expected_len, (
        f"{label}: DIB payload size {len(payload)} != {expected_len} (header=40, xor={xor_bytes}, and={and_bytes})"
    )
    assert bi_size_image in (0, xor_bytes, xor_bytes + and_bytes), (
        f"{label}: unexpected biSizeImage {bi_size_image}"
    )

def validate_ico(path_str):
    path = pathlib.Path(path_str)
    assert path.is_file(), f"Missing Windows icon: {path}"
    data = path.read_bytes()
    assert len(data) >= 6, f"{path}: truncated ICONDIR header ({len(data)} bytes)"
    reserved, image_type, count = struct.unpack_from("<HHH", data, 0)
    assert reserved == 0, f"{path}: ICONDIR reserved={reserved} != 0"
    assert image_type == 1, f"{path}: ICONDIR type={image_type} != 1 (.ico)"
    assert count > 0, f"{path}: ICONDIR entry count must be positive"
    dir_end = 6 + count * 16
    assert len(data) >= dir_end, f"{path}: truncated ICONDIRENTRY table"
    seen_sizes = set()
    entries = []
    for i in range(count):
        raw_w, raw_h, color_count, entry_reserved, planes, bit_count, bytes_in_res, offset = (
            struct.unpack_from("<BBBBHHII", data, 6 + i * 16)
        )
        w = 256 if raw_w == 0 else raw_w
        h = 256 if raw_h == 0 else raw_h
        label = f"{path}[{i}] ({w}x{h})"
        assert w == h, f"{label}: non-square icon frame"
        assert entry_reserved == 0, f"{label}: ICONDIRENTRY reserved={entry_reserved} != 0"
        assert color_count == 0, f"{label}: ICONDIRENTRY colorCount={color_count} != 0"
        assert planes in (0, 1), f"{label}: ICONDIRENTRY planes={planes} invalid"
        assert bit_count in (0, 32), f"{label}: ICONDIRENTRY bitCount={bit_count} invalid"
        assert bytes_in_res > 0, f"{label}: empty image payload"
        assert offset >= dir_end, f"{label}: payload offset {offset} overlaps ICONDIR table (end={dir_end})"
        assert offset + bytes_in_res <= len(data), (
            f"{label}: payload [{offset}:{offset + bytes_in_res}] exceeds file length {len(data)}"
        )
        assert w not in seen_sizes, f"{path}: duplicate icon size {w}px"
        seen_sizes.add(w)
        entries.append((offset, offset + bytes_in_res, w, label))
    entries.sort()
    for (s1, e1, _, l1), (s2, e2, _, l2) in zip(entries, entries[1:]):
        assert e1 <= s2, f"{path}: overlapping payloads {l1} [{s1}:{e1}] and {l2} [{s2}:{e2}]"
    for offset, end, w, label in entries:
        payload = data[offset:end]
        if payload.startswith(PNG_SIG):
            validate_png(payload, w, label)
        else:
            validate_dib(payload, w, label)
    assert count == len(REQUIRED_SIZES) and sorted(seen_sizes) == REQUIRED_SIZES, (
        f"{path}: expected sizes {REQUIRED_SIZES}, got {sorted(seen_sizes)} (count={count})"
    )
    return data

icons = [validate_ico(p) for p in sys.argv[1:]]
if len(icons) == 2:
    assert icons[0] != icons[1], f"{sys.argv[1]} and {sys.argv[2]} must be visually distinct"
' Windows/NoCaps.ico Windows/NoCapsPaused.ico
