import Foundation

private struct LifecycleFailure: Error {}

private final class MockLifecycleHost: AppLifecycleHost {
    var consoleSession = true
    var screenLocked = false
    var sessionIsActive = false
    var isRemapperRunning = false
    var hasRemapperEventTap = false
    var isRemapperIdle = false
    var isRemapperKeyPressed = false
    var hasModalWindow = false

    var secureInputEnabled = false
    var accessStatus: KeyboardAccess.AccessStatus = .granted
    var allAppsTrust = true
    var recentInput = false
    var eventTapEnabled = true
    var startKeyboardCount = 1
    var stopReturns = true
    var enterIdleReturns = true
    var scheduleTimerReturns = true

    var startError: Error?
    var stopError: Error?
    var updateSessionError: Error?
    var activateSessionError: Error?
    var verifyError: Error?
    var verifyIfNeededError: Error?
    var verifyReturns = true
    var verifyIfNeededReturns = true

    var schedules: [AppLifecycle.TimerSchedule] = []
    var cancelCount = 0
    var reclaimCount = 0
    var startCount = 0
    var stopCount = 0
    var verifyCount = 0
    var verifyIfNeededCount = 0
    var checkAccessCount = 0
    var screenLockedCheckCount = 0
    var secureInputCheckCount = 0
    var checkTapCount = 0
    var disableIdleMouseTapCount = 0
    var rearmIdleMouseTapCount = 0
    var enterIdleCount = 0
    var focusModalCount = 0
    var snapshots: [AppLifecycle.StatusSnapshot] = []
    var callOrder: [String] = []

    func isConsoleSession() -> Bool { consoleSession }
    func isScreenLocked() -> Bool {
        screenLockedCheckCount += 1
        return screenLocked
    }

    func isSecureInputEnabled() -> Bool {
        secureInputCheckCount += 1
        return secureInputEnabled
    }

    func checkAccessStatus() -> KeyboardAccess.AccessStatus {
        checkAccessCount += 1
        return accessStatus
    }

    func hasAllApplicationsTrust() -> Bool { allAppsTrust }

    func consumeRecentInput() -> Bool {
        let had = recentInput
        recentInput = false
        return had
    }

    func checkEventTapEnabled() -> Bool {
        checkTapCount += 1
        return eventTapEnabled
    }

    func verifyMapping() throws -> Bool {
        verifyCount += 1
        if let verifyError { throw verifyError }
        return verifyReturns
    }

    func verifyMappingIfNeeded() throws -> Bool {
        verifyIfNeededCount += 1
        if let verifyIfNeededError { throw verifyIfNeededError }
        return verifyIfNeededReturns
    }

    func enterIdle() -> Bool {
        enterIdleCount += 1
        if enterIdleReturns {
            isRemapperIdle = true
            return true
        }
        return false
    }

    func disableIdleMouseTap() {
        disableIdleMouseTapCount += 1
    }

    func rearmIdleMouseTap() {
        rearmIdleMouseTapCount += 1
    }

    func startRemapper() throws -> Int {
        startCount += 1
        callOrder.append("start")
        if let startError { throw startError }
        if startKeyboardCount > 0 {
            isRemapperRunning = true
            hasRemapperEventTap = true
            isRemapperIdle = false
        } else {
            isRemapperRunning = false
            hasRemapperEventTap = false
            isRemapperIdle = false
        }
        return startKeyboardCount
    }

    func stopRemapper() throws -> Bool {
        stopCount += 1
        callOrder.append("stop")
        isRemapperRunning = false
        hasRemapperEventTap = false
        isRemapperIdle = false
        if let stopError { throw stopError }
        return sessionIsActive && stopReturns
    }

    func updateSession(isActive: Bool) throws {
        callOrder.append("updateSession:\(isActive)")
        let wasActive = sessionIsActive
        if !wasActive, isActive, let activateSessionError {
            throw activateSessionError
        }
        defer { sessionIsActive = isActive }
        if wasActive, !isActive {
            isRemapperRunning = false
            hasRemapperEventTap = false
            isRemapperIdle = false
            if let updateSessionError { throw updateSessionError }
        }
    }

    func scheduleSafetyTimer(_ schedule: AppLifecycle.TimerSchedule) -> Bool {
        guard scheduleTimerReturns else { return false }
        schedules.append(schedule)
        return true
    }

    func cancelSafetyTimer() {
        cancelCount += 1
    }

    func reclaimMemory() {
        reclaimCount += 1
    }

    func statusDidChange(_ snapshot: AppLifecycle.StatusSnapshot) {
        snapshots.append(snapshot)
    }

    func focusModalWindow() {
        focusModalCount += 1
    }
}

func checkAppLifecycle() {
    checkLaunchAndStatusDerivation()
    checkActiveTrailingAndDeepIdle()
    checkSecureInputBackoffAndExit()
    checkCleanupRetryBackoffAndRecovery()
    checkIdleMouseProbeAndIdleSecureInput()
    checkApplicationActivatedAndPausedGuards()
    checkScreenSleepSessionAndMenu()
    checkToggleSuspendedTapAndTerminate()
    checkPermissionPromptFlows()
    checkModalReentrancyGuards()
    print(
        "App lifecycle: launch, status derivation, 6-mode SafetyMode transitions, backoff, probes, sleep/session, permissions, modals, and termination passed"
    )
}

private func checkLaunchAndStatusDerivation() {
    // Happy-path launch overlaps preflight after updateSession/stopRemapper and enters activeTrailing(0).
    let host = MockLifecycleHost()
    let lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: host)
    let needsPermission = lifecycle.launch(preflightedStatus: {
        host.callOrder.append("preflight")
        return .granted
    })
    check(!needsPermission)
    check(host.callOrder == ["updateSession:true", "stop", "preflight", "start"])
    check(host.checkAccessCount == 0 && lifecycle.trusted && lifecycle.hasKeyboard && !lifecycle.isPaused)
    check(lifecycle.safetyMode == .activeTrailing(step: 0) && lifecycle.safetyTimerArmed)
    check(
        host.schedules == [
            AppLifecycle.TimerSchedule(
                delay: AppLifecycle.activeCheckInterval,
                tolerance: AppLifecycle.activeCheckTolerance,
                mode: .activeTrailing(step: 0))
        ])
    let activeSnap = lifecycle.statusSnapshot
    check(
        activeSnap.statusText == "active"
            && activeSnap.menuTitle == "NoCaps 2.2 — Active"
            && activeSnap.accessibilityDescription == "NoCaps 2.2 — Active"
            && activeSnap.toolTip == "NoCaps 2.2 — active"
            && !activeSnap.toolTipIsError
            && !activeSnap.appearsDisabled
            && activeSnap.permissionsTitle == "Allow Keyboard Access…")

    // Launch with zero keyboards waits cleanly with timer off.
    let noKbdHost = MockLifecycleHost()
    noKbdHost.startKeyboardCount = 0
    let noKbd = AppLifecycle(appTitle: "NoCaps 2.2", host: noKbdHost)
    check(!noKbd.launch(preflightedStatus: { .granted }))
    check(!noKbd.hasKeyboard && noKbd.safetyMode == .off && !noKbd.safetyTimerArmed)
    check(
        noKbd.statusSnapshot.statusText == "waiting for a keyboard"
            && noKbd.statusSnapshot.menuTitle == "NoCaps 2.2 — Waiting for a keyboard"
            && noKbd.statusSnapshot.accessibilityDescription == "NoCaps 2.2 — Waiting for a keyboard"
            && noKbd.statusSnapshot.toolTip == "NoCaps 2.2 — waiting for a keyboard"
            && noKbd.statusSnapshot.appearsDisabled)

    // Launch on console with denied / limitedToSelectedApps requests permission flow without redundant checkAccessStatus.
    for (status, expectedText, expectedMenuTitle, expectedTitle) in [
        (
            KeyboardAccess.AccessStatus.denied, "keyboard access required",
            "NoCaps 2.2 — Keyboard access required", "Allow Keyboard Access…"
        ),
        (
            .limitedToSelectedApps, "full keyboard access required",
            "NoCaps 2.2 — Full keyboard access required", "Allow Full Keyboard Access…"
        ),
    ] {
        let permHost = MockLifecycleHost()
        let permLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: permHost)
        check(permLifecycle.launch(preflightedStatus: { status }))
        check(permHost.checkAccessCount == 0)
        permLifecycle.refresh(checkPermission: false)
        check(permHost.checkAccessCount == 0)
        check(
            permLifecycle.accessStatus == status
                && permLifecycle.statusSnapshot.statusText == expectedText
                && permLifecycle.statusSnapshot.menuTitle == expectedMenuTitle
                && permLifecycle.statusSnapshot.accessibilityDescription == expectedMenuTitle
                && permLifecycle.statusSnapshot.permissionsTitle == expectedTitle
                && permLifecycle.statusSnapshot.appearsDisabled
                && permHost.snapshots.last?.menuTitle == expectedMenuTitle)
    }

    // Launch off-console with denied access does NOT trigger modal permission prompt.
    let bgHost = MockLifecycleHost()
    bgHost.consoleSession = false
    let bgLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: bgHost)
    check(!bgLifecycle.launch(preflightedStatus: { .denied }))
    check(!bgHost.sessionIsActive && bgLifecycle.cleanupPending && bgLifecycle.safetyMode == .off)

    // Launch while screen is already locked restores any prior remap but never activates on the lock screen.
    let lockedHost = MockLifecycleHost()
    lockedHost.screenLocked = true
    let lockedLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: lockedHost)
    check(!lockedLifecycle.launch(preflightedStatus: { .granted }))
    check(
        lockedLifecycle.screenLocked && lockedLifecycle.isPaused && !lockedHost.isRemapperRunning
            && lockedHost.startCount == 0 && lockedHost.stopCount == 1
            && lockedLifecycle.safetyMode == .off && !lockedLifecycle.safetyTimerArmed
            && lockedLifecycle.statusSnapshot.statusText == "paused while screen is locked"
            && lockedLifecycle.statusSnapshot.appearsDisabled)
    lockedHost.screenLocked = false
    lockedLifecycle.handleScreenLockChanged(locked: false)
    check(!lockedLifecycle.screenLocked && lockedHost.isRemapperRunning && lockedHost.startCount == 1)

    // Launch while screen is already locked and untrusted must NOT pop a modal permission prompt behind the lock screen.
    for status in [KeyboardAccess.AccessStatus.denied, .limitedToSelectedApps] {
        let lockedUntrustedHost = MockLifecycleHost()
        lockedUntrustedHost.screenLocked = true
        let lockedUntrusted = AppLifecycle(appTitle: "NoCaps 2.2", host: lockedUntrustedHost)
        check(!lockedUntrusted.launch(preflightedStatus: { status }))
        check(
            lockedUntrusted.screenLocked && lockedUntrusted.isPaused && !lockedUntrustedHost.isRemapperRunning
                && lockedUntrustedHost.startCount == 0 && lockedUntrusted.safetyMode == .off)
    }

    // Launch with initial stop failure disables with error tooltip and arms cleanupRetry(0).
    let failHost = MockLifecycleHost()
    failHost.stopError = NoCapsError("Could not read journal.")
    let failLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: failHost)
    check(!failLifecycle.launch(preflightedStatus: { .granted }))
    check(!failLifecycle.enabled && failLifecycle.cleanupPending)
    check(failLifecycle.safetyMode == .cleanupRetry(step: 0) && failLifecycle.safetyTimerArmed)
    check(
        failLifecycle.statusSnapshot.statusText == "paused — needs attention"
            && failLifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Paused (needs attention)"
            && failLifecycle.statusSnapshot.accessibilityDescription == "NoCaps 2.2 — Paused (needs attention)"
            && failLifecycle.statusSnapshot.toolTip == "Could not read journal."
            && failLifecycle.statusSnapshot.toolTipIsError
            && failLifecycle.statusSnapshot.appearsDisabled)
}

