#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

mode="lint"
if (($# == 1)); then
    case "$1" in
        --render-og)
            mode="render-og"
            ;;
        --stamp-og)
            mode="stamp-og"
            ;;
        *)
            echo "Usage: scripts/lint-site.sh [--render-og | --stamp-og]" >&2
            exit 2
            ;;
    esac
elif (($# > 1)); then
    echo "Usage: scripts/lint-site.sh [--render-og | --stamp-og]" >&2
    exit 2
fi

if command -v xcrun >/dev/null 2>&1; then
    python_cmd=(xcrun python3)
elif command -v python3 >/dev/null 2>&1; then
    python_cmd=(python3)
else
    echo "Error: python3 is required to validate site assets." >&2
    exit 1
fi

og_tmp_dir=""
cleanup() {
    if [[ -n "$og_tmp_dir" ]]; then
        rm -rf "$og_tmp_dir"
    fi
}
trap cleanup EXIT

stamp_og_png() {
    local input_png="$1"
    local output_png="$2"
    "${python_cmd[@]}" - "$input_png" "$output_png" <<'PY'
import hashlib, os, pathlib, struct, sys, tempfile, xml.etree.ElementTree as ET, zlib

PNG_SIG = b"\x89PNG\r\n\x1a\n"
SOURCE_KEY = b"SourceSHA256"

svg_path = pathlib.Path("docs/assets/og-image.svg")
assert svg_path.is_file(), f"Missing {svg_path}"
ET.parse(svg_path)
svg_sha256 = hashlib.sha256(svg_path.read_bytes()).hexdigest().encode("ascii")

src_path = pathlib.Path(sys.argv[1])
dst_path = pathlib.Path(sys.argv[2])
png_bytes = src_path.read_bytes()
assert png_bytes.startswith(PNG_SIG), f"{src_path}: invalid PNG signature"

pos = 8
out = bytearray(PNG_SIG)
saw_ihdr = False
saw_idat = False
saw_iend = False

def pack_chunk(chunk_type, chunk_data):
    crc = zlib.crc32(chunk_type + chunk_data) & 0xFFFFFFFF
    return struct.pack(">I4s", len(chunk_data), chunk_type) + chunk_data + struct.pack(">I", crc)

while pos < len(png_bytes):
    assert pos + 12 <= len(png_bytes), f"{src_path}: truncated PNG chunk header"
    length, chunk_type = struct.unpack_from(">I4s", png_bytes, pos)
    pos += 8
    assert pos + length + 4 <= len(png_bytes), f"{src_path}: truncated PNG chunk {chunk_type!r}"
    chunk_data = png_bytes[pos : pos + length]
    pos += length
    (expected_crc,) = struct.unpack_from(">I", png_bytes, pos)
    pos += 4
    actual_crc = zlib.crc32(chunk_type + chunk_data) & 0xFFFFFFFF
    assert actual_crc == expected_crc, f"{src_path}: CRC mismatch in PNG chunk {chunk_type!r}"

    if not saw_ihdr:
        assert chunk_type == b"IHDR" and length == 13, f"{src_path}: first chunk must be 13-byte IHDR"
        width, height = struct.unpack_from(">II", chunk_data, 0)
        assert (width, height) == (1200, 630), f"{src_path}: unexpected dimensions {width}x{height} != 1200x630"
        saw_ihdr = True
        out.extend(pack_chunk(chunk_type, chunk_data))
        continue

    if chunk_type == b"tEXt":
        key, sep, _ = chunk_data.partition(b"\x00")
        assert sep == b"\x00", f"{src_path}: malformed PNG tEXt chunk"
        if key == SOURCE_KEY:
            continue

    if chunk_type == b"IDAT":
        saw_idat = True

    if chunk_type == b"IEND":
        assert length == 0 and pos == len(png_bytes), f"{src_path}: invalid PNG IEND chunk"
        out.extend(pack_chunk(b"tEXt", SOURCE_KEY + b"\x00" + svg_sha256))
        out.extend(pack_chunk(chunk_type, chunk_data))
        saw_iend = True
        break

    out.extend(pack_chunk(chunk_type, chunk_data))

assert saw_ihdr and saw_idat and saw_iend, f"{src_path}: incomplete PNG"

fd, tmp_name = tempfile.mkstemp(prefix=".og-image.", suffix=".png", dir=str(dst_path.parent))
try:
    with os.fdopen(fd, "wb") as handle:
        handle.write(out)
    os.chmod(tmp_name, 0o644)
    os.replace(tmp_name, dst_path)
except BaseException:
    if os.path.exists(tmp_name):
        os.unlink(tmp_name)
    raise
PY
}

if [[ "$mode" == "render-og" ]]; then
    if ! command -v xcrun >/dev/null 2>&1 || ! xcrun --find swiftc >/dev/null 2>&1; then
        echo "Error: macOS Xcode command line tools (xcrun swiftc) are required for --render-og." >&2
        echo "Re-render docs/assets/og-image.png externally and run 'bash scripts/lint-site.sh --stamp-og'." >&2
        exit 1
    fi
    og_tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/nocaps-og.XXXXXX")"
    cat > "$og_tmp_dir/render-og.swift" <<'SWIFT'
import AppKit
import ImageIO
import UniformTypeIdentifiers
import WebKit

final class OGRenderer: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    let outputURL: URL

    init(svgURL: URL, outputURL: URL) {
        self.outputURL = outputURL
        let config = WKWebViewConfiguration()
        self.webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 630), configuration: config)
        super.init()
        self.webView.navigationDelegate = self
        guard let svg = try? String(contentsOf: svgURL, encoding: .utf8) else {
            fputs("Error: could not read \(svgURL.path)\n", stderr)
            exit(1)
        }
        let html = """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>html,body{margin:0;padding:0;width:1200px;height:630px;overflow:hidden;background:#0b0c10;}svg{display:block;width:1200px;height:630px;}</style>
        </head>
        <body>\(svg)</body>
        </html>
        """
        self.webView.loadHTMLString(html, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fputs("Error: WebKit navigation failed: \(error)\n", stderr)
        exit(1)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let snapshotConfig = WKSnapshotConfiguration()
        snapshotConfig.rect = NSRect(x: 0, y: 0, width: 1200, height: 630)
        snapshotConfig.snapshotWidth = 1200
        webView.takeSnapshot(with: snapshotConfig) { image, error in
            if let error {
                fputs("Error: snapshot failed: \(error)\n", stderr)
                exit(1)
            }
            guard let image,
                  let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: nil,
                      width: 1200,
                      height: 630,
                      bitsPerComponent: 8,
                      bytesPerRow: 1200 * 4,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                  )
            else {
                fputs("Error: failed to construct 1200x630 sRGB bitmap context\n", stderr)
                exit(1)
            }
            context.interpolationQuality = .high
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1200, height: 630))
            guard let outputCG = context.makeImage(),
                  let destination = CGImageDestinationCreateWithURL(
                      self.outputURL as CFURL,
                      UTType.png.identifier as CFString,
                      1,
                      nil
                  )
            else {
                fputs("Error: failed to encode PNG\n", stderr)
                exit(1)
            }
            CGImageDestinationAddImage(destination, outputCG, nil)
            guard CGImageDestinationFinalize(destination) else {
                fputs("Error: failed to write PNG to \(self.outputURL.path)\n", stderr)
                exit(1)
            }
            exit(0)
        }
    }
}

guard CommandLine.arguments.count == 3 else {
    fputs("Usage: render-og <input.svg> <output.png>\n", stderr)
    exit(2)
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let renderer = OGRenderer(
    svgURL: URL(fileURLWithPath: CommandLine.arguments[1]),
    outputURL: URL(fileURLWithPath: CommandLine.arguments[2])
)
_ = renderer
DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
    fputs("Error: timed out waiting for WebKit snapshot\n", stderr)
    exit(1)
}
app.run()
SWIFT
    host_architecture="$(uname -m)"
    xcrun swiftc -swift-version 5 -warnings-as-errors \
        -module-cache-path "$og_tmp_dir/ModuleCache" \
        -target "${host_architecture}-apple-macosx13.0" \
        "$og_tmp_dir/render-og.swift" -o "$og_tmp_dir/RenderOG"
    "$og_tmp_dir/RenderOG" "$(pwd)/docs/assets/og-image.svg" "$og_tmp_dir/og-image.png"
    stamp_og_png "$og_tmp_dir/og-image.png" "docs/assets/og-image.png"
    echo "Rendered and stamped docs/assets/og-image.png from docs/assets/og-image.svg"
elif [[ "$mode" == "stamp-og" ]]; then
    stamp_og_png "docs/assets/og-image.png" "docs/assets/og-image.png"
    echo "Stamped SourceSHA256 on docs/assets/og-image.png from docs/assets/og-image.svg"
fi

"${python_cmd[@]}" - <<'PY'
import hashlib, html.parser, pathlib, plistlib, re, struct, xml.etree.ElementTree as ET, zlib

license_path = pathlib.Path("LICENSE")
assert license_path.is_file(), "Missing LICENSE file"
license_text = license_path.read_text(encoding="utf-8")
assert license_text.startswith("MIT License\n"), "LICENSE must start with MIT License"
assert "Permission is hereby granted, free of charge" in license_text, "Incomplete MIT LICENSE text"

plist = plistlib.loads(pathlib.Path("Info.plist").read_bytes())
bundle_id = plist.get("CFBundleIdentifier")
assert bundle_id == "app.nocaps.NoCaps", f"Unexpected CFBundleIdentifier: {bundle_id!r}"
version = plist.get("CFBundleShortVersionString")
assert isinstance(version, str) and re.fullmatch(r"\d+\.\d+(?:\.\d+)?", version), f"Invalid version: {version!r}"

docs = pathlib.Path("docs")
assert (docs / ".nojekyll").is_file(), "Missing docs/.nojekyll"
required_assets = [
    "index.html",
    "404.html",
    "app.js",
    "styles.css",
    "favicon.svg",
    "assets/nocaps-icon.svg",
    "assets/nocaps-mark.svg",
    "assets/og-image.png",
    "assets/og-image.svg",
]
for asset in required_assets:
    p = docs / asset
    assert p.is_file() and p.stat().st_size > 0, f"Missing or empty site asset: docs/{asset}"

def validate_png(png_bytes, expected_dims, label):
    assert png_bytes.startswith(b"\x89PNG\r\n\x1a\n"), f"{label}: invalid PNG signature"
    pos = 8
    saw_ihdr = False
    saw_idat = False
    idat_closed = False
    saw_iend = False
    text_chunks = []
    while pos < len(png_bytes):
        assert pos + 12 <= len(png_bytes), f"{label}: truncated PNG chunk header"
        length, chunk_type = struct.unpack_from(">I4s", png_bytes, pos)
        pos += 8
        assert pos + length + 4 <= len(png_bytes), f"{label}: truncated PNG chunk {chunk_type!r}"
        chunk_data = png_bytes[pos : pos + length]
        pos += length
        (expected_crc,) = struct.unpack_from(">I", png_bytes, pos)
        pos += 4
        actual_crc = zlib.crc32(chunk_type + chunk_data) & 0xFFFFFFFF
        assert actual_crc == expected_crc, f"{label}: CRC mismatch in PNG chunk {chunk_type!r}"
        if not saw_ihdr:
            assert chunk_type == b"IHDR" and length == 13, f"{label}: first PNG chunk must be 13-byte IHDR"
            width, height, bit_depth, color_type, comp, flt, interlace = struct.unpack(">IIBBBBB", chunk_data)
            assert (width, height) == expected_dims, (
                f"{label}: unexpected dimensions {width}x{height} != {expected_dims[0]}x{expected_dims[1]}"
            )
            assert bit_depth == 8, f"{label}: unsupported PNG bit depth {bit_depth} (expected 8)"
            assert color_type in (0, 2, 3, 4, 6), f"{label}: invalid PNG color type {color_type}"
            assert comp == 0 and flt == 0 and interlace == 0, (
                f"{label}: unsupported PNG IHDR flags (comp={comp}, flt={flt}, interlace={interlace})"
            )
            saw_ihdr = True
        elif chunk_type == b"IHDR":
            raise AssertionError(f"{label}: duplicate PNG IHDR chunk")
        elif chunk_type == b"IDAT":
            assert not idat_closed, f"{label}: non-contiguous PNG IDAT chunks"
            saw_idat = True
        elif chunk_type == b"IEND":
            assert length == 0, f"{label}: non-empty PNG IEND chunk"
            assert pos == len(png_bytes), f"{label}: trailing bytes after PNG IEND"
            saw_iend = True
        else:
            if saw_idat:
                idat_closed = True
            if chunk_type == b"tEXt":
                key, sep, val = chunk_data.partition(b"\x00")
                assert sep == b"\x00" and key, f"{label}: malformed PNG tEXt chunk"
                text_chunks.append((key, val))
    assert saw_ihdr and saw_idat and saw_iend, f"{label}: incomplete PNG"
    return text_chunks

og_text_chunks = validate_png(
    (docs / "assets/og-image.png").read_bytes(), (1200, 630), "docs/assets/og-image.png"
)
expected_og_sha256 = hashlib.sha256((docs / "assets/og-image.svg").read_bytes()).hexdigest()
source_hashes = [val for key, val in og_text_chunks if key == b"SourceSHA256"]
assert len(source_hashes) == 1, (
    "docs/assets/og-image.png: missing or duplicate SourceSHA256 PNG tEXt chunk. "
    "Run 'bash scripts/lint-site.sh --render-og' on macOS (or re-render docs/assets/og-image.png "
    "from docs/assets/og-image.svg and run 'bash scripts/lint-site.sh --stamp-og')."
)
actual_og_sha256 = source_hashes[0].decode("ascii", errors="replace")
assert actual_og_sha256 == expected_og_sha256, (
    f"docs/assets/og-image.png is out of sync with docs/assets/og-image.svg "
    f"(SourceSHA256={actual_og_sha256} != {expected_og_sha256}). "
    "Run 'bash scripts/lint-site.sh --render-og' on macOS (or re-render docs/assets/og-image.png "
    "from docs/assets/og-image.svg and run 'bash scripts/lint-site.sh --stamp-og')."
)

