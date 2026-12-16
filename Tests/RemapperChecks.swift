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
    assert(KeyRemapper.isConsoleSession([key: true] as CFDictionary))
    for inactive: CFDictionary? in [[key: false] as CFDictionary, nil, [:] as CFDictionary, [key: 1] as CFDictionary] {
        assert(!KeyRemapper.isConsoleSession(inactive))
    }

    // Modifier down/up detection across left/right sides.
    let modifiers: [(Int, UInt64, UInt64, CGEventFlags)] = [
        (kVK_Shift, 0x2, 0x4, .maskShift), (kVK_Control, 0x1, 0x2000, .maskControl),
        (kVK_Command, 0x8, 0x10, .maskCommand), (kVK_Option, 0x20, 0x40, .maskAlternate),
    ]
    for (code, downBit, otherBit, generic) in modifiers {
        assert(
            KeyRemapper.isModifierDown(
                keyboardEvent(code, type: .flagsChanged, flags: CGEventFlags(rawValue: downBit | generic.rawValue))))
        assert(
            !KeyRemapper.isModifierDown(
                keyboardEvent(code, type: .flagsChanged, flags: CGEventFlags(rawValue: otherBit | generic.rawValue))))
    }
    assert(KeyRemapper.isModifierDown(keyboardEvent(kVK_Function, type: .flagsChanged, flags: .maskSecondaryFn)))
    assert(!KeyRemapper.isModifierDown(keyboardEvent(kVK_ANSI_A, type: .flagsChanged, flags: .maskShift)))

    try withTestDirectory("session", checkInactiveSessionCleanup)
    try withTestDirectory("dispatch", checkEventDispatch)
    try withTestDirectory("idle", checkIdleAndTapDisabled)
    try withTestDirectory("idle-mouse", checkIdleMouseTapAndThrottledVerify)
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
        assertionFailure("Expected restore failure")
    } catch is SimulatedRestoreFailure {}
    assert(actions == [.controlUp] && delivered.count == 1 && !remapper.sessionIsActive)
    assertControlEvents(delivered)
    let readsAfterSuspend = reads
    current = [owned]
    let stoppedWhileInactive = try remapper.stop()
    assert(!stoppedWhileInactive && reads == readsAfterSuspend)
    expectMappingError { _ = try remapper.start() }

    failWrite = false
    try remapper.updateSession(isActive: true)
    let stoppedAfterActive = try remapper.stop()
    assert(stoppedAfterActive && current == [caps])
}

