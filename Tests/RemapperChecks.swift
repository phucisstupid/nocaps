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
    try withTestDirectory("held-mouse", checkHeldMouseTap)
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
    assert(dispatch(kVK_F20, .keyDown, at: 1) == nil)
    let chord = dispatch(kVK_ANSI_A, .keyDown, at: 1.01, flags: .maskShift)!
    let expectedControlFlags: CGEventFlags = [.maskControl, CGEventFlags(rawValue: 1)]
    assert(
        actions == [.controlDown] && delivered.count == 1
            && chord.flags == [.maskShift, .maskControl, CGEventFlags(rawValue: 1)]
            && delivered[0].flags == [.maskShift, .maskControl, CGEventFlags(rawValue: 1)])
    assertControlEvents(delivered)
    assert(dispatch(kVK_F20, .keyUp, at: 1.03) == nil && actions == [.controlDown, .controlUp] && delivered.count == 2)
    assert(delivered[1].flags == [])
    assertControlEvents(delivered)

    // Releasing synthetic Control preserves physically held Right Control.
    actions.removeAll()
    delivered.removeAll()
    let rightControl: CGEventFlags = [.maskControl, CGEventFlags(rawValue: 0x2000)]
    physicalFlags = rightControl
    assert(dispatch(kVK_F20, .keyDown, at: 1.5) == nil)
    _ = dispatch(kVK_ANSI_C, .keyDown, at: 1.51, flags: rightControl)
    assert(dispatch(kVK_F20, .keyUp, at: 1.52, flags: rightControl) == nil)
    assert(actions == [.controlDown, .controlUp] && delivered.count == 2 && delivered[1].flags == rightControl)
    assertControlEvents(delivered)
    physicalFlags = []

    // Tap emits marked Escape with triggering cursor location; autorepeat does not promote.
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
                    && $0.getIntegerValueField(.eventSourceUserData) == KeyRemapper.marker
                    && $0.location == CGPoint(x: 111, y: 222) && $0.flags == .maskShift
            })

    // Long tap released after holdDelay before hold timer fires emits controlTap (.controlDown + .controlUp).
    actions.removeAll()
    delivered.removeAll()
    assert(dispatch(kVK_F20, .keyDown, at: 2.5) == nil)
    assert(dispatch(kVK_F20, .keyUp, at: 2.5 + KeyBehavior.holdDelay, flags: .maskShift) == nil)
    assert(actions == [.controlDown, .controlUp] && delivered.count == 2)
    assert(delivered[0].flags == expectedControlFlags.union(.maskShift) && delivered[1].flags == [])
    assertControlEvents(delivered)

    // Rollover keyUp, rollover autorepeat keyDown, modifier-up, and own synthetic events while pending do not promote;
    // non-repeat keyDown and modifier-down do.
    actions.removeAll()
    delivered.removeAll()
    assert(dispatch(kVK_F20, .keyDown, at: 2.8) == nil)
    let rolloverUp = dispatch(kVK_ANSI_A, .keyUp, at: 2.81)!
    assert(actions.isEmpty && rolloverUp.flags == [])
    let rolloverRepeat = dispatch(kVK_Delete, .keyDown, at: 2.812, autorepeat: true)!
    assert(actions.isEmpty && rolloverRepeat.flags == [])
    let shiftUp = dispatch(kVK_Shift, .flagsChanged, at: 2.815, flags: [])!
    assert(actions.isEmpty && shiftUp.flags == [])
    let selfEscape = keyboardEvent(kVK_Escape, type: .keyDown, at: 2.82)
    selfEscape.setIntegerValueField(.eventSourceUserData, value: KeyRemapper.marker)
    assert(remapper.handle(proxy: nil, type: .keyDown, event: selfEscape)?.takeUnretainedValue() === selfEscape)
    assert(actions.isEmpty)
    let selfCtrl = keyboardEvent(kVK_Control, type: .flagsChanged, flags: expectedControlFlags, at: 2.825)
    selfCtrl.setIntegerValueField(.eventSourceUserData, value: KeyRemapper.marker)
    assert(remapper.handle(proxy: nil, type: .flagsChanged, event: selfCtrl)?.takeUnretainedValue() === selfCtrl)
    assert(actions.isEmpty)
    let shiftDownFlags: CGEventFlags = [.maskShift, CGEventFlags(rawValue: 0x2)]
    let shiftDown = dispatch(kVK_Shift, .flagsChanged, at: 2.83, flags: shiftDownFlags)!
    assert(
        actions == [.controlDown] && delivered.count == 1
            && shiftDown.flags == shiftDownFlags.union(expectedControlFlags))
    assertControlEvents(delivered)
    // Autorepeat keyDown while already holding Control still receives Control flags.
    let heldRepeat = dispatch(kVK_ANSI_N, .keyDown, at: 2.84, autorepeat: true)!
    assert(heldRepeat.flags == expectedControlFlags)
    assert(dispatch(kVK_F20, .keyUp, at: 2.85) == nil && actions == [.controlDown, .controlUp])

    // Tapping Caps Lock while a repeating key fires autorepeat still emits Escape cleanly.
    actions.removeAll()
    delivered.removeAll()
    assert(dispatch(kVK_F20, .keyDown, at: 2.86, flags: .maskSecondaryFn) == nil)
    let repeatDuringTap = dispatch(kVK_ANSI_J, .keyDown, at: 2.87, autorepeat: true)!
    assert(actions.isEmpty && repeatDuringTap.flags == [])
    assert(dispatch(kVK_F20, .keyUp, at: 2.88, flags: [.maskSecondaryFn, .maskShift]) == nil)
    assert(
        actions == [.escape, .escape] && delivered.count == 2
            && delivered.allSatisfy { $0.flags == .maskShift })

    // Physical Fn held during Caps Lock tap preserves .maskSecondaryFn on synthetic Escape.
    actions.removeAll()
    delivered.removeAll()
    physicalFlags = .maskSecondaryFn
    assert(dispatch(kVK_F20, .keyDown, at: 2.885, flags: .maskSecondaryFn) == nil)
    assert(dispatch(kVK_F20, .keyUp, at: 2.888, flags: .maskSecondaryFn) == nil)
    assert(
        actions == [.escape, .escape] && delivered.count == 2
            && delivered.allSatisfy { $0.flags == .maskSecondaryFn })
    physicalFlags = []

    // Long tap (.controlTap) strips F20's automatic .maskSecondaryFn from synthetic .controlDown.
    actions.removeAll()
    delivered.removeAll()
    assert(dispatch(kVK_F20, .keyDown, at: 2.89, flags: .maskSecondaryFn) == nil)
    assert(
        dispatch(kVK_F20, .keyUp, at: 2.89 + KeyBehavior.holdDelay, flags: [.maskSecondaryFn, .maskShift]) == nil)
    assert(
        actions == [.controlDown, .controlUp] && delivered.count == 2
            && delivered[0].flags == expectedControlFlags.union(.maskShift)
            && delivered[1].flags == [])
    assertControlEvents(delivered)

    // Arrow/numpad chords strip .maskSecondaryFn/.maskNumericPad/.maskHelp from synthetic .controlDown
    // while keeping them on the forwarded key event.
    actions.removeAll()
    delivered.removeAll()
    let arrowFlags: CGEventFlags = [.maskSecondaryFn, .maskNumericPad, .maskShift]
    assert(dispatch(kVK_F20, .keyDown, at: 2.895, flags: .maskSecondaryFn) == nil)
    let forwardedArrow = dispatch(kVK_LeftArrow, .keyDown, at: 2.896, flags: arrowFlags)!
    assert(
        actions == [.controlDown] && delivered.count == 1
            && delivered[0].flags == expectedControlFlags.union(.maskShift)
            && forwardedArrow.flags == arrowFlags.union(expectedControlFlags))
    assertControlEvents(delivered)
    assert(dispatch(kVK_F20, .keyUp, at: 2.897, flags: .maskSecondaryFn) == nil)

    actions.removeAll()
    delivered.removeAll()
    let keypadFlags: CGEventFlags = [.maskNumericPad, .maskHelp]
    assert(dispatch(kVK_F20, .keyDown, at: 2.898) == nil)
    let forwardedKeypad = dispatch(kVK_ANSI_Keypad5, .keyDown, at: 2.899, flags: keypadFlags)!
    assert(
        actions == [.controlDown] && delivered.count == 1
            && delivered[0].flags == expectedControlFlags
            && forwardedKeypad.flags == keypadFlags.union(expectedControlFlags))
    assertControlEvents(delivered)
    assert(dispatch(kVK_F20, .keyUp, at: 2.8995) == nil)

    // Physical Fn modifier press preserves .maskSecondaryFn on synthetic .controlDown.
    actions.removeAll()
    delivered.removeAll()
    physicalFlags = .maskSecondaryFn
    assert(dispatch(kVK_F20, .keyDown, at: 2.8996) == nil)
    let forwardedFn = dispatch(kVK_Function, .flagsChanged, at: 2.8997, flags: .maskSecondaryFn)!
    assert(
        actions == [.controlDown] && delivered.count == 1
            && delivered[0].flags == expectedControlFlags.union(.maskSecondaryFn)
            && forwardedFn.flags == expectedControlFlags.union(.maskSecondaryFn))
    assertControlEvents(delivered)
    assert(dispatch(kVK_F20, .keyUp, at: 2.8998) == nil)
    physicalFlags = []

    // Overlapping dual-keyboard Caps presses stay held until the final release.
    actions.removeAll()
    delivered.removeAll()
    assert(dispatch(kVK_F20, .keyDown, at: 2.9) == nil)
    assert(dispatch(kVK_F20, .keyDown, at: 2.91) == nil)
    assert(dispatch(kVK_F20, .keyUp, at: 2.92) == nil && actions.isEmpty && remapper.isKeyPressed)
    assert(dispatch(kVK_F20, .keyUp, at: 2.93) == nil && actions == [.escape, .escape] && !remapper.isKeyPressed)

    // Hold timer promotes repeatedly across consecutive holds (reusing timer), and carries physical flags.
    for holdIndex in 0..<2 {
        actions.removeAll()
        delivered.removeAll()
        physicalFlags = .maskShift
        assert(dispatch(kVK_F20, .keyDown, at: 3.0 + Double(holdIndex)) == nil)
        waitOnMainRunLoop { actions == [.controlDown] }
        assert(
            actions == [.controlDown] && delivered.count == 1
                && delivered[0].flags == expectedControlFlags.union(.maskShift))
        assertControlEvents(delivered)
        physicalFlags = []
        assert(
            dispatch(kVK_F20, .keyUp, at: 3.3 + Double(holdIndex)) == nil
                && actions == [.controlDown, .controlUp] && delivered.count == 2 && delivered[1].flags == [])
        assertControlEvents(delivered)
    }

    // Secure Input while holding Control releases synthetic Control, suspends cleanly, and forwards event.
    actions.removeAll()
    delivered.removeAll()
    assert(dispatch(kVK_F20, .keyDown, at: 5) == nil)
    _ = dispatch(kVK_ANSI_A, .keyDown, at: 5.01)
    assert(actions == [.controlDown])
    secureInput = true
    let forwardedDuringSecure = dispatch(kVK_ANSI_B, .keyDown, at: 5.02)
    assert(forwardedDuringSecure != nil && actions == [.controlDown, .controlUp] && !remapper.isKeyPressed)
    waitOnMainRunLoop { refreshes == 1 }
    assert(refreshes == 1)

    // Secure Input during pending hold suspends cleanly without emitting Control.
    secureInput = false
    actions.removeAll()
    let pendingRemapper = KeyRemapper(
        mapping: mapping, eventCollector: { a, _ in actions.append(a) },
        acceptingInput: true, secureInputEnabled: { secureInput }, physicalFlags: { physicalFlags })
    var pendingRefreshes = 0
    pendingRemapper.onInputSuspended = { _ in pendingRefreshes += 1 }
    try pendingRemapper.updateSession(isActive: true)
    assert(
        pendingRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 6)) == nil)
    secureInput = true
    waitOnMainRunLoop { pendingRefreshes == 1 }
    assert(actions.isEmpty && pendingRefreshes == 1)
}

