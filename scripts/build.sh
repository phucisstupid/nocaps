#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
host_architecture="$(uname -m)"
architectures=("$host_architecture")
release=false
for argument in "$@"; do
    case "$argument" in
        --universal) architectures=(arm64 x86_64) ;;
        --release) release=true ;;
        *) printf 'Usage: %s [--universal] [--release]\n' "$0" >&2; exit 2 ;;
    esac
done
nocaps_identity="$(openssl x509 -in signing/NoCaps.pem -noout -fingerprint -sha1 | cut -d= -f2 | tr -d :)"
nocaps_find_identity=(security find-identity -p codesigning)
nocaps_signing_options=(--timestamp=none)
if [[ -n "${NOCAPS_SIGNING_KEYCHAIN:-}" ]]; then
    nocaps_find_identity+=("$NOCAPS_SIGNING_KEYCHAIN")
    nocaps_signing_options+=(--keychain "$NOCAPS_SIGNING_KEYCHAIN")
fi
# Untrusted self-signed identities still provide stable identity; -v would omit them.
if [[ "${CI:-false}" == true && "$release" == false ]]; then
    nocaps_identity="-"
elif ! "${nocaps_find_identity[@]}" |
    awk -v identity="$nocaps_identity" '$2 == identity { found = 1 } END { exit !found }'; then
    if [[ "$release" == true ]]; then
        printf 'Release signing identity unavailable. Import the original NoCaps certificate and private key; refusing an ad hoc release.\n' >&2
        exit 1
    fi
    nocaps_identity="-"
fi
if [[ "$nocaps_identity" == "-" ]]; then
    printf 'Using ad hoc signing for this development build. Replacing the installed app may require granting keyboard access again.\n' >&2
fi
mkdir -p ".build/ModuleCache/$host_architecture" build
compiler=(xcrun swiftc -swift-version 5 -warnings-as-errors)
ln -sf ../Tests/main.swift .build/ChecksMain.swift
check_sources=(Sources/*.swift .build/ChecksMain.swift)
for test_file in Tests/*.swift; do
    if [[ "$test_file" != "Tests/main.swift" ]]; then
        check_sources+=("$test_file")
    fi
done
"${compiler[@]}" -module-cache-path ".build/ModuleCache/$host_architecture" \
    -target "${host_architecture}-apple-macosx13.0" \
    -DNOCAPS_CHECKS \
    "${check_sources[@]}" -o .build/NoCapsChecks
.build/NoCapsChecks
# Cloud providers add bundle metadata that breaks signing; build the app locally.
tmp_root="${TMPDIR:-/tmp}"
tmp_root="${tmp_root%/}"
if [[ -f .build/app-path ]]; then
    previous_app_path="$(<.build/app-path)"
    if [[ "$previous_app_path" == */NoCaps.app ]]; then
        previous_staging="${previous_app_path%/NoCaps.app}"
        previous_parent="$(dirname "$previous_staging")"
        previous_name="$(basename "$previous_staging")"
        previous_parent="${previous_parent%/}"
        if [[ "$previous_name" == nocaps.* && "$previous_name" != *..* && -d "$previous_staging" && ! -L "$previous_staging" ]]; then
            resolved_tmp="$(cd "$tmp_root" 2>/dev/null && pwd -P)" || resolved_tmp=""
            resolved_parent="$(cd "$previous_parent" 2>/dev/null && pwd -P)" || resolved_parent=""
            if [[ -n "$resolved_tmp" && "$resolved_parent" == "$resolved_tmp" ]]; then
                rm -rf "$previous_staging"
            fi
        fi
    fi