CSS_URL_RE = re.compile(r"""url\(\s*["']?\./([^"') \t\r\n]+)["']?\s*\)""")
SVG_URL_RE = re.compile(r"""url\(\s*["']?#([^"') \t\r\n]*)["']?\s*\)""")

svg_paths = sorted(docs.rglob("*.svg"))
assert (docs / "favicon.svg") in svg_paths, "Missing docs/favicon.svg"
assert any(p.parent == docs / "assets" for p in svg_paths), "Missing docs/assets/*.svg"
for svg_path in svg_paths:
    root = ET.parse(svg_path).getroot()
    ids = set()
    dup_ids = []
    refs = []
    for el in root.iter():
        el_id = el.attrib.get("id")
        if el_id is not None:
            if el_id in ids:
                dup_ids.append(el_id)
            ids.add(el_id)
        for k, val in el.attrib.items():
            if (k == "href" or k.endswith("}href")) and val.startswith("#"):
                refs.append(val[1:])
            for ref in SVG_URL_RE.findall(val):
                refs.append(ref)
        if el.tag == "style" or el.tag.endswith("}style"):
            for ref in SVG_URL_RE.findall(el.text or ""):
                refs.append(ref)
    assert not dup_ids, f"{svg_path}: duplicate SVG IDs {dup_ids}"
    for target in refs:
        assert target and target in ids, f"{svg_path}: unresolved SVG reference #{target}"

index_html = (docs / "index.html").read_text(encoding="utf-8")
not_found_html = (docs / "404.html").read_text(encoding="utf-8")
og_svg = (docs / "assets/og-image.svg").read_text(encoding="utf-8")
for label, content in [("docs/index.html", index_html), ("docs/assets/og-image.svg", og_svg)]:
    found_v = re.findall(r"\bv(\d+\.\d+(?:\.\d+)?)\b", content)
    assert found_v, f"{label}: missing version string"
    assert all(v == version for v in found_v), f"{label}: version drift {found_v} != {version}"
found_ver = re.findall(r"\bVersion\s+(\d+\.\d+(?:\.\d+)?)\b", index_html)
assert found_ver and all(v == version for v in found_ver), f"docs/index.html: Version label drift {found_ver} != {version}"
for pattern in (r"\bv(\d+\.\d+(?:\.\d+)?)\b", r"\bVersion\s+(\d+\.\d+(?:\.\d+)?)\b"):
    found_404 = re.findall(pattern, not_found_html)
    assert all(v == version for v in found_404), f"docs/404.html: version drift {found_404} != {version}"

