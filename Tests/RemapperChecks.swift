import Carbon
import CoreGraphics
import Foundation

private struct SimulatedRestoreFailure: Error {}

private func keyboardEvent(
    _ key: Int, type: CGEventType, flags: CGEventFlags = [], at time: TimeInterval = 0, autorepeat: Bool = false
) -> CGEvent {
    let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: type == .keyDown)!
    event.type = type
    event.flags = flags
    event.timestamp = UInt64(time * 1_000_000_000)
    event.setIntegerValueField(.keyboardEventAutorepeat, value: autorepeat ? 1 : 0)
    return event
}

private func waitOnMainRunLoop(timeout: TimeInterval = 2, until condition: () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: timeout)
    while !condition(), Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
    }
}

func runKeyRemapperChecks() throws {
    // Console session check.
    let key = kCGSessionOnConsoleKey as String
    check(KeyRemapper.isConsoleSession([key: true] as CFDictionary))
    for inactive: CFDictionary? in [[key: false] as CFDictionary, nil, [:] as CFDictionary, [key: 1] as CFDictionary] {
        check(!KeyRemapper.isConsoleSession(inactive))
    }

    // Screen-lock session check (accepts CFBoolean and integer CFNumber; rejects floats, strings, nil, absent).
    let lockKey = "CGSSessionScreenIsLocked"
    check(KeyRemapper.isScreenLocked([lockKey: true] as CFDictionary))
    check(KeyRemapper.isScreenLocked([lockKey: 1] as CFDictionary))
    check(KeyRemapper.isScreenLocked([lockKey: NSNumber(value: Int32(2))] as CFDictionary))
    for unlocked: CFDictionary? in [
        [lockKey: false] as CFDictionary,
        [lockKey: 0] as CFDictionary,
        [lockKey: 1.0] as CFDictionary,
        [lockKey: "1"] as CFDictionary,
        [lockKey: NSNull()] as CFDictionary,
        [:] as CFDictionary,
        nil,
    ] {
        check(!KeyRemapper.isScreenLocked(unlocked))
    }

    // Modifier down/up detection across left/right sides.
    let modifiers: [(Int, UInt64, UInt64, CGEventFlags)] = [
        (kVK_Shift, 0x2, 0x4, .maskShift), (kVK_Control, 0x1, 0x2000, .maskControl),
        (kVK_Command, 0x8, 0x10, .maskCommand), (kVK_Option, 0x20, 0x40, .maskAlternate),
    ]
    for (code, downBit, otherBit, generic) in modifiers {
        check(
            KeyRemapper.isModifierDown(
                keyboardEvent(code, type: .flagsChanged, flags: CGEventFlags(rawValue: downBit | generic.rawValue))))
        check(
            !KeyRemapper.isModifierDown(
                keyboardEvent(code, type: .flagsChanged, flags: CGEventFlags(rawValue: otherBit | generic.rawValue))))
    }
    check(KeyRemapper.isModifierDown(keyboardEvent(kVK_Function, type: .flagsChanged, flags: .maskSecondaryFn)))
    check(!KeyRemapper.isModifierDown(keyboardEvent(kVK_ANSI_A, type: .flagsChanged, flags: .maskShift)))

    try withTestDirectory("session", checkInactiveSessionCleanup)
    try withTestDirectory("dispatch", checkEventDispatch)
    try withTestDirectory("held-mouse", checkHeldMouseTap)
    try withTestDirectory("zero-sync-ipc", checkZeroSyncTapIPCInCallbacks)
    try withTestDirectory("idle", checkIdleAndTapDisabled)
    try withTestDirectory("idle-mouse", checkIdleMouseTapAndThrottledVerify)
    try withTestDirectory("disconnect-verify", checkDisconnectedKeyboardVerify)
    try withTestDirectory("tap-recovery", checkEventTapValidationAndRecovery)
    try withTestDirectory("caps-toggle", checkActiveSessionCapsLockToggle)
    try withTestDirectory("monitor-startup", checkMonitorStartupPreservesEarlyPress)
}

private func checkInactiveSessionCleanup(in directory: URL) throws {
    let src = KeyboardMapping.sourceKey
    let dst = KeyboardMapping.destinationKey
    let caps: KeyboardMapping.Entry = [src: KeyboardMapping.capsUsage, dst: 0x7_0000_0004]
    let owned: KeyboardMapping.Entry = [src: KeyboardMapping.capsUsage, dst: KeyboardMapping.reservedUsage]
    var current = [caps]
    var reads = 0
    var failWrite = false
    var actions: [KeyAction] = []
    let kbd = KeyboardMapping.Keyboard(
        id: "shared",
        readProperty: {
            reads += 1
            return current as CFArray
        },
        writeMappings: {
            current = $0
            if failWrite { throw SimulatedRestoreFailure() }
        })
    let mapping = KeyboardMapping(journalURL: directory.appendingPathComponent("a.plist"), keyboards: { [kbd] })
    var held = KeyBehavior()
    held.press(at: 0)
    _ = held.promote()
    var delivered: [CGEvent] = []
    let remapper = KeyRemapper(
        mapping: mapping, behavior: held,
        eventCollector: {
            actions.append($0)
            delivered.append($1)
        })
    try remapper.updateSession(isActive: true)
    _ = try mapping.apply()

    // Failed restore during suspension releases Control and leaves the journal; inactive retries touch nothing.
    failWrite = true
    do {
        try remapper.updateSession(isActive: false)
        failCheck("Expected restore failure")
    } catch is SimulatedRestoreFailure {}
    check(actions == [.controlUp] && delivered.count == 1 && !remapper.sessionIsActive)
    checkControlEvents(delivered)
    let readsAfterSuspend = reads
    current = [owned]
    let stoppedWhileInactive = try remapper.stop()
    check(!stoppedWhileInactive && reads == readsAfterSuspend)
    expectMappingError { _ = try remapper.start() }

    failWrite = false
    try remapper.updateSession(isActive: true)
    let stoppedAfterActive = try remapper.stop()
    check(stoppedAfterActive && current == [caps])
}