fi
staging_dir="$(mktemp -d "$tmp_root/nocaps.XXXXXX")"
keep_staging=false
cleanup_staging() {
    if [[ "$keep_staging" != true ]]; then
        rm -rf "$staging_dir"
    fi
}
trap cleanup_staging EXIT
app_bundle="$staging_dir/NoCaps.app"
mkdir -p "$app_bundle/Contents/MacOS" "$app_bundle/Contents/Resources"
binaries=()
build_pids=()
for architecture in "${architectures[@]}"; do
    mkdir -p ".build/ModuleCache/$architecture"
    binary="$staging_dir/NoCaps-$architecture"
    binaries+=("$binary")
    "${compiler[@]}" -module-cache-path ".build/ModuleCache/$architecture" \
        -target "${architecture}-apple-macosx13.0" \
        -Osize -whole-module-optimization \
        -Xfrontend -disable-force-load-symbols \
        -Xfrontend -disable-reflection-metadata \
        -Xlinker -dead_strip \
        -Xlinker -dead_strip_dylibs \
        -Xlinker -no_exported_symbols \
        -Xlinker -no_adhoc_codesign \
        -Xlinker -x \
        Sources/*.swift -o "$binary" &
    build_pids+=("$!")
done
(
    if [[ ! -x .build/RenderIcons || Sources/Icon.swift -nt .build/RenderIcons || scripts/render-icons.swift -nt .build/RenderIcons ]]; then
        mkdir -p ".build/ModuleCache/render-icons"
        "${compiler[@]}" -module-cache-path ".build/ModuleCache/render-icons" \
            -target "${host_architecture}-apple-macosx13.0" \
            Sources/Icon.swift scripts/render-icons.swift -o "$staging_dir/RenderIcons"
        mv -f "$staging_dir/RenderIcons" .build/RenderIcons
    fi
    .build/RenderIcons "$staging_dir/NoCaps.iconset"
    iconutil -c icns "$staging_dir/NoCaps.iconset" -o "$app_bundle/Contents/Resources/NoCaps.icns"
) &
build_pids+=("$!")
build_status=0
for pid in "${build_pids[@]}"; do
    wait "$pid" || build_status=$?
done
if [[ "$build_status" != 0 ]]; then
    exit "$build_status"
fi
xcrun lipo -create "${binaries[@]}" -output "$app_bundle/Contents/MacOS/NoCaps"
for architecture in "${architectures[@]}"; do
    xcrun lipo "$app_bundle/Contents/MacOS/NoCaps" -verify_arch "$architecture"
done
cp Info.plist "$app_bundle/Contents/Info.plist"
plutil -lint "$app_bundle/Contents/Info.plist"
codesign --force --sign "$nocaps_identity" --identifier app.nocaps.NoCaps "${nocaps_signing_options[@]}" "$app_bundle"
codesign --verify --strict --all-architectures "$app_bundle"
if [[ "$nocaps_identity" != "-" ]]; then
    codesign --verify --strict --all-architectures \
        -R="identifier \"app.nocaps.NoCaps\" and certificate leaf = H\"$nocaps_identity\"" "$app_bundle"
fi
(cd "$staging_dir" && zip -ry -9 -X -q NoCaps.zip NoCaps.app)
mv -f "$staging_dir/NoCaps.zip" build/NoCaps.zip
mkdir -p "$staging_dir/verify-zip"
ditto -x -k build/NoCaps.zip "$staging_dir/verify-zip"
codesign --verify --strict --all-architectures "$staging_dir/verify-zip/NoCaps.app"
if [[ "$nocaps_identity" != "-" ]]; then
    codesign --verify --strict --all-architectures \
        -R="identifier \"app.nocaps.NoCaps\" and certificate leaf = H\"$nocaps_identity\"" \
        "$staging_dir/verify-zip/NoCaps.app"
fi
(cd build && shasum -a 256 NoCaps.zip > NoCaps.zip.sha256)
rm -rf "${binaries[@]}" "$staging_dir/NoCaps.iconset" "$staging_dir/verify-zip"
keep_staging=true
printf '%s\n' "$app_bundle" > .build/app-path
printf 'Built %s\nArchive: %s/build/NoCaps.zip\n' "$app_bundle" "$PWD"