private func checkActiveTrailingAndDeepIdle() {
    let host = MockLifecycleHost()
    let lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: host)
    check(!lifecycle.launch(preflightedStatus: { .granted }))
    host.schedules.removeAll()

    // Recent input or pressed key keeps activeTrailing(step: 0) at 1s and verifies mapping if needed.
    host.recentInput = true
    lifecycle.handleSafetyTimerFired()
    check(
        host.verifyIfNeededCount == 1
            && lifecycle.safetyMode == .activeTrailing(step: 0)
            && host.schedules.last
                == AppLifecycle.TimerSchedule(
                    delay: AppLifecycle.activeCheckInterval,
                    tolerance: AppLifecycle.activeCheckTolerance,
                    mode: .activeTrailing(step: 0))
    )

    host.isRemapperKeyPressed = true
    lifecycle.handleSafetyTimerFired()
    check(host.verifyIfNeededCount == 2 && lifecycle.safetyMode == .activeTrailing(step: 0))
    host.isRemapperKeyPressed = false

    // Verify tightened trailing and Deep Idle Secure Input cadences.
    check(
        AppLifecycle.trailingFinalDelay == 3
            && AppLifecycle.idleSecureInputInterval == 5
            && AppLifecycle.idleSecureInputTolerance == 1)

    // No input steps 0 -> 1 (2s) -> 2 (3s) -> Deep Idle (.idleSecureInput 5s ± 1s) + reclaimMemory().
    lifecycle.handleSafetyTimerFired()
    check(
        host.checkTapCount == 1
            && lifecycle.safetyMode == .activeTrailing(step: 1)
            && host.schedules.last
                == AppLifecycle.TimerSchedule(
                    delay: AppLifecycle.trailingSecondDelay,
                    tolerance: AppLifecycle.trailingSecondTolerance,
                    mode: .activeTrailing(step: 1))
    )

    // Input mid-trailing resets cleanly back to step 0 (1s).
    host.recentInput = true
    lifecycle.handleSafetyTimerFired()
    check(host.verifyIfNeededCount == 3 && lifecycle.safetyMode == .activeTrailing(step: 0))

    // Walk full trailing sequence 0 -> 1 -> 2 -> Deep Idle.
    lifecycle.handleSafetyTimerFired()
    check(lifecycle.safetyMode == .activeTrailing(step: 1))
    lifecycle.handleSafetyTimerFired()
    check(
        lifecycle.safetyMode == .activeTrailing(step: 2)
            && host.schedules.last
                == AppLifecycle.TimerSchedule(
                    delay: AppLifecycle.trailingFinalDelay,
                    tolerance: AppLifecycle.trailingFinalTolerance,
                    mode: .activeTrailing(step: 2))
    )
    lifecycle.handleSafetyTimerFired()
    check(
        host.verifyCount == 1 && host.enterIdleCount == 1 && host.isRemapperIdle && host.reclaimCount == 1
            && lifecycle.safetyMode == .idleSecureInput
            && host.schedules.last
                == AppLifecycle.TimerSchedule(
                    delay: AppLifecycle.idleSecureInputInterval,
                    tolerance: AppLifecycle.idleSecureInputTolerance,
                    mode: .idleSecureInput)
    )

    // Waking from Deep Idle transitions immediately back to activeTrailing(step: 0).
    host.isRemapperIdle = false
    lifecycle.handleWakeFromIdle()
    check(lifecycle.safetyMode == .activeTrailing(step: 0) && lifecycle.safetyTimerArmed)

    // enterIdle() returning false skips reclaimMemory() and reschedules activeTrailing(step: 0).
    host.enterIdleReturns = false
    let reclaimBefore = host.reclaimCount
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    check(
        !host.isRemapperIdle && host.reclaimCount == reclaimBefore
            && lifecycle.safetyMode == .activeTrailing(step: 0))
    host.enterIdleReturns = true

    // Event tap disabled at step 0 cancels safety timer.
    host.eventTapEnabled = false
    lifecycle.handleSafetyTimerFired()
    check(lifecycle.safetyMode == .off && !lifecycle.safetyTimerArmed)
    host.eventTapEnabled = true

    // Mapping verification error during active input disables NoCaps with error and stops remapper.
    lifecycle.refresh(keyboardsChanged: true)
    host.recentInput = true
    host.verifyIfNeededError = NoCapsError("Another app changed Caps Lock.")
    lifecycle.handleSafetyTimerFired()
    check(
        !lifecycle.enabled && lifecycle.lastError == "Another app changed Caps Lock."
            && !host.isRemapperRunning && lifecycle.safetyMode == .off)
    host.verifyIfNeededError = nil

    // Downgrade to per-app access at trailing final step pauses and stops remapper.
    check(!lifecycle.toggleEnabled())
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    host.allAppsTrust = false
    host.accessStatus = .limitedToSelectedApps
    lifecycle.handleSafetyTimerFired()
    check(
        lifecycle.accessStatus == .limitedToSelectedApps && !host.isRemapperRunning
            && lifecycle.safetyMode == .off)
}