private func checkEventDispatch(in directory: URL) throws {
    let mapping = KeyboardMapping(journalURL: directory.appendingPathComponent("m.plist"), keyboards: { [] })
    var actions: [KeyAction] = []
    var delivered: [CGEvent] = []
    var secureInput = false
    var physicalFlags: CGEventFlags = []
    var refreshes = 0
    let remapper = KeyRemapper(
        mapping: mapping,
        eventCollector: {
            actions.append($0)
            delivered.append($1)
        },
        acceptingInput: true,
        secureInputEnabled: { secureInput },
        physicalFlags: { physicalFlags })
    remapper.onInputSuspended = { _ in refreshes += 1 }
    try remapper.updateSession(isActive: true)

    func dispatch(
        _ key: Int, _ type: CGEventType, at t: TimeInterval = 0, flags: CGEventFlags = [], autorepeat: Bool = false
    ) -> CGEvent? {
        let ev = keyboardEvent(key, type: type, flags: flags, at: t, autorepeat: autorepeat)
        return remapper.handle(proxy: nil, type: type, event: ev)?.takeUnretainedValue()
    }

    // Fast chord promotes Control before the key, marks synthetic events, and clears Control on release.
    check(dispatch(kVK_F20, .keyDown, at: 1) == nil)
    let chord = dispatch(kVK_ANSI_A, .keyDown, at: 1.01, flags: .maskShift)!
    let expectedControlFlags: CGEventFlags = [.maskControl, CGEventFlags(rawValue: 1)]
    check(
        actions == [.controlDown] && delivered.count == 1
            && chord.flags == [.maskShift, .maskControl, CGEventFlags(rawValue: 1)]
            && delivered[0].flags == [.maskShift, .maskControl, CGEventFlags(rawValue: 1)])
    checkControlEvents(delivered)
    check(dispatch(kVK_F20, .keyUp, at: 1.03) == nil && actions == [.controlDown, .controlUp] && delivered.count == 2)
    check(delivered[1].flags == [])
    checkControlEvents(delivered)

    // Releasing synthetic Control preserves physically held Right Control.
    actions.removeAll()
    delivered.removeAll()
    let rightControl: CGEventFlags = [.maskControl, CGEventFlags(rawValue: 0x2000)]
    physicalFlags = rightControl
    check(dispatch(kVK_F20, .keyDown, at: 1.5) == nil)
    _ = dispatch(kVK_ANSI_C, .keyDown, at: 1.51, flags: rightControl)
    check(dispatch(kVK_F20, .keyUp, at: 1.52, flags: rightControl) == nil)
    check(actions == [.controlDown, .controlUp] && delivered.count == 2 && delivered[1].flags == rightControl)
    checkControlEvents(delivered)
    physicalFlags = []

    // Tap emits marked Escape with triggering cursor location; autorepeat does not promote.
    actions.removeAll()
    delivered.removeAll()
    let down = keyboardEvent(kVK_F20, type: .keyDown, at: 2)
    let up = keyboardEvent(kVK_F20, type: .keyUp, flags: .maskShift, at: 2.02)
    down.location = CGPoint(x: 111, y: 222)
    up.location = CGPoint(x: 111, y: 222)
    check(remapper.handle(proxy: nil, type: .keyDown, event: down) == nil)
    check(dispatch(kVK_F20, .keyDown, at: 2.01, autorepeat: true) == nil)
    check(remapper.handle(proxy: nil, type: .keyUp, event: up) == nil)
    check(
        actions == [.escape, .escape] && delivered.map(\.type) == [.keyDown, .keyUp]
            && delivered.allSatisfy {
                $0.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape)
                    && $0.getIntegerValueField(.eventSourceUserData) == KeyRemapper.marker
                    && $0.location == CGPoint(x: 111, y: 222) && $0.flags == .maskShift
            })

    // Long tap released after holdDelay before hold timer fires emits controlTap (.controlDown + .controlUp).
    actions.removeAll()
    delivered.removeAll()
    check(dispatch(kVK_F20, .keyDown, at: 2.5) == nil)
    check(dispatch(kVK_F20, .keyUp, at: 2.5 + KeyBehavior.holdDelay, flags: .maskShift) == nil)
    check(actions == [.controlDown, .controlUp] && delivered.count == 2)
    check(delivered[0].flags == expectedControlFlags.union(.maskShift) && delivered[1].flags == [])
    checkControlEvents(delivered)

    // Rollover keyUp, rollover autorepeat keyDown, modifier-up, and own synthetic events while pending do not promote;
    // non-repeat keyDown and modifier-down do.
    actions.removeAll()
    delivered.removeAll()
    check(dispatch(kVK_F20, .keyDown, at: 2.8) == nil)
    let rolloverUp = dispatch(kVK_ANSI_A, .keyUp, at: 2.81)!
    check(actions.isEmpty && rolloverUp.flags == [])
    let rolloverRepeat = dispatch(kVK_Delete, .keyDown, at: 2.812, autorepeat: true)!
    check(actions.isEmpty && rolloverRepeat.flags == [])
    let shiftUp = dispatch(kVK_Shift, .flagsChanged, at: 2.815, flags: [])!
    check(actions.isEmpty && shiftUp.flags == [])
    let selfEscape = keyboardEvent(kVK_Escape, type: .keyDown, at: 2.82)
    selfEscape.setIntegerValueField(.eventSourceUserData, value: KeyRemapper.marker)
    check(remapper.handle(proxy: nil, type: .keyDown, event: selfEscape)?.takeUnretainedValue() === selfEscape)
    check(actions.isEmpty)
    let selfCtrl = keyboardEvent(kVK_Control, type: .flagsChanged, flags: expectedControlFlags, at: 2.825)
    selfCtrl.setIntegerValueField(.eventSourceUserData, value: KeyRemapper.marker)
    check(remapper.handle(proxy: nil, type: .flagsChanged, event: selfCtrl)?.takeUnretainedValue() === selfCtrl)
    check(actions.isEmpty)
    let shiftDownFlags: CGEventFlags = [.maskShift, CGEventFlags(rawValue: 0x2)]
    let shiftDown = dispatch(kVK_Shift, .flagsChanged, at: 2.83, flags: shiftDownFlags)!
    check(
        actions == [.controlDown] && delivered.count == 1
            && shiftDown.flags == shiftDownFlags.union(expectedControlFlags))
    checkControlEvents(delivered)
    // Autorepeat keyDown while already holding Control still receives Control flags.
    let heldRepeat = dispatch(kVK_ANSI_N, .keyDown, at: 2.84, autorepeat: true)!
    check(heldRepeat.flags == expectedControlFlags)
    check(dispatch(kVK_F20, .keyUp, at: 2.85) == nil && actions == [.controlDown, .controlUp])

    // Tapping Caps Lock while a repeating key fires autorepeat still emits Escape cleanly.
    actions.removeAll()
    delivered.removeAll()
    check(dispatch(kVK_F20, .keyDown, at: 2.86, flags: .maskSecondaryFn) == nil)
    let repeatDuringTap = dispatch(kVK_ANSI_J, .keyDown, at: 2.87, autorepeat: true)!
    check(actions.isEmpty && repeatDuringTap.flags == [])
    check(dispatch(kVK_F20, .keyUp, at: 2.88, flags: [.maskSecondaryFn, .maskShift]) == nil)
    check(
        actions == [.escape, .escape] && delivered.count == 2
            && delivered.allSatisfy { $0.flags == .maskShift })

    // Physical Fn held during Caps Lock tap preserves .maskSecondaryFn on synthetic Escape.
    actions.removeAll()
    delivered.removeAll()
    physicalFlags = .maskSecondaryFn
    check(dispatch(kVK_F20, .keyDown, at: 2.885, flags: .maskSecondaryFn) == nil)
    check(dispatch(kVK_F20, .keyUp, at: 2.888, flags: .maskSecondaryFn) == nil)
    check(
        actions == [.escape, .escape] && delivered.count == 2
            && delivered.allSatisfy { $0.flags == .maskSecondaryFn })
    physicalFlags = []

    // Long tap (.controlTap) strips F20's automatic .maskSecondaryFn from synthetic .controlDown.
    actions.removeAll()
    delivered.removeAll()
    check(dispatch(kVK_F20, .keyDown, at: 2.89, flags: .maskSecondaryFn) == nil)
    check(
        dispatch(kVK_F20, .keyUp, at: 2.89 + KeyBehavior.holdDelay, flags: [.maskSecondaryFn, .maskShift]) == nil)
    check(
        actions == [.controlDown, .controlUp] && delivered.count == 2
            && delivered[0].flags == expectedControlFlags.union(.maskShift)
            && delivered[1].flags == [])
    checkControlEvents(delivered)

    // Arrow/numpad chords strip .maskSecondaryFn/.maskNumericPad/.maskHelp from synthetic .controlDown
    // while keeping them on the forwarded key event.
    actions.removeAll()
    delivered.removeAll()
    let arrowFlags: CGEventFlags = [.maskSecondaryFn, .maskNumericPad, .maskShift]
    check(dispatch(kVK_F20, .keyDown, at: 2.895, flags: .maskSecondaryFn) == nil)
    let forwardedArrow = dispatch(kVK_LeftArrow, .keyDown, at: 2.896, flags: arrowFlags)!
    check(
        actions == [.controlDown] && delivered.count == 1
            && delivered[0].flags == expectedControlFlags.union(.maskShift)
            && forwardedArrow.flags == arrowFlags.union(expectedControlFlags))
    checkControlEvents(delivered)
    check(dispatch(kVK_F20, .keyUp, at: 2.897, flags: .maskSecondaryFn) == nil)

    actions.removeAll()
    delivered.removeAll()
    let keypadFlags: CGEventFlags = [.maskNumericPad, .maskHelp]
    check(dispatch(kVK_F20, .keyDown, at: 2.898) == nil)
    let forwardedKeypad = dispatch(kVK_ANSI_Keypad5, .keyDown, at: 2.899, flags: keypadFlags)!
    check(
        actions == [.controlDown] && delivered.count == 1
            && delivered[0].flags == expectedControlFlags
            && forwardedKeypad.flags == keypadFlags.union(expectedControlFlags))
    checkControlEvents(delivered)
    check(dispatch(kVK_F20, .keyUp, at: 2.8995) == nil)

    // Physical Fn modifier press preserves .maskSecondaryFn on synthetic .controlDown.
    actions.removeAll()
    delivered.removeAll()
    physicalFlags = .maskSecondaryFn
    check(dispatch(kVK_F20, .keyDown, at: 2.8996) == nil)
    let forwardedFn = dispatch(kVK_Function, .flagsChanged, at: 2.8997, flags: .maskSecondaryFn)!
    check(
        actions == [.controlDown] && delivered.count == 1
            && delivered[0].flags == expectedControlFlags.union(.maskSecondaryFn)
            && forwardedFn.flags == expectedControlFlags.union(.maskSecondaryFn))
    checkControlEvents(delivered)
    check(dispatch(kVK_F20, .keyUp, at: 2.8998) == nil)
    physicalFlags = []

    // Overlapping dual-keyboard Caps presses stay held until the final release.
    actions.removeAll()
    delivered.removeAll()
    check(dispatch(kVK_F20, .keyDown, at: 2.9) == nil)
    check(dispatch(kVK_F20, .keyDown, at: 2.91) == nil)
    check(dispatch(kVK_F20, .keyUp, at: 2.92) == nil && actions.isEmpty && remapper.isKeyPressed)
    check(dispatch(kVK_F20, .keyUp, at: 2.93) == nil && actions == [.escape, .escape] && !remapper.isKeyPressed)

    // Hold timer promotes repeatedly across consecutive holds (reusing timer), tags holdTimeoutMarker, and carries physical flags.
    for holdIndex in 0..<2 {
        actions.removeAll()
        delivered.removeAll()
        physicalFlags = .maskShift
        check(dispatch(kVK_F20, .keyDown, at: 3.0 + Double(holdIndex)) == nil)
        waitOnMainRunLoop { actions == [.controlDown] }
        check(
            actions == [.controlDown] && delivered.count == 1
                && delivered[0].flags == expectedControlFlags.union(.maskShift))
        checkControlEvents(delivered, marker: KeyRemapper.holdTimeoutMarker)
        // Valid in-flight holdTimeoutMarker .controlDown arriving while still holding Control forwards cleanly once;
        // a duplicate after it is consumed is swallowed.
        let inFlightDown = delivered[0]
        check(
            remapper.handle(proxy: nil, type: .flagsChanged, event: inFlightDown)?.takeUnretainedValue()
                === inFlightDown)
        check(remapper.handle(proxy: nil, type: .flagsChanged, event: inFlightDown) == nil)
        physicalFlags = []
        check(
            dispatch(kVK_F20, .keyUp, at: 3.3 + Double(holdIndex)) == nil
                && actions == [.controlDown, .controlUp] && delivered.count == 2 && delivered[1].flags == [])
        checkControlEvents([delivered[1]], marker: KeyRemapper.marker)
    }

    // Tap-queue inversion regression: holdTimer posts .controlDown (holdTimeoutMarker), F20 .keyUp releases .controlUp
    // first, and the delayed holdTimeoutMarker .controlDown arrives afterwards -> must be swallowed when idle,
    // when a new pending Caps press has started, and when a new Caps press promoted via chord.
    actions.removeAll()
    delivered.removeAll()
    check(dispatch(kVK_F20, .keyDown, at: 4.0) == nil)
    waitOnMainRunLoop { actions == [.controlDown] }
    check(actions == [.controlDown] && delivered.count == 1)
    let delayedHoldDown = delivered[0]
    checkControlEvents([delayedHoldDown], marker: KeyRemapper.holdTimeoutMarker)
    check(dispatch(kVK_F20, .keyUp, at: 4.2) == nil && actions == [.controlDown, .controlUp] && !remapper.isKeyPressed)
    checkControlEvents([delivered[1]], marker: KeyRemapper.marker)
    // 1. Arriving while idle: swallowed so Control is never stuck held.
    check(remapper.handle(proxy: nil, type: .flagsChanged, event: delayedHoldDown) == nil)
    // Normal self-marked Control event while idle still forwards cleanly.
    let idleMarkedCtrl = keyboardEvent(kVK_Control, type: .flagsChanged, flags: [], at: 4.21)
    idleMarkedCtrl.setIntegerValueField(.eventSourceUserData, value: KeyRemapper.marker)
    check(
        remapper.handle(proxy: nil, type: .flagsChanged, event: idleMarkedCtrl)?.takeUnretainedValue()
            === idleMarkedCtrl)
    // 2. Arriving after a second pending Caps press starts: swallowed without promoting press #2 (tap still emits Escape).
    actions.removeAll()
    delivered.removeAll()
    check(dispatch(kVK_F20, .keyDown, at: 4.3) == nil)
    check(remapper.handle(proxy: nil, type: .flagsChanged, event: delayedHoldDown) == nil)
    check(dispatch(kVK_F20, .keyUp, at: 4.32) == nil && actions == [.escape, .escape])
    // 3. Arriving after a second Caps press promotes via chord: swallowed because no holdTimeout is in flight for press #2.
    actions.removeAll()
    delivered.removeAll()
    check(dispatch(kVK_F20, .keyDown, at: 4.4) == nil)
    _ = dispatch(kVK_ANSI_C, .keyDown, at: 4.41)
    check(actions == [.controlDown])
    check(remapper.handle(proxy: nil, type: .flagsChanged, event: delayedHoldDown) == nil)
    check(dispatch(kVK_F20, .keyUp, at: 4.42) == nil && actions == [.controlDown, .controlUp])
    // 4. Arriving while Deep Idle: swallowed without waking from idle.
    check(remapper.enterIdle() && remapper.isIdle)
    check(remapper.handle(proxy: nil, type: .flagsChanged, event: delayedHoldDown) == nil && remapper.isIdle)
    _ = dispatch(kVK_ANSI_A, .keyDown, at: 4.45)
    check(!remapper.isIdle)

    // Delayed holdTimeoutMarker .controlDown arriving after Secure Input enables is swallowed and releases Control.
    actions.removeAll()
    delivered.removeAll()
    var secureHoldRefreshes = 0
    let secureHoldRemapper = KeyRemapper(
        mapping: mapping,
        eventCollector: {
            actions.append($0)
            delivered.append($1)
        },
        acceptingInput: true,
        secureInputEnabled: { secureInput },
        physicalFlags: { physicalFlags })
    secureHoldRemapper.onInputSuspended = { _ in secureHoldRefreshes += 1 }
    try secureHoldRemapper.updateSession(isActive: true)
    check(
        secureHoldRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 4.5))
            == nil)
    waitOnMainRunLoop { actions == [.controlDown] }
    let secureHoldDown = delivered[0]
    secureInput = true
    check(secureHoldRemapper.handle(proxy: nil, type: .flagsChanged, event: secureHoldDown) == nil)
    check(actions == [.controlDown, .controlUp] && !secureHoldRemapper.isKeyPressed)
    // Stale holdTimeoutMarker arriving once stopped is also swallowed.
    check(secureHoldRemapper.handle(proxy: nil, type: .flagsChanged, event: secureHoldDown) == nil)
    waitOnMainRunLoop { secureHoldRefreshes == 1 }
    check(secureHoldRefreshes == 1)
    secureInput = false

    // Secure Input while holding Control releases synthetic Control, suspends cleanly, and forwards non-F20 event.
    actions.removeAll()
    delivered.removeAll()
    check(dispatch(kVK_F20, .keyDown, at: 5) == nil)
    _ = dispatch(kVK_ANSI_A, .keyDown, at: 5.01)
    check(actions == [.controlDown])
    secureInput = true
    let forwardedDuringSecure = dispatch(kVK_ANSI_B, .keyDown, at: 5.02)
    check(forwardedDuringSecure != nil && actions == [.controlDown, .controlUp] && !remapper.isKeyPressed)
    waitOnMainRunLoop { refreshes == 1 }
    check(refreshes == 1)

    // Secure Input enabling mid-press swallows raw kVK_F20 keyUp (held & pending) and keyDown instead of leaking F20.
    // 1. Held Control -> Secure Input -> F20 keyUp releases Control, suspends, and swallows raw F20.
    secureInput = false
    actions.removeAll()
    delivered.removeAll()
    var secureF20HeldRefreshes = 0
    let secureF20Held = KeyRemapper(
        mapping: mapping,
        eventCollector: {
            actions.append($0)
            delivered.append($1)
        },
        acceptingInput: true,
        secureInputEnabled: { secureInput },
        physicalFlags: { [] })
    secureF20Held.onInputSuspended = { _ in secureF20HeldRefreshes += 1 }
    try secureF20Held.updateSession(isActive: true)
    check(
        secureF20Held.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 5.2)) == nil)
    _ = secureF20Held.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_ANSI_A, type: .keyDown, at: 5.21))
    check(actions == [.controlDown])
    secureInput = true
    check(secureF20Held.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 5.22)) == nil)
    check(actions == [.controlDown, .controlUp] && !secureF20Held.isKeyPressed)
    checkControlEvents(delivered)
    waitOnMainRunLoop { secureF20HeldRefreshes == 1 }
    check(secureF20HeldRefreshes == 1)

    // 2. Pending press -> Secure Input -> F20 keyUp cancels without Escape/Control, suspends, and swallows raw F20.
    secureInput = false
    actions.removeAll()
    var secureF20PendingRefreshes = 0
    let secureF20Pending = KeyRemapper(
        mapping: mapping, eventCollector: { a, _ in actions.append(a) },
        acceptingInput: true, secureInputEnabled: { secureInput }, physicalFlags: { [] })
    secureF20Pending.onInputSuspended = { _ in secureF20PendingRefreshes += 1 }
    try secureF20Pending.updateSession(isActive: true)
    check(
        secureF20Pending.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 5.4))
            == nil)
    secureInput = true
    check(
        secureF20Pending.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 5.41)) == nil)
    check(actions.isEmpty && !secureF20Pending.isKeyPressed)
    waitOnMainRunLoop { secureF20PendingRefreshes == 1 }
    check(secureF20PendingRefreshes == 1)

    // 3. Idle -> Secure Input -> F20 keyDown suspends and swallows raw F20; follow-up F20 keyUp and autorepeat keyDown
    // arriving during the async inputState == .stopped teardown window are also swallowed while unrelated keys pass through.
    actions.removeAll()
    var secureF20DownRefreshes = 0
    let secureF20Down = KeyRemapper(
        mapping: mapping, eventCollector: { a, _ in actions.append(a) },
        acceptingInput: true, secureInputEnabled: { secureInput }, physicalFlags: { [] })
    secureF20Down.onInputSuspended = { _ in secureF20DownRefreshes += 1 }
    try secureF20Down.updateSession(isActive: true)
    check(
        secureF20Down.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 5.6)) == nil)
    check(
        secureF20Down.handle(
            proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 5.61, autorepeat: true))
            == nil)
    check(
        secureF20Down.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 5.62)) == nil)
    let stoppedPassA = keyboardEvent(kVK_ANSI_A, type: .keyDown, at: 5.63)
    check(
        secureF20Down.handle(proxy: nil, type: .keyDown, event: stoppedPassA)?.takeUnretainedValue() === stoppedPassA)
    let stoppedPassShift = keyboardEvent(kVK_Shift, type: .flagsChanged, flags: .maskShift, at: 5.64)
    check(
        secureF20Down.handle(proxy: nil, type: .flagsChanged, event: stoppedPassShift)?.takeUnretainedValue()
            === stoppedPassShift)
    check(actions.isEmpty && !secureF20Down.isKeyPressed)
    waitOnMainRunLoop { secureF20DownRefreshes == 1 }
    check(secureF20DownRefreshes == 1)

    // Secure Input during pending hold suspends cleanly without emitting Control.
    secureInput = false
    actions.removeAll()
    let pendingRemapper = KeyRemapper(
        mapping: mapping, eventCollector: { a, _ in actions.append(a) },
        acceptingInput: true, secureInputEnabled: { secureInput }, physicalFlags: { physicalFlags })
    var pendingRefreshes = 0
    pendingRemapper.onInputSuspended = { _ in pendingRefreshes += 1 }
    try pendingRemapper.updateSession(isActive: true)
    check(
        pendingRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 6)) == nil)
    secureInput = true
    waitOnMainRunLoop { pendingRefreshes == 1 }
    check(actions.isEmpty && pendingRefreshes == 1)
}

private func mouseEvent(
    _ type: CGEventType, button: CGMouseButton = .left, at location: CGPoint = CGPoint(x: 40, y: 80),
    flags: CGEventFlags = []
) -> CGEvent {
    let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location, mouseButton: button)!
    event.flags = flags
    return event
}

private func scrollEvent(
    flags: CGEventFlags = [], at location: CGPoint = CGPoint(x: 55, y: 75),
    scrollPhase: Int64 = 0, momentumPhase: Int64 = 0
) -> CGEvent {
    let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 12, wheel2: 0, wheel3: 0)!
    event.location = location
    event.flags = flags
    event.setIntegerValueField(.scrollWheelEventScrollPhase, value: scrollPhase)
    event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentumPhase)
    return event
}