private func checkEventDispatch(in directory: URL) throws {
    let mapping = KeyboardMapping(journalURL: directory.appendingPathComponent("m.plist"), keyboards: { [] })
    var actions: [KeyAction] = []
    var delivered: [CGEvent] = []
    var secureInput = false
    var refreshes = 0
    let remapper = KeyRemapper(
        mapping: mapping,
        eventCollector: {
            actions.append($0)
            delivered.append($1)
        },
        acceptingInput: true,
        secureInputEnabled: { secureInput })
    remapper.onInputSuspended = { _ in refreshes += 1 }
    try remapper.updateSession(isActive: true)

    func dispatch(
        _ key: Int, _ type: CGEventType, at t: TimeInterval = 0, flags: CGEventFlags = [], autorepeat: Bool = false
    ) -> CGEvent? {
        let ev = keyboardEvent(key, type: type, flags: flags, at: t, autorepeat: autorepeat)
        return remapper.handle(proxy: nil, type: type, event: ev)?.takeUnretainedValue()
    }

    // Fast chord promotes Control before the key and sets Control flags.
    assert(dispatch(kVK_F20, .keyDown, at: 1) == nil)
    let chord = dispatch(kVK_ANSI_A, .keyDown, at: 1.01, flags: .maskShift)!
    assert(
        actions == [.controlDown] && delivered.count == 1
            && chord.flags == [.maskShift, .maskControl, CGEventFlags(rawValue: 1)])
    assertControlEvents(delivered)
    assert(dispatch(kVK_F20, .keyUp, at: 1.03) == nil && actions == [.controlDown, .controlUp] && delivered.count == 2)
    assertControlEvents(delivered)

    // Tap emits Escape with triggering cursor location; autorepeat does not promote.
    actions.removeAll()
    delivered.removeAll()
    let down = keyboardEvent(kVK_F20, type: .keyDown, at: 2)
    let up = keyboardEvent(kVK_F20, type: .keyUp, flags: .maskShift, at: 2.02)
    down.location = CGPoint(x: 111, y: 222)
    up.location = CGPoint(x: 111, y: 222)
    assert(remapper.handle(proxy: nil, type: .keyDown, event: down) == nil)
    assert(dispatch(kVK_F20, .keyDown, at: 2.01, autorepeat: true) == nil)
    assert(remapper.handle(proxy: nil, type: .keyUp, event: up) == nil)
    assert(
        actions == [.escape, .escape] && delivered.map(\.type) == [.keyDown, .keyUp]
            && delivered.allSatisfy {
                $0.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape)
                    && $0.location == CGPoint(x: 111, y: 222) && $0.flags == .maskShift
            })

    // Hold timer promotes after holdDelay, and Secure Input during pending hold suspends cleanly.
    actions.removeAll()
    delivered.removeAll()
    assert(dispatch(kVK_F20, .keyDown, at: 3) == nil)
    waitOnMainRunLoop { actions == [.controlDown] }
    assert(actions == [.controlDown] && delivered.count == 1)
    assertControlEvents(delivered)
    assert(dispatch(kVK_F20, .keyUp, at: 3.3) == nil && actions == [.controlDown, .controlUp] && delivered.count == 2)
    assertControlEvents(delivered)

    actions.removeAll()
    assert(dispatch(kVK_F20, .keyDown, at: 4) == nil)
    secureInput = true
    waitOnMainRunLoop { refreshes == 1 }
    assert(actions.isEmpty && refreshes == 1)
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

    // Active typing and rapid Caps taps within the 1 s cooldown trigger zero IOKit reads.
    reads = 0
    assert(!remapper.isIdle && !remapper.isKeyPressed && !remapper.consumeRecentInput())
    assert(!dispatch(kVK_ANSI_A, .keyDown) && !dispatch(kVK_ANSI_A, .keyUp))
    assert(
        reads == 0 && !remapper.isIdle && wakes == 0 && remapper.consumeRecentInput() && !remapper.consumeRecentInput())
    nowNs += 999_999_999
    assert(dispatch(kVK_F20, .keyDown) && dispatch(kVK_F20, .keyUp))
    assert(reads == 0 && actions == [.escape, .escape])

    // Once the 1 s cooldown elapses, initial F20 keyDown verifies synchronously; autorepeat does not.
    actions.removeAll()
    nowNs += 1
    assert(dispatch(kVK_F20, .keyDown) && reads == 1 && remapper.isKeyPressed)
    nowNs += 2_000_000_000
    assert(dispatch(kVK_F20, .keyDown, autorepeat: true) && reads == 1)
    assert(!remapper.enterIdle() && !remapper.isIdle)
    assert(!dispatch(kVK_ANSI_A, .keyDown) && actions == [.controlDown])
    assert(dispatch(kVK_F20, .keyUp) && actions == [.controlDown, .controlUp] && !remapper.isKeyPressed)

    // Entering Deep Idle performs zero reads and arms needsMappingVerify; ordinary key wakes with zero reads.
    assert(remapper.enterIdle() && remapper.isIdle && !remapper.enterIdle() && reads == 1 && wakes == 0)
    nowNs += 100_000_000
    assert(!dispatch(kVK_ANSI_A, .keyDown) && reads == 1 && !remapper.isIdle && wakes == 1)
    assert(remapper.consumeRecentInput())
    // First F20 keyDown after Deep Idle verifies synchronously even within the 1 s cooldown.
    actions.removeAll()
    assert(dispatch(kVK_F20, .keyDown) && reads == 2)
    assert(dispatch(kVK_F20, .keyUp) && actions == [.escape, .escape])

    // Hold after Deep Idle recreates the hold timer and promotes cleanly.
    assert(remapper.enterIdle() && remapper.isIdle)
    actions.removeAll()
    nowNs += 100_000_000
    assert(dispatch(kVK_F20, .keyDown) && reads == 3 && !remapper.isIdle && wakes == 2)
    waitOnMainRunLoop { actions == [.controlDown] }
    assert(actions == [.controlDown])
    assert(dispatch(kVK_F20, .keyUp) && actions == [.controlDown, .controlUp])

    // On-demand verifyMapping() checks immediately without waking Deep Idle and refreshes cooldown.
    assert(remapper.enterIdle() && remapper.isIdle)
    nowNs += 100_000_000
    try remapper.verifyMapping()
    assert(reads == 4 && remapper.isIdle && wakes == 2)
    actions.removeAll()
    nowNs += 100_000_000
    assert(dispatch(kVK_F20, .keyDown) && reads == 4 && !remapper.isIdle && wakes == 3)
    assert(dispatch(kVK_F20, .keyUp) && actions == [.escape, .escape])

    // Competing edits during Deep Idle are caught by verifyMapping() and synchronously on F20 keyDown.
    assert(remapper.enterIdle() && remapper.isIdle)
    current = []
    expectMappingError { try remapper.verifyMapping() }
    assert(reads == 5 && remapper.isIdle)
    current = [owned]
    try remapper.verifyMapping()
    assert(reads == 6 && remapper.isIdle)
    assert(!dispatch(kVK_ANSI_A, .keyDown) && !remapper.isIdle && wakes == 4)
    assert(remapper.enterIdle() && remapper.isIdle)
    current = []
    nowNs += 100_000_000
    assert(!dispatch(kVK_ANSI_A, .keyDown) && !remapper.isIdle && wakes == 5 && reads == 6)
    assert(!dispatch(kVK_F20, .keyDown) && reads == 7)
    waitOnMainRunLoop { errors == 1 }
    assert(errors == 1 && !remapper.enterIdle())
    try remapper.stop()

    // Competing edits during active typing are caught once the 1 s cooldown elapses.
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
    assert(activeRemapper.handle(proxy: nil, type: .keyDown, event: activeA)?.takeUnretainedValue() === activeA)
    current = []
    nowNs += 1_000_000_000
    let conflictDown = keyboardEvent(kVK_F20, type: .keyDown)
    assert(
        activeRemapper.handle(proxy: nil, type: .keyDown, event: conflictDown)?.takeUnretainedValue() === conflictDown)
    assert(reads == 1 && actions.isEmpty)
    waitOnMainRunLoop { errors == 1 }
    assert(errors == 1)
    try activeRemapper.stop()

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
            assert(error == nil)
            tapRefreshes += 1
        }
        let ev = keyboardEvent(kVK_F20, type: .keyDown)
        assert(tapRemapper.handle(proxy: nil, type: tapDisabled, event: ev)?.takeUnretainedValue() === ev)
        assert(actions == [.controlUp] && tapDelivered.count == 1)
        assertControlEvents(tapDelivered)
        waitOnMainRunLoop { tapRefreshes == 1 }
        assert(tapRefreshes == 1)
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
    assert(reads == 0)
    let skippedActive = try remapper.verifyMappingIfNeeded()
    assert(skippedActive && reads == 0)
    current = []
    nowNs += 1
    expectMappingError { _ = try remapper.verifyMappingIfNeeded() }
    assert(reads == 1)
    current = [owned]
    let verifiedAfterFix = try remapper.verifyMappingIfNeeded()
    assert(verifiedAfterFix && reads == 2)
    nowNs += 1_000_000_000
    let throttledAgain = try remapper.verifyMappingIfNeeded()
    assert(throttledAgain && reads == 2)

    // Waking from Deep Idle on an ordinary key triggers verifyMappingIfNeeded() immediately even within 10 s.
    assert(remapper.enterIdle() && remapper.isIdle && tapStates == [true])
    let ordinaryKey = keyboardEvent(kVK_ANSI_A, type: .keyDown)
    assert(remapper.handle(proxy: nil, type: .keyDown, event: ordinaryKey)?.takeUnretainedValue() === ordinaryKey)
    assert(!remapper.isIdle)
    waitOnMainRunLoop { tapStates == [true, false] }
    assert(tapStates == [true, false])
    nowNs += 100_000_000
    let verifiedAfterWake = try remapper.verifyMappingIfNeeded()
    assert(verifiedAfterWake && reads == 3)
    nowNs += 100_000_000
    let skippedAfterWake = try remapper.verifyMappingIfNeeded()
    assert(skippedAfterWake && reads == 3)

    // .tapDisabledByTimeout rearms idleMouseTap off-callback only when idle & armed; never suspends keyboard tap.
    let mouseDown = CGEvent(
        mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left)!
    tapStates.removeAll()
    assert(remapper.enterIdle() && tapStates == [true])
    assert(remapper.handleIdleMouse(type: .tapDisabledByTimeout, event: mouseDown)?.takeUnretainedValue() === mouseDown)
    waitOnMainRunLoop { tapStates == [true, true] }
    assert(tapStates == [true, true] && suspends == 0 && remapper.isIdle)

    // .tapDisabledByUserInput is never overridden and never suspends keyboard tap.
    tapStates.removeAll()
    assert(
        remapper.handleIdleMouse(type: .tapDisabledByUserInput, event: mouseDown)?.takeUnretainedValue() === mouseDown)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    assert(tapStates.isEmpty && suspends == 0 && remapper.isIdle)

    // Left-click disarms idleMouseTap immediately so a subsequent timeout does not rearm during probe.
    assert(remapper.handleIdleMouse(type: .leftMouseDown, event: mouseDown)?.takeUnretainedValue() === mouseDown)
    assert(remapper.handleIdleMouse(type: .tapDisabledByTimeout, event: mouseDown)?.takeUnretainedValue() === mouseDown)
    waitOnMainRunLoop { mouseWakes == 1 }
    assert(mouseWakes == 1 && tapStates == [false] && remapper.isIdle)
    // Timeout while disarmed during idleMouseProbe does not rearm until rearmIdleMouseTap().
    assert(remapper.handleIdleMouse(type: .tapDisabledByTimeout, event: mouseDown)?.takeUnretainedValue() === mouseDown)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    assert(tapStates == [false])
    remapper.rearmIdleMouseTap()
    assert(tapStates == [false, true])

    // Queued timeout rearm does not re-enable idleMouseTap if disarmed or woken before the block runs.
    tapStates.removeAll()
    assert(remapper.handleIdleMouse(type: .tapDisabledByTimeout, event: mouseDown)?.takeUnretainedValue() === mouseDown)
    remapper.disableIdleMouseTap()
    assert(tapStates == [false])
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    assert(tapStates == [false])
    remapper.rearmIdleMouseTap()
    assert(tapStates == [false, true])

    // stop() synchronously disables idleMouseTap BEFORE mapping.restore(), even if restore() throws.
    tapStates.removeAll()
    failWrite = true
    do {
        _ = try remapper.stop()
        assertionFailure("Expected restore failure")
    } catch is SimulatedRestoreFailure {}
    assert(tapDisabledBeforeRestore && tapStates == [false] && !remapper.isIdle)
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
            assert(subRemapper.enterIdle() && subTapStates == [true])
            subTapStates.removeAll()
            // Queue a timeout rearm right before suspendInput() to ensure suspendInput() suppresses it.
            assert(
                subRemapper.handleIdleMouse(type: .tapDisabledByTimeout, event: mouseDown)?.takeUnretainedValue()
                    === mouseDown)
        }
        let disabledEv = keyboardEvent(kVK_F20, type: .keyDown)
        assert(
            subRemapper.handle(proxy: nil, type: .tapDisabledByTimeout, event: disabledEv)?.takeUnretainedValue()
                === disabledEv)
        waitOnMainRunLoop { subSuspends == 1 && subTapStates == [false] }
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
        assert(subSuspends == 1 && subTapStates == [false] && !subRemapper.isIdle)
        try subRemapper.stop()
    }
}

private func assertControlEvents(_ events: [CGEvent]) {
    assert(
        events.allSatisfy {
            $0.type == .flagsChanged && $0.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Control)
        })
}