private func checkSecureInputBackoffAndExit() {
    let host = MockLifecycleHost()
    let lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: host)
    check(!lifecycle.launch(preflightedStatus: { .granted }))
    host.schedules.removeAll()

    // Secure Input detected during activeTrailing pauses remapper and arms secureInput(elapsed: 0).
    host.secureInputEnabled = true
    lifecycle.handleSafetyTimerFired()
    check(
        lifecycle.secureInput && lifecycle.isPaused && !host.isRemapperRunning
            && lifecycle.statusSnapshot.statusText == "paused during secure input"
            && lifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Paused during secure input"
            && lifecycle.statusSnapshot.accessibilityDescription == "NoCaps 2.2 — Paused during secure input"
            && lifecycle.safetyMode == .secureInput(elapsed: 0)
            && host.schedules.last
                == AppLifecycle.TimerSchedule(
                    delay: AppLifecycle.activeCheckInterval,
                    tolerance: AppLifecycle.activeCheckTolerance,
                    mode: .secureInput(elapsed: 0))
    )

    // 14 ticks stay at 1s (elapsed 1...14); 15th tick backs off to 5s (elapsed 15).
    for expectedElapsed in 1..<AppLifecycle.secureInputBackoffSeconds {
        lifecycle.handleSafetyTimerFired()
        check(
            lifecycle.safetyMode == .secureInput(elapsed: expectedElapsed)
                && host.schedules.last
                    == AppLifecycle.TimerSchedule(
                        delay: AppLifecycle.activeCheckInterval,
                        tolerance: AppLifecycle.activeCheckTolerance,
                        mode: .secureInput(elapsed: expectedElapsed))
        )
    }
    lifecycle.handleSafetyTimerFired()
    check(
        lifecycle.safetyMode == .secureInput(elapsed: AppLifecycle.secureInputBackoffSeconds)
            && host.schedules.last
                == AppLifecycle.TimerSchedule(
                    delay: AppLifecycle.backoffCheckInterval,
                    tolerance: AppLifecycle.backoffCheckTolerance,
                    mode: .secureInput(elapsed: AppLifecycle.secureInputBackoffSeconds))
    )

    // Refresh while armed in backoff does not reset elapsed back to 0.
    let scheduleCountBeforeRefresh = host.schedules.count
    lifecycle.refresh()
    check(
        lifecycle.safetyMode == .secureInput(elapsed: AppLifecycle.secureInputBackoffSeconds)
            && host.schedules.count == scheduleCountBeforeRefresh)

    // Subsequent backoff ticks remain capped at 5s.
    lifecycle.handleSafetyTimerFired()
    check(
        lifecycle.safetyMode == .secureInput(elapsed: AppLifecycle.secureInputBackoffSeconds)
            && host.schedules.last?.delay == AppLifecycle.backoffCheckInterval)

    // Exiting Secure Input checks permission, resumes remapper, and arms activeTrailing(0).
    host.secureInputEnabled = false
    let accessChecksBefore = host.checkAccessCount
    lifecycle.handleSafetyTimerFired()
    check(
        !lifecycle.secureInput && host.isRemapperRunning && host.checkAccessCount == accessChecksBefore + 1
            && lifecycle.safetyMode == .activeTrailing(step: 0))
}

private func checkCleanupRetryBackoffAndRecovery() {
    let host = MockLifecycleHost()
    let lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: host)
    check(!lifecycle.launch(preflightedStatus: { .granted }))
    host.schedules.removeAll()

    // Failing stop on disable triggers cleanupRetry: 3 fast 1s retries (steps 0, 1, 2), then 5s backoff (step 3+).
    host.stopError = NoCapsError("Transient IOKit error")
    check(!lifecycle.toggleEnabled())
    check(
        !lifecycle.enabled && lifecycle.cleanupPending
            && lifecycle.safetyMode == .cleanupRetry(step: 0)
            && host.schedules.last
                == AppLifecycle.TimerSchedule(
                    delay: AppLifecycle.activeCheckInterval,
                    tolerance: AppLifecycle.activeCheckTolerance,
                    mode: .cleanupRetry(step: 0))
    )

    for expectedStep in 1..<AppLifecycle.cleanupFastRetries {
        lifecycle.handleSafetyTimerFired()
        check(
            lifecycle.cleanupPending && lifecycle.safetyMode == .cleanupRetry(step: expectedStep)
                && host.schedules.last
                    == AppLifecycle.TimerSchedule(
                        delay: AppLifecycle.activeCheckInterval,
                        tolerance: AppLifecycle.activeCheckTolerance,
                        mode: .cleanupRetry(step: expectedStep))
        )
    }

    // Step 3 switches to 5s backoff and stays capped there on subsequent failures.
    for _ in 0..<2 {
        lifecycle.handleSafetyTimerFired()
        check(
            lifecycle.cleanupPending
                && lifecycle.safetyMode == .cleanupRetry(step: AppLifecycle.cleanupFastRetries)
                && host.schedules.last
                    == AppLifecycle.TimerSchedule(
                        delay: AppLifecycle.backoffCheckInterval,
                        tolerance: AppLifecycle.backoffCheckTolerance,
                        mode: .cleanupRetry(step: AppLifecycle.cleanupFastRetries))
        )
    }

    // Session resignation cancels retry timer while preserving cleanupPending; activation restarts fast retries.
    lifecycle.handleSessionChanged(.didResignActive)
    check(!host.sessionIsActive && lifecycle.cleanupPending && lifecycle.safetyMode == .off)
    lifecycle.handleSessionChanged(.didBecomeActive)
    check(
        host.sessionIsActive && lifecycle.cleanupPending
            && lifecycle.safetyMode == .cleanupRetry(step: 0)
            && host.schedules.last?.delay == AppLifecycle.activeCheckInterval)

    // Once stop succeeds, cleanupPending clears and safety timer cancels cleanly.
    host.stopError = nil
    lifecycle.handleSafetyTimerFired()
    check(!lifecycle.cleanupPending && lifecycle.safetyMode == .off && !lifecycle.safetyTimerArmed)
}

private func checkIdleMouseProbeAndIdleSecureInput() {
    let host = MockLifecycleHost()
    let lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: host)
    check(!lifecycle.launch(preflightedStatus: { .granted }))
    // Enter Deep Idle.
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    check(host.isRemapperIdle && lifecycle.safetyMode == .idleSecureInput)
    host.schedules.removeAll()

    // Mouse click during Deep Idle runs 2-step probe (0.25s, 2.75s), rearms mouse tap, returns to idleSecureInput.
    lifecycle.handleIdleMouseWake()
    check(
        lifecycle.safetyMode == .idleMouseProbe(step: 0)
            && host.schedules.last
                == AppLifecycle.TimerSchedule(
                    delay: AppLifecycle.mouseProbeDelays[0],
                    tolerance: AppLifecycle.mouseProbeTolerances[0],
                    mode: .idleMouseProbe(step: 0))
    )

    // updateSafetyTimer() while armed in idleMouseProbe preserves the probe without overwriting it.
    let countBeforeUpdate = host.schedules.count
    lifecycle.updateSafetyTimer()
    check(lifecycle.safetyMode == .idleMouseProbe(step: 0) && host.schedules.count == countBeforeUpdate)

    lifecycle.handleSafetyTimerFired()
    check(
        lifecycle.safetyMode == .idleMouseProbe(step: 1)
            && host.schedules.last
                == AppLifecycle.TimerSchedule(
                    delay: AppLifecycle.mouseProbeDelays[1],
                    tolerance: AppLifecycle.mouseProbeTolerances[1],
                    mode: .idleMouseProbe(step: 1))
    )

    lifecycle.handleSafetyTimerFired()
    check(
        host.rearmIdleMouseTapCount == 1
            && lifecycle.safetyMode == .idleSecureInput
            && host.schedules.last
                == AppLifecycle.TimerSchedule(
                    delay: AppLifecycle.idleSecureInputInterval,
                    tolerance: AppLifecycle.idleSecureInputTolerance,
                    mode: .idleSecureInput)
    )

    // Healthy idleSecureInput tick checks trust, secure input, tap health, and reschedules 5s ± 1s.
    let tapChecksBefore = host.checkTapCount
    lifecycle.handleSafetyTimerFired()
    check(
        host.checkTapCount == tapChecksBefore + 1
            && lifecycle.safetyMode == .idleSecureInput
            && host.schedules.last?.delay == AppLifecycle.idleSecureInputInterval)

    // Secure Input detected during idleMouseProbe pauses immediately without rearming mouse tap.
    lifecycle.handleIdleMouseWake()
    check(lifecycle.safetyMode == .idleMouseProbe(step: 0))
    host.secureInputEnabled = true
    lifecycle.handleSafetyTimerFired()
    check(
        lifecycle.secureInput && !host.isRemapperRunning
            && host.rearmIdleMouseTapCount == 1
            && lifecycle.safetyMode == .secureInput(elapsed: 0))

    // Exit Secure Input, return to Deep Idle, and test Secure Input detection on idleSecureInput tick.
    host.secureInputEnabled = false
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    check(host.isRemapperIdle && lifecycle.safetyMode == .idleSecureInput)
    host.secureInputEnabled = true
    lifecycle.handleSafetyTimerFired()
    check(lifecycle.secureInput && lifecycle.safetyMode == .secureInput(elapsed: 0))

    // Immediate Secure Input on handleIdleMouseWake pauses right away without scheduling probe.
    host.secureInputEnabled = false
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    check(host.isRemapperIdle)
    host.secureInputEnabled = true
    lifecycle.handleIdleMouseWake()
    check(lifecycle.secureInput && lifecycle.safetyMode == .secureInput(elapsed: 0))

    // Idle mouse probe final step checks trust and tap health before rearming.
    host.secureInputEnabled = false
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    check(host.isRemapperIdle)
    lifecycle.handleIdleMouseWake()
    lifecycle.handleSafetyTimerFired()
    check(lifecycle.safetyMode == .idleMouseProbe(step: 1))
    host.eventTapEnabled = false
    let rearmsBeforeTapFail = host.rearmIdleMouseTapCount
    lifecycle.handleSafetyTimerFired()
    check(lifecycle.safetyMode == .off && host.rearmIdleMouseTapCount == rearmsBeforeTapFail)
    host.eventTapEnabled = true

    // Idle mouse wake while not idle delegates to updateSafetyTimer without arming mouse probe.
    host.isRemapperIdle = false
    lifecycle.handleIdleMouseWake()
    check(lifecycle.safetyMode == .activeTrailing(step: 0))

    // idleSecureInput cancels timer when event tap is disabled and pauses on trust downgrade.
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    check(host.isRemapperIdle && lifecycle.safetyMode == .idleSecureInput)
    host.eventTapEnabled = false
    lifecycle.handleSafetyTimerFired()
    check(lifecycle.safetyMode == .off && !lifecycle.safetyTimerArmed)
    host.eventTapEnabled = true
    lifecycle.updateSafetyTimer()
    check(lifecycle.safetyMode == .idleSecureInput)
    host.allAppsTrust = false
    host.accessStatus = .limitedToSelectedApps
    lifecycle.handleSafetyTimerFired()
    check(lifecycle.accessStatus == .limitedToSelectedApps && !host.isRemapperRunning && lifecycle.safetyMode == .off)
}