private func checkHeldMouseTap(in directory: URL) throws {
    let expectedControlFlags: CGEventFlags = [.maskControl, CGEventFlags(rawValue: 1)]
    var current: [KeyboardMapping.Entry] = []
    var failRestore = false
    var heldTapStates: [Bool] = []
    var disabledBeforeRestore = false
    let kbd = KeyboardMapping.Keyboard(
        id: "held-mouse",
        readProperty: { current as CFArray },
        writeMappings: {
            if failRestore {
                disabledBeforeRestore = heldTapStates.last == false
                throw SimulatedRestoreFailure()
            }
            current = $0
        })
    let mapping = KeyboardMapping(journalURL: directory.appendingPathComponent("hm.plist"), keyboards: { [kbd] })
    _ = try mapping.apply()

    var actions: [KeyAction] = []
    var delivered: [CGEvent] = []
    var secureInput = false
    var suspends = 0
    let remapper = KeyRemapper(
        mapping: mapping,
        eventCollector: {
            actions.append($0)
            delivered.append($1)
        },
        acceptingInput: true,
        secureInputEnabled: { secureInput },
        physicalFlags: { [] },
        heldMouseTapEnable: { heldTapStates.append($0) })
    remapper.onInputSuspended = { _ in suspends += 1 }
    try remapper.updateSession(isActive: true)

    // Normal typing, ordinary mouse events, and stray F20 keyUp never enable heldMouseTap.
    _ = remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_ANSI_A, type: .keyDown, at: 1))
    let idleClick = mouseEvent(.leftMouseDown)
    check(
        remapper.handleHeldMouse(proxy: nil, type: .leftMouseDown, event: idleClick)?.takeUnretainedValue()
            === idleClick)
    check(idleClick.flags == [] && heldTapStates.isEmpty && actions.isEmpty)
    check(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 1.01)) == nil)
    check(heldTapStates.isEmpty)

    // Entering idle leaves heldMouseTap untouched/disabled.
    check(remapper.enterIdle() && remapper.isIdle && heldTapStates.isEmpty)
    check(
        remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_ANSI_A, type: .keyDown, at: 1.02)) != nil)
    check(!remapper.isIdle && heldTapStates.isEmpty)

    // Fast Caps Lock -> Escape tap released before runloop drains triggers ZERO heldMouseTap IPCs.
    check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 1.5)) == nil)
    check(heldTapStates.isEmpty)
    check(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 1.52)) == nil)
    check(heldTapStates.isEmpty && !remapper.isKeyPressed && actions == [.escape, .escape])
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(heldTapStates.isEmpty)
    actions.removeAll()
    delivered.removeAll()

    // Pressing F20 enables heldMouseTap off-callback; overlapping F20 press keeps it enabled until final release.
    check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 2.0)) == nil)
    check(heldTapStates.isEmpty)
    waitOnMainRunLoop { heldTapStates == [true] }
    check(heldTapStates == [true])
    check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 2.01)) == nil)
    check(heldTapStates == [true])
    check(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 2.02)) == nil)
    check(heldTapStates == [true] && remapper.isKeyPressed)
    check(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 2.03)) == nil)
    check(heldTapStates == [true] && !remapper.isKeyPressed && actions == [.escape, .escape])
    waitOnMainRunLoop { heldTapStates == [true, false] }
    check(heldTapStates == [true, false])

    // Rollover mouse drag/up while pending do not promote or add Control flags; Caps release still emits Escape.
    actions.removeAll()
    delivered.removeAll()
    heldTapStates.removeAll()
    check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 3.0)) == nil)
    waitOnMainRunLoop { heldTapStates == [true] }
    check(heldTapStates == [true])
    for (type, button): (CGEventType, CGMouseButton) in [
        (.leftMouseDragged, .left), (.leftMouseUp, .left),
        (.rightMouseDragged, .right), (.rightMouseUp, .right),
        (.otherMouseDragged, .center), (.otherMouseUp, .center),
    ] {
        let ev = mouseEvent(type, button: button)
        check(remapper.handleHeldMouse(proxy: nil, type: type, event: ev)?.takeUnretainedValue() === ev)
        check(actions.isEmpty && ev.flags == [])
    }
    check(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 3.05)) == nil)
    check(actions == [.escape, .escape] && heldTapStates == [true])
    waitOnMainRunLoop { heldTapStates == [true, false] }
    check(heldTapStates == [true, false])

    // Left/Right/Other mouseDown while pending promote immediately, OR Control onto down/drag/up, and release cleanly.
    let mouseChords: [(CGEventType, CGEventType, CGEventType, CGMouseButton)] = [
        (.leftMouseDown, .leftMouseDragged, .leftMouseUp, .left),
        (.rightMouseDown, .rightMouseDragged, .rightMouseUp, .right),
        (.otherMouseDown, .otherMouseDragged, .otherMouseUp, .center),
    ]
    for (index, chord) in mouseChords.enumerated() {
        actions.removeAll()
        delivered.removeAll()
        heldTapStates.removeAll()
        let t = 4.0 + Double(index)
        check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: t)) == nil)
        waitOnMainRunLoop { heldTapStates == [true] }
        check(heldTapStates == [true])
        let downLoc = CGPoint(x: 120 + index, y: 240 + index)
        let downEv = mouseEvent(chord.0, button: chord.3, at: downLoc, flags: [.maskShift, .maskNumericPad])
        check(remapper.handleHeldMouse(proxy: nil, type: chord.0, event: downEv)?.takeUnretainedValue() === downEv)
        check(
            actions == [.controlDown] && delivered.count == 1
                && delivered[0].flags == expectedControlFlags.union(.maskShift)
                && delivered[0].location == downLoc
                && downEv.flags == CGEventFlags([.maskShift, .maskNumericPad]).union(expectedControlFlags))
        checkControlEvents(delivered)
        let dragEv = mouseEvent(chord.1, button: chord.3, flags: .maskShift)
        check(remapper.handleHeldMouse(proxy: nil, type: chord.1, event: dragEv)?.takeUnretainedValue() === dragEv)
        check(dragEv.flags == expectedControlFlags.union(.maskShift) && actions == [.controlDown])
        let upEv = mouseEvent(chord.2, button: chord.3)
        check(remapper.handleHeldMouse(proxy: nil, type: chord.2, event: upEv)?.takeUnretainedValue() === upEv)
        check(upEv.flags == expectedControlFlags && actions == [.controlDown])
        check(
            remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: t + 0.05)) == nil)
        check(actions == [.controlDown, .controlUp] && heldTapStates == [true])
        waitOnMainRunLoop { heldTapStates == [true, false] }
        check(heldTapStates == [true, false])
    }

    // Trackpad momentum scroll (momentumPhase != 0) and ended/cancelled/mayBegin scroll phases while pending
    // must NOT promote Caps Lock to Control or inject Control flags; releasing Caps Lock still emits Escape.
    actions.removeAll()
    delivered.removeAll()
    heldTapStates.removeAll()
    check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 7.5)) == nil)
    waitOnMainRunLoop { heldTapStates == [true] }
    check(heldTapStates == [true])
    let nonPromotingScrolls: [(Int64, Int64)] = [
        (0, Int64(CGMomentumScrollPhase.begin.rawValue)),
        (0, Int64(CGMomentumScrollPhase.continuous.rawValue)),
        (0, Int64(CGMomentumScrollPhase.end.rawValue)),
        (Int64(CGScrollPhase.ended.rawValue), 0),
        (Int64(CGScrollPhase.cancelled.rawValue), 0),
        (Int64(CGScrollPhase.mayBegin.rawValue), 0),
    ]
    for (scrollPhase, momentumPhase) in nonPromotingScrolls {
        let ev = scrollEvent(scrollPhase: scrollPhase, momentumPhase: momentumPhase)
        check(remapper.handleHeldMouse(proxy: nil, type: .scrollWheel, event: ev)?.takeUnretainedValue() === ev)
        check(actions.isEmpty && ev.flags == [])
    }
    check(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 7.55)) == nil)
    check(actions == [.escape, .escape] && heldTapStates == [true])
    waitOnMainRunLoop { heldTapStates == [true, false] }
    check(heldTapStates == [true, false])

    // Discrete scroll wheel (phase 0/0) and active trackpad scroll (began/changed, momentum 0) promote immediately,
    // and once Control is held, subsequent momentum/ended/cancelled/mayBegin scroll events still receive Control.
    let promotingScrolls: [(Int64, Int64)] = [
        (0, 0),
        (Int64(CGScrollPhase.began.rawValue), 0),
        (Int64(CGScrollPhase.changed.rawValue), 0),
    ]
    for (index, phases) in promotingScrolls.enumerated() {
        actions.removeAll()
        delivered.removeAll()
        heldTapStates.removeAll()
        let t = 8.0 + Double(index) * 0.2
        check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: t)) == nil)
        waitOnMainRunLoop { heldTapStates == [true] }
        check(heldTapStates == [true])
        let scroll1 = scrollEvent(
            flags: .maskAlternate, at: CGPoint(x: 90, y: 110), scrollPhase: phases.0, momentumPhase: phases.1)
        check(
            remapper.handleHeldMouse(proxy: nil, type: .scrollWheel, event: scroll1)?.takeUnretainedValue() === scroll1)
        check(
            actions == [.controlDown] && delivered.count == 1
                && delivered[0].flags == expectedControlFlags.union(.maskAlternate)
                && delivered[0].location == CGPoint(x: 90, y: 110)
                && scroll1.flags == expectedControlFlags.union(.maskAlternate))
        checkControlEvents(delivered)
        let scroll2 = scrollEvent(scrollPhase: 0, momentumPhase: Int64(CGMomentumScrollPhase.continuous.rawValue))
        check(
            remapper.handleHeldMouse(proxy: nil, type: .scrollWheel, event: scroll2)?.takeUnretainedValue() === scroll2)
        check(scroll2.flags == expectedControlFlags && actions == [.controlDown])
        let scrollEnded = scrollEvent(scrollPhase: Int64(CGScrollPhase.ended.rawValue), momentumPhase: 0)
        check(
            remapper.handleHeldMouse(proxy: nil, type: .scrollWheel, event: scrollEnded)?.takeUnretainedValue()
                === scrollEnded)
        check(scrollEnded.flags == expectedControlFlags && actions == [.controlDown])
        check(
            remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: t + 0.05)) == nil)
        check(actions == [.controlDown, .controlUp] && heldTapStates == [true])
        waitOnMainRunLoop { heldTapStates == [true, false] }
        check(heldTapStates == [true, false])
    }

    // heldMouseTap timeout rearms off-callback while held without suspending keyboard remapping; userInput ignored.
    actions.removeAll()
    delivered.removeAll()
    heldTapStates.removeAll()
    suspends = 0
    check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 9.0)) == nil)
    waitOnMainRunLoop { heldTapStates == [true] }
    check(heldTapStates == [true])
    let timeoutEv = mouseEvent(.leftMouseDown)
    check(
        remapper.handleHeldMouse(proxy: nil, type: .tapDisabledByTimeout, event: timeoutEv)?.takeUnretainedValue()
            === timeoutEv)
    waitOnMainRunLoop { heldTapStates == [true, true] }
    check(heldTapStates == [true, true] && suspends == 0 && remapper.isKeyPressed)
    check(
        remapper.handleHeldMouse(proxy: nil, type: .tapDisabledByUserInput, event: timeoutEv)?.takeUnretainedValue()
            === timeoutEv)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(heldTapStates == [true, true] && suspends == 0)

    // Queued timeout rearm is suppressed if Caps Lock is released before the run loop block executes.
    heldTapStates.removeAll()
    check(
        remapper.handleHeldMouse(proxy: nil, type: .tapDisabledByTimeout, event: timeoutEv)?.takeUnretainedValue()
            === timeoutEv)
    check(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 9.05)) == nil)
    check(heldTapStates.isEmpty)
    waitOnMainRunLoop { heldTapStates == [false] }
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(heldTapStates == [false] && suspends == 0)

    // Hold -> release -> immediate re-press before async disable drains cancels disable cleanly;
    // if timed out before release, immediate re-press still re-enables off-callback.
    heldTapStates.removeAll()
    check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 9.2)) == nil)
    waitOnMainRunLoop { heldTapStates == [true] }
    check(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 9.21)) == nil)
    check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 9.22)) == nil)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(heldTapStates == [true] && remapper.isKeyPressed)
    // Now simulate timeout -> release -> immediate re-press before drain: must re-enable once off-callback.
    check(
        remapper.handleHeldMouse(proxy: nil, type: .tapDisabledByTimeout, event: timeoutEv)?.takeUnretainedValue()
            === timeoutEv)
    check(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 9.23)) == nil)
    check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 9.24)) == nil)
    waitOnMainRunLoop { heldTapStates == [true, true] }
    check(heldTapStates == [true, true] && remapper.isKeyPressed)
    check(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 9.25)) == nil)
    waitOnMainRunLoop { heldTapStates == [true, true, false] }
    check(heldTapStates == [true, true, false])

    // enterIdle() right after Caps release (before async disable runs) disables synchronously and suppresses duplicate.
    heldTapStates.removeAll()
    check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 9.5)) == nil)
    waitOnMainRunLoop { heldTapStates == [true] }
    check(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 9.51)) == nil)
    check(heldTapStates == [true])
    check(remapper.enterIdle() && remapper.isIdle && heldTapStates == [true, false])
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(heldTapStates == [true, false])
    _ = remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_ANSI_A, type: .keyDown, at: 9.52))
    check(!remapper.isIdle)

    // Secure Input arriving inside handleHeldMouse releases Control, suspends cleanly, and disables heldMouseTap async.
    actions.removeAll()
    delivered.removeAll()
    heldTapStates.removeAll()
    suspends = 0
    check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 10.0)) == nil)
    waitOnMainRunLoop { heldTapStates == [true] }
    let promoteClick = mouseEvent(.leftMouseDown)
    _ = remapper.handleHeldMouse(proxy: nil, type: .leftMouseDown, event: promoteClick)
    check(actions == [.controlDown] && heldTapStates == [true])
    secureInput = true
    let secureClick = mouseEvent(.leftMouseDragged)
    check(
        remapper.handleHeldMouse(proxy: nil, type: .leftMouseDragged, event: secureClick)?.takeUnretainedValue()
            === secureClick)
    check(
        secureClick.flags == [] && actions == [.controlDown, .controlUp] && !remapper.isKeyPressed
            && heldTapStates == [true])
    waitOnMainRunLoop { suspends == 1 && heldTapStates == [true, false] }
    check(suspends == 1 && heldTapStates == [true, false])
    secureInput = false
    try remapper.stop()

    // stop() while Caps Lock is held synchronously disables heldMouseTap BEFORE mapping.restore(), even if restore fails.
    current = []
    _ = try mapping.apply()
    actions.removeAll()
    delivered.removeAll()
    heldTapStates.removeAll()
    let stopRemapper = KeyRemapper(
        mapping: mapping,
        eventCollector: {
            actions.append($0)
            delivered.append($1)
        },
        acceptingInput: true,
        secureInputEnabled: { false },
        physicalFlags: { [] },
        heldMouseTapEnable: { heldTapStates.append($0) })
    try stopRemapper.updateSession(isActive: true)
    check(
        stopRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 11.0)) == nil)
    waitOnMainRunLoop { heldTapStates == [true] }
    _ = stopRemapper.handleHeldMouse(proxy: nil, type: .leftMouseDown, event: mouseEvent(.leftMouseDown))
    check(heldTapStates == [true] && actions == [.controlDown])
    failRestore = true
    do {
        _ = try stopRemapper.stop()
        failCheck("Expected restore failure")
    } catch is SimulatedRestoreFailure {}
    check(disabledBeforeRestore && heldTapStates == [true, false] && actions == [.controlDown, .controlUp])
    failRestore = false
    try stopRemapper.stop()
}

