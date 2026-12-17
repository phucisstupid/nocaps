import Foundation

protocol AppLifecycleHost: AnyObject {
    var sessionIsActive: Bool { get }
    var isRemapperRunning: Bool { get }
    var hasRemapperEventTap: Bool { get }
    var isRemapperIdle: Bool { get }
    var isRemapperKeyPressed: Bool { get }
    var hasModalWindow: Bool { get }

    func isConsoleSession() -> Bool
    func isScreenLocked() -> Bool
    func isSecureInputEnabled() -> Bool
    func checkAccessStatus() -> KeyboardAccess.AccessStatus
    func hasAllApplicationsTrust() -> Bool
    func consumeRecentInput() -> Bool
    func checkEventTapEnabled() -> Bool
    func verifyMapping() throws -> Bool
    func verifyMappingIfNeeded() throws -> Bool
    func enterIdle() -> Bool
    func disableIdleMouseTap()
    func rearmIdleMouseTap()
    func startRemapper() throws -> Int
    func stopRemapper() throws -> Bool
    func updateSession(isActive: Bool) throws
    func scheduleSafetyTimer(_ schedule: AppLifecycle.TimerSchedule) -> Bool
    func cancelSafetyTimer()
    func reclaimMemory()
    func statusDidChange(_ snapshot: AppLifecycle.StatusSnapshot)
    func focusModalWindow()
}

final class AppLifecycle {
    enum SafetyMode: Equatable {
        case off
        case cleanupRetry(step: Int)
        case secureInput(elapsed: Int)
        case activeTrailing(step: Int)
        case idleMouseProbe(step: Int)
        case idleSecureInput
    }

    struct TimerSchedule: Equatable {
        let delay: Double
        let tolerance: Double
        let mode: SafetyMode
    }

    enum SessionEvent: Equatable {
        case willSleep
        case didResignActive
        case didWake
        case didBecomeActive
    }

    struct PermissionPromptResult: Equatable {
        let shouldOpenSettings: Bool
        let errorToShow: String?
    }

    enum TerminateDecision: Equatable {
        case terminateNow
        case terminateCancel
    }

    struct StatusSnapshot: Equatable {
        let enabled: Bool
        let trusted: Bool
        let accessStatus: KeyboardAccess.AccessStatus
        let isPaused: Bool
        let appearsDisabled: Bool
        let statusText: String
        let menuTitle: String
        let accessibilityDescription: String
        let toolTip: String
        let toolTipKey: String
        let toolTipIsError: Bool
        let permissionsTitle: String
        let lastError: String?
    }

    static let activeCheckInterval: Double = 1
    static let activeCheckTolerance: Double = 0.25
    static let trailingSecondDelay: Double = 2
    static let trailingSecondTolerance: Double = 0.3
    static let trailingFinalDelay: Double = 3
    static let trailingFinalTolerance: Double = 0.5
    static let backoffCheckInterval: Double = 5
    static let backoffCheckTolerance: Double = 0.5
    static let idleSecureInputInterval: Double = 5
    static let idleSecureInputTolerance: Double = 1
    static let secureInputBackoffSeconds = 15
    static let cleanupFastRetries = 3
    static let mouseProbeDelays: [Double] = [0.25, 2.75]
    static let mouseProbeTolerances: [Double] = [0.05, 0.3]

    private unowned let host: AppLifecycleHost
    let appTitle: String

    private(set) var safetyMode: SafetyMode = .off
    private(set) var safetyTimerArmed = false
    private(set) var accessStatus: KeyboardAccess.AccessStatus = .denied
    private(set) var secureInput = false
    private(set) var screenAsleep = false
    private(set) var screenLocked = false
    private(set) var cleanupPending = false
    private(set) var hasKeyboard = false
    private(set) var enabled = true
    private(set) var lastError: String?
    private var lastErrorFromCleanupFailure = false
    private(set) var modalAlertOpen = false
    private var permissionPromptActive = false

    init(appTitle: String, host: AppLifecycleHost) {
        self.appTitle = appTitle
        self.host = host
    }

    var isModalAlertOpen: Bool {
        modalAlertOpen || host.hasModalWindow
    }

    var trusted: Bool {
        accessStatus.isGranted
    }

    private var screenInactive: Bool {
        screenAsleep || screenLocked
    }