private func checkApplicationActivatedAndPausedGuards() {
    let host = MockLifecycleHost()
    let lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: host)
    check(!lifecycle.launch(preflightedStatus: { .granted }))

    // Active app activation verifies mapping without disturbing activeTrailing or querying isScreenLocked().
    let verifiesBefore = host.verifyCount
    let lockChecksBeforeActive = host.screenLockedCheckCount
    lifecycle.handleApplicationActivated()
    check(
        host.verifyCount == verifiesBefore + 1 && host.screenLockedCheckCount == lockChecksBeforeActive
            && lifecycle.safetyMode == .activeTrailing(step: 0))

    // Idle app activation disables idleMouseTap once and starts idleMouseProbe(0); second activation skips disable.
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    check(host.isRemapperIdle)
    lifecycle.handleApplicationActivated()
    check(host.disableIdleMouseTapCount == 1 && lifecycle.safetyMode == .idleMouseProbe(step: 0))
    lifecycle.handleApplicationActivated()
    check(host.disableIdleMouseTapCount == 1 && lifecycle.safetyMode == .idleMouseProbe(step: 0))

    // App activation while paused for Secure Input resumes immediately when Secure Input ends.
    host.secureInputEnabled = true
    lifecycle.handleApplicationActivated()
    check(lifecycle.secureInput && !host.isRemapperRunning && lifecycle.safetyMode == .secureInput(elapsed: 0))
    host.secureInputEnabled = false
    lifecycle.handleApplicationActivated()
    check(!lifecycle.secureInput && host.isRemapperRunning && lifecycle.safetyMode == .activeTrailing(step: 0))

    // Regression: when user paused NoCaps during Secure Input, app activation does zero secure-input/TCC checks.
    host.secureInputEnabled = true
    lifecycle.refresh()
    check(lifecycle.secureInput)
    check(!lifecycle.toggleEnabled())
    check(!lifecycle.enabled)
    let secureChecksBefore = host.secureInputCheckCount
    let accessChecksBefore = host.checkAccessCount
    host.secureInputEnabled = false
    lifecycle.handleApplicationActivated()
    check(
        host.secureInputCheckCount == secureChecksBefore && host.checkAccessCount == accessChecksBefore
            && !host.isRemapperRunning)

    // Mapping verify failure on app activation disables with error; verify returning false cancels timer.
    check(!lifecycle.toggleEnabled())
    check(host.isRemapperRunning)
    host.verifyReturns = false
    lifecycle.handleApplicationActivated()
    check(lifecycle.safetyMode == .off && !lifecycle.safetyTimerArmed)
    host.verifyReturns = true
    lifecycle.refresh(keyboardsChanged: true)
    host.verifyError = NoCapsError("Mapping tampered")
    lifecycle.handleApplicationActivated()
    check(!lifecycle.enabled && lifecycle.lastError == "Mapping tampered" && !host.isRemapperRunning)
}

