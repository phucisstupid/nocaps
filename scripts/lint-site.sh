#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if command -v xcrun >/dev/null 2>&1; then
    python_cmd=(xcrun python3)
elif command -v python3 >/dev/null 2>&1; then
    python_cmd=(python3)
else
    echo "Error: python3 is required to validate site assets." >&2
    exit 1
fi

"${python_cmd[@]}" -c '
import html.parser, pathlib, plistlib, re, struct, xml.etree.ElementTree as ET, zlib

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
    saw_iend = False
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
            width, height = struct.unpack_from(">II", chunk_data, 0)
            assert (width, height) == expected_dims, (
                f"{label}: unexpected dimensions {width}x{height} != {expected_dims[0]}x{expected_dims[1]}"
            )
            saw_ihdr = True
        elif chunk_type == b"IHDR":
            raise AssertionError(f"{label}: duplicate PNG IHDR chunk")
        elif chunk_type == b"IDAT":
            saw_idat = True
        elif chunk_type == b"IEND":
            assert length == 0, f"{label}: non-empty PNG IEND chunk"
            assert pos == len(png_bytes), f"{label}: trailing bytes after PNG IEND"
            saw_iend = True
    assert saw_ihdr and saw_idat and saw_iend, f"{label}: incomplete PNG"

validate_png((docs / "assets/og-image.png").read_bytes(), (1200, 630), "docs/assets/og-image.png")

CSS_URL_RE = re.compile(r"""url\(\s*["'\'']?\./([^"'\'')\s]+)["'\'']?\s*\)""")
SVG_URL_RE = re.compile(r"""url\(\s*["'\'']?#([^"'\'')\s]*)["'\'']?\s*\)""")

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
        self.in_style = False
        self.styles = []
        self.svg_depth = 0
        self.current_svg = None
        self.inline_svgs = []

    def handle_starttag(self, tag, attrs):
        if tag == "style":
            self.in_style = True
        d = dict(attrs)
        if "id" in d and d["id"] is not None:
            if d["id"] in self.ids:
                self.dup_ids.append(d["id"])
            self.ids.add(d["id"])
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
                elif val.startswith("./"):
                    self.local_refs.append(val[2:].split("#", 1)[0].split("?", 1)[0])
        for attr in ("aria-controls", "aria-labelledby", "aria-describedby", "aria-owns", "aria-activedescendant"):
            for ref in (d.get(attr) or "").split():
                self.aria_refs.append((attr, ref))

    def handle_endtag(self, tag):
        if tag == "style":
            self.in_style = False
        elif tag == "svg" and self.svg_depth > 0:
            self.svg_depth -= 1
            if self.svg_depth == 0 and self.current_svg is not None:
                self.inline_svgs.append(self.current_svg)
                self.current_svg = None

    def handle_data(self, data):
        if self.in_style:
            self.styles.append(data)
            if self.svg_depth > 0 and self.current_svg is not None:
                for ref in SVG_URL_RE.findall(data):
                    self.current_svg["refs"].append(ref)

def check_css_braces(label, css_text):
    stripped = re.sub(r"/\*.*?\*/", "", css_text, flags=re.DOTALL)
    assert "/*" not in stripped, f"{label}: unclosed CSS comment"
    stripped = re.sub(r"\"(?:\\.|[^\"\\])*\"|'\''(?:\\.|[^'\''\\])*'\''", "", stripped)
    depth = 0
    for ch in stripped:
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            assert depth >= 0, f"{label}: unmatched closing brace"
    assert depth == 0, f"{label}: unclosed CSS block (depth={depth})"

for page, content in (("index.html", index_html), ("404.html", not_found_html)):
    checker = HTMLChecker()
    checker.feed(content)
    checker.close()
    assert not checker.dup_ids, f"docs/{page}: duplicate IDs {checker.dup_ids}"
    assert checker.svg_depth == 0, f"docs/{page}: unclosed <svg> tag"
    assert not checker.in_style, f"docs/{page}: unclosed <style> tag"
    if page == "404.html":
        assert checker.inline_svgs, "docs/404.html: expected inline <svg> block"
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
        for rel in CSS_URL_RE.findall(inline_css):
            assert (docs / rel).is_file(), f"docs/{page} <style>: missing local asset docs/{rel}"

styles_css = (docs / "styles.css").read_text(encoding="utf-8")
check_css_braces("docs/styles.css", styles_css)
for rel in CSS_URL_RE.findall(styles_css):
    assert (docs / rel).is_file(), f"docs/styles.css: missing local asset docs/{rel}"
'

if command -v node >/dev/null 2>&1; then
    node --input-type=module --check < docs/app.js
    node --input-type=module -e '
import assert from "node:assert/strict";
import fs from "node:fs";

const source = fs.readFileSync("docs/app.js", "utf8");
const { HOLD_DELAY_MS, KeyBehavior } = await import(
  `data:text/javascript;base64,${Buffer.from(source, "utf8").toString("base64")}`
);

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

console.log("Web KeyBehavior self-checks passed");
'
elif [[ "${CI:-}" == "true" || "${CI:-}" == "1" ]]; then
    echo "Error: node is required in CI to check docs/app.js." >&2
    exit 1
else
    echo "Warning: node not found; skipping docs/app.js checks." >&2
fi
