import AppKit
import Carbon
import Darwin
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum SafetyMode: Equatable {
        case off
        case cleanupRetry(step: Int)
        case secureInput(elapsed: Int)
        case activeTrailing(step: Int)
        case idleMouseProbe(step: Int)
        case idleSecureInput
    }

    private static let reusableTimerInterval: CFTimeInterval = 31_536_000.0
    private static let activeCheckInterval: CFTimeInterval = 1
    private static let activeCheckTolerance: CFTimeInterval = 0.25
    private static let trailingSecondDelay: CFTimeInterval = 2
    private static let trailingSecondTolerance: CFTimeInterval = 0.3
    private static let trailingFinalDelay: CFTimeInterval = 7
    private static let trailingFinalTolerance: CFTimeInterval = 0.5
    private static let backoffCheckInterval: CFTimeInterval = 5
    private static let backoffCheckTolerance: CFTimeInterval = 0.5
    private static let idleSecureInputInterval: CFTimeInterval = 15
    private static let idleSecureInputTolerance: CFTimeInterval = 5
    private static let secureInputBackoffSeconds = 15
    private static let cleanupFastRetries = 3
    private static let mouseProbeDelays: [CFTimeInterval] = [0.25, 2.75]
    private static let mouseProbeTolerances: [CFTimeInterval] = [0.05, 0.3]

    private let remapper = KeyRemapper()
    private let appTitle = "NoCaps \(appVersion())"
    private var preflightThread: pthread_t?
    private var statusItem: NSStatusItem!
    private var toggle: NSMenuItem?
    private var launchAtLogin: NSMenuItem?
    private var permissions: NSMenuItem?
    private var details: NSMenuItem?
    private var timer: CFRunLoopTimer?
    private var safetyTimerArmed = false
    private var safetyMode: SafetyMode = .off
    private var accessStatus: KeyboardAccess.AccessStatus = .denied
    private var trusted: Bool { accessStatus.isGranted }
    private var secureInput = false
    private var screenAsleep = false
    private var cleanupPending = false
    private var hasKeyboard = false
    private var enabled = true
    private var lastError: String?
    private var displayedDisabled: Bool?
    private var displayedToolTipKey: String?
    private var displayedToolTipIsError = false

    deinit {
        if let thread = preflightThread { pthread_join(thread, nil) }
        if let timer { CFRunLoopTimerInvalidate(timer) }
    }

    fileprivate func beginAccessPreflight() {
        var thread: pthread_t?
        if pthread_create(
            &thread, nil,
            { _ in UnsafeMutableRawPointer(bitPattern: KeyboardAccess.checkStatus().rawValue + 1) }, nil)
            == 0
        {
            preflightThread = thread
        }
    }

    private var isPaused: Bool {
        !enabled || !trusted || secureInput || screenAsleep || !remapper.sessionIsActive
    }

    private var statusText: String {
        if !enabled { return lastError == nil ? "paused" : "paused — needs attention" }
        if accessStatus == .limitedToSelectedApps { return "full keyboard access required" }
        if !trusted { return "keyboard access required" }
        if secureInput { return "paused during secure input" }
        if screenAsleep || !remapper.sessionIsActive { return "paused while session is inactive" }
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
        for name in [
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
        ] {
            center.addObserver(self, selector: #selector(screenSleepChanged), name: name, object: nil)
        }
        center.addObserver(
            self, selector: #selector(applicationActivated),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)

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
        remapper.onIdleMouseWake = { [weak self] in self?.handleIdleMouseWake() }
        remapper.monitorKeyboards { [weak self] in self?.refresh(keyboardsChanged: true) }

        do {
            try remapper.updateSession(isActive: KeyRemapper.isConsoleSession())
            try stopRemapping()
        } catch {
            handleStopFailure(error)
        }
        var preflightedStatus: KeyboardAccess.AccessStatus?
        if let thread = preflightThread {
            var result: UnsafeMutableRawPointer?
            pthread_join(thread, &result)
            preflightThread = nil
            let encoded = result.map { UInt(bitPattern: $0) } ?? 0
            preflightedStatus = encoded > 0 ? KeyboardAccess.AccessStatus(rawValue: encoded - 1) : nil
        }
        if enabled {
            refresh(requestingAccess: true, preflightedStatus: preflightedStatus)
        } else {
            accessStatus = preflightedStatus ?? KeyboardAccess.checkStatus()
            secureInput = IsSecureEventInputEnabled()
            updateStatus()
        }
    }

    private func refresh(checkPermission: Bool = false, keyboardsChanged: Bool = false) {
        if checkPermission || (trusted && !KeyboardAccess.hasAllApplicationsTrust()) {
            accessStatus = KeyboardAccess.checkStatus()
        }
        secureInput = IsSecureEventInputEnabled()
        if cleanupPending || (isPaused && (remapper.isRunning || keyboardsChanged)) {
            do {
                try stopRemapping()
            } catch {
                handleStopFailure(error)
                updateStatus()
                return
            }
        }
        if !isPaused {
            do {
                if !remapper.isRunning || keyboardsChanged {
                    hasKeyboard = try remapper.start() > 0
                }
                lastError = nil
            } catch {
                handleError(error)
            }
        }
        updateStatus()
    }

    private func handleSafetyTimerFired(_ firedTimer: CFRunLoopTimer?) {
        guard let firedTimer, timer === firedTimer else { return }
        safetyTimerArmed = false
        switch safetyMode {
        case .off:
            cancelSafetyTimer()
            return
        case .cleanupRetry(let step):
            safetyMode = .cleanupRetry(step: min(step + 1, Self.cleanupFastRetries))
            refresh()
        case .secureInput(let elapsed):
            guard remapper.sessionIsActive, !cleanupPending, enabled, trusted, !screenAsleep, secureInput else {
                safetyMode = .off
                updateSafetyTimer()
                return
            }
            if !IsSecureEventInputEnabled() {
                safetyMode = .off
                refresh(checkPermission: true)
                return
            }
            let delta = elapsed < Self.secureInputBackoffSeconds ? 1 : 5
            let nextElapsed = min(elapsed + delta, Self.secureInputBackoffSeconds)
            let delay =
                nextElapsed < Self.secureInputBackoffSeconds
                ? Self.activeCheckInterval : Self.backoffCheckInterval
            let tolerance =
                nextElapsed < Self.secureInputBackoffSeconds
                ? Self.activeCheckTolerance : Self.backoffCheckTolerance
            scheduleSafetyTimer(after: delay, tolerance: tolerance, mode: .secureInput(elapsed: nextElapsed))
        case .activeTrailing(let step):
            guard remapper.sessionIsActive, !cleanupPending, !isPaused, remapper.isRunning, !remapper.isIdle else {
                safetyMode = .off
                updateSafetyTimer()
                return
            }
            if IsSecureEventInputEnabled() {
                safetyMode = .off
                refresh(checkPermission: false)
                return
            }
            let hadInput = remapper.consumeRecentInput()
            if remapper.isKeyPressed || hadInput {
                do {
                    guard try remapper.verifyMappingIfNeeded() else {
                        cancelSafetyTimer()
                        return
                    }
                } catch {
                    cancelSafetyTimer()
                    handleError(error)
                    updateStatus()
                    return
                }
                if !KeyboardAccess.hasAllApplicationsTrust() {
                    safetyMode = .off
                    refresh(checkPermission: true)
                    return
                }
                scheduleSafetyTimer(
                    after: Self.activeCheckInterval, tolerance: Self.activeCheckTolerance,
                    mode: .activeTrailing(step: 0))
                return
            }
            switch step {
            case 0:
                guard remapper.checkEventTapEnabled() else {
                    cancelSafetyTimer()
                    return
                }
                scheduleSafetyTimer(
                    after: Self.trailingSecondDelay, tolerance: Self.trailingSecondTolerance,
                    mode: .activeTrailing(step: 1))
            case 1:
                guard remapper.checkEventTapEnabled() else {
                    cancelSafetyTimer()
                    return
                }
                scheduleSafetyTimer(
                    after: Self.trailingFinalDelay, tolerance: Self.trailingFinalTolerance,
                    mode: .activeTrailing(step: 2))
            default:
                if !KeyboardAccess.hasAllApplicationsTrust() {
                    safetyMode = .off
                    refresh(checkPermission: true)
                    return
                }
                do {
                    guard try remapper.verifyMapping() else {
                        cancelSafetyTimer()
                        return
                    }
                } catch {
                    cancelSafetyTimer()
                    handleError(error)
                    updateStatus()
                    return
                }
                safetyMode = .off
                let enteredIdle = remapper.enterIdle()
                updateSafetyTimer()
                if enteredIdle { malloc_zone_pressure_relief(nil, 0) }
            }
        case .idleMouseProbe(let step):
            guard remapper.sessionIsActive, !cleanupPending, !isPaused, remapper.isRunning, remapper.isIdle else {
                safetyMode = .off
                updateSafetyTimer()
                return
            }
            if IsSecureEventInputEnabled() {
                safetyMode = .off
                refresh(checkPermission: false)
                return
            }
            let nextStep = step + 1
            if nextStep < Self.mouseProbeDelays.count {
                scheduleSafetyTimer(
                    after: Self.mouseProbeDelays[nextStep], tolerance: Self.mouseProbeTolerances[nextStep],
                    mode: .idleMouseProbe(step: nextStep))
            } else {
                if !KeyboardAccess.hasAllApplicationsTrust() {
                    safetyMode = .off
                    refresh(checkPermission: true)
                    return
                }
                guard remapper.checkEventTapEnabled() else {
                    cancelSafetyTimer()
                    return
                }
                safetyMode = .off
                remapper.rearmIdleMouseTap()
                updateSafetyTimer()
            }
        case .idleSecureInput:
            guard remapper.sessionIsActive, !cleanupPending, !isPaused, remapper.isRunning, remapper.isIdle else {
                safetyMode = .off
                updateSafetyTimer()
                return
            }
            if !KeyboardAccess.hasAllApplicationsTrust() {
                safetyMode = .off
                refresh(checkPermission: true)
                return
            }
            if IsSecureEventInputEnabled() {
                safetyMode = .off
                refresh(checkPermission: false)
                return
            }
            guard remapper.checkEventTapEnabled() else {
                cancelSafetyTimer()
                return
            }
            scheduleSafetyTimer(
                after: Self.idleSecureInputInterval, tolerance: Self.idleSecureInputTolerance,
                mode: .idleSecureInput)
        }
    }

    private func handleIdleMouseWake() {
        guard remapper.sessionIsActive, !cleanupPending, !isPaused, remapper.isRunning, remapper.isIdle else {
            updateSafetyTimer()
            return
        }
        if IsSecureEventInputEnabled() {
            safetyMode = .off
            refresh(checkPermission: false)
            return
        }
        scheduleSafetyTimer(
            after: Self.mouseProbeDelays[0], tolerance: Self.mouseProbeTolerances[0],
            mode: .idleMouseProbe(step: 0))
    }

    private func cancelSafetyTimer() {
        if let timer {
            CFRunLoopTimerInvalidate(timer)
            self.timer = nil
        }
        safetyTimerArmed = false
        safetyMode = .off
    }

    private func scheduleSafetyTimer(
        after delay: CFTimeInterval, tolerance: CFTimeInterval, mode: SafetyMode
    ) {
        let fireDate = CFAbsoluteTimeGetCurrent() + delay
        if let timer, CFRunLoopTimerIsValid(timer) {
            safetyMode = mode
            safetyTimerArmed = true
            CFRunLoopTimerSetTolerance(timer, tolerance)
            CFRunLoopTimerSetNextFireDate(timer, fireDate)
            return
        }
        if let timer {
            CFRunLoopTimerInvalidate(timer)
            self.timer = nil
        }
        var context = CFRunLoopTimerContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        guard
            let next = CFRunLoopTimerCreate(
                kCFAllocatorDefault, fireDate, Self.reusableTimerInterval, 0, 0,
                { firedTimer, info in
                    guard let info else { return }
                    Unmanaged<AppDelegate>.fromOpaque(info).takeUnretainedValue().handleSafetyTimerFired(firedTimer)
                }, &context)
        else {
            safetyTimerArmed = false
            safetyMode = .off
            return
        }
        CFRunLoopTimerSetTolerance(next, tolerance)
        timer = next
        safetyMode = mode
        safetyTimerArmed = true
        CFRunLoopAddTimer(CFRunLoopGetMain(), next, .commonModes)
    }

    private func updateSafetyTimer() {
        guard remapper.sessionIsActive else {
            cancelSafetyTimer()
            return
        }
        if cleanupPending {
            if case .cleanupRetry(let step) = safetyMode {
                if !safetyTimerArmed {
                    let delay = step < Self.cleanupFastRetries ? Self.activeCheckInterval : Self.backoffCheckInterval
                    let tolerance =
                        step < Self.cleanupFastRetries ? Self.activeCheckTolerance : Self.backoffCheckTolerance
                    scheduleSafetyTimer(after: delay, tolerance: tolerance, mode: .cleanupRetry(step: step))
                }
            } else {
                scheduleSafetyTimer(
                    after: Self.activeCheckInterval, tolerance: Self.activeCheckTolerance,
                    mode: .cleanupRetry(step: 0))
            }
            return
        }
        guard enabled, trusted, !screenAsleep else {
            cancelSafetyTimer()
            return
        }
        if secureInput {
            if case .secureInput = safetyMode, safetyTimerArmed { return }
            scheduleSafetyTimer(
                after: Self.activeCheckInterval, tolerance: Self.activeCheckTolerance,
                mode: .secureInput(elapsed: 0))
            return
        }
        guard remapper.isRunning else {
            cancelSafetyTimer()
            return
        }
        if remapper.isIdle {
            if safetyTimerArmed {
                switch safetyMode {
                case .idleMouseProbe, .idleSecureInput: return
                default: break
                }
            }
            scheduleSafetyTimer(
                after: Self.idleSecureInputInterval, tolerance: Self.idleSecureInputTolerance,
                mode: .idleSecureInput)
            return
        }
        if case .activeTrailing = safetyMode, safetyTimerArmed { return }
        scheduleSafetyTimer(
            after: Self.activeCheckInterval, tolerance: Self.activeCheckTolerance,
            mode: .activeTrailing(step: 0))
    }

    private func handleError(_ error: Error) {
        enabled = false
        lastError = errorMessage(for: error)
        try? stopRemapping()
    }

    private func handleStopFailure(_ error: Error) {
        enabled = false
        lastError = errorMessage(for: error)
        cleanupPending = true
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
            let permissionsTitle =
                accessStatus == .limitedToSelectedApps
                ? "Allow Full Keyboard Access…" : "Allow Keyboard Access…"
            if permissions.title != permissionsTitle { permissions.title = permissionsTitle }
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
        let status = SMAppService.mainApp.status
        launchAtLogin.state = status == .enabled ? .on : .off
        launchAtLogin.title = status == .requiresApproval ? "Launch at Login — Allow in Settings…" : "Launch at Login"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        screenAsleep = false
        if toggle == nil {
            let items = [
                NSMenuItem(title: "Enable NoCaps", action: #selector(toggleEnabled), keyEquivalent: ""),
                NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: ""),
                NSMenuItem(title: "Allow Keyboard Access…", action: #selector(openPermissions), keyEquivalent: ""),
                NSMenuItem(title: "Show Error…", action: #selector(showLastError), keyEquivalent: ""),
            ]
            menu.addItem(withTitle: appTitle, action: nil, keyEquivalent: "")
            menu.addItem(.separator())
            for item in items {
                item.target = self
                menu.addItem(item)
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit NoCaps", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
                .target = NSApp
            (toggle, launchAtLogin, permissions, details) = (items[0], items[1], items[2], items[3])
        }
        refresh(checkPermission: true, keyboardsChanged: true)
        updateLoginItem()
    }

    func menuDidClose(_: NSMenu) {
        malloc_zone_pressure_relief(nil, 0)
    }

    @objc private func toggleEnabled() {
        enabled.toggle()
        lastError = nil
        refresh(requestingAccess: enabled)
        showLastError()
    }

    private func refresh(requestingAccess: Bool, preflightedStatus: KeyboardAccess.AccessStatus? = nil) {
        if requestingAccess { accessStatus = preflightedStatus ?? KeyboardAccess.checkStatus() }
        if requestingAccess && !trusted { openPermissions() } else { refresh() }
    }

    @objc private func openPermissions() {
        NSApp.activate(ignoringOtherApps: true)
        if let guidance = KeyboardAccess.guidance(for: accessStatus) {
            refresh()
            guard !trusted else { return }
            guard showPermissionGuidance(guidance) else { return }
        }
        accessStatus = KeyboardAccess.requestAccess()
        refresh()
        if !trusted, let url = URL(string: KeyboardAccess.settingsURLString()) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            if service.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            } else {
                showError("Could not change Launch at Login. \(errorMessage(for: error))")
            }
        }
        updateLoginItem()
    }

    @objc private func applicationActivated(_: NSNotification) {
        guard remapper.sessionIsActive, !cleanupPending, !screenAsleep, remapper.isRunning || secureInput else {
            return
        }
        let nextSecureInput = IsSecureEventInputEnabled()
        if secureInput != nextSecureInput {
            refresh(checkPermission: !nextSecureInput)
            return
        }
        guard remapper.isRunning else { return }
        guard KeyboardAccess.hasAllApplicationsTrust() else {
            refresh(checkPermission: true)
            return
        }
        do {
            guard try remapper.verifyMapping() else {
                cancelSafetyTimer()
                return
            }
        } catch {
            handleError(error)
            updateStatus()
            return
        }
        if remapper.isIdle {
            if case .idleMouseProbe = safetyMode {
                // idleMouseTap is already disabled while a probe is active.
            } else {
                remapper.disableIdleMouseTap()
            }
            scheduleSafetyTimer(
                after: Self.mouseProbeDelays[0], tolerance: Self.mouseProbeTolerances[0],
                mode: .idleMouseProbe(step: 0))
        }
    }

    @objc private func screenSleepChanged(_ notification: NSNotification) {
        let sleeping = notification.name == NSWorkspace.screensDidSleepNotification
        screenAsleep = sleeping
        refresh(checkPermission: !sleeping)
    }

    @objc private func sessionChanged(_ notification: NSNotification) {
        let resuming =
            notification.name == NSWorkspace.didWakeNotification
            || notification.name == NSWorkspace.sessionDidBecomeActiveNotification
        let consoleSession = resuming && KeyRemapper.isConsoleSession()
        if notification.name == NSWorkspace.sessionDidBecomeActiveNotification, consoleSession {
            screenAsleep = false
        }
        do {
            try remapper.updateSession(isActive: consoleSession)
        } catch {
            handleStopFailure(error)
            updateStatus()
            return
        }
        refresh(checkPermission: resuming)
    }

    @objc private func showLastError() {
        if let lastError { showError(lastError) }
    }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        do {
            try stopRemapping()
            return .terminateNow
        } catch {
            handleStopFailure(error)
            updateStatus()
            showError(
                "Caps Lock could not be restored. \(errorMessage(for: error))\nTry quitting again, or restart your Mac to clear the temporary remap."
            )
            return .terminateCancel
        }
    }

    private func showPermissionGuidance(_ guidance: KeyboardAccess.PermissionGuidance) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let shouldOpen = autoreleasepool {
            let alert = NSAlert()
            alert.messageText = guidance.title
            alert.informativeText = guidance.message
            alert.alertStyle = .informational
            alert.addButton(withTitle: guidance.openButtonTitle)
            alert.addButton(withTitle: "Later")
            return alert.runModal() == .alertFirstButtonReturn
        }
        malloc_zone_pressure_relief(nil, 0)
        return shouldOpen
    }

    private func showError(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        autoreleasepool {
            let alert = NSAlert()
            alert.messageText = "NoCaps needs attention"
            alert.informativeText = message
            alert.alertStyle = .warning
            alert.runModal()
        }
        malloc_zone_pressure_relief(nil, 0)
    }
}

