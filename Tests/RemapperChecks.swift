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
        acceptingInput: true, secureInputEnabled: { false })
    try remapper.updateSession(isActive: true)
    remapper.onInputSuspended = { error in if error is NoCapsError { errors += 1 } }
    remapper.onWakeFromIdle = { wakes += 1 }

    reads = 0
    for _ in 0..<10 { try remapper.verifyMapping() }
    assert(reads == 1 && !remapper.isIdle && wakes == 0)
    try remapper.verifyMapping()
    assert(reads == 2 && remapper.isIdle && wakes == 0)
    try remapper.verifyMapping(afterIdleInterval: true)
    assert(reads == 3 && remapper.isIdle)

    // Ordinary key wakes timer once; competing edit during idle is caught synchronously on Caps press.
    current = []
    assert(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_ANSI_A, type: .keyDown)) != nil)
    assert(!remapper.isIdle && wakes == 1 && reads == 3)
    assert(remapper.handle(proxy: nil, type: .keyDown, event: keyboardEvent(kVK_F20, type: .keyDown)) != nil)
    assert(reads == 4)
    waitOnMainRunLoop { errors == 1 }
    assert(errors == 1)

    // Tap-disabled releases held Control and notifies once.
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
    assert(tapRemapper.handle(proxy: nil, type: .tapDisabledByTimeout, event: ev)?.takeUnretainedValue() === ev)
    assert(actions == [.controlUp] && tapDelivered.count == 1)
    assertControlEvents(tapDelivered)
    waitOnMainRunLoop { tapRefreshes == 1 }
    assert(tapRefreshes == 1)
}

private func assertControlEvents(_ events: [CGEvent]) {
    assert(
        events.allSatisfy {
            $0.type == .flagsChanged && $0.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Control)
        })
}