private func checkZeroSyncTapIPCInCallbacks(in directory: URL) throws {
    let expectedControlFlags: CGEventFlags = [.maskControl, CGEventFlags(rawValue: 1)]
    let src = KeyboardMapping.sourceKey
    let dst = KeyboardMapping.destinationKey
    let caps: KeyboardMapping.Entry = [src: KeyboardMapping.capsUsage, dst: 0x7_0000_0004]
    var current = [caps]
    let kbd = KeyboardMapping.Keyboard(
        id: "zero-ipc",
        readProperty: { current as CFArray },
        writeMappings: { current = $0 })
    let mapping = KeyboardMapping(journalURL: directory.appendingPathComponent("zero-ipc.plist"), keyboards: { [kbd] })

    let controller = FakeTapController()
    var inCallbackDepth = 0
    var syncCallsInCallback: [String] = []
    var totalCreateCalls = 0
    var totalSetEnabledCalls = 0
    var totalIsEnabledCalls = 0
    let baseDriver = controller.makeDriver()
    let instrumentedDriver = KeyRemapper.TapDriver(
        create: { kind in
            totalCreateCalls += 1
            if inCallbackDepth > 0 { syncCallsInCallback.append("create(\(kind))") }
            return baseDriver.create(kind)
        },
        isValid: { port in
            if inCallbackDepth > 0 { syncCallsInCallback.append("isValid") }
            return baseDriver.isValid(port)
        },
        setEnabled: { port, enabled in
            totalSetEnabledCalls += 1
            if inCallbackDepth > 0 { syncCallsInCallback.append("setEnabled(\(enabled))") }
            baseDriver.setEnabled(port, enabled)
        },
        isEnabled: { port in
            totalIsEnabledCalls += 1
            if inCallbackDepth > 0 { syncCallsInCallback.append("isEnabled") }
            return baseDriver.isEnabled(port)
        },
        invalidate: { port in
            if inCallbackDepth > 0 { syncCallsInCallback.append("invalidate") }
            baseDriver.invalidate(port)
        }
    )

    var actions: [KeyAction] = []
    var delivered: [CGEvent] = []
    var secureInput = false
    var suspends = 0
    let remapper = KeyRemapper(
        mapping: mapping,
        eventCollector: {
            actions.append($0)
            delivered.append($1)
        },
        secureInputEnabled: { secureInput },
        physicalFlags: { [] },
        tapDriver: instrumentedDriver)
    remapper.onInputSuspended = { _ in suspends += 1 }
    try remapper.updateSession(isActive: true)

    @discardableResult
    func callHandle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        inCallbackDepth += 1
        defer { inCallbackDepth -= 1 }
        return remapper.handle(proxy: nil, type: type, event: event)
    }

    @discardableResult
    func callHeldMouse(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        inCallbackDepth += 1
        defer { inCallbackDepth -= 1 }
        return remapper.handleHeldMouse(proxy: nil, type: type, event: event)
    }

    @discardableResult
    func callIdleMouse(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        inCallbackDepth += 1
        defer { inCallbackDepth -= 1 }
        return remapper.handleIdleMouse(type: type, event: event)
    }

    // 1. start() pre-creates heldMouseTap OFF-callback and leaves it disabled.
    let count = try remapper.start()
    check(count == 1 && remapper.isRunning && controller.ports(for: .heldMouse).count == 1)
    let precreatedHeldTap = controller.ports(for: .heldMouse)[0]
    check(CFMachPortIsValid(precreatedHeldTap) && !controller.isEnabled(precreatedHeldTap))
    check(syncCallsInCallback.isEmpty)

    // 2. Fast Caps Lock -> Escape tap released before runloop drain performs ZERO total Mach IPCs.
    let createsBeforeFastTap = totalCreateCalls
    let setEnabledBeforeFastTap = totalSetEnabledCalls
    let isEnabledBeforeFastTap = totalIsEnabledCalls
    check(callHandle(.keyDown, keyboardEvent(kVK_F20, type: .keyDown, at: 1.0)) == nil)
    check(callHandle(.keyUp, keyboardEvent(kVK_F20, type: .keyUp, at: 1.02)) == nil)
    check(actions == [.escape, .escape] && syncCallsInCallback.isEmpty)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(
        !controller.isEnabled(precreatedHeldTap)
            && totalCreateCalls == createsBeforeFastTap
            && totalSetEnabledCalls == setEnabledBeforeFastTap
            && totalIsEnabledCalls == isEnabledBeforeFastTap
            && syncCallsInCallback.isEmpty)

    // 3. Caps Lock press -> runloop drain enables pre-created heldMouseTap off-callback for Control+Click/Drag/Scroll.
    actions.removeAll()
    delivered.removeAll()
    check(callHandle(.keyDown, keyboardEvent(kVK_F20, type: .keyDown, at: 2.0)) == nil)
    check(!controller.isEnabled(precreatedHeldTap) && syncCallsInCallback.isEmpty)
    waitOnMainRunLoop { controller.isEnabled(precreatedHeldTap) }
    check(
        controller.ports(for: .heldMouse).count == 1 && controller.isEnabled(precreatedHeldTap)
            && syncCallsInCallback.isEmpty)
    let clickDown = mouseEvent(.leftMouseDown)
    check(callHeldMouse(.leftMouseDown, clickDown)?.takeUnretainedValue() === clickDown)
    let clickDrag = mouseEvent(.leftMouseDragged)
    check(callHeldMouse(.leftMouseDragged, clickDrag)?.takeUnretainedValue() === clickDrag)
    let scroll = scrollEvent()
    check(callHeldMouse(.scrollWheel, scroll)?.takeUnretainedValue() === scroll)
    check(
        actions == [.controlDown]
            && clickDown.flags == expectedControlFlags
            && clickDrag.flags == expectedControlFlags
            && scroll.flags == expectedControlFlags
            && syncCallsInCallback.isEmpty)

    // Preserved active hold across start() (e.g. topologyChanged == false refresh) keeps heldMouseTap enabled.
    let preservedStart = try remapper.start()
    check(preservedStart == 1 && controller.isEnabled(precreatedHeldTap))

    // 4. Caps Lock release does ZERO sync IPC inside handle(); runloop drain disables heldMouseTap off-callback.
    check(callHandle(.keyUp, keyboardEvent(kVK_F20, type: .keyUp, at: 2.1)) == nil)
    check(
        controller.isEnabled(precreatedHeldTap) && actions == [.controlDown, .controlUp]
            && syncCallsInCallback.isEmpty)
    waitOnMainRunLoop { !controller.isEnabled(precreatedHeldTap) }
    check(!controller.isEnabled(precreatedHeldTap) && syncCallsInCallback.isEmpty)

    // 5. Invalidated heldMouseTap recreates cleanly off-callback on next Caps press (zero sync IPC in handle()).
    CFMachPortInvalidate(precreatedHeldTap)
    check(callHandle(.keyDown, keyboardEvent(kVK_F20, type: .keyDown, at: 3.0)) == nil)
    check(controller.ports(for: .heldMouse).count == 1 && syncCallsInCallback.isEmpty)
    waitOnMainRunLoop { controller.ports(for: .heldMouse).count == 2 }
    let recreatedHeldTap = controller.ports(for: .heldMouse)[1]
    check(CFMachPortIsValid(recreatedHeldTap) && controller.isEnabled(recreatedHeldTap) && syncCallsInCallback.isEmpty)

    // 6. .tapDisabledByTimeout on eventTap while Caps is held (and heldMouseTap enabled): zero sync IPC, disables async.
    actions.removeAll()
    suspends = 0
    _ = callHandle(.keyDown, keyboardEvent(kVK_ANSI_C, type: .keyDown, at: 3.01))
    check(actions == [.controlDown] && syncCallsInCallback.isEmpty)
    let timeoutKeyEv = keyboardEvent(kVK_F20, type: .keyDown, at: 3.02)
    check(callHandle(.tapDisabledByTimeout, timeoutKeyEv)?.takeUnretainedValue() === timeoutKeyEv)
    check(
        actions == [.controlDown, .controlUp] && !remapper.isKeyPressed
            && controller.isEnabled(recreatedHeldTap) && syncCallsInCallback.isEmpty)
    waitOnMainRunLoop { suspends == 1 && !controller.isEnabled(recreatedHeldTap) }
    check(suspends == 1 && !controller.isEnabled(recreatedHeldTap) && syncCallsInCallback.isEmpty)

    // 7. .tapDisabledByTimeout on eventTap while Caps was JUST pressed (before enable block ran): zero total IPC.
    let restartBeforeEarlyTimeout = try remapper.start()
    check(restartBeforeEarlyTimeout == 1 && !controller.isEnabled(recreatedHeldTap))
    suspends = 0
    let setEnabledBeforeEarlyTimeout = totalSetEnabledCalls
    check(callHandle(.keyDown, keyboardEvent(kVK_F20, type: .keyDown, at: 4.0)) == nil)
    check(callHandle(.tapDisabledByTimeout, timeoutKeyEv)?.takeUnretainedValue() === timeoutKeyEv)
    check(syncCallsInCallback.isEmpty)
    waitOnMainRunLoop { suspends == 1 }
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(
        suspends == 1 && !controller.isEnabled(recreatedHeldTap)
            && totalSetEnabledCalls == setEnabledBeforeEarlyTimeout
            && syncCallsInCallback.isEmpty)

    // 8. Secure Input inside handle() while Caps is held: zero sync IPC, releases Control, disables heldMouseTap async.
    let restartBeforeSecureKey = try remapper.start()
    check(restartBeforeSecureKey == 1)
    actions.removeAll()
    suspends = 0
    check(callHandle(.keyDown, keyboardEvent(kVK_F20, type: .keyDown, at: 5.0)) == nil)
    waitOnMainRunLoop { controller.isEnabled(recreatedHeldTap) }
    _ = callHandle(.keyDown, keyboardEvent(kVK_ANSI_A, type: .keyDown, at: 5.01))
    check(actions == [.controlDown] && syncCallsInCallback.isEmpty)
    secureInput = true
    let secureKeyEv = keyboardEvent(kVK_ANSI_B, type: .keyDown, at: 5.02)
    check(callHandle(.keyDown, secureKeyEv)?.takeUnretainedValue() === secureKeyEv)
    check(
        actions == [.controlDown, .controlUp] && !remapper.isKeyPressed
            && controller.isEnabled(recreatedHeldTap) && syncCallsInCallback.isEmpty)
    waitOnMainRunLoop { suspends == 1 && !controller.isEnabled(recreatedHeldTap) }
    check(suspends == 1 && !controller.isEnabled(recreatedHeldTap) && syncCallsInCallback.isEmpty)
    secureInput = false

    // 9. Secure Input inside handleHeldMouse() while Caps is held: zero sync IPC, disables heldMouseTap async.
    let restartBeforeSecureMouse = try remapper.start()
    check(restartBeforeSecureMouse == 1)
    actions.removeAll()
    suspends = 0
    check(callHandle(.keyDown, keyboardEvent(kVK_F20, type: .keyDown, at: 6.0)) == nil)
    waitOnMainRunLoop { controller.isEnabled(recreatedHeldTap) }
    _ = callHeldMouse(.leftMouseDown, mouseEvent(.leftMouseDown))
    check(actions == [.controlDown] && syncCallsInCallback.isEmpty)
    secureInput = true
    let secureMouseEv = mouseEvent(.leftMouseDragged)
    check(callHeldMouse(.leftMouseDragged, secureMouseEv)?.takeUnretainedValue() === secureMouseEv)
    check(
        actions == [.controlDown, .controlUp] && !remapper.isKeyPressed
            && controller.isEnabled(recreatedHeldTap) && syncCallsInCallback.isEmpty)
    waitOnMainRunLoop { suspends == 1 && !controller.isEnabled(recreatedHeldTap) }
    check(suspends == 1 && !controller.isEnabled(recreatedHeldTap) && syncCallsInCallback.isEmpty)
    secureInput = false

    // 10. Deep Idle callbacks (handleIdleMouse + handle wake on F20) perform zero sync IPC inside callbacks.
    let restartBeforeIdle = try remapper.start()
    check(restartBeforeIdle == 1 && remapper.enterIdle() && remapper.isIdle)
    let idleTap = controller.ports(for: .idleMouse)[0]
    let idleClickEv = mouseEvent(.leftMouseDown)
    check(callIdleMouse(.tapDisabledByTimeout, idleClickEv)?.takeUnretainedValue() === idleClickEv)
    check(callIdleMouse(.leftMouseDown, idleClickEv)?.takeUnretainedValue() === idleClickEv)
    check(callHandle(.keyDown, keyboardEvent(kVK_F20, type: .keyDown, at: 7.0)) == nil)
    check(!remapper.isIdle && syncCallsInCallback.isEmpty)
    waitOnMainRunLoop { controller.isEnabled(recreatedHeldTap) && !controller.isEnabled(idleTap) }
    check(controller.isEnabled(recreatedHeldTap) && !controller.isEnabled(idleTap) && syncCallsInCallback.isEmpty)

    // 11. stop() off-callback while Caps is held disables synchronously and invalidates all taps cleanly.
    let stoppedHeld = try remapper.stop()
    check(stoppedHeld)
    check(!controller.isEnabled(recreatedHeldTap) && !CFMachPortIsValid(recreatedHeldTap))
    check(controller.createdByKind.values.flatMap { $0 }.allSatisfy { !CFMachPortIsValid($0) })
    check(syncCallsInCallback.isEmpty)
}

private func checkIdleAndTapDisabled(in directory: URL) throws {
    var current: [KeyboardMapping.Entry] = []
    var reads = 0
    var nowNs: UInt64 = 10_000_000_000
    let owned: KeyboardMapping.Entry = [
        KeyboardMapping.sourceKey: KeyboardMapping.capsUsage,
        KeyboardMapping.destinationKey: KeyboardMapping.reservedUsage,
    ]
    let kbd = KeyboardMapping.Keyboard(
        id: "idle",
        readProperty: {
            reads += 1
            return current as CFArray
        },
        writeMappings: { current = $0 })
    let mapping = KeyboardMapping(journalURL: directory.appendingPathComponent("i.plist"), keyboards: { [kbd] })
    _ = try mapping.apply()
    var actions: [KeyAction] = []
    var errors = 0
    var wakes = 0
    let remapper = KeyRemapper(
        mapping: mapping, eventCollector: { a, _ in actions.append(a) },
        acceptingInput: true, secureInputEnabled: { false }, uptimeNanoseconds: { nowNs })
    try remapper.updateSession(isActive: true)
    remapper.onInputSuspended = { error in if error is NoCapsError { errors += 1 } }
    remapper.onWakeFromIdle = { wakes += 1 }
    func dispatch(_ key: Int, _ type: CGEventType, autorepeat: Bool = false) -> Bool {
        remapper.handle(proxy: nil, type: type, event: keyboardEvent(key, type: type, autorepeat: autorepeat)) == nil
    }

    // Active typing and rapid Caps taps within the 10 s verify interval trigger zero IOKit reads.
    reads = 0
    check(!remapper.isIdle && !remapper.isKeyPressed && !remapper.consumeRecentInput())
    check(!dispatch(kVK_ANSI_A, .keyDown) && !dispatch(kVK_ANSI_A, .keyUp))
    check(
        reads == 0 && !remapper.isIdle && wakes == 0 && remapper.consumeRecentInput() && !remapper.consumeRecentInput())
    nowNs += KeyRemapper.activeVerifyIntervalNanoseconds - 1
    check(dispatch(kVK_F20, .keyDown) && dispatch(kVK_F20, .keyUp))
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(reads == 0 && actions == [.escape, .escape])

    // Once the 10 s interval elapses, initial F20 keyDown verifies OFF-callback (zero sync reads); autorepeat does not.
    actions.removeAll()
    nowNs += 1
    check(dispatch(kVK_F20, .keyDown) && reads == 0 && remapper.isKeyPressed)
    waitOnMainRunLoop { reads == 1 }
    check(reads == 1 && remapper.isKeyPressed)
    nowNs += KeyRemapper.activeVerifyIntervalNanoseconds + 1
    check(dispatch(kVK_F20, .keyDown, autorepeat: true) && reads == 1)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(reads == 1)
    check(!remapper.enterIdle() && !remapper.isIdle)
    check(!dispatch(kVK_ANSI_A, .keyDown) && actions == [.controlDown])
    check(dispatch(kVK_F20, .keyUp) && actions == [.controlDown, .controlUp] && !remapper.isKeyPressed)

    // Entering Deep Idle performs zero reads and arms needsMappingVerify; ordinary key wakes with zero reads.
    check(remapper.enterIdle() && remapper.isIdle && !remapper.enterIdle() && reads == 1 && wakes == 0)
    nowNs += 100_000_000
    check(!dispatch(kVK_ANSI_A, .keyDown) && reads == 1 && !remapper.isIdle && wakes == 1)
    check(remapper.consumeRecentInput())
    // First F20 keyDown after Deep Idle schedules off-callback verification even within the 10 s interval.
    actions.removeAll()
    check(dispatch(kVK_F20, .keyDown) && reads == 1)
    waitOnMainRunLoop { reads == 2 }
    check(reads == 2)
    check(dispatch(kVK_F20, .keyUp) && actions == [.escape, .escape])

    // Queued off-callback verification skips duplicate IOKit read if verifyMapping() already ran first.
    check(remapper.enterIdle() && remapper.isIdle)
    actions.removeAll()
    nowNs += 100_000_000
    check(dispatch(kVK_F20, .keyDown) && reads == 2 && !remapper.isIdle && wakes == 2)
    try remapper.verifyMapping()
    check(reads == 3)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(reads == 3)
    check(dispatch(kVK_F20, .keyUp) && actions == [.escape, .escape])

    // Hold after Deep Idle recreates the hold timer and promotes cleanly.
    check(remapper.enterIdle() && remapper.isIdle)
    actions.removeAll()
    nowNs += 100_000_000
    check(dispatch(kVK_F20, .keyDown) && reads == 3 && !remapper.isIdle && wakes == 3)
    waitOnMainRunLoop { actions == [.controlDown] && reads == 4 }
    check(actions == [.controlDown] && reads == 4)
    check(dispatch(kVK_F20, .keyUp) && actions == [.controlDown, .controlUp])

    // On-demand verifyMapping() checks immediately without waking Deep Idle and refreshes cooldown.
    check(remapper.enterIdle() && remapper.isIdle)
    nowNs += 100_000_000
    try remapper.verifyMapping()
    check(reads == 5 && remapper.isIdle && wakes == 3)
    actions.removeAll()
    nowNs += 100_000_000
    check(dispatch(kVK_F20, .keyDown) && reads == 5 && !remapper.isIdle && wakes == 4)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(reads == 5)
    check(dispatch(kVK_F20, .keyUp) && actions == [.escape, .escape])

    // Competing edits during Deep Idle are caught by verifyMapping() and off-callback on F20 keyDown.
    check(remapper.enterIdle() && remapper.isIdle)
    current = []
    expectMappingError { try remapper.verifyMapping() }
    check(reads == 6 && remapper.isIdle)
    current = [owned]
    try remapper.verifyMapping()
    check(reads == 7 && remapper.isIdle)
    check(!dispatch(kVK_ANSI_A, .keyDown) && !remapper.isIdle && wakes == 5)
    check(remapper.enterIdle() && remapper.isIdle)
    current = []
    actions.removeAll()
    nowNs += 100_000_000
    check(!dispatch(kVK_ANSI_A, .keyDown) && !remapper.isIdle && wakes == 6 && reads == 7)
    check(dispatch(kVK_F20, .keyDown) && reads == 7)
    waitOnMainRunLoop { errors == 1 }
    check(reads == 8 && errors == 1 && actions.isEmpty && !remapper.isKeyPressed && !remapper.enterIdle())
    try remapper.stop()

    // Competing edits during active typing are caught off-callback once the 10 s interval elapses.
    current = []
    _ = try mapping.apply()
    reads = 0
    errors = 0
    actions.removeAll()
    let activeRemapper = KeyRemapper(
        mapping: mapping, eventCollector: { a, _ in actions.append(a) },
        acceptingInput: true, secureInputEnabled: { false }, uptimeNanoseconds: { nowNs })
    try activeRemapper.updateSession(isActive: true)
    activeRemapper.onInputSuspended = { error in if error is NoCapsError { errors += 1 } }
    let activeA = keyboardEvent(kVK_ANSI_A, type: .keyDown)
    check(activeRemapper.handle(proxy: nil, type: .keyDown, event: activeA)?.takeUnretainedValue() === activeA)
    current = []
    nowNs += KeyRemapper.activeVerifyIntervalNanoseconds
    let conflictDown = keyboardEvent(kVK_F20, type: .keyDown)
    check(activeRemapper.handle(proxy: nil, type: .keyDown, event: conflictDown) == nil)
    check(reads == 0)
    waitOnMainRunLoop { errors == 1 }
    check(reads == 1 && errors == 1 && actions.isEmpty && !activeRemapper.isKeyPressed)
    try activeRemapper.stop()

    // start() refuses to activate when Caps Lock is already toggled on.
    let capsOnRemapper = KeyRemapper(
        mapping: mapping, physicalFlags: { .maskAlphaShift })
    try capsOnRemapper.updateSession(isActive: true)
    do {
        _ = try capsOnRemapper.start()
        failCheck("Expected Caps Lock on error")
    } catch let error as NoCapsError {
        check(error.errorDescription == "Turn Caps Lock off before enabling NoCaps.")
    }
    check(!capsOnRemapper.isRunning && !capsOnRemapper.hasEventTap)

    // Stale queued onInputSuspended callback is suppressed if stop() runs before the run loop drains.
    var staleSuspends = 0
    let staleSuspendRemapper = KeyRemapper(
        mapping: mapping, acceptingInput: true, secureInputEnabled: { false })
    try staleSuspendRemapper.updateSession(isActive: true)
    staleSuspendRemapper.onInputSuspended = { _ in staleSuspends += 1 }
    let disabledBeforeStop = keyboardEvent(kVK_F20, type: .keyDown)
    check(
        staleSuspendRemapper.handle(proxy: nil, type: .tapDisabledByTimeout, event: disabledBeforeStop)?
            .takeUnretainedValue() === disabledBeforeStop)
    try staleSuspendRemapper.stop()
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(staleSuspends == 0)

    // Both tap-disabled paths release held Control and notify once.
    for tapDisabled in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
        var held = KeyBehavior()
        held.press(at: 0)
        _ = held.promote()
        var tapRefreshes = 0
        var tapDelivered: [CGEvent] = []
        actions.removeAll()
        let tapRemapper = KeyRemapper(
            mapping: mapping, behavior: held,
            eventCollector: {
                actions.append($0)
                tapDelivered.append($1)
            })
        try tapRemapper.updateSession(isActive: true)
        tapRemapper.onInputSuspended = { error in
            check(error == nil)
            tapRefreshes += 1
        }
        let ev = keyboardEvent(kVK_F20, type: .keyDown)
        check(tapRemapper.handle(proxy: nil, type: tapDisabled, event: ev)?.takeUnretainedValue() === ev)
        check(actions == [.controlUp] && tapDelivered.count == 1)
        checkControlEvents(tapDelivered)
        waitOnMainRunLoop { tapRefreshes == 1 }
        check(tapRefreshes == 1)
    }
}

