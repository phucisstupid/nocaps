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

xcrun python3 -c '
import html.parser, json, pathlib, plistlib, re, struct, sys, xml.etree.ElementTree as ET

json.loads(pathlib.Path(".swift-format").read_text(encoding="utf-8"))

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

png = (docs / "assets/og-image.png").read_bytes()
assert png[:8] == b"\x89PNG\r\n\x1a\n" and png[12:16] == b"IHDR", "Invalid docs/assets/og-image.png"
width, height = struct.unpack(">II", png[16:24])
assert (width, height) == (1200, 630), f"Unexpected og-image.png dimensions: {width}x{height}"

for path in sys.argv[1:]:
    root = ET.parse(path).getroot()
    if path.endswith(".svg"):
        ids = {el.attrib["id"] for el in root.iter() if "id" in el.attrib}
        text = pathlib.Path(path).read_text(encoding="utf-8")
        for ref in re.findall(r"""(?:href|xlink:href)=["'\'']#([^"'\'']+)["'\'']|url\(#([^)]+)\)""", text):
            target = ref[0] or ref[1]
            assert target in ids, f"{path}: unresolved SVG reference #{target}"

index_html = (docs / "index.html").read_text(encoding="utf-8")
og_svg = (docs / "assets/og-image.svg").read_text(encoding="utf-8")
for label, content in [("docs/index.html", index_html), ("docs/assets/og-image.svg", og_svg)]:
    found_v = re.findall(r"\bv(\d+\.\d+(?:\.\d+)?)\b", content)
    assert found_v, f"{label}: missing version string"
    assert all(v == version for v in found_v), f"{label}: version drift {found_v} != {version}"
found_ver = re.findall(r"\bVersion\s+(\d+\.\d+(?:\.\d+)?)\b", index_html)
assert found_ver and all(v == version for v in found_ver), f"docs/index.html: Version label drift {found_ver} != {version}"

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

    def handle_starttag(self, tag, attrs):
        if tag == "style":
            self.in_style = True
        d = dict(attrs)
        if "id" in d:
            if d["id"] in self.ids:
                self.dup_ids.append(d["id"])
            self.ids.add(d["id"])
        for attr in ("href", "src"):
            val = d.get(attr, "")
            if val.startswith("#") and len(val) > 1:
                self.fragments.append(val[1:])
            elif val.startswith("./"):
                self.local_refs.append(val[2:].split("#", 1)[0].split("?", 1)[0])
        for attr in ("aria-controls", "aria-labelledby", "aria-describedby"):
            for ref in d.get(attr, "").split():
                self.aria_refs.append((attr, ref))

    def handle_endtag(self, tag):
        if tag == "style":
            self.in_style = False

    def handle_data(self, data):
        if self.in_style:
            self.styles.append(data)

def check_css_braces(label, css_text):
    stripped = re.sub(r"/\*.*?\*/", "", css_text, flags=re.DOTALL)
    stripped = re.sub(r"\"(?:\\.|[^\"\\])*\"|'\''(?:\\.|[^'\''\\])*'\''", "", stripped)
    depth = 0
    for ch in stripped:
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            assert depth >= 0, f"{label}: unmatched closing brace"
    assert depth == 0, f"{label}: unclosed CSS block (depth={depth})"

for page in ("index.html", "404.html"):
    checker = HTMLChecker()
    checker.feed((docs / page).read_text(encoding="utf-8"))
    assert not checker.dup_ids, f"docs/{page}: duplicate IDs {checker.dup_ids}"
    if checker.styles:
        check_css_braces(f"docs/{page} <style>", "\n".join(checker.styles))
    if page == "index.html":
        for frag in checker.fragments:
            assert frag in checker.ids, f"docs/index.html: broken fragment link #{frag}"
        for attr, ref in checker.aria_refs:
            assert ref in checker.ids, f"docs/index.html: broken {attr} reference #{ref}"
        for rel in checker.local_refs:
            assert (docs / rel).is_file(), f"docs/index.html: missing local asset docs/{rel}"

styles_css = (docs / "styles.css").read_text(encoding="utf-8")
check_css_braces("docs/styles.css", styles_css)
for rel in re.findall(r"""url\(\s*["'\'']?\./([^"'\'')\s]+)["'\'']?\s*\)""", styles_css):
    assert (docs / rel).is_file(), f"docs/styles.css: missing local asset docs/{rel}"
' Windows/NoCaps.manifest docs/favicon.svg docs/assets/*.svg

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
fi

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
fi

if xcrun --find clang++ >/dev/null 2>&1; then
    win_tests_bin="$(mktemp "${TMPDIR:-/tmp}/nocaps-win-tests.XXXXXX")"
    trap 'rm -f "$win_tests_bin"' EXIT
    xcrun clang++ -std=c++17 -Wall -Wextra -Wpedantic -Werror -UNDEBUG Windows/Tests.cpp -o "$win_tests_bin"
    "$win_tests_bin"
fi
