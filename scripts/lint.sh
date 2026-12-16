#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
shopt -s nullglob

win_tests_bin=""
icon_tmp_dir=""
cleanup() {
    if [[ -n "$win_tests_bin" ]]; then
        rm -f "$win_tests_bin"
    fi
    if [[ -n "$icon_tmp_dir" ]]; then
        rm -rf "$icon_tmp_dir"
    fi
}
trap cleanup EXIT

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

ps_scripts=(scripts/*.ps1)
if ((${#ps_scripts[@]} > 0)); then
    if command -v pwsh >/dev/null 2>&1; then
        pwsh -NoLogo -NoProfile -NonInteractive -Command '
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$psScripts = @(Get-ChildItem -Path "scripts" -Filter "*.ps1" -File | Sort-Object Name)
if ($psScripts.Count -eq 0) {
    throw "No PowerShell scripts found under scripts/."
}
foreach ($script in $psScripts) {
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($script.FullName, [ref]$tokens, [ref]$errors)
    if ($null -ne $errors -and $errors.Count -gt 0) {
        foreach ($err in $errors) {
            [Console]::Error.WriteLine("$($script.Name):$($err.Extent.StartLineNumber):$($err.Extent.StartColumnNumber): $($err.Message)")
        }
        exit 1
    }
}
'
        pwsh -NoLogo -NoProfile -NonInteractive -File scripts/verify-windows.ps1 -SelfTest
    else
        echo "Note: pwsh not found; skipping PowerShell AST syntax checks and verify-windows.ps1 -SelfTest (enforced in .github/workflows/windows.yml)." >&2
    fi
fi

plutil -lint Info.plist

bash scripts/lint-site.sh

xcrun python3 -c '
import json, pathlib, xml.etree.ElementTree as ET

json.loads(pathlib.Path(".swift-format").read_text(encoding="utf-8"))
manifest = ET.parse("Windows/NoCaps.manifest").getroot()
asm1 = "urn:schemas-microsoft-com:asm.v1"
asm3 = "urn:schemas-microsoft-com:asm.v3"
compat = "urn:schemas-microsoft-com:compatibility.v1"
ws2005 = "http://schemas.microsoft.com/SMI/2005/WindowsSettings"
ws2016 = "http://schemas.microsoft.com/SMI/2016/WindowsSettings"
ns = {"asm1": asm1, "asm3": asm3, "compat": compat, "ws2005": ws2005, "ws2016": ws2016}

assert manifest.tag == f"{{{asm1}}}assembly" and manifest.attrib.get("manifestVersion") == "1.0", (
    "Windows/NoCaps.manifest: root must be asm.v1 <assembly manifestVersion=\"1.0\">"
)

common_controls = [
    el
    for el in manifest.findall("asm1:dependency/asm1:dependentAssembly/asm1:assemblyIdentity", ns)
    if el.attrib.get("name") == "Microsoft.Windows.Common-Controls"
]
assert len(common_controls) == 1, (
    "Windows/NoCaps.manifest: must declare exactly one Microsoft.Windows.Common-Controls dependency"
)
cc = common_controls[0].attrib
assert (
    cc.get("type") == "win32"
    and cc.get("version") == "6.0.0.0"
    and cc.get("processorArchitecture") == "*"
    and cc.get("publicKeyToken") == "6595b64144ccf1df"
    and cc.get("language") == "*"
), f"Windows/NoCaps.manifest: unexpected Common-Controls attributes: {cc}"

exec_levels = manifest.findall(
    "asm3:trustInfo/asm3:security/asm3:requestedPrivileges/asm3:requestedExecutionLevel", ns
)
assert (
    len(exec_levels) == 1
    and exec_levels[0].attrib.get("level") == "asInvoker"
    and exec_levels[0].attrib.get("uiAccess") == "false"
), "Windows/NoCaps.manifest: must declare asInvoker with uiAccess=\"false\""

supported_os_ids = {
    el.attrib.get("Id") for el in manifest.findall("compat:compatibility/compat:application/compat:supportedOS", ns)
}
assert "{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}" in supported_os_ids, (
    "Windows/NoCaps.manifest: must declare Windows 10/11 supportedOS GUID"
)

dpi_aware = manifest.findall("asm3:application/asm3:windowsSettings/ws2005:dpiAware", ns)
assert len(dpi_aware) == 1 and (dpi_aware[0].text or "").strip() == "true/pm", (
    "Windows/NoCaps.manifest: must declare dpiAware=true/pm"
)

dpi_awareness = manifest.findall("asm3:application/asm3:windowsSettings/ws2016:dpiAwareness", ns)
assert len(dpi_awareness) == 1 and (dpi_awareness[0].text or "").strip() == "PerMonitorV2", (
    "Windows/NoCaps.manifest: must declare PerMonitorV2 dpiAwareness"
)

long_path = manifest.findall("asm3:application/asm3:windowsSettings/ws2016:longPathAware", ns)
assert len(long_path) == 1 and (long_path[0].text or "").strip() == "true", (
    "Windows/NoCaps.manifest: must declare longPathAware=true"
)
'

if command -v ruby >/dev/null 2>&1; then
    info_plist_version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)"
    INFO_PLIST_VERSION="$info_plist_version" ruby -ryaml -ropen3 -e '
expected_version = ENV.fetch("INFO_PLIST_VERSION")
abort("Invalid Info.plist CFBundleShortVersionString: #{expected_version.inspect}") unless expected_version.match?(/\A\d+\.\d+(?:\.\d+)?\z/)
abort("No workflow YAML files found") if ARGV.empty?
ARGV.each do |path|
  raw = File.read(path)
  doc = YAML.safe_load(raw)
  has_trigger = doc.is_a?(Hash) && (doc.key?("on") || doc.key?(true))
  abort("Invalid workflow YAML: #{path}") unless doc.is_a?(Hash) && has_trigger && doc.key?("permissions") && doc.key?("jobs")
  external_uses_count = 0
  doc["jobs"].each do |job_name, job|
    next unless job.is_a?(Hash)
    uses_refs = []
    uses_refs << ["job #{job_name}", job["uses"]] if job.key?("uses")
    if job["steps"].is_a?(Array)
      job["steps"].each_with_index do |step, idx|
        next unless step.is_a?(Hash) && step.key?("uses")
        uses_refs << ["job #{job_name} step #{step["name"] || idx + 1}", step["uses"]]
      end
    end
    uses_refs.each do |location, ref|
      abort("Invalid uses value at #{path} (#{location}): #{ref.inspect}") unless ref.is_a?(String)
      if ref.start_with?("./")
        local_target = ref.delete_prefix("./")
        abort("Missing local reusable workflow #{ref.inspect} in #{path} (#{location})") unless File.file?(local_target)
      else
        external_uses_count += 1
        unless ref.match?(/\A[A-Za-z0-9._-]+\/[A-Za-z0-9._\/-]+@[0-9a-f]{40}\z/)
          abort("Unpinned action in #{path} (#{location}): #{ref.inspect} (must pin to a 40-char commit SHA)")
        end
      end
    end
  end
  raw_external_uses_count = 0
  raw.each_line.with_index(1) do |line, lineno|
    next unless line =~ /\A\s*(?:-\s*)?uses:\s*(.+?)\s*\z/
    rhs = Regexp.last_match(1)
    next if rhs.start_with?("./", "\"./", "\x27./")
    raw_external_uses_count += 1
    unless rhs.match?(/\A(?:"|\x27)?[A-Za-z0-9._-]+\/[A-Za-z0-9._\/-]+@[0-9a-f]{40}(?:"|\x27)?\s+#\s*v\d+(?:\.\d+)*\s*\z/)
      abort("Workflow uses: at #{path}:#{lineno} must pin a 40-char lowercase commit SHA with a `# vX` version comment: #{rhs.inspect}")
    end
  end
  if raw_external_uses_count != external_uses_count
    abort("Workflow uses: line count mismatch in #{path}: parsed #{external_uses_count} external uses, found #{raw_external_uses_count} single-line uses entries")
  end
  if path.end_with?("/release.yml") || path == "release.yml"
    doc["jobs"].each do |job_name, job|
      next unless job.is_a?(Hash) && job["steps"].is_a?(Array)
      job["steps"].each do |step|
        next unless step.is_a?(Hash) && step["run"].is_a?(String)
        _, stderr, status = Open3.capture3("bash", "-n", stdin_data: step["run"])
        abort("Invalid bash syntax in #{path} job #{job_name} step #{step["name"].inspect}:\n#{stderr}") unless status.success?
      end
    end
    run_script = doc.dig("jobs", "release", "steps")&.find { |s| s["name"] == "Publish release" }&.dig("run")
    abort("Missing Publish release step in #{path}") unless run_script.is_a?(String)
    version_matches = run_script.scan(/^\s*RELEASE_NOTES_VERSION="(\d+\.\d+(?:\.\d+)?)"\s*$/)
    abort("Expected exactly one RELEASE_NOTES_VERSION=\"...\" declaration in #{path}") unless version_matches.length == 1
    notes_version = version_matches[0][0]
    unless notes_version == expected_version
      abort("RELEASE_NOTES_VERSION=#{notes_version.inspect} in #{path} does not match Info.plist CFBundleShortVersionString=#{expected_version.inspect}; update release-notes.md.")
    end
    guard_idx = run_script.index(/if \[\[ "\$RELEASE_TAG" != "v\$RELEASE_NOTES_VERSION" \]\]; then/)
    heredoc_match = run_script.match(/cat > release-notes\.md <<\x27NOTES\x27\n(.*?)\nNOTES/m)
    abort("Missing RELEASE_TAG vs RELEASE_NOTES_VERSION guard in #{path}") unless guard_idx
    abort("Missing release-notes.md heredoc in #{path}") unless heredoc_match
    abort("RELEASE_NOTES_VERSION guard must precede release-notes.md heredoc in #{path}") unless guard_idx < heredoc_match.begin(0)
    lines = heredoc_match[1].lines.map(&:chomp)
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
    xcrun clang++ -std=c++17 -Wall -Wextra -Wpedantic -Werror -UNDEBUG Windows/Tests.cpp -o "$win_tests_bin"
    "$win_tests_bin"
elif [[ "${CI:-}" == "true" || "${CI:-}" == "1" ]]; then
    echo "Error: clang++ is required in CI to run Windows/Tests.cpp checks." >&2
    exit 1
else
    echo "Warning: clang++ not found; skipping Windows/Tests.cpp checks." >&2
fi

generated_icons_dir=""
if xcrun --find swiftc >/dev/null 2>&1; then
    icon_tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/nocaps-icons.XXXXXX")"
    host_architecture="$(uname -m)"
    xcrun swiftc -swift-version 5 -warnings-as-errors \
        -module-cache-path "$icon_tmp_dir/ModuleCache" \
        -target "${host_architecture}-apple-macosx13.0" \
        Sources/Icon.swift scripts/render-icons.swift -o "$icon_tmp_dir/RenderIcons"
    generated_icons_dir="$icon_tmp_dir/windows-icons"
    "$icon_tmp_dir/RenderIcons" --windows-icons "$generated_icons_dir"
elif [[ "${CI:-}" == "true" || "${CI:-}" == "1" ]]; then
    echo "Error: swiftc is required in CI to verify Windows icon rendering parity." >&2
    exit 1
else
    echo "Warning: swiftc not found; skipping live Windows icon rendering parity checks." >&2
fi

ico_args=(Windows/NoCaps.ico Windows/NoCapsPaused.ico)
if [[ -n "$generated_icons_dir" ]]; then
    ico_args+=("$generated_icons_dir/NoCaps.ico" "$generated_icons_dir/NoCapsPaused.ico")
fi

xcrun python3 -c '
import pathlib, struct, sys, zlib

ACTIVE_SIZES = [16, 20, 24, 28, 32, 40, 48, 64, 128, 256]
PAUSED_SIZES = [16, 20, 24, 28, 32, 40, 48]
PNG_MIN_SIZE = 48
MAX_CHANNEL_DELTA = 2
CHANNELS = "RGBA"
PNG_SIG = b"\x89PNG\r\n\x1a\n"

def paeth_predictor(a, b, c):
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c

def decode_and_validate_png(payload, expected_size, label):
    assert payload.startswith(PNG_SIG), f"{label}: invalid PNG signature"
    pos = 8
    saw_ihdr = False
    saw_idat = False
    idat_closed = False
    saw_iend = False
    idat = bytearray()
    palette = None
    trns = None
    w = h = bit_depth = color_type = 0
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
            assert bit_depth == 8, f"{label}: unsupported PNG bit depth {bit_depth} (expected 8)"
            assert color_type in (0, 2, 3, 4, 6), f"{label}: invalid PNG color type {color_type}"
            assert comp == 0 and flt == 0 and interlace == 0, (
                f"{label}: unsupported PNG IHDR flags (comp={comp}, flt={flt}, interlace={interlace})"
            )
            saw_ihdr = True
        elif chunk_type == b"IHDR":
            raise AssertionError(f"{label}: duplicate PNG IHDR chunk")
        elif chunk_type == b"PLTE":
            assert not saw_idat and palette is None and trns is None, f"{label}: unexpected PNG PLTE chunk"
            assert color_type not in (0, 4), f"{label}: PLTE chunk forbidden for PNG color type {color_type}"
            assert 3 <= length <= 768 and length % 3 == 0, f"{label}: invalid PNG PLTE length {length}"
            palette = chunk_data
        elif chunk_type == b"tRNS":
            assert not saw_idat and trns is None, f"{label}: unexpected PNG tRNS chunk"
            if color_type == 3:
                assert palette is not None, f"{label}: PNG tRNS chunk must follow PLTE"
            trns = chunk_data
        elif chunk_type == b"IDAT":
            assert not idat_closed, f"{label}: non-contiguous PNG IDAT chunks"
            saw_idat = True
            idat.extend(chunk_data)
        elif chunk_type == b"IEND":
            assert length == 0, f"{label}: non-empty PNG IEND chunk"
            assert pos == len(payload), f"{label}: trailing bytes after PNG IEND"
            saw_iend = True
        else:
            if saw_idat:
                idat_closed = True
    assert saw_ihdr and saw_idat and saw_iend, f"{label}: incomplete PNG (IHDR={saw_ihdr}, IDAT={saw_idat}, IEND={saw_iend})"

    bpp = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[color_type]
    stride = w * bpp
    expected_raw = h * (1 + stride)
    decompressor = zlib.decompressobj()
    try:
        raw = decompressor.decompress(bytes(idat), expected_raw + 1)
        if not decompressor.unconsumed_tail:
            raw += decompressor.flush()
    except zlib.error as exc:
        raise AssertionError(f"{label}: invalid PNG IDAT stream: {exc}") from exc
    assert decompressor.eof and not decompressor.unconsumed_tail and not decompressor.unused_data, (
        f"{label}: incomplete or trailing PNG IDAT zlib stream"
    )
    assert len(raw) == expected_raw, f"{label}: PNG decoded size {len(raw)} != {expected_raw}"

    recon = bytearray(h * stride)
    prev = bytes(stride)
    for y in range(h):
        row_off = y * (1 + stride)
        ftype = raw[row_off]
        row = bytearray(raw[row_off + 1 : row_off + 1 + stride])
        if ftype == 0:
            pass
        elif ftype == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 0xFF
        elif ftype == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xFF
        elif ftype == 3:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif ftype == 4:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + paeth_predictor(a, b, c)) & 0xFF
        else:
            raise AssertionError(f"{label}: invalid PNG filter type {ftype} at row {y}")
        recon[y * stride : (y + 1) * stride] = row
        prev = row

    if color_type == 6:
        assert trns is None, f"{label}: invalid tRNS chunk for RGBA PNG"
        rgba = bytes(recon)
    elif color_type == 2:
        trans_rgb = None
        if trns is not None:
            assert len(trns) == 6, f"{label}: invalid RGB tRNS length {len(trns)}"
            trans_rgb = struct.unpack(">HHH", trns)
        out = bytearray(w * h * 4)
        for i in range(w * h):
            r, g, b = recon[i * 3 : i * 3 + 3]
            out[i * 4] = r
            out[i * 4 + 1] = g
            out[i * 4 + 2] = b
            out[i * 4 + 3] = 0 if (r, g, b) == trans_rgb else 255
        rgba = bytes(out)
    elif color_type == 4:
        assert trns is None, f"{label}: invalid tRNS chunk for Grayscale+Alpha PNG"
        out = bytearray(w * h * 4)
        for i in range(w * h):
            g = recon[i * 2]
            out[i * 4] = g
            out[i * 4 + 1] = g
            out[i * 4 + 2] = g
            out[i * 4 + 3] = recon[i * 2 + 1]
        rgba = bytes(out)
    elif color_type == 0:
        trans_g = None
        if trns is not None:
            assert len(trns) == 2, f"{label}: invalid Grayscale tRNS length {len(trns)}"
            (trans_g,) = struct.unpack(">H", trns)
        out = bytearray(w * h * 4)
        for i, g in enumerate(recon):
            out[i * 4] = g
            out[i * 4 + 1] = g
            out[i * 4 + 2] = g
            out[i * 4 + 3] = 0 if g == trans_g else 255
        rgba = bytes(out)
    else:
        assert palette is not None, f"{label}: indexed PNG missing PLTE chunk"
        num_entries = len(palette) // 3
        if trns is not None:
            assert len(trns) <= num_entries, f"{label}: PNG tRNS exceeds PLTE entry count"
        out = bytearray(w * h * 4)
        for i, idx in enumerate(recon):
            assert idx < num_entries, f"{label}: PNG palette index {idx} out of range ({num_entries})"
            p_off = idx * 3
            out[i * 4] = palette[p_off]
            out[i * 4 + 1] = palette[p_off + 1]
            out[i * 4 + 2] = palette[p_off + 2]
            out[i * 4 + 3] = trns[idx] if trns is not None and idx < len(trns) else 255
        rgba = bytes(out)

    return w, h, rgba

def decode_and_validate_dib(payload, expected_size, label):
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

    xor_off = bi_size
    and_off = bi_size + xor_bytes
    rgba = bytearray(xor_bytes)
    for dst_y in range(expected_size):
        src_y = expected_size - 1 - dst_y
        src_row = xor_off + src_y * expected_size * 4
        dst_row = dst_y * expected_size * 4
        and_row = and_off + src_y * and_stride
        for x in range(expected_size):
            b, g, r, a = payload[src_row + x * 4 : src_row + x * 4 + 4]
            rgba[dst_row + x * 4] = r
            rgba[dst_row + x * 4 + 1] = g
            rgba[dst_row + x * 4 + 2] = b
            rgba[dst_row + x * 4 + 3] = a
            and_bit = (payload[and_row + (x >> 3)] >> (7 - (x & 7))) & 1
            expected_bit = 1 if a == 0 else 0
            assert and_bit == expected_bit, (
                f"{label}: DIB AND mask mismatch at ({x}, {dst_y}): mask={and_bit}, alpha={a}"
            )
        for x in range(expected_size, and_stride * 8):
            pad_bit = (payload[and_row + (x >> 3)] >> (7 - (x & 7))) & 1
            assert pad_bit == 0, f"{label}: non-zero DIB AND mask padding bit at row {dst_y}, bit {x}"
    return expected_size, expected_size, bytes(rgba)

def validate_ico(path_str, expected_sizes):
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
    frames = {}
    for offset, end, w, label in entries:
        payload = data[offset:end]
        if w >= PNG_MIN_SIZE:
            assert payload.startswith(PNG_SIG), (
                f"{label}: frames >= {PNG_MIN_SIZE}px must use PNG encoding"
            )
            frames[w] = decode_and_validate_png(payload, w, label)
        else:
            assert not payload.startswith(PNG_SIG), (
                f"{label}: frames < {PNG_MIN_SIZE}px must use DIB encoding"
            )
            frames[w] = decode_and_validate_dib(payload, w, label)
    assert count == len(expected_sizes) and sorted(seen_sizes) == expected_sizes, (
        f"{path}: expected sizes {expected_sizes}, got {sorted(seen_sizes)} (count={count})"
    )
    return frames

def assert_distinct_icons(active_frames, paused_frames, active_label, paused_label):
    shared_sizes = sorted(set(active_frames) & set(paused_frames))
    assert shared_sizes, f"{active_label} and {paused_label} share no icon sizes"
    for size in shared_sizes:
        _, _, active_rgba = active_frames[size]
        _, _, paused_rgba = paused_frames[size]
        assert active_rgba != paused_rgba, (
            f"{active_label} and {paused_label} must be visually distinct at {size}x{size}"
        )

def assert_pixel_parity(committed_frames, generated_frames, label):
    assert sorted(committed_frames) == sorted(generated_frames), (
        f"{label}: frame size mismatch committed={sorted(committed_frames)} vs generated={sorted(generated_frames)}"
    )
    for size in sorted(committed_frames):
        cw, ch, c_rgba = committed_frames[size]
        gw, gh, g_rgba = generated_frames[size]
        assert (cw, ch) == (gw, gh) == (size, size), (
            f"{label} ({size}x{size}): dimension mismatch committed={cw}x{ch} vs generated={gw}x{gh}"
        )
        assert len(c_rgba) == len(g_rgba) == size * size * 4, (
            f"{label} ({size}x{size}): pixel buffer length mismatch"
        )
        if c_rgba == g_rgba:
            continue
        max_delta = 0
        worst_idx = -1
        for idx, (cv, gv) in enumerate(zip(c_rgba, g_rgba)):
            delta = abs(cv - gv)
            if delta > max_delta:
                max_delta = delta
                worst_idx = idx
        assert max_delta <= MAX_CHANNEL_DELTA, (
            f"{label} ({size}x{size}): pixel drift max_delta={max_delta} > {MAX_CHANNEL_DELTA} "
            f"at pixel ({(worst_idx // 4) % size}, {(worst_idx // 4) // size}) channel {CHANNELS[worst_idx % 4]} "
            f"(committed={c_rgba[worst_idx]}, generated={g_rgba[worst_idx]})"
        )

assert len(sys.argv) in (3, 5), f"Expected 2 or 4 icon paths, got {len(sys.argv) - 1}"
committed_active = validate_ico(sys.argv[1], ACTIVE_SIZES)
committed_paused = validate_ico(sys.argv[2], PAUSED_SIZES)
assert_distinct_icons(committed_active, committed_paused, sys.argv[1], sys.argv[2])
if len(sys.argv) == 5:
    generated_active = validate_ico(sys.argv[3], ACTIVE_SIZES)
    generated_paused = validate_ico(sys.argv[4], PAUSED_SIZES)
    assert_distinct_icons(generated_active, generated_paused, sys.argv[3], sys.argv[4])
    assert_pixel_parity(committed_active, generated_active, sys.argv[1])
    assert_pixel_parity(committed_paused, generated_paused, sys.argv[2])
' "${ico_args[@]}"