private func checkScreenSleepSessionAndMenu() {
    let host = MockLifecycleHost()
    let lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: host)
    check(!lifecycle.launch(preflightedStatus: { .granted }))

    // Screen sleep pauses remapper and cancels timer; didWake (dark wake) preserves screenAsleep.
    lifecycle.handleScreenSleepChanged(sleeping: true)
    check(
        lifecycle.screenAsleep && !host.isRemapperRunning && lifecycle.safetyMode == .off
            && lifecycle.statusSnapshot.statusText == "paused while session is inactive"
            && lifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Paused while session is inactive"
            && lifecycle.statusSnapshot.accessibilityDescription == "NoCaps 2.2 — Paused while session is inactive")
    lifecycle.handleSessionChanged(.willSleep)
    check(!host.sessionIsActive && lifecycle.screenAsleep)
    lifecycle.handleSessionChanged(.didWake)
    check(host.sessionIsActive && lifecycle.screenAsleep && !host.isRemapperRunning)

    // Screen wake while unlocked resumes remapping and checks permissions without querying isScreenLocked().
    let accessBefore = host.checkAccessCount
    let lockChecksBeforeWake = host.screenLockedCheckCount
    lifecycle.handleScreenSleepChanged(sleeping: false)
    check(
        !lifecycle.screenAsleep && host.isRemapperRunning && host.checkAccessCount == accessBefore + 1
            && host.screenLockedCheckCount == lockChecksBeforeWake
            && lifecycle.safetyMode == .activeTrailing(step: 0))

    // Lock Screen restores Caps Lock immediately before display sleep and stays paused across display wake & dark wake.
    host.screenLocked = true
    lifecycle.handleScreenLockChanged(locked: true)
    check(
        lifecycle.screenLocked && lifecycle.isPaused && !host.isRemapperRunning && lifecycle.safetyMode == .off
            && lifecycle.statusSnapshot.statusText == "paused while screen is locked"
            && lifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Paused while screen is locked"
            && lifecycle.statusSnapshot.accessibilityDescription == "NoCaps 2.2 — Paused while screen is locked")
    let checksWhileLocked = host.secureInputCheckCount
    let lockChecksWhileLocked = host.screenLockedCheckCount
    lifecycle.handleApplicationActivated()
    check(
        host.screenLockedCheckCount == lockChecksWhileLocked + 1 && host.secureInputCheckCount == checksWhileLocked
            && lifecycle.screenLocked && !host.isRemapperRunning)
    lifecycle.handleScreenSleepChanged(sleeping: true)
    let lockChecksDuringSleep = host.screenLockedCheckCount
    lifecycle.handleScreenSleepChanged(sleeping: false)
    check(
        host.screenLockedCheckCount == lockChecksDuringSleep + 1 && lifecycle.screenLocked && !lifecycle.screenAsleep
            && !host.isRemapperRunning)
    lifecycle.handleSessionChanged(.willSleep)
    lifecycle.handleSessionChanged(.didWake)
    check(host.sessionIsActive && lifecycle.screenLocked && !host.isRemapperRunning)
    let accessBeforeUnlock = host.checkAccessCount
    host.screenLocked = false
    lifecycle.handleScreenLockChanged(locked: false)
    check(
        !lifecycle.screenLocked && host.isRemapperRunning && host.checkAccessCount == accessBeforeUnlock + 1
            && lifecycle.safetyMode == .activeTrailing(step: 0))

    // Dropped or out-of-order com.apple.screenIsUnlocked (e.g. Touch ID / Apple Watch unlock during wake)
    // self-heals immediately on screensDidWake when live isScreenLocked() is false, and stays paused when true.
    lifecycle.handleScreenSleepChanged(sleeping: true)
    lifecycle.handleSessionChanged(.willSleep)
    host.screenLocked = true
    lifecycle.handleSessionChanged(.didWake)
    check(host.sessionIsActive && lifecycle.screenAsleep && lifecycle.screenLocked && !host.isRemapperRunning)
    let lockChecksBeforeLockedWake = host.screenLockedCheckCount
    lifecycle.handleScreenSleepChanged(sleeping: false)
    check(
        host.screenLockedCheckCount == lockChecksBeforeLockedWake + 1 && !lifecycle.screenAsleep
            && lifecycle.screenLocked && !host.isRemapperRunning && lifecycle.safetyMode == .off)
    // Simulate display sleep again, unlock completes (screenIsUnlocked dropped), then screensDidWake fires.
    lifecycle.handleScreenSleepChanged(sleeping: true)
    host.screenLocked = false
    let lockChecksBeforeHealedWake = host.screenLockedCheckCount
    let accessBeforeHealedWake = host.checkAccessCount
    lifecycle.handleScreenSleepChanged(sleeping: false)
    check(
        host.screenLockedCheckCount == lockChecksBeforeHealedWake + 1 && !lifecycle.screenAsleep
            && !lifecycle.screenLocked && host.isRemapperRunning && host.checkAccessCount == accessBeforeHealedWake + 1
            && lifecycle.safetyMode == .activeTrailing(step: 0))

    // Dropped com.apple.screenIsUnlocked while display is awake self-heals on didActivateApplication when unlocked,
    // stays paused when still locked, and does NOT query isScreenLocked() when unlocked or when other guards block.
    host.screenLocked = true
    lifecycle.handleScreenLockChanged(locked: true)
    check(lifecycle.screenLocked && !lifecycle.screenAsleep && !host.isRemapperRunning)
    // While still locked, didActivateApplication checks isScreenLocked() once, stays paused, and skips secureInput/verify.
    let lockChecksLockedActivate = host.screenLockedCheckCount
    let secureChecksLockedActivate = host.secureInputCheckCount
    let verifyLockedActivate = host.verifyCount
    let accessLockedActivate = host.checkAccessCount
    lifecycle.handleApplicationActivated()
    check(
        host.screenLockedCheckCount == lockChecksLockedActivate + 1 && lifecycle.screenLocked
            && !host.isRemapperRunning && host.secureInputCheckCount == secureChecksLockedActivate
            && host.verifyCount == verifyLockedActivate && host.checkAccessCount == accessLockedActivate)
    // Guarded states while screenLocked == true must NOT query isScreenLocked().
    lifecycle.handleScreenSleepChanged(sleeping: true)
    let lockChecksWhileAsleep = host.screenLockedCheckCount
    lifecycle.handleApplicationActivated()
    check(host.screenLockedCheckCount == lockChecksWhileAsleep && !host.isRemapperRunning)
    lifecycle.handleScreenSleepChanged(sleeping: false)
    check(lifecycle.screenLocked && !lifecycle.screenAsleep)
    // Now unlock completes without com.apple.screenIsUnlocked arriving; didActivateApplication self-heals immediately.
    host.screenLocked = false
    let lockChecksBeforeHealActivate = host.screenLockedCheckCount
    let accessBeforeHealActivate = host.checkAccessCount
    lifecycle.handleApplicationActivated()
    check(
        host.screenLockedCheckCount == lockChecksBeforeHealActivate + 1 && !lifecycle.screenLocked
            && host.isRemapperRunning && host.checkAccessCount == accessBeforeHealActivate + 1
            && lifecycle.safetyMode == .activeTrailing(step: 0))
    // Subsequent normal didActivateApplication while unlocked must NOT query isScreenLocked() (zero overhead).
    let lockChecksAfterHeal = host.screenLockedCheckCount
    lifecycle.handleApplicationActivated()
    check(host.screenLockedCheckCount == lockChecksAfterHeal && host.isRemapperRunning)
    // When user disabled NoCaps while screenLocked == true, didActivateApplication must NOT query isScreenLocked().
    host.screenLocked = true
    lifecycle.handleScreenLockChanged(locked: true)
    check(!lifecycle.toggleEnabled())
    check(!lifecycle.enabled && lifecycle.screenLocked)
    host.screenLocked = false
    let lockChecksWhileDisabled = host.screenLockedCheckCount
    lifecycle.handleApplicationActivated()
    check(host.screenLockedCheckCount == lockChecksWhileDisabled && !host.isRemapperRunning)
    // Re-enabling and clearing screen lock restores normal active state for subsequent checks.
    check(!lifecycle.toggleEnabled())
    lifecycle.handleScreenLockChanged(locked: false)
    check(lifecycle.enabled && !lifecycle.screenLocked && host.isRemapperRunning)

    // didBecomeActive on console preserves screenLocked when activating into a locked session, and resumes when unlocked.
    lifecycle.handleScreenSleepChanged(sleeping: true)
    lifecycle.handleScreenLockChanged(locked: true)
    lifecycle.handleSessionChanged(.didResignActive)
    host.consoleSession = false
    lifecycle.handleSessionChanged(.didBecomeActive)
    check(!host.sessionIsActive && lifecycle.screenAsleep && lifecycle.screenLocked)
    host.consoleSession = true
    host.screenLocked = true
    lifecycle.handleSessionChanged(.didBecomeActive)
    check(
        host.sessionIsActive && !lifecycle.screenAsleep && lifecycle.screenLocked && !host.isRemapperRunning
            && lifecycle.safetyMode == .off
            && lifecycle.statusSnapshot.statusText == "paused while screen is locked")
    host.screenLocked = false
    lifecycle.handleSessionChanged(.didBecomeActive)
    check(host.sessionIsActive && !lifecycle.screenAsleep && !lifecycle.screenLocked && host.isRemapperRunning)

    // didWake on console while screen is locked records screenLocked even without a prior screenIsLocked notification.
    lifecycle.handleScreenSleepChanged(sleeping: true)
    lifecycle.handleSessionChanged(.willSleep)
    host.screenLocked = true
    lifecycle.handleSessionChanged(.didWake)
    check(host.sessionIsActive && lifecycle.screenAsleep && lifecycle.screenLocked && !host.isRemapperRunning)
    lifecycle.handleScreenSleepChanged(sleeping: false)
    check(!lifecycle.screenAsleep && lifecycle.screenLocked && !host.isRemapperRunning)
    host.screenLocked = false
    lifecycle.handleScreenLockChanged(locked: false)
    check(!lifecycle.screenLocked && host.isRemapperRunning)

    // Menu opening clears screenAsleep and screenLocked and performs a full permission + keyboard refresh.
    lifecycle.handleScreenSleepChanged(sleeping: true)
    lifecycle.handleScreenLockChanged(locked: true)
    check(lifecycle.screenAsleep && lifecycle.screenLocked && !host.isRemapperRunning)
    lifecycle.handleMenuWillOpen()
    check(!lifecycle.screenAsleep && !lifecycle.screenLocked && host.isRemapperRunning)

    // Menu opening recovers from dropped didWake / sessionDidBecomeActive when back on the console session.
    lifecycle.handleScreenSleepChanged(sleeping: true)
    lifecycle.handleSessionChanged(.willSleep)
    check(
        !host.sessionIsActive && lifecycle.screenAsleep && !host.isRemapperRunning
            && lifecycle.statusSnapshot.statusText == "paused while session is inactive")
    host.callOrder.removeAll()
    lifecycle.handleMenuWillOpen()
    check(
        host.sessionIsActive && !lifecycle.screenAsleep && !lifecycle.screenLocked && host.isRemapperRunning
            && lifecycle.statusSnapshot.statusText == "active"
            && lifecycle.safetyMode == .activeTrailing(step: 0)
            && host.callOrder == ["updateSession:true", "start"])

    // Menu opening stays paused when off-console (isConsoleSession() == false).
    lifecycle.handleSessionChanged(.didResignActive)
    host.consoleSession = false
    host.callOrder.removeAll()
    lifecycle.handleMenuWillOpen()
    check(
        !host.sessionIsActive && !host.isRemapperRunning && lifecycle.safetyMode == .off
            && lifecycle.statusSnapshot.statusText == "paused while session is inactive"
            && !host.callOrder.contains("updateSession:true")
            && !host.callOrder.contains("start"))
    host.consoleSession = true
    lifecycle.handleMenuWillOpen()
    check(
        host.sessionIsActive && !lifecycle.cleanupPending && host.isRemapperRunning
            && lifecycle.statusSnapshot.statusText == "active")

    // Menu opening handles an updateSession(isActive: true) error safely without activating.
    lifecycle.handleSessionChanged(.didResignActive)
    host.activateSessionError = NoCapsError("Session activation failed")
    let startsBeforeActivateErr = host.startCount
    lifecycle.handleMenuWillOpen()
    check(
        !host.sessionIsActive && !lifecycle.enabled && lifecycle.cleanupPending
            && lifecycle.lastError == "Session activation failed"
            && host.startCount == startsBeforeActivateErr && !host.isRemapperRunning)
    host.activateSessionError = nil

    // Re-enabling via toggleEnabled() self-heals stale sessionIsActive == false on console (clearing cleanupPending).
    host.callOrder.removeAll()
    check(!lifecycle.toggleEnabled())
    check(
        lifecycle.enabled && host.sessionIsActive && !lifecycle.cleanupPending && host.isRemapperRunning
            && lifecycle.lastError == nil && lifecycle.statusSnapshot.statusText == "active"
            && lifecycle.safetyMode == .activeTrailing(step: 0)
            && host.callOrder == ["updateSession:true", "stop", "start"])

    // Toggling off while session is inactive does NOT self-heal; toggling back on while off-console stays paused.
    lifecycle.handleSessionChanged(.willSleep)
    check(!host.sessionIsActive && !host.isRemapperRunning)
    check(!lifecycle.toggleEnabled())
    check(!lifecycle.enabled && !host.sessionIsActive && !host.isRemapperRunning)
    host.consoleSession = false
    host.callOrder.removeAll()
    check(!lifecycle.toggleEnabled())
    check(
        lifecycle.enabled && !host.sessionIsActive && !host.isRemapperRunning && lifecycle.safetyMode == .off
            && lifecycle.statusSnapshot.statusText == "paused while session is inactive"
            && !host.callOrder.contains("updateSession:true")
            && !host.callOrder.contains("start"))
    host.consoleSession = true

    // Toggling on while untrusted and sessionIsActive == false on console self-heals session before permission grant.
    check(!lifecycle.toggleEnabled())
    check(!lifecycle.enabled && !host.sessionIsActive)
    host.accessStatus = .denied
    check(lifecycle.toggleEnabled())
    check(lifecycle.enabled && host.sessionIsActive && !lifecycle.trusted)
    host.accessStatus = .granted
    lifecycle.applyAccessStatus(.granted)
    check(lifecycle.trusted && host.sessionIsActive && host.isRemapperRunning)

    // Session resign failure sets cleanupPending and disables with error; toggleEnabled() recovers once back on console.
    host.updateSessionError = NoCapsError("Restore blocked during sleep")
    lifecycle.handleSessionChanged(.willSleep)
    check(
        !host.sessionIsActive && !lifecycle.enabled && lifecycle.cleanupPending
            && lifecycle.lastError == "Restore blocked during sleep"
            && lifecycle.safetyMode == .off)
    host.updateSessionError = nil

    // Error on updateSession(isActive: true) during toggleEnabled() stays disabled and never triggers permission prompt.
    host.activateSessionError = NoCapsError("Could not resume session")
    let startsBeforeToggleErr = host.startCount
    check(!lifecycle.toggleEnabled())
    check(
        !lifecycle.enabled && !host.sessionIsActive && lifecycle.cleanupPending
            && lifecycle.lastError == "Could not resume session"
            && host.startCount == startsBeforeToggleErr)
    host.activateSessionError = nil
    check(!lifecycle.toggleEnabled())
    check(
        lifecycle.enabled && host.sessionIsActive && !lifecycle.cleanupPending && host.isRemapperRunning
            && lifecycle.statusSnapshot.statusText == "active")
}