class HTMLChecker(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self.ids = set()
        self.dup_ids = []
        self.fragments = []
        self.aria_refs = []
        self.local_refs = []
        self.in_head = False
        self.in_style = False
        self.in_script = False
        self.current_script = None
        self.inline_scripts = []
        self.noscript_depth = 0
        self.styles = []
        self.regular_styles = []
        self.head_noscript_styles = []
        self.noscript_nav_fragments = []
        self.classes_seen = set()
        self.sim_div_depth = 0
        self.sim_noscript_note_tag = None
        self.has_sim_noscript_note = False
        self.sim_noscript_note_text = []
        self.svg_depth = 0
        self.current_svg = None
        self.inline_svgs = []
        self.attrs_seen = set()
        self.attr_values = set()
        self.os_panel_tabindex = {}

    def handle_starttag(self, tag, attrs):
        if tag == "head":
            self.in_head = True
        elif tag == "noscript":
            self.noscript_depth += 1
        elif tag == "style":
            self.in_style = True
        elif tag == "script":
            self.in_script = True
            d_script = dict(attrs)
            if "src" not in d_script:
                self.current_script = {
                    "in_head": self.in_head,
                    "type": (d_script.get("type") or "").strip().lower(),
                    "chunks": [],
                }
        d = dict(attrs)
        classes = (d.get("class") or "").split()
        self.classes_seen.update(classes)
        if tag == "div":
            if self.sim_div_depth > 0:
                self.sim_div_depth += 1
            elif "simulator" in classes:
                self.sim_div_depth = 1
        if self.sim_div_depth > 0 and self.noscript_depth > 0 and "sim-noscript-note" in classes:
            self.has_sim_noscript_note = True
            self.sim_noscript_note_tag = tag
        for k, val in attrs:
            self.attrs_seen.add(k)
            if val is not None:
                self.attr_values.add((k, val))
        if "id" in d and d["id"] is not None:
            if d["id"] in self.ids:
                self.dup_ids.append(d["id"])
            self.ids.add(d["id"])
            if "os-panel" in classes:
                self.os_panel_tabindex[d["id"]] = d.get("tabindex")
        if tag == "svg":
            self.svg_depth += 1
            if self.svg_depth == 1:
                self.current_svg = {"ids": set(), "refs": []}
        if self.svg_depth > 0 and self.current_svg is not None:
            if "id" in d and d["id"] is not None:
                self.current_svg["ids"].add(d["id"])
            for k, val in attrs:
                if val is None:
                    continue
                if k in ("href", "xlink:href"):
                    if val.startswith("#"):
                        self.current_svg["refs"].append(val[1:])
                    elif val.startswith("./"):
                        self.local_refs.append(val[2:].split("#", 1)[0].split("?", 1)[0])
                elif k == "src" and val.startswith("./"):
                    self.local_refs.append(val[2:].split("#", 1)[0].split("?", 1)[0])
                for ref in SVG_URL_RE.findall(val):
                    self.current_svg["refs"].append(ref)
        else:
            for attr in ("href", "src"):
                val = d.get(attr) or ""
                if val.startswith("#"):
                    self.fragments.append(val[1:])
                    if "os-noscript-link" in (d.get("class") or "").split():
                        self.noscript_nav_fragments.append(val[1:])
                elif val.startswith("./"):
                    self.local_refs.append(val[2:].split("#", 1)[0].split("?", 1)[0])
        for attr in ("aria-controls", "aria-labelledby", "aria-describedby", "aria-owns", "aria-activedescendant"):
            for ref in (d.get(attr) or "").split():
                self.aria_refs.append((attr, ref))

    def handle_endtag(self, tag):
        if tag == "head":
            self.in_head = False
        elif tag == "noscript" and self.noscript_depth > 0:
            self.noscript_depth -= 1
        elif tag == "style":
            self.in_style = False
        elif tag == "script":
            self.in_script = False
            if self.current_script is not None:
                self.inline_scripts.append({
                    "in_head": self.current_script["in_head"],
                    "type": self.current_script["type"],
                    "code": "".join(self.current_script["chunks"]),
                })
                self.current_script = None
        elif tag == "div" and self.sim_div_depth > 0:
            self.sim_div_depth -= 1
        elif tag == "svg" and self.svg_depth > 0:
            self.svg_depth -= 1
            if self.svg_depth == 0 and self.current_svg is not None:
                self.inline_svgs.append(self.current_svg)
                self.current_svg = None
        if self.sim_noscript_note_tag is not None and tag == self.sim_noscript_note_tag:
            self.sim_noscript_note_tag = None

    def handle_data(self, data):
        if self.sim_noscript_note_tag is not None:
            self.sim_noscript_note_text.append(data)
        if self.in_script and self.current_script is not None:
            self.current_script["chunks"].append(data)
        if self.in_style:
            self.styles.append(data)
            if self.noscript_depth == 0:
                self.regular_styles.append(data)
            if self.in_head and self.noscript_depth > 0:
                self.head_noscript_styles.append(data)
            if self.svg_depth > 0 and self.current_svg is not None:
                for ref in SVG_URL_RE.findall(data):
                    self.current_svg["refs"].append(ref)

def check_css_braces(label, css_text):
    stripped = re.sub(r"/\*.*?\*/", "", css_text, flags=re.DOTALL)
    assert "/*" not in stripped, f"{label}: unclosed CSS comment"
    stripped = re.sub(r"\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])*'", "", stripped)
    depth = 0
    for ch in stripped:
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            assert depth >= 0, f"{label}: unmatched closing brace"
    assert depth == 0, f"{label}: unclosed CSS block (depth={depth})"

CSS_DATA_THEME_RE = re.compile(r"\[\s*data-theme(?:\s*(?:[~|^$*]?=|\]))")

def check_css_theme_selectors(label, css_text):
    stripped = re.sub(r"/\*.*?\*/", "", css_text, flags=re.DOTALL)
    stripped = re.sub(r"\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])*'", '""', stripped)
    buf = []
    for ch in stripped:
        if ch == "{":
            prelude = "".join(buf).strip()
            buf.clear()
            if prelude and not prelude.startswith("@"):
                prelude_lc = prelude.lower()
                assert not (":has(" in prelude_lc and CSS_DATA_THEME_RE.search(prelude_lc)), (
                    f"{label}: selector list combines :has() with [data-theme] "
                    f"(invalidates the entire rule in fallback browsers without :has()): {prelude!r}"
                )
        elif ch in ("}", ";"):
            buf.clear()
        else:
            buf.append(ch)

def parse_css_blocks(css_text):
    cleaned = re.sub(r"/\*.*?\*/", "", css_text, flags=re.DOTALL)
    blocks = []
    i = 0
    n = len(cleaned)
    prelude_start = 0
    while i < n:
        ch = cleaned[i]
        if ch in ('"', "'"):
            quote = ch
            i += 1
            while i < n:
                if cleaned[i] == "\\":
                    i += 2
                    continue
                if cleaned[i] == quote:
                    i += 1
                    break
                i += 1
            continue
        if ch == ";":
            prelude_start = i + 1
            i += 1
            continue
        if ch == "{":
            prelude = cleaned[prelude_start:i].strip()
            depth = 1
            body_start = i + 1
            i += 1
            while i < n and depth > 0:
                c = cleaned[i]
                if c in ('"', "'"):
                    quote = c
                    i += 1
                    while i < n:
                        if cleaned[i] == "\\":
                            i += 2
                            continue
                        if cleaned[i] == quote:
                            i += 1
                            break
                        i += 1
                    continue
                if c == "{":
                    depth += 1
                elif c == "}":
                    depth -= 1
                i += 1
            blocks.append((prelude, cleaned[body_start : i - 1]))
            prelude_start = i
            continue
        i += 1
    return blocks

def parse_css_declarations(body):
    decls = {}
    for part in body.split(";"):
        if ":" not in part:
            continue
        prop, val = part.split(":", 1)
        prop = prop.strip().lower()
        val = re.sub(r"\s*!important\s*$", "", val.strip(), flags=re.IGNORECASE).lower()
        if prop:
            decls[prop] = val
    return decls

SCRIPTING_NONE_RE = re.compile(r"^@media\s*\(\s*scripting\s*:\s*none\s*\)$", re.IGNORECASE)

def check_no_js_index_fallback(label, css_text):
    panel_decls = {}
    panel_hidden_decls = {}
    panels_decls = {}
    tablist_decls = {}
    noscript_nav_decls = {}
    hidden_control_decls = {
        ".theme-toggle": {},
        ".copy-btn": {},
        ".sim-presets": {},
        ".sim-log-section": {},
        ".sim-hint": {},
    }
    keycap_decls = {}
    for prelude, body in parse_css_blocks(css_text):
        if not prelude or prelude.startswith("@"):
            continue
        decls = parse_css_declarations(body)
        selectors = [s.strip() for s in prelude.split(",") if s.strip()]
        for sel in selectors:
            if sel == ".os-panel" or sel.endswith(" .os-panel") or sel.endswith(">.os-panel"):
                panel_decls.update(decls)
            if sel == ".os-panel[hidden]" or sel.endswith(" .os-panel[hidden]") or sel.endswith(">.os-panel[hidden]"):
                panel_hidden_decls.update(decls)
            if sel == ".os-panels" or sel.endswith(" .os-panels") or sel.endswith(">.os-panels"):
                panels_decls.update(decls)
            if sel == ".os-tablist" or sel.endswith(" .os-tablist") or sel.endswith(">.os-tablist"):
                tablist_decls.update(decls)
            if sel == ".os-noscript-nav" or sel.endswith(" .os-noscript-nav") or sel.endswith(">.os-noscript-nav"):
                noscript_nav_decls.update(decls)
            for ctrl in hidden_control_decls:
                if sel == ctrl or sel.endswith(f" {ctrl}") or sel.endswith(f">{ctrl}"):
                    hidden_control_decls[ctrl].update(decls)
            if sel == ".keycap" or sel.endswith(" .keycap") or sel.endswith(">.keycap"):
                keycap_decls.update(decls)
    assert panel_decls.get("scroll-margin-top") in ("0", "0px", "0rem"), (
        f"{label}: .os-panel must reset scroll-margin-top to 0 in no-JS mode (got {panel_decls!r})"
    )
    assert panel_hidden_decls.get("display") == "block", (
        f"{label}: .os-panel[hidden] must set display: block (got {panel_hidden_decls!r})"
    )
    assert panel_hidden_decls.get("content-visibility") == "visible", (
        f"{label}: .os-panel[hidden] must set content-visibility: visible (got {panel_hidden_decls!r})"
    )
    assert panel_hidden_decls.get("pointer-events") == "auto", (
        f"{label}: .os-panel[hidden] must set pointer-events: auto (got {panel_hidden_decls!r})"
    )
    assert panels_decls.get("display") in ("flex", "grid") and "gap" in panels_decls, (
        f"{label}: .os-panels must stack platform panels with flex/grid gap (got {panels_decls!r})"
    )
    assert tablist_decls.get("display") != "none", (
        f"{label}: .os-tablist must not use display: none (breaks #install-macos/#install-windows anchors)"
    )
    assert tablist_decls.get("visibility") == "hidden", (
        f"{label}: .os-tablist must collapse JS-only tab buttons with visibility: hidden (got {tablist_decls!r})"
    )
    assert noscript_nav_decls.get("display") in ("flex", "grid", "block"), (
        f"{label}: .os-noscript-nav must reveal jump links in no-JS mode (got {noscript_nav_decls!r})"
    )
    for ctrl, decls in hidden_control_decls.items():
        assert decls.get("display") == "none", (
            f"{label}: {ctrl} must be hidden with display: none in no-JS mode (got {decls!r})"
        )
    assert keycap_decls.get("pointer-events") == "none", (
        f"{label}: .keycap must set pointer-events: none in no-JS mode (got {keycap_decls!r})"
    )
    assert keycap_decls.get("cursor") == "default", (
        f"{label}: .keycap must set cursor: default in no-JS mode (got {keycap_decls!r})"
    )

def check_no_js_404_fallback(label, css_text):
    esc_hint_decls = {}
    fallback_noscript_decls = {}
    for prelude, body in parse_css_blocks(css_text):
        if not prelude or prelude.startswith("@"):
            continue
        decls = parse_css_declarations(body)
        selectors = [s.strip() for s in prelude.split(",") if s.strip()]
        for sel in selectors:
            if sel == ".esc-hint" or sel.endswith(" .esc-hint") or sel.endswith(">.esc-hint"):
                esc_hint_decls.update(decls)
            if sel == ".fallback-noscript" or sel.endswith(" .fallback-noscript") or sel.endswith(">.fallback-noscript"):
                fallback_noscript_decls.update(decls)
    assert esc_hint_decls.get("display") == "none", (
        f"{label}: .esc-hint must be hidden with display: none in no-JS mode (got {esc_hint_decls!r})"
    )
    assert fallback_noscript_decls.get("display") in ("inline", "inline-block", "block"), (
        f"{label}: .fallback-noscript must be revealed in no-JS mode (got {fallback_noscript_decls!r})"
    )

for page, content in (("index.html", index_html), ("404.html", not_found_html)):
    checker = HTMLChecker()
    checker.feed(content)
    checker.close()
    assert not checker.dup_ids, f"docs/{page}: duplicate IDs {checker.dup_ids}"
    assert checker.svg_depth == 0, f"docs/{page}: unclosed <svg> tag"
    assert not checker.in_style, f"docs/{page}: unclosed <style> tag"
    assert not checker.in_script, f"docs/{page}: unclosed <script> tag"
    assert checker.noscript_depth == 0, f"docs/{page}: unclosed <noscript> tag"
    if page == "index.html":
        assert len(checker.inline_scripts) >= 1, "docs/index.html: expected early theme inline <script>"
    if page == "404.html":
        assert len(checker.inline_scripts) >= 2, "docs/404.html: expected theme init and navigation inline <script> blocks"
    if page == "index.html":
        for required_id in ("install", "install-macos", "install-windows", "panel-macos", "panel-windows", "sim-instructions"):
            assert required_id in checker.ids, f"docs/index.html: missing expected id #{required_id}"
        for required_attr in (
            "data-theme-toggle",
            "data-theme-label",
            "data-os-tabs",
            "data-copy-text",
            "data-copy-label",
            "data-simulator",
            "data-sim-capslock",
            "data-sim-chord",
            "data-sim-demo",
            "data-sim-state",
            "data-sim-timer",
            "data-sim-progress",
            "data-sim-output",
            "data-sim-log",
            "data-sim-clear",
        ):
            assert required_attr in checker.attrs_seen, f"docs/index.html: missing expected DOM hook {required_attr}"
        for required_pair in (
            ("name", "color-scheme"),
            ("data-os-tab", "macos"),
            ("data-os-tab", "windows"),
            ("data-os-panel", "macos"),
            ("data-os-panel", "windows"),
            ("hidden", "until-found"),
        ):
            assert required_pair in checker.attr_values, f"docs/index.html: missing expected attribute {required_pair[0]}={required_pair[1]!r}"
    if page == "index.html":
        assert checker.head_noscript_styles, "docs/index.html: missing <noscript><style> fallback in <head>"
        head_noscript_css = "\n".join(checker.head_noscript_styles)
        check_css_braces("docs/index.html <noscript><style>", head_noscript_css)
        check_css_theme_selectors("docs/index.html <noscript><style>", head_noscript_css)
        check_no_js_index_fallback("docs/index.html <noscript><style>", head_noscript_css)
        assert checker.has_sim_noscript_note, "docs/index.html: missing <noscript> .sim-noscript-note notice inside .simulator"
        sim_note_text = " ".join("".join(checker.sim_noscript_note_text).split())
        assert "JavaScript" in sim_note_text and "180" in sim_note_text, (
            f"docs/index.html: .sim-noscript-note should explain JavaScript playground and 180 ms rules (got {sim_note_text!r})"
        )
        for required_noscript_target in ("panel-macos", "panel-windows"):
            assert required_noscript_target in checker.noscript_nav_fragments, (
                f"docs/index.html: missing .os-noscript-link jump link to #{required_noscript_target}"
            )
            assert checker.os_panel_tabindex.get(required_noscript_target) == "-1", (
                f"docs/index.html: #{required_noscript_target} must declare tabindex=\"-1\" for fragment focus progression"
            )
    if page == "404.html":
        assert checker.inline_svgs, "docs/404.html: expected inline <svg> block"
        for required_404_class in ("esc-hint", "fallback-noscript"):
            assert required_404_class in checker.classes_seen, (
                f"docs/404.html: missing expected .{required_404_class} element"
            )
        assert checker.head_noscript_styles, "docs/404.html: missing <noscript><style> fallback in <head>"
        head_noscript_404_css = "\n".join(checker.head_noscript_styles)
        check_css_braces("docs/404.html <noscript><style>", head_noscript_404_css)
        check_css_theme_selectors("docs/404.html <noscript><style>", head_noscript_404_css)
        check_no_js_404_fallback("docs/404.html <noscript><style>", head_noscript_404_css)
        regular_404_blocks = parse_css_blocks("\n".join(checker.regular_styles))
        base_404_noscript_decls = {}
        for prelude, body in regular_404_blocks:
            if not prelude or prelude.startswith("@"):
                continue
            if any(s.strip() == ".fallback-noscript" for s in prelude.split(",")):
                base_404_noscript_decls.update(parse_css_declarations(body))
        assert base_404_noscript_decls.get("display") == "none", (
            f"docs/404.html: .fallback-noscript must default to display: none when JS is enabled (got {base_404_noscript_decls!r})"
        )
        scripting_none_404_blocks = [
            body for prelude, body in regular_404_blocks if SCRIPTING_NONE_RE.fullmatch(prelude)
        ]
        assert scripting_none_404_blocks, "docs/404.html: missing @media (scripting: none) fallback"
        check_no_js_404_fallback(
            "docs/404.html @media (scripting: none)", "\n".join(scripting_none_404_blocks)
        )
    for idx, svg in enumerate(checker.inline_svgs, 1):
        for ref in svg["refs"]:
            assert ref and ref in svg["ids"], f"docs/{page} inline <svg> #{idx}: unresolved SVG reference #{ref}"
    for frag in checker.fragments:
        assert frag and frag in checker.ids, f"docs/{page}: broken fragment link #{frag}"
    for attr, ref in checker.aria_refs:
        assert ref in checker.ids, f"docs/{page}: broken {attr} reference #{ref}"
    for rel in checker.local_refs:
        assert (docs / rel).is_file(), f"docs/{page}: missing local asset docs/{rel}"
    if checker.styles:
        inline_css = "\n".join(checker.styles)
        check_css_braces(f"docs/{page} <style>", inline_css)
        check_css_theme_selectors(f"docs/{page} <style>", inline_css)
        for rel in CSS_URL_RE.findall(inline_css):
            assert (docs / rel).is_file(), f"docs/{page} <style>: missing local asset docs/{rel}"

styles_css = (docs / "styles.css").read_text(encoding="utf-8")
check_css_braces("docs/styles.css", styles_css)
check_css_theme_selectors("docs/styles.css", styles_css)
top_level_css_blocks = parse_css_blocks(styles_css)
base_noscript_nav_decls = {}
base_os_panel_decls = {}
has_programmatic_focus_suppress = False
for prelude, body in top_level_css_blocks:
    if not prelude or prelude.startswith("@"):
        continue
    selectors = [s.strip() for s in prelude.split(",")]
    decls = parse_css_declarations(body)
    if ".os-noscript-nav" in selectors:
        base_noscript_nav_decls.update(decls)
    if ".os-panel" in selectors:
        base_os_panel_decls.update(decls)
    if any(":focus:not(:focus-visible)" in s and 'tabindex="-1"' in s for s in selectors) and decls.get("outline") in ("none", "0"):
        has_programmatic_focus_suppress = True
assert has_programmatic_focus_suppress, (
    'docs/styles.css: must suppress pointer focus outline on [tabindex="-1"]:focus:not(:focus-visible)'
)
assert base_noscript_nav_decls.get("display") == "none", (
    f"docs/styles.css: .os-noscript-nav must default to display: none when JS is enabled (got {base_noscript_nav_decls!r})"
)
scroll_margin_top = base_os_panel_decls.get("scroll-margin-top") or base_os_panel_decls.get("scroll-margin-block-start")
assert scroll_margin_top and not re.fullmatch(r"0(?:px|rem|em)?", scroll_margin_top), (
    f"docs/styles.css: .os-panel must declare non-zero scroll-margin-top so .os-tablist stays visible (got {base_os_panel_decls!r})"
)
scripting_none_blocks = [body for prelude, body in top_level_css_blocks if SCRIPTING_NONE_RE.fullmatch(prelude)]
assert scripting_none_blocks, "docs/styles.css: missing @media (scripting: none) fallback"
check_no_js_index_fallback("docs/styles.css @media (scripting: none)", "\n".join(scripting_none_blocks))
for rel in CSS_URL_RE.findall(styles_css):
    assert (docs / rel).is_file(), f"docs/styles.css: missing local asset docs/{rel}"
PY

if command -v node >/dev/null 2>&1; then
    node --input-type=module --check < docs/app.js
    inline_scripts_json="$("${python_cmd[@]}" - <<'PY'
import html.parser, json, pathlib

class InlineScriptExtractor(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self.in_head = False
        self.current = None
        self.scripts = []

    def handle_starttag(self, tag, attrs):
        if tag == "head":
            self.in_head = True
        elif tag == "script":
            d = dict(attrs)
            if "src" not in d:
                self.current = {
                    "inHead": self.in_head,
                    "type": (d.get("type") or "").strip().lower(),
                    "chunks": [],
                }

    def handle_endtag(self, tag):
        if tag == "head":
            self.in_head = False
        elif tag == "script" and self.current is not None:
            self.scripts.append({
                "inHead": self.current["inHead"],
                "type": self.current["type"],
                "code": "".join(self.current["chunks"]),
            })
            self.current = None

    def handle_data(self, data):
        if self.current is not None:
            self.current["chunks"].append(data)

out = {}
for page in ("index.html", "404.html"):
    parser = InlineScriptExtractor()
    parser.feed((pathlib.Path("docs") / page).read_text(encoding="utf-8"))
    parser.close()
    out[page] = parser.scripts
print(json.dumps(out))
PY
)"
    INLINE_SCRIPTS_JSON="$inline_scripts_json" node --input-type=module <<'JS'
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import vm from "node:vm";

const inlineScripts = JSON.parse(process.env.INLINE_SCRIPTS_JSON || "{}");
assert.ok(Array.isArray(inlineScripts["index.html"]) && inlineScripts["index.html"].length >= 1, "Expected inline <script> in docs/index.html");
assert.ok(Array.isArray(inlineScripts["404.html"]) && inlineScripts["404.html"].length >= 2, "Expected inline <script> blocks in docs/404.html");

for (const [page, blocks] of Object.entries(inlineScripts)) {
  for (let i = 0; i < blocks.length; i += 1) {
    const block = blocks[i];
    if (block.type && block.type !== "text/javascript" && block.type !== "application/javascript" && block.type !== "module") {
      continue;
    }
    const args = block.type === "module" ? ["--input-type=module", "--check"] : ["--check"];
    try {
      execFileSync(process.execPath, args, {
        input: block.code,
        encoding: "utf8",
        stdio: ["pipe", "pipe", "pipe"],
      });
    } catch (err) {
      assert.fail(`Syntax check failed for docs/${page} inline <script> #${i + 1}: ${err.stderr || err.message}`);
    }
  }
}

const source = fs.readFileSync("docs/app.js", "utf8");
let moduleRunCounter = 0;

async function importFreshApp() {
  moduleRunCounter += 1;
  const tagged = `/* test-run-${moduleRunCounter} */\n${source}`;
  return import(`data:text/javascript;base64,${Buffer.from(tagged, "utf8").toString("base64")}`);
}

/* -------------------------------------------------------------------------- */
/* 1. KeyBehavior state-machine self-checks                                   */
/* -------------------------------------------------------------------------- */

const { HOLD_DELAY_MS, KeyBehavior } = await importFreshApp();

assert.equal(HOLD_DELAY_MS, 180);
assert.equal(KeyBehavior.HOLD_DELAY_MS, 180);

const key = new KeyBehavior();
assert.equal(key.isPressed, false);
assert.equal(key.isPending, false);
assert.equal(key.isHoldingControl, false);
assert.equal(key.pendingSinceMs, 0);
assert.equal(key.release(0), "none");
assert.equal(key.promote(), "none");
assert.equal(key.reset(), "none");

// Tap under 180 ms emits escape; threshold or longer emits controlTap.
assert.equal(key.press(0), true);
assert.equal(key.isPressed, true);
assert.equal(key.isPending, true);
assert.equal(key.isHoldingControl, false);
assert.equal(key.release(50), "escape");
assert.equal(key.isPressed, false);
assert.equal(key.isPending, false);

assert.equal(key.press(0), true);
assert.equal(key.release(HOLD_DELAY_MS), "controlTap");
assert.equal(key.isPressed, false);

assert.equal(key.press(1000), true);
assert.equal(key.pendingSinceMs, 1000);
assert.equal(key.release(1000 + HOLD_DELAY_MS - 1), "escape");

assert.equal(key.press(1000), true);
assert.equal(key.release(1000 + HOLD_DELAY_MS), "controlTap");

// Backwards, zero, negative, and non-finite timestamps fall back safely to escape.
assert.equal(key.press(500), true);
assert.equal(key.release(100), "escape");

assert.equal(key.press(-1), true);
assert.equal(key.pendingSinceMs, 0);
assert.equal(key.release(Number.NaN), "escape");

assert.equal(key.press(0), true);
assert.equal(key.release(Number.POSITIVE_INFINITY), "escape");

assert.equal(key.press(0), true);
assert.equal(key.release(undefined), "escape");

assert.equal(key.press(0), true);
assert.equal(key.release(0), "escape");

assert.equal(key.press(Number.NaN), true);
assert.equal(key.release(HOLD_DELAY_MS), "controlTap");

// Promotion, overlapping multi-keyboard presses, and reset recovery.
assert.equal(key.press(0), true);
assert.equal(key.promote(), "controlDown");
assert.equal(key.isPressed, true);
assert.equal(key.isPending, false);
assert.equal(key.isHoldingControl, true);
assert.equal(key.promote(), "none");
assert.equal(key.press(100), false);
assert.equal(key.release(150), "none");
assert.equal(key.isHoldingControl, true);
assert.equal(key.release(200), "controlUp");
assert.equal(key.isPressed, false);
assert.equal(key.isHoldingControl, false);

// Overlapping presses while pending measure from the first press timestamp.
assert.equal(key.press(100), true);
assert.equal(key.press(150), false);
assert.equal(key.release(200), "none");
assert.equal(key.isPending, true);
assert.equal(key.release(280), "controlTap");
assert.equal(key.isPressed, false);

// Reset while holding emits controlUp; reset while pending or idle emits none.
assert.equal(key.press(0), true);
assert.equal(key.press(10), false);
assert.equal(key.promote(), "controlDown");
assert.equal(key.reset(), "controlUp");
assert.equal(key.isPressed, false);
assert.equal(key.isPending, false);
assert.equal(key.isHoldingControl, false);
assert.equal(key.pendingSinceMs, 0);
assert.equal(key.reset(), "none");

assert.equal(key.press(50), true);
assert.equal(key.reset(), "none");
assert.equal(key.isPressed, false);
assert.equal(key.isPending, false);
assert.equal(key.pendingSinceMs, 0);

/* -------------------------------------------------------------------------- */
/* 2. Zero-dependency mock DOM for testing docs/app.js controllers            */
/* -------------------------------------------------------------------------- */

function camelToDataAttr(prop) {
  return `data-${prop.replace(/[A-Z]/g, (m) => `-${m.toLowerCase()}`)}`;
}

function dataAttrToCamel(attr) {
  return attr.slice(5).replace(/-([a-z])/g, (_, ch) => ch.toUpperCase());
}

class MockEvent {
  constructor(type, init = {}) {
    this.type = type;
    this.bubbles = Boolean(init.bubbles);
    this.cancelable = init.cancelable !== false;
    this.defaultPrevented = false;
    this.target = null;
    this.currentTarget = null;
    for (const [k, v] of Object.entries(init)) {
      if (!(k in this)) this[k] = v;
    }
  }

  preventDefault() {
    if (this.cancelable) {
      this.defaultPrevented = true;
    }
  }
}

class MockEventTarget {
  constructor() {
    this._listeners = new Map();
  }

  addEventListener(type, listener, options = {}) {
    const opts = typeof options === "boolean" ? { capture: options } : options || {};
    if (opts.signal?.aborted) return;
    let list = this._listeners.get(type);
    if (!list) {
      list = [];
      this._listeners.set(type, list);
    }
    const entry = { listener, once: Boolean(opts.once) };
    list.push(entry);
    if (opts.signal) {
      opts.signal.addEventListener(
        "abort",
        () => {
          const idx = list.indexOf(entry);
          if (idx !== -1) list.splice(idx, 1);
        },
        { once: true },
      );
    }
  }

  removeEventListener(type, listener) {
    const list = this._listeners.get(type);
    if (!list) return;
    const idx = list.findIndex((entry) => entry.listener === listener);
    if (idx !== -1) list.splice(idx, 1);
  }

  _invokeListeners(event) {
    const list = this._listeners.get(event.type);
    if (!list || list.length === 0) return;
    event.currentTarget = this;
    for (const entry of [...list]) {
      if (entry.once) {
        const idx = list.indexOf(entry);
        if (idx !== -1) list.splice(idx, 1);
      }
      entry.listener.call(this, event);
    }
  }

  dispatchEvent(event) {
    if (!event.target) event.target = this;
    this._invokeListeners(event);
    return !event.defaultPrevented;
  }
}

function matchesSimpleSelector(el, selector) {
  const parts = selector.split(",").map((s) => s.trim()).filter(Boolean);
  return parts.some((part) => {
    let rest = part;
    const tagMatch = /^([a-zA-Z][a-zA-Z0-9-]*)/.exec(rest);
    if (tagMatch) {
      if (el.tagName !== tagMatch[1].toUpperCase()) return false;
      rest = rest.slice(tagMatch[0].length);
    }
    while (rest.length > 0) {
      const attrMatch = /^\[([a-zA-Z0-9_-]+)(?:(\^?=)(?:"([^"]*)"|'([^']*)'))?\]/.exec(rest);
      assert.ok(attrMatch, `Unsupported mock selector syntax: ${selector}`);
      const [, name, op, dq, sq] = attrMatch;
      const expected = dq ?? sq ?? "";
      const actual = el.getAttribute(name);
      if (!op) {
        if (actual === null) return false;
      } else if (op === "=") {
        if (actual !== expected) return false;
      } else if (op === "^=") {
        if (actual === null || !actual.startsWith(expected)) return false;
      }
      rest = rest.slice(attrMatch[0].length);
    }
    return true;
  });
}

class MockElement extends MockEventTarget {
  constructor(tagName, ownerDocument) {
    super();
    this.tagName = tagName.toUpperCase();
    this.ownerDocument = ownerDocument;
    this.attributes = new Map();
    this.children = [];
    this.parentElement = null;
    this._text = "";
    this.value = "";
    this.tabIndex = 0;
    this.offsetWidth = 100;
    this.focusCalls = [];
    this.focusHiddenAtCall = [];
    this.scrollCalls = [];
    this.scrollHiddenAtCall = [];
    this.selectionRange = null;
    this._capturedPointers = new Set();
    const styleProps = new Map();
    this.style = {
      cssText: "",
      setProperty(name, value) {
        styleProps.set(name, String(value));
      },
      getPropertyValue(name) {
        return styleProps.get(name) ?? "";
      },
    };
    this.dataset = new Proxy(
      {},
      {
        get: (_, prop) => {
          if (typeof prop !== "string") return undefined;
          const val = this.getAttribute(camelToDataAttr(prop));
          return val === null ? undefined : val;
        },
        set: (_, prop, value) => {
          this.setAttribute(camelToDataAttr(String(prop)), String(value));
          return true;
        },
        deleteProperty: (_, prop) => {
          this.removeAttribute(camelToDataAttr(String(prop)));
          return true;
        },
        has: (_, prop) =>
          typeof prop === "string" && this.hasAttribute(camelToDataAttr(prop)),
        ownKeys: () =>
          [...this.attributes.keys()]
            .filter((k) => k.startsWith("data-"))
            .map(dataAttrToCamel),
        getOwnPropertyDescriptor: (_, prop) => {
          if (typeof prop !== "string" || !this.hasAttribute(camelToDataAttr(prop))) {
            return undefined;
          }
          return {
            configurable: true,
            enumerable: true,
            value: this.getAttribute(camelToDataAttr(prop)),
          };
        },
      },
    );
  }

  get id() {
    return this.getAttribute("id") || "";
  }
  set id(val) {
    this.setAttribute("id", String(val));
  }

  get className() {
    return this.getAttribute("class") || "";
  }
  set className(val) {
    this.setAttribute("class", String(val));
  }

  get content() {
    return this.getAttribute("content") ?? "";
  }
  set content(val) {
    this.setAttribute("content", String(val));
  }

  get hidden() {
    if (!this.hasAttribute("hidden")) return false;
    const raw = this.getAttribute("hidden");
    return raw === "until-found" ? "until-found" : true;
  }
  set hidden(val) {
    if (val === false || val === null || val === undefined) {
      this.removeAttribute("hidden");
    } else if (val === "until-found") {
      this.setAttribute("hidden", "until-found");
    } else {
      this.setAttribute("hidden", "");
    }
  }

  get textContent() {
    if (this.children.length === 0) return this._text;
    return this._text + this.children.map((child) => child.textContent).join("");
  }
  set textContent(val) {
    for (const child of this.children) {
      child.parentElement = null;
    }
    this.children = [];
    this._text = String(val ?? "");
  }

  getAttribute(name) {
    return this.attributes.has(name) ? this.attributes.get(name) : null;
  }
  setAttribute(name, value) {
    this.attributes.set(name, String(value));
  }
  hasAttribute(name) {
    return this.attributes.has(name);
  }
  removeAttribute(name) {
    this.attributes.delete(name);
  }

  append(...nodes) {
    for (const node of nodes) {
      if (node.parentElement) node.remove();
      node.parentElement = this;
      this.children.push(node);
    }
  }

  replaceChildren(...nodes) {
    for (const child of this.children) {
      child.parentElement = null;
    }
    this.children = [];
    this._text = "";
    this.append(...nodes);
  }

  remove() {
    if (!this.parentElement) return;
    const idx = this.parentElement.children.indexOf(this);
    if (idx !== -1) this.parentElement.children.splice(idx, 1);
    this.parentElement = null;
  }

  contains(other) {
    let cur = other;
    while (cur) {
      if (cur === this) return true;
      cur = cur.parentElement;
    }
    return false;
  }

  cloneNode(deep = false) {
    const copy = new MockElement(this.tagName, this.ownerDocument);
    copy._text = this._text;
    copy.value = this.value;
    copy.tabIndex = this.tabIndex;
    for (const [k, v] of this.attributes.entries()) {
      copy.attributes.set(k, v);
    }
    if (deep) {
      for (const child of this.children) {
        copy.append(child.cloneNode(true));
      }
    }
    return copy;
  }

  matches(selector) {
    return matchesSimpleSelector(this, selector);
  }

  closest(selector) {
    let cur = this;
    while (cur) {
      if (cur.matches(selector)) return cur;
      cur = cur.parentElement;
    }
    return null;
  }

  querySelectorAll(selector) {
    const out = [];
    const visit = (node) => {
      for (const child of node.children) {
        if (child.matches(selector)) out.push(child);
        visit(child);
      }
    };
    visit(this);
    return out;
  }

  querySelector(selector) {
    return this.querySelectorAll(selector)[0] || null;
  }

  focus(opts) {
    const prev = this.ownerDocument.activeElement;
    this.focusCalls.push(opts ?? null);
    this.focusHiddenAtCall.push(this.hidden);
    this.ownerDocument.activeElement = this;
    if (prev && prev !== this && typeof prev.dispatchEvent === "function") {
      prev.dispatchEvent(new MockEvent("blur", { bubbles: false }));
    }
  }

  select() {
    this.selectionRange = [0, this.value.length];
  }

  setSelectionRange(start, end) {
    this.selectionRange = [start, end];
  }

  scrollIntoView(opts) {
    this.scrollCalls.push(opts ?? null);
    this.scrollHiddenAtCall.push(this.hidden);
  }

  setPointerCapture(pointerId) {
    this._capturedPointers.add(pointerId);
  }

  hasPointerCapture(pointerId) {
    return this._capturedPointers.has(pointerId);
  }

  releasePointerCapture(pointerId) {
    this._capturedPointers.delete(pointerId);
  }

  dispatchEvent(event) {
    if (!event.target) event.target = this;
    let cur = this;
    while (cur) {
      cur._invokeListeners(event);
      if (!event.bubbles) break;
      cur = cur.parentElement;
    }
    if (event.bubbles && this.ownerDocument) {
      this.ownerDocument._invokeListeners(event);
      this.ownerDocument._window?._invokeListeners(event);
    }
    return !event.defaultPrevented;
  }
}

class MockDocument extends MockEventTarget {
  constructor(win) {
    super();
    this._window = win;
    this.readyState = "complete";
    this.hidden = false;
    this.documentElement = new MockElement("html", this);
    this.head = new MockElement("head", this);
    this.body = new MockElement("body", this);
    this.documentElement.append(this.head, this.body);
    this.activeElement = this.body;
    this.execCommandHandler = () => false;
  }

  createElement(tag) {
    return new MockElement(tag, this);
  }

  getElementById(id) {
    const visit = (node) => {
      if (node.getAttribute("id") === id) return node;
      for (const child of node.children) {
        const hit = visit(child);
        if (hit) return hit;
      }
      return null;
    };
    return visit(this.documentElement);
  }

  querySelectorAll(selector) {
    const out = [];
    if (this.documentElement.matches(selector)) out.push(this.documentElement);
    out.push(...this.documentElement.querySelectorAll(selector));
    return out;
  }

  querySelector(selector) {
    return this.querySelectorAll(selector)[0] || null;
  }

  execCommand(cmd) {
    return this.execCommandHandler(cmd);
  }
}

function createHarness(options = {}) {
  const {
    platform = "MacIntel",
    userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)",
    darkMatches = false,
    reducedMotion = false,
    initialHash = "",
    initialDataTheme = "auto",
    storedTheme = null,
    storageThrows = false,
    readyState = "complete",
    clipboardWriteText = async () => {},
    clipboardAvailable = true,
    tablistDirection = "ltr",
  } = options;

  let nowMs = 0;
  let nextTimerId = 1;
  let nextRafId = 1;
  const timers = new Map();
  const rafs = new Map();

  const mediaQueries = new Map();
  function getMediaQuery(query) {
    let mq = mediaQueries.get(query);
    if (!mq) {
      const target = new MockEventTarget();
      mq = {
        media: query,
        matches:
          query === "(prefers-color-scheme: dark)"
            ? darkMatches
            : query === "(prefers-reduced-motion: reduce)"
              ? reducedMotion
              : false,
        addEventListener: target.addEventListener.bind(target),
        removeEventListener: target.removeEventListener.bind(target),
        setMatches(next) {
          this.matches = Boolean(next);
          target.dispatchEvent(new MockEvent("change", { matches: this.matches, media: query }));
        },
      };
      mediaQueries.set(query, mq);
    }
    return mq;
  }

  const storageMap = new Map();
  if (storedTheme !== null) {
    storageMap.set("nocaps-theme", storedTheme);
  }
  const localStorage = {
    getItem(k) {
      if (storageThrows) throw new Error("storage blocked");
      return storageMap.has(k) ? storageMap.get(k) : null;
    },
    setItem(k, v) {
      if (storageThrows) throw new Error("storage blocked");
      storageMap.set(k, String(v));
    },
    removeItem(k) {
      if (storageThrows) throw new Error("storage blocked");
      storageMap.delete(k);
    },
  };

  const win = new MockEventTarget();
  const historyEntries = [initialHash];
  win.location = { hash: initialHash };
  win.history = {
    pushState(_state, _title, url) {
      const next = String(url ?? "");
      const hashIdx = next.indexOf("#");
      win.location.hash = hashIdx >= 0 ? next.slice(hashIdx) : "";
      historyEntries.push(win.location.hash);
    },
  };
  win.localStorage = localStorage;
  win.matchMedia = getMediaQuery;
  win.getComputedStyle = (el) => ({
    direction: el?.getAttribute("role") === "tablist" ? tablistDirection : "ltr",
  });
  win.setTimeout = (fn, delay = 0) => {
    const id = nextTimerId++;
    timers.set(id, { id, due: nowMs + Math.max(0, Number(delay) || 0), fn });
    return id;
  };
  win.clearTimeout = (id) => {
    timers.delete(id);
  };
  win.requestAnimationFrame = (fn) => {
    const id = nextRafId++;
    rafs.set(id, fn);
    return id;
  };
  win.cancelAnimationFrame = (id) => {
    rafs.delete(id);
  };

  const doc = new MockDocument(win);
  doc.readyState = readyState;
  if (initialDataTheme !== null) {
    doc.documentElement.dataset.theme = initialDataTheme;
  }

  const colorSchemeMeta = doc.createElement("meta");
  colorSchemeMeta.setAttribute("name", "color-scheme");
  colorSchemeMeta.setAttribute("content", "light dark");
  doc.head.append(colorSchemeMeta);

  // Theme toggle
  const themeToggle = doc.createElement("button");
  themeToggle.setAttribute("data-theme-toggle", "");
  const themeLabel = doc.createElement("span");
  themeLabel.setAttribute("data-theme-label", "");
  themeLabel.textContent = "Auto";
  themeToggle.append(themeLabel);
  doc.body.append(themeToggle);

  // Copy button
  const copyBtn = doc.createElement("button");
  copyBtn.setAttribute("data-copy-text", "brew install --cask phucisstupid/tap/nocaps");
  copyBtn.setAttribute("aria-label", "Copy Homebrew install command");
  const copyLabel = doc.createElement("span");
  copyLabel.setAttribute("data-copy-label", "");
  copyLabel.textContent = "Copy";
  copyBtn.append(copyLabel);
  doc.body.append(copyBtn);

  // OS tabs
  const installSection = doc.createElement("section");
  installSection.id = "install";
  const osTabs = doc.createElement("div");
  osTabs.setAttribute("data-os-tabs", "");
  const tablist = doc.createElement("div");
  tablist.setAttribute("role", "tablist");

  const tabMac = doc.createElement("button");
  tabMac.id = "install-macos";
  tabMac.setAttribute("role", "tab");
  tabMac.setAttribute("data-os-tab", "macos");
  tabMac.setAttribute("aria-selected", "true");

  const tabWin = doc.createElement("button");
  tabWin.id = "install-windows";
  tabWin.setAttribute("role", "tab");
  tabWin.setAttribute("data-os-tab", "windows");
  tabWin.setAttribute("aria-selected", "false");
  tabWin.tabIndex = -1;
  tablist.append(tabMac, tabWin);

  const panelMac = doc.createElement("div");
  panelMac.id = "panel-macos";
  panelMac.setAttribute("role", "tabpanel");
  panelMac.setAttribute("data-os-panel", "macos");
  panelMac.setAttribute("tabindex", "-1");

  const panelWin = doc.createElement("div");
  panelWin.id = "panel-windows";
  panelWin.setAttribute("role", "tabpanel");
  panelWin.setAttribute("data-os-panel", "windows");
  panelWin.setAttribute("tabindex", "-1");
  panelWin.setAttribute("hidden", "until-found");

  const panelWinInner = doc.createElement("div");
  panelWinInner.id = "windows-details";
  panelWin.append(panelWinInner);

  osTabs.append(tablist, panelMac, panelWin);
  installSection.append(osTabs);

  const playgroundEl = doc.createElement("div");
  playgroundEl.id = "playground";

  const heroWinLink = doc.createElement("a");
  heroWinLink.setAttribute("href", "#panel-windows");
  const panelMacLink = doc.createElement("a");
  panelMacLink.setAttribute("href", "#panel-macos");
  const innerWinLink = doc.createElement("a");
  innerWinLink.setAttribute("href", "#windows-details");
  const winHashLink = doc.createElement("a");
  winHashLink.setAttribute("href", "#install-windows");
  const fallbackWinLink = doc.createElement("a");
  fallbackWinLink.setAttribute("href", "#windows");
  const playgroundLink = doc.createElement("a");
  playgroundLink.setAttribute("href", "#playground");
  doc.body.append(
    heroWinLink,
    panelMacLink,
    innerWinLink,
    winHashLink,
    fallbackWinLink,
    playgroundLink,
    playgroundEl,
    installSection,
  );

  // Simulator
  const simulator = doc.createElement("div");
  simulator.setAttribute("data-simulator", "");
  simulator.setAttribute("data-state", "idle");

  const stateEl = doc.createElement("span");
  stateEl.setAttribute("data-sim-state", "");
  stateEl.textContent = "Idle";

  const timerEl = doc.createElement("output");
  timerEl.setAttribute("data-sim-timer", "");
  timerEl.textContent = "0 ms";

  const capslockBtn = doc.createElement("button");
  capslockBtn.setAttribute("data-sim-capslock", "");
  capslockBtn.setAttribute("data-pressed", "false");
  capslockBtn.setAttribute("aria-pressed", "false");

  const chordButtons = new Map();
  for (const ch of ["c", "w", "a", "e", "["]) {
    const btn = doc.createElement("button");
    btn.setAttribute("data-sim-chord", ch);
    chordButtons.set(ch, btn);
    simulator.append(btn);
  }

  const progressEl = doc.createElement("div");
  progressEl.setAttribute("role", "progressbar");
  progressEl.setAttribute("aria-valuenow", "0");
  progressEl.setAttribute("data-sim-progress", "");

  const outputEl = doc.createElement("div");
  outputEl.setAttribute("data-sim-output", "");
  outputEl.textContent = "Ready";

  const demoButtons = new Map();
  for (const kind of ["tap", "hold", "chord"]) {
    const btn = doc.createElement("button");
    btn.setAttribute("data-sim-demo", kind);
    demoButtons.set(kind, btn);
    simulator.append(btn);
  }

  const clearBtn = doc.createElement("button");
  clearBtn.setAttribute("data-sim-clear", "");
  clearBtn.textContent = "Clear";

  const logEl = doc.createElement("ol");
  logEl.setAttribute("data-sim-log", "");

  simulator.append(stateEl, timerEl, capslockBtn, progressEl, outputEl, clearBtn, logEl);
  doc.body.append(simulator);

  const nav = {
    platform,
    userAgent,
    clipboard: clipboardAvailable ? { writeText: clipboardWriteText } : undefined,
  };
  const perf = { now: () => nowMs };

  function advance(ms) {
    const target = nowMs + ms;
    while (true) {
      let next = null;
      for (const entry of timers.values()) {
        if (entry.due <= target && (!next || entry.due < next.due || (entry.due === next.due && entry.id < next.id))) {
          next = entry;
        }
      }
      if (!next) break;
      timers.delete(next.id);
      nowMs = next.due;
      next.fn();
    }
    nowMs = target;
  }

  function flushRaf() {
    const batch = [...rafs.values()];
    rafs.clear();
    for (const fn of batch) {
      fn(nowMs);
    }
  }

  return {
    win,
    doc,
    nav,
    perf,
    storageMap,
    historyEntries,
    getMediaQuery,
    setNow(ms) {
      nowMs = ms;
    },
    advance,
    flushRaf,
    els: {
      colorSchemeMeta,
      themeToggle,
      themeLabel,
      copyBtn,
      copyLabel,
      installSection,
      tablist,
      tabMac,
      tabWin,
      panelMac,
      panelWin,
      panelWinInner,
      heroWinLink,
      panelMacLink,
      innerWinLink,
      winHashLink,
      fallbackWinLink,
      playgroundEl,
      playgroundLink,
      simulator,
      stateEl,
      timerEl,
      capslockBtn,
      chordButtons,
      progressEl,
      outputEl,
      demoButtons,
      clearBtn,
      logEl,
    },
  };
}

async function withEnv(options, testFn) {
  const env = createHarness(options);
  const prevDescriptors = new Map();
  const globals = {
    window: env.win,
    document: env.doc,
    navigator: env.nav,
    performance: env.perf,
  };
  for (const [name, value] of Object.entries(globals)) {
    prevDescriptors.set(name, Object.getOwnPropertyDescriptor(globalThis, name));
    Object.defineProperty(globalThis, name, {
      value,
      configurable: true,
      writable: true,
    });
  }
  try {
    await importFreshApp();
    await testFn(env);
  } finally {
    for (const [name, desc] of prevDescriptors.entries()) {
      if (desc) {
        Object.defineProperty(globalThis, name, desc);
      } else {
        delete globalThis[name];
      }
    }
  }
}

/* -------------------------------------------------------------------------- */
/* 3. Theme toggle tests                                                      */
/* -------------------------------------------------------------------------- */

await withEnv({ darkMatches: false }, async ({ win, doc, storageMap, getMediaQuery, els }) => {
  assert.equal(doc.documentElement.dataset.theme, "auto");
  assert.equal(els.colorSchemeMeta.getAttribute("content"), "light dark");
  assert.equal(els.themeToggle.dataset.resolvedTheme, "light");
  assert.equal(els.themeLabel.textContent, "Light");
  assert.equal(els.themeToggle.getAttribute("aria-label"), "Light theme — switch to dark");

  // Toggle auto (light) -> explicit dark.
  els.themeToggle.dispatchEvent(new MockEvent("click", { bubbles: true }));
  assert.equal(doc.documentElement.dataset.theme, "dark");
  assert.equal(storageMap.get("nocaps-theme"), "dark");
  assert.equal(els.colorSchemeMeta.getAttribute("content"), "dark");
  assert.equal(els.themeLabel.textContent, "Dark");
  assert.equal(els.themeToggle.getAttribute("aria-label"), "Dark theme — switch to light");

  // Explicit pin survives OS theme changes.
  const darkMQ = getMediaQuery("(prefers-color-scheme: dark)");
  darkMQ.setMatches(true);
  assert.equal(doc.documentElement.dataset.theme, "dark");
  darkMQ.setMatches(false);
  assert.equal(doc.documentElement.dataset.theme, "dark");

  // Toggling back to system theme returns to auto and removes persisted key.
  els.themeToggle.dispatchEvent(new MockEvent("click", { bubbles: true }));
  assert.equal(doc.documentElement.dataset.theme, "auto");
  assert.equal(storageMap.has("nocaps-theme"), false);
  assert.equal(els.colorSchemeMeta.getAttribute("content"), "light dark");
  assert.equal(els.themeLabel.textContent, "Light");

  // While in auto, OS prefers-color-scheme changes update resolved label and aria-label.
  darkMQ.setMatches(true);
  assert.equal(doc.documentElement.dataset.theme, "auto");
  assert.equal(els.themeToggle.dataset.resolvedTheme, "dark");
  assert.equal(els.themeLabel.textContent, "Dark");
  assert.equal(els.themeToggle.getAttribute("aria-label"), "Dark theme — switch to light");

  // Cross-tab storage events sync explicit theme and storage clear back to auto.
  storageMap.set("nocaps-theme", "light");
  win.dispatchEvent(new MockEvent("storage", { key: "nocaps-theme" }));
  assert.equal(doc.documentElement.dataset.theme, "light");
  assert.equal(els.themeLabel.textContent, "Light");

  storageMap.clear();
  win.dispatchEvent(new MockEvent("storage", { key: null }));
  assert.equal(doc.documentElement.dataset.theme, "auto");
  assert.equal(els.themeToggle.dataset.resolvedTheme, "dark");
});

// Blocked localStorage falls back cleanly and respects inline data-theme.
await withEnv(
  { darkMatches: false, initialDataTheme: "dark", storageThrows: true },
  async ({ doc, els }) => {
    assert.equal(doc.documentElement.dataset.theme, "dark");
    assert.equal(els.themeLabel.textContent, "Dark");
    els.themeToggle.dispatchEvent(new MockEvent("click", { bubbles: true }));
    assert.equal(doc.documentElement.dataset.theme, "auto");
    assert.equal(els.themeLabel.textContent, "Light");
  },
);

/* -------------------------------------------------------------------------- */
/* 4. OS install tabs tests                                                   */
/* -------------------------------------------------------------------------- */

await withEnv({ platform: "MacIntel", initialHash: "" }, async ({ win, doc, historyEntries, els }) => {
  // macOS default selected on Mac platform.
  assert.equal(els.tabMac.getAttribute("aria-selected"), "true");
  assert.equal(els.tabMac.tabIndex, 0);
  assert.equal(els.tabWin.getAttribute("aria-selected"), "false");
  assert.equal(els.tabWin.tabIndex, -1);
  assert.equal(els.panelMac.hidden, false);
  assert.equal(els.panelWin.getAttribute("hidden"), "until-found");

  // Click switches to Windows tab and preserves hidden="until-found" on inactive panel.
  els.tabWin.dispatchEvent(new MockEvent("click", { bubbles: true }));
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(els.panelWin.hidden, false);
  assert.equal(els.panelMac.getAttribute("hidden"), "until-found");

  // Keyboard navigation: ArrowLeft, ArrowRight, End, Home.
  els.tabWin.focus();
  const arrowLeft = new MockEvent("keydown", { bubbles: true, key: "ArrowLeft" });
  els.tabWin.dispatchEvent(arrowLeft);
  assert.equal(arrowLeft.defaultPrevented, true);
  assert.equal(els.tabMac.getAttribute("aria-selected"), "true");
  assert.equal(doc.activeElement, els.tabMac);

  const arrowRight = new MockEvent("keydown", { bubbles: true, key: "ArrowRight" });
  els.tabMac.dispatchEvent(arrowRight);
  assert.equal(arrowRight.defaultPrevented, true);
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(doc.activeElement, els.tabWin);

  els.tabWin.dispatchEvent(new MockEvent("keydown", { bubbles: true, key: "Home" }));
  assert.equal(els.tabMac.getAttribute("aria-selected"), "true");
  assert.equal(doc.activeElement, els.tabMac);

  els.tabMac.dispatchEvent(new MockEvent("keydown", { bubbles: true, key: "End" }));
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(doc.activeElement, els.tabWin);

  // Hash navigation (#panel-macos while hidden reveals and scrolls it; already-visible skips redundant scroll).
  const macScrollsBefore = els.panelMac.scrollCalls.length;
  win.location.hash = "#panel-macos";
  win.dispatchEvent(new MockEvent("hashchange"));
  assert.equal(els.tabMac.getAttribute("aria-selected"), "true");
  assert.equal(els.panelMac.hidden, false);
  assert.equal(els.panelMac.scrollCalls.length, macScrollsBefore + 1);
  assert.deepEqual(els.panelMac.scrollCalls.at(-1), { behavior: "smooth" });
  assert.equal(els.panelMac.scrollHiddenAtCall.at(-1), false);

  // Repeat hashchange to already-visible #panel-macos does not double-scroll.
  win.dispatchEvent(new MockEvent("hashchange"));
  assert.equal(els.panelMac.scrollCalls.length, macScrollsBefore + 1);

  // Hashchange to hidden #panel-windows reveals it and scrolls it into view after unhiding.
  const winScrollsBefore = els.panelWin.scrollCalls.length;
  win.location.hash = "#panel-windows";
  win.dispatchEvent(new MockEvent("hashchange"));
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(els.panelWin.hidden, false);
  assert.equal(els.panelWin.scrollCalls.length, winScrollsBefore + 1);
  assert.deepEqual(els.panelWin.scrollCalls.at(-1), { behavior: "smooth" });
  assert.equal(els.panelWin.scrollHiddenAtCall.at(-1), false);

  // Hero CTA click to hidden #panel-windows prevents competing default navigation, activates Windows tab,
  // transfers keyboard focus with preventScroll after unhiding, scrolls #panel-windows ONCE, updates hash via pushState,
  // and resists duplicate hashchange.
  els.tabMac.dispatchEvent(new MockEvent("click", { bubbles: true }));
  assert.equal(els.tabMac.getAttribute("aria-selected"), "true");
  assert.equal(els.panelWin.getAttribute("hidden"), "until-found");
  const panelWinScrollsBeforeHero = els.panelWin.scrollCalls.length;
  const panelWinFocusBeforeHero = els.panelWin.focusCalls.length;
  els.heroWinLink.focus();
  const heroClick = new MockEvent("click", { bubbles: true, button: 0 });
  els.heroWinLink.dispatchEvent(heroClick);
  assert.equal(heroClick.defaultPrevented, true);
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(els.panelWin.hidden, false);
  assert.equal(doc.activeElement, els.panelWin);
  assert.equal(els.panelWin.focusCalls.length, panelWinFocusBeforeHero + 1);
  assert.deepEqual(els.panelWin.focusCalls.at(-1), { preventScroll: true });
  assert.equal(els.panelWin.focusHiddenAtCall.at(-1), false);
  assert.equal(els.panelWin.getAttribute("tabindex"), "-1");
  assert.equal(els.panelWin.scrollCalls.length, panelWinScrollsBeforeHero + 1);
  assert.deepEqual(els.panelWin.scrollCalls.at(-1), { behavior: "smooth" });
  assert.equal(els.panelWin.scrollHiddenAtCall.at(-1), false);
  assert.equal(win.location.hash, "#panel-windows");
  // Even if a hashchange fires afterwards, already-visible #panel-windows does not double-scroll.
  win.dispatchEvent(new MockEvent("hashchange"));
  assert.equal(els.panelWin.scrollCalls.length, panelWinScrollsBeforeHero + 1);

  // Clicking #panel-windows again when already active & at same hash focuses and scrolls once without pushing duplicate history.
  const historyCountBeforeRepeat = historyEntries.length;
  els.heroWinLink.focus();
  const repeatHeroClick = new MockEvent("click", { bubbles: true, button: 0 });
  els.heroWinLink.dispatchEvent(repeatHeroClick);
  assert.equal(repeatHeroClick.defaultPrevented, true);
  assert.equal(doc.activeElement, els.panelWin);
  assert.deepEqual(els.panelWin.focusCalls.at(-1), { preventScroll: true });
  assert.equal(els.panelWin.scrollCalls.length, panelWinScrollsBeforeHero + 2);
  assert.equal(historyEntries.length, historyCountBeforeRepeat);

  // Clicking #panel-macos while hidden switches to macOS, focuses #panel-macos, scrolls once, and updates hash.
  const panelMacScrollsBeforeLink = els.panelMac.scrollCalls.length;
  const panelMacFocusBeforeLink = els.panelMac.focusCalls.length;
  els.panelMacLink.focus();
  const macLinkClick = new MockEvent("click", { bubbles: true, button: 0 });
  els.panelMacLink.dispatchEvent(macLinkClick);
  assert.equal(macLinkClick.defaultPrevented, true);
  assert.equal(els.tabMac.getAttribute("aria-selected"), "true");
  assert.equal(els.panelMac.hidden, false);
  assert.equal(doc.activeElement, els.panelMac);
  assert.equal(els.panelMac.focusCalls.length, panelMacFocusBeforeLink + 1);
  assert.deepEqual(els.panelMac.focusCalls.at(-1), { preventScroll: true });
  assert.equal(els.panelMac.focusHiddenAtCall.at(-1), false);
  assert.equal(els.panelMac.getAttribute("tabindex"), "-1");
  assert.equal(els.panelWin.getAttribute("tabindex"), "-1", "static tabindex=-1 on .os-panel persists across blur");
  assert.equal(els.panelMac.scrollCalls.length, panelMacScrollsBeforeLink + 1);
  assert.deepEqual(els.panelMac.scrollCalls.at(-1), { behavior: "smooth" });
  assert.equal(els.panelMac.scrollHiddenAtCall.at(-1), false);
  assert.equal(win.location.hash, "#panel-macos");

  // Clicking an inner anchor (#windows-details) inside hidden #panel-windows reveals panel, focuses inner target
  // with transient tabindex="-1" + preventScroll, scrolls inner target once, and removes transient tabindex on blur.
  const innerScrollsBefore = els.panelWinInner.scrollCalls.length;
  const innerFocusBefore = els.panelWinInner.focusCalls.length;
  const panelWinScrollsBeforeInner = els.panelWin.scrollCalls.length;
  assert.equal(els.panelWinInner.hasAttribute("tabindex"), false);
  els.innerWinLink.focus();
  const innerClick = new MockEvent("click", { bubbles: true, button: 0 });
  els.innerWinLink.dispatchEvent(innerClick);
  assert.equal(innerClick.defaultPrevented, true);
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(els.panelWin.hidden, false);
  assert.equal(doc.activeElement, els.panelWinInner);
  assert.equal(els.panelWinInner.focusCalls.length, innerFocusBefore + 1);
  assert.deepEqual(els.panelWinInner.focusCalls.at(-1), { preventScroll: true });
  assert.equal(els.panelWinInner.getAttribute("tabindex"), "-1");
  assert.equal(els.panelWinInner.scrollCalls.length, innerScrollsBefore + 1);
  assert.deepEqual(els.panelWinInner.scrollCalls.at(-1), { behavior: "smooth" });
  assert.equal(els.panelWin.scrollCalls.length, panelWinScrollsBeforeInner);
  assert.equal(win.location.hash, "#windows-details");

  // Clicking visible tab anchor (#install-windows) selects tab, transfers focus with preventScroll while preserving
  // tabIndex=0 (natively focusable), cleans up previous transient tabindex, updates hash, and scrolls tab once.
  els.tabMac.dispatchEvent(new MockEvent("click", { bubbles: true }));
  assert.equal(els.tabMac.getAttribute("aria-selected"), "true");
  const winScrollsBeforeTabLink = els.panelWin.scrollCalls.length;
  const tabScrollsBeforeTabLink = els.tabWin.scrollCalls.length;
  const tabFocusBeforeTabLink = els.tabWin.focusCalls.length;
  els.winHashLink.focus();
  assert.equal(els.panelWinInner.hasAttribute("tabindex"), false, "transient tabindex=-1 must be cleaned up on blur");
  const tabLinkClick = new MockEvent("click", { bubbles: true, button: 0 });
  els.winHashLink.dispatchEvent(tabLinkClick);
  assert.equal(tabLinkClick.defaultPrevented, true);
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(els.tabWin.tabIndex, 0);
  assert.equal(els.tabWin.getAttribute("tabindex"), null, "natively focusable button must not get tabindex=-1");
  assert.equal(doc.activeElement, els.tabWin);
  assert.equal(els.tabWin.focusCalls.length, tabFocusBeforeTabLink + 1);
  assert.deepEqual(els.tabWin.focusCalls.at(-1), { preventScroll: true });
  assert.equal(els.panelWin.hidden, false);
  assert.equal(els.panelWin.scrollCalls.length, winScrollsBeforeTabLink);
  assert.equal(els.tabWin.scrollCalls.length, tabScrollsBeforeTabLink + 1);
  assert.equal(win.location.hash, "#install-windows");

  // Clicking fallback OS hash (#windows, no matching id) activates Windows tab, focuses #install with preventScroll,
  // scrolls #install once, and cleans up transient tabindex on blur.
  els.tabMac.dispatchEvent(new MockEvent("click", { bubbles: true }));
  const installScrollsBeforeFallback = els.installSection.scrollCalls.length;
  const installFocusBeforeFallback = els.installSection.focusCalls.length;
  els.fallbackWinLink.focus();
  const fallbackClick = new MockEvent("click", { bubbles: true, button: 0 });
  els.fallbackWinLink.dispatchEvent(fallbackClick);
  assert.equal(fallbackClick.defaultPrevented, true);
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(doc.activeElement, els.installSection);
  assert.equal(els.installSection.focusCalls.length, installFocusBeforeFallback + 1);
  assert.deepEqual(els.installSection.focusCalls.at(-1), { preventScroll: true });
  assert.equal(els.installSection.getAttribute("tabindex"), "-1");
  assert.equal(els.installSection.scrollCalls.length, installScrollsBeforeFallback + 1);
  assert.equal(win.location.hash, "#windows");
  els.tabWin.focus();
  assert.equal(els.installSection.hasAttribute("tabindex"), false);

  // Modifier-key clicks on OS links and unrelated #playground links are left to native browser navigation.
  const metaHeroClick = new MockEvent("click", { bubbles: true, button: 0, metaKey: true });
  els.heroWinLink.dispatchEvent(metaHeroClick);
  assert.equal(metaHeroClick.defaultPrevented, false);

  const playgroundClick = new MockEvent("click", { bubbles: true, button: 0 });
  els.playgroundLink.dispatchEvent(playgroundClick);
  assert.equal(playgroundClick.defaultPrevented, false);
  assert.equal(els.playgroundEl.scrollCalls.length, 0);

  // Missing target hash (#macos) selects tab and scrolls #install fallback into view.
  const prevScrolls = els.installSection.scrollCalls.length;
  win.location.hash = "#macos";
  win.dispatchEvent(new MockEvent("hashchange"));
  assert.equal(els.tabMac.getAttribute("aria-selected"), "true");
  assert.equal(els.installSection.scrollCalls.length, prevScrolls + 1);

  // Find-in-Page beforematch on hidden="until-found" panel syncs active tab.
  els.panelWin.dispatchEvent(new MockEvent("beforematch"));
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(els.panelWin.hidden, false);
  assert.equal(els.panelMac.getAttribute("hidden"), "until-found");
});

// Fresh Mac page load: clicking hero #panel-windows updates history once, switches tab, focuses #panel-windows,
// single scroll, no double scroll.
await withEnv({ platform: "MacIntel", initialHash: "" }, async ({ win, doc, historyEntries, els }) => {
  assert.equal(els.tabMac.getAttribute("aria-selected"), "true");
  assert.equal(els.panelWin.getAttribute("hidden"), "until-found");
  assert.equal(els.panelWin.scrollCalls.length, 0);
  els.heroWinLink.focus();
  const click = new MockEvent("click", { bubbles: true, button: 0 });
  els.heroWinLink.dispatchEvent(click);
  assert.equal(click.defaultPrevented, true);
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(els.panelWin.hidden, false);
  assert.equal(doc.activeElement, els.panelWin);
  assert.equal(els.panelWin.focusCalls.length, 1);
  assert.deepEqual(els.panelWin.focusCalls[0], { preventScroll: true });
  assert.equal(els.panelWin.focusHiddenAtCall[0], false);
  assert.equal(els.panelWin.scrollCalls.length, 1);
  assert.deepEqual(els.panelWin.scrollCalls[0], { behavior: "smooth" });
  assert.equal(els.panelWin.scrollHiddenAtCall[0], false);
  assert.equal(win.location.hash, "#panel-windows");
  assert.deepEqual(historyEntries, ["", "#panel-windows"]);
  // Repeat click at same hash scrolls once more without adding a duplicate history entry.
  els.heroWinLink.dispatchEvent(new MockEvent("click", { bubbles: true, button: 0 }));
  assert.equal(els.panelWin.scrollCalls.length, 2);
  assert.equal(els.panelWin.focusCalls.length, 2);
  assert.deepEqual(historyEntries, ["", "#panel-windows"]);
});
// Initial hash #panel-windows unhides #panel-windows and scrolls it into view (for browsers without hidden="until-found").
await withEnv({ platform: "MacIntel", initialHash: "#panel-windows" }, async ({ els }) => {
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(els.panelWin.hidden, false);
  assert.equal(els.panelWin.scrollCalls.length, 1);
  assert.deepEqual(els.panelWin.scrollCalls[0], { behavior: "auto" });
  assert.equal(els.panelWin.scrollHiddenAtCall[0], false);
  assert.equal(els.installSection.scrollCalls.length, 0);
});
// Initial deep-link hash to an inner anchor (#windows-details) inside hidden #panel-windows reveals panel and scrolls target once.
await withEnv({ platform: "MacIntel", initialHash: "#windows-details" }, async ({ els }) => {
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(els.panelWin.hidden, false);
  assert.equal(els.panelWinInner.scrollCalls.length, 1);
  assert.deepEqual(els.panelWinInner.scrollCalls[0], { behavior: "auto" });
  assert.equal(els.panelWin.scrollCalls.length, 0);
});
// Initial hash #panel-macos is already visible in HTML and does not trigger redundant scrollIntoView.
await withEnv({ platform: "MacIntel", initialHash: "#panel-macos" }, async ({ els }) => {
  assert.equal(els.tabMac.getAttribute("aria-selected"), "true");
  assert.equal(els.panelMac.hidden, false);
  assert.equal(els.panelMac.scrollCalls.length, 0);
});
// Reduced-motion hashchange to hidden #panel-windows scrolls with behavior: "auto".
await withEnv({ platform: "MacIntel", initialHash: "", reducedMotion: true }, async ({ win, els }) => {
  assert.equal(els.panelWin.getAttribute("hidden"), "until-found");
  win.location.hash = "#panel-windows";
  win.dispatchEvent(new MockEvent("hashchange"));
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(els.panelWin.hidden, false);
  assert.equal(els.panelWin.scrollCalls.length, 1);
  assert.deepEqual(els.panelWin.scrollCalls[0], { behavior: "auto" });
  assert.equal(els.panelWin.scrollHiddenAtCall[0], false);
});
// Initial hash #install-windows overrides macOS platform detection; Windows UA selects Windows; RTL flips arrows.
await withEnv({ platform: "MacIntel", initialHash: "#install-windows" }, async ({ els }) => {
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(els.panelWin.hidden, false);
  assert.equal(els.panelWin.scrollCalls.length, 0);
});
await withEnv({ platform: "Win32", userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64)" }, async ({ els }) => {
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(els.panelWin.hidden, false);
});
await withEnv({ platform: "MacIntel", tablistDirection: "rtl" }, async ({ doc, els }) => {
  assert.equal(els.tabMac.getAttribute("aria-selected"), "true");
  els.tabMac.focus();
  els.tabMac.dispatchEvent(new MockEvent("keydown", { bubbles: true, key: "ArrowLeft" }));
  assert.equal(els.tabWin.getAttribute("aria-selected"), "true");
  assert.equal(doc.activeElement, els.tabWin);
  els.tabWin.dispatchEvent(new MockEvent("keydown", { bubbles: true, key: "ArrowRight" }));
  assert.equal(els.tabMac.getAttribute("aria-selected"), "true");
  assert.equal(doc.activeElement, els.tabMac);
});