private func checkIdleMouseTapAndThrottledVerify(in directory: URL) throws {
    let owned: KeyboardMapping.Entry = [
        KeyboardMapping.sourceKey: KeyboardMapping.capsUsage,
        KeyboardMapping.destinationKey: KeyboardMapping.reservedUsage,
    ]
    var current: [KeyboardMapping.Entry] = []
    var reads = 0
    var failWrite = false
    var tapStates: [Bool] = []
    var tapDisabledBeforeRestore = false
    var nowNs: UInt64 = 100_000_000_000
    let kbd = KeyboardMapping.Keyboard(
        id: "mouse",
        readProperty: {
            reads += 1
            return current as CFArray
        },
        writeMappings: {
            if failWrite {
                tapDisabledBeforeRestore = tapStates.last == false
                throw SimulatedRestoreFailure()
            }
            current = $0
        })
    let mapping = KeyboardMapping(journalURL: directory.appendingPathComponent("im.plist"), keyboards: { [kbd] })
    _ = try mapping.apply()

    var suspends = 0
    var mouseWakes = 0
    let remapper = KeyRemapper(
        mapping: mapping, acceptingInput: true, secureInputEnabled: { false },
        uptimeNanoseconds: { nowNs }, idleMouseTapEnable: { tapStates.append($0) })
    try remapper.updateSession(isActive: true)
    remapper.onInputSuspended = { _ in suspends += 1 }
    remapper.onIdleMouseWake = { mouseWakes += 1 }

    // Throttled active mapping verification catches competing edits without F20 after 10 s.
    reads = 0
    nowNs += KeyRemapper.activeVerifyIntervalNanoseconds - 1
    check(reads == 0)
    let skippedActive = try remapper.verifyMappingIfNeeded()
    check(skippedActive && reads == 0)
    current = []
    nowNs += 1
    expectMappingError { _ = try remapper.verifyMappingIfNeeded() }
    check(reads == 1)
    current = [owned]
    let verifiedAfterFix = try remapper.verifyMappingIfNeeded()
    check(verifiedAfterFix && reads == 2)
    nowNs += 1_000_000_000
    let throttledAgain = try remapper.verifyMappingIfNeeded()
    check(throttledAgain && reads == 2)

    // Waking from Deep Idle on an ordinary key triggers verifyMappingIfNeeded() immediately even within 10 s.
    check(remapper.enterIdle() && remapper.isIdle && tapStates == [true])
    let ordinaryKey = keyboardEvent(kVK_ANSI_A, type: .keyDown)
    check(remapper.handle(proxy: nil, type: .keyDown, event: ordinaryKey)?.takeUnretainedValue() === ordinaryKey)
    check(!remapper.isIdle)
    waitOnMainRunLoop { tapStates == [true, false] }
    check(tapStates == [true, false])
    nowNs += 100_000_000
    let verifiedAfterWake = try remapper.verifyMappingIfNeeded()
    check(verifiedAfterWake && reads == 3)
    nowNs += 100_000_000
    let skippedAfterWake = try remapper.verifyMappingIfNeeded()
    check(skippedAfterWake && reads == 3)

    // .tapDisabledByTimeout rearms idleMouseTap off-callback only when idle & armed; never suspends keyboard tap.
    let mouseDown = CGEvent(
        mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left)!
    tapStates.removeAll()
    check(remapper.enterIdle() && tapStates == [true])
    check(remapper.handleIdleMouse(type: .tapDisabledByTimeout, event: mouseDown)?.takeUnretainedValue() === mouseDown)
    waitOnMainRunLoop { tapStates == [true, true] }
    check(tapStates == [true, true] && suspends == 0 && remapper.isIdle)

    // .tapDisabledByUserInput is never overridden and never suspends keyboard tap.
    tapStates.removeAll()
    check(
        remapper.handleIdleMouse(type: .tapDisabledByUserInput, event: mouseDown)?.takeUnretainedValue() === mouseDown)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(tapStates.isEmpty && suspends == 0 && remapper.isIdle)

    // Left-click disarms idleMouseTap immediately so a subsequent timeout does not rearm during probe.
    check(remapper.handleIdleMouse(type: .leftMouseDown, event: mouseDown)?.takeUnretainedValue() === mouseDown)
    check(remapper.handleIdleMouse(type: .tapDisabledByTimeout, event: mouseDown)?.takeUnretainedValue() === mouseDown)
    waitOnMainRunLoop { mouseWakes == 1 }
    check(mouseWakes == 1 && tapStates == [false] && remapper.isIdle)
    // Timeout while disarmed during idleMouseProbe does not rearm until rearmIdleMouseTap().
    check(remapper.handleIdleMouse(type: .tapDisabledByTimeout, event: mouseDown)?.takeUnretainedValue() === mouseDown)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(tapStates == [false])
    remapper.rearmIdleMouseTap()
    check(tapStates == [false, true])

    // Queued timeout rearm does not re-enable idleMouseTap if disarmed or woken before the block runs.
    tapStates.removeAll()
    check(remapper.handleIdleMouse(type: .tapDisabledByTimeout, event: mouseDown)?.takeUnretainedValue() === mouseDown)
    remapper.disableIdleMouseTap()
    check(tapStates == [false])
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(tapStates == [false])
    remapper.rearmIdleMouseTap()
    check(tapStates == [false, true])

    // Stale left-click wake block is ignored if remapper wakes and re-enters idle before the block runs.
    tapStates.removeAll()
    mouseWakes = 0
    check(remapper.handleIdleMouse(type: .leftMouseDown, event: mouseDown)?.takeUnretainedValue() === mouseDown)
    let wakeKey = keyboardEvent(kVK_ANSI_A, type: .keyDown)
    check(remapper.handle(proxy: nil, type: .keyDown, event: wakeKey)?.takeUnretainedValue() === wakeKey)
    check(!remapper.isIdle && remapper.enterIdle() && remapper.isIdle && tapStates == [true])
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(tapStates == [true] && mouseWakes == 0 && remapper.isIdle)

    // stop() synchronously disables idleMouseTap BEFORE mapping.restore(), even if restore() throws.
    tapStates.removeAll()
    failWrite = true
    do {
        _ = try remapper.stop()
        failCheck("Expected restore failure")
    } catch is SimulatedRestoreFailure {}
    check(tapDisabledBeforeRestore && tapStates == [false] && !remapper.isIdle)
    failWrite = false
    try remapper.stop()

    // suspendInput() clears idleMouseTapArmed and unconditionally disables idleMouseTap async while idle or active.
    current = []
    _ = try mapping.apply()
    for testWhileIdle in [true, false] {
        var subTapStates: [Bool] = []
        var subSuspends = 0
        let subRemapper = KeyRemapper(
            mapping: mapping, acceptingInput: true, secureInputEnabled: { false },
            uptimeNanoseconds: { nowNs }, idleMouseTapEnable: { subTapStates.append($0) })
        try subRemapper.updateSession(isActive: true)
        subRemapper.onInputSuspended = { _ in subSuspends += 1 }
        if testWhileIdle {
            check(subRemapper.enterIdle() && subTapStates == [true])
            subTapStates.removeAll()
            // Queue a timeout rearm right before suspendInput() to ensure suspendInput() suppresses it.
            check(
                subRemapper.handleIdleMouse(type: .tapDisabledByTimeout, event: mouseDown)?.takeUnretainedValue()
                    === mouseDown)
        }
        let disabledEv = keyboardEvent(kVK_F20, type: .keyDown)
        check(
            subRemapper.handle(proxy: nil, type: .tapDisabledByTimeout, event: disabledEv)?.takeUnretainedValue()
                === disabledEv)
        waitOnMainRunLoop { subSuspends == 1 && subTapStates == [false] }
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
        check(subSuspends == 1 && subTapStates == [false] && !subRemapper.isIdle)
        try subRemapper.stop()
    }
}

private func checkDisconnectedKeyboardVerify(in directory: URL) throws {
    var props: [String: CFTypeRef?] = ["builtin": [] as CFArray, "external": [] as CFArray]
    var liveIDs = ["builtin", "external"]
    var nowNs: UInt64 = 200_000_000_000
    let mapping = KeyboardMapping(journalURL: directory.appendingPathComponent("dv.plist")) {
        liveIDs.map { id in
            KeyboardMapping.Keyboard(
                id: id,
                readProperty: { props[id] ?? nil },
                writeMappings: { props[id] = $0 as CFArray })
        }
    }
    var topologyChanges: [Bool] = []
    mapping.onKeyboardsChanged = { topologyChanges.append($0) }
    let appliedTwo = try mapping.apply()
    check(appliedTwo == 2)

    var actions: [KeyAction] = []
    var errors: [Error] = []
    let remapper = KeyRemapper(
        mapping: mapping,
        eventCollector: { action, _ in actions.append(action) },
        acceptingInput: true,
        secureInputEnabled: { false },
        uptimeNanoseconds: { nowNs })
    try remapper.updateSession(isActive: true)
    remapper.onInputSuspended = { error in
        if let error { errors.append(error) }
    }

    // External keyboard disconnects right before an off-callback F20 verify: no false error, active press stays intact.
    liveIDs = ["builtin"]
    props["external"] = nil
    nowNs += KeyRemapper.activeVerifyIntervalNanoseconds
    check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 1.0)) == nil)
    waitOnMainRunLoop { topologyChanges == [false] }
    check(errors.isEmpty && topologyChanges == [false] && remapper.isKeyPressed)
    check(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 1.02)) == nil)
    check(actions == [.escape, .escape] && errors.isEmpty)

    // Still-attached built-in keyboard being cleared to nil still trips off-callback verify and suspends with error.
    props["builtin"] = nil
    nowNs += KeyRemapper.activeVerifyIntervalNanoseconds
    check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 2.0)) == nil)
    waitOnMainRunLoop { errors.count == 1 }
    check(errors.count == 1 && errors[0] is NoCapsError && !remapper.isKeyPressed)
    try remapper.stop()

    // Final remaining keyboard vanishing during verifyMapping() succeeds cleanly and requests cancelPress (true).
    liveIDs = ["builtin"]
    props = ["builtin": [] as CFArray]
    let appliedOne = try mapping.apply()
    check(appliedOne == 1)
    topologyChanges.removeAll()
    errors.removeAll()
    let singleRemapper = KeyRemapper(
        mapping: mapping, acceptingInput: true, secureInputEnabled: { false }, uptimeNanoseconds: { nowNs })
    try singleRemapper.updateSession(isActive: true)
    singleRemapper.onInputSuspended = { error in if let error { errors.append(error) } }
    liveIDs = []
    props["builtin"] = nil
    let verifiedSingle = try singleRemapper.verifyMapping()
    check(verifiedSingle)
    waitOnMainRunLoop { topologyChanges == [true] }
    check(errors.isEmpty && topologyChanges == [true])
    try singleRemapper.stop()
}

private final class FakeTapController {
    var createdByKind: [KeyRemapper.TapKind: [CFMachPort]] = [:]
    var enabledPorts: Set<ObjectIdentifier> = []
    var refuseEnablePorts: Set<ObjectIdentifier> = []
    var refuseEnableNewKinds: Set<KeyRemapper.TapKind> = []
    var failCreateKinds: Set<KeyRemapper.TapKind> = []
    var invalidatedCount = 0

