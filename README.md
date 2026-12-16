# NoCaps

A highly optimized, dependency-free native app that makes Caps Lock **tap for Escape, hold for Control** on macOS 13+ (Apple silicon & Intel) and Windows 10/11 (x64). Interactive playground and setup guide: [phucisstupid.github.io/nocaps](https://phucisstupid.github.io/nocaps/).

https://github.com/user-attachments/assets/44eed200-64a3-4cf2-9ce1-3c5b7e4020dc

## macOS

Install via Homebrew or download [NoCaps.zip](https://github.com/phucisstupid/nocaps/releases/latest/download/NoCaps.zip) from [Releases](https://github.com/phucisstupid/nocaps/releases/latest) (with SHA-256 checksums) and move `NoCaps.app` to Applications:

```sh
brew install --cask phucisstupid/tap/nocaps
```

Release builds are not notarized, so macOS may ask for approval on first launch. Open NoCaps (with Caps Lock off) and allow keyboard access in **System Settings → Privacy & Security**:

- **macOS 27.3+:** Open **System & App Protection Override**, click **+**, pick **NoCaps** (*Recently Requested* or Applications), choose **Bypass System Protections** (or **Override System Protections** — not **Choose Apps**, as macOS does not deliver global Caps Lock events under per-app access), and confirm the prompts. macOS 27.3 displays a system transparency indicator in the menu bar while NoCaps is active; NoCaps runs locally, never logs keystrokes, and makes no network requests.
- **macOS 27.0–27.2:** Allow NoCaps in **Device Control and Data Access**.
- **macOS 13–26:** Allow NoCaps in **Accessibility**.

After granting access, quit and reopen NoCaps once (permissions granted before upgrading to macOS 27.3 carry over automatically). Holding Caps Lock promotes immediately (under 180 ms) on companion keys and mouse chords (Control+Click, Drag, and Scroll). Use the menu bar icon to view status, pause, enable **Launch at Login**, or quit (restoring Caps Lock cleanly on quit, termination signals, lock, or Secure Input; reopening after a crash also restores it).

## Windows

Download [NoCaps.exe](https://github.com/phucisstupid/nocaps/releases/latest/download/NoCaps.exe) (or extract `NoCaps.exe` from [NoCaps-Windows-x64.zip](https://github.com/phucisstupid/nocaps/releases/latest/download/NoCaps-Windows-x64.zip)) to a permanent folder before enabling **Launch at Login**, turn Caps Lock off, and run it — no installer or runtime required. Release builds are unsigned, so Microsoft Defender SmartScreen may ask for approval on first launch (**More info → Run anyway**).

Holding Caps Lock promotes immediately (under 180 ms) on companion keys and mouse chords (Control+Click, Drag, and Scroll). Click or right-click the tray icon to view status, pause, enable **Launch at Login**, or quit. NoCaps uses a user-mode keyboard hook (plus a short-lived mouse hook while Caps Lock is pending) without modifying system scancode mappings, pauses if Caps Lock is toggled on or on lock/sleep/secure desktops, and cannot remap elevated apps, UAC, or raw-input games. After a crash, tap and release Left Control before reopening NoCaps if Control stays held.

## Build

```sh
# macOS (Xcode 27)
bash scripts/lint.sh && bash scripts/build.sh
```

```powershell
# Windows (Visual Studio C++ workload, Windows SDK, CMake 3.21+)
powershell -ExecutionPolicy Bypass -File scripts/build-windows.ps1
```

See [AGENTS.md](AGENTS.md) for contributor and release guidelines. Released under the [MIT License](LICENSE).