private func errorMessage(for error: Error) -> String {
    (error as? NoCapsError)?.errorDescription ?? error.localizedDescription
}

private func acquireInstanceLock() -> Int32? {
    let length = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
    guard length > 1 else { return nil }
    var buffer = [CChar](repeating: 0, count: length)
    let written = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, length)
    guard written > 1, written <= length else { return nil }
    let rawDir = String(cString: buffer)
    let dir = rawDir.hasSuffix("/") ? rawDir : "\(rawDir)/"
    let lockPath = "\(dir)app.nocaps.NoCaps.lock"
    let fd = open(lockPath, O_CREAT | O_RDONLY | O_CLOEXEC, 0o600)
    guard fd >= 0 else { return nil }
    while flock(fd, LOCK_EX | LOCK_NB) != 0 {
        if errno == EINTR { continue }
        let err = errno
        _ = close(fd)
        if err == EWOULDBLOCK { _exit(0) }
        return nil
    }
    return fd
}

private func appVersion() -> String {
    let key = "CFBundleShortVersionString" as CFString
    guard let bundle = CFBundleGetMainBundle(),
        let info = CFBundleGetInfoDictionary(bundle),
        let raw = withExtendedLifetime(key, { CFDictionaryGetValue(info, Unmanaged.passUnretained(key).toOpaque()) })
    else { return "?" }
    return Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue() as? String ?? "?"
}

// Keep the lock file descriptor open for the process lifetime; the kernel releases the flock on exit.
_ = acquireInstanceLock()
let delegate = AppDelegate()
delegate.beginAccessPreflight()
let app = NSApplication.shared
let pid = getpid()
if let bundleID = CFBundleGetMainBundle().flatMap(CFBundleGetIdentifier) as String?,
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains(where: {
        $0.processIdentifier != pid
    })
{
    _exit(0)
}
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