/* -------------------------------------------------------------------------- */
/* 5. Copy button tests                                                       */
/* -------------------------------------------------------------------------- */

{
  const copied = [];
  await withEnv(
    {
      clipboardWriteText: async (text) => {
        copied.push(text);
      },
    },
    async ({ doc, advance, flushRaf, els }) => {
      els.copyLabel.dispatchEvent(new MockEvent("click", { bubbles: true }));
      await Promise.resolve();
      await Promise.resolve();

      assert.deepEqual(copied, ["brew install --cask phucisstupid/tap/nocaps"]);
      assert.equal(els.copyBtn.dataset.copied, "true");
      assert.equal(els.copyLabel.textContent, "Copied");
      assert.equal(els.copyBtn.getAttribute("aria-label"), "Copied");

      flushRaf();
      const liveRegion = doc.querySelector("[data-copy-live]");
      assert.ok(liveRegion);
      assert.equal(liveRegion.textContent, "Copied to clipboard");

      // Feedback resets after 1800 ms.
      advance(1800);
      assert.equal(els.copyBtn.dataset.copied, undefined);
      assert.equal(els.copyLabel.textContent, "Copy");
      assert.equal(els.copyBtn.getAttribute("aria-label"), "Copy Homebrew install command");

      // Repeated copy appends NBSP for screen-reader re-announcement.
      els.copyBtn.dispatchEvent(new MockEvent("click", { bubbles: true }));
      await Promise.resolve();
      await Promise.resolve();
      flushRaf();
      assert.equal(liveRegion.textContent, "Copied to clipboard\u00A0");
    },
  );
}

