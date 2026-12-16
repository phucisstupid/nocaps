#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
SIGNING_CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/nocaps-signing-checks.XXXXXX")"
trap 'rm -rf "$SIGNING_CHECK_DIR"' EXIT
SIGNING_CHECK_IDENTITY="$(openssl x509 -in signing/NoCaps.pem -noout -fingerprint -sha1 | cut -d= -f2 | tr -d :)"
export SIGNING_CHECK_DIR SIGNING_CHECK_IDENTITY
export CI=false
unset NOCAPS_SIGNING_KEYCHAIN
cat > "$SIGNING_CHECK_DIR/security" <<'EOF'
#!/bin/bash
set -euo pipefail
touch "$SIGNING_CHECK_DIR/security-reached"
[[ "$1" == find-identity && "$2" == -p && "$3" == codesigning ]]
if [[ -n "${NOCAPS_SIGNING_KEYCHAIN:-}" ]]; then
    [[ $# == 4 && "$4" == "$NOCAPS_SIGNING_KEYCHAIN" ]]
else
    [[ $# == 3 ]]
fi
case "$SIGNING_CHECK_CASE" in
    missing) printf '0 identities found\n' ;;
    wrong) printf '1) 0000000000000000000000000000000000000000 "Other App"\n' ;;
    error) exit 4 ;;
    matching)
        printf '1) %s "NoCaps Release Signing" (CSSMERR_TP_NOT_TRUSTED)\n' "$SIGNING_CHECK_IDENTITY"
        printf '1 identities found\nValid identities only\n0 valid identities found\n'
        ;;
esac
EOF
cat > "$SIGNING_CHECK_DIR/xcrun" <<'EOF'
#!/bin/bash
touch "$SIGNING_CHECK_DIR/compiler-reached"
exit 73
EOF
chmod +x "$SIGNING_CHECK_DIR/security" "$SIGNING_CHECK_DIR/xcrun"
export PATH="$SIGNING_CHECK_DIR:$PATH"

# Isolate all build.sh invocations in a temporary repo copy so running SigningChecks.sh
# never mutates .build/ or build/ in the live working tree.
SIGNING_REPO="$SIGNING_CHECK_DIR/repo"
SIGNING_TMP="$SIGNING_CHECK_DIR/tmp"
mkdir -p "$SIGNING_REPO/scripts" "$SIGNING_REPO/Sources" "$SIGNING_REPO/Tests" "$SIGNING_TMP"
cp scripts/build.sh "$SIGNING_REPO/scripts/build.sh"
cp Info.plist "$SIGNING_REPO/Info.plist"
cp -R signing "$SIGNING_REPO/signing"
touch "$SIGNING_REPO/Sources/Icon.swift" "$SIGNING_REPO/Tests/main.swift" "$SIGNING_REPO/scripts/render-icons.swift"

check_build() {
    local expected="$1" result=0
    shift
    rm -f "$SIGNING_CHECK_DIR/compiler-reached" "$SIGNING_CHECK_DIR/security-reached"
    output="$(TMPDIR="$SIGNING_TMP" "$BASH" "$SIGNING_REPO/scripts/build.sh" "$@" 2>&1)" || result=$?
    if [[ "$result" != "$expected" ]]; then
        printf '%s\n' "$output" >&2
        printf 'Expected exit %s, got %s for %s\n' "$expected" "$result" "$SIGNING_CHECK_CASE" >&2
        exit 1
    fi
    if [[ -n "$(find "$SIGNING_TMP" -mindepth 1 -maxdepth 1)" ]]; then
        printf 'Leaked staging artifact(s) in %s after failed build for %s\n' "$SIGNING_TMP" "$SIGNING_CHECK_CASE" >&2
        exit 1
    fi
}

for SIGNING_CHECK_CASE in missing wrong error; do
    export SIGNING_CHECK_CASE
    check_build 1 --universal --release
    [[ ! -e "$SIGNING_CHECK_DIR/compiler-reached" ]]
    [[ "$output" == *'refusing an ad hoc release'* ]]
