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
# Cloud providers add bundle metadata that breaks signing; stage checks and the app locally.
tmp_root="${TMPDIR:-/tmp}"
tmp_root="${tmp_root%/}"
staging_dir="$(mktemp -d "$tmp_root/nocaps.XXXXXX")"
keep_staging=false
cleanup_staging() {
    if [[ "$keep_staging" != true ]]; then
        rm -rf "$staging_dir"
    fi
}
trap cleanup_staging EXIT
compiler=(xcrun swiftc -swift-version 5 -warnings-as-errors)
ln -s "$PWD/Tests/main.swift" "$staging_dir/ChecksMain.swift"
check_sources=(Sources/*.swift "$staging_dir/ChecksMain.swift")
for test_file in Tests/*.swift; do
    if [[ "$test_file" != "Tests/main.swift" ]]; then
        check_sources+=("$test_file")
    fi
done
"${compiler[@]}" -module-cache-path ".build/ModuleCache/$host_architecture" \
    -target "${host_architecture}-apple-macosx13.0" \
    -DNOCAPS_CHECKS \
    "${check_sources[@]}" -o "$staging_dir/NoCapsChecks"
"$staging_dir/NoCapsChecks"
rm -f "$staging_dir/ChecksMain.swift" "$staging_dir/NoCapsChecks"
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
            -O \
            Sources/Icon.swift scripts/render-icons.swift -o "$staging_dir/RenderIcons"
        mv -f "$staging_dir/RenderIcons" .build/RenderIcons
    fi
    .build/RenderIcons "$staging_dir/NoCaps.iconset"
    iconutil -c icns "$staging_dir/NoCaps.iconset" -o "$app_bundle/Contents/Resources/NoCaps.icns"
    .build/RenderIcons --repack-icns "$app_bundle/Contents/Resources/NoCaps.icns" "$staging_dir/NoCaps.iconset"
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
verify_bundle() {
    local bundle="$1"
    local executable="$bundle/Contents/MacOS/NoCaps"
    local architecture sign_info header_info otool_output lib
    local -a linked_libs
    codesign --verify --strict --all-architectures "$bundle"
    if [[ "$nocaps_identity" != "-" ]]; then
        codesign --verify --strict --all-architectures \
            -R="identifier \"app.nocaps.NoCaps\" and certificate leaf = H\"$nocaps_identity\"" "$bundle"
    fi
    for architecture in "${architectures[@]}"; do
        sign_info="$(codesign -dv --arch="$architecture" "$bundle" 2>&1)"
        if ! printf '%s\n' "$sign_info" | grep -Fxq 'Identifier=app.nocaps.NoCaps'; then
            printf 'Code signature for %s (%s) has unexpected identifier.\n%s\n' \
                "$bundle" "$architecture" "$sign_info" >&2
            exit 1
        fi
        if ! printf '%s\n' "$sign_info" | grep -Eq '^CodeDirectory .*flags=0x[0-9a-fA-F]+\(([^)]*,)?runtime(,[^)]*)?\)'; then
            printf 'Code signature for %s (%s) is missing Hardened Runtime (runtime) flag.\n%s\n' \
                "$bundle" "$architecture" "$sign_info" >&2
            exit 1
        fi
        header_info="$(xcrun otool -hv -arch "$architecture" "$executable")"
        if ! printf '%s\n' "$header_info" | grep -Eq '(^|[[:space:]])PIE([[:space:]]|$)'; then
            printf 'Binary %s (%s) is missing PIE flag.\n%s\n' "$executable" "$architecture" "$header_info" >&2
            exit 1
        fi
        otool_output="$(xcrun otool -L -arch "$architecture" "$executable")"
        linked_libs=()
        while IFS= read -r lib; do
            if [[ -n "$lib" ]]; then
                linked_libs+=("$lib")
            fi
        done <<< "$(printf '%s\n' "$otool_output" | tail -n +2 | sed -E 's/^[[:space:]]+//; s/ \(.*$//')"
        if ((${#linked_libs[@]} == 0)); then
            printf 'No linked libraries found for %s (%s).\n' "$executable" "$architecture" >&2
            exit 1
        fi
        for lib in "${linked_libs[@]}"; do
            case "$lib" in
                /System/Library/Frameworks/AppKit.framework/Versions/C/AppKit | \
                /System/Library/Frameworks/ApplicationServices.framework/Versions/A/ApplicationServices | \
                /System/Library/Frameworks/Carbon.framework/Versions/A/Carbon | \
                /System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation | \
                /System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics | \
                /System/Library/Frameworks/Foundation.framework/Versions/C/Foundation | \
                /System/Library/Frameworks/IOKit.framework/Versions/A/IOKit | \
                /System/Library/Frameworks/ServiceManagement.framework/Versions/A/ServiceManagement | \
                /usr/lib/libSystem.B.dylib | \
                /usr/lib/libobjc.A.dylib | \
                /usr/lib/swift/libswiftAppKit.dylib | \
                /usr/lib/swift/libswiftCore.dylib | \
                /usr/lib/swift/libswiftCoreFoundation.dylib | \
                /usr/lib/swift/libswiftCoreGraphics.dylib | \
                /usr/lib/swift/libswiftDarwin.dylib | \
                /usr/lib/swift/libswiftDispatch.dylib | \
                /usr/lib/swift/libswiftFoundation.dylib | \
                /usr/lib/swift/libswiftIOKit.dylib | \
                /usr/lib/swift/libswiftObjectiveC.dylib) ;;
                *)
                    printf 'Unexpected linked library in %s (%s): %s\n' "$executable" "$architecture" "$lib" >&2
                    exit 1
                    ;;
            esac
        done
    done
}

codesign --force --options runtime --sign "$nocaps_identity" --identifier app.nocaps.NoCaps "${nocaps_signing_options[@]}" "$app_bundle"
verify_bundle "$app_bundle"
(cd "$staging_dir" && zip -ry -9 -X -q NoCaps.zip NoCaps.app)
mv -f "$staging_dir/NoCaps.zip" build/NoCaps.zip
mkdir -p "$staging_dir/verify-zip"
ditto -x -k build/NoCaps.zip "$staging_dir/verify-zip"
verify_bundle "$staging_dir/verify-zip/NoCaps.app"
(cd build && shasum -a 256 NoCaps.zip > NoCaps.zip.sha256)
rm -rf "${binaries[@]}" "$staging_dir/NoCaps.iconset" "$staging_dir/verify-zip"
keep_staging=true
printf '%s\n' "$app_bundle" > .build/app-path
printf 'Built %s\nArchive: %s/build/NoCaps.zip\n' "$app_bundle" "$PWD"