// Clipboard rejection falls back to legacyCopyText and restores focus; execCommand false marks failed.
{
  const execCopies = [];
  await withEnv(
    {
      clipboardWriteText: async () => {
        throw new Error("clipboard denied");
      },
    },
    async ({ doc, advance, els }) => {
      els.copyBtn.focus();
      doc.execCommandHandler = (cmd) => {
        assert.equal(cmd, "copy");
        const textarea = doc.body.querySelector("textarea");
        assert.ok(textarea, "legacy fallback must mount a temporary textarea");
        execCopies.push(textarea.value);
        return true;
      };

      els.copyBtn.dispatchEvent(new MockEvent("click", { bubbles: true }));
      await Promise.resolve();
      await Promise.resolve();
      assert.deepEqual(execCopies, ["brew install --cask phucisstupid/tap/nocaps"]);
      assert.equal(doc.body.querySelector("textarea"), null, "temporary textarea must be removed");
      assert.equal(doc.activeElement, els.copyBtn, "previous focus must be restored");
      assert.equal(els.copyBtn.dataset.copied, "true");

      // Failure path when both navigator.clipboard and execCommand fail.
      doc.execCommandHandler = () => false;
      els.copyBtn.dispatchEvent(new MockEvent("click", { bubbles: true }));
      await Promise.resolve();
      await Promise.resolve();
      assert.equal(els.copyBtn.dataset.failed, "true");
      assert.equal(els.copyLabel.textContent, "Copy failed");
      advance(1800);
      assert.equal(els.copyBtn.dataset.failed, undefined);
      assert.equal(els.copyLabel.textContent, "Copy");
    },
  );
}

