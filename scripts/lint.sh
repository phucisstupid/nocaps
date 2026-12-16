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
import json, pathlib, sys, xml.etree.ElementTree as ET
json.loads(pathlib.Path(".swift-format").read_text(encoding="utf-8"))
for path in sys.argv[1:]:
    ET.parse(path)
' Windows/NoCaps.manifest docs/favicon.svg docs/assets/*.svg

if command -v ruby >/dev/null 2>&1; then
    ruby -ryaml -e '
abort("No workflow YAML files found") if ARGV.empty?
ARGV.each do |path|
  doc = YAML.safe_load(File.read(path))
  abort("Invalid workflow YAML: #{path}") unless doc.is_a?(Hash) && doc.key?("jobs")
end
' .github/workflows/*.yml .github/workflows/*.yaml
fi

if command -v node >/dev/null 2>&1; then
    node --input-type=module --check < docs/app.js
fi

if xcrun --find clang++ >/dev/null 2>&1; then
    win_tests_bin="$(mktemp "${TMPDIR:-/tmp}/nocaps-win-tests.XXXXXX")"
    trap 'rm -f "$win_tests_bin"' EXIT
    xcrun clang++ -std=c++17 -Wall -Wextra -Wpedantic -Werror -UNDEBUG Windows/Tests.cpp -o "$win_tests_bin"
    "$win_tests_bin"
fi