    var isPaused: Bool {
        !enabled || !trusted || secureInput || screenInactive || !host.sessionIsActive
    }

    var statusText: String {
        if !enabled { return lastError == nil ? "paused" : "paused — needs attention" }
        if accessStatus == .limitedToSelectedApps { return "full keyboard access required" }
        if !trusted { return "keyboard access required" }
        if secureInput { return "paused during secure input" }
        if screenLocked { return "paused while screen is locked" }
        if screenAsleep || !host.sessionIsActive { return "paused while session is inactive" }
        return hasKeyboard ? "active" : "waiting for a keyboard"
    }

    private var menuStatusLabel: String {
        if !enabled { return lastError == nil ? "Paused" : "Paused (needs attention)" }
        if accessStatus == .limitedToSelectedApps { return "Full keyboard access required" }
        if !trusted { return "Keyboard access required" }
        if secureInput { return "Paused during secure input" }
        if screenLocked { return "Paused while screen is locked" }
        if screenAsleep || !host.sessionIsActive { return "Paused while session is inactive" }
        return hasKeyboard ? "Active" : "Waiting for a keyboard"
    }

    var statusSnapshot: StatusSnapshot {
        let paused = isPaused
        let currentStatusText = statusText
        let menuTitle = "\(appTitle) — \(menuStatusLabel)"
        let toolTipKey = lastError ?? currentStatusText
        let toolTipIsError = lastError != nil
        return StatusSnapshot(
            enabled: enabled,
            trusted: trusted,
            accessStatus: accessStatus,
            isPaused: paused,
            appearsDisabled: paused || !hasKeyboard,
            statusText: currentStatusText,
            menuTitle: menuTitle,
            accessibilityDescription: menuTitle,
            toolTip: toolTipIsError ? toolTipKey : "\(appTitle) — \(toolTipKey)",
            toolTipKey: toolTipKey,
            toolTipIsError: toolTipIsError,
            permissionsTitle: accessStatus == .limitedToSelectedApps
                ? "Allow Full Keyboard Access…" : "Allow Keyboard Access…",
            lastError: lastError
        )
    }

    static func errorMessage(for error: Error) -> String {
        (error as? NoCapsError)?.errorDescription ?? error.localizedDescription
    }

    static func isSystemSessionEndQuitReason(_ reason: UInt32) -> Bool {
        switch reason {
        case kAELogOut, kAEReallyLogOut, kAERestart, kAEShutDown:
            return true
        default:
            return false
        }
    }