    func makeDriver() -> KeyRemapper.TapDriver {
        KeyRemapper.TapDriver(
            create: { [self] kind in
                if failCreateKinds.contains(kind) { return nil }
                let port = CFMachPortCreate(kCFAllocatorDefault, { _, _, _, _ in }, nil, nil)!
                let id = ObjectIdentifier(port)
                createdByKind[kind, default: []].append(port)
                if !refuseEnableNewKinds.contains(kind) {
                    enabledPorts.insert(id)
                } else {
                    refuseEnablePorts.insert(id)
                }
                return port
            },
            isValid: { CFMachPortIsValid($0) },
            setEnabled: { [self] port, enabled in
                let id = ObjectIdentifier(port)
                guard CFMachPortIsValid(port) else {
                    enabledPorts.remove(id)
                    return
                }
                if enabled {
                    if !refuseEnablePorts.contains(id) {
                        enabledPorts.insert(id)
                    }
                } else {
                    enabledPorts.remove(id)
                }
            },
            isEnabled: { [self] port in
                CFMachPortIsValid(port) && enabledPorts.contains(ObjectIdentifier(port))
            },
            invalidate: { [self] port in
                invalidatedCount += 1
                enabledPorts.remove(ObjectIdentifier(port))
                CFMachPortInvalidate(port)
            }
        )
    }

    func ports(for kind: KeyRemapper.TapKind) -> [CFMachPort] {
        createdByKind[kind, default: []]
    }

    func isEnabled(_ port: CFMachPort) -> Bool {
        CFMachPortIsValid(port) && enabledPorts.contains(ObjectIdentifier(port))
    }

    func disable(_ port: CFMachPort) {
        enabledPorts.remove(ObjectIdentifier(port))
    }

    func refuseEnable(_ port: CFMachPort) {
        let id = ObjectIdentifier(port)
        enabledPorts.remove(id)
        refuseEnablePorts.insert(id)
    }
}

private final class RemapperLifecycleHost: AppLifecycleHost {
    let remapper: KeyRemapper
    var schedules: [AppLifecycle.TimerSchedule] = []

    init(remapper: KeyRemapper) {
        self.remapper = remapper
    }

    var sessionIsActive: Bool { remapper.sessionIsActive }
    var isRemapperRunning: Bool { remapper.isRunning }
    var hasRemapperEventTap: Bool { remapper.hasEventTap }
    var isRemapperIdle: Bool { remapper.isIdle }
    var isRemapperKeyPressed: Bool { remapper.isKeyPressed }
    var hasModalWindow: Bool { false }

    func isConsoleSession() -> Bool { true }
    func isScreenLocked() -> Bool { false }
    func isSecureInputEnabled() -> Bool { false }
    func checkAccessStatus() -> KeyboardAccess.AccessStatus { .granted }
    func hasAllApplicationsTrust() -> Bool { true }
    func consumeRecentInput() -> Bool { remapper.consumeRecentInput() }
    func checkEventTapEnabled() -> Bool { remapper.checkEventTapEnabled() }
    func verifyMapping() throws -> Bool { try remapper.verifyMapping() }
    func verifyMappingIfNeeded() throws -> Bool { try remapper.verifyMappingIfNeeded() }
    func enterIdle() -> Bool { remapper.enterIdle() }
    func disableIdleMouseTap() { remapper.disableIdleMouseTap() }
    func rearmIdleMouseTap() { remapper.rearmIdleMouseTap() }
    func startRemapper() throws -> Int { try remapper.start() }
    func stopRemapper() throws -> Bool { try remapper.stop() }
    func updateSession(isActive: Bool) throws { try remapper.updateSession(isActive: isActive) }
    func scheduleSafetyTimer(_ schedule: AppLifecycle.TimerSchedule) -> Bool {
        schedules.append(schedule)
        return true
    }
    func cancelSafetyTimer() {}
    func reclaimMemory() {}
    func statusDidChange(_: AppLifecycle.StatusSnapshot) {}
    func focusModalWindow() {}
}