/* -------------------------------------------------------------------------- */
/* 6. Interactive simulator tests                                             */
/* -------------------------------------------------------------------------- */

await withEnv({ readyState: "loading" }, async ({ win, doc, setNow, advance, flushRaf, els }) => {
  // Boot waits for DOMContentLoaded when readyState === 'loading'.
  assert.equal(els.timerEl.hasAttribute("aria-live"), false);
  doc.readyState = "interactive";
  doc.dispatchEvent(new MockEvent("DOMContentLoaded"));
  assert.equal(els.timerEl.getAttribute("aria-live"), "off");
  assert.equal(els.simulator.dataset.state, "idle");

  // (a) Pointer tap < 180 ms -> Escape.
  setNow(1000);
  els.capslockBtn.dispatchEvent(
    new MockEvent("pointerdown", { bubbles: true, pointerId: 1, pointerType: "mouse", button: 0 }),
  );
  assert.equal(els.simulator.dataset.state, "pending");
  assert.equal(els.capslockBtn.getAttribute("aria-pressed"), "true");
  assert.equal(els.outputEl.textContent, "Pending…");

  advance(75);
  flushRaf();
  els.capslockBtn.dispatchEvent(
    new MockEvent("pointerup", { bubbles: true, pointerId: 1, pointerType: "mouse", button: 0 }),
  );
  assert.equal(els.simulator.dataset.state, "escape");
  assert.equal(els.stateEl.textContent, "Escape tapped");
  assert.equal(els.outputEl.textContent, "⎋ Escape");
  assert.equal(els.timerEl.textContent, "75 ms");
  assert.equal(els.capslockBtn.getAttribute("aria-pressed"), "false");
  assert.equal(els.logEl.children.length, 1);
  assert.equal(els.logEl.children[0].dataset.simKind, "escape");
  assert.match(els.logEl.children[0].textContent, /Escape.*tapped 75 ms/);
  // Trailing synthetic click after pointerup is suppressed (no duplicate tap demo).
  els.capslockBtn.dispatchEvent(new MockEvent("click", { bubbles: true }));
  assert.equal(els.logEl.children.length, 1);

  // (b) Hold >= 180 ms -> Control (including sub-threshold 179.6 ms floor check).
  advance(200);
  els.capslockBtn.dispatchEvent(
    new MockEvent("pointerdown", { bubbles: true, pointerId: 2, pointerType: "mouse", button: 0 }),
  );
  setNow(1000 + 75 + 200 + 179.6);
  flushRaf();
  assert.equal(els.simulator.dataset.state, "pending");
  assert.equal(els.timerEl.textContent, "179 ms");
  assert.equal(els.progressEl.getAttribute("aria-valuenow"), "179");
  setNow(1000 + 75 + 200);
  advance(180);
  assert.equal(els.simulator.dataset.state, "control");
  assert.equal(els.stateEl.textContent, "Control held");
  assert.equal(els.outputEl.textContent, "⌃ Control");
  assert.equal(els.progressEl.getAttribute("aria-valuenow"), "180");

  advance(140);
  els.capslockBtn.dispatchEvent(
    new MockEvent("pointerup", { bubbles: true, pointerId: 2, pointerType: "mouse", button: 0 }),
  );
  assert.equal(els.simulator.dataset.state, "control");
  assert.equal(els.stateEl.textContent, "Held Control");
  assert.equal(els.timerEl.textContent, "320 ms");
  assert.equal(els.logEl.children[0].dataset.simKind, "control");
  assert.match(els.logEl.children[0].textContent, /Control.*held 320 ms/);

  // (c) Instant chord promotion via keyboard Space + C / [ well under 180 ms.
  advance(200);
  els.capslockBtn.focus();
  const spaceDown = new MockEvent("keydown", { bubbles: true, key: " ", code: "Space" });
  win.dispatchEvent(spaceDown);
  assert.equal(spaceDown.defaultPrevented, true);
  assert.equal(els.simulator.dataset.state, "pending");

  advance(45);
  const cDown = new MockEvent("keydown", { bubbles: true, key: "c", code: "KeyC" });
  win.dispatchEvent(cDown);
  assert.equal(cDown.defaultPrevented, true);
  assert.equal(els.simulator.dataset.state, "chord");
  assert.equal(els.stateEl.textContent, "Instant chord");
  assert.equal(els.outputEl.textContent, "⌃C");
  assert.equal(els.timerEl.textContent, "45 ms");
  assert.equal(els.chordButtons.get("c").dataset.active, "true");
  assert.match(els.logEl.children[0].textContent, /⌃C.*instant chord at 45 ms/);

  const bracketDown = new MockEvent("keydown", { bubbles: true, key: "[", code: "BracketLeft" });
  win.dispatchEvent(bracketDown);
  assert.equal(bracketDown.defaultPrevented, true);
  assert.equal(els.outputEl.textContent, "⌃[");

  const logCountBeforeRelease = els.logEl.children.length;
  advance(80);
  const spaceUp = new MockEvent("keyup", { bubbles: true, key: " ", code: "Space" });
  win.dispatchEvent(spaceUp);
  assert.equal(spaceUp.defaultPrevented, true);
  assert.equal(els.logEl.children.length, logCountBeforeRelease, "releasing after chord must not emit Escape or duplicate Control");

  // (d) Preset demo interruption at high clock timestamp produces accurate live elapsed time (no bogus timestamps).
  els.clearBtn.dispatchEvent(new MockEvent("click", { bubbles: true }));
  assert.equal(els.simulator.dataset.state, "idle");
  assert.equal(els.logEl.children.length, 0);

  setNow(50000);
  els.demoButtons.get("hold").dispatchEvent(new MockEvent("click", { bubbles: true }));
  assert.equal(els.demoButtons.get("hold").dataset.running, "true");
  assert.equal(els.simulator.dataset.state, "pending");

  advance(50);
  els.capslockBtn.dispatchEvent(
    new MockEvent("pointerdown", { bubbles: true, pointerId: 3, pointerType: "mouse", button: 0 }),
  );
  assert.equal(els.demoButtons.get("hold").dataset.running, undefined);
  advance(60);
  els.capslockBtn.dispatchEvent(
    new MockEvent("pointerup", { bubbles: true, pointerId: 3, pointerType: "mouse", button: 0 }),
  );
  assert.equal(els.simulator.dataset.state, "escape");
  assert.equal(els.outputEl.textContent, "⎋ Escape");
  assert.equal(els.timerEl.textContent, "60 ms");
  assert.equal(els.logEl.children.length, 1);
  assert.match(els.logEl.children[0].textContent, /Escape.*tapped 60 ms/);

  // Cancelled demo timers must not fire later.
  advance(500);
  assert.equal(els.logEl.children.length, 1);
  assert.equal(els.simulator.dataset.state, "escape");

  // (d2) Animated Hold >=180 ms preset demo stays synced across 179.6 ms -> 180 ms / 185 ms rAF before timeout.
  els.clearBtn.dispatchEvent(new MockEvent("click", { bubbles: true }));
  setNow(60000);
  els.demoButtons.get("hold").dispatchEvent(new MockEvent("click", { bubbles: true }));
  assert.equal(els.demoButtons.get("hold").dataset.running, "true");
  assert.equal(els.simulator.dataset.state, "pending");
  assert.equal(els.timerEl.textContent, "0 ms");
  assert.equal(els.progressEl.getAttribute("aria-valuenow"), "0");

  // Sub-threshold rAF at 179.6 ms must floor to 179 ms and never show aria-valuenow="180" while pending.
  setNow(60179.6);
  flushRaf();
  assert.equal(els.simulator.dataset.state, "pending");
  assert.equal(els.stateEl.textContent, "Pending");
  assert.equal(els.outputEl.textContent, "Pending…");
  assert.equal(els.timerEl.textContent, "179 ms");
  assert.equal(els.progressEl.getAttribute("aria-valuenow"), "179");

  // rAF crossing 180 ms BEFORE the 180 ms timeout fires promotes cleanly in-frame.
  setNow(60180);
  flushRaf();
  assert.equal(els.simulator.dataset.state, "control");
  assert.equal(els.stateEl.textContent, "Control held");
  assert.equal(els.outputEl.textContent, "⌃ Control");
  assert.equal(els.timerEl.textContent, "180 ms");
  assert.equal(els.progressEl.getAttribute("aria-valuenow"), "180");
  assert.equal(els.logEl.children.length, 0);

  // Subsequent rAF at 185 ms (still before clamped 180 ms timeout) stays in control state.
  setNow(60185);
  flushRaf();
  assert.equal(els.simulator.dataset.state, "control");
  assert.equal(els.stateEl.textContent, "Control held");
  assert.equal(els.outputEl.textContent, "⌃ Control");
  assert.equal(els.timerEl.textContent, "185 ms");
  assert.equal(els.progressEl.getAttribute("aria-valuenow"), "180");
  assert.equal(els.logEl.children.length, 0);

  // Delayed 180 ms promotion timeout fires idempotently (no double-promotion, no timer regression).
  advance(0);
  assert.equal(els.simulator.dataset.state, "control");
  assert.equal(els.stateEl.textContent, "Control held");
  assert.equal(els.outputEl.textContent, "⌃ Control");
  assert.equal(els.timerEl.textContent, "185 ms");
  assert.equal(els.progressEl.getAttribute("aria-valuenow"), "180");
  assert.equal(els.logEl.children.length, 0);

  // Release timeout at 320 ms emits a single clean Control log entry.
  advance(135);
  assert.equal(els.demoButtons.get("hold").dataset.running, undefined);
  assert.equal(els.capslockBtn.getAttribute("aria-pressed"), "false");
  assert.equal(els.simulator.dataset.state, "control");
  assert.equal(els.stateEl.textContent, "Held Control");
  assert.equal(els.outputEl.textContent, "⌃ Control");
  assert.equal(els.timerEl.textContent, "320 ms");
  assert.equal(els.progressEl.getAttribute("aria-valuenow"), "180");
  assert.equal(els.logEl.children.length, 1);
  assert.equal(els.logEl.children[0].dataset.simKind, "control");
  assert.match(els.logEl.children[0].textContent, /⌃ Control.*held 320 ms/);

  // Direct jump from 179.6 ms to 185 ms before 180 ms timeout also promotes cleanly once.
  els.clearBtn.dispatchEvent(new MockEvent("click", { bubbles: true }));
  setNow(70000);
  els.demoButtons.get("hold").dispatchEvent(new MockEvent("click", { bubbles: true }));
  setNow(70179.6);
  flushRaf();
  assert.equal(els.simulator.dataset.state, "pending");
  assert.equal(els.timerEl.textContent, "179 ms");
  assert.equal(els.progressEl.getAttribute("aria-valuenow"), "179");
  setNow(70185);
  flushRaf();
  assert.equal(els.simulator.dataset.state, "control");
  assert.equal(els.stateEl.textContent, "Control held");
  assert.equal(els.outputEl.textContent, "⌃ Control");
  assert.equal(els.timerEl.textContent, "185 ms");
  assert.equal(els.progressEl.getAttribute("aria-valuenow"), "180");
  advance(135);
  assert.equal(els.demoButtons.get("hold").dataset.running, undefined);
  assert.equal(els.simulator.dataset.state, "control");
  assert.equal(els.stateEl.textContent, "Held Control");
  assert.equal(els.timerEl.textContent, "320 ms");
  assert.equal(els.logEl.children.length, 1);
  assert.match(els.logEl.children[0].textContent, /⌃ Control.*held 320 ms/);

  // (e) Bare Shift and Shift+Tab inside .simulator MUST NOT trigger a Caps Lock press.
  els.clearBtn.dispatchEvent(new MockEvent("click", { bubbles: true }));
  for (const targetEl of [els.clearBtn, els.demoButtons.get("tap"), els.chordButtons.get("c"), els.capslockBtn]) {
    targetEl.focus();
    const shiftDown = new MockEvent("keydown", { bubbles: true, key: "Shift", code: "ShiftLeft", shiftKey: true });
    win.dispatchEvent(shiftDown);
    assert.equal(shiftDown.defaultPrevented, false);
    assert.equal(els.simulator.dataset.state, "idle");
    assert.equal(els.capslockBtn.dataset.pressed, "false");

    const shiftTab = new MockEvent("keydown", { bubbles: true, key: "Tab", code: "Tab", shiftKey: true });
    win.dispatchEvent(shiftTab);
    assert.equal(shiftTab.defaultPrevented, false);
    assert.equal(els.simulator.dataset.state, "idle");

    const shiftUp = new MockEvent("keyup", { bubbles: true, key: "Shift", code: "ShiftLeft" });
    win.dispatchEvent(shiftUp);
    assert.equal(els.simulator.dataset.state, "idle");
    assert.equal(els.logEl.children.length, 0);
  }

  // Shift+Space on capslock button does not hijack native page-up scrolling; CapsLock on Clear does not trigger.
  els.capslockBtn.focus();
  const shiftSpace = new MockEvent("keydown", { bubbles: true, key: " ", code: "Space", shiftKey: true });
  win.dispatchEvent(shiftSpace);
  assert.equal(shiftSpace.defaultPrevented, false);
  assert.equal(els.simulator.dataset.state, "idle");

  els.clearBtn.focus();
  win.dispatchEvent(new MockEvent("keydown", { bubbles: true, key: "CapsLock", code: "CapsLock" }));
  assert.equal(els.simulator.dataset.state, "idle");

  // Focus and visibility safety release while holding Control.
  els.capslockBtn.focus();
  win.dispatchEvent(new MockEvent("keydown", { bubbles: true, key: "Enter", code: "Enter" }));
  advance(200);
  assert.equal(els.simulator.dataset.state, "control");
  win.dispatchEvent(new MockEvent("blur"));
  assert.equal(els.simulator.dataset.state, "idle");
  assert.equal(els.capslockBtn.getAttribute("aria-pressed"), "false");
  assert.match(els.logEl.children[0].textContent, /released safely \(focus lost\)/);

  els.capslockBtn.dispatchEvent(
    new MockEvent("pointerdown", { bubbles: true, pointerId: 4, pointerType: "mouse", button: 0 }),
  );
  advance(200);
  assert.equal(els.simulator.dataset.state, "control");
  doc.hidden = true;
  doc.dispatchEvent(new MockEvent("visibilitychange"));
  doc.hidden = false;
  assert.equal(els.simulator.dataset.state, "idle");
  assert.match(els.logEl.children[0].textContent, /released safely \(tab hidden\)/);

  // Pointer chord button click while holding promotes immediately and suppresses trailing click.
  els.clearBtn.dispatchEvent(new MockEvent("click", { bubbles: true }));
  els.capslockBtn.dispatchEvent(
    new MockEvent("pointerdown", { bubbles: true, pointerId: 5, pointerType: "mouse", button: 0 }),
  );
  advance(30);
  const wBtn = els.chordButtons.get("w");
  const wDown = new MockEvent("pointerdown", { bubbles: true, pointerId: 6, pointerType: "mouse", button: 0 });
  wBtn.dispatchEvent(wDown);
  assert.equal(wDown.defaultPrevented, true);
  assert.equal(els.outputEl.textContent, "⌃W");
  assert.equal(els.logEl.children.length, 1);
  win.dispatchEvent(new MockEvent("pointerup", { pointerId: 6 }));
  wBtn.dispatchEvent(new MockEvent("click", { bubbles: true }));
  assert.equal(els.logEl.children.length, 1, "trailing click on chord button must be suppressed");
  els.capslockBtn.dispatchEvent(
    new MockEvent("pointerup", { bubbles: true, pointerId: 5, pointerType: "mouse", button: 0 }),
  );

  // Tab while holding keyboard Space releases cleanly without blocking Tab.
  els.capslockBtn.focus();
  win.dispatchEvent(new MockEvent("keydown", { bubbles: true, key: " ", code: "Space" }));
  assert.equal(els.simulator.dataset.state, "pending");
  const tabOut = new MockEvent("keydown", { bubbles: true, key: "Tab", code: "Tab" });
  win.dispatchEvent(tabOut);
  assert.equal(tabOut.defaultPrevented, false);
  assert.equal(els.simulator.dataset.state, "idle");
});

