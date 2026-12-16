import Foundation

private struct LifecycleFailure: Error {}

private final class MockLifecycleHost: AppLifecycleHost {
    var consoleSession = true
    var sessionIsActive = false
    var isRemapperRunning = false
    var hasRemapperEventTap = false
    var isRemapperIdle = false
    var isRemapperKeyPressed = false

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
    var secureInputCheckCount = 0
    var checkTapCount = 0
    var disableIdleMouseTapCount = 0
    var rearmIdleMouseTapCount = 0
    var enterIdleCount = 0
    var snapshots: [AppLifecycle.StatusSnapshot] = []
    var callOrder: [String] = []

    func isConsoleSession() -> Bool { consoleSession }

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
    print(
        "App lifecycle: launch, status derivation, 6-mode SafetyMode transitions, backoff, probes, sleep/session, and termination passed"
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
    assert(!needsPermission)
    assert(host.callOrder == ["updateSession:true", "stop", "preflight", "start"])
    assert(host.checkAccessCount == 0 && lifecycle.trusted && lifecycle.hasKeyboard && !lifecycle.isPaused)
    assert(lifecycle.safetyMode == .activeTrailing(step: 0) && lifecycle.safetyTimerArmed)
    assert(
        host.schedules == [
            AppLifecycle.TimerSchedule(
                delay: AppLifecycle.activeCheckInterval,
                tolerance: AppLifecycle.activeCheckTolerance,
                mode: .activeTrailing(step: 0))
        ])
    let activeSnap = lifecycle.statusSnapshot
    assert(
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
    assert(!noKbd.launch(preflightedStatus: { .granted }))
    assert(!noKbd.hasKeyboard && noKbd.safetyMode == .off && !noKbd.safetyTimerArmed)
    assert(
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
        assert(permLifecycle.launch(preflightedStatus: { status }))
        assert(permHost.checkAccessCount == 0)
        permLifecycle.refresh(checkPermission: false)
        assert(permHost.checkAccessCount == 0)
        assert(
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
    assert(!bgLifecycle.launch(preflightedStatus: { .denied }))
    assert(!bgHost.sessionIsActive && bgLifecycle.cleanupPending && bgLifecycle.safetyMode == .off)

    // Launch with initial stop failure disables with error tooltip and arms cleanupRetry(0).
    let failHost = MockLifecycleHost()
    failHost.stopError = NoCapsError("Could not read journal.")
    let failLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: failHost)
    assert(!failLifecycle.launch(preflightedStatus: { .granted }))
    assert(!failLifecycle.enabled && failLifecycle.cleanupPending)
    assert(failLifecycle.safetyMode == .cleanupRetry(step: 0) && failLifecycle.safetyTimerArmed)
    assert(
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
    assert(!lifecycle.launch(preflightedStatus: { .granted }))
    host.schedules.removeAll()

    // Recent input or pressed key keeps activeTrailing(step: 0) at 1s and verifies mapping if needed.
    host.recentInput = true
    lifecycle.handleSafetyTimerFired()
    assert(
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
    assert(host.verifyIfNeededCount == 2 && lifecycle.safetyMode == .activeTrailing(step: 0))
    host.isRemapperKeyPressed = false

    // Verify tightened trailing and Deep Idle Secure Input cadences.
    assert(
        AppLifecycle.trailingFinalDelay == 3
            && AppLifecycle.idleSecureInputInterval == 5
            && AppLifecycle.idleSecureInputTolerance == 1)

    // No input steps 0 -> 1 (2s) -> 2 (3s) -> Deep Idle (.idleSecureInput 5s ± 1s) + reclaimMemory().
    lifecycle.handleSafetyTimerFired()
    assert(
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
    assert(host.verifyIfNeededCount == 3 && lifecycle.safetyMode == .activeTrailing(step: 0))

    // Walk full trailing sequence 0 -> 1 -> 2 -> Deep Idle.
    lifecycle.handleSafetyTimerFired()
    assert(lifecycle.safetyMode == .activeTrailing(step: 1))
    lifecycle.handleSafetyTimerFired()
    assert(
        lifecycle.safetyMode == .activeTrailing(step: 2)
            && host.schedules.last
                == AppLifecycle.TimerSchedule(
                    delay: AppLifecycle.trailingFinalDelay,
                    tolerance: AppLifecycle.trailingFinalTolerance,
                    mode: .activeTrailing(step: 2))
    )
    lifecycle.handleSafetyTimerFired()
    assert(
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
    assert(lifecycle.safetyMode == .activeTrailing(step: 0) && lifecycle.safetyTimerArmed)

    // enterIdle() returning false skips reclaimMemory() and reschedules activeTrailing(step: 0).
    host.enterIdleReturns = false
    let reclaimBefore = host.reclaimCount
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    assert(
        !host.isRemapperIdle && host.reclaimCount == reclaimBefore
            && lifecycle.safetyMode == .activeTrailing(step: 0))
    host.enterIdleReturns = true

    // Event tap disabled at step 0 cancels safety timer.
    host.eventTapEnabled = false
    lifecycle.handleSafetyTimerFired()
    assert(lifecycle.safetyMode == .off && !lifecycle.safetyTimerArmed)
    host.eventTapEnabled = true

    // Mapping verification error during active input disables NoCaps with error and stops remapper.
    lifecycle.refresh(keyboardsChanged: true)
    host.recentInput = true
    host.verifyIfNeededError = NoCapsError("Another app changed Caps Lock.")
    lifecycle.handleSafetyTimerFired()
    assert(
        !lifecycle.enabled && lifecycle.lastError == "Another app changed Caps Lock."
            && !host.isRemapperRunning && lifecycle.safetyMode == .off)
    host.verifyIfNeededError = nil

    // Downgrade to per-app access at trailing final step pauses and stops remapper.
    assert(!lifecycle.toggleEnabled())
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    host.allAppsTrust = false
    host.accessStatus = .limitedToSelectedApps
    lifecycle.handleSafetyTimerFired()
    assert(
        lifecycle.accessStatus == .limitedToSelectedApps && !host.isRemapperRunning
            && lifecycle.safetyMode == .off)
}

private func checkSecureInputBackoffAndExit() {
    let host = MockLifecycleHost()
    let lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: host)
    assert(!lifecycle.launch(preflightedStatus: { .granted }))
    host.schedules.removeAll()

    // Secure Input detected during activeTrailing pauses remapper and arms secureInput(elapsed: 0).
    host.secureInputEnabled = true
    lifecycle.handleSafetyTimerFired()
    assert(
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
        assert(
            lifecycle.safetyMode == .secureInput(elapsed: expectedElapsed)
                && host.schedules.last
                    == AppLifecycle.TimerSchedule(
                        delay: AppLifecycle.activeCheckInterval,
                        tolerance: AppLifecycle.activeCheckTolerance,
                        mode: .secureInput(elapsed: expectedElapsed))
        )
    }
    lifecycle.handleSafetyTimerFired()
    assert(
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
    assert(
        lifecycle.safetyMode == .secureInput(elapsed: AppLifecycle.secureInputBackoffSeconds)
            && host.schedules.count == scheduleCountBeforeRefresh)

    // Subsequent backoff ticks remain capped at 5s.
    lifecycle.handleSafetyTimerFired()
    assert(
        lifecycle.safetyMode == .secureInput(elapsed: AppLifecycle.secureInputBackoffSeconds)
            && host.schedules.last?.delay == AppLifecycle.backoffCheckInterval)

    // Exiting Secure Input checks permission, resumes remapper, and arms activeTrailing(0).
    host.secureInputEnabled = false
    let accessChecksBefore = host.checkAccessCount
    lifecycle.handleSafetyTimerFired()
    assert(
        !lifecycle.secureInput && host.isRemapperRunning && host.checkAccessCount == accessChecksBefore + 1
            && lifecycle.safetyMode == .activeTrailing(step: 0))
}

private func checkCleanupRetryBackoffAndRecovery() {
    let host = MockLifecycleHost()
    let lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: host)
    assert(!lifecycle.launch(preflightedStatus: { .granted }))
    host.schedules.removeAll()

    // Failing stop on disable triggers cleanupRetry: 3 fast 1s retries (steps 0, 1, 2), then 5s backoff (step 3+).
    host.stopError = NoCapsError("Transient IOKit error")
    assert(!lifecycle.toggleEnabled())
    assert(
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
        assert(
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
        assert(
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
    assert(!host.sessionIsActive && lifecycle.cleanupPending && lifecycle.safetyMode == .off)
    lifecycle.handleSessionChanged(.didBecomeActive)
    assert(
        host.sessionIsActive && lifecycle.cleanupPending
            && lifecycle.safetyMode == .cleanupRetry(step: 0)
            && host.schedules.last?.delay == AppLifecycle.activeCheckInterval)

    // Once stop succeeds, cleanupPending clears and safety timer cancels cleanly.
    host.stopError = nil
    lifecycle.handleSafetyTimerFired()
    assert(!lifecycle.cleanupPending && lifecycle.safetyMode == .off && !lifecycle.safetyTimerArmed)
}

private func checkIdleMouseProbeAndIdleSecureInput() {
    let host = MockLifecycleHost()
    let lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: host)
    assert(!lifecycle.launch(preflightedStatus: { .granted }))
    // Enter Deep Idle.
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    assert(host.isRemapperIdle && lifecycle.safetyMode == .idleSecureInput)
    host.schedules.removeAll()

    // Mouse click during Deep Idle runs 2-step probe (0.25s, 2.75s), rearms mouse tap, returns to idleSecureInput.
    lifecycle.handleIdleMouseWake()
    assert(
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
    assert(lifecycle.safetyMode == .idleMouseProbe(step: 0) && host.schedules.count == countBeforeUpdate)

    lifecycle.handleSafetyTimerFired()
    assert(
        lifecycle.safetyMode == .idleMouseProbe(step: 1)
            && host.schedules.last
                == AppLifecycle.TimerSchedule(
                    delay: AppLifecycle.mouseProbeDelays[1],
                    tolerance: AppLifecycle.mouseProbeTolerances[1],
                    mode: .idleMouseProbe(step: 1))
    )

    lifecycle.handleSafetyTimerFired()
    assert(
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
    assert(
        host.checkTapCount == tapChecksBefore + 1
            && lifecycle.safetyMode == .idleSecureInput
            && host.schedules.last?.delay == AppLifecycle.idleSecureInputInterval)

    // Secure Input detected during idleMouseProbe pauses immediately without rearming mouse tap.
    lifecycle.handleIdleMouseWake()
    assert(lifecycle.safetyMode == .idleMouseProbe(step: 0))
    host.secureInputEnabled = true
    lifecycle.handleSafetyTimerFired()
    assert(
        lifecycle.secureInput && !host.isRemapperRunning
            && host.rearmIdleMouseTapCount == 1
            && lifecycle.safetyMode == .secureInput(elapsed: 0))

    // Exit Secure Input, return to Deep Idle, and test Secure Input detection on idleSecureInput tick.
    host.secureInputEnabled = false
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    assert(host.isRemapperIdle && lifecycle.safetyMode == .idleSecureInput)
    host.secureInputEnabled = true
    lifecycle.handleSafetyTimerFired()
    assert(lifecycle.secureInput && lifecycle.safetyMode == .secureInput(elapsed: 0))

    // Immediate Secure Input on handleIdleMouseWake pauses right away without scheduling probe.
    host.secureInputEnabled = false
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    assert(host.isRemapperIdle)
    host.secureInputEnabled = true
    lifecycle.handleIdleMouseWake()
    assert(lifecycle.secureInput && lifecycle.safetyMode == .secureInput(elapsed: 0))

    // Idle mouse probe final step checks trust and tap health before rearming.
    host.secureInputEnabled = false
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    assert(host.isRemapperIdle)
    lifecycle.handleIdleMouseWake()
    lifecycle.handleSafetyTimerFired()
    assert(lifecycle.safetyMode == .idleMouseProbe(step: 1))
    host.eventTapEnabled = false
    let rearmsBeforeTapFail = host.rearmIdleMouseTapCount
    lifecycle.handleSafetyTimerFired()
    assert(lifecycle.safetyMode == .off && host.rearmIdleMouseTapCount == rearmsBeforeTapFail)
    host.eventTapEnabled = true

    // Idle mouse wake while not idle delegates to updateSafetyTimer without arming mouse probe.
    host.isRemapperIdle = false
    lifecycle.handleIdleMouseWake()
    assert(lifecycle.safetyMode == .activeTrailing(step: 0))

    // idleSecureInput cancels timer when event tap is disabled and pauses on trust downgrade.
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    assert(host.isRemapperIdle && lifecycle.safetyMode == .idleSecureInput)
    host.eventTapEnabled = false
    lifecycle.handleSafetyTimerFired()
    assert(lifecycle.safetyMode == .off && !lifecycle.safetyTimerArmed)
    host.eventTapEnabled = true
    lifecycle.updateSafetyTimer()
    assert(lifecycle.safetyMode == .idleSecureInput)
    host.allAppsTrust = false
    host.accessStatus = .limitedToSelectedApps
    lifecycle.handleSafetyTimerFired()
    assert(lifecycle.accessStatus == .limitedToSelectedApps && !host.isRemapperRunning && lifecycle.safetyMode == .off)
}

private func checkApplicationActivatedAndPausedGuards() {
    let host = MockLifecycleHost()
    let lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: host)
    assert(!lifecycle.launch(preflightedStatus: { .granted }))

    // Active app activation verifies mapping without disturbing activeTrailing.
    let verifiesBefore = host.verifyCount
    lifecycle.handleApplicationActivated()
    assert(host.verifyCount == verifiesBefore + 1 && lifecycle.safetyMode == .activeTrailing(step: 0))

    // Idle app activation disables idleMouseTap once and starts idleMouseProbe(0); second activation skips disable.
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    lifecycle.handleSafetyTimerFired()
    assert(host.isRemapperIdle)
    lifecycle.handleApplicationActivated()
    assert(host.disableIdleMouseTapCount == 1 && lifecycle.safetyMode == .idleMouseProbe(step: 0))
    lifecycle.handleApplicationActivated()
    assert(host.disableIdleMouseTapCount == 1 && lifecycle.safetyMode == .idleMouseProbe(step: 0))

    // App activation while paused for Secure Input resumes immediately when Secure Input ends.
    host.secureInputEnabled = true
    lifecycle.handleApplicationActivated()
    assert(lifecycle.secureInput && !host.isRemapperRunning && lifecycle.safetyMode == .secureInput(elapsed: 0))
    host.secureInputEnabled = false
    lifecycle.handleApplicationActivated()
    assert(!lifecycle.secureInput && host.isRemapperRunning && lifecycle.safetyMode == .activeTrailing(step: 0))

    // Regression: when user paused NoCaps during Secure Input, app activation does zero secure-input/TCC checks.
    host.secureInputEnabled = true
    lifecycle.refresh()
    assert(lifecycle.secureInput)
    assert(!lifecycle.toggleEnabled())
    assert(!lifecycle.enabled)
    let secureChecksBefore = host.secureInputCheckCount
    let accessChecksBefore = host.checkAccessCount
    host.secureInputEnabled = false
    lifecycle.handleApplicationActivated()
    assert(
        host.secureInputCheckCount == secureChecksBefore && host.checkAccessCount == accessChecksBefore
            && !host.isRemapperRunning)

    // Mapping verify failure on app activation disables with error; verify returning false cancels timer.
    assert(!lifecycle.toggleEnabled())
    assert(host.isRemapperRunning)
    host.verifyReturns = false
    lifecycle.handleApplicationActivated()
    assert(lifecycle.safetyMode == .off && !lifecycle.safetyTimerArmed)
    host.verifyReturns = true
    lifecycle.refresh(keyboardsChanged: true)
    host.verifyError = NoCapsError("Mapping tampered")
    lifecycle.handleApplicationActivated()
    assert(!lifecycle.enabled && lifecycle.lastError == "Mapping tampered" && !host.isRemapperRunning)
}

private func checkScreenSleepSessionAndMenu() {
    let host = MockLifecycleHost()
    let lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: host)
    assert(!lifecycle.launch(preflightedStatus: { .granted }))

    // Screen sleep pauses remapper and cancels timer; didWake (dark wake) preserves screenAsleep.
    lifecycle.handleScreenSleepChanged(sleeping: true)
    assert(
        lifecycle.screenAsleep && !host.isRemapperRunning && lifecycle.safetyMode == .off
            && lifecycle.statusSnapshot.statusText == "paused while session is inactive"
            && lifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Paused while session is inactive"
            && lifecycle.statusSnapshot.accessibilityDescription == "NoCaps 2.2 — Paused while session is inactive")
    lifecycle.handleSessionChanged(.willSleep)
    assert(!host.sessionIsActive && lifecycle.screenAsleep)
    lifecycle.handleSessionChanged(.didWake)
    assert(host.sessionIsActive && lifecycle.screenAsleep && !host.isRemapperRunning)

    // Screen wake resumes remapping and checks permissions.
    let accessBefore = host.checkAccessCount
    lifecycle.handleScreenSleepChanged(sleeping: false)
    assert(
        !lifecycle.screenAsleep && host.isRemapperRunning && host.checkAccessCount == accessBefore + 1
            && lifecycle.safetyMode == .activeTrailing(step: 0))

    // Lock Screen restores Caps Lock immediately before display sleep and stays paused across display wake & dark wake.
    lifecycle.handleScreenLockChanged(locked: true)
    assert(
        lifecycle.screenLocked && lifecycle.isPaused && !host.isRemapperRunning && lifecycle.safetyMode == .off
            && lifecycle.statusSnapshot.statusText == "paused while screen is locked"
            && lifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Paused while screen is locked"
            && lifecycle.statusSnapshot.accessibilityDescription == "NoCaps 2.2 — Paused while screen is locked")
    let checksWhileLocked = host.secureInputCheckCount
    lifecycle.handleApplicationActivated()
    assert(host.secureInputCheckCount == checksWhileLocked && !host.isRemapperRunning)
    lifecycle.handleScreenSleepChanged(sleeping: true)
    lifecycle.handleScreenSleepChanged(sleeping: false)
    assert(lifecycle.screenLocked && !lifecycle.screenAsleep && !host.isRemapperRunning)
    lifecycle.handleSessionChanged(.willSleep)
    lifecycle.handleSessionChanged(.didWake)
    assert(host.sessionIsActive && lifecycle.screenLocked && !host.isRemapperRunning)
    let accessBeforeUnlock = host.checkAccessCount
    lifecycle.handleScreenLockChanged(locked: false)
    assert(
        !lifecycle.screenLocked && host.isRemapperRunning && host.checkAccessCount == accessBeforeUnlock + 1
            && lifecycle.safetyMode == .activeTrailing(step: 0))

    // didBecomeActive on console clears screenAsleep and screenLocked and resumes; off-console leaves them untouched.
    lifecycle.handleScreenSleepChanged(sleeping: true)
    lifecycle.handleScreenLockChanged(locked: true)
    lifecycle.handleSessionChanged(.didResignActive)
    host.consoleSession = false
    lifecycle.handleSessionChanged(.didBecomeActive)
    assert(!host.sessionIsActive && lifecycle.screenAsleep && lifecycle.screenLocked)
    host.consoleSession = true
    lifecycle.handleSessionChanged(.didBecomeActive)
    assert(host.sessionIsActive && !lifecycle.screenAsleep && !lifecycle.screenLocked && host.isRemapperRunning)

    // Menu opening clears screenAsleep and screenLocked and performs a full permission + keyboard refresh.
    lifecycle.handleScreenSleepChanged(sleeping: true)
    lifecycle.handleScreenLockChanged(locked: true)
    assert(lifecycle.screenAsleep && lifecycle.screenLocked && !host.isRemapperRunning)
    lifecycle.handleMenuWillOpen()
    assert(!lifecycle.screenAsleep && !lifecycle.screenLocked && host.isRemapperRunning)

    // Session resign failure sets cleanupPending and disables with error.
    host.updateSessionError = NoCapsError("Restore blocked during sleep")
    lifecycle.handleSessionChanged(.willSleep)
    assert(
        !host.sessionIsActive && !lifecycle.enabled && lifecycle.cleanupPending
            && lifecycle.lastError == "Restore blocked during sleep"
            && lifecycle.safetyMode == .off)
}

private func checkToggleSuspendedTapAndTerminate() {
    let host = MockLifecycleHost()
    let lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: host)
    assert(!lifecycle.launch(preflightedStatus: { .granted }))

    // Suspended event tap (isRemapperRunning == false, hasRemapperEventTap == true):
    // 1. Pausing still invokes stopRemapper() to restore Caps Lock and tear down the tap.
    host.isRemapperRunning = false
    host.hasRemapperEventTap = true
    let stopsBefore = host.stopCount
    assert(!lifecycle.toggleEnabled())
    assert(host.stopCount == stopsBefore + 1 && !host.hasRemapperEventTap && !lifecycle.enabled)
    assert(
        lifecycle.statusSnapshot.statusText == "paused"
            && lifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Paused"
            && lifecycle.statusSnapshot.accessibilityDescription == "NoCaps 2.2 — Paused"
            && lifecycle.statusSnapshot.toolTip == "NoCaps 2.2 — paused")

    // 2. Resuming with keyboardsChanged == false restarts a suspended tap.
    assert(!lifecycle.toggleEnabled())
    assert(host.isRemapperRunning)
    host.isRemapperRunning = false
    host.hasRemapperEventTap = true
    let startsBefore = host.startCount
    lifecycle.refresh(keyboardsChanged: false)
    assert(host.startCount == startsBefore + 1 && host.isRemapperRunning)

    // Toggle on when untrusted requests permission flow; applyAccessStatus activates once granted.
    assert(!lifecycle.toggleEnabled())
    host.accessStatus = .denied
    assert(lifecycle.toggleEnabled())
    assert(lifecycle.enabled && !lifecycle.trusted)
    host.accessStatus = .granted
    lifecycle.applyAccessStatus(.granted)
    assert(lifecycle.trusted && host.isRemapperRunning)

    // Input suspended with nil restarts when trusted, pauses when permission was revoked; error disables.
    let startsBeforeSuspend = host.startCount
    lifecycle.handleInputSuspended(error: nil)
    assert(host.startCount == startsBeforeSuspend + 1 && host.isRemapperRunning)
    host.accessStatus = .denied
    lifecycle.handleInputSuspended(error: nil)
    assert(!lifecycle.trusted && !host.isRemapperRunning && lifecycle.safetyMode == .off)
    host.accessStatus = .granted
    lifecycle.refresh(checkPermission: true)
    assert(lifecycle.trusted && host.isRemapperRunning)
    lifecycle.handleInputSuspended(error: NoCapsError("Caps Lock modified externally"))
    assert(!lifecycle.enabled && lifecycle.lastError == "Caps Lock modified externally" && !host.isRemapperRunning)

    // Firing safety timer when mode is .off cancels cleanly without changing state.
    let cancelsBeforeOffFire = host.cancelCount
    lifecycle.handleSafetyTimerFired()
    assert(lifecycle.safetyMode == .off && host.cancelCount == cancelsBeforeOffFire + 1)

    // Timer creation failure leaves safetyMode == .off cleanly.
    host.scheduleTimerReturns = false
    assert(!lifecycle.toggleEnabled())
    assert(lifecycle.safetyMode == .off && !lifecycle.safetyTimerArmed)
    host.scheduleTimerReturns = true
    lifecycle.updateSafetyTimer()
    assert(lifecycle.safetyMode == .activeTrailing(step: 0) && lifecycle.safetyTimerArmed)

    // Terminate failure returns guidance message, cancels termination, and schedules cleanupRetry(0).
    host.stopError = LifecycleFailure()
    let failMessage = lifecycle.handleTerminate()
    assert(
        failMessage != nil
            && failMessage!.contains("Caps Lock could not be restored.")
            && lifecycle.cleanupPending
            && lifecycle.safetyMode == .cleanupRetry(step: 0))

    // Terminate success stops remapper, cancels timer, and returns nil.
    host.stopError = nil
    let cancelBefore = host.cancelCount
    assert(lifecycle.handleTerminate() == nil)
    assert(!lifecycle.cleanupPending && lifecycle.safetyMode == .off && host.cancelCount > cancelBefore)

    // Signal termination stops remapper cleanly and cancels safety timer without hanging.
    let sigHost = MockLifecycleHost()
    let sigLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: sigHost)
    assert(!sigLifecycle.launch(preflightedStatus: { .granted }))
    assert(sigHost.isRemapperRunning && sigLifecycle.safetyTimerArmed)
    let sigCancelBefore = sigHost.cancelCount
    assert(sigLifecycle.handleSignalTerminate())
    assert(
        !sigHost.isRemapperRunning && !sigLifecycle.cleanupPending
            && sigLifecycle.safetyMode == .off && !sigLifecycle.safetyTimerArmed
            && sigHost.cancelCount > sigCancelBefore)

    // Signal termination on restore failure retains cleanupPending, disables, and never arms cleanupRetry.
    let sigFailHost = MockLifecycleHost()
    let sigFailLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: sigFailHost)
    assert(!sigFailLifecycle.launch(preflightedStatus: { .granted }))
    let sigFailSchedulesBefore = sigFailHost.schedules.count
    sigFailHost.stopError = NoCapsError("Restore blocked during SIGTERM")
    assert(!sigFailLifecycle.handleSignalTerminate())
    assert(
        !sigFailHost.isRemapperRunning && sigFailLifecycle.cleanupPending
            && !sigFailLifecycle.enabled && sigFailLifecycle.lastError == "Restore blocked during SIGTERM"
            && sigFailLifecycle.safetyMode == .off && !sigFailLifecycle.safetyTimerArmed
            && sigFailHost.schedules.count == sigFailSchedulesBefore)

    // Signal termination while session is inactive preserves cleanupPending and cancels timer cleanly.
    let sigBgHost = MockLifecycleHost()
    sigBgHost.consoleSession = false
    let sigBgLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: sigBgHost)
    assert(!sigBgLifecycle.launch(preflightedStatus: { .granted }))
    assert(sigBgLifecycle.handleSignalTerminate())
    assert(sigBgLifecycle.cleanupPending && sigBgLifecycle.safetyMode == .off && !sigBgLifecycle.safetyTimerArmed)
}