private func checkEventTapValidationAndRecovery(in directory: URL) throws {
    let src = KeyboardMapping.sourceKey
    let dst = KeyboardMapping.destinationKey
    let caps: KeyboardMapping.Entry = [src: KeyboardMapping.capsUsage, dst: 0x7_0000_0004]
    let owned: KeyboardMapping.Entry = [src: KeyboardMapping.capsUsage, dst: KeyboardMapping.reservedUsage]
    let journalURL = directory.appendingPathComponent("tap.plist")
    var current = [caps]
    let kbd = KeyboardMapping.Keyboard(
        id: "tap-kbd",
        readProperty: { current as CFArray },
        writeMappings: { current = $0 })
    let mapping = KeyboardMapping(journalURL: journalURL, keyboards: { [kbd] })

    // (a) Healthy start, normal reuse, and invalidated reused eventTap recreation.
    let controller = FakeTapController()
    var suspends = 0
    let remapper = KeyRemapper(
        mapping: mapping,
        secureInputEnabled: { false },
        physicalFlags: { [] },
        tapDriver: controller.makeDriver())
    remapper.onInputSuspended = { error in
        check(error == nil)
        suspends += 1
    }
    try remapper.updateSession(isActive: true)

    let startedCount = try remapper.start()
    check(startedCount == 1 && remapper.isRunning && remapper.hasEventTap && current == [owned])
    check(controller.ports(for: .keyboard).count == 1)
    let firstTap = controller.ports(for: .keyboard)[0]
    check(CFMachPortIsValid(firstTap) && controller.isEnabled(firstTap) && remapper.checkEventTapEnabled())

    // Normal timeout suspension keeps and reuses a valid tap that re-enables cleanly.
    controller.disable(firstTap)
    check(!remapper.checkEventTapEnabled())
    waitOnMainRunLoop { suspends == 1 }
    check(suspends == 1 && !remapper.isRunning && remapper.hasEventTap)
    let reusedCount = try remapper.start()
    check(reusedCount == 1 && remapper.isRunning && controller.ports(for: .keyboard).count == 1)
    check(CFMachPortIsValid(firstTap) && controller.isEnabled(firstTap))

    // Invalidating the reused eventTap triggers suspension and clean recreation on start().
    CFMachPortInvalidate(firstTap)
    check(!remapper.checkEventTapEnabled())
    waitOnMainRunLoop { suspends == 2 }
    check(suspends == 2 && !remapper.isRunning && remapper.hasEventTap)
    let recreatedCount = try remapper.start()
    check(recreatedCount == 1 && remapper.isRunning && remapper.hasEventTap && current == [owned])
    check(controller.ports(for: .keyboard).count == 2)
    let secondTap = controller.ports(for: .keyboard)[1]
    check(!CFMachPortIsValid(firstTap) && CFMachPortIsValid(secondTap) && controller.isEnabled(secondTap))

    // (b) Reused eventTap that stays disabled after tapEnable recreates once and recovers.
    controller.refuseEnable(secondTap)
    check(!remapper.checkEventTapEnabled())
    waitOnMainRunLoop { suspends == 3 }
    let recoveredCount = try remapper.start()
    check(recoveredCount == 1 && remapper.isRunning && remapper.hasEventTap && current == [owned])
    check(controller.ports(for: .keyboard).count == 3)
    let thirdTap = controller.ports(for: .keyboard)[2]
    check(!CFMachPortIsValid(secondTap) && CFMachPortIsValid(thirdTap) && controller.isEnabled(thirdTap))

    // (c1) Reused eventTap refuses enable AND recreated tap also refuses enable: tears down cleanly,
    // restores Caps Lock, removes journal, and throws NoCapsError without leaving hasEventTap == true.
    controller.refuseEnable(thirdTap)
    controller.refuseEnableNewKinds.insert(.keyboard)
    check(!remapper.checkEventTapEnabled())
    waitOnMainRunLoop { suspends == 4 }
    do {
        _ = try remapper.start()
        failCheck("Expected NoCapsError when reused and recreated event taps stay disabled")
    } catch let error as NoCapsError {
        check(error.errorDescription == KeyboardAccess.tapDeniedErrorMessage())
    }
    check(controller.ports(for: .keyboard).count == 4)
    let deadRecreatedTap = controller.ports(for: .keyboard)[3]
    check(
        !remapper.isRunning && !remapper.hasEventTap && !CFMachPortIsValid(thirdTap)
            && !CFMachPortIsValid(deadRecreatedTap) && current == [caps]
            && !FileManager.default.fileExists(atPath: journalURL.path))

    // (c2) Fresh start whose new eventTap stays disabled aborts without redundant recreation and restores Caps Lock.
    do {
        _ = try remapper.start()
        failCheck("Expected NoCapsError when fresh event tap stays disabled")
    } catch let error as NoCapsError {
        check(error.errorDescription == KeyboardAccess.tapDeniedErrorMessage())
    }
    check(controller.ports(for: .keyboard).count == 5)
    let deadFreshTap = controller.ports(for: .keyboard)[4]
    check(
        !remapper.isRunning && !remapper.hasEventTap && !CFMachPortIsValid(deadFreshTap)
            && current == [caps] && !FileManager.default.fileExists(atPath: journalURL.path))

    // (c3) Reused eventTap refuses enable and recreation tapCreate returns nil: tears down and restores Caps Lock.
    controller.refuseEnableNewKinds.remove(.keyboard)
    let sixthStartCount = try remapper.start()
    check(sixthStartCount == 1 && current == [owned])
    let sixthTap = controller.ports(for: .keyboard)[5]
    controller.refuseEnable(sixthTap)
    controller.failCreateKinds.insert(.keyboard)
    check(!remapper.checkEventTapEnabled())
    waitOnMainRunLoop { suspends == 5 }
    do {
        _ = try remapper.start()
        failCheck("Expected NoCapsError when recreation tapCreate returns nil")
    } catch let error as NoCapsError {
        check(error.errorDescription == KeyboardAccess.tapDeniedErrorMessage())
    }
    check(
        !remapper.isRunning && !remapper.hasEventTap && !CFMachPortIsValid(sixthTap)
            && current == [caps] && !FileManager.default.fileExists(atPath: journalURL.path))

    // (c4) Invalidated reused eventTap when tapCreate returns nil also tears down and restores Caps Lock.
    controller.failCreateKinds.remove(.keyboard)
    let seventhStartCount = try remapper.start()
    check(seventhStartCount == 1 && current == [owned])
    let seventhTap = controller.ports(for: .keyboard)[6]
    CFMachPortInvalidate(seventhTap)
    controller.failCreateKinds.insert(.keyboard)
    check(!remapper.checkEventTapEnabled())
    waitOnMainRunLoop { suspends == 6 }
    do {
        _ = try remapper.start()
        failCheck("Expected NoCapsError when invalidated tap cannot be recreated")
    } catch let error as NoCapsError {
        check(error.errorDescription == KeyboardAccess.tapDeniedErrorMessage())
    }
    check(
        !remapper.isRunning && !remapper.hasEventTap && !CFMachPortIsValid(seventhTap)
            && current == [caps] && !FileManager.default.fileExists(atPath: journalURL.path))

    // (c5) mapping.apply() failure always runs complete rollback (abortStart(restoreMapping: true)):
    // (a) mid-way across 2 keyboards, (b) reusedTap == true, (c) hadInvalidTap == true,
    // and (d) restore failure inside abortStart preserves the journal so AppLifecycle arms .cleanupRetry.
    let c5JournalURL = directory.appendingPathComponent("tap-apply-rollback.plist")
    let caps1: KeyboardMapping.Entry = [src: KeyboardMapping.capsUsage, dst: 0x7_0000_0004]
    let caps2: KeyboardMapping.Entry = [src: KeyboardMapping.capsUsage, dst: 0x7_0000_0005]
    var current1 = [caps1]
    var current2 = [caps2]
    var kbd1Writes: [[KeyboardMapping.Entry]] = []
    var includeKbd2 = true
    var failKbd1Restore = false
    var failKbd2Write = true
    let kbd1 = KeyboardMapping.Keyboard(
        id: "c5-kbd-1",
        readProperty: { current1 as CFArray },
        writeMappings: { next in
            if failKbd1Restore && next == [caps1] {
                throw NoCapsError("kbd1 restore failed")
            }
            kbd1Writes.append(next)
            current1 = next
        })
    let kbd2 = KeyboardMapping.Keyboard(
        id: "c5-kbd-2",
        readProperty: { current2 as CFArray },
        writeMappings: { next in
            if failKbd2Write {
                throw NoCapsError("kbd2 write failed")
            }
            current2 = next
        })
    let c5Mapping = KeyboardMapping(journalURL: c5JournalURL, keyboards: { includeKbd2 ? [kbd1, kbd2] : [kbd1] })
    let c5Controller = FakeTapController()
    var c5Suspends = 0
    let c5Remapper = KeyRemapper(
        mapping: c5Mapping,
        secureInputEnabled: { false },
        physicalFlags: { [] },
        tapDriver: c5Controller.makeDriver())
    c5Remapper.onInputSuspended = { error in
        check(error == nil)
        c5Suspends += 1
    }
    try c5Remapper.updateSession(isActive: true)

    // (c5a) Fresh start fails mid-way across 2 keyboards (after writing kbd1 to F20):
    // tears down the new tap, resets inputState = .stopped, restores kbd1, and deletes the journal.
    do {
        _ = try c5Remapper.start()
        failCheck("Expected NoCapsError when kbd2 write fails mid-way during mapping.apply()")
    } catch let error as NoCapsError {
        check(error.errorDescription == "kbd2 write failed")
    }
    check(c5Controller.ports(for: .keyboard).count == 1)
    let c5FreshTap = c5Controller.ports(for: .keyboard)[0]
    check(
        kbd1Writes == [[owned], [caps1]]
            && current1 == [caps1] && current2 == [caps2]
            && !c5Remapper.isRunning && !c5Remapper.hasEventTap
            && !CFMachPortIsValid(c5FreshTap)
            && !FileManager.default.fileExists(atPath: c5JournalURL.path))

    // (c5b) mapping.apply() fails with reusedTap == true (e.g. hotplugging a failing keyboard while running):
    // tears down the reused tap and heldMouseTap, resets inputState = .stopped, restores kbd1, and deletes the journal.
    includeKbd2 = false
    failKbd2Write = false
    kbd1Writes.removeAll()
    let c5bStartCount = try c5Remapper.start()
    check(c5bStartCount == 1 && c5Remapper.isRunning && c5Remapper.hasEventTap && current1 == [owned])
    check(c5Controller.ports(for: .keyboard).count == 2 && c5Controller.ports(for: .heldMouse).count == 1)
    let c5ReusedTap = c5Controller.ports(for: .keyboard)[1]
    let c5HeldTap = c5Controller.ports(for: .heldMouse)[0]
    check(CFMachPortIsValid(c5ReusedTap) && CFMachPortIsValid(c5HeldTap))
    includeKbd2 = true
    failKbd2Write = true
    do {
        _ = try c5Remapper.start()
        failCheck("Expected NoCapsError when mapping.apply() fails with reusedTap == true")
    } catch let error as NoCapsError {
        check(error.errorDescription == "kbd2 write failed")
    }
    check(
        c5Controller.ports(for: .keyboard).count == 2
            && !c5Remapper.isRunning && !c5Remapper.hasEventTap
            && !CFMachPortIsValid(c5ReusedTap) && !CFMachPortIsValid(c5HeldTap)
            && current1 == [caps1] && current2 == [caps2]
            && !FileManager.default.fileExists(atPath: c5JournalURL.path))

    // (c5c) mapping.apply() fails with hadInvalidTap == true:
    // tears down both the invalidated tap and recreated tap, resets inputState = .stopped, restores kbd1, and deletes journal.
    includeKbd2 = false
    failKbd2Write = false
    let c5cStartCount = try c5Remapper.start()
    check(c5cStartCount == 1 && c5Remapper.isRunning && c5Remapper.hasEventTap && current1 == [owned])
    check(c5Controller.ports(for: .keyboard).count == 3)
    let c5InvalidatedTap = c5Controller.ports(for: .keyboard)[2]
    CFMachPortInvalidate(c5InvalidatedTap)
    check(!c5Remapper.checkEventTapEnabled())
    waitOnMainRunLoop { c5Suspends == 1 }
    check(!c5Remapper.isRunning && c5Remapper.hasEventTap)
    includeKbd2 = true
    failKbd2Write = true
    do {
        _ = try c5Remapper.start()
        failCheck("Expected NoCapsError when mapping.apply() fails with hadInvalidTap == true")
    } catch let error as NoCapsError {
        check(error.errorDescription == "kbd2 write failed")
    }
    check(c5Controller.ports(for: .keyboard).count == 4)
    let c5RecreatedTap = c5Controller.ports(for: .keyboard)[3]
    check(
        !c5Remapper.isRunning && !c5Remapper.hasEventTap
            && !CFMachPortIsValid(c5InvalidatedTap) && !CFMachPortIsValid(c5RecreatedTap)
            && current1 == [caps1] && current2 == [caps2]
            && !FileManager.default.fileExists(atPath: c5JournalURL.path))

    // (c5d) If restore inside abortStart fails, the recovery journal remains intact so
    // AppLifecycle.handleError() -> stopRemapping() still arms .cleanupRetry and later restores kbd1 cleanly.
    includeKbd2 = true
    failKbd2Write = true
    failKbd1Restore = true
    let c5LifecycleHost = RemapperLifecycleHost(remapper: c5Remapper)
    let c5Lifecycle = AppLifecycle(appTitle: "NoCaps 2.2", host: c5LifecycleHost)
    check(!c5Lifecycle.launch(preflightedStatus: { .granted }))
    check(
        !c5Lifecycle.enabled && c5Lifecycle.cleanupPending
            && c5Lifecycle.lastError == "kbd2 write failed"
            && c5Lifecycle.safetyMode == .cleanupRetry(step: 0) && c5Lifecycle.safetyTimerArmed
            && !c5Remapper.isRunning && !c5Remapper.hasEventTap
            && current1 == [owned] && current2 == [caps2]
            && FileManager.default.fileExists(atPath: c5JournalURL.path))
    failKbd1Restore = false
    c5Lifecycle.handleSafetyTimerFired()
    check(
        !c5Lifecycle.enabled && !c5Lifecycle.cleanupPending
            && c5Lifecycle.lastError == "kbd2 write failed"
            && c5Lifecycle.safetyMode == .off && !c5Lifecycle.safetyTimerArmed
            && current1 == [caps1] && current2 == [caps2]
            && !FileManager.default.fileExists(atPath: c5JournalURL.path))
    check(c5Controller.createdByKind.values.flatMap { $0 }.allSatisfy { !CFMachPortIsValid($0) })

    // (d) Invalidated and un-reenableable heldMouseTap & idleMouseTap recreation.
    controller.failCreateKinds.remove(.keyboard)
    let mouseController = FakeTapController()
    let mouseRemapper = KeyRemapper(
        mapping: mapping,
        eventCollector: { _, _ in },
        secureInputEnabled: { false },
        physicalFlags: { [] },
        tapDriver: mouseController.makeDriver())
    try mouseRemapper.updateSession(isActive: true)
    let mouseStartCount = try mouseRemapper.start()
    check(mouseStartCount == 1 && mouseRemapper.isRunning)

    // heldMouseTap: start() pre-creates it disabled; Caps press enables it off-callback; release disables off-callback.
    check(mouseController.ports(for: .heldMouse).count == 1)
    let heldTap1 = mouseController.ports(for: .heldMouse)[0]
    check(CFMachPortIsValid(heldTap1) && !mouseController.isEnabled(heldTap1))
    check(
        mouseRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 1)) == nil)
    check(!mouseController.isEnabled(heldTap1))
    waitOnMainRunLoop { mouseController.isEnabled(heldTap1) }
    check(mouseController.ports(for: .heldMouse).count == 1 && mouseController.isEnabled(heldTap1))
    check(
        mouseRemapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 1.02)) == nil)
    check(mouseController.isEnabled(heldTap1))
    waitOnMainRunLoop { !mouseController.isEnabled(heldTap1) }
    check(!mouseController.isEnabled(heldTap1))

    // Invalidated heldMouseTap is torn down and recreated off-callback on next Caps press.
    CFMachPortInvalidate(heldTap1)
    check(
        mouseRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 2)) == nil)
    check(mouseController.ports(for: .heldMouse).count == 1)
    waitOnMainRunLoop { mouseController.ports(for: .heldMouse).count == 2 }
    let heldTap2 = mouseController.ports(for: .heldMouse)[1]
    check(!CFMachPortIsValid(heldTap1) && CFMachPortIsValid(heldTap2) && mouseController.isEnabled(heldTap2))
    check(
        mouseRemapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 2.02)) == nil)
    waitOnMainRunLoop { !mouseController.isEnabled(heldTap2) }
    check(!mouseController.isEnabled(heldTap2))

    // Reused heldMouseTap that stays disabled after tapEnable is torn down and recreated cleanly off-callback.
    mouseController.refuseEnable(heldTap2)
    check(
        mouseRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 3)) == nil)
    check(mouseController.ports(for: .heldMouse).count == 2)
    waitOnMainRunLoop { mouseController.ports(for: .heldMouse).count == 3 }
    let heldTap3 = mouseController.ports(for: .heldMouse)[2]
    check(!CFMachPortIsValid(heldTap2) && CFMachPortIsValid(heldTap3) && mouseController.isEnabled(heldTap3))

    // Timeout rearm of an invalidated heldMouseTap while held recreates cleanly off-callback.
    CFMachPortInvalidate(heldTap3)
    let heldTimeout = mouseEvent(.leftMouseDown)
    check(
        mouseRemapper.handleHeldMouse(proxy: nil, type: .tapDisabledByTimeout, event: heldTimeout)?
            .takeUnretainedValue() === heldTimeout)
    waitOnMainRunLoop { mouseController.ports(for: .heldMouse).count == 4 }
    let heldTap4 = mouseController.ports(for: .heldMouse)[3]
    check(CFMachPortIsValid(heldTap4) && mouseController.isEnabled(heldTap4))
    check(
        mouseRemapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 3.05)) == nil)
    waitOnMainRunLoop { !mouseController.isEnabled(heldTap4) }
    check(!mouseController.isEnabled(heldTap4))

    // Un-reenableable fresh heldMouseTap tears down and remembers attempted so keypresses do not spin tapCreate.
    CFMachPortInvalidate(heldTap4)
    mouseController.refuseEnableNewKinds.insert(.heldMouse)
    check(
        mouseRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 4)) == nil)
    waitOnMainRunLoop { mouseController.ports(for: .heldMouse).count == 5 }
    check(mouseController.ports(for: .heldMouse).count == 5)
    check(!CFMachPortIsValid(mouseController.ports(for: .heldMouse)[4]))
    check(
        mouseRemapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 4.02)) == nil)
    check(
        mouseRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 5)) == nil)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(mouseController.ports(for: .heldMouse).count == 5)
    check(
        mouseRemapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 5.02)) == nil)
    mouseController.refuseEnableNewKinds.remove(.heldMouse)

    // Subsequent hot-path keystrokes remain latched until start() reuses eventTap and resets heldMouseTapAttempted.
    check(
        mouseRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 5.5)) == nil)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(mouseController.ports(for: .heldMouse).count == 5)
    check(
        mouseRemapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 5.52)) == nil)
    let restartedCount = try mouseRemapper.start()
    check(restartedCount == 1 && mouseController.ports(for: .keyboard).count == 1)
    check(mouseController.ports(for: .heldMouse).count == 6)
    let heldTap6 = mouseController.ports(for: .heldMouse)[5]
    check(CFMachPortIsValid(heldTap6) && !mouseController.isEnabled(heldTap6))
    check(
        mouseRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 6)) == nil)
    waitOnMainRunLoop { mouseController.isEnabled(heldTap6) }
    check(mouseController.ports(for: .heldMouse).count == 6 && mouseController.isEnabled(heldTap6))
    check(
        mouseRemapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 6.02)) == nil)
    waitOnMainRunLoop { !mouseController.isEnabled(heldTap6) }
    check(!mouseController.isEnabled(heldTap6))

    // Transient createTap(.heldMouse) failure during initial start() latches hot-path keystrokes, then recovers on start() tap reuse.
    var retryCurrent = [caps]
    let retryKbd = KeyboardMapping.Keyboard(
        id: "retry-held",
        readProperty: { retryCurrent as CFArray },
        writeMappings: { retryCurrent = $0 })
    let retryJournalURL = directory.appendingPathComponent("retry-held.plist")
    let retryMapping = KeyboardMapping(journalURL: retryJournalURL, keyboards: { [retryKbd] })
    let retryController = FakeTapController()
    retryController.failCreateKinds.insert(.heldMouse)
    var retryHeldCreateCalls = 0
    let retryBaseDriver = retryController.makeDriver()
    let retryDriver = KeyRemapper.TapDriver(
        create: { kind in
            if kind == .heldMouse { retryHeldCreateCalls += 1 }
            return retryBaseDriver.create(kind)
        },
        isValid: retryBaseDriver.isValid,
        setEnabled: retryBaseDriver.setEnabled,
        isEnabled: retryBaseDriver.isEnabled,
        invalidate: retryBaseDriver.invalidate
    )
    var retryActions: [KeyAction] = []
    let retryRemapper = KeyRemapper(
        mapping: retryMapping,
        eventCollector: { action, _ in retryActions.append(action) },
        secureInputEnabled: { false },
        physicalFlags: { [] },
        tapDriver: retryDriver)
    try retryRemapper.updateSession(isActive: true)
    let retryInitialCount = try retryRemapper.start()
    check(retryInitialCount == 1 && retryRemapper.isRunning)
    check(retryController.ports(for: .keyboard).count == 1 && retryController.ports(for: .heldMouse).isEmpty)
    check(retryHeldCreateCalls == 1)
    // Transient failure clears, yet hot-path keystrokes stay latched and do NOT retry tap creation.
    retryController.failCreateKinds.remove(.heldMouse)
    check(
        retryRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 1)) == nil)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(retryHeldCreateCalls == 1 && retryController.ports(for: .heldMouse).isEmpty)
    check(
        retryRemapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 1.02)) == nil)
    check(retryHeldCreateCalls == 1 && retryActions == [.escape, .escape])
    // Explicit start() while reusing the valid keyboard eventTap resets the latch and creates heldMouseTap.
    let retryReuseCount = try retryRemapper.start()
    check(retryReuseCount == 1 && retryController.ports(for: .keyboard).count == 1)
    check(retryHeldCreateCalls == 2 && retryController.ports(for: .heldMouse).count == 1)
    let recoveredHeldTap = retryController.ports(for: .heldMouse)[0]
    check(CFMachPortIsValid(recoveredHeldTap) && !retryController.isEnabled(recoveredHeldTap))
    // Re-running start() with a valid heldMouseTap reuses it without recreating.
    let retrySteadyCount = try retryRemapper.start()
    check(
        retrySteadyCount == 1 && retryHeldCreateCalls == 2
            && retryController.ports(for: .heldMouse).count == 1)
    // Caps Lock press now enables recovered heldMouseTap off-callback and promotes mouse chords cleanly.
    retryActions.removeAll()
    check(
        retryRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 2)) == nil)
    waitOnMainRunLoop { retryController.isEnabled(recoveredHeldTap) }
    let chordClick = mouseEvent(.leftMouseDown)
    check(
        retryRemapper.handleHeldMouse(proxy: nil, type: .leftMouseDown, event: chordClick)?.takeUnretainedValue()
            === chordClick)
    check(retryActions == [.controlDown])
    check(
        retryRemapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 2.05)) == nil)
    waitOnMainRunLoop { !retryController.isEnabled(recoveredHeldTap) }
    check(retryActions == [.controlDown, .controlUp] && !retryController.isEnabled(recoveredHeldTap))
    let retryStopped = try retryRemapper.stop()
    check(retryStopped)
    check(retryCurrent == [caps] && !FileManager.default.fileExists(atPath: retryJournalURL.path))
    check(retryController.createdByKind.values.flatMap { $0 }.allSatisfy { !CFMachPortIsValid($0) })

    // idleMouseTap: entering Deep Idle creates it; waking disables it; invalidation recreates it on next idle.
    check(mouseRemapper.enterIdle() && mouseRemapper.isIdle)
    check(mouseController.ports(for: .idleMouse).count == 1)
    let idleTap1 = mouseController.ports(for: .idleMouse)[0]
    check(CFMachPortIsValid(idleTap1) && mouseController.isEnabled(idleTap1))
    let wakeEvent = keyboardEvent(kVK_ANSI_A, type: .keyDown)
    check(mouseRemapper.handle(proxy: nil, type: .keyDown, event: wakeEvent)?.takeUnretainedValue() === wakeEvent)
    waitOnMainRunLoop { !mouseController.isEnabled(idleTap1) }
    check(!mouseRemapper.isIdle && !mouseController.isEnabled(idleTap1))

    CFMachPortInvalidate(idleTap1)
    check(mouseRemapper.enterIdle() && mouseRemapper.isIdle)
    check(mouseController.ports(for: .idleMouse).count == 2)
    let idleTap2 = mouseController.ports(for: .idleMouse)[1]
    check(!CFMachPortIsValid(idleTap1) && CFMachPortIsValid(idleTap2) && mouseController.isEnabled(idleTap2))

    // Reused idleMouseTap that stays disabled after tapEnable is recreated on rearmIdleMouseTap().
    mouseRemapper.disableIdleMouseTap()
    check(!mouseController.isEnabled(idleTap2))
    mouseController.refuseEnable(idleTap2)
    mouseRemapper.rearmIdleMouseTap()
    check(mouseController.ports(for: .idleMouse).count == 3)
    let idleTap3 = mouseController.ports(for: .idleMouse)[2]
    check(!CFMachPortIsValid(idleTap2) && CFMachPortIsValid(idleTap3) && mouseController.isEnabled(idleTap3))

    // Timeout rearm of an invalidated idleMouseTap while idle recreates cleanly off-callback.
    CFMachPortInvalidate(idleTap3)
    let idleTimeout = mouseEvent(.leftMouseDown)
    check(
        mouseRemapper.handleIdleMouse(type: .tapDisabledByTimeout, event: idleTimeout)?.takeUnretainedValue()
            === idleTimeout)
    waitOnMainRunLoop { mouseController.ports(for: .idleMouse).count == 4 }
    let idleTap4 = mouseController.ports(for: .idleMouse)[3]
    check(CFMachPortIsValid(idleTap4) && mouseController.isEnabled(idleTap4))

    // Transient createTap(.idleMouse) failure during enterIdle() latches hot paths, then recovers on start() tap reuse.
    var idleRetryCurrent = [caps]
    let idleRetryKbd = KeyboardMapping.Keyboard(
        id: "retry-idle",
        readProperty: { idleRetryCurrent as CFArray },
        writeMappings: { idleRetryCurrent = $0 })
    let idleRetryJournalURL = directory.appendingPathComponent("retry-idle.plist")
    let idleRetryMapping = KeyboardMapping(journalURL: idleRetryJournalURL, keyboards: { [idleRetryKbd] })
    let idleRetryController = FakeTapController()
    idleRetryController.failCreateKinds.insert(.idleMouse)
    var idleRetryCreateCalls = 0
    let idleRetryBaseDriver = idleRetryController.makeDriver()
    let idleRetryDriver = KeyRemapper.TapDriver(
        create: { kind in
            if kind == .idleMouse { idleRetryCreateCalls += 1 }
            return idleRetryBaseDriver.create(kind)
        },
        isValid: idleRetryBaseDriver.isValid,
        setEnabled: idleRetryBaseDriver.setEnabled,
        isEnabled: idleRetryBaseDriver.isEnabled,
        invalidate: idleRetryBaseDriver.invalidate
    )
    let idleRetryRemapper = KeyRemapper(
        mapping: idleRetryMapping,
        eventCollector: { _, _ in },
        secureInputEnabled: { false },
        physicalFlags: { [] },
        tapDriver: idleRetryDriver)
    try idleRetryRemapper.updateSession(isActive: true)
    let idleRetryInitialCount = try idleRetryRemapper.start()
    check(idleRetryInitialCount == 1 && idleRetryRemapper.isRunning)
    check(idleRetryController.ports(for: .keyboard).count == 1 && idleRetryCreateCalls == 0)
    check(idleRetryRemapper.enterIdle() && idleRetryRemapper.isIdle)
    check(idleRetryCreateCalls == 1 && idleRetryController.ports(for: .idleMouse).isEmpty)
    // Transient failure clears, yet hot-path rearm and idle re-entry stay latched and do NOT spin tap creation.
    idleRetryController.failCreateKinds.remove(.idleMouse)
    idleRetryRemapper.rearmIdleMouseTap()
    check(idleRetryCreateCalls == 1 && idleRetryController.ports(for: .idleMouse).isEmpty)
    let idleRetryWake = keyboardEvent(kVK_ANSI_A, type: .keyDown)
    check(
        idleRetryRemapper.handle(proxy: nil, type: .keyDown, event: idleRetryWake)?.takeUnretainedValue()
            === idleRetryWake)
    check(!idleRetryRemapper.isIdle && idleRetryRemapper.enterIdle() && idleRetryRemapper.isIdle)
    check(idleRetryCreateCalls == 1 && idleRetryController.ports(for: .idleMouse).isEmpty)
    // Explicit start() reusing the valid keyboard eventTap clears idleMouseTapAttempted so next enterIdle() recovers.
    let idleRetryReuseCount = try idleRetryRemapper.start()
    check(idleRetryReuseCount == 1 && idleRetryController.ports(for: .keyboard).count == 1)
    check(idleRetryCreateCalls == 1 && !idleRetryRemapper.isIdle)
    check(idleRetryRemapper.enterIdle() && idleRetryRemapper.isIdle)
    check(idleRetryCreateCalls == 2 && idleRetryController.ports(for: .idleMouse).count == 1)
    let recoveredIdleTap = idleRetryController.ports(for: .idleMouse)[0]
    check(CFMachPortIsValid(recoveredIdleTap) && idleRetryController.isEnabled(recoveredIdleTap))
    // Re-running start() with a valid idleMouseTap disables and reuses it on next enterIdle() without recreating.
    let idleRetrySteadyCount = try idleRetryRemapper.start()
    check(idleRetrySteadyCount == 1 && idleRetryController.ports(for: .keyboard).count == 1)
    check(!idleRetryController.isEnabled(recoveredIdleTap))
    check(idleRetryRemapper.enterIdle() && idleRetryRemapper.isIdle)
    check(
        idleRetryCreateCalls == 2 && idleRetryController.ports(for: .idleMouse).count == 1
            && idleRetryController.isEnabled(recoveredIdleTap))
    let idleRetryStopped = try idleRetryRemapper.stop()
    check(idleRetryStopped)
    check(idleRetryCurrent == [caps] && !FileManager.default.fileExists(atPath: idleRetryJournalURL.path))
    check(idleRetryController.createdByKind.values.flatMap { $0 }.allSatisfy { !CFMachPortIsValid($0) })

    // stop() cleans up all taps and restores Caps Lock cleanly.
    let mouseStopped = try mouseRemapper.stop()
    check(mouseStopped)
    let kbdTap = mouseController.ports(for: .keyboard)[0]
    check(
        !mouseRemapper.isRunning && !mouseRemapper.hasEventTap
            && !CFMachPortIsValid(kbdTap) && !CFMachPortIsValid(idleTap4)
            && current == [caps] && !FileManager.default.fileExists(atPath: journalURL.path))
    check(controller.createdByKind.values.flatMap { $0 }.allSatisfy { !CFMachPortIsValid($0) })
    check(mouseController.createdByKind.values.flatMap { $0 }.allSatisfy { !CFMachPortIsValid($0) })
}