done
export SIGNING_CHECK_CASE=matching
check_build 73 --release --universal
[[ -e "$SIGNING_CHECK_DIR/compiler-reached" ]]
[[ "$output" != *'Using ad hoc signing'* ]]
export NOCAPS_SIGNING_KEYCHAIN="$SIGNING_CHECK_DIR/keychain with spaces"
check_build 73 --release
[[ -e "$SIGNING_CHECK_DIR/compiler-reached" ]]
unset NOCAPS_SIGNING_KEYCHAIN
export SIGNING_CHECK_CASE=missing
check_build 73
[[ -e "$SIGNING_CHECK_DIR/compiler-reached" ]]
[[ "$output" == *'Using ad hoc signing for this development build'* ]]
export CI=true SIGNING_CHECK_CASE=matching
check_build 73
[[ -e "$SIGNING_CHECK_DIR/compiler-reached" && ! -e "$SIGNING_CHECK_DIR/security-reached" ]]
[[ "$output" == *'Using ad hoc signing for this development build'* ]]

# Verify Hardened Runtime signing flags, PIE check, and dylib allowlist auditing in the isolated repo copy.
HARDENING_REPO="$SIGNING_REPO"
HARDENING_BIN="$SIGNING_CHECK_DIR/hardening-bin"
HARDENING_TMP="$SIGNING_TMP"
mkdir -p "$HARDENING_BIN"

cat > "$HARDENING_BIN/xcrun" <<'EOF'
#!/bin/bash
set -euo pipefail
tool="$1"
shift
case "$tool" in
    swiftc)
        out=""
        while (($# > 0)); do
            if [[ "$1" == "-o" ]]; then
                out="$2"
                shift 2
            else
                shift
            fi
        done
        printf '#!/bin/sh\nexit 0\n' > "$out"
        chmod +x "$out"
        ;;
    lipo)
        out=""
        while (($# > 0)); do
            if [[ "$1" == "-output" ]]; then
                out="$2"
                shift 2
            else
                shift
            fi
        done
        if [[ -n "$out" ]]; then
            printf 'stub-macho\n' > "$out"
        fi
        ;;
    otool)
        mode="$1"
        shift
        arch=""
        target=""
        while (($# > 0)); do
            if [[ "$1" == "-arch" ]]; then
                arch="$2"
                shift 2
            else
                target="$1"
                shift
            fi
        done
        if [[ "$mode" == "-hv" ]]; then
            printf '%s:\nMach header\n' "$target"
            if [[ "$HARDENING_CASE" == "missing-pie" && "$arch" == "x86_64" ]]; then
                printf 'MH_MAGIC_64 X86_64 ALL 0x00 EXECUTE 32 4032 NOUNDEFS DYLDLINK TWOLEVEL\n'
            else
                printf 'MH_MAGIC_64 %s ALL 0x00 EXECUTE 32 4032 NOUNDEFS DYLDLINK TWOLEVEL PIE\n' "$arch"
            fi
        elif [[ "$mode" == "-L" ]]; then
            printf '%s:\n' "$target"
            if [[ "$HARDENING_CASE" == "empty-libs" ]]; then
                exit 0
            fi
            printf '\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0, current version 1.0.0)\n'
            printf '\t/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit (compatibility version 45.0.0, current version 1.0.0)\n'
            printf '\t/usr/lib/swift/libswiftCore.dylib (compatibility version 0.0.0, current version 0.0.0)\n'
            if [[ "$HARDENING_CASE" == "bad-network-lib" && "$arch" == "x86_64" ]]; then
                printf '\t/System/Library/Frameworks/CFNetwork.framework/Versions/A/CFNetwork (compatibility version 1.0.0, current version 1.0.0)\n'
            elif [[ "$HARDENING_CASE" == "bad-thirdparty-lib" ]]; then
                printf '\t@rpath/libInjected.dylib (compatibility version 1.0.0, current version 1.0.0)\n'
            fi
        fi
        ;;
    *)
        printf 'Unexpected xcrun tool: %s\n' "$tool" >&2
        exit 99
        ;;
esac
EOF

cat > "$HARDENING_BIN/iconutil" <<'EOF'
#!/bin/bash
set -euo pipefail
out=""
while (($# > 0)); do
    if [[ "$1" == "-o" ]]; then
        out="$2"
        shift 2
    else
        shift
    fi
done
printf 'icns\n' > "$out"
EOF

cat > "$HARDENING_BIN/codesign" <<'EOF'
#!/bin/bash
set -euo pipefail
case "$1" in
    --force)
        printf '%s\n' "$*" > "$SIGNING_CHECK_DIR/codesign-args"
        ;;
    --verify)
        printf '%s\n' "${!#}" >> "$SIGNING_CHECK_DIR/verified-bundles"
        ;;
    -dv)
        if [[ "$HARDENING_CASE" == "bad-id" ]]; then
            printf 'Identifier=com.example.Wrong\n' >&2
        else
            printf 'Identifier=app.nocaps.NoCaps\n' >&2
        fi
        case "$HARDENING_CASE" in
            missing-runtime)
                printf 'CodeDirectory v=20400 size=586 flags=0x0(none) hashes=12+3 location=embedded\n' >&2
                ;;
            adhoc-runtime)
                printf 'CodeDirectory v=20500 size=594 flags=0x10002(adhoc,runtime) hashes=12+3 location=embedded\n' >&2
                ;;
            *)
                printf 'CodeDirectory v=20500 size=594 flags=0x10000(runtime) hashes=12+3 location=embedded\n' >&2
                ;;
        esac
        ;;
    *)
        printf 'Unexpected codesign invocation: %s\n' "$*" >&2
        exit 98
        ;;