// Reduced-motion preset demos complete synchronously without leaving running markers.
await withEnv({ reducedMotion: true }, async ({ els }) => {
  els.demoButtons.get("tap").dispatchEvent(new MockEvent("click", { bubbles: true }));
  assert.equal(els.demoButtons.get("tap").dataset.running, undefined);
  assert.equal(els.outputEl.textContent, "⎋ Escape");

  els.demoButtons.get("hold").dispatchEvent(new MockEvent("click", { bubbles: true }));
  assert.equal(els.outputEl.textContent, "⌃ Control");

  els.chordButtons.get("e").dispatchEvent(new MockEvent("click", { bubbles: true }));
  assert.equal(els.outputEl.textContent, "⌃E");
});

/* -------------------------------------------------------------------------- */
/* 7. Inline <script> mock-DOM checks (docs/index.html & docs/404.html)       */
/* -------------------------------------------------------------------------- */

function runInlineThemeInit(scriptCode, { initialTheme = null, initialColorScheme = "light dark", stored = null, throws = false } = {}) {
  const win = new MockEventTarget();
  const doc = new MockDocument(win);
  if (initialTheme !== null) {
    doc.documentElement.dataset.theme = initialTheme;
  }
  const meta = doc.createElement("meta");
  meta.setAttribute("name", "color-scheme");
  meta.setAttribute("content", initialColorScheme);
  doc.head.append(meta);
  const storage = {
    getItem(key) {
      if (throws) throw new Error("storage blocked");
      return key === "nocaps-theme" ? stored : null;
    },
  };
  const ctx = vm.createContext({ window: win, document: doc, localStorage: storage });
  vm.runInContext(scriptCode, ctx);
  return { doc, meta };
}