private func checkToggleSuspendedTapAndTerminate() {
    let host = MockLifecycleHost()
    let lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: host)
    check(!lifecycle.launch(preflightedStatus: { .granted }))

    // Suspended event tap (isRemapperRunning == false, hasRemapperEventTap == true):
    // 1. Pausing still invokes stopRemapper() to restore Caps Lock and tear down the tap.
    host.isRemapperRunning = false
    host.hasRemapperEventTap = true
    let stopsBefore = host.stopCount
    check(!lifecycle.toggleEnabled())
    check(host.stopCount == stopsBefore + 1 && !host.hasRemapperEventTap && !lifecycle.enabled)
    check(
        lifecycle.statusSnapshot.statusText == "paused"
            && lifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Paused"
            && lifecycle.statusSnapshot.accessibilityDescription == "NoCaps 2.2 — Paused"
            && lifecycle.statusSnapshot.toolTip == "NoCaps 2.2 — paused")

    // 2. Resuming with keyboardsChanged == false restarts a suspended tap.
    check(!lifecycle.toggleEnabled())
    check(host.isRemapperRunning)
    host.isRemapperRunning = false
    host.hasRemapperEventTap = true
    let startsBefore = host.startCount
    lifecycle.refresh(keyboardsChanged: false)
    check(host.startCount == startsBefore + 1 && host.isRemapperRunning)

    // Toggle on when untrusted requests permission flow; applyAccessStatus activates once granted.
    check(!lifecycle.toggleEnabled())
    host.accessStatus = .denied
    check(lifecycle.toggleEnabled())
    check(lifecycle.enabled && !lifecycle.trusted)
    host.accessStatus = .granted
    lifecycle.applyAccessStatus(.granted)
    check(lifecycle.trusted && host.isRemapperRunning)

    // Input suspended with nil restarts when trusted, pauses when permission was revoked; error disables.
    let startsBeforeSuspend = host.startCount
    lifecycle.handleInputSuspended(error: nil)
    check(host.startCount == startsBeforeSuspend + 1 && host.isRemapperRunning)
    host.accessStatus = .denied
    lifecycle.handleInputSuspended(error: nil)
    check(!lifecycle.trusted && !host.isRemapperRunning && lifecycle.safetyMode == .off)
    host.accessStatus = .granted
    lifecycle.refresh(checkPermission: true)
    check(lifecycle.trusted && host.isRemapperRunning)
    lifecycle.handleInputSuspended(error: NoCapsError("Caps Lock modified externally"))
    check(!lifecycle.enabled && lifecycle.lastError == "Caps Lock modified externally" && !host.isRemapperRunning)

    // Firing safety timer when mode is .off cancels cleanly without changing state.
    let cancelsBeforeOffFire = host.cancelCount
    lifecycle.handleSafetyTimerFired()
    check(lifecycle.safetyMode == .off && host.cancelCount == cancelsBeforeOffFire + 1)

    // Timer creation failure leaves safetyMode == .off cleanly.
    host.scheduleTimerReturns = false
    check(!lifecycle.toggleEnabled())
    check(lifecycle.safetyMode == .off && !lifecycle.safetyTimerArmed)
    host.scheduleTimerReturns = true
    lifecycle.updateSafetyTimer()
    check(lifecycle.safetyMode == .activeTrailing(step: 0) && lifecycle.safetyTimerArmed)

    // Terminate failure returns guidance message, cancels termination, and schedules cleanupRetry(0).
    host.stopError = LifecycleFailure()
    let failMessage = lifecycle.handleTerminate()
    check(
        failMessage != nil
            && failMessage!.contains("Caps Lock could not be restored.")
            && lifecycle.cleanupPending
            && lifecycle.safetyMode == .cleanupRetry(step: 0))

    // Terminate success stops remapper, cancels timer, and returns nil.
    host.stopError = nil
    let cancelBefore = host.cancelCount
    check(lifecycle.handleTerminate() == nil)
    check(!lifecycle.cleanupPending && lifecycle.safetyMode == .off && host.cancelCount > cancelBefore)

    // Signal termination stops remapper cleanly and cancels safety timer without hanging.
    let sigHost = MockLifecycleHost()
    let sigLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: sigHost)
    check(!sigLifecycle.launch(preflightedStatus: { .granted }))
    check(sigHost.isRemapperRunning && sigLifecycle.safetyTimerArmed)
    let sigCancelBefore = sigHost.cancelCount
    check(sigLifecycle.handleSignalTerminate())
    check(
        !sigHost.isRemapperRunning && !sigLifecycle.cleanupPending
            && sigLifecycle.safetyMode == .off && !sigLifecycle.safetyTimerArmed
            && sigHost.cancelCount > sigCancelBefore)

    // Signal termination on restore failure retains cleanupPending, disables, and never arms cleanupRetry.
    let sigFailHost = MockLifecycleHost()
    let sigFailLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: sigFailHost)
    check(!sigFailLifecycle.launch(preflightedStatus: { .granted }))
    let sigFailSchedulesBefore = sigFailHost.schedules.count
    sigFailHost.stopError = NoCapsError("Restore blocked during SIGTERM")
    check(!sigFailLifecycle.handleSignalTerminate())
    check(
        !sigFailHost.isRemapperRunning && sigFailLifecycle.cleanupPending
            && !sigFailLifecycle.enabled && sigFailLifecycle.lastError == "Restore blocked during SIGTERM"
            && sigFailLifecycle.safetyMode == .off && !sigFailLifecycle.safetyTimerArmed
            && sigFailHost.schedules.count == sigFailSchedulesBefore)

    // Signal termination while session is inactive preserves cleanupPending and cancels timer cleanly.
    let sigBgHost = MockLifecycleHost()
    sigBgHost.consoleSession = false
    let sigBgLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: sigBgHost)
    check(!sigBgLifecycle.launch(preflightedStatus: { .granted }))
    check(sigBgLifecycle.handleSignalTerminate())
    check(sigBgLifecycle.cleanupPending && sigBgLifecycle.safetyMode == .off && !sigBgLifecycle.safetyTimerArmed)

    // Dead/un-reenableable tap throwing NoCapsError on input-suspended refresh pauses safely (no 1 s spin loop).
    let deadTapHost = MockLifecycleHost()
    let deadTapLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: deadTapHost)
    check(!deadTapLifecycle.launch(preflightedStatus: { .granted }))
    deadTapHost.isRemapperRunning = false
    deadTapHost.hasRemapperEventTap = true
    deadTapHost.startError = NoCapsError(KeyboardAccess.tapDeniedErrorMessage())
    deadTapLifecycle.handleInputSuspended(error: nil)
    check(
        !deadTapLifecycle.enabled && deadTapLifecycle.lastError == KeyboardAccess.tapDeniedErrorMessage()
            && !deadTapHost.isRemapperRunning && !deadTapHost.hasRemapperEventTap
            && deadTapLifecycle.safetyMode == .off && !deadTapLifecycle.safetyTimerArmed)
}

