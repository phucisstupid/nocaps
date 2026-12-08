import AppKit
import Carbon
import Darwin
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let remapper = KeyRemapper()
    private let appTitle =
        "NoCaps \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")"
    private var statusItem: NSStatusItem!
    private let toggle = NSMenuItem(title: "Enable NoCaps", action: #selector(toggleEnabled), keyEquivalent: "")
    private let launchAtLogin = NSMenuItem(
        title: "Launch at Login",
        action: #selector(toggleLaunchAtLogin),
        keyEquivalent: ""
    )
    private let permissions = NSMenuItem(
        title: "Allow Keyboard Access…",
        action: #selector(openPermissions),
        keyEquivalent: ""
    )
    private let details = NSMenuItem(title: "Show Error…", action: #selector(showLastError), keyEquivalent: "")
    private var timer: Timer?
    private var session = SessionState()
    private var trusted = false
    private var secureInput = false
    private var cleanupPending = false
    private var hasKeyboard = false
    private var enabled = true
    private var lastError: String?

    private var pauseReason: String? {
        if !enabled { return lastError == nil ? "Paused" : "Paused — needs attention" }
        if !trusted { return "Keyboard access required" }
        if secureInput { return "Paused during Secure Input" }
        if !session.isActive { return "Paused while session is inactive" }
        return nil
    }

    func applicationDidFinishLaunching(_: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = Bundle.main.url(forResource: "NoCapsMenu", withExtension: "pdf").flatMap(NSImage.init(contentsOf:))
        icon?.isTemplate = true
        icon?.accessibilityDescription = appTitle
        statusItem.button?.image = icon
        statusItem.button?.toolTip = appTitle
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: appTitle, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        for item in [toggle, launchAtLogin, permissions, details] {
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit NoCaps", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            .target = NSApp
        statusItem.menu = menu
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
        ] {
            center.addObserver(self, selector: #selector(sessionChanged), name: name, object: nil)
        }
        session.resume()
        remapper.onAccessChanged = { [weak self] in
            self?.refresh(checkPermission: true, keyboardsChanged: true)
        }
        remapper.monitorKeyboards { [weak self] in self?.refresh(keyboardsChanged: true) }

        do { try remapper.recoverMapping() } catch {
            enabled = false
            lastError = error.localizedDescription
            cleanupPending = true
        }
        refresh(requestingAccess: true)
        updateLoginItem()
    }

    private func refresh(checkPermission: Bool = false, keyboardsChanged: Bool = false) {
        if checkPermission {
            trusted = CGPreflightPostEventAccess()
        }
        secureInput = IsSecureEventInputEnabled()
        do {
            if cleanupPending { try stopRemapping() }
            if pauseReason == nil {
                if !remapper.isRunning || keyboardsChanged {
                    hasKeyboard = try remapper.start() > 0
                }
                lastError = nil
            } else if remapper.isRunning || keyboardsChanged {
                try stopRemapping()
            }
        } catch {
            handleError(error)
        }
        updateStatus()
    }

    private func pollSafety() {
        if cleanupPending {
            refresh()
            return
        }
        let nextSecureInput = IsSecureEventInputEnabled()
        if secureInput != nextSecureInput {
            refresh(checkPermission: !nextSecureInput)
            return
        }
        guard remapper.isRunning else { return }
        do { try remapper.verifyMapping() } catch {
            handleError(error)
            updateStatus()
        }
    }

    private func updateSafetyTimer() {
        guard session.isActive, cleanupPending || (enabled && trusted) else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.pollSafety() }
        timer.tolerance = 0.1
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func handleError(_ error: Error) {
        enabled = false
        lastError = error.localizedDescription
        // A partial install must be restored before removing the event listener.
        try? stopRemapping()
    }

    private func stopRemapping() throws {
        cleanupPending = true
        try remapper.stop()
        cleanupPending = false
    }

    private func updateStatus() {
        let pauseReason = self.pauseReason
        let status = pauseReason ?? (hasKeyboard ? "Active" : "Waiting for a keyboard")
        toggle.state = enabled ? .on : .off
        permissions.isHidden = trusted
        details.isHidden = lastError == nil
        statusItem.button?.appearsDisabled = pauseReason != nil || !hasKeyboard
        statusItem.button?.toolTip = lastError ?? "\(appTitle) — \(status.lowercased())"
        updateSafetyTimer()
    }

    private func updateLoginItem() {
        let loginStatus = SMAppService.mainApp.status
        launchAtLogin.state = loginStatus == .enabled ? .on : .off
        launchAtLogin.title =
            loginStatus == .requiresApproval ? "Launch at Login — Allow in Settings…" : "Launch at Login"
    }

    func menuWillOpen(_: NSMenu) {
        refresh(checkPermission: true, keyboardsChanged: true)
        updateLoginItem()
    }

    @objc private func toggleEnabled() {
        enabled.toggle()
        lastError = nil
        refresh(requestingAccess: enabled)
        showLastError()
    }

    private func refresh(requestingAccess: Bool) {
        if requestingAccess { trusted = CGPreflightPostEventAccess() }
        if requestingAccess && !trusted {
            openPermissions()
        } else {
            refresh()
        }
    }

    @objc private func openPermissions() {
        NSApp.activate(ignoringOtherApps: true)
        trusted = CGRequestPostEventAccess()
        refresh()
        if !trusted,
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        } catch {
            if service.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            } else {
                showError("Could not change Launch at Login. \(error.localizedDescription)")
            }
        }
        updateLoginItem()
    }

    @objc private func sessionChanged(_ notification: Notification) {
        let resuming =
            notification.name == NSWorkspace.didWakeNotification
            || notification.name == NSWorkspace.sessionDidBecomeActiveNotification
        if resuming { session.resume() } else { session.suspend() }
        refresh(checkPermission: resuming)
    }

    @objc private func showLastError() {
        if let lastError {
            showError(lastError)
        }
    }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        do {
            try stopRemapping()
            return .terminateNow
        } catch {
            handleError(error)
            updateStatus()
            showError(
                "Caps Lock could not be restored. \(error.localizedDescription)\nTry quitting again, or restart your Mac to clear the temporary remap."
            )
            return .terminateCancel
        }
    }

    private func showError(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "NoCaps needs attention"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}

let app = NSApplication.shared
if let bundleID = Bundle.main.bundleIdentifier,
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier })
{
    exit(0)
}

app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