for (const [page, defaultTheme, defaultScheme] of [
  ["index.html", "auto", "light dark"],
  ["404.html", null, "dark light"],
]) {
  const headScript = inlineScripts[page].find((b) => b.inHead);
  assert.ok(headScript, `Missing inline <head> theme script in docs/${page}`);

  for (const saved of ["dark", "light"]) {
    const { doc, meta } = runInlineThemeInit(headScript.code, {
      initialTheme: defaultTheme,
      initialColorScheme: defaultScheme,
      stored: saved,
    });
    assert.equal(doc.documentElement.dataset.theme, saved, `docs/${page}: expected dataset.theme=${saved}`);
    assert.equal(meta.getAttribute("content"), saved, `docs/${page}: expected color-scheme=${saved}`);
  }

  for (const stored of [null, "auto", "sepia"]) {
    const { doc, meta } = runInlineThemeInit(headScript.code, {
      initialTheme: defaultTheme,
      initialColorScheme: defaultScheme,
      stored,
    });
    assert.equal(doc.documentElement.dataset.theme, defaultTheme ?? undefined);
    assert.equal(meta.getAttribute("content"), defaultScheme);
  }

  const { doc: errDoc, meta: errMeta } = runInlineThemeInit(headScript.code, {
    initialTheme: defaultTheme,
    initialColorScheme: defaultScheme,
    throws: true,
  });
  assert.equal(errDoc.documentElement.dataset.theme, defaultTheme ?? undefined);
  assert.equal(errMeta.getAttribute("content"), defaultScheme);
}

{
  const body404Script = inlineScripts["404.html"].find((b) => !b.inHead);
  assert.ok(body404Script, "Missing inline <body> navigation script in docs/404.html");

  for (const [pathname, expectedHome] of [
    ["/nocaps/missing", "/nocaps/"],
    ["/nocaps/deep/path", "/nocaps/"],
    ["/404.html", "./"],
    ["/other/path", "./"],
  ]) {
    const win = new MockEventTarget();
    win.location = { pathname, href: `https://example.test${pathname}` };
    const doc = new MockDocument(win);
    const link1 = doc.createElement("a");
    link1.setAttribute("data-home-link", "");
    link1.setAttribute("href", "/nocaps/");
    const link2 = doc.createElement("a");
    link2.setAttribute("data-home-link", "");
    link2.setAttribute("href", "/nocaps/");
    const otherLink = doc.createElement("a");
    otherLink.setAttribute("href", "https://github.com/phucisstupid/nocaps");
    doc.body.append(link1, link2, otherLink);

    const ctx = vm.createContext({ window: win, document: doc, location: win.location });
    vm.runInContext(body404Script.code, ctx);

    assert.equal(link1.getAttribute("href"), expectedHome);
    assert.equal(link2.getAttribute("href"), expectedHome);
    assert.equal(otherLink.getAttribute("href"), "https://github.com/phucisstupid/nocaps");

    const initialHref = win.location.href;
    // Non-Escape, repeat, defaultPrevented, or modified Escape must NOT navigate.
    doc.dispatchEvent(new MockEvent("keydown", { key: "Enter" }));
    doc.dispatchEvent(new MockEvent("keydown", { key: "Escape", repeat: true }));
    const cancelled = new MockEvent("keydown", { key: "Escape" });
    cancelled.preventDefault();
    doc.dispatchEvent(cancelled);
    for (const mod of ["shiftKey", "metaKey", "ctrlKey", "altKey"]) {
      doc.dispatchEvent(new MockEvent("keydown", { key: "Escape", [mod]: true }));
    }
    assert.equal(win.location.href, initialHref);

    // Plain Escape navigates to homeHref.
    doc.dispatchEvent(new MockEvent("keydown", { key: "Escape" }));
    assert.equal(win.location.href, expectedHome);
  }
}

console.log("Web KeyBehavior, inline script, and DOM controller self-checks passed");
JS
elif [[ "${CI:-}" == "true" || "${CI:-}" == "1" ]]; then
    echo "Error: node is required in CI to check docs/app.js." >&2
    exit 1
else
    echo "Warning: node not found; skipping docs/app.js checks." >&2
fi
