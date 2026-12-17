import AppKit
import Darwin
import Foundation
import ServiceManagement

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
    checkQuitReasonDetection()
    checkToggleSuspendedTapAndTerminate()
    checkPermissionPromptFlows()
    checkModalReentrancyGuards()
    print(
        "App lifecycle: launch, status derivation, 6-mode SafetyMode transitions, backoff, probes, sleep/session, quit reasons, permissions, modals, and termination passed"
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

    // Session resignation cancels retry timer while preserving cleanupPending and lastError; activation restarts fast retries.
    lifecycle.handleSessionChanged(.didResignActive)
    check(
        !host.sessionIsActive && lifecycle.cleanupPending && lifecycle.lastError == "Transient IOKit error"
            && lifecycle.safetyMode == .off)
    // Refresh while session is inactive does not resolve cleanupPending or clear lastError.
    host.stopError = nil
    lifecycle.refresh()
    check(lifecycle.cleanupPending && lifecycle.lastError == "Transient IOKit error")
    host.stopError = NoCapsError("Transient IOKit error")
    lifecycle.handleSessionChanged(.didBecomeActive)
    check(
        host.sessionIsActive && lifecycle.cleanupPending && lifecycle.lastError == "Transient IOKit error"
            && lifecycle.safetyMode == .cleanupRetry(step: 0)
            && host.schedules.last?.delay == AppLifecycle.activeCheckInterval)

    // Once stop succeeds, cleanupPending clears, stale cleanup lastError clears, and safety timer cancels cleanly.
    host.stopError = nil
    lifecycle.handleSafetyTimerFired()
    check(
        !lifecycle.cleanupPending && lifecycle.lastError == nil
            && lifecycle.safetyMode == .off && !lifecycle.safetyTimerArmed
            && lifecycle.statusSnapshot.statusText == "paused"
            && lifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Paused"
            && lifecycle.statusSnapshot.toolTip == "NoCaps 2.2 — paused"
            && !lifecycle.statusSnapshot.toolTipIsError)

    // Manual Quit -> restore failure -> Keep Running -> deferred cleanup retry clears stale restore error cleanly.
    let quitHost = MockLifecycleHost()
    let quitLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: quitHost)
    check(!quitLifecycle.launch(preflightedStatus: { .granted }))
    quitHost.stopError = NoCapsError("NoCaps kept its recovery file; reopen it to restore the key.")
    check(quitLifecycle.handleShouldTerminate(isSystemShutdown: false) { _ in false } == .terminateCancel)
    check(
        !quitLifecycle.enabled && quitLifecycle.cleanupPending
            && quitLifecycle.lastError == "NoCaps kept its recovery file; reopen it to restore the key."
            && quitLifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Paused (needs attention)"
            && quitLifecycle.statusSnapshot.toolTipIsError)
    quitHost.stopError = nil
    quitLifecycle.handleSafetyTimerFired()
    check(
        !quitLifecycle.cleanupPending && quitLifecycle.lastError == nil
            && quitLifecycle.statusSnapshot.statusText == "paused"
            && quitLifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Paused"
            && !quitLifecycle.statusSnapshot.toolTipIsError
            && quitLifecycle.safetyMode == .off)

    // Launch initial stop failure clears its stale error once deferred retry succeeds.
    let launchFailHost = MockLifecycleHost()
    launchFailHost.stopError = NoCapsError("Could not restore journal.")
    let launchFailLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: launchFailHost)
    check(!launchFailLifecycle.launch(preflightedStatus: { .granted }))
    check(launchFailLifecycle.cleanupPending && launchFailLifecycle.lastError == "Could not restore journal.")
    launchFailHost.stopError = nil
    launchFailLifecycle.handleSafetyTimerFired()
    check(
        !launchFailLifecycle.cleanupPending && launchFailLifecycle.lastError == nil
            && launchFailLifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Paused"
            && !launchFailLifecycle.statusSnapshot.toolTipIsError)

    // Non-cleanup error (e.g., Caps Lock ON / competing app) is preserved when stop succeeds immediately AND
    // even when stop fails once during handleError and later succeeds on cleanupRetry.
    let capsOnHost = MockLifecycleHost()
    let capsOnLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: capsOnHost)
    capsOnHost.startError = NoCapsError("Turn Caps Lock off before enabling NoCaps.")
    check(!capsOnLifecycle.launch(preflightedStatus: { .granted }))
    check(
        !capsOnLifecycle.enabled && !capsOnLifecycle.cleanupPending
            && capsOnLifecycle.lastError == "Turn Caps Lock off before enabling NoCaps."
            && capsOnLifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Paused (needs attention)")
    capsOnLifecycle.handleMenuWillOpen()
    check(capsOnLifecycle.lastError == "Turn Caps Lock off before enabling NoCaps.")

    let deferredNonCleanupHost = MockLifecycleHost()
    let deferredNonCleanup = AppLifecycle(appTitle: "NoCaps 2.2", host: deferredNonCleanupHost)
    check(!deferredNonCleanup.launch(preflightedStatus: { .granted }))
    deferredNonCleanupHost.stopError = NoCapsError("Transient restore busy")
    deferredNonCleanup.handleInputSuspended(error: NoCapsError("Another app changed Caps Lock."))
    check(
        !deferredNonCleanup.enabled && deferredNonCleanup.cleanupPending
            && deferredNonCleanup.lastError == "Another app changed Caps Lock."
            && deferredNonCleanup.safetyMode == .cleanupRetry(step: 0))
    deferredNonCleanupHost.stopError = nil
    deferredNonCleanup.handleSafetyTimerFired()
    check(
        !deferredNonCleanup.cleanupPending && deferredNonCleanup.safetyMode == .off
            && deferredNonCleanup.lastError == "Another app changed Caps Lock."
            && deferredNonCleanup.statusSnapshot.menuTitle == "NoCaps 2.2 — Paused (needs attention)"
            && deferredNonCleanup.statusSnapshot.toolTipIsError)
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

    // Active app activation verifies mapping without disturbing activeTrailing, querying isScreenLocked(), or checkAccessStatus().
    let verifiesBefore = host.verifyCount
    let lockChecksBeforeActive = host.screenLockedCheckCount
    let accessChecksBeforeActive = host.checkAccessCount
    lifecycle.handleApplicationActivated()
    check(
        host.verifyCount == verifiesBefore + 1 && host.screenLockedCheckCount == lockChecksBeforeActive
            && host.checkAccessCount == accessChecksBeforeActive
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

    // Untrusted app activation: re-checks permission on app switch with zero timers and zero paused checks.
    let untrustedHost = MockLifecycleHost()
    untrustedHost.accessStatus = .denied
    untrustedHost.allAppsTrust = false
    let untrustedLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: untrustedHost)
    check(untrustedLifecycle.launch(preflightedStatus: { .denied }))
    untrustedLifecycle.refresh(checkPermission: false)
    check(
        !untrustedLifecycle.trusted && !untrustedHost.isRemapperRunning
            && untrustedLifecycle.safetyMode == .off && !untrustedLifecycle.safetyTimerArmed
            && untrustedLifecycle.statusSnapshot.statusText == "keyboard access required")

    // Unchanged .denied queries checkAccessStatus() once without redundant startRemapper(), isScreenLocked(), or status churn.
    let deniedChecksBefore = untrustedHost.checkAccessCount
    let deniedLockChecksBefore = untrustedHost.screenLockedCheckCount
    let deniedStartsBefore = untrustedHost.startCount
    let deniedStopsBefore = untrustedHost.stopCount
    let deniedSecureBefore = untrustedHost.secureInputCheckCount
    let deniedSnapsBefore = untrustedHost.snapshots.count
    untrustedLifecycle.handleApplicationActivated()
    check(
        untrustedHost.checkAccessCount == deniedChecksBefore + 1
            && untrustedHost.screenLockedCheckCount == deniedLockChecksBefore
            && untrustedHost.startCount == deniedStartsBefore
            && untrustedHost.stopCount == deniedStopsBefore
            && untrustedHost.secureInputCheckCount == deniedSecureBefore
            && untrustedHost.snapshots.count == deniedSnapsBefore
            && untrustedLifecycle.accessStatus == .denied
            && !untrustedHost.isRemapperRunning
            && untrustedLifecycle.safetyMode == .off && !untrustedLifecycle.safetyTimerArmed)

    // macOS 27.3+: switching back after accidentally picking Choose Apps (.denied -> .limitedToSelectedApps)
    // immediately updates status to "full keyboard access required" without clicking the menu bar or arming timers.
    untrustedHost.accessStatus = .limitedToSelectedApps
    let limitedChecksBefore = untrustedHost.checkAccessCount
    let limitedStartsBefore = untrustedHost.startCount
    untrustedLifecycle.handleApplicationActivated()
    check(
        untrustedHost.checkAccessCount == limitedChecksBefore + 1
            && untrustedHost.startCount == limitedStartsBefore
            && untrustedLifecycle.accessStatus == .limitedToSelectedApps
            && !untrustedLifecycle.trusted
            && !untrustedHost.isRemapperRunning
            && untrustedLifecycle.safetyMode == .off && !untrustedLifecycle.safetyTimerArmed
            && untrustedLifecycle.statusSnapshot.statusText == "full keyboard access required"
            && untrustedLifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Full keyboard access required"
            && untrustedLifecycle.statusSnapshot.permissionsTitle == "Allow Full Keyboard Access…"
            && untrustedHost.snapshots.last?.statusText == "full keyboard access required")

    // Unchanged .limitedToSelectedApps does not churn status or startRemapper().
    let limitedRepeatSnaps = untrustedHost.snapshots.count
    let limitedRepeatChecks = untrustedHost.checkAccessCount
    untrustedLifecycle.handleApplicationActivated()
    check(
        untrustedHost.checkAccessCount == limitedRepeatChecks + 1
            && untrustedHost.snapshots.count == limitedRepeatSnaps
            && untrustedHost.startCount == limitedStartsBefore
            && untrustedLifecycle.safetyMode == .off && !untrustedLifecycle.safetyTimerArmed)

    // Removing the per-app entry (.limitedToSelectedApps -> .denied) updates status back immediately.
    untrustedHost.accessStatus = .denied
    let revertedChecksBefore = untrustedHost.checkAccessCount
    untrustedLifecycle.handleApplicationActivated()
    check(
        untrustedHost.checkAccessCount == revertedChecksBefore + 1
            && untrustedLifecycle.accessStatus == .denied
            && untrustedLifecycle.statusSnapshot.statusText == "keyboard access required"
            && untrustedLifecycle.statusSnapshot.permissionsTitle == "Allow Keyboard Access…"
            && untrustedLifecycle.safetyMode == .off && !untrustedLifecycle.safetyTimerArmed)

    // While genuinely locked and untrusted, handleApplicationActivated() polls isScreenLocked(), stays locked,
    // and performs ZERO checkAccessStatus() / isSecureInputEnabled() calls.
    untrustedHost.screenLocked = true
    untrustedLifecycle.handleScreenLockChanged(locked: true)
    untrustedHost.accessStatus = .granted
    untrustedHost.allAppsTrust = true
    let lockedUntrustedChecks = untrustedHost.checkAccessCount
    let lockedUntrustedLockChecks = untrustedHost.screenLockedCheckCount
    let lockedUntrustedSecureChecks = untrustedHost.secureInputCheckCount
    let lockedUntrustedSnaps = untrustedHost.snapshots.count
    untrustedLifecycle.handleApplicationActivated()
    check(
        untrustedHost.screenLockedCheckCount == lockedUntrustedLockChecks + 1
            && untrustedHost.checkAccessCount == lockedUntrustedChecks
            && untrustedHost.secureInputCheckCount == lockedUntrustedSecureChecks
            && untrustedHost.snapshots.count == lockedUntrustedSnaps
            && untrustedLifecycle.screenLocked
            && !untrustedLifecycle.trusted && !untrustedHost.isRemapperRunning
            && untrustedLifecycle.safetyMode == .off && !untrustedLifecycle.safetyTimerArmed)

    // Dropped com.apple.screenIsUnlocked while untrusted with a .denied -> .limitedToSelectedApps change
    // self-heals screenLocked and updates UI immediately on app switch without arming timers.
    untrustedHost.accessStatus = .limitedToSelectedApps
    untrustedHost.allAppsTrust = false
    untrustedHost.screenLocked = false
    let healedLimitedChecks = untrustedHost.checkAccessCount
    let healedLimitedLockChecks = untrustedHost.screenLockedCheckCount
    let healedLimitedStarts = untrustedHost.startCount
    untrustedLifecycle.handleApplicationActivated()
    check(
        untrustedHost.screenLockedCheckCount == healedLimitedLockChecks + 1
            && untrustedHost.checkAccessCount == healedLimitedChecks + 1
            && untrustedHost.startCount == healedLimitedStarts
            && !untrustedLifecycle.screenLocked
            && !untrustedLifecycle.trusted
            && untrustedLifecycle.accessStatus == .limitedToSelectedApps
            && !untrustedHost.isRemapperRunning
            && untrustedLifecycle.safetyMode == .off && !untrustedLifecycle.safetyTimerArmed
            && untrustedLifecycle.statusSnapshot.statusText == "full keyboard access required"
            && untrustedLifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Full keyboard access required"
            && untrustedLifecycle.statusSnapshot.permissionsTitle == "Allow Full Keyboard Access…"
            && untrustedHost.snapshots.last?.statusText == "full keyboard access required")
    // Subsequent unlocked untrusted activation performs ZERO isScreenLocked() calls.
    let unlockedLimitedLockChecks = untrustedHost.screenLockedCheckCount
    untrustedHost.accessStatus = .denied
    untrustedLifecycle.handleApplicationActivated()
    check(
        untrustedHost.screenLockedCheckCount == unlockedLimitedLockChecks
            && untrustedLifecycle.accessStatus == .denied
            && !untrustedLifecycle.screenLocked && !untrustedHost.isRemapperRunning)

    // Dropped com.apple.screenIsUnlocked while launched locked + untrusted (.denied or .limitedToSelectedApps):
    // genuinely locked makes zero TCC checks, asleep skips both lock and TCC checks, and unlocking with grant
    // immediately clears screenLocked, detects permission, and activates cleanly.
    for initialStatus in [KeyboardAccess.AccessStatus.denied, .limitedToSelectedApps] {
        let lockedHealHost = MockLifecycleHost()
        lockedHealHost.screenLocked = true
        lockedHealHost.accessStatus = initialStatus
        lockedHealHost.allAppsTrust = false
        let lockedHealLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: lockedHealHost)
        check(!lockedHealLifecycle.launch(preflightedStatus: { initialStatus }))
        check(
            lockedHealLifecycle.screenLocked && !lockedHealLifecycle.trusted
                && !lockedHealHost.isRemapperRunning && lockedHealLifecycle.safetyMode == .off)

        lockedHealHost.accessStatus = .granted
        lockedHealHost.allAppsTrust = true
        let stillLockedAccess = lockedHealHost.checkAccessCount
        let stillLockedPolls = lockedHealHost.screenLockedCheckCount
        lockedHealLifecycle.handleApplicationActivated()
        check(
            lockedHealHost.screenLockedCheckCount == stillLockedPolls + 1
                && lockedHealHost.checkAccessCount == stillLockedAccess
                && lockedHealLifecycle.screenLocked && !lockedHealLifecycle.trusted
                && !lockedHealHost.isRemapperRunning)

        // Screen asleep while locked and untrusted skips both isScreenLocked() and checkAccessStatus().
        lockedHealLifecycle.handleScreenSleepChanged(sleeping: true)
        let asleepLockedPolls = lockedHealHost.screenLockedCheckCount
        let asleepLockedAccess = lockedHealHost.checkAccessCount
        lockedHealLifecycle.handleApplicationActivated()
        check(
            lockedHealHost.screenLockedCheckCount == asleepLockedPolls
                && lockedHealHost.checkAccessCount == asleepLockedAccess
                && lockedHealLifecycle.screenLocked && !lockedHealHost.isRemapperRunning)
        lockedHealHost.accessStatus = initialStatus
        lockedHealHost.allAppsTrust = false
        lockedHealLifecycle.handleScreenSleepChanged(sleeping: false)
        check(lockedHealLifecycle.screenLocked && !lockedHealLifecycle.screenAsleep && !lockedHealLifecycle.trusted)

        // Unlock happens without com.apple.screenIsUnlocked and permission is now granted: app switch heals and activates.
        lockedHealHost.screenLocked = false
        lockedHealHost.accessStatus = .granted
        lockedHealHost.allAppsTrust = true
        let healPollsBefore = lockedHealHost.screenLockedCheckCount
        let healAccessBefore = lockedHealHost.checkAccessCount
        let healStartsBefore = lockedHealHost.startCount
        lockedHealLifecycle.handleApplicationActivated()
        check(
            lockedHealHost.screenLockedCheckCount == healPollsBefore + 1
                && lockedHealHost.checkAccessCount == healAccessBefore + 1
                && lockedHealHost.startCount == healStartsBefore + 1
                && !lockedHealLifecycle.screenLocked
                && lockedHealLifecycle.trusted && lockedHealLifecycle.accessStatus == .granted
                && lockedHealHost.isRemapperRunning
                && lockedHealLifecycle.statusSnapshot.statusText == "active"
                && lockedHealLifecycle.statusSnapshot.menuTitle == "NoCaps 2.2 — Active"
                && lockedHealLifecycle.safetyMode == .activeTrailing(step: 0)
                && lockedHealLifecycle.safetyTimerArmed)

        // Once healed and trusted, subsequent app activation performs ZERO isScreenLocked() and checkAccessStatus() calls.
        let postHealPolls = lockedHealHost.screenLockedCheckCount
        let postHealAccess = lockedHealHost.checkAccessCount
        lockedHealLifecycle.handleApplicationActivated()
        check(
            lockedHealHost.screenLockedCheckCount == postHealPolls
                && lockedHealHost.checkAccessCount == postHealAccess
                && lockedHealHost.isRemapperRunning)
    }

    // Guarded untrusted states (screenAsleep, inactive session, cleanupPending, paused) perform ZERO checks.
    untrustedLifecycle.handleScreenSleepChanged(sleeping: true)
    untrustedHost.accessStatus = .granted
    untrustedHost.allAppsTrust = true
    let asleepUntrustedChecks = untrustedHost.checkAccessCount
    let asleepUntrustedLockChecks = untrustedHost.screenLockedCheckCount
    untrustedLifecycle.handleApplicationActivated()
    check(
        untrustedHost.checkAccessCount == asleepUntrustedChecks
            && untrustedHost.screenLockedCheckCount == asleepUntrustedLockChecks
            && !untrustedLifecycle.trusted)
    untrustedHost.accessStatus = .denied
    untrustedHost.allAppsTrust = false
    untrustedLifecycle.handleScreenSleepChanged(sleeping: false)

    untrustedLifecycle.handleSessionChanged(.didResignActive)
    untrustedHost.accessStatus = .granted
    untrustedHost.allAppsTrust = true
    let inactiveUntrustedChecks = untrustedHost.checkAccessCount
    untrustedLifecycle.handleApplicationActivated()
    check(untrustedHost.checkAccessCount == inactiveUntrustedChecks && !untrustedLifecycle.trusted)
    untrustedHost.accessStatus = .denied
    untrustedHost.allAppsTrust = false
    untrustedLifecycle.handleSessionChanged(.didBecomeActive)

    let cleanupUntrustedHost = MockLifecycleHost()
    cleanupUntrustedHost.stopReturns = false
    cleanupUntrustedHost.accessStatus = .denied
    cleanupUntrustedHost.allAppsTrust = false
    let cleanupUntrustedLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: cleanupUntrustedHost)
    check(cleanupUntrustedLifecycle.launch(preflightedStatus: { .denied }))
    check(
        cleanupUntrustedLifecycle.enabled && !cleanupUntrustedLifecycle.trusted
            && cleanupUntrustedLifecycle.cleanupPending && cleanupUntrustedHost.sessionIsActive)
    cleanupUntrustedHost.accessStatus = .granted
    cleanupUntrustedHost.allAppsTrust = true
    let cleanupUntrustedChecks = cleanupUntrustedHost.checkAccessCount
    cleanupUntrustedLifecycle.handleApplicationActivated()
    check(
        cleanupUntrustedHost.checkAccessCount == cleanupUntrustedChecks
            && !cleanupUntrustedLifecycle.trusted && !cleanupUntrustedHost.isRemapperRunning)

    // When paused (enabled == false) while untrusted, handleApplicationActivated() performs ZERO checkAccessStatus() calls.
    check(!untrustedLifecycle.toggleEnabled())
    check(!untrustedLifecycle.enabled && !untrustedLifecycle.trusted)
    untrustedHost.accessStatus = .granted
    untrustedHost.allAppsTrust = true
    let pausedUntrustedChecks = untrustedHost.checkAccessCount
    let pausedUntrustedSnaps = untrustedHost.snapshots.count
    untrustedLifecycle.handleApplicationActivated()
    check(
        untrustedHost.checkAccessCount == pausedUntrustedChecks
            && untrustedHost.snapshots.count == pausedUntrustedSnaps
            && !untrustedLifecycle.trusted && !untrustedHost.isRemapperRunning
            && untrustedLifecycle.safetyMode == .off && !untrustedLifecycle.safetyTimerArmed)
    untrustedHost.accessStatus = .denied
    untrustedHost.allAppsTrust = false
    check(untrustedLifecycle.toggleEnabled())
    check(untrustedLifecycle.enabled && !untrustedLifecycle.trusted)

    // macOS 13-27.2 / live grant (.denied -> .granted): switching back from System Settings activates immediately.
    untrustedHost.accessStatus = .granted
    untrustedHost.allAppsTrust = true
    let grantChecksBefore = untrustedHost.checkAccessCount
    let grantStartsBefore = untrustedHost.startCount
    untrustedLifecycle.handleApplicationActivated()
    check(
        untrustedHost.checkAccessCount == grantChecksBefore + 1
            && untrustedHost.startCount == grantStartsBefore + 1
            && untrustedLifecycle.trusted && untrustedLifecycle.accessStatus == .granted
            && untrustedHost.isRemapperRunning
            && untrustedLifecycle.statusSnapshot.statusText == "active"
            && untrustedLifecycle.safetyMode == .activeTrailing(step: 0)
            && untrustedLifecycle.safetyTimerArmed)

    // Once trusted, normal app activation performs ZERO checkAccessStatus() calls.
    let trustedChecksBefore = untrustedHost.checkAccessCount
    untrustedLifecycle.handleApplicationActivated()
    check(untrustedHost.checkAccessCount == trustedChecksBefore && untrustedHost.isRemapperRunning)

    // Direct .limitedToSelectedApps -> .granted transition on app activation also activates immediately.
    let limitedGrantHost = MockLifecycleHost()
    limitedGrantHost.accessStatus = .limitedToSelectedApps
    limitedGrantHost.allAppsTrust = false
    let limitedGrantLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: limitedGrantHost)
    check(limitedGrantLifecycle.launch(preflightedStatus: { .limitedToSelectedApps }))
    limitedGrantLifecycle.refresh(checkPermission: false)
    limitedGrantHost.accessStatus = .granted
    limitedGrantHost.allAppsTrust = true
    let directGrantChecks = limitedGrantHost.checkAccessCount
    limitedGrantLifecycle.handleApplicationActivated()
    check(
        limitedGrantHost.checkAccessCount == directGrantChecks + 1
            && limitedGrantLifecycle.trusted && limitedGrantHost.isRemapperRunning
            && limitedGrantLifecycle.safetyMode == .activeTrailing(step: 0))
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

    // Screen wake reconciles isScreenLocked() unconditionally, resumes remapping when unlocked, and checks permissions.
    let accessBefore = host.checkAccessCount
    let lockChecksBeforeWake = host.screenLockedCheckCount
    lifecycle.handleScreenSleepChanged(sleeping: false)
    check(
        !lifecycle.screenAsleep && !lifecycle.screenLocked && host.isRemapperRunning
            && host.checkAccessCount == accessBefore + 1
            && host.screenLockedCheckCount == lockChecksBeforeWake + 1
            && lifecycle.safetyMode == .activeTrailing(step: 0))

    // Dropped com.apple.screenIsLocked during display-only sleep is caught unconditionally on screensDidWake,
    // preventing remapping on the Lock Screen even without a prior screenIsLocked notification or system sleep.
    lifecycle.handleScreenSleepChanged(sleeping: true)
    check(lifecycle.screenAsleep && !lifecycle.screenLocked && !host.isRemapperRunning)
    host.screenLocked = true
    let lockChecksDroppedLock = host.screenLockedCheckCount
    let startsBeforeDroppedLock = host.startCount
    lifecycle.handleScreenSleepChanged(sleeping: false)
    check(
        host.screenLockedCheckCount == lockChecksDroppedLock + 1
            && !lifecycle.screenAsleep && lifecycle.screenLocked && lifecycle.isPaused
            && !host.isRemapperRunning && host.startCount == startsBeforeDroppedLock
            && lifecycle.safetyMode == .off && !lifecycle.safetyTimerArmed
            && lifecycle.statusSnapshot.statusText == "paused while screen is locked")
    host.screenLocked = false
    lifecycle.handleScreenLockChanged(locked: false)
    check(!lifecycle.screenLocked && host.isRemapperRunning)

    // Dropped com.apple.screenIsUnlocked when screensDidWake fired before didWake heals cleanly on didWake.
    lifecycle.handleScreenSleepChanged(sleeping: true)
    lifecycle.handleSessionChanged(.willSleep)
    host.screenLocked = true
    lifecycle.handleScreenSleepChanged(sleeping: false)
    check(!host.sessionIsActive && !lifecycle.screenAsleep && lifecycle.screenLocked && !host.isRemapperRunning)
    host.screenLocked = false
    let lockChecksBeforeDidWakeHeal = host.screenLockedCheckCount
    lifecycle.handleSessionChanged(.didWake)
    check(
        host.screenLockedCheckCount == lockChecksBeforeDidWakeHeal + 1
            && host.sessionIsActive && !lifecycle.screenAsleep && !lifecycle.screenLocked
            && host.isRemapperRunning && lifecycle.statusSnapshot.statusText == "active"
            && lifecycle.safetyMode == .activeTrailing(step: 0))

    // Dropped com.apple.screenIsLocked when awake before willSleep/didWake is caught on didWake when !screenAsleep.
    lifecycle.handleSessionChanged(.willSleep)
    check(!host.sessionIsActive && !lifecycle.screenAsleep && !lifecycle.screenLocked && !host.isRemapperRunning)
    host.screenLocked = true
    let startsBeforeLockedDidWake = host.startCount
    lifecycle.handleSessionChanged(.didWake)
    check(
        host.sessionIsActive && !lifecycle.screenAsleep && lifecycle.screenLocked && !host.isRemapperRunning
            && host.startCount == startsBeforeLockedDidWake && lifecycle.safetyMode == .off
            && lifecycle.statusSnapshot.statusText == "paused while screen is locked")
    host.screenLocked = false
    lifecycle.handleScreenLockChanged(locked: false)
    check(!lifecycle.screenLocked && host.isRemapperRunning)

    // Dark-wake latch preserves an already-latched screenLocked == true while screenAsleep is still true,
    // even if live isScreenLocked() transiently reads false during dark wake, and clears once display wakes unlocked.
    lifecycle.handleScreenSleepChanged(sleeping: true)
    host.screenLocked = true
    lifecycle.handleScreenLockChanged(locked: true)
    lifecycle.handleSessionChanged(.willSleep)
    host.screenLocked = false
    lifecycle.handleSessionChanged(.didWake)
    check(
        host.sessionIsActive && lifecycle.screenAsleep && lifecycle.screenLocked && !host.isRemapperRunning
            && lifecycle.safetyMode == .off)
    lifecycle.handleScreenSleepChanged(sleeping: false)
    check(
        !lifecycle.screenAsleep && !lifecycle.screenLocked && host.isRemapperRunning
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

    // Dropped or reordered screensDidWakeNotification: com.apple.screenIsUnlocked clears stale screenAsleep immediately.
    lifecycle.handleScreenSleepChanged(sleeping: true)
    host.screenLocked = true
    lifecycle.handleScreenLockChanged(locked: true)
    check(
        lifecycle.screenAsleep && lifecycle.screenLocked && lifecycle.isPaused && !host.isRemapperRunning
            && lifecycle.safetyMode == .off)
    host.screenLocked = false
    let accessBeforeDroppedWakeUnlock = host.checkAccessCount
    lifecycle.handleScreenLockChanged(locked: false)
    check(
        !lifecycle.screenLocked && !lifecycle.screenAsleep && !lifecycle.isPaused && host.isRemapperRunning
            && host.checkAccessCount == accessBeforeDroppedWakeUnlock + 1
            && lifecycle.statusSnapshot.statusText == "active"
            && lifecycle.safetyMode == .activeTrailing(step: 0))
    // Late screensDidWakeNotification arriving after unlock stays cleanly active without disrupting remapping.
    lifecycle.handleScreenSleepChanged(sleeping: false)
    check(!lifecycle.screenLocked && !lifecycle.screenAsleep && host.isRemapperRunning)

    // Unlock arriving while session is still inactive clears screenAsleep/screenLocked but stays safely paused until didWake.
    lifecycle.handleScreenSleepChanged(sleeping: true)
    host.screenLocked = true
    lifecycle.handleScreenLockChanged(locked: true)
    lifecycle.handleSessionChanged(.willSleep)
    check(!host.sessionIsActive && lifecycle.screenAsleep && lifecycle.screenLocked && !host.isRemapperRunning)
    host.screenLocked = false
    lifecycle.handleScreenLockChanged(locked: false)
    check(
        !host.sessionIsActive && !lifecycle.screenAsleep && !lifecycle.screenLocked && lifecycle.isPaused
            && !host.isRemapperRunning)
    lifecycle.handleSessionChanged(.didWake)
    check(
        host.sessionIsActive && !lifecycle.screenAsleep && !lifecycle.screenLocked && host.isRemapperRunning
            && lifecycle.statusSnapshot.statusText == "active"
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

    // Menu opening while the screen is still locked keeps screenLocked true and stays paused without starting.
    host.screenLocked = true
    lifecycle.handleScreenSleepChanged(sleeping: true)
    lifecycle.handleScreenLockChanged(locked: true)
    check(lifecycle.screenAsleep && lifecycle.screenLocked && !host.isRemapperRunning)
    host.callOrder.removeAll()
    lifecycle.handleMenuWillOpen()
    check(
        !lifecycle.screenAsleep && lifecycle.screenLocked && !host.isRemapperRunning
            && lifecycle.isPaused && lifecycle.safetyMode == .off
            && lifecycle.statusSnapshot.statusText == "paused while screen is locked"
            && !host.callOrder.contains("start"))

    // Menu opening reconciles screenLocked = host.isScreenLocked() and self-heals a dropped unlock notification.
    host.screenLocked = false
    lifecycle.handleScreenSleepChanged(sleeping: true)
    lifecycle.handleScreenLockChanged(locked: true)
    check(lifecycle.screenAsleep && lifecycle.screenLocked && !host.isRemapperRunning)
    lifecycle.handleMenuWillOpen()
    check(!lifecycle.screenAsleep && !lifecycle.screenLocked && host.isRemapperRunning)

    // Menu opening while unlocked in state but actually locked on host stops remapping instead of keeping it active.
    host.screenLocked = true
    host.callOrder.removeAll()
    lifecycle.handleMenuWillOpen()
    check(
        lifecycle.screenLocked && !host.isRemapperRunning && lifecycle.isPaused
            && lifecycle.safetyMode == .off
            && lifecycle.statusSnapshot.statusText == "paused while screen is locked"
            && host.callOrder == ["stop"])
    host.screenLocked = false
    lifecycle.handleMenuWillOpen()
    check(!lifecycle.screenLocked && host.isRemapperRunning)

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

private func makeQuitEvent(
    attribute: NSAppleEventDescriptor? = nil,
    param: NSAppleEventDescriptor? = nil
) -> NSAppleEventDescriptor {
    let event = NSAppleEventDescriptor.appleEvent(
        withEventClass: AEEventClass(kCoreEventClass),
        eventID: AEEventID(kAEQuitApplication),
        targetDescriptor: nil,
        returnID: AEReturnID(kAutoGenerateReturnID),
        transactionID: AETransactionID(kAnyTransactionID)
    )
    if let attribute {
        event.setAttribute(attribute, forKeyword: AEKeyword(kAEQuitReason))
    }
    if let param {
        event.setParam(param, forKeyword: AEKeyword(kAEQuitReason))
    }
    return event
}

private func checkQuitReasonDetection() {

    let systemShutdownReasons: [UInt32] = [kAELogOut, kAEReallyLogOut, kAERestart, kAEShutDown]
    for reason in systemShutdownReasons {
        check(AppLifecycle.isSystemSessionEndQuitReason(reason))
        let typeAttrEvent = makeQuitEvent(attribute: NSAppleEventDescriptor(typeCode: reason))
        check(
            AppLifecycle.quitReason(from: typeAttrEvent) == reason
                && AppLifecycle.isSystemSessionEndQuitEvent(typeAttrEvent))
        let enumAttrEvent = makeQuitEvent(attribute: NSAppleEventDescriptor(enumCode: reason))
        check(
            AppLifecycle.quitReason(from: enumAttrEvent) == reason
                && AppLifecycle.isSystemSessionEndQuitEvent(enumAttrEvent))
        let typeParamEvent = makeQuitEvent(param: NSAppleEventDescriptor(typeCode: reason))
        check(
            AppLifecycle.quitReason(from: typeParamEvent) == reason
                && AppLifecycle.isSystemSessionEndQuitEvent(typeParamEvent))
        let enumParamEvent = makeQuitEvent(param: NSAppleEventDescriptor(enumCode: reason))
        check(
            AppLifecycle.quitReason(from: enumParamEvent) == reason
                && AppLifecycle.isSystemSessionEndQuitEvent(enumParamEvent))
    }

    let nonShutdownReasons: [UInt32] = [
        0, kAEQuitApplication, kAEShowRestartDialog, kAEShowShutdownDialog, kAEYes, kAENo, 0x7161_6C6C,
    ]
    for reason in nonShutdownReasons {
        check(!AppLifecycle.isSystemSessionEndQuitReason(reason))
        let typeEvent = makeQuitEvent(attribute: NSAppleEventDescriptor(typeCode: reason))
        check(
            AppLifecycle.quitReason(from: typeEvent) == reason
                && !AppLifecycle.isSystemSessionEndQuitEvent(typeEvent))
        let enumEvent = makeQuitEvent(attribute: NSAppleEventDescriptor(enumCode: reason))
        check(
            AppLifecycle.quitReason(from: enumEvent) == reason
                && !AppLifecycle.isSystemSessionEndQuitEvent(enumEvent))
    }

    // Absent, nil, non-Apple-event, and unsupported descriptor types never classify as system session end.
    check(AppLifecycle.quitReason(from: nil) == nil && !AppLifecycle.isSystemSessionEndQuitEvent(nil))
    let nullDesc = NSAppleEventDescriptor.null()
    check(AppLifecycle.quitReason(from: nullDesc) == nil && !AppLifecycle.isSystemSessionEndQuitEvent(nullDesc))
    let plainQuit = makeQuitEvent()
    check(AppLifecycle.quitReason(from: plainQuit) == nil && !AppLifecycle.isSystemSessionEndQuitEvent(plainQuit))
    let int32Event = makeQuitEvent(attribute: NSAppleEventDescriptor(int32: Int32(bitPattern: kAERestart)))
    check(AppLifecycle.quitReason(from: int32Event) == nil && !AppLifecycle.isSystemSessionEndQuitEvent(int32Event))
    let stringEvent = makeQuitEvent(attribute: NSAppleEventDescriptor(string: "rest"))
    check(AppLifecycle.quitReason(from: stringEvent) == nil && !AppLifecycle.isSystemSessionEndQuitEvent(stringEvent))

    // Attribute descriptor takes precedence over parameter descriptor when both are present.
    let attrWinsNonShutdown = makeQuitEvent(
        attribute: NSAppleEventDescriptor(typeCode: kAEQuitApplication),
        param: NSAppleEventDescriptor(typeCode: kAERestart))
    check(
        AppLifecycle.quitReason(from: attrWinsNonShutdown) == kAEQuitApplication
            && !AppLifecycle.isSystemSessionEndQuitEvent(attrWinsNonShutdown))
    let attrWinsShutdown = makeQuitEvent(
        attribute: NSAppleEventDescriptor(enumCode: kAEShutDown),
        param: NSAppleEventDescriptor(enumCode: kAEQuitApplication))
    check(
        AppLifecycle.quitReason(from: attrWinsShutdown) == kAEShutDown
            && AppLifecycle.isSystemSessionEndQuitEvent(attrWinsShutdown))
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

    // Manual quit restore failure with "Keep Running" returns .terminateCancel and arms cleanupRetry(0).
    host.stopError = LifecycleFailure()
    var quitFailureMessages: [String] = []
    let keepRunningDecision = lifecycle.handleShouldTerminate(isSystemShutdown: false) { message in
        check(lifecycle.modalAlertOpen && lifecycle.isModalAlertOpen)
        quitFailureMessages.append(message)
        return false
    }
    check(
        keepRunningDecision == .terminateCancel
            && quitFailureMessages.count == 1
            && quitFailureMessages[0].contains("Caps Lock could not be restored.")
            && quitFailureMessages[0].contains("Keep NoCaps running")
            && quitFailureMessages[0].contains("quit anyway")
            && !lifecycle.modalAlertOpen
            && lifecycle.cleanupPending
            && lifecycle.safetyMode == .cleanupRetry(step: 0)
            && lifecycle.safetyTimerArmed)

    // Manual quit restore failure with "Quit Anyway" cancels safety timer and returns .terminateNow (keeping cleanupPending).
    let cancelBeforeQuitAnyway = host.cancelCount
    let quitAnywayDecision = lifecycle.handleShouldTerminate(isSystemShutdown: false) { message in
        check(lifecycle.modalAlertOpen && message.contains("Caps Lock could not be restored."))
        return true
    }
    check(
        quitAnywayDecision == .terminateNow
            && !lifecycle.modalAlertOpen
            && lifecycle.cleanupPending
            && lifecycle.safetyMode == .off
            && !lifecycle.safetyTimerArmed
            && host.cancelCount > cancelBeforeQuitAnyway)

    // Manual quit restore success stops remapper, cancels timer, skips alert, and returns .terminateNow.
    host.stopError = nil
    let cancelBefore = host.cancelCount
    var successPromptCalls = 0
    let manualSuccessDecision = lifecycle.handleShouldTerminate(isSystemShutdown: false) { _ in
        successPromptCalls += 1
        return true
    }
    check(
        manualSuccessDecision == .terminateNow && successPromptCalls == 0
            && !lifecycle.cleanupPending && lifecycle.safetyMode == .off && !lifecycle.safetyTimerArmed
            && host.cancelCount > cancelBefore)

    // System shutdown/restart/logout restore failure NEVER blocks, NEVER shows alert, and NEVER arms cleanupRetry.
    let sysFailHost = MockLifecycleHost()
    let sysFailLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: sysFailHost)
    check(!sysFailLifecycle.launch(preflightedStatus: { .granted }))
    check(sysFailHost.isRemapperRunning && sysFailLifecycle.safetyTimerArmed)
    let sysFailSchedulesBefore = sysFailHost.schedules.count
    let sysFailCancelsBefore = sysFailHost.cancelCount
    sysFailHost.stopError = NoCapsError("Journal corrupt")
    var sysFailPromptCalls = 0
    let sysFailDecision = sysFailLifecycle.handleShouldTerminate(isSystemShutdown: true) { _ in
        sysFailPromptCalls += 1
        return false
    }
    check(
        sysFailDecision == .terminateNow && sysFailPromptCalls == 0
            && !sysFailHost.isRemapperRunning && !sysFailLifecycle.enabled
            && sysFailLifecycle.cleanupPending && sysFailLifecycle.lastError == "Journal corrupt"
            && sysFailLifecycle.safetyMode == .off && !sysFailLifecycle.safetyTimerArmed
            && sysFailHost.cancelCount > sysFailCancelsBefore
            && sysFailHost.schedules.count == sysFailSchedulesBefore
            && sysFailHost.focusModalCount == 0)

    // System shutdown restore success stops remapper cleanly and returns .terminateNow.
    let sysOkHost = MockLifecycleHost()
    let sysOkLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: sysOkHost)
    check(!sysOkLifecycle.launch(preflightedStatus: { .granted }))
    let sysOkCancelsBefore = sysOkHost.cancelCount
    var sysOkPromptCalls = 0
    let sysOkDecision = sysOkLifecycle.handleShouldTerminate(isSystemShutdown: true) { _ in
        sysOkPromptCalls += 1
        return false
    }
    check(
        sysOkDecision == .terminateNow && sysOkPromptCalls == 0
            && !sysOkHost.isRemapperRunning && !sysOkLifecycle.cleanupPending
            && sysOkLifecycle.safetyMode == .off && !sysOkLifecycle.safetyTimerArmed
            && sysOkHost.cancelCount > sysOkCancelsBefore)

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

    // 1. openPermissions() on 27.3+: permission granted while guidance was open -> immediate activation failure surfaces error.
    let grantHost = MockLifecycleHost()
    grantHost.accessStatus = .denied
    let grantLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: grantHost)
    check(grantLifecycle.launch(preflightedStatus: { .denied }))
    grantHost.startError = NoCapsError(capsOnError)
    var guidanceTitles: [String] = []
    let grantResult = grantLifecycle.runPermissionPrompt(
        checkPermission: true,
        showActivationError: true,
        openSettingsWithoutGuidance: true,
        permissionModel: .systemProtectionOverride,
        confirmGuidance: { guidance in
            guidanceTitles.append(guidance.title)
            return true
        },
        requestAccess: {
            grantHost.accessStatus = .granted
            return .granted
        })
    check(
        guidanceTitles == ["Allow Keyboard Access in System Settings"]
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
        openSettingsWithoutGuidance: true,
        permissionModel: .systemProtectionOverride,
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

    // 3. openPermissions() on 27.3+: clicking "Later" on guidance never opens Settings or pops an error (even with prior error).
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
        openSettingsWithoutGuidance: true,
        permissionModel: .systemProtectionOverride,
        confirmGuidance: { guidance in
            check(guidance.title == "Full Keyboard Access Required")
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
        openSettingsWithoutGuidance: true,
        permissionModel: .systemProtectionOverride,
        confirmGuidance: { _ in true },
        requestAccess: {
            laterHost.accessStatus = .granted
            return .granted
        })
    check(
        staleErrResult == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: nil)
            && laterLifecycle.trusted && !laterLifecycle.enabled && laterLifecycle.lastError == "Previous error")

    // 5. openPermissions() on 27.3+: still untrusted after request opens System Settings without popping an error alert.
    let deniedHost = MockLifecycleHost()
    deniedHost.accessStatus = .denied
    let deniedLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: deniedHost)
    check(deniedLifecycle.launch(preflightedStatus: { .denied }))
    let deniedResult = deniedLifecycle.runPermissionPrompt(
        checkPermission: true,
        showActivationError: true,
        openSettingsWithoutGuidance: true,
        permissionModel: .systemProtectionOverride,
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
        openSettingsWithoutGuidance: false,
        permissionModel: .systemProtectionOverride,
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
        openSettingsWithoutGuidance: true,
        permissionModel: .systemProtectionOverride,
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
        openSettingsWithoutGuidance: true,
        permissionModel: .systemProtectionOverride,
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
        openSettingsWithoutGuidance: true,
        permissionModel: .systemProtectionOverride,
        confirmGuidance: { _ in true },
        requestAccess: {
            toggleHost.accessStatus = .granted
            return .granted
        })
    check(
        toggleResult == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: capsOnError)
            && toggleLifecycle.trusted && !toggleLifecycle.enabled && toggleLifecycle.lastError == capsOnError)

    // 9. Launch vs menu-triggered prompts across all 3 permission models:
    // Pre-27.3 (.accessibility and .deviceControlAndDataAccess) launch suppresses auto-opening System Settings
    // so Apple's native TCC sheet is not buried; menu actions still open System Settings.
    for pre273Model in [KeyboardAccess.PermissionModel.accessibility, .deviceControlAndDataAccess] {
        let firstLaunchHost = MockLifecycleHost()
        firstLaunchHost.accessStatus = .denied
        let firstLaunchLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: firstLaunchHost)
        check(firstLaunchLifecycle.launch(preflightedStatus: { .denied }))
        var launchGuidanceCalls = 0
        var launchRequestCalls = 0
        let firstLaunchResult = firstLaunchLifecycle.runPermissionPrompt(
            checkPermission: false,
            showActivationError: false,
            openSettingsWithoutGuidance: false,
            permissionModel: pre273Model,
            confirmGuidance: { _ in
                launchGuidanceCalls += 1
                return true
            },
            requestAccess: {
                launchRequestCalls += 1
                return .denied
            })
        check(
            launchGuidanceCalls == 0 && launchRequestCalls == 1
                && firstLaunchResult == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: nil)
                && !firstLaunchLifecycle.trusted)

        // Menu "Allow Keyboard Access…" and "Enable NoCaps" still open System Settings on pre-27.3 models.
        var menuGuidanceCalls = 0
        var menuRequestCalls = 0
        let menuResult = firstLaunchLifecycle.runPermissionPrompt(
            checkPermission: true,
            showActivationError: true,
            openSettingsWithoutGuidance: true,
            permissionModel: pre273Model,
            confirmGuidance: { _ in
                menuGuidanceCalls += 1
                return true
            },
            requestAccess: {
                menuRequestCalls += 1
                return .denied
            })
        check(
            menuGuidanceCalls == 0 && menuRequestCalls == 1
                && menuResult == AppLifecycle.PermissionPromptResult(shouldOpenSettings: true, errorToShow: nil)
                && !firstLaunchLifecycle.trusted)

        // Pre-27.3 menu toggleEnabled() -> prompt opens System Settings when still denied, or surfaces activation error when granted.
        let togglePreHost = MockLifecycleHost()
        togglePreHost.accessStatus = .denied
        let togglePreLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: togglePreHost)
        check(togglePreLifecycle.launch(preflightedStatus: { .denied }))
        check(!togglePreLifecycle.toggleEnabled())
        check(togglePreLifecycle.toggleEnabled())
        let togglePreDenied = togglePreLifecycle.runPermissionPrompt(
            checkPermission: false,
            showActivationError: true,
            openSettingsWithoutGuidance: true,
            permissionModel: pre273Model,
            confirmGuidance: { _ in
                failCheck("Pre-27.3 model must not invoke guidance alert")
            },
            requestAccess: { .denied })
        check(togglePreDenied == AppLifecycle.PermissionPromptResult(shouldOpenSettings: true, errorToShow: nil))

        togglePreHost.startError = NoCapsError(capsOnError)
        let togglePreGranted = togglePreLifecycle.runPermissionPrompt(
            checkPermission: false,
            showActivationError: true,
            openSettingsWithoutGuidance: true,
            permissionModel: pre273Model,
            confirmGuidance: { _ in
                failCheck("Pre-27.3 model must not invoke guidance alert")
            },
            requestAccess: {
                togglePreHost.accessStatus = .granted
                return .granted
            })
        check(
            togglePreGranted == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: capsOnError)
                && togglePreLifecycle.trusted && !togglePreLifecycle.enabled
                && togglePreLifecycle.lastError == capsOnError)
    }

    // macOS 27.3+ (.systemProtectionOverride) launch still opens System Settings once the user clicks
    // "Open Privacy & Security" on the guidance alert, and skips when the user clicks "Later".
    for (status, expectedTitle) in [
        (KeyboardAccess.AccessStatus.denied, "Allow Keyboard Access in System Settings"),
        (.limitedToSelectedApps, "Full Keyboard Access Required"),
    ] {
        let launch273Host = MockLifecycleHost()
        launch273Host.accessStatus = status
        let launch273Lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: launch273Host)
        check(launch273Lifecycle.launch(preflightedStatus: { status }))

        var declinedGuidanceCalls = 0
        var declinedRequestCalls = 0
        let declinedLaunch = launch273Lifecycle.runPermissionPrompt(
            checkPermission: false,
            showActivationError: false,
            openSettingsWithoutGuidance: false,
            permissionModel: .systemProtectionOverride,
            confirmGuidance: { guidance in
                declinedGuidanceCalls += 1
                check(guidance.title == expectedTitle)
                return false
            },
            requestAccess: {
                declinedRequestCalls += 1
                return status
            })
        check(
            declinedGuidanceCalls == 1 && declinedRequestCalls == 0
                && declinedLaunch == AppLifecycle.PermissionPromptResult(shouldOpenSettings: false, errorToShow: nil))

        var confirmedGuidanceCalls = 0
        var confirmedRequestCalls = 0
        let confirmedLaunch = launch273Lifecycle.runPermissionPrompt(
            checkPermission: false,
            showActivationError: false,
            openSettingsWithoutGuidance: false,
            permissionModel: .systemProtectionOverride,
            confirmGuidance: { guidance in
                confirmedGuidanceCalls += 1
                check(guidance.title == expectedTitle)
                return true
            },
            requestAccess: {
                confirmedRequestCalls += 1
                return status
            })
        check(
            confirmedGuidanceCalls == 1 && confirmedRequestCalls == 1
                && confirmedLaunch == AppLifecycle.PermissionPromptResult(shouldOpenSettings: true, errorToShow: nil))
    }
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
        openSettingsWithoutGuidance: true,
        permissionModel: .systemProtectionOverride,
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
        openSettingsWithoutGuidance: true,
        permissionModel: .systemProtectionOverride,
        confirmGuidance: { guidance in
            check(guidance.title == "Allow Keyboard Access in System Settings")
            return permLifecycle.performModalAlert(fallback: false) {
                check(permLifecycle.modalAlertOpen && permLifecycle.isModalAlertOpen)
                // Re-entrant "Allow Keyboard Access…" focuses existing modal and skips requestAccess().
                let reentrantPrompt = permLifecycle.runPermissionPrompt(
                    checkPermission: true,
                    showActivationError: true,
                    openSettingsWithoutGuidance: true,
                    permissionModel: .systemProtectionOverride,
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
        openSettingsWithoutGuidance: true,
        permissionModel: .accessibility,
        confirmGuidance: { _ in true },
        requestAccess: {
            check(reqLifecycle.focusExistingModalAlert() && reqHost.focusModalCount == 1)
            check(!reqLifecycle.toggleEnabled() && reqLifecycle.enabled && reqHost.focusModalCount == 2)
            let nested = reqLifecycle.runPermissionPrompt(
                checkPermission: true,
                showActivationError: true,
                openSettingsWithoutGuidance: true,
                permissionModel: .accessibility,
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

    // 5. Termination while a modal is open:
    // - Manual quit restore failure focuses the existing modal without stacking and cancels termination.
    // - System shutdown restore failure still terminates immediately without focusing or showing any modal.
    // - Manual quit restore success terminates cleanly.
    let termHost = MockLifecycleHost()
    let termLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: termHost)
    check(!termLifecycle.launch(preflightedStatus: { .granted }))
    termLifecycle.performModalAlert(fallback: ()) {
        termHost.stopError = NoCapsError("Restore blocked")
        var stackedQuitPromptCalls = 0
        let manualFailDecision = termLifecycle.handleShouldTerminate(isSystemShutdown: false) { _ in
            stackedQuitPromptCalls += 1
            return true
        }
        check(
            manualFailDecision == .terminateCancel && stackedQuitPromptCalls == 0
                && termHost.focusModalCount == 1
                && termLifecycle.cleanupPending
                && termLifecycle.safetyMode == .cleanupRetry(step: 0))

        let schedulesBeforeSystemQuit = termHost.schedules.count
        let systemFailDecision = termLifecycle.handleShouldTerminate(isSystemShutdown: true) { _ in
            stackedQuitPromptCalls += 1
            return false
        }
        check(
            systemFailDecision == .terminateNow && stackedQuitPromptCalls == 0
                && termHost.focusModalCount == 1
                && termLifecycle.cleanupPending
                && termLifecycle.safetyMode == .off && !termLifecycle.safetyTimerArmed
                && termHost.schedules.count == schedulesBeforeSystemQuit)

        termHost.stopError = nil
        check(termLifecycle.handleShouldTerminate(isSystemShutdown: false) == .terminateNow)
        check(!termHost.isRemapperRunning && !termLifecycle.cleanupPending && termLifecycle.safetyMode == .off)
    }

    // External modal window (NSApp.modalWindow != nil) also suppresses manual Quit alert and returns .terminateCancel,
    // while re-entrant menu actions inside the manual Quit alert focus the alert without stacking.
    let extModalHost = MockLifecycleHost()
    let extModalLifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: extModalHost)
    check(!extModalLifecycle.launch(preflightedStatus: { .granted }))
    extModalHost.hasModalWindow = true
    extModalHost.stopError = NoCapsError("Restore blocked")
    var extQuitPromptCalls = 0
    check(
        extModalLifecycle.handleShouldTerminate(isSystemShutdown: false) { _ in
            extQuitPromptCalls += 1
            return true
        } == .terminateCancel)
    check(
        extQuitPromptCalls == 0 && extModalHost.focusModalCount == 1
            && extModalLifecycle.cleanupPending && extModalLifecycle.safetyMode == .cleanupRetry(step: 0))
    extModalHost.hasModalWindow = false

    let quitAlertDecision = extModalLifecycle.handleShouldTerminate(isSystemShutdown: false) { _ in
        check(extModalLifecycle.modalAlertOpen && extModalLifecycle.isModalAlertOpen)
        check(!extModalLifecycle.toggleEnabled() && extModalHost.focusModalCount == 2)
        var stacked = false
        extModalLifecycle.performModalAlert(fallback: ()) { stacked = true }
        check(!stacked && extModalHost.focusModalCount == 3)
        return true
    }
    check(
        quitAlertDecision == .terminateNow && !extModalLifecycle.modalAlertOpen
            && extModalLifecycle.safetyMode == .off && !extModalLifecycle.safetyTimerArmed)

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

private final class TrackingStatusButton: NSStatusBarButton {
    var appearsDisabledSetCount = 0
    var accessibilityLabelSetCount = 0
    var toolTipSetCount = 0
    var performClickCount = 0

    override var appearsDisabled: Bool {
        didSet { appearsDisabledSetCount += 1 }
    }

    override var toolTip: String? {
        didSet { toolTipSetCount += 1 }
    }

    override func setAccessibilityLabel(_ accessibilityLabel: String?) {
        accessibilityLabelSetCount += 1
        super.setAccessibilityLabel(accessibilityLabel)
    }

    override func performClick(_ sender: Any?) {
        performClickCount += 1
    }
}

private final class TrackingMenu: NSMenu {
    var cancelTrackingCount = 0
    var onCancelTracking: (() -> Void)?

    override func cancelTrackingWithoutAnimation() {
        cancelTrackingCount += 1
        onCancelTracking?()
    }
}

func checkMainHost(in directory: URL) throws {
    // 1. acquireInstanceLock(in:onContention:): acquire, contention without _exit, release & re-acquire, symlink guard.
    var contentions = 0
    guard let firstFD = acquireInstanceLock(in: directory.path, onContention: { contentions += 1 }) else {
        failCheck("Expected initial instance lock acquisition to succeed")
    }
    check(contentions == 0 && (fcntl(firstFD, F_GETFD) & FD_CLOEXEC) != 0)
    // Second acquisition (both without and with trailing slash) hits contention without exiting.
    check(acquireInstanceLock(in: directory.path, onContention: { contentions += 1 }) == nil && contentions == 1)
    check(acquireInstanceLock(in: "\(directory.path)/", onContention: { contentions += 1 }) == nil && contentions == 2)
    check(close(firstFD) == 0)
    // After release, re-acquisition succeeds cleanly.
    guard let secondFD = acquireInstanceLock(in: directory.path, onContention: { contentions += 1 }) else {
        failCheck("Expected instance lock re-acquisition to succeed after close")
    }
    check(contentions == 2 && close(secondFD) == 0)
    // Symlink lock path is rejected safely by O_NOFOLLOW without triggering contention.
    let symlinkDir = directory.appendingPathComponent("symlink-lock")
    try FileManager.default.createDirectory(at: symlinkDir, withIntermediateDirectories: true)
    let targetFile = directory.appendingPathComponent("target.txt")
    try Data("x".utf8).write(to: targetFile)
    try FileManager.default.createSymbolicLink(
        at: symlinkDir.appendingPathComponent("app.nocaps.NoCaps.lock"), withDestinationURL: targetFile)
    check(acquireInstanceLock(in: symlinkDir.path, onContention: { contentions += 1 }) == nil && contentions == 2)

    // 2. AppDelegate reusable CFRunLoopTimer scheduling, identity gating, real runloop firing, cancellation, recreation.
    do {
        let delegate = AppDelegate()
        var timerFires = 0
        delegate.testHooks = AppDelegate.TestHooks(
            onSafetyTimerFired: { timerFires += 1 }
        )
        let firstSchedule = AppLifecycle.TimerSchedule(delay: 0.5, tolerance: 0.05, mode: .activeTrailing(step: 0))
        check(delegate.scheduleSafetyTimer(firstSchedule))
        guard let timer1 = delegate.currentSafetyTimer else {
            failCheck("Expected safety timer to be created")
        }
        check(CFRunLoopTimerIsValid(timer1) && abs(CFRunLoopTimerGetTolerance(timer1) - 0.05) < 0.0001)

        // Rescheduling reuses the exact same CFRunLoopTimer instance and updates tolerance + fire date.
        let secondSchedule = AppLifecycle.TimerSchedule(delay: 0.015, tolerance: 0.002, mode: .activeTrailing(step: 1))
        check(delegate.scheduleSafetyTimer(secondSchedule))
        guard let timer2 = delegate.currentSafetyTimer else {
            failCheck("Expected safety timer to remain present")
        }
        check(timer2 === timer1 && abs(CFRunLoopTimerGetTolerance(timer2) - 0.002) < 0.0001)

        // Identity gating ignores foreign/stale CFRunLoopTimer callbacks.
        let foreignTimer = CFRunLoopTimerCreateWithHandler(
            kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + 60, 0, 0, 0
        ) { _ in }
        delegate.testDispatchSafetyTimer(foreignTimer)
        delegate.testDispatchSafetyTimer(nil)
        check(timerFires == 0 && delegate.currentSafetyTimer === timer1)

        // Real main runloop delivery fires the active timer once.
        let fireDeadline = Date(timeIntervalSinceNow: 1.0)
        while timerFires == 0, Date() < fireDeadline {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
        }
        check(timerFires == 1)

        // cancelSafetyTimer invalidates and clears the timer; next schedule allocates a fresh timer.
        delegate.cancelSafetyTimer()
        check(delegate.currentSafetyTimer == nil && !CFRunLoopTimerIsValid(timer1))
        check(delegate.scheduleSafetyTimer(firstSchedule))
        guard let timer3 = delegate.currentSafetyTimer else {
            failCheck("Expected new safety timer after cancel")
        }
        check(timer3 !== timer1 && CFRunLoopTimerIsValid(timer3))

        // Externally invalidated timer is replaced cleanly on next scheduleSafetyTimer.
        CFRunLoopTimerInvalidate(timer3)
        check(!CFRunLoopTimerIsValid(timer3))
        check(delegate.scheduleSafetyTimer(firstSchedule))
        guard let timer4 = delegate.currentSafetyTimer else {
            failCheck("Expected replacement safety timer after invalidation")
        }
        check(timer4 !== timer3 && CFRunLoopTimerIsValid(timer4))
        delegate.cancelSafetyTimer()
        check(delegate.currentSafetyTimer == nil && !CFRunLoopTimerIsValid(timer4))
    }

    // 3. AppDelegate.statusDidChange(_:) UI diffing updates menu items & button properties only on actual changes.
    do {
        let delegate = AppDelegate()
        let header = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let toggle = NSMenuItem(title: "Enable NoCaps", action: nil, keyEquivalent: "")
        let permissions = NSMenuItem(title: "Allow Keyboard Access…", action: nil, keyEquivalent: "")
        let details = NSMenuItem(title: "Show Error…", action: nil, keyEquivalent: "")
        let button = TrackingStatusButton()
        button.image = NSImage(size: NSSize(width: 18, height: 18))
        delegate.configureTestUI(
            header: header, toggle: toggle, permissions: permissions, details: details, button: button)

        let activeSnapshot = AppLifecycle.StatusSnapshot(
            enabled: true,
            trusted: true,
            accessStatus: .granted,
            isPaused: false,
            appearsDisabled: false,
            statusText: "active",
            menuTitle: "NoCaps 2.2 — Active",
            accessibilityDescription: "NoCaps 2.2 — Active",
            toolTip: "NoCaps 2.2 — active",
            toolTipKey: "active",
            toolTipIsError: false,
            permissionsTitle: "Allow Keyboard Access…",
            lastError: nil
        )
        delegate.statusDidChange(activeSnapshot)
        check(
            header.title == "NoCaps 2.2 — Active"
                && toggle.state == .on
                && permissions.isHidden
                && details.isHidden
                && !button.appearsDisabled
                && button.image?.accessibilityDescription == "NoCaps 2.2 — Active"
                && button.toolTip == "NoCaps 2.2 — active"
                && button.appearsDisabledSetCount == 1
                && button.accessibilityLabelSetCount == 1
                && button.toolTipSetCount == 1)

        // Identical snapshot triggers zero redundant AppKit button mutations.
        delegate.statusDidChange(activeSnapshot)
        check(
            button.appearsDisabledSetCount == 1
                && button.accessibilityLabelSetCount == 1
                && button.toolTipSetCount == 1)

        // Error + limited-access paused snapshot updates every changed UI element once.
        let errorSnapshot = AppLifecycle.StatusSnapshot(
            enabled: false,
            trusted: false,
            accessStatus: .limitedToSelectedApps,
            isPaused: true,
            appearsDisabled: true,
            statusText: "paused — needs attention",
            menuTitle: "NoCaps 2.2 — Paused (needs attention)",
            accessibilityDescription: "NoCaps 2.2 — Paused (needs attention)",
            toolTip: "Caps Lock error",
            toolTipKey: "Caps Lock error",
            toolTipIsError: true,
            permissionsTitle: "Allow Full Keyboard Access…",
            lastError: "Caps Lock error"
        )
        delegate.statusDidChange(errorSnapshot)
        check(
            header.title == "NoCaps 2.2 — Paused (needs attention)"
                && toggle.state == .off
                && !permissions.isHidden
                && permissions.title == "Allow Full Keyboard Access…"
                && !details.isHidden
                && button.appearsDisabled
                && button.image?.accessibilityDescription == "NoCaps 2.2 — Paused (needs attention)"
                && button.toolTip == "Caps Lock error"
                && button.appearsDisabledSetCount == 2
                && button.accessibilityLabelSetCount == 2
                && button.toolTipSetCount == 2)

        // Changing only toolTipKey / toolTipIsError updates toolTip without touching appearsDisabled or accessibilityLabel.
        let updatedErrorSnapshot = AppLifecycle.StatusSnapshot(
            enabled: false,
            trusted: false,
            accessStatus: .limitedToSelectedApps,
            isPaused: true,
            appearsDisabled: true,
            statusText: "paused — needs attention",
            menuTitle: "NoCaps 2.2 — Paused (needs attention)",
            accessibilityDescription: "NoCaps 2.2 — Paused (needs attention)",
            toolTip: "Different error",
            toolTipKey: "Different error",
            toolTipIsError: true,
            permissionsTitle: "Allow Full Keyboard Access…",
            lastError: "Different error"
        )
        delegate.statusDidChange(updatedErrorSnapshot)
        check(
            button.toolTip == "Different error"
                && button.appearsDisabledSetCount == 2
                && button.accessibilityLabelSetCount == 2
                && button.toolTipSetCount == 3)
    }

    // 4. AppDelegate.applicationShouldHandleReopen / handleReopen: modal focus, status button performClick, and locked/off-console guards.
    do {
        let delegate = AppDelegate()
        check(
            delegate.responds(to: #selector(NSApplicationDelegate.applicationShouldHandleReopen(_:hasVisibleWindows:))))
        let button = TrackingStatusButton()
        var focusModalCalls = 0
        var hasExternalModal = false
        var consoleSession = true
        var screenLocked = false
        var startRemapperCalls = 0
        delegate.testStatusButton = button
        delegate.testHooks = AppDelegate.TestHooks(
            sessionIsActive: { consoleSession },
            isRemapperRunning: { false },
            hasRemapperEventTap: { false },
            isRemapperIdle: { false },
            isRemapperKeyPressed: { false },
            hasModalWindow: { hasExternalModal },
            isConsoleSession: { consoleSession },
            isScreenLocked: { screenLocked },
            isSecureInputEnabled: { false },
            checkAccessStatus: { .granted },
            hasAllApplicationsTrust: { true },
            startRemapper: {
                startRemapperCalls += 1
                return 1
            },
            stopRemapper: { true },
            updateSession: { _ in },
            focusModalWindow: { focusModalCalls += 1 }
        )

        // No modal open: opens status menu via performClick(nil) and returns false.
        check(!delegate.handleReopen())
        check(button.performClickCount == 1 && focusModalCalls == 0 && startRemapperCalls == 0)

        // Modal alert open via lifecycle.performModalAlert: focuses existing modal without clicking status button.
        delegate.appLifecycle.performModalAlert(fallback: ()) {
            check(!delegate.handleReopen())
        }
        check(button.performClickCount == 1 && focusModalCalls == 1)

        // External modal window open (NSApp.modalWindow != nil): focuses modal without clicking status button.
        hasExternalModal = true
        check(!delegate.handleReopen())
        check(button.performClickCount == 1 && focusModalCalls == 2)
        hasExternalModal = false
        check(!delegate.handleReopen())
        check(button.performClickCount == 2 && focusModalCalls == 2)

        // Locked screen: returns false without clicking statusButton, focusing modals, or starting remapping.
        screenLocked = true
        check(!delegate.handleReopen())
        hasExternalModal = true
        check(!delegate.handleReopen())
        hasExternalModal = false
        delegate.appLifecycle.performModalAlert(fallback: ()) {
            check(!delegate.handleReopen())
        }
        check(button.performClickCount == 2 && focusModalCalls == 2 && startRemapperCalls == 0)

        // Off-console session: returns false without clicking statusButton, focusing modals, or starting remapping.
        screenLocked = false
        consoleSession = false
        check(!delegate.handleReopen())
        hasExternalModal = true
        check(!delegate.handleReopen())
        hasExternalModal = false
        check(button.performClickCount == 2 && focusModalCalls == 2 && startRemapperCalls == 0)

        // Back on unlocked console session: reopen works normally again.
        consoleSession = true
        check(!delegate.handleReopen())
        check(button.performClickCount == 3 && focusModalCalls == 2 && startRemapperCalls == 0)
    }

    // 5. AppDelegate.promptForPermissions: never steals focus when already trusted; activates only for modals or requestAccess.
    do {
        var sessionActive = true
        var remapperRunning = false
        var accessStatus: KeyboardAccess.AccessStatus = .granted
        var startError: Error?
        var model: KeyboardAccess.PermissionModel = .accessibility
        var guidanceConfirmed = true
        var requestResult: KeyboardAccess.AccessStatus = .denied
        var events: [String] = []
        var openedURLs: [String] = []

        let delegate = AppDelegate()
        delegate.testHooks = AppDelegate.TestHooks(
            sessionIsActive: { sessionActive },
            isRemapperRunning: { remapperRunning },
            hasRemapperEventTap: { remapperRunning },
            isRemapperIdle: { false },
            isRemapperKeyPressed: { false },
            hasModalWindow: { false },
            isConsoleSession: { true },
            isScreenLocked: { false },
            isSecureInputEnabled: { false },
            checkAccessStatus: { accessStatus },
            hasAllApplicationsTrust: { accessStatus == .granted },
            startRemapper: {
                if let startError { throw startError }
                remapperRunning = true
                return 1
            },
            stopRemapper: {
                remapperRunning = false
                return sessionActive
            },
            updateSession: { sessionActive = $0 },
            permissionModel: model,
            requestAccess: {
                events.append("requestAccess")
                accessStatus = requestResult
                return requestResult
            },
            activateApp: { events.append("activate") },
            focusModalWindow: { events.append("focusModal") },
            openSettingsURL: {
                events.append("openSettings")
                openedURLs.append($0.absoluteString)
            },
            presentGuidanceModal: { guidance in
                events.append("guidance:\(guidance.title)")
                return guidanceConfirmed
            },
            presentErrorModal: { message in
                events.append("error:\(message)")
            }
        )
        check(!delegate.appLifecycle.launch(preflightedStatus: { .granted }))
        delegate.cancelSafetyTimer()

        // (a) Already trusted & healthy: ZERO activateApp calls (does not steal foreground focus).
        events.removeAll()
        openedURLs.removeAll()
        delegate.promptForPermissions(
            checkPermission: true, showActivationError: true, openSettingsWithoutGuidance: true)
        check(events.isEmpty && openedURLs.isEmpty)
        delegate.cancelSafetyTimer()

        // (b) Already trusted with activation failure (e.g., Caps Lock ON): activates ONLY when presenting error modal.
        remapperRunning = false
        startError = NoCapsError("Turn Caps Lock off before enabling NoCaps.")
        events.removeAll()
        delegate.promptForPermissions(
            checkPermission: true, showActivationError: true, openSettingsWithoutGuidance: true)
        check(events == ["activate", "error:Turn Caps Lock off before enabling NoCaps."] && openedURLs.isEmpty)
        startError = nil
        delegate.cancelSafetyTimer()

        // (c) Untrusted on pre-27.3 (.accessibility): activates strictly before requestAccess, then opens Settings.
        accessStatus = .denied
        requestResult = .denied
        model = .accessibility
        delegate.testHooks?.permissionModel = model
        events.removeAll()
        openedURLs.removeAll()
        delegate.promptForPermissions(
            checkPermission: true, showActivationError: true, openSettingsWithoutGuidance: true)
        check(
            events == ["activate", "requestAccess", "openSettings"]
                && openedURLs == [KeyboardAccess.settingsURLString(for: .accessibility)])

        // (d) Untrusted on 27.3+ (.systemProtectionOverride), user clicks "Later": activates only for guidance modal.
        model = .systemProtectionOverride
        delegate.testHooks?.permissionModel = model
        guidanceConfirmed = false
        events.removeAll()
        openedURLs.removeAll()
        delegate.promptForPermissions(
            checkPermission: true, showActivationError: true, openSettingsWithoutGuidance: true)
        check(events == ["activate", "guidance:Allow Keyboard Access in System Settings"] && openedURLs.isEmpty)

        // (e) Untrusted on 27.3+, user confirms guidance and grants access: no Settings open, no error modal.
        guidanceConfirmed = true
        requestResult = .granted
        events.removeAll()
        openedURLs.removeAll()
        delegate.promptForPermissions(
            checkPermission: true, showActivationError: true, openSettingsWithoutGuidance: true)
        check(
            events == ["activate", "guidance:Allow Keyboard Access in System Settings", "activate", "requestAccess"]
                && openedURLs.isEmpty)
        delegate.cancelSafetyTimer()

        // (f) Existing modal alert open: focuses modal and skips permission prompt entirely.
        events.removeAll()
        delegate.appLifecycle.performModalAlert(fallback: ()) {
            delegate.promptForPermissions(
                checkPermission: true, showActivationError: true, openSettingsWithoutGuidance: true)
        }
        check(events == ["focusModal"])
    }

    let app = NSApplication.shared

    // 6. AppDelegate.menuNeedsUpdate(_:): builds real NSMenu in order, wires targets/actions/Cmd+Q, and syncs idempotently.
    do {
        var sessionActive = true
        var remapperRunning = false
        var accessStatus: KeyboardAccess.AccessStatus = .granted
        var loginStatus: SMAppService.Status = .notRegistered
        let button = TrackingStatusButton()
        button.image = NSImage(size: NSSize(width: 18, height: 18))

        let delegate = AppDelegate()
        check(delegate.responds(to: #selector(NSMenuDelegate.menuNeedsUpdate(_:))))
        delegate.testStatusButton = button
        delegate.testHooks = AppDelegate.TestHooks(
            sessionIsActive: { sessionActive },
            isRemapperRunning: { remapperRunning },
            hasRemapperEventTap: { remapperRunning },
            isRemapperIdle: { false },
            isRemapperKeyPressed: { false },
            hasModalWindow: { false },
            isConsoleSession: { true },
            isScreenLocked: { false },
            isSecureInputEnabled: { false },
            checkAccessStatus: { accessStatus },
            hasAllApplicationsTrust: { accessStatus == .granted },
            startRemapper: {
                remapperRunning = true
                return 1
            },
            stopRemapper: {
                remapperRunning = false
                return sessionActive
            },
            updateSession: { sessionActive = $0 },
            loginItemStatus: { loginStatus }
        )

        // Start in a locked/asleep state so first menuNeedsUpdate(_:) proves live handleMenuWillOpen() reconciliation.
        delegate.appLifecycle.handleScreenSleepChanged(sleeping: true)
        delegate.appLifecycle.handleScreenLockChanged(locked: true)
        check(delegate.appLifecycle.screenAsleep && delegate.appLifecycle.screenLocked && !remapperRunning)

        let titlePrefix = delegate.appLifecycle.appTitle
        let menu = NSMenu()
        delegate.menuNeedsUpdate(menu)
        check(menu.items.count == 8)

        let header = menu.items[0]
        let topSep = menu.items[1]
        let toggleItem = menu.items[2]
        let loginItem = menu.items[3]
        let permissionsItem = menu.items[4]
        let detailsItem = menu.items[5]
        let bottomSep = menu.items[6]
        let quitItem = menu.items[7]

        check(
            !header.isSeparatorItem && !header.isEnabled && header.action == nil && header.keyEquivalent == ""
                && header.title == "\(titlePrefix) — Active"
                && topSep.isSeparatorItem
                && toggleItem.title == "Enable NoCaps" && toggleItem.target === delegate
                && toggleItem.action == AppDelegate.toggleEnabledSelector && toggleItem.keyEquivalent == ""
                && toggleItem.state == .on
                && loginItem.title == "Launch at Login" && loginItem.target === delegate
                && loginItem.action == AppDelegate.toggleLaunchAtLoginSelector && loginItem.keyEquivalent == ""
                && loginItem.state == .off
                && permissionsItem.title == "Allow Keyboard Access…" && permissionsItem.target === delegate
                && permissionsItem.action == AppDelegate.openPermissionsSelector && permissionsItem.keyEquivalent == ""
                && permissionsItem.isHidden
                && detailsItem.title == "Show Error…" && detailsItem.target === delegate
                && detailsItem.action == AppDelegate.showLastErrorSelector && detailsItem.keyEquivalent == ""
                && detailsItem.isHidden
                && bottomSep.isSeparatorItem
                && quitItem.title == "Quit NoCaps" && quitItem.target === app
                && quitItem.action == #selector(NSApplication.terminate(_:))
                && quitItem.keyEquivalent == "q" && quitItem.keyEquivalentModifierMask == .command
                && !delegate.appLifecycle.screenAsleep && !delegate.appLifecycle.screenLocked
                && remapperRunning && !button.appearsDisabled)

        // Second menuNeedsUpdate(_:) syncs state in place without duplicating items.
        let initialItems = menu.items
        accessStatus = .limitedToSelectedApps
        loginStatus = .requiresApproval
        delegate.appLifecycle.handleInputSuspended(error: NoCapsError("Caps Lock conflict"))
        delegate.menuNeedsUpdate(menu)
        check(menu.items.count == 8)
        for index in 0..<8 {
            check(menu.items[index] === initialItems[index])
        }
        check(
            header.title == "\(titlePrefix) — Paused (needs attention)"
                && toggleItem.state == .off
                && loginItem.title == "Launch at Login — Allow in Settings…" && loginItem.state == .off
                && permissionsItem.title == "Allow Full Keyboard Access…" && !permissionsItem.isHidden
                && !detailsItem.isHidden
                && button.appearsDisabled)

        // Third menuNeedsUpdate(_:) updates Launch at Login enabled state and denied permission title without duplication.
        accessStatus = .denied
        loginStatus = .enabled
        delegate.menuNeedsUpdate(menu)
        check(menu.items.count == 8)
        for index in 0..<8 {
            check(menu.items[index] === initialItems[index])
        }
        check(
            loginItem.title == "Launch at Login" && loginItem.state == .on
                && permissionsItem.title == "Allow Keyboard Access…" && !permissionsItem.isHidden)
        delegate.cancelSafetyTimer()
    }

    // 7. AppDelegate toggleEnabled(), openPermissions(), and showLastError() action routing through wired menu items.
    do {
        var sessionActive = true
        var remapperRunning = false
        var accessStatus: KeyboardAccess.AccessStatus = .granted
        var checkAccessCount = 0
        var startError: Error?
        var model: KeyboardAccess.PermissionModel = .accessibility
        var guidanceConfirmed = true
        var requestResult: KeyboardAccess.AccessStatus = .denied
        var events: [String] = []
        var openedURLs: [String] = []

        let delegate = AppDelegate()
        delegate.testHooks = AppDelegate.TestHooks(
            sessionIsActive: { sessionActive },
            isRemapperRunning: { remapperRunning },
            hasRemapperEventTap: { remapperRunning },
            isRemapperIdle: { false },
            isRemapperKeyPressed: { false },
            hasModalWindow: { false },
            isConsoleSession: { true },
            isScreenLocked: { false },
            isSecureInputEnabled: { false },
            checkAccessStatus: {
                checkAccessCount += 1
                return accessStatus
            },
            hasAllApplicationsTrust: { accessStatus == .granted },
            startRemapper: {
                if let startError { throw startError }
                remapperRunning = true
                return 1
            },
            stopRemapper: {
                remapperRunning = false
                return sessionActive
            },
            updateSession: { sessionActive = $0 },
            permissionModel: model,
            requestAccess: {
                events.append("requestAccess")
                accessStatus = requestResult
                return requestResult
            },
            activateApp: { events.append("activate") },
            focusModalWindow: { events.append("focusModal") },
            openSettingsURL: {
                events.append("openSettings")
                openedURLs.append($0.absoluteString)
            },
            presentGuidanceModal: { guidance in
                events.append("guidance:\(guidance.title)")
                return guidanceConfirmed
            },
            presentErrorModal: { message in
                events.append("error:\(message)")
            },
            loginItemStatus: { .notRegistered }
        )

        let menu = NSMenu()
        delegate.menuNeedsUpdate(menu)
        let header = menu.items[0]
        let toggleItem = menu.items[2]
        let permissionsItem = menu.items[4]
        let detailsItem = menu.items[5]
        let titlePrefix = delegate.appLifecycle.appTitle
        check(delegate.appLifecycle.enabled && remapperRunning && toggleItem.state == .on)

        func trigger(_ item: NSMenuItem) {
            guard let action = item.action else { failCheck("Expected non-nil action on \(item.title)") }
            check(app.sendAction(action, to: item.target, from: item))
        }

        // (a) toggleEnabled() pauses cleanly with zero focus steal or modal alerts.
        events.removeAll()
        trigger(toggleItem)
        check(
            !delegate.appLifecycle.enabled && !remapperRunning && toggleItem.state == .off
                && detailsItem.isHidden && header.title == "\(titlePrefix) — Paused"
                && events.isEmpty)

        // (b) toggleEnabled() when trusted with startRemapper() failure routes into showLastError().
        startError = NoCapsError("Turn Caps Lock off before enabling NoCaps.")
        events.removeAll()
        trigger(toggleItem)
        check(
            !delegate.appLifecycle.enabled && !remapperRunning && toggleItem.state == .off
                && !detailsItem.isHidden && header.title == "\(titlePrefix) — Paused (needs attention)"
                && events == ["activate", "error:Turn Caps Lock off before enabling NoCaps."])

        // (c) Show Error… re-presents the stored error; re-enabling cleanly clears it and hides Show Error….
        events.removeAll()
        trigger(detailsItem)
        check(events == ["activate", "error:Turn Caps Lock off before enabling NoCaps."])

        startError = nil
        events.removeAll()
        trigger(toggleItem)
        check(
            delegate.appLifecycle.enabled && remapperRunning && toggleItem.state == .on
                && detailsItem.isHidden && header.title == "\(titlePrefix) — Active"
                && events.isEmpty)
        trigger(detailsItem)
        check(events.isEmpty)

        // (d) toggleEnabled() when untrusted (.accessibility) checks access once (checkPermission: false) and opens Settings.
        trigger(toggleItem)
        check(!delegate.appLifecycle.enabled)
        accessStatus = .denied
        requestResult = .denied
        model = .accessibility
        delegate.testHooks?.permissionModel = model
        events.removeAll()
        openedURLs.removeAll()
        let checksBeforeUntrustedToggle = checkAccessCount
        trigger(toggleItem)
        check(
            checkAccessCount == checksBeforeUntrustedToggle + 1
                && delegate.appLifecycle.enabled && !delegate.appLifecycle.trusted
                && !permissionsItem.isHidden
                && events == ["activate", "requestAccess", "openSettings"]
                && openedURLs == [KeyboardAccess.settingsURLString(for: .accessibility)])

        // (e) toggleEnabled() when untrusted on 27.3+ (.limitedToSelectedApps) shows guidance and surfaces activation errors.
        trigger(toggleItem)
        check(!delegate.appLifecycle.enabled)
        accessStatus = .limitedToSelectedApps
        requestResult = .granted
        model = .systemProtectionOverride
        delegate.testHooks?.permissionModel = model
        guidanceConfirmed = true
        startError = NoCapsError("Turn Caps Lock off before enabling NoCaps.")
        events.removeAll()
        openedURLs.removeAll()
        let checksBefore273Toggle = checkAccessCount
        trigger(toggleItem)
        check(
            checkAccessCount == checksBefore273Toggle + 1
                && delegate.appLifecycle.trusted && !delegate.appLifecycle.enabled
                && permissionsItem.isHidden && !detailsItem.isHidden
                && events == [
                    "activate", "guidance:Full Keyboard Access Required",
                    "activate", "requestAccess",
                    "activate", "error:Turn Caps Lock off before enabling NoCaps.",
                ]
                && openedURLs.isEmpty)
        startError = nil
        trigger(toggleItem)
        check(delegate.appLifecycle.enabled && remapperRunning)

        // (f) openPermissions() re-checks permission (checkPermission: true): untrusted prompts + opens Settings;
        // pre-granted activates silently (or shows activation error without opening Settings).
        accessStatus = .denied
        requestResult = .denied
        delegate.appLifecycle.refresh(checkPermission: true)
        check(!delegate.appLifecycle.trusted && !permissionsItem.isHidden)
        events.removeAll()
        openedURLs.removeAll()
        let checksBeforeOpenDenied = checkAccessCount
        trigger(permissionsItem)
        check(
            checkAccessCount == checksBeforeOpenDenied + 1
                && !delegate.appLifecycle.trusted
                && events == [
                    "activate", "guidance:Allow Keyboard Access in System Settings",
                    "activate", "requestAccess", "openSettings",
                ]
                && openedURLs == [KeyboardAccess.settingsURLString(for: .systemProtectionOverride)])

        accessStatus = .granted
        events.removeAll()
        openedURLs.removeAll()
        let checksBeforeOpenGranted = checkAccessCount
        trigger(permissionsItem)
        check(
            checkAccessCount == checksBeforeOpenGranted + 1
                && delegate.appLifecycle.trusted && remapperRunning && permissionsItem.isHidden
                && events.isEmpty && openedURLs.isEmpty)

        // Pre-granted with activation failure surfaces error via showActivationError: true.
        accessStatus = .denied
        delegate.appLifecycle.refresh(checkPermission: true)
        accessStatus = .granted
        startError = NoCapsError("Caps Lock ON")
        events.removeAll()
        openedURLs.removeAll()
        trigger(permissionsItem)
        check(
            delegate.appLifecycle.trusted && !delegate.appLifecycle.enabled
                && events == ["activate", "error:Caps Lock ON"]
                && openedURLs.isEmpty)
        startError = nil

        // (g) Modal re-entrancy guards on toggleEnabled(), openPermissions(), and showLastError() focus without mutating state.
        let enabledSnapshot = delegate.appLifecycle.enabled
        let checksBeforeModal = checkAccessCount
        events.removeAll()
        openedURLs.removeAll()
        delegate.appLifecycle.performModalAlert(fallback: ()) {
            trigger(toggleItem)
            trigger(permissionsItem)
            trigger(detailsItem)
        }
        check(
            delegate.appLifecycle.enabled == enabledSnapshot
                && checkAccessCount == checksBeforeModal
                && events == ["focusModal", "focusModal", "focusModal"]
                && openedURLs.isEmpty)
        delegate.cancelSafetyTimer()
    }

    // 8. AppDelegate.applicationShouldTerminate(_:): terminatingBySignal short-circuit and Apple Event quit-reason bridging.
    do {
        var sessionActive = true
        var remapperRunning = false
        var stopError: Error?
        var stopCalls = 0
        var appleEventCalls = 0
        var currentEvent: NSAppleEventDescriptor?
        var quitModalReturns = false
        var quitMessages: [String] = []
        var events: [String] = []

        let delegate = AppDelegate()
        check(delegate.responds(to: #selector(NSApplicationDelegate.applicationShouldTerminate(_:))))
        delegate.testHooks = AppDelegate.TestHooks(
            sessionIsActive: { sessionActive },
            isRemapperRunning: { remapperRunning },
            hasRemapperEventTap: { remapperRunning },
            isRemapperIdle: { false },
            isRemapperKeyPressed: { false },
            hasModalWindow: { false },
            isConsoleSession: { true },
            isScreenLocked: { false },
            isSecureInputEnabled: { false },
            checkAccessStatus: { .granted },
            hasAllApplicationsTrust: { true },
            startRemapper: {
                remapperRunning = true
                return 1
            },
            stopRemapper: {
                stopCalls += 1
                remapperRunning = false
                if let stopError { throw stopError }
                return sessionActive
            },
            updateSession: { sessionActive = $0 },
            activateApp: { events.append("activate") },
            focusModalWindow: { events.append("focusModal") },
            presentQuitRestoreFailureModal: { message in
                events.append("quitModal")
                quitMessages.append(message)
                return quitModalReturns
            },
            currentAppleEvent: {
                appleEventCalls += 1
                return currentEvent
            }
        )

        check(!delegate.appLifecycle.launch(preflightedStatus: { .granted }))
        check(remapperRunning && delegate.currentSafetyTimer != nil)

        // (a) terminatingBySignal == true immediately returns .terminateNow without calling stopRemapper, AppleEventManager, or modals.
        stopError = NoCapsError("Must not be invoked during signal exit")
        stopCalls = 0
        appleEventCalls = 0
        currentEvent = nil
        quitModalReturns = false
        events.removeAll()
        delegate.testTerminatingBySignal = true
        check(delegate.applicationShouldTerminate(app) == .terminateNow)
        check(stopCalls == 0 && appleEventCalls == 0 && events.isEmpty && remapperRunning)
        delegate.testTerminatingBySignal = false

        // (b) Clean manual quit (nil Apple Event) stops remapper, cancels safety timer, skips modal, returns .terminateNow.
        stopError = nil
        stopCalls = 0
        appleEventCalls = 0
        events.removeAll()
        check(delegate.applicationShouldTerminate(app) == .terminateNow)
        check(
            stopCalls == 1 && appleEventCalls == 1 && !remapperRunning
                && !delegate.appLifecycle.cleanupPending && delegate.currentSafetyTimer == nil
                && events.isEmpty)

        // (c) Manual quit (nil and non-shutdown Apple Event) with restore failure + "Keep Running" returns .terminateCancel and arms cleanupRetry.
        check(!delegate.appLifecycle.launch(preflightedStatus: { .granted }))
        stopError = NoCapsError("HID restore blocked")
        quitModalReturns = false
        for nonShutdownEvent in [
            nil,
            makeQuitEvent(),
            makeQuitEvent(attribute: NSAppleEventDescriptor(typeCode: kAEQuitApplication)),
        ] {
            currentEvent = nonShutdownEvent
            events.removeAll()
            quitMessages.removeAll()
            let reply = delegate.applicationShouldTerminate(app)
            check(
                reply == .terminateCancel
                    && events == ["activate", "quitModal"]
                    && quitMessages.count == 1
                    && quitMessages[0].contains("Caps Lock could not be restored.")
                    && quitMessages[0].contains("HID restore blocked")
                    && delegate.appLifecycle.cleanupPending
                    && delegate.appLifecycle.safetyMode == .cleanupRetry(step: 0)
                    && delegate.currentSafetyTimer != nil)
        }

        // (d) Manual quit with restore failure + "Quit Anyway" cancels safety timer and returns .terminateNow.
        currentEvent = nil
        quitModalReturns = true
        events.removeAll()
        check(delegate.applicationShouldTerminate(app) == .terminateNow)
        check(
            events == ["activate", "quitModal"]
                && delegate.appLifecycle.cleanupPending
                && delegate.appLifecycle.safetyMode == .off
                && delegate.currentSafetyTimer == nil)

        // (e) Manual quit with restore failure while a modal alert is already open focuses existing modal and returns .terminateCancel.
        stopError = nil
        check(!delegate.appLifecycle.toggleEnabled())
        check(remapperRunning && delegate.currentSafetyTimer != nil)
        stopError = NoCapsError("HID restore blocked")
        currentEvent = nil
        quitModalReturns = true
        events.removeAll()
        delegate.appLifecycle.performModalAlert(fallback: ()) {
            check(delegate.applicationShouldTerminate(app) == .terminateCancel)
        }
        check(events == ["focusModal"] && delegate.appLifecycle.cleanupPending)

        // (f) System session-end Apple Events (logout/restart/shutdown, attribute & param) NEVER show modals or block on restore failure.
        let shutdownEvents: [NSAppleEventDescriptor] = [
            makeQuitEvent(attribute: NSAppleEventDescriptor(typeCode: kAELogOut)),
            makeQuitEvent(attribute: NSAppleEventDescriptor(enumCode: kAEReallyLogOut)),
            makeQuitEvent(param: NSAppleEventDescriptor(typeCode: kAERestart)),
            makeQuitEvent(param: NSAppleEventDescriptor(enumCode: kAEShutDown)),
        ]
        quitModalReturns = false
        for (index, shutdownEvent) in shutdownEvents.enumerated() {
            stopError = nil
            check(!delegate.appLifecycle.toggleEnabled())
            check(remapperRunning && delegate.currentSafetyTimer != nil)
            stopError = NoCapsError("System shutdown restore failure")
            currentEvent = shutdownEvent
            events.removeAll()
            if index == 0 {
                delegate.appLifecycle.performModalAlert(fallback: ()) {
                    check(delegate.applicationShouldTerminate(app) == .terminateNow)
                }
            } else {
                check(delegate.applicationShouldTerminate(app) == .terminateNow)
            }
            check(
                events.isEmpty && !remapperRunning && delegate.appLifecycle.cleanupPending
                    && delegate.appLifecycle.safetyMode == .off && delegate.currentSafetyTimer == nil)
        }

        // (g) System session-end Apple Event with clean restore stops remapper and returns .terminateNow cleanly.
        stopError = nil
        check(!delegate.appLifecycle.toggleEnabled())
        check(remapperRunning && delegate.currentSafetyTimer != nil)
        currentEvent = makeQuitEvent(attribute: NSAppleEventDescriptor(typeCode: kAEShutDown))
        events.removeAll()
        check(delegate.applicationShouldTerminate(app) == .terminateNow)
        check(
            events.isEmpty && !remapperRunning && !delegate.appLifecycle.cleanupPending
                && delegate.appLifecycle.safetyMode == .off && delegate.currentSafetyTimer == nil)
    }

    // 9. Duplicate-launch distributed reopen notification wiring and deinit observer cleanup.
    do {
        check(AppDelegate.reopenNotification.rawValue == "app.nocaps.NoCaps.reopen")
        let uniqueName = Notification.Name("app.nocaps.NoCaps.reopen.test.\(UUID().uuidString)")
        let button = TrackingStatusButton()
        var focusModalCalls = 0
        var hasExternalModal = false
        var consoleSession = true
        var screenLocked = false

        func waitFor(_ predicate: () -> Bool) {
            let deadline = Date(timeIntervalSinceNow: 1.0)
            while !predicate(), Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
            }
        }

        do {
            let delegate = AppDelegate()
            delegate.testStatusButton = button
            delegate.testHooks = AppDelegate.TestHooks(
                hasModalWindow: { hasExternalModal },
                isConsoleSession: { consoleSession },
                isScreenLocked: { screenLocked },
                focusModalWindow: { focusModalCalls += 1 }
            )
            delegate.testRegisterReopenObserver(name: uniqueName)

            // Contention callback posting the distributed reopen notification opens the running menu.
            guard let lockFD = acquireInstanceLock(in: directory.path, onContention: { failCheck("Unexpected lock") })
            else { failCheck("Expected lock acquisition") }
            defer { _ = close(lockFD) }
            check(
                acquireInstanceLock(
                    in: directory.path, onContention: { postReopenNotification(name: uniqueName.rawValue) }) == nil)
            waitFor { button.performClickCount == 1 }
            check(button.performClickCount == 1 && focusModalCalls == 0)

            // When a modal window is already open, distributed reopen focuses the modal instead of clicking the menu.
            hasExternalModal = true
            postReopenNotification(name: uniqueName.rawValue)
            waitFor { focusModalCalls == 1 }
            check(button.performClickCount == 1 && focusModalCalls == 1)
            hasExternalModal = false

            // Distributed reopen while locked or off-console is ignored without clicking the status button.
            screenLocked = true
            postReopenNotification(name: uniqueName.rawValue)
            let lockedDrain = Date(timeIntervalSinceNow: 0.05)
            while Date() < lockedDrain {
                RunLoop.main.run(mode: .default, before: lockedDrain)
            }
            check(button.performClickCount == 1 && focusModalCalls == 1)

            screenLocked = false
            consoleSession = false
            postReopenNotification(name: uniqueName.rawValue)
            let offConsoleDrain = Date(timeIntervalSinceNow: 0.05)
            while Date() < offConsoleDrain {
                RunLoop.main.run(mode: .default, before: offConsoleDrain)
            }
            check(button.performClickCount == 1 && focusModalCalls == 1)

            // Once unlocked on console again, distributed reopen opens the menu normally.
            consoleSession = true
            postReopenNotification(name: uniqueName.rawValue)
            waitFor { button.performClickCount == 2 }
            check(button.performClickCount == 2 && focusModalCalls == 1)
        }

        // After AppDelegate.deinit unregisters its distributed observer, posting again must be a clean no-op.
        postReopenNotification(name: uniqueName.rawValue)
        let drainDeadline = Date(timeIntervalSinceNow: 0.05)
        while Date() < drainDeadline {
            RunLoop.main.run(mode: .default, before: drainDeadline)
        }
        check(button.performClickCount == 2 && focusModalCalls == 1)
    }

    // 10. AppDelegate.toggleLaunchAtLogin(): all SMAppService branches, error handling, modal guard, and menu refresh.
    do {
        var loginStatus: SMAppService.Status = .notRegistered
        var registerStatusAfter: SMAppService.Status = .enabled
        var registerError: Error?
        var unregisterError: Error?
        var hasExternalModal = false
        var events: [String] = []

        let delegate = AppDelegate()
        delegate.testHooks = AppDelegate.TestHooks(
            sessionIsActive: { true },
            isRemapperRunning: { true },
            hasRemapperEventTap: { true },
            isRemapperIdle: { false },
            isRemapperKeyPressed: { false },
            hasModalWindow: { hasExternalModal },
            isConsoleSession: { true },
            isScreenLocked: { false },
            isSecureInputEnabled: { false },
            checkAccessStatus: { .granted },
            hasAllApplicationsTrust: { true },
            startRemapper: { 1 },
            stopRemapper: { true },
            updateSession: { _ in },
            activateApp: { events.append("activate") },
            focusModalWindow: { events.append("focusModal") },
            presentErrorModal: { message in events.append("error:\(message)") },
            loginItemStatus: { loginStatus },
            registerLoginItem: {
                events.append("register")
                loginStatus = registerStatusAfter
                if let registerError { throw registerError }
            },
            unregisterLoginItem: {
                events.append("unregister")
                if let unregisterError { throw unregisterError }
                loginStatus = .notRegistered
            },
            openLoginItemsSettings: { events.append("openLoginSettings") }
        )

        let menu = NSMenu()
        delegate.menuNeedsUpdate(menu)
        let loginItem = menu.items[3]
        check(loginItem.title == "Launch at Login" && loginItem.state == .off)

        func triggerLoginItem() {
            guard let action = loginItem.action else { failCheck("Expected Launch at Login action") }
            check(app.sendAction(action, to: loginItem.target, from: loginItem))
        }

        // (a) .notRegistered -> register() -> .enabled updates state to .on without opening Settings or erroring.
        events.removeAll()
        registerStatusAfter = .enabled
        registerError = nil
        triggerLoginItem()
        check(
            events == ["register"] && loginStatus == .enabled
                && loginItem.state == .on && loginItem.title == "Launch at Login")

        // (b) .enabled -> unregister() -> .notRegistered updates state to .off cleanly.
        events.removeAll()
        unregisterError = nil
        triggerLoginItem()
        check(
            events == ["unregister"] && loginStatus == .notRegistered
                && loginItem.state == .off && loginItem.title == "Launch at Login")

        // (c) .notRegistered -> register() -> .requiresApproval opens Login Items settings and updates title.
        events.removeAll()
        registerStatusAfter = .requiresApproval
        registerError = nil
        triggerLoginItem()
        check(
            events == ["register", "openLoginSettings"] && loginStatus == .requiresApproval
                && loginItem.state == .off && loginItem.title == "Launch at Login — Allow in Settings…")

        // (d) .requiresApproval directly opens Login Items settings without registering or unregistering.
        events.removeAll()
        triggerLoginItem()
        check(
            events == ["openLoginSettings"] && loginStatus == .requiresApproval
                && loginItem.state == .off && loginItem.title == "Launch at Login — Allow in Settings…")

        // (e) catch when register() throws while status becomes .requiresApproval opens Settings with zero error modal.
        loginStatus = .notFound
        registerStatusAfter = .requiresApproval
        registerError = NoCapsError("Operation not permitted")
        events.removeAll()
        triggerLoginItem()
        check(
            events == ["register", "openLoginSettings"] && loginStatus == .requiresApproval
                && loginItem.state == .off && loginItem.title == "Launch at Login — Allow in Settings…")

        // (f) catch on genuine register() failure surfaces error alert and refreshes menu state.
        loginStatus = .notRegistered
        registerStatusAfter = .notRegistered
        registerError = NoCapsError("Service management unavailable.")
        events.removeAll()
        triggerLoginItem()
        check(
            events == [
                "register", "activate", "error:Could not change Launch at Login. Service management unavailable.",
            ]
                && loginItem.state == .off && loginItem.title == "Launch at Login")
        registerError = nil

        // (g) catch on genuine unregister() failure surfaces error alert and preserves .enabled state.
        loginStatus = .enabled
        unregisterError = NoCapsError("Unregister denied.")
        delegate.menuNeedsUpdate(menu)
        check(loginItem.state == .on)
        events.removeAll()
        triggerLoginItem()
        check(
            events == ["unregister", "activate", "error:Could not change Launch at Login. Unregister denied."]
                && loginItem.state == .on && loginItem.title == "Launch at Login")
        unregisterError = nil

        // (h) Modal-open guards (both performModalAlert and external modalWindow) focus existing modal without mutating login item.
        events.removeAll()
        delegate.appLifecycle.performModalAlert(fallback: ()) {
            triggerLoginItem()
        }
        check(events == ["focusModal"] && loginStatus == .enabled)

        events.removeAll()
        hasExternalModal = true
        triggerLoginItem()
        check(events == ["focusModal"] && loginStatus == .enabled)
        hasExternalModal = false
        delegate.cancelSafetyTimer()
    }

    // 11. AppDelegate.handleTerminationSignal() & SIGHUP: idempotency, preflight join, exit(0) vs menu cancel + terminate, live SIGHUP.
    do {
        check(AppDelegate.terminationSignals == [SIGTERM, SIGINT, SIGHUP])

        func spawnDelayedPreflightThread(flag: UnsafeMutablePointer<Int32>) -> pthread_t {
            var thread: pthread_t?
            check(
                pthread_create(
                    &thread, nil,
                    { raw in
                        usleep(10_000)
                        raw.assumingMemoryBound(to: Int32.self).pointee = 1
                        return UnsafeMutableRawPointer(bitPattern: KeyboardAccess.AccessStatus.granted.rawValue + 1)
                    }, flag) == 0)
            guard let thread else { failCheck("Expected preflight thread") }
            return thread
        }

        // (a) Running normally: stops remapper, joins preflight thread, cancels menu tracking, terminates, and ignores duplicate signals.
        do {
            var sessionActive = true
            var remapperRunning = false
            var events: [String] = []
            let preflightDone = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
            preflightDone.initialize(to: 0)
            defer { preflightDone.deallocate() }

            let delegate = AppDelegate()
            let trackingMenu = TrackingMenu()
            trackingMenu.onCancelTracking = {
                check(preflightDone.pointee == 1 && !delegate.hasPreflightThread)
                events.append("cancelMenu")
            }
            delegate.testStatusMenu = trackingMenu
            delegate.testHooks = AppDelegate.TestHooks(
                sessionIsActive: { sessionActive },
                isRemapperRunning: { remapperRunning },
                hasRemapperEventTap: { remapperRunning },
                isRemapperIdle: { false },
                isRemapperKeyPressed: { false },
                hasModalWindow: { false },
                isConsoleSession: { true },
                isScreenLocked: { false },
                isSecureInputEnabled: { false },
                checkAccessStatus: { .granted },
                hasAllApplicationsTrust: { true },
                startRemapper: {
                    remapperRunning = true
                    return 1
                },
                stopRemapper: {
                    events.append("stopRemapper")
                    remapperRunning = false
                    return sessionActive
                },
                updateSession: { sessionActive = $0 },
                isAppRunning: { true },
                exitProcess: { code in events.append("exit:\(code)") },
                terminateApplication: {
                    check(preflightDone.pointee == 1 && !delegate.hasPreflightThread)
                    events.append("terminate")
                }
            )
            check(!delegate.appLifecycle.launch(preflightedStatus: { .granted }))
            check(remapperRunning && delegate.currentSafetyTimer != nil)
            events.removeAll()

            delegate.testSetPreflightThread(spawnDelayedPreflightThread(flag: preflightDone))
            check(delegate.hasPreflightThread)
            delegate.testHandleTerminationSignal()
            check(
                delegate.testTerminatingBySignal && !remapperRunning && delegate.currentSafetyTimer == nil
                    && !delegate.hasPreflightThread && preflightDone.pointee == 1
                    && trackingMenu.cancelTrackingCount == 1
                    && events == ["stopRemapper", "cancelMenu", "terminate"])

            // Duplicate signal is completely idempotent, and applicationShouldTerminate short-circuits immediately.
            delegate.testHandleTerminationSignal()
            check(delegate.applicationShouldTerminate(app) == .terminateNow)
            check(trackingMenu.cancelTrackingCount == 1 && events == ["stopRemapper", "cancelMenu", "terminate"])
        }

        // (b) Modal alert open (via performModalAlert or external modalWindow): calls exit(0) after preflight join, skips menu cancel & terminate.
        for useExternalModal in [false, true] {
            var sessionActive = true
            var remapperRunning = false
            var events: [String] = []
            let preflightDone = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
            preflightDone.initialize(to: 0)
            defer { preflightDone.deallocate() }

            let delegate = AppDelegate()
            let trackingMenu = TrackingMenu()
            trackingMenu.onCancelTracking = { events.append("cancelMenu") }
            delegate.testStatusMenu = trackingMenu
            delegate.testHooks = AppDelegate.TestHooks(
                sessionIsActive: { sessionActive },
                isRemapperRunning: { remapperRunning },
                hasRemapperEventTap: { remapperRunning },
                isRemapperIdle: { false },
                isRemapperKeyPressed: { false },
                hasModalWindow: { useExternalModal },
                isConsoleSession: { true },
                isScreenLocked: { false },
                isSecureInputEnabled: { false },
                checkAccessStatus: { .granted },
                hasAllApplicationsTrust: { true },
                startRemapper: {
                    remapperRunning = true
                    return 1
                },
                stopRemapper: {
                    events.append("stopRemapper")
                    remapperRunning = false
                    return sessionActive
                },
                updateSession: { sessionActive = $0 },
                isAppRunning: { true },
                exitProcess: { code in
                    check(preflightDone.pointee == 1 && !delegate.hasPreflightThread)
                    events.append("exit:\(code)")
                },
                terminateApplication: { events.append("terminate") }
            )
            check(!delegate.appLifecycle.launch(preflightedStatus: { .granted }))
            events.removeAll()
            delegate.testSetPreflightThread(spawnDelayedPreflightThread(flag: preflightDone))
            if useExternalModal {
                delegate.testHandleTerminationSignal()
            } else {
                delegate.appLifecycle.performModalAlert(fallback: ()) {
                    delegate.testHandleTerminationSignal()
                }
            }
            check(
                delegate.testTerminatingBySignal && !remapperRunning && !delegate.hasPreflightThread
                    && preflightDone.pointee == 1 && trackingMenu.cancelTrackingCount == 0
                    && events == ["stopRemapper", "exit:0"])
        }

        // (c) !isAppRunning (e.g. signal arrives before NSApp.run()): calls exit(0) even when stopRemapper throws, with no modal.
        do {
            var sessionActive = true
            var events: [String] = []
            let preflightDone = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
            preflightDone.initialize(to: 0)
            defer { preflightDone.deallocate() }

            let delegate = AppDelegate()
            let trackingMenu = TrackingMenu()
            trackingMenu.onCancelTracking = { events.append("cancelMenu") }
            delegate.testStatusMenu = trackingMenu
            delegate.testHooks = AppDelegate.TestHooks(
                sessionIsActive: { sessionActive },
                isRemapperRunning: { true },
                hasRemapperEventTap: { true },
                isRemapperIdle: { false },
                isRemapperKeyPressed: { false },
                hasModalWindow: { false },
                isConsoleSession: { true },
                isScreenLocked: { false },
                isSecureInputEnabled: { false },
                checkAccessStatus: { .granted },
                hasAllApplicationsTrust: { true },
                startRemapper: { 1 },
                stopRemapper: {
                    events.append("stopRemapper")
                    throw NoCapsError("Transient HID failure")
                },
                updateSession: { sessionActive = $0 },
                presentErrorModal: { _ in events.append("errorModal") },
                isAppRunning: { false },
                exitProcess: { code in
                    check(preflightDone.pointee == 1 && !delegate.hasPreflightThread)
                    events.append("exit:\(code)")
                },
                terminateApplication: { events.append("terminate") }
            )
            delegate.testSetPreflightThread(spawnDelayedPreflightThread(flag: preflightDone))
            delegate.testHandleTerminationSignal()
            check(
                delegate.testTerminatingBySignal && delegate.appLifecycle.cleanupPending
                    && delegate.currentSafetyTimer == nil && !delegate.hasPreflightThread
                    && trackingMenu.cancelTrackingCount == 0
                    && events == ["stopRemapper", "exit:0"])
        }

        // (d) Live installSignalHandlers() traps SIGHUP via DispatchSourceSignal and cancels all signal sources on delivery.
        do {
            var savedActions: [Darwin.sigaction] = Array(
                repeating: .init(), count: AppDelegate.terminationSignals.count)
            for (index, sig) in AppDelegate.terminationSignals.enumerated() {
                check(sigaction(sig, nil, &savedActions[index]) == 0)
            }
            defer {
                for (index, sig) in AppDelegate.terminationSignals.enumerated() {
                    _ = sigaction(sig, &savedActions[index], nil)
                }
            }

            var sessionActive = true
            var remapperRunning = false
            var events: [String] = []
            let delegate = AppDelegate()
            let trackingMenu = TrackingMenu()
            trackingMenu.onCancelTracking = { events.append("cancelMenu") }
            delegate.testStatusMenu = trackingMenu
            delegate.testHooks = AppDelegate.TestHooks(
                sessionIsActive: { sessionActive },
                isRemapperRunning: { remapperRunning },
                hasRemapperEventTap: { remapperRunning },
                isRemapperIdle: { false },
                isRemapperKeyPressed: { false },
                hasModalWindow: { false },
                isConsoleSession: { true },
                isScreenLocked: { false },
                isSecureInputEnabled: { false },
                checkAccessStatus: { .granted },
                hasAllApplicationsTrust: { true },
                startRemapper: {
                    remapperRunning = true
                    return 1
                },
                stopRemapper: {
                    events.append("stopRemapper")
                    remapperRunning = false
                    return sessionActive
                },
                updateSession: { sessionActive = $0 },
                isAppRunning: { true },
                exitProcess: { code in events.append("exit:\(code)") },
                terminateApplication: { events.append("terminate") }
            )
            check(!delegate.appLifecycle.launch(preflightedStatus: { .granted }))
            events.removeAll()

            delegate.testInstallSignalHandlers()
            check(delegate.installedSignalSourceCount == 3)
            delegate.testInstallSignalHandlers()
            check(delegate.installedSignalSourceCount == 3)

            check(kill(getpid(), SIGHUP) == 0)
            let deadline = Date(timeIntervalSinceNow: 1.0)
            while events.count < 3, Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
            }
            check(
                delegate.testTerminatingBySignal && delegate.installedSignalSourceCount == 0
                    && !remapperRunning && trackingMenu.cancelTrackingCount == 1
                    && events == ["stopRemapper", "cancelMenu", "terminate"])
        }
    }
    print(
        "Main host: instance lock, reusable CFRunLoopTimer, status diffing, menu, actions, launch at login, reopen IPC, permission focus, signals, and termination passed"
    )
}