private func checkPermissionPromptFlows() {
    let capsOnError = "Turn Caps Lock off before enabling NoCaps."

    // 1. openPermissions(): permission granted while guidance was open -> immediate activation failure surfaces error.
    let grantHost = MockLifecycleHost()
    grantHost.accessStatus = .denied
    let grantLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: grantHost)
    check(grantLifecycle.launch(preflightedStatus: { .denied }))
    grantHost.startError = NoCapsError(capsOnError)
    var guidanceStatuses: [KeyboardAccess.AccessStatus] = []
    let grantResult = grantLifecycle.runPermissionPrompt(
        checkPermission: true,
        showActivationError: true,
        confirmGuidance: { status in
            guidanceStatuses.append(status)
            return true
        },
        requestAccess: {
            grantHost.accessStatus = .granted
            return .granted
        })
    check(
        guidanceStatuses == [.denied]
            && grantResult == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: capsOnError)
            && grantLifecycle.trusted && !grantLifecycle.enabled && grantLifecycle.lastError == capsOnError
            && !grantHost.isRemapperRunning)

    // 2. openPermissions(): permission already granted before click -> refresh activation failure surfaces error.
    let preGrantedHost = MockLifecycleHost()
    preGrantedHost.accessStatus = .denied
    let preGrantedLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: preGrantedHost)
    check(preGrantedLifecycle.launch(preflightedStatus: { .denied }))
    preGrantedHost.accessStatus = .granted
    preGrantedHost.startError = NoCapsError(capsOnError)
    var preGrantedGuidanceCalls = 0
    var preGrantedRequestCalls = 0
    let preGrantedResult = preGrantedLifecycle.runPermissionPrompt(
        checkPermission: true,
        showActivationError: true,
        confirmGuidance: { _ in
            preGrantedGuidanceCalls += 1
            return true
        },
        requestAccess: {
            preGrantedRequestCalls += 1
            return .granted
        })
    check(
        preGrantedGuidanceCalls == 0 && preGrantedRequestCalls == 0
            && preGrantedResult
                == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: capsOnError)
            && preGrantedLifecycle.trusted && !preGrantedLifecycle.enabled
            && preGrantedLifecycle.lastError == capsOnError)

    // 3. openPermissions(): clicking "Later" on guidance never opens Settings or pops an error (even with prior error).
    let laterHost = MockLifecycleHost()
    laterHost.accessStatus = .granted
    let laterLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: laterHost)
    check(!laterLifecycle.launch(preflightedStatus: { .granted }))
    laterLifecycle.handleInputSuspended(error: NoCapsError("Previous error"))
    check(!laterLifecycle.enabled && laterLifecycle.lastError == "Previous error")
    laterHost.accessStatus = .limitedToSelectedApps
    var laterRequestCalls = 0
    let laterResult = laterLifecycle.runPermissionPrompt(
        checkPermission: true,
        showActivationError: true,
        confirmGuidance: { status in
            check(status == .limitedToSelectedApps)
            return false
        },
        requestAccess: {
            laterRequestCalls += 1
            return .granted
        })
    check(
        laterRequestCalls == 0
            && laterResult == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: nil)
            && laterLifecycle.lastError == "Previous error")

    // 4. openPermissions(): when already paused with a prior error and permission becomes granted, do not pop stale error.
    let staleErrResult = laterLifecycle.runPermissionPrompt(
        checkPermission: true,
        showActivationError: true,
        confirmGuidance: { _ in true },
        requestAccess: {
            laterHost.accessStatus = .granted
            return .granted
        })
    check(
        staleErrResult == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: nil)
            && laterLifecycle.trusted && !laterLifecycle.enabled && laterLifecycle.lastError == "Previous error")

    // 5. openPermissions(): still untrusted after request opens System Settings without popping an error alert.
    let deniedHost = MockLifecycleHost()
    deniedHost.accessStatus = .denied
    let deniedLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: deniedHost)
    check(deniedLifecycle.launch(preflightedStatus: { .denied }))
    let deniedResult = deniedLifecycle.runPermissionPrompt(
        checkPermission: true,
        showActivationError: true,
        confirmGuidance: { _ in true },
        requestAccess: { .denied })
    check(
        deniedResult == AppLifecycle.PermissionPromptResult(shouldOpenSettings: true, errorToShow: nil)
            && !deniedLifecycle.trusted && deniedLifecycle.lastError == nil)

    // 6. Launch flow (showActivationError: false) never pops an error dialog even if immediate activation fails.
    let launchHost = MockLifecycleHost()
    launchHost.accessStatus = .denied
    let launchLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: launchHost)
    check(launchLifecycle.launch(preflightedStatus: { .denied }))
    launchHost.startError = NoCapsError(capsOnError)
    let launchResult = launchLifecycle.runPermissionPrompt(
        checkPermission: false,
        showActivationError: false,
        confirmGuidance: { _ in true },
        requestAccess: {
            launchHost.accessStatus = .granted
            return .granted
        })
    check(
        launchResult == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: nil)
            && launchLifecycle.trusted && !launchLifecycle.enabled && launchLifecycle.lastError == capsOnError)

    // 7. Off-console and screen-locked sessions never pop an error dialog during permission prompts.
    let bgHost = MockLifecycleHost()
    bgHost.consoleSession = false
    bgHost.accessStatus = .denied
    let bgLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: bgHost)
    check(!bgLifecycle.launch(preflightedStatus: { .denied }))
    bgHost.accessStatus = .granted
    let bgResult = bgLifecycle.runPermissionPrompt(
        checkPermission: true,
        showActivationError: true,
        confirmGuidance: { _ in true },
        requestAccess: { .granted })
    check(bgResult == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: nil))

    let lockedHost = MockLifecycleHost()
    lockedHost.screenLocked = true
    lockedHost.accessStatus = .denied
    let lockedLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: lockedHost)
    check(!lockedLifecycle.launch(preflightedStatus: { .denied }))
    lockedHost.accessStatus = .granted
    let lockedResult = lockedLifecycle.runPermissionPrompt(
        checkPermission: true,
        showActivationError: true,
        confirmGuidance: { _ in true },
        requestAccess: { .granted })
    check(lockedResult == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: nil))

    // 8. toggleEnabled() while untrusted -> granting access with immediate activation failure surfaces error.
    let toggleHost = MockLifecycleHost()
    toggleHost.accessStatus = .granted
    let toggleLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: toggleHost)
    check(!toggleLifecycle.launch(preflightedStatus: { .granted }))
    check(!toggleLifecycle.toggleEnabled())
    toggleHost.accessStatus = .denied
    check(toggleLifecycle.toggleEnabled())
    toggleHost.startError = NoCapsError(capsOnError)
    let toggleResult = toggleLifecycle.runPermissionPrompt(
        checkPermission: false,
        showActivationError: true,
        confirmGuidance: { _ in true },
        requestAccess: {
            toggleHost.accessStatus = .granted
            return .granted
        })
    check(
        toggleResult == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: capsOnError)
            && toggleLifecycle.trusted && !toggleLifecycle.enabled && toggleLifecycle.lastError == capsOnError)
}