esac
EOF
chmod +x "$HARDENING_BIN/xcrun" "$HARDENING_BIN/iconutil" "$HARDENING_BIN/codesign"

check_hardening() {
    local expected="$1" case_name="$2" result=0
    shift 2
    rm -f "$SIGNING_CHECK_DIR/codesign-args" "$SIGNING_CHECK_DIR/verified-bundles"
    output="$(
        PATH="$HARDENING_BIN:$PATH" \
        TMPDIR="$HARDENING_TMP" \
        HARDENING_CASE="$case_name" \
        "$BASH" "$HARDENING_REPO/scripts/build.sh" "$@" 2>&1
    )" || result=$?
    if [[ "$result" != "$expected" ]]; then
        printf '%s\n' "$output" >&2
        printf 'Expected exit %s, got %s for hardening case %s\n' "$expected" "$result" "$case_name" >&2
        exit 1
    fi
}

export CI=false SIGNING_CHECK_CASE=matching
check_hardening 0 ok --universal --release
[[ "$(<"$SIGNING_CHECK_DIR/codesign-args")" == *'--options runtime'* ]]
[[ "$(<"$SIGNING_CHECK_DIR/codesign-args")" == *'--identifier app.nocaps.NoCaps'* ]]
grep -q '/verify-zip/NoCaps.app$' "$SIGNING_CHECK_DIR/verified-bundles"

export CI=true SIGNING_CHECK_CASE=missing
check_hardening 0 adhoc-runtime --universal
[[ "$(<"$SIGNING_CHECK_DIR/codesign-args")" == *'--options runtime'* ]]

check_hardening 1 missing-runtime --universal
[[ "$output" == *'missing Hardened Runtime (runtime) flag'* ]]

check_hardening 1 bad-id --universal
[[ "$output" == *'unexpected identifier'* ]]

check_hardening 1 missing-pie --universal
[[ "$output" == *'missing PIE flag'* ]]

check_hardening 1 bad-network-lib --universal
[[ "$output" == *'Unexpected linked library'*'CFNetwork'* ]]

check_hardening 1 bad-thirdparty-lib --universal
[[ "$output" == *'Unexpected linked library'*'libInjected.dylib'* ]]

check_hardening 1 empty-libs --universal
[[ "$output" == *'No linked libraries found'* ]]

printf 'Signing safeguards: missing/wrong identities, keychain failures, pinned identity, development fallback, CI isolation, Hardened Runtime, PIE, and dylib allowlist checks passed\n'
