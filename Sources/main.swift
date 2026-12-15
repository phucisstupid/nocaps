import AppKit
import Carbon
import Darwin
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let safetyCheckInterval: CFTimeInterval = 1
    private static let safetyCheckTolerance: CFTimeInterval = 0.25
    private static let idleSafetyCheckInterval: CFTimeInterval = 10
    private static let idleSafetyCheckTolerance: CFTimeInterval = 1

    private let remapper = KeyRemapper()
    private let appTitle = "NoCaps \(appVersion())"
    private var preflightThread: pthread_t?
    private var preflightTrusted = false
    private var statusItem: NSStatusItem!
    private var toggle: NSMenuItem?
    private var launchAtLogin: NSMenuItem?
    private var permissions: NSMenuItem?
    private var details: NSMenuItem?
    private var timer: CFRunLoopTimer?
    private var timerInterval: CFTimeInterval = 0
    private var trusted = false
    private var secureInput = false
    private var cleanupPending = false
    private var hasKeyboard = false
    private var enabled = true
    private var lastError: String?
    private var displayedDisabled: Bool?
    private var displayedToolTipKey: String?
    private var displayedToolTipIsError = false

    deinit {
        if let thread = preflightThread {
            pthread_join(thread, nil)
            preflightThread = nil
        }
        if let timer { CFRunLoopTimerInvalidate(timer) }
    }

    fileprivate func beginAccessPreflight() {
        var thread: pthread_t?
        let status = pthread_create(
            &thread, nil,
            { raw in
                Unmanaged<AppDelegate>.fromOpaque(raw).takeUnretainedValue().preflightTrusted =
                    CGPreflightPostEventAccess()
                return nil
            },
            Unmanaged.passUnretained(self).toOpaque()
        )
        if status == 0 {
            preflightThread = thread
        }
    }

    private var isPaused: Bool {
        !enabled || !trusted || secureInput || !remapper.sessionIsActive
    }

    private var statusText: String {
        if !enabled { return lastError == nil ? "paused" : "paused — needs attention" }
        if !trusted { return "keyboard access required" }
        if secureInput { return "paused during secure input" }
        if !remapper.sessionIsActive { return "paused while session is inactive" }
        return hasKeyboard ? "active" : "waiting for a keyboard"
    }

    func applicationDidFinishLaunching(_: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            drawIcon(in: context, size: bounds.width, monochrome: true)
            context.restoreGState()
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = appTitle
        statusItem.button?.image = icon
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
        ] {
            center.addObserver(self, selector: #selector(sessionChanged), name: name, object: nil)
        }
        center.addObserver(
            self, selector: #selector(applicationActivated),
            name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
        let sessionIsActive = KeyRemapper.isConsoleSession()
        remapper.onInputSuspended = { [weak self] error in
            guard let self else { return }
            if let error {
                handleError(error)
                updateStatus()
            } else {
                refresh(checkPermission: true, keyboardsChanged: true)
            }
        }
        remapper.onWakeFromIdle = { [weak self] in self?.updateSafetyTimer() }
        remapper.monitorKeyboards { [weak self] in self?.refresh(keyboardsChanged: true) }

        do {
            try remapper.updateSession(isActive: sessionIsActive)
            try stopRemapping()
        } catch {
            enabled = false
            lastError = error.localizedDescription
            cleanupPending = true
        }
        let preflightedTrust: Bool?
        if let thread = preflightThread {
            pthread_join(thread, nil)
            preflightThread = nil
            preflightedTrust = preflightTrusted
        } else {
            preflightedTrust = nil
        }
        refresh(requestingAccess: true, preflightedTrust: preflightedTrust)
    }

    private func refresh(checkPermission: Bool = false, keyboardsChanged: Bool = false) {
        if checkPermission {
            trusted = CGPreflightPostEventAccess()
        }
        secureInput = IsSecureEventInputEnabled()
        do {
            if cleanupPending || (isPaused && (remapper.isRunning || keyboardsChanged)) {
                try stopRemapping()
            }
            if !isPaused {
                if !remapper.isRunning || keyboardsChanged {
                    hasKeyboard = try remapper.start() > 0
                }
                lastError = nil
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
        do {
            try remapper.verifyMapping(afterIdleInterval: timerInterval > Self.safetyCheckInterval)
            updateSafetyTimer()
        } catch {
            handleError(error)
            updateStatus()
        }
    }

    private func updateSafetyTimer() {
        // Device notifications restart remapping when the first keyboard arrives.
        guard remapper.sessionIsActive, cleanupPending || (enabled && trusted && (remapper.isRunning || secureInput))
        else {
            if let timer {
                CFRunLoopTimerInvalidate(timer)
                self.timer = nil
                timerInterval = 0
            }
            return
        }
        let interval =
            (!cleanupPending && !secureInput && remapper.isRunning && remapper.isIdle)
            ? Self.idleSafetyCheckInterval : Self.safetyCheckInterval
        if timer != nil, timerInterval == interval { return }
        if let timer {
            CFRunLoopTimerInvalidate(timer)
            self.timer = nil
        }
        var context = CFRunLoopTimerContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        guard
            let timer = CFRunLoopTimerCreate(
                kCFAllocatorDefault,
                CFAbsoluteTimeGetCurrent() + interval,
                interval,
                0,
                0,
                { _, info in
                    guard let info else { return }
                    Unmanaged<AppDelegate>.fromOpaque(info).takeUnretainedValue().pollSafety()
                },
                &context
            )
        else { return }
        let tolerance =
            interval > Self.safetyCheckInterval ? Self.idleSafetyCheckTolerance : Self.safetyCheckTolerance
        CFRunLoopTimerSetTolerance(timer, tolerance)
        self.timer = timer
        timerInterval = interval
        CFRunLoopAddTimer(CFRunLoopGetMain(), timer, .commonModes)
    }

    private func handleError(_ error: Error) {
        enabled = false
        lastError = error.localizedDescription
        // A partial install must be restored before removing the event listener.
        try? stopRemapping()
    }

    private func stopRemapping() throws {
        cleanupPending = true
        cleanupPending = !(try remapper.stop())
    }

    private func updateStatus() {
        if let toggle, let permissions, let details {
            let toggleState: NSControl.StateValue = enabled ? .on : .off
            if toggle.state != toggleState { toggle.state = toggleState }
            if permissions.isHidden != trusted { permissions.isHidden = trusted }
            let hideDetails = lastError == nil
            if details.isHidden != hideDetails { details.isHidden = hideDetails }
        }
        if let button = statusItem.button {
            let disabled = isPaused || !hasKeyboard
            if displayedDisabled != disabled {
                displayedDisabled = disabled
                button.appearsDisabled = disabled
            }
            let key = lastError ?? statusText
            let isError = lastError != nil
            if displayedToolTipKey != key || displayedToolTipIsError != isError {
                displayedToolTipKey = key
                displayedToolTipIsError = isError
                button.toolTip = isError ? key : "\(appTitle) — \(key)"
            }
        }
        updateSafetyTimer()
    }

    private func updateLoginItem() {
        guard let launchAtLogin else { return }
        let loginStatus = SMAppService.mainApp.status
        launchAtLogin.state = loginStatus == .enabled ? .on : .off
        launchAtLogin.title =
            loginStatus == .requiresApproval ? "Launch at Login — Allow in Settings…" : "Launch at Login"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if toggle == nil {
            let toggle = NSMenuItem(title: "Enable NoCaps", action: #selector(toggleEnabled), keyEquivalent: "")
            let launchAtLogin = NSMenuItem(
                title: "Launch at Login",
                action: #selector(toggleLaunchAtLogin),
                keyEquivalent: ""
            )
            let permissions = NSMenuItem(
                title: "Allow Keyboard Access…",
                action: #selector(openPermissions),
                keyEquivalent: ""
            )
            let details = NSMenuItem(title: "Show Error…", action: #selector(showLastError), keyEquivalent: "")
            menu.addItem(withTitle: appTitle, action: nil, keyEquivalent: "")
            menu.addItem(.separator())
            for item in [toggle, launchAtLogin, permissions, details] {
                item.target = self
                menu.addItem(item)
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit NoCaps", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
                .target = NSApp
            self.toggle = toggle
            self.launchAtLogin = launchAtLogin
            self.permissions = permissions
            self.details = details
        }
        refresh(checkPermission: true, keyboardsChanged: true)
        updateLoginItem()
    }

    @objc private func toggleEnabled() {
        enabled.toggle()
        lastError = nil
        refresh(requestingAccess: enabled)
        showLastError()
    }

    private func refresh(requestingAccess: Bool, preflightedTrust: Bool? = nil) {
        if requestingAccess { trusted = preflightedTrust ?? CGPreflightPostEventAccess() }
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

    @objc private func applicationActivated(_: NSNotification) {
        guard remapper.sessionIsActive, remapper.isRunning || secureInput else { return }
        let nextSecureInput = IsSecureEventInputEnabled()
        if secureInput != nextSecureInput {
            refresh(checkPermission: !nextSecureInput)
        }
    }

    @objc private func sessionChanged(_ notification: NSNotification) {
        let resuming =
            notification.name == NSWorkspace.didWakeNotification
            || notification.name == NSWorkspace.sessionDidBecomeActiveNotification
        do {
            try remapper.updateSession(isActive: resuming && KeyRemapper.isConsoleSession())
        } catch { handleError(error) }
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

private func appVersion() -> String {
    let key = "CFBundleShortVersionString" as CFString
    guard let bundle = CFBundleGetMainBundle(),
        let info = CFBundleGetInfoDictionary(bundle),
        let raw = withExtendedLifetime(
            key,
            {
                CFDictionaryGetValue(info, Unmanaged.passUnretained(key).toOpaque())
            })
    else { return "?" }
    return Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue() as? String ?? "?"
}

let delegate = AppDelegate()
delegate.beginAccessPreflight()
let app = NSApplication.shared
let pid = getpid()
if let bundleID = CFBundleGetMainBundle().flatMap(CFBundleGetIdentifier) as String?,
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .contains(where: { $0.processIdentifier != pid })
{
    _exit(0)
}

app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