    static func quitReason(from event: NSAppleEventDescriptor?) -> UInt32? {
        guard let event else { return nil }
        let descriptor =
            event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))
            ?? event.paramDescriptor(forKeyword: AEKeyword(kAEQuitReason))
        guard let descriptor else { return nil }
        switch descriptor.descriptorType {
        case typeType:
            return descriptor.typeCodeValue
        case typeEnumerated:
            return descriptor.enumCodeValue
        default:
            return nil
        }
    }

    static func isSystemSessionEndQuitEvent(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let reason = quitReason(from: event) else { return false }
        return isSystemSessionEndQuitReason(reason)
    }

    @discardableResult
    func launch(preflightedStatus: () -> KeyboardAccess.AccessStatus? = { nil }) -> Bool {
        screenLocked = host.isScreenLocked()
        do {
            try host.updateSession(isActive: host.isConsoleSession())
            try stopRemapping()
        } catch {
            handleStopFailure(error)
        }
        let resolvedStatus = preflightedStatus()
        if enabled {
            accessStatus = resolvedStatus ?? host.checkAccessStatus()
            if host.sessionIsActive && !screenLocked && !trusted {
                return true
            }
            refresh()
        } else {
            accessStatus = resolvedStatus ?? host.checkAccessStatus()
            secureInput = host.isSecureInputEnabled()
            updateStatus()
        }
        return false
    }

    func refresh(checkPermission: Bool = false, keyboardsChanged: Bool = false) {
        if checkPermission || (trusted && !host.hasAllApplicationsTrust()) {
            accessStatus = host.checkAccessStatus()
        }
        secureInput = host.isSecureInputEnabled()
        if cleanupPending || (isPaused && (host.isRemapperRunning || host.hasRemapperEventTap || keyboardsChanged)) {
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
                if !host.isRemapperRunning || keyboardsChanged {
                    hasKeyboard = try host.startRemapper() > 0
                }
                clearLastError()
            } catch {
                handleError(error)
            }
        }
        updateStatus()
    }

    @discardableResult
    func focusExistingModalAlert() -> Bool {
        guard isModalAlertOpen || permissionPromptActive else { return false }
        host.focusModalWindow()
        return true
    }

    @discardableResult
    func performModalAlert<T>(fallback: T, _ present: () -> T) -> T {
        guard !isModalAlertOpen else {
            host.focusModalWindow()
            return fallback
        }
        modalAlertOpen = true
        defer { modalAlertOpen = false }
        return present()
    }

    @discardableResult
    func toggleEnabled() -> Bool {
        guard !focusExistingModalAlert() else { return false }
        enabled.toggle()
        clearLastError()
        if enabled {
            guard resumeConsoleSessionIfNeeded() else { return false }
            accessStatus = host.checkAccessStatus()
            if !trusted {
                return true
            }
        }
        refresh()
        return false
    }

    func applyAccessStatus(_ status: KeyboardAccess.AccessStatus) {
        accessStatus = status
        refresh()
    }

    func runPermissionPrompt(
        checkPermission: Bool,
        showActivationError: Bool,
        openSettingsWithoutGuidance: Bool = true,
        permissionModel: KeyboardAccess.PermissionModel = KeyboardAccess.currentPermissionModel,
        confirmGuidance: (KeyboardAccess.PermissionGuidance) -> Bool,
        requestAccess: () -> KeyboardAccess.AccessStatus
    ) -> PermissionPromptResult {
        guard !focusExistingModalAlert() else {
            return PermissionPromptResult(shouldOpenSettings: false, errorToShow: nil)
        }
        permissionPromptActive = true
        defer { permissionPromptActive = false }
        let wasEnabled = enabled
        refresh(checkPermission: checkPermission)
        if trusted {
            let errorToShow =
                showActivationError && host.sessionIsActive && !screenInactive && wasEnabled ? lastError : nil
            return PermissionPromptResult(shouldOpenSettings: false, errorToShow: errorToShow)
        }
        let guidance = KeyboardAccess.guidance(for: accessStatus, model: permissionModel)
        if let guidance {
            guard confirmGuidance(guidance) else {
                return PermissionPromptResult(shouldOpenSettings: false, errorToShow: nil)
            }
        }
        applyAccessStatus(requestAccess())
        if trusted {
            let errorToShow =
                showActivationError && host.sessionIsActive && !screenInactive && wasEnabled ? lastError : nil
            return PermissionPromptResult(shouldOpenSettings: false, errorToShow: errorToShow)
        }
        return PermissionPromptResult(
            shouldOpenSettings: guidance != nil || openSettingsWithoutGuidance,
            errorToShow: nil)
    }

    func handleMenuWillOpen() {
        screenAsleep = false
        screenLocked = host.isScreenLocked()
        guard resumeConsoleSessionIfNeeded() else { return }
        refresh(checkPermission: true, keyboardsChanged: true)
    }

    func handleInputSuspended(error: Error?) {
        if let error {
            handleError(error)
            updateStatus()
        } else {
            refresh(checkPermission: true, keyboardsChanged: true)
        }
    }

    func handleWakeFromIdle() {
        updateSafetyTimer()
    }

    func handleIdleMouseWake() {
        guard host.sessionIsActive, !cleanupPending, !isPaused, host.isRemapperRunning, host.isRemapperIdle else {
            updateSafetyTimer()
            return
        }
        if host.isSecureInputEnabled() {
            safetyMode = .off
            refresh(checkPermission: false)
            return
        }
        scheduleSafetyTimer(
            after: Self.mouseProbeDelays[0], tolerance: Self.mouseProbeTolerances[0],
            mode: .idleMouseProbe(step: 0))
    }

    func handleApplicationActivated() {
        guard host.sessionIsActive, !cleanupPending, enabled, !screenAsleep else {
            return
        }
        if screenLocked {
            screenLocked = host.isScreenLocked()
            if !screenLocked {
                refresh(checkPermission: true)
            }
            return
        }
        if !trusted {
            let nextStatus = host.checkAccessStatus()
            if nextStatus != accessStatus {
                accessStatus = nextStatus
                refresh()
            }
            return
        }
        guard host.isRemapperRunning || secureInput else {
            return
        }
        let nextSecureInput = host.isSecureInputEnabled()
        if secureInput != nextSecureInput {
            refresh(checkPermission: !nextSecureInput)
            return
        }
        guard host.isRemapperRunning else { return }
        guard host.hasAllApplicationsTrust() else {
            refresh(checkPermission: true)
            return
        }
        do {
            guard try host.verifyMapping() else {
                cancelSafetyTimer()
                return
            }
        } catch {
            handleError(error)
            updateStatus()
            return
        }
        if host.isRemapperIdle {
            if case .idleMouseProbe = safetyMode {
                // idleMouseTap is already disabled while a probe is active.
            } else {
                host.disableIdleMouseTap()
            }
            scheduleSafetyTimer(
                after: Self.mouseProbeDelays[0], tolerance: Self.mouseProbeTolerances[0],
                mode: .idleMouseProbe(step: 0))
        }
    }

    func handleScreenSleepChanged(sleeping: Bool) {
        screenAsleep = sleeping
        if !sleeping {
            screenLocked = host.isScreenLocked()
        }
        refresh(checkPermission: !sleeping)
    }

    func handleScreenLockChanged(locked: Bool) {
        screenLocked = locked
        if !locked {
            screenAsleep = false
        }
        refresh(checkPermission: !locked)
    }

    func handleSessionChanged(_ event: SessionEvent) {
        let resuming = event == .didWake || event == .didBecomeActive
        let consoleSession = resuming && host.isConsoleSession()
        if event == .didBecomeActive, consoleSession {
            screenAsleep = false
            screenLocked = host.isScreenLocked()
        } else if event == .didWake, consoleSession {
            if !screenAsleep {
                screenLocked = host.isScreenLocked()
            } else if host.isScreenLocked() {
                screenLocked = true
            }
        }
        do {
            try host.updateSession(isActive: consoleSession)
        } catch {
            handleStopFailure(error)
            updateStatus()
            return
        }
        refresh(checkPermission: resuming)
    }

    func handleShouldTerminate(
        isSystemShutdown: Bool,
        confirmQuitAnyway: (String) -> Bool = { _ in false }
    ) -> TerminateDecision {
        do {
            try stopRemapping()
            cancelSafetyTimer()
            return .terminateNow
        } catch {
            handleStopFailure(error)
            if isSystemShutdown {
                cancelSafetyTimer()
                return .terminateNow
            }
            updateStatus()
            let message =
                "Caps Lock could not be restored. \(Self.errorMessage(for: error))\n"
                + "Keep NoCaps running to retry restoring Caps Lock, or quit anyway and restart your Mac to clear the temporary remap."
            let shouldQuitAnyway = performModalAlert(fallback: false) {
                confirmQuitAnyway(message)
            }
            if shouldQuitAnyway {
                cancelSafetyTimer()
                return .terminateNow
            }
            return .terminateCancel
        }
    }

    @discardableResult
    func handleSignalTerminate() -> Bool {
        cancelSafetyTimer()
        do {
            try stopRemapping()
            cancelSafetyTimer()
            return true
        } catch {
            handleStopFailure(error)
            cancelSafetyTimer()
            return false
        }
    }

    func handleSafetyTimerFired() {
        safetyTimerArmed = false
        switch safetyMode {
        case .off:
            cancelSafetyTimer()
            return
        case .cleanupRetry(let step):
            safetyMode = .cleanupRetry(step: min(step + 1, Self.cleanupFastRetries))
            refresh()
        case .secureInput(let elapsed):
            guard host.sessionIsActive, !cleanupPending, enabled, trusted, !screenInactive, secureInput else {
                safetyMode = .off
                updateSafetyTimer()
                return
            }
            if !host.isSecureInputEnabled() {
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
            guard host.sessionIsActive, !cleanupPending, !isPaused, host.isRemapperRunning, !host.isRemapperIdle else {
                safetyMode = .off
                updateSafetyTimer()
                return
            }
            if host.isSecureInputEnabled() {
                safetyMode = .off
                refresh(checkPermission: false)
                return
            }
            let hadInput = host.consumeRecentInput()
            if host.isRemapperKeyPressed || hadInput {
                do {
                    guard try host.verifyMappingIfNeeded() else {
                        cancelSafetyTimer()
                        return
                    }
                } catch {
                    cancelSafetyTimer()
                    handleError(error)
                    updateStatus()
                    return
                }
                if !host.hasAllApplicationsTrust() {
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
                guard host.checkEventTapEnabled() else {
                    cancelSafetyTimer()
                    return
                }
                scheduleSafetyTimer(
                    after: Self.trailingSecondDelay, tolerance: Self.trailingSecondTolerance,
                    mode: .activeTrailing(step: 1))
            case 1:
                guard host.checkEventTapEnabled() else {
                    cancelSafetyTimer()
                    return
                }
                scheduleSafetyTimer(
                    after: Self.trailingFinalDelay, tolerance: Self.trailingFinalTolerance,
                    mode: .activeTrailing(step: 2))
            default:
                if !host.hasAllApplicationsTrust() {
                    safetyMode = .off
                    refresh(checkPermission: true)
                    return
                }
                do {
                    guard try host.verifyMapping() else {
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
                let enteredIdle = host.enterIdle()
                updateSafetyTimer()
                if enteredIdle { host.reclaimMemory() }
            }
        case .idleMouseProbe(let step):
            guard host.sessionIsActive, !cleanupPending, !isPaused, host.isRemapperRunning, host.isRemapperIdle else {
                safetyMode = .off
                updateSafetyTimer()
                return
            }
            if host.isSecureInputEnabled() {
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
                if !host.hasAllApplicationsTrust() {
                    safetyMode = .off
                    refresh(checkPermission: true)
                    return
                }
                guard host.checkEventTapEnabled() else {
                    cancelSafetyTimer()
                    return
                }
                safetyMode = .off
                host.rearmIdleMouseTap()
                updateSafetyTimer()
            }
        case .idleSecureInput:
            guard host.sessionIsActive, !cleanupPending, !isPaused, host.isRemapperRunning, host.isRemapperIdle else {
                safetyMode = .off
                updateSafetyTimer()
                return
            }
            if !host.hasAllApplicationsTrust() {
                safetyMode = .off
                refresh(checkPermission: true)
                return
            }
            if host.isSecureInputEnabled() {
                safetyMode = .off
                refresh(checkPermission: false)
                return
            }
            guard host.checkEventTapEnabled() else {
                cancelSafetyTimer()
                return
            }
            scheduleSafetyTimer(
                after: Self.idleSecureInputInterval, tolerance: Self.idleSecureInputTolerance,
                mode: .idleSecureInput)
        }
    }

    func updateSafetyTimer() {
        guard host.sessionIsActive else {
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
        guard enabled, trusted, !screenInactive else {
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
        guard host.isRemapperRunning else {
            cancelSafetyTimer()
            return
        }
        if host.isRemapperIdle {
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

    private func cancelSafetyTimer() {
        host.cancelSafetyTimer()
        safetyTimerArmed = false
        safetyMode = .off
    }

    private func scheduleSafetyTimer(after delay: Double, tolerance: Double, mode: SafetyMode) {
        let schedule = TimerSchedule(delay: delay, tolerance: tolerance, mode: mode)
        if host.scheduleSafetyTimer(schedule) {
            safetyMode = mode
            safetyTimerArmed = true
        } else {
            safetyTimerArmed = false
            safetyMode = .off
        }
    }

    private func resumeConsoleSessionIfNeeded() -> Bool {
        guard !host.sessionIsActive, host.isConsoleSession() else { return true }
        do {
            try host.updateSession(isActive: true)
            return true
        } catch {
            handleStopFailure(error)
            updateStatus()
            return false
        }
    }

    private func clearLastError() {
        lastError = nil
        lastErrorFromCleanupFailure = false
    }

    private func handleError(_ error: Error) {
        enabled = false
        lastError = Self.errorMessage(for: error)
        lastErrorFromCleanupFailure = false
        try? stopRemapping()
    }

    private func handleStopFailure(_ error: Error) {
        enabled = false
        lastError = Self.errorMessage(for: error)
        lastErrorFromCleanupFailure = true
        cleanupPending = true
    }

    private func stopRemapping() throws {
        let wasCleanupPending = cleanupPending
        cleanupPending = true
        cleanupPending = !(try host.stopRemapper())
        if wasCleanupPending && !cleanupPending && lastErrorFromCleanupFailure {
            clearLastError()
        }
    }

    private func updateStatus() {
        host.statusDidChange(statusSnapshot)
        updateSafetyTimer()
    }
}