private func mouseEvent(
    _ type: CGEventType, button: CGMouseButton = .left, at location: CGPoint = CGPoint(x: 40, y: 80),
    flags: CGEventFlags = []
) -> CGEvent {
    let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location, mouseButton: button)!
    event.flags = flags
    return event
}

private func scrollEvent(flags: CGEventFlags = [], at location: CGPoint = CGPoint(x: 55, y: 75)) -> CGEvent {
    let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 12, wheel2: 0, wheel3: 0)!
    event.location = location
    event.flags = flags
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
    assert(
        remapper.handleHeldMouse(proxy: nil, type: .leftMouseDown, event: idleClick)?.takeUnretainedValue()
            === idleClick)
    assert(idleClick.flags == [] && heldTapStates.isEmpty && actions.isEmpty)
    assert(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 1.01)) == nil)
    assert(heldTapStates.isEmpty)

    // Entering idle leaves heldMouseTap untouched/disabled.
    assert(remapper.enterIdle() && remapper.isIdle && heldTapStates.isEmpty)
    assert(
        remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_ANSI_A, type: .keyDown, at: 1.02)) != nil)
    assert(!remapper.isIdle && heldTapStates.isEmpty)

    // Pressing F20 enables heldMouseTap; overlapping F20 press keeps it enabled until the final release.
    assert(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 2.0)) == nil)
    assert(heldTapStates == [true])
    assert(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 2.01)) == nil)
    assert(heldTapStates == [true])
    assert(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 2.02)) == nil)
    assert(heldTapStates == [true] && remapper.isKeyPressed)
    assert(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 2.03)) == nil)
    assert(heldTapStates == [true, false] && !remapper.isKeyPressed && actions == [.escape, .escape])

    // Rollover mouse drag/up while pending do not promote or add Control flags; Caps release still emits Escape.
    actions.removeAll()
    delivered.removeAll()
    heldTapStates.removeAll()
    assert(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 3.0)) == nil)
    for (type, button): (CGEventType, CGMouseButton) in [
        (.leftMouseDragged, .left), (.leftMouseUp, .left),
        (.rightMouseDragged, .right), (.rightMouseUp, .right),
        (.otherMouseDragged, .center), (.otherMouseUp, .center),
    ] {
        let ev = mouseEvent(type, button: button)
        assert(remapper.handleHeldMouse(proxy: nil, type: type, event: ev)?.takeUnretainedValue() === ev)
        assert(actions.isEmpty && ev.flags == [])
    }
    assert(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 3.05)) == nil)
    assert(actions == [.escape, .escape] && heldTapStates == [true, false])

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
        assert(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: t)) == nil)
        let downLoc = CGPoint(x: 120 + index, y: 240 + index)
        let downEv = mouseEvent(chord.0, button: chord.3, at: downLoc, flags: [.maskShift, .maskNumericPad])
        assert(remapper.handleHeldMouse(proxy: nil, type: chord.0, event: downEv)?.takeUnretainedValue() === downEv)
        assert(
            actions == [.controlDown] && delivered.count == 1
                && delivered[0].flags == expectedControlFlags.union(.maskShift)
                && delivered[0].location == downLoc
                && downEv.flags == CGEventFlags([.maskShift, .maskNumericPad]).union(expectedControlFlags))
        assertControlEvents(delivered)
        let dragEv = mouseEvent(chord.1, button: chord.3, flags: .maskShift)
        assert(remapper.handleHeldMouse(proxy: nil, type: chord.1, event: dragEv)?.takeUnretainedValue() === dragEv)
        assert(dragEv.flags == expectedControlFlags.union(.maskShift) && actions == [.controlDown])
        let upEv = mouseEvent(chord.2, button: chord.3)
        assert(remapper.handleHeldMouse(proxy: nil, type: chord.2, event: upEv)?.takeUnretainedValue() === upEv)
        assert(upEv.flags == expectedControlFlags && actions == [.controlDown])
        assert(
            remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: t + 0.05)) == nil)
        assert(actions == [.controlDown, .controlUp] && heldTapStates == [true, false])
    }

    // ScrollWheel while pending promotes immediately and ORs Control onto scroll events.
    actions.removeAll()
    delivered.removeAll()
    heldTapStates.removeAll()
    assert(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 8.0)) == nil)
    let scroll1 = scrollEvent(flags: .maskAlternate, at: CGPoint(x: 90, y: 110))
    assert(remapper.handleHeldMouse(proxy: nil, type: .scrollWheel, event: scroll1)?.takeUnretainedValue() === scroll1)
    assert(
        actions == [.controlDown] && delivered.count == 1
            && delivered[0].flags == expectedControlFlags.union(.maskAlternate)
            && delivered[0].location == CGPoint(x: 90, y: 110)
            && scroll1.flags == expectedControlFlags.union(.maskAlternate))
    assertControlEvents(delivered)
    let scroll2 = scrollEvent()
    assert(remapper.handleHeldMouse(proxy: nil, type: .scrollWheel, event: scroll2)?.takeUnretainedValue() === scroll2)
    assert(scroll2.flags == expectedControlFlags && actions == [.controlDown])
    assert(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 8.05)) == nil)
    assert(actions == [.controlDown, .controlUp] && heldTapStates == [true, false])

    // heldMouseTap timeout rearms off-callback while held without suspending keyboard remapping; userInput ignored.
    actions.removeAll()
    delivered.removeAll()
    heldTapStates.removeAll()
    suspends = 0
    assert(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 9.0)) == nil)
    assert(heldTapStates == [true])
    let timeoutEv = mouseEvent(.leftMouseDown)
    assert(
        remapper.handleHeldMouse(proxy: nil, type: .tapDisabledByTimeout, event: timeoutEv)?.takeUnretainedValue()
            === timeoutEv)
    waitOnMainRunLoop { heldTapStates == [true, true] }
    assert(heldTapStates == [true, true] && suspends == 0 && remapper.isKeyPressed)
    assert(
        remapper.handleHeldMouse(proxy: nil, type: .tapDisabledByUserInput, event: timeoutEv)?.takeUnretainedValue()
            === timeoutEv)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    assert(heldTapStates == [true, true] && suspends == 0)

    // Queued timeout rearm is suppressed if Caps Lock is released before the run loop block executes.
    heldTapStates.removeAll()
    assert(
        remapper.handleHeldMouse(proxy: nil, type: .tapDisabledByTimeout, event: timeoutEv)?.takeUnretainedValue()
            === timeoutEv)
    assert(remapper.handle(proxy: nil, type: .keyUp, event: keyboardEvent(kVK_F20, type: .keyUp, at: 9.05)) == nil)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    assert(heldTapStates == [false] && suspends == 0)

    // Secure Input arriving inside handleHeldMouse releases Control, suspends cleanly, and disables heldMouseTap async.
    actions.removeAll()
    delivered.removeAll()
    heldTapStates.removeAll()
    suspends = 0
    assert(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 10.0)) == nil)
    let promoteClick = mouseEvent(.leftMouseDown)
    _ = remapper.handleHeldMouse(proxy: nil, type: .leftMouseDown, event: promoteClick)
    assert(actions == [.controlDown] && heldTapStates == [true])
    secureInput = true
    let secureClick = mouseEvent(.leftMouseDragged)
    assert(
        remapper.handleHeldMouse(proxy: nil, type: .leftMouseDragged, event: secureClick)?.takeUnretainedValue()
            === secureClick)
    assert(secureClick.flags == [] && actions == [.controlDown, .controlUp] && !remapper.isKeyPressed)
    waitOnMainRunLoop { suspends == 1 && heldTapStates == [true, false] }
    assert(suspends == 1 && heldTapStates == [true, false])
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
    assert(
        stopRemapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown, at: 11.0)) == nil)
    _ = stopRemapper.handleHeldMouse(proxy: nil, type: .leftMouseDown, event: mouseEvent(.leftMouseDown))
    assert(heldTapStates == [true] && actions == [.controlDown])
    failRestore = true
    do {
        _ = try stopRemapper.stop()
        assertionFailure("Expected restore failure")
    } catch is SimulatedRestoreFailure {}
    assert(disabledBeforeRestore && heldTapStates == [true, false] && actions == [.controlDown, .controlUp])
    failRestore = false
    try stopRemapper.stop()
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
    assert(!remapper.isIdle && !remapper.isKeyPressed && !remapper.consumeRecentInput())
    assert(!dispatch(kVK_ANSI_A, .keyDown) && !dispatch(kVK_ANSI_A, .keyUp))
    assert(
        reads == 0 && !remapper.isIdle && wakes == 0 && remapper.consumeRecentInput() && !remapper.consumeRecentInput())
    nowNs += KeyRemapper.activeVerifyIntervalNanoseconds - 1
    assert(dispatch(kVK_F20, .keyDown) && dispatch(kVK_F20, .keyUp))
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    assert(reads == 0 && actions == [.escape, .escape])

    // Once the 10 s interval elapses, initial F20 keyDown verifies OFF-callback (zero sync reads); autorepeat does not.
    actions.removeAll()
    nowNs += 1
    assert(dispatch(kVK_F20, .keyDown) && reads == 0 && remapper.isKeyPressed)
    waitOnMainRunLoop { reads == 1 }
    assert(reads == 1 && remapper.isKeyPressed)
    nowNs += KeyRemapper.activeVerifyIntervalNanoseconds + 1
    assert(dispatch(kVK_F20, .keyDown, autorepeat: true) && reads == 1)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    assert(reads == 1)
    assert(!remapper.enterIdle() && !remapper.isIdle)
    assert(!dispatch(kVK_ANSI_A, .keyDown) && actions == [.controlDown])
    assert(dispatch(kVK_F20, .keyUp) && actions == [.controlDown, .controlUp] && !remapper.isKeyPressed)

    // Entering Deep Idle performs zero reads and arms needsMappingVerify; ordinary key wakes with zero reads.
    assert(remapper.enterIdle() && remapper.isIdle && !remapper.enterIdle() && reads == 1 && wakes == 0)
    nowNs += 100_000_000
    assert(!dispatch(kVK_ANSI_A, .keyDown) && reads == 1 && !remapper.isIdle && wakes == 1)
    assert(remapper.consumeRecentInput())
    // First F20 keyDown after Deep Idle schedules off-callback verification even within the 10 s interval.
    actions.removeAll()
    assert(dispatch(kVK_F20, .keyDown) && reads == 1)
    waitOnMainRunLoop { reads == 2 }
    assert(reads == 2)
    assert(dispatch(kVK_F20, .keyUp) && actions == [.escape, .escape])

    // Queued off-callback verification skips duplicate IOKit read if verifyMapping() already ran first.
    assert(remapper.enterIdle() && remapper.isIdle)
    actions.removeAll()
    nowNs += 100_000_000
    assert(dispatch(kVK_F20, .keyDown) && reads == 2 && !remapper.isIdle && wakes == 2)
    try remapper.verifyMapping()
    assert(reads == 3)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    assert(reads == 3)
    assert(dispatch(kVK_F20, .keyUp) && actions == [.escape, .escape])

    // Hold after Deep Idle recreates the hold timer and promotes cleanly.
    assert(remapper.enterIdle() && remapper.isIdle)
    actions.removeAll()
    nowNs += 100_000_000
    assert(dispatch(kVK_F20, .keyDown) && reads == 3 && !remapper.isIdle && wakes == 3)
    waitOnMainRunLoop { actions == [.controlDown] && reads == 4 }
    assert(actions == [.controlDown] && reads == 4)
    assert(dispatch(kVK_F20, .keyUp) && actions == [.controlDown, .controlUp])

    // On-demand verifyMapping() checks immediately without waking Deep Idle and refreshes cooldown.
    assert(remapper.enterIdle() && remapper.isIdle)
    nowNs += 100_000_000
    try remapper.verifyMapping()
    assert(reads == 5 && remapper.isIdle && wakes == 3)
    actions.removeAll()
    nowNs += 100_000_000
    assert(dispatch(kVK_F20, .keyDown) && reads == 5 && !remapper.isIdle && wakes == 4)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    assert(reads == 5)
    assert(dispatch(kVK_F20, .keyUp) && actions == [.escape, .escape])

    // Competing edits during Deep Idle are caught by verifyMapping() and off-callback on F20 keyDown.
    assert(remapper.enterIdle() && remapper.isIdle)
    current = []
    expectMappingError { try remapper.verifyMapping() }
    assert(reads == 6 && remapper.isIdle)
    current = [owned]
    try remapper.verifyMapping()
    assert(reads == 7 && remapper.isIdle)
    assert(!dispatch(kVK_ANSI_A, .keyDown) && !remapper.isIdle && wakes == 5)
    assert(remapper.enterIdle() && remapper.isIdle)
    current = []
    actions.removeAll()
    nowNs += 100_000_000
    assert(!dispatch(kVK_ANSI_A, .keyDown) && !remapper.isIdle && wakes == 6 && reads == 7)
    assert(dispatch(kVK_F20, .keyDown) && reads == 7)
    waitOnMainRunLoop { errors == 1 }
    assert(reads == 8 && errors == 1 && actions.isEmpty && !remapper.isKeyPressed && !remapper.enterIdle())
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
    assert(activeRemapper.handle(proxy: nil, type: .keyDown, event: activeA)?.takeUnretainedValue() === activeA)
    current = []
    nowNs += KeyRemapper.activeVerifyIntervalNanoseconds
    let conflictDown = keyboardEvent(kVK_F20, type: .keyDown)
    assert(activeRemapper.handle(proxy: nil, type: .keyDown, event: conflictDown) == nil)
    assert(reads == 0)
    waitOnMainRunLoop { errors == 1 }
    assert(reads == 1 && errors == 1 && actions.isEmpty && !activeRemapper.isKeyPressed)
    try activeRemapper.stop()

    // start() refuses to activate when Caps Lock is already toggled on.
    let capsOnRemapper = KeyRemapper(
        mapping: mapping, physicalFlags: { .maskAlphaShift })
    try capsOnRemapper.updateSession(isActive: true)
    do {
        _ = try capsOnRemapper.start()
        assertionFailure("Expected Caps Lock on error")
    } catch let error as NoCapsError {
        assert(error.errorDescription == "Turn Caps Lock off before enabling NoCaps.")
    }
    assert(!capsOnRemapper.isRunning && !capsOnRemapper.hasEventTap)

    // Stale queued onInputSuspended callback is suppressed if stop() runs before the run loop drains.
    var staleSuspends = 0
    let staleSuspendRemapper = KeyRemapper(
        mapping: mapping, acceptingInput: true, secureInputEnabled: { false })
    try staleSuspendRemapper.updateSession(isActive: true)
    staleSuspendRemapper.onInputSuspended = { _ in staleSuspends += 1 }
    let disabledBeforeStop = keyboardEvent(kVK_F20, type: .keyDown)
    assert(
        staleSuspendRemapper.handle(proxy: nil, type: .tapDisabledByTimeout, event: disabledBeforeStop)?
            .takeUnretainedValue() === disabledBeforeStop)
    try staleSuspendRemapper.stop()
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    assert(staleSuspends == 0)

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

    // Stale left-click wake block is ignored if remapper wakes and re-enters idle before the block runs.
    tapStates.removeAll()
    mouseWakes = 0
    assert(remapper.handleIdleMouse(type: .leftMouseDown, event: mouseDown)?.takeUnretainedValue() === mouseDown)
    let wakeKey = keyboardEvent(kVK_ANSI_A, type: .keyDown)
    assert(remapper.handle(proxy: nil, type: .keyDown, event: wakeKey)?.takeUnretainedValue() === wakeKey)
    assert(!remapper.isIdle && remapper.enterIdle() && remapper.isIdle && tapStates == [true])
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    assert(tapStates == [true] && mouseWakes == 0 && remapper.isIdle)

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
            $0.type == .flagsChanged
                && $0.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Control)
                && $0.getIntegerValueField(.eventSourceUserData) == KeyRemapper.marker
        })
}
