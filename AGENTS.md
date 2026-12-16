# NoCaps contributor instructions

Use this file for development guidance (`README.md` is user docs).
On the owner's machine, also read `~/.codex/RTK.md` when available.

## Project

Dependency-free native Swift menu bar app (macOS 13+, AppKit/CoreGraphics/IOKit/ServiceManagement) and native C++17 notification-area app (Windows 10+, Win32 only): Caps Lock taps Escape and holds Control; pressing another key promotes Control immediately.

- `Sources/`: `main.swift` (AppKit menu/host), `AppLifecycle.swift` (lifecycle/session/safety-timer state machine), `KeyboardAccess.swift` (macOS permissions/27.3 scoped-access detection), `KeyBehavior.swift` (tap/hold), `KeyRemapper.swift` (event tap/session), `KeyboardMapping.swift` (per-keyboard mapping/recovery), `Icon.swift` (vector app/menu icon).
- `Tests/`: assert-based checks (`main.swift`, `AppLifecycleChecks.swift`, `IconChecks.swift`, `KeyboardAccessChecks.swift`, `RemapperChecks.swift`, `SigningChecks.sh`).
- `Windows/`: C++17 tray app, checks, active/paused multi-DPI icons (`NoCaps.ico`, `NoCapsPaused.ico`), manifest, and CMake build (`Info.plist` supplies the version).
- `docs/`: GitHub Pages landing site (`index.html`, `styles.css`, `app.js`, `404.html`, SVG/OG assets); keep `docs/app.js`'s `KeyBehavior` aligned with `Sources/KeyBehavior.swift`, site version strings aligned with `Info.plist`, and run `bash scripts/lint-site.sh --render-og` on macOS after editing `docs/assets/og-image.svg`.
- `scripts/`: macOS/Windows build and artifact verification (`verify-windows.ps1`), lint (`lint.sh`, shared `lint-site.sh`), and icon rendering (`render-icons.swift` for macOS `.iconset` and Windows `.ico` assets). Homebrew cask: `phucisstupid/homebrew-tap` (`Casks/nocaps.rb`).

## Commands

```sh
xcrun swift-format format --in-place --recursive Sources Tests scripts/render-icons.swift
bash scripts/lint.sh
bash scripts/build.sh
```

Build bundles in a local temp directory (cloud metadata breaks signatures). Use Xcode 27.0 matching CI. On Windows, run `powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1` (Visual Studio C++ workload, Windows SDK, CMake 3.21+).

Manually verify hardware behavior on keyboard/permission/menu changes (tap, hold, key/mouse chords, physical Control, pause/quit, keyboard reconnect, Secure Input, Launch at Login; on macOS 27.3+, fresh onboarding, rejecting Choose Apps safely, and granting Bypass System Protections; plus lock/unlock, sleep/wake, Explorer restart on Windows). Never claim hardware checks passed without running them.

## Safety

- Use public macOS permission APIs; never bypass consent, UAC, or secure desktops.
- Preserve unrelated macOS keyboard mappings; write-ahead journal originals before editing and recover after crashes (F20 is reserved while active).
- Release synthetic Control and restore Caps Lock on pause, quit/termination signals, lock, sleep, suspend, inactive sessions, and Secure Input; retain recovery state if restoration fails.
- No keystroke logging or network requests. Quit the running app before replacing it; keep bundle ID `app.nocaps.NoCaps` stable.
- On Windows, use normal user privileges, never modify system scancode mappings, and limit registry writes to the app's Launch at Login entry.

## Release

- macOS releases use the persistent self-signed cert in `signing/NoCaps.pem` (private key only in owner's keychain/encrypted backup and Actions secrets `NOCAPS_SIGNING_P12` / `NOCAPS_SIGNING_PASSWORD`). Recreating it breaks saved Accessibility permission.
- `bash scripts/build.sh --universal --release` refuses ad hoc signing; run `bash Tests/SigningChecks.sh` to verify safeguards.
- Release notes (`.github/workflows/release.yml`): bullet list of changes only — no headings, install steps, or boilerplate. Do not claim Apple notarization.
- Tagged builds publish `NoCaps.zip`, `NoCaps-Windows-x64.zip`, `NoCaps.exe`, and `.sha256` files. After Actions publishes, download its `NoCaps.zip` and update `phucisstupid/homebrew-tap` (`Casks/nocaps.rb`) with the Actions SHA-256 (never a local build checksum).