private func checkActiveSessionCapsLockToggle(in directory: URL) throws {
    let expectedError = "Turn Caps Lock off before enabling NoCaps."
    var current: [KeyboardMapping.Entry] = []
    var reads = 0
    let kbd = KeyboardMapping.Keyboard(
        id: "caps-toggle",
        readProperty: {
            reads += 1
            return current as CFArray
        },
        writeMappings: { current = $0 })
    let mapping = KeyboardMapping(journalURL: directory.appendingPathComponent("ct.plist"), keyboards: { [kbd] })
    _ = try mapping.apply()

    // (a) Normal F20 keyDown without .maskAlphaShift and autorepeat F20 keyDown work identically with zero physicalFlags() calls;
    // initial F20 keyDown with .maskAlphaShift suspends with the exact NoCapsError, swallows the F20 keyDown, and skips physicalFlags().
    var actions: [KeyAction] = []
    var delivered: [CGEvent] = []
    var heldTapStates: [Bool] = []
    var suspendedErrors: [Error?] = []
    var physicalFlagsCalls = 0
    var nowNs: UInt64 = 50_000_000_000
    let remapper = KeyRemapper(
        mapping: mapping,
        eventCollector: {
            actions.append($0)
            delivered.append($1)
        },
        acceptingInput: true,
        secureInputEnabled: { false },
        uptimeNanoseconds: { nowNs },
        physicalFlags: {
            physicalFlagsCalls += 1
            return []
        },
        heldMouseTapEnable: { heldTapStates.append($0) })
    remapper.onInputSuspended = { suspendedErrors.append($0) }
    try remapper.updateSession(isActive: true)

    reads = 0
    check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 1.0)) == nil)
    check(remapper.isKeyPressed && heldTapStates.isEmpty && physicalFlagsCalls == 0)
    waitOnMainRunLoop { heldTapStates == [true] }
    check(remapper.isKeyPressed && heldTapStates == [true] && physicalFlagsCalls == 0)
    check(
        remapper.handle(
            proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 1.01, autorepeat: true))
            == nil)
    check(
        remapper.handle(
            proxy: nil, type: .keyDown,
            event: keyboardEvent(kVK_F20, type: .keyDown, flags: .maskAlphaShift, at: 1.02, autorepeat: true)) == nil)
    check(remapper.isKeyPressed && suspendedErrors.isEmpty && physicalFlagsCalls == 0)
    check(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 1.03)) == nil)
    check(
        !remapper.isKeyPressed && actions == [.escape, .escape] && heldTapStates == [true]
            && physicalFlagsCalls == 0 && suspendedErrors.isEmpty)
    waitOnMainRunLoop { heldTapStates == [true, false] }
    check(heldTapStates == [true, false])

    // Initial F20 keyDown with .maskAlphaShift suspends cleanly, swallows raw F20 keyDown/autorepeat/keyUp during
    // the async .stopped teardown window while passing unrelated keys through, and avoids physicalFlags()/verify reads.
    actions.removeAll()
    delivered.removeAll()
    heldTapStates.removeAll()
    nowNs += KeyRemapper.activeVerifyIntervalNanoseconds
    let capsOnDown = keyboardEvent(kVK_F20, type: .keyDown, flags: [.maskAlphaShift, .maskSecondaryFn], at: 2.0)
    check(remapper.handle(proxy: nil, type: .keyDown, event: capsOnDown) == nil)
    check(
        !remapper.isKeyPressed && actions.isEmpty && heldTapStates.isEmpty && physicalFlagsCalls == 0
            && !remapper.enterIdle())
    let capsOnRepeat = keyboardEvent(kVK_F20, type: .keyDown, flags: .maskAlphaShift, at: 2.01, autorepeat: true)
    check(remapper.handle(proxy: nil, type: .keyDown, event: capsOnRepeat) == nil)
    let capsOnUp = keyboardEvent(kVK_F20, type: .keyUp, flags: .maskAlphaShift, at: 2.02)
    check(remapper.handle(proxy: nil, type: .keyUp, event: capsOnUp) == nil)
    let capsOnOtherA = keyboardEvent(kVK_ANSI_A, type: .keyDown, flags: .maskAlphaShift, at: 2.03)
    check(remapper.handle(proxy: nil, type: .keyDown, event: capsOnOtherA)?.takeUnretainedValue() === capsOnOtherA)
    waitOnMainRunLoop { suspendedErrors.count == 1 }
    check(suspendedErrors.count == 1 && reads == 0)
    guard let reported = suspendedErrors[0] as? NoCapsError else {
        failCheck("Expected NoCapsError when .maskAlphaShift is set on F20 keyDown")
    }
    check(reported.errorDescription == expectedError)
    check(remapper.handle(proxy: nil, type: .keyUp, event: capsOnUp) == nil)
    try remapper.stop()

    // (b) Initial F20 keyDown with .maskAlphaShift while Control is already held releases Control, disables heldMouseTap, and suspends.
    current = []
    _ = try mapping.apply()
    actions.removeAll()
    delivered.removeAll()
    heldTapStates.removeAll()
    suspendedErrors.removeAll()
    let heldRemapper = KeyRemapper(
        mapping: mapping,
        eventCollector: {
            actions.append($0)
            delivered.append($1)
        },
        acceptingInput: true,
        secureInputEnabled: { false },
        physicalFlags: { [] },
        heldMouseTapEnable: { heldTapStates.append($0) })
    heldRemapper.onInputSuspended = { suspendedErrors.append($0) }
    try heldRemapper.updateSession(isActive: true)

    check(
        heldRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 3.0)) == nil)
    waitOnMainRunLoop { heldTapStates == [true] }
    _ = heldRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_ANSI_A, type: .keyDown, at: 3.01))
    check(heldRemapper.isKeyPressed && actions == [.controlDown] && heldTapStates == [true])
    let heldCapsOn = keyboardEvent(kVK_F20, type: .keyDown, flags: .maskAlphaShift, at: 3.02)
    check(heldRemapper.handle(proxy: nil, type: .keyDown, event: heldCapsOn) == nil)
    check(!heldRemapper.isKeyPressed && actions == [.controlDown, .controlUp] && heldTapStates == [true])
    checkControlEvents(delivered)
    waitOnMainRunLoop { suspendedErrors.count == 1 && heldTapStates == [true, false] }
    check(heldTapStates == [true, false])
    guard let heldError = suspendedErrors[0] as? NoCapsError else {
        failCheck("Expected NoCapsError when .maskAlphaShift arrives during held Control")
    }
    check(heldError.errorDescription == expectedError)
    try heldRemapper.stop()

    // (c) Initial F20 keyDown with .maskAlphaShift during a pending (unpromoted) press cancels hold timer without emitting Control.
    current = []
    _ = try mapping.apply()
    actions.removeAll()
    delivered.removeAll()
    heldTapStates.removeAll()
    suspendedErrors.removeAll()
    let pendingRemapper = KeyRemapper(
        mapping: mapping,
        eventCollector: {
            actions.append($0)
            delivered.append($1)
        },
        acceptingInput: true,
        secureInputEnabled: { false },
        physicalFlags: { [] },
        heldMouseTapEnable: { heldTapStates.append($0) })
    pendingRemapper.onInputSuspended = { suspendedErrors.append($0) }
    try pendingRemapper.updateSession(isActive: true)

    check(
        pendingRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 4.0))
            == nil)
    waitOnMainRunLoop { heldTapStates == [true] }
    check(pendingRemapper.isKeyPressed && heldTapStates == [true])
    let pendingCapsOn = keyboardEvent(kVK_F20, type: .keyDown, flags: .maskAlphaShift, at: 4.01)
    check(pendingRemapper.handle(proxy: nil, type: .keyDown, event: pendingCapsOn) == nil)
    check(!pendingRemapper.isKeyPressed && actions.isEmpty && heldTapStates == [true])
    waitOnMainRunLoop { suspendedErrors.count == 1 && heldTapStates == [true, false] }
    check(heldTapStates == [true, false])
    guard let pendingError = suspendedErrors[0] as? NoCapsError else {
        failCheck("Expected NoCapsError when .maskAlphaShift arrives during pending press")
    }
    check(pendingError.errorDescription == expectedError)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: KeyBehavior.holdDelay + 0.05))
    check(actions.isEmpty && !pendingRemapper.isKeyPressed)
    try pendingRemapper.stop()

    // (d) Waking from Deep Idle on initial F20 keyDown with .maskAlphaShift disables idleMouseTap and suspends with error.
    current = []
    _ = try mapping.apply()
    var idleTapStates: [Bool] = []
    suspendedErrors.removeAll()
    let idleRemapper = KeyRemapper(
        mapping: mapping,
        acceptingInput: true,
        secureInputEnabled: { false },
        physicalFlags: { [] },
        idleMouseTapEnable: { idleTapStates.append($0) })
    idleRemapper.onInputSuspended = { suspendedErrors.append($0) }
    try idleRemapper.updateSession(isActive: true)
    check(idleRemapper.enterIdle() && idleRemapper.isIdle && idleTapStates == [true])
    let idleCapsOn = keyboardEvent(kVK_F20, type: .keyDown, flags: .maskAlphaShift, at: 5.0)
    check(idleRemapper.handle(proxy: nil, type: .keyDown, event: idleCapsOn) == nil)
    check(!idleRemapper.isIdle && !idleRemapper.isKeyPressed)
    waitOnMainRunLoop { suspendedErrors.count == 1 && idleTapStates == [true, false] }
    check(idleTapStates == [true, false])
    guard let idleError = suspendedErrors[0] as? NoCapsError else {
        failCheck("Expected NoCapsError when .maskAlphaShift wakes Deep Idle")
    }
    check(idleError.errorDescription == expectedError)
    try idleRemapper.stop()
}

private func checkMonitorStartupPreservesEarlyPress(in directory: URL) throws {
    let journalURL = directory.appendingPathComponent("monitor-startup.plist")
    var current: [KeyboardMapping.Entry] = []
    let mapping = KeyboardMapping(journalURL: journalURL) {
        [
            KeyboardMapping.Keyboard(
                id: "builtin",
                readProperty: { current as CFArray },
                writeMappings: { current = $0 })
        ]
    }
    var actions: [KeyAction] = []
    var monitorCallbacks = 0
    let remapper = KeyRemapper(
        mapping: mapping,
        eventCollector: { action, _ in actions.append(action) },
        acceptingInput: true,
        secureInputEnabled: { false },
        physicalFlags: { [] })
    try remapper.updateSession(isActive: true)
    remapper.monitorKeyboards { monitorCallbacks += 1 }
    let applied = try mapping.apply()
    check(applied == 1)

    // Hold Caps Lock + A right after launch; initial IOHIDManager enumeration must not cancel the press or refresh.
    check(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 0.0)) == nil)
    _ = remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_ANSI_A, type: .keyDown, at: 0.01))
    check(remapper.isKeyPressed && actions == [.controlDown])
    let drainDeadline = Date(timeIntervalSinceNow: 0.08)
    while Date() < drainDeadline {
        RunLoop.main.run(mode: .default, before: drainDeadline)
    }
    check(monitorCallbacks == 0 && remapper.isKeyPressed && actions == [.controlDown])

    // A genuine hotplug arrival afterwards still cancels the active hold and notifies the monitor callback.
    var newToken: UInt = 1
    while mapping.trackedDevices.contains(newToken) {
        newToken &+= 1
    }
    mapping.handleDeviceMatched(newToken)
    waitOnMainRunLoop { monitorCallbacks == 1 }
    check(monitorCallbacks == 1 && !remapper.isKeyPressed && actions == [.controlDown, .controlUp])
    try remapper.stop()
}

private func checkControlEvents(_ events: [CGEvent], marker: Int64 = KeyRemapper.marker) {
    check(
        events.allSatisfy {
            $0.type == .flagsChanged
                && $0.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Control)
                && $0.getIntegerValueField(.eventSourceUserData) == marker
        })
}
