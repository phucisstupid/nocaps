#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
xcrun swift-format lint --strict --recursive Sources Tests scripts/render-icons.swift
for script in scripts/*.sh; do
    bash -n "$script"
done
xcrun python3 -c 'import ast, pathlib, sys
for path in sys.argv[1:]:
    ast.parse(pathlib.Path(path).read_text(encoding="utf-8"), path)' scripts/*.py
plutil -lint Info.plist