private func checkModalReentrancyGuards() {
    let capsOnError = "Turn Caps Lock off before enabling NoCaps."

    // 1. Nested performModalAlert focuses the existing modal without stacking; sequential alerts still work.
    let host = MockLifecycleHost()
    let lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: host)
    check(!lifecycle.launch(preflightedStatus: { .granted }))
    check(!lifecycle.modalAlertOpen && !lifecycle.isModalAlertOpen && !lifecycle.focusExistingModalAlert())
    var outerRan = false
    var innerRan = false
    let outerResult = lifecycle.performModalAlert(fallback: "fallback") {
        outerRan = true
        check(lifecycle.modalAlertOpen && lifecycle.isModalAlertOpen)
        let nestedResult = lifecycle.performModalAlert(fallback: "suppressed") {
            innerRan = true
            return "nested"
        }
        check(nestedResult == "suppressed" && !innerRan && host.focusModalCount == 1)
        check(lifecycle.focusExistingModalAlert() && host.focusModalCount == 2)
        return "outer"
    }
    check(
        outerRan && !innerRan && outerResult == "outer"
            && !lifecycle.modalAlertOpen && !lifecycle.isModalAlertOpen && host.focusModalCount == 2)
    let nextResult = lifecycle.performModalAlert(fallback: 0) { 42 }
    check(nextResult == 42 && host.focusModalCount == 2)

    // 2. External system modal window (NSApp.modalWindow != nil) suppresses modals, toggleEnabled, and permission prompts.
    host.hasModalWindow = true
    check(!lifecycle.modalAlertOpen && lifecycle.isModalAlertOpen)
    let enabledBefore = lifecycle.enabled
    let accessChecksBefore = host.checkAccessCount
    let startsBefore = host.startCount
    let stopsBefore = host.stopCount
    check(lifecycle.focusExistingModalAlert() && host.focusModalCount == 3)
    check(!lifecycle.performModalAlert(fallback: false) { true } && host.focusModalCount == 4)
    check(!lifecycle.toggleEnabled() && lifecycle.enabled == enabledBefore && host.focusModalCount == 5)
    var blockedGuidanceCalls = 0
    var blockedRequestCalls = 0
    let blockedPrompt = lifecycle.runPermissionPrompt(
        checkPermission: true,
        showActivationError: true,
        confirmGuidance: { _ in
            blockedGuidanceCalls += 1
            return true
        },
        requestAccess: {
            blockedRequestCalls += 1
            return .granted
        })
    check(
        blockedPrompt == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: nil)
            && blockedGuidanceCalls == 0 && blockedRequestCalls == 0
            && host.checkAccessCount == accessChecksBefore
            && host.startCount == startsBefore && host.stopCount == stopsBefore
            && host.focusModalCount == 6)
    host.hasModalWindow = false
    check(!lifecycle.isModalAlertOpen)

    // 3. Clicking menu actions while guidance modal is open focuses the open modal and never nests or calls requestAccess.
    let permHost = MockLifecycleHost()
    permHost.accessStatus = .denied
    let permLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: permHost)
    check(permLifecycle.launch(preflightedStatus: { .denied }))
    permHost.startError = NoCapsError(capsOnError)
    var nestedGuidanceCalls = 0
    var nestedRequestCalls = 0
    var outerRequestCalls = 0
    let promptResult = permLifecycle.runPermissionPrompt(
        checkPermission: false,
        showActivationError: true,
        confirmGuidance: { status in
            check(status == .denied)
            return permLifecycle.performModalAlert(fallback: false) {
                check(permLifecycle.modalAlertOpen && permLifecycle.isModalAlertOpen)
                // Re-entrant "Allow Keyboard Access…" focuses existing modal and skips requestAccess().
                let reentrantPrompt = permLifecycle.runPermissionPrompt(
                    checkPermission: true,
                    showActivationError: true,
                    confirmGuidance: { _ in
                        nestedGuidanceCalls += 1
                        return true
                    },
                    requestAccess: {
                        nestedRequestCalls += 1
                        return .granted
                    })
                check(
                    reentrantPrompt == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: nil)
                        && nestedGuidanceCalls == 0 && nestedRequestCalls == 0 && permHost.focusModalCount == 1)
                // Re-entrant "Enable NoCaps" focuses existing modal without toggling enabled.
                check(!permLifecycle.toggleEnabled() && permLifecycle.enabled && permHost.focusModalCount == 2)
                // Re-entrant "Show Error…" / Launch at Login error focuses existing modal without nesting.
                var nestedAlertRan = false
                permLifecycle.performModalAlert(fallback: ()) { nestedAlertRan = true }
                check(!nestedAlertRan && permHost.focusModalCount == 3)
                // Guard check for menu actions returns true and focuses existing modal.
                check(permLifecycle.focusExistingModalAlert() && permHost.focusModalCount == 4)
                return true
            }
        },
        requestAccess: {
            outerRequestCalls += 1
            permHost.accessStatus = .granted
            return .granted
        })
    check(
        outerRequestCalls == 1
            && promptResult == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: capsOnError)
            && !permLifecycle.modalAlertOpen && !permLifecycle.isModalAlertOpen && permHost.focusModalCount == 4)
    // Sequential error alert after guidance closes is NOT suppressed.
    var followUpErrorShown = false
    permLifecycle.performModalAlert(fallback: ()) {
        followUpErrorShown = true
    }
    check(followUpErrorShown && permHost.focusModalCount == 4)

    // 4. Re-entrant prompt/toggle during requestAccess() (when no guidance alert is open) is also suppressed.
    let reqHost = MockLifecycleHost()
    reqHost.accessStatus = .denied
    let reqLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: reqHost)
    check(reqLifecycle.launch(preflightedStatus: { .denied }))
    var concurrentRequests = 0
    let reqResult = reqLifecycle.runPermissionPrompt(
        checkPermission: false,
        showActivationError: true,
        confirmGuidance: { _ in true },
        requestAccess: {
            check(reqLifecycle.focusExistingModalAlert() && reqHost.focusModalCount == 1)
            check(!reqLifecycle.toggleEnabled() && reqLifecycle.enabled && reqHost.focusModalCount == 2)
            let nested = reqLifecycle.runPermissionPrompt(
                checkPermission: true,
                showActivationError: true,
                confirmGuidance: { _ in true },
                requestAccess: {
                    concurrentRequests += 1
                    return .granted
                })
            check(
                nested == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: nil)
                    && concurrentRequests == 0 && reqHost.focusModalCount == 3)
            return .denied
        })
    check(
        reqResult == AppLifecycle.PermissionPromptResult(shouldOpenSettings: true, errorToShow: nil)
            && !reqLifecycle.focusExistingModalAlert())

    // 5. Termination while a modal is open still restores Caps Lock cleanly; restore failure focuses existing modal.
    let termHost = MockLifecycleHost()
    let termLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: termHost)
    check(!termLifecycle.launch(preflightedStatus: { .granted }))
    termLifecycle.performModalAlert(fallback: ()) {
        termHost.stopError = NoCapsError("Restore blocked")
        let failMessage = termLifecycle.handleTerminate()
        check(
            failMessage != nil && termLifecycle.cleanupPending
                && termLifecycle.safetyMode == .cleanupRetry(step: 0))
        var stackedErrorRan = false
        termLifecycle.performModalAlert(fallback: ()) { stackedErrorRan = true }
        check(!stackedErrorRan && termHost.focusModalCount == 1)

        termHost.stopError = nil
        check(termLifecycle.handleTerminate() == nil)
        check(!termHost.isRemapperRunning && !termLifecycle.cleanupPending && termLifecycle.safetyMode == .off)
    }

    // 6. Signal termination while a modal is open still stops remapper and cancels safety timer immediately.
    let sigModalHost = MockLifecycleHost()
    let sigModalLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: sigModalHost)
    check(!sigModalLifecycle.launch(preflightedStatus: { .granted }))
    sigModalHost.hasModalWindow = true
    check(sigModalLifecycle.isModalAlertOpen)
    check(sigModalLifecycle.handleSignalTerminate())
    check(
        !sigModalHost.isRemapperRunning && !sigModalLifecycle.cleanupPending
            && sigModalLifecycle.safetyMode == .off && !sigModalLifecycle.safetyTimerArmed)
}
