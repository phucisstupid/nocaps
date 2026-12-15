import AppKit
import Carbon

func runKeyRemapperChecks() throws {
    let source = CGEventSource(stateID: .privateState)
    let syntheticControl: CGEventFlags = [.maskControl, CGEventFlags(rawValue: 1)]
    let chordFlags = syntheticControl.union(.maskShift)
    let marker: Int64 = 0x4E6F_4361_7073

    func capture(
        _ action: KeyAction, flags: CGEventFlags,
        physicalFlags: () -> CGEventFlags = {
            assertionFailure("Unexpected read of physical flags")
            return []
        }
    ) -> [CGEvent] {
        var events: [CGEvent] = []
        KeyRemapper.emitEvents(for: action, flags: flags, physicalFlags: physicalFlags, source: source) {
            events.append($0)
        }
        return events
    }

    func checkControl(_ events: [CGEvent], flags: CGEventFlags) {
        assert(events.count == 1 && events[0].type == .flagsChanged)
        assert(events[0].getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Control))
        assert(events[0].flags == flags)
        assert(events[0].getIntegerValueField(.eventSourceUserData) == marker)
    }

    checkControl(capture(.controlDown, flags: .maskShift), flags: chordFlags)

    for physical in [
        CGEventFlags(), .maskShift,
        [.maskShift, .maskControl, CGEventFlags(rawValue: 1)],
        [.maskShift, .maskControl, CGEventFlags(rawValue: 0x2000)],
    ] {
        var reads = 0
        let up = capture(.controlUp, flags: chordFlags) {
            reads += 1
            return physical
        }
        assert(reads == 1)
        checkControl(up, flags: physical)
    }

    let escape = capture(.escape, flags: [.maskShift, .maskAlternate])
    assert(escape.map(\.type) == [.keyDown, .keyUp])
    for event in escape {
        assert(event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape))
        assert(event.flags == [.maskShift, .maskAlternate])
        assert(event.getIntegerValueField(.eventSourceUserData) == marker)
    }
    print("In-memory synthetic events passed")
    try withTestDirectory("dispatch", checkEventDispatch)
    try withTestDirectory("idle", checkIdleMappingChecks)
    try withTestDirectory("control-cleanup", checkControlCleanup)
}

private func checkIdleMappingChecks(in directory: URL) throws {
    var current: [KeyboardMapping.Entry] = []
    var reads = 0
    let keyboard = KeyboardMapping.Keyboard(
        id: "idle",
        readProperty: {
            reads += 1
            return current as CFArray
        },
        writeMappings: { current = $0 })
    let mapping = KeyboardMapping(
        journalURL: directory.appendingPathComponent("mapping.plist"), keyboards: { [keyboard] })
    _ = try mapping.apply()
    var actions: [KeyAction] = []
    let remapper = KeyRemapper(
        mapping: mapping, eventCollector: { action, _ in actions.append(action) },
        acceptingInput: true, secureInputEnabled: { false })
    try remapper.updateSession(isActive: true)
    var failures = 0
    remapper.onInputSuspended = { error in
        assert(error is NoCapsError)
        failures += 1
    }
    func tick(_ count: Int = 1) throws {
        for _ in 0..<count { try remapper.verifyMapping() }
    }
    func dispatch(_ key: Int, _ type: CGEventType) -> Bool {
        let event = keyboardEvent(key, type: type)
        return remapper.handle(proxy: nil, type: type, event: event) == nil
    }

    reads = 0
    var idleWakes = 0
    remapper.onWakeFromIdle = { idleWakes += 1 }
    assert(!remapper.isIdle)
    try tick(60)
    assert(reads == 6 && remapper.isIdle && idleWakes == 0)
    // Backing off to 10-second idle ticks verifies once per wake and keeps idle mode until input arrives.
    try remapper.verifyMapping(afterIdleInterval: true)
    assert(reads == 7 && remapper.isIdle && idleWakes == 0)
    // Pressing an ordinary key wakes the safety timer once while keeping synchronous Caps verification armed.
    assert(!dispatch(kVK_ANSI_A, .keyDown) && reads == 7 && !remapper.isIdle && idleWakes == 1)
    assert(!dispatch(kVK_ANSI_A, .keyUp) && reads == 7 && idleWakes == 1)
    assert(dispatch(kVK_F20, .keyDown) && reads == 8 && !remapper.isIdle && idleWakes == 1)
    assert(dispatch(kVK_F20, .keyUp) && actions == [.escape, .escape])
    actions = []
    try remapper.verifyMapping(afterIdleInterval: true)
    assert(reads == 9 && !remapper.isIdle)

    // The first Caps press after an idle gap checks the property before consuming the key.
    try tick(2)
    assert(reads == 9 && !remapper.isIdle)
    assert(dispatch(kVK_F20, .keyDown) && reads == 10)
    assert(!dispatch(kVK_ANSI_A, .keyDown) && actions == [.controlDown])
    try tick(3)
    assert(reads == 13)
    assert(dispatch(kVK_F20, .keyUp) && actions == [.controlDown, .controlUp])
    // An idle interval retires the timer and enters idle mode. The next tap must still work and check synchronously.
    try tick(11)
    assert(reads == 15 && remapper.isIdle)
    actions = []
    assert(dispatch(kVK_F20, .keyDown) && reads == 16 && !remapper.isIdle && idleWakes == 2)
    assert(dispatch(kVK_F20, .keyUp) && actions == [.escape, .escape])
    // A real hold after idle must also fire and promote cleanly once the timer is recreated.
    try tick(11)
    assert(remapper.isIdle)
    actions = []
    assert(dispatch(kVK_F20, .keyDown) && !remapper.isIdle && idleWakes == 3)
    waitOnMainRunLoop { actions == [.controlDown] }
    assert(actions == [.controlDown])
    assert(dispatch(kVK_F20, .keyUp) && actions == [.controlDown, .controlUp])
    try tick(2)
    assert(reads == 20)

    // A competing edit during idle (even right after a 10s idle wake and ordinary typing) must pass F20 through and suspend.
    try tick(10)
    assert(remapper.isIdle)
    let readsBeforeConflict = reads
    current = []
    assert(!dispatch(kVK_ANSI_A, .keyDown) && reads == readsBeforeConflict && !remapper.isIdle && idleWakes == 4)
    assert(!dispatch(kVK_F20, .keyDown) && reads == readsBeforeConflict + 1)
    assert(!dispatch(kVK_F20, .keyUp) && reads == readsBeforeConflict + 1)
    waitOnMainRunLoop { failures == 1 }
    assert(failures == 1 && actions == [.controlDown, .controlUp])
    try remapper.stop()
    assert(current.isEmpty)
    print("Idle checks: bounded scans, typing, held Control, and conflict before the first Caps press passed")
}

func keyboardEvent(
    _ key: Int, type: CGEventType, flags: CGEventFlags = [], at time: TimeInterval = 0, autorepeat: Bool = false
) -> CGEvent {
    guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: type == .keyDown) else {
        fatalError("Could not create an in-memory keyboard event")
    }
    event.type = type
    event.flags = flags
    event.timestamp = UInt64(time * 1_000_000_000)
    event.setIntegerValueField(.keyboardEventAutorepeat, value: autorepeat ? 1 : 0)
    return event
}

private func checkEventDispatch(in directory: URL) throws {
    let mapping = KeyboardMapping(journalURL: directory.appendingPathComponent("mapping.plist"), keyboards: { [] })
    var actions: [KeyAction] = []
    var delivered: [CGEvent] = []
    var secureInput = false
    var secureInputReads = 0
    let remapper = KeyRemapper(
        mapping: mapping,
        eventCollector: {
            actions.append($0)
            delivered.append($1)
        }, acceptingInput: true,
        secureInputEnabled: {
            secureInputReads += 1
            return secureInput
        }
    )
    try remapper.updateSession(isActive: true)
    func dispatch(
        _ key: Int, _ type: CGEventType, at time: TimeInterval = 0, flags: CGEventFlags = [], autorepeat: Bool = false
    ) -> CGEvent? {
        let input = keyboardEvent(key, type: type, flags: flags, at: time, autorepeat: autorepeat)
        if let returned = remapper.handle(proxy: nil, type: type, event: input)?.takeUnretainedValue() {
            delivered.append(returned)
            return returned
        }
        return nil
    }

    // Idle events pass through without polling Secure Input, except for the reserved key.
    assert(dispatch(kVK_ANSI_A, .keyDown, flags: .maskShift)?.flags == .maskShift)
    assert(dispatch(kVK_ANSI_A, .keyUp) != nil)
    assert(dispatch(kVK_F20, .flagsChanged) != nil)
    assert(secureInputReads == 0)
    assert(dispatch(kVK_F20, .keyUp) == nil && secureInputReads == 1)
    delivered.removeAll()

    // Control-down must precede the chord, including chords shorter than the hold delay.
    assert(dispatch(kVK_F20, .keyDown, at: 1) == nil)
    assert(actions.isEmpty && delivered.isEmpty)
    let chord = dispatch(kVK_ANSI_A, .keyDown, at: 1.01, flags: .maskShift)!
    assert(actions == [.controlDown])
    assert(delivered.map(\.type) == [.flagsChanged, .keyDown])
    assert(delivered.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [Int64(kVK_Control), Int64(kVK_ANSI_A)])
    assert(chord.flags == [.maskShift, .maskControl, CGEventFlags(rawValue: 1)])
    let repeated = dispatch(kVK_ANSI_A, .keyDown, at: 1.015, flags: chord.flags, autorepeat: true)
    assert(repeated?.flags == chord.flags && actions == [.controlDown])
    assert(dispatch(kVK_ANSI_A, .keyUp, at: 1.02)!.flags.contains(.maskControl))
    for key in [kVK_Control, kVK_RightControl] {
        let release = dispatch(key, .flagsChanged, at: 1.02, flags: .maskShift)
        assert(release?.flags == chord.flags)
    }
    assert(dispatch(kVK_F20, .keyUp, at: 1.03) == nil)
    assert(actions == [.controlDown, .controlUp])
    assert(delivered.last!.type == .flagsChanged)
    assert(!dispatch(kVK_ANSI_A, .keyDown, at: 1.04)!.flags.contains(.maskControl))

    // Autorepeat and a modifier release leave the Caps tap pending.
    actions.removeAll()
    delivered.removeAll()
    assert(dispatch(kVK_F20, .keyDown, at: 2) == nil)
    assert(dispatch(kVK_F20, .keyDown, at: 2.01, autorepeat: true) == nil)
    let rightShiftHeld: CGEventFlags = [.maskShift, CGEventFlags(rawValue: 0x4)]
    assert(dispatch(kVK_Shift, .flagsChanged, at: 2.01, flags: rightShiftHeld)?.flags == rightShiftHeld)
    assert(actions.isEmpty)
    delivered.removeAll()
    assert(dispatch(kVK_F20, .keyUp, at: 2.02, flags: [.maskShift, .maskAlternate]) == nil)
    assert(actions == [.escape, .escape])
    assert(delivered.map(\.type) == [.keyDown, .keyUp])
    assert(delivered.allSatisfy { $0.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape) })
    assert(delivered.allSatisfy { $0.flags == [.maskShift, .maskAlternate] })

    // A long press released before its timer callback still posts both Control transitions in order.
    actions.removeAll()
    delivered.removeAll()
    assert(dispatch(kVK_F20, .keyDown, at: 2.5) == nil)
    assert(dispatch(kVK_F20, .keyUp, at: 2.8) == nil)
    assert(actions == [.controlDown, .controlUp])
    assert(delivered.map(\.type) == [.flagsChanged, .flagsChanged])

    for alreadyHolding in [false, true] {
        actions.removeAll()
        delivered.removeAll()
        assert(dispatch(kVK_F20, .keyDown, at: 3) == nil)
        if alreadyHolding {
            assert(dispatch(kVK_ANSI_A, .keyDown, at: 3.01)!.flags.contains(.maskControl))
        }
        assert(dispatch(kVK_F20, .keyDown, at: 3.02) == nil)
        assert(dispatch(kVK_F20, .keyUp, at: 3.03) == nil)
        assert(actions == (alreadyHolding ? [.controlDown] : []))
        assert(dispatch(kVK_ANSI_A, .keyDown, at: 3.04)!.flags.contains(.maskControl))
        assert(actions == [.controlDown])
        assert(dispatch(kVK_F20, .keyUp, at: 3.05) == nil)
        assert(actions == [.controlDown, .controlUp])
    }

    // Rapid taps and chords disarm the timer. No delayed callback should even poll Secure Input.
    actions.removeAll()
    for _ in 0..<10 {
        assert(dispatch(kVK_F20, .keyDown, at: 3.1) == nil)
        assert(dispatch(kVK_F20, .keyUp, at: 3.11) == nil)
    }
    assert(actions == Array(repeating: .escape, count: 20))
    let readsAfterTaps = secureInputReads
    RunLoop.main.run(until: Date(timeIntervalSinceNow: KeyBehavior.holdDelay + 0.05))
    assert(secureInputReads == readsAfterTaps && actions.count == 20)

    // Releasing either overlapping key must leave the original hold timer running.
    actions.removeAll()
    assert(dispatch(kVK_F20, .keyDown, at: 4) == nil)
    assert(dispatch(kVK_F20, .keyDown, at: 4.01) == nil)
    assert(dispatch(kVK_F20, .keyUp, at: 4.02) == nil)
    waitOnMainRunLoop { actions == [.controlDown] }
    assert(actions == [.controlDown])
    assert(dispatch(kVK_F20, .keyUp, at: 4.3) == nil)
    assert(actions == [.controlDown, .controlUp])

    // A one-shot that actually fired must be replaced on the next hold.
    actions.removeAll()
    assert(dispatch(kVK_F20, .keyDown, at: 4.4) == nil)
    waitOnMainRunLoop { actions == [.controlDown] }
    assert(actions == [.controlDown])
    assert(dispatch(kVK_F20, .keyUp, at: 4.7) == nil)
    assert(actions == [.controlDown, .controlUp])

    // Synthetic events generated by NoCaps must pass straight through without polling Secure Input or promoting.
    actions.removeAll()
    var syntheticEvents: [CGEvent] = []
    let synthSource = CGEventSource(stateID: .privateState)
    for action in [KeyAction.escape, .controlDown, .controlUp] {
        KeyRemapper.emitEvents(
            for: action, flags: action == .escape ? .maskShift : [], physicalFlags: { [] }, source: synthSource,
            emit: { syntheticEvents.append($0) })
    }
    assert(dispatch(kVK_F20, .keyDown, at: 4.8) == nil)
    let readsBeforeSynthetic = secureInputReads
    for synthetic in syntheticEvents {
        let returned = remapper.handle(proxy: nil, type: synthetic.type, event: synthetic)?.takeUnretainedValue()
        assert(returned === synthetic)
    }
    assert(secureInputReads == readsBeforeSynthetic && actions.isEmpty)
    assert(dispatch(kVK_F20, .keyUp, at: 4.85) == nil)
    assert(actions == [.escape, .escape])

    // Cached template copies must carry the triggering event's live cursor location across cursor moves.
    for point in [CGPoint(x: 111, y: 222), CGPoint(x: 777, y: 333)] {
        actions.removeAll()
        delivered.removeAll()
        let tapDown = keyboardEvent(kVK_F20, type: .keyDown, at: 4.9)
        let tapUp = keyboardEvent(kVK_F20, type: .keyUp, at: 4.91)
        tapDown.location = point
        tapUp.location = point
        assert(remapper.handle(proxy: nil, type: .keyDown, event: tapDown) == nil)
        assert(remapper.handle(proxy: nil, type: .keyUp, event: tapUp) == nil)
        assert(actions == [.escape, .escape] && delivered.count == 2)
        assert(delivered.allSatisfy { $0.location == point })

        actions.removeAll()
        delivered.removeAll()
        let chordDown = keyboardEvent(kVK_F20, type: .keyDown, at: 4.92)
        let chordKey = keyboardEvent(kVK_ANSI_A, type: .keyDown, at: 4.93)
        let chordUp = keyboardEvent(kVK_F20, type: .keyUp, at: 4.94)
        let releasePoint = CGPoint(x: point.x + 15, y: point.y + 25)
        chordDown.location = point
        chordKey.location = point
        chordUp.location = releasePoint
        assert(remapper.handle(proxy: nil, type: .keyDown, event: chordDown) == nil)
        assert(remapper.handle(proxy: nil, type: .keyDown, event: chordKey) != nil)
        assert(remapper.handle(proxy: nil, type: .keyUp, event: chordUp) == nil)
        assert(actions == [.controlDown, .controlUp] && delivered.count == 2)
        assert(delivered[0].location == point && delivered[1].location == releasePoint)
    }

    // Cancellation releases overlapping holds once and drops all pending releases.
    actions.removeAll()
    assert(dispatch(kVK_F20, .keyDown, at: 5) == nil)
    assert(dispatch(kVK_F20, .keyDown, at: 5.01) == nil)
    assert(dispatch(kVK_ANSI_A, .keyDown, at: 5.02)!.flags.contains(.maskControl))
    secureInput = true
    assert(!dispatch(kVK_ANSI_A, .keyDown, at: 5.03)!.flags.contains(.maskControl))
    assert(actions == [.controlDown, .controlUp])
    secureInput = false
    assert(dispatch(kVK_F20, .keyUp, at: 5.04) != nil)
    assert(dispatch(kVK_F20, .keyUp, at: 5.05) != nil)
    try remapper.stop()
    assert(actions == [.controlDown, .controlUp])

    // Secure Input can begin between key-down and the hold deadline, with no intervening key events.
    actions.removeAll()
    var refreshes = 0
    let pending = KeyRemapper(
        mapping: mapping, eventCollector: { action, _ in actions.append(action) },
        acceptingInput: true, secureInputEnabled: { secureInput })
    pending.onInputSuspended = { error in
        assert(error == nil)
        refreshes += 1
    }
    let down = keyboardEvent(kVK_F20, type: .keyDown)
    assert(pending.handle(proxy: nil, type: .keyDown, event: down) == nil)
    secureInput = true
    waitOnMainRunLoop { refreshes == 1 }
    assert(actions.isEmpty && refreshes == 1)
    secureInput = false
    let up = keyboardEvent(kVK_F20, type: .keyUp)
    assert(pending.handle(proxy: nil, type: .keyUp, event: up)?.takeUnretainedValue() === up)
    assert(actions.isEmpty)
    print("Keyboard dispatch: fast chords, taps, autorepeat, overlapping presses, hold timer, and cancellation passed")
}

private struct SimulatedRestoreFailure: Error {}

private func checkControlCleanup(in directory: URL) throws {
    let files = FileManager.default
    var held = KeyBehavior()
    held.press(at: 0)
    assert(held.promote() == .one(.controlDown))
    let caps: KeyboardMapping.Entry = [
        KeyboardMapping.sourceKey: KeyboardMapping.capsUsage,
        KeyboardMapping.destinationKey: 0x7_0000_0004,
    ]

    func checkRelease(_ action: KeyAction, _ event: CGEvent) {
        assert(action == .controlUp)
        assert(event.type == .flagsChanged)
        assert(event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Control))
    }

    for failRestore in [false, true] {
        let journalURL = directory.appendingPathComponent("restore-\(failRestore).plist")
        var actions: [KeyAction] = []
        var current = [caps]
        var restoring = false
        var readFailure = failRestore
        let keyboard = KeyboardMapping.Keyboard(
            id: "test",
            readProperty: {
                if restoring {
                    assert(actions == [.controlUp])
                    if readFailure { throw SimulatedRestoreFailure() }
                }
                return current as CFArray
            },
            writeMappings: {
                if restoring { assert(actions == [.controlUp]) }
                current = $0
            }
        )
        let mapping = KeyboardMapping(journalURL: journalURL, keyboards: { [keyboard] })
        _ = try mapping.apply()
        let remapper = KeyRemapper(
            mapping: mapping, behavior: held,
            eventCollector: {
                checkRelease($0, $1)
                actions.append($0)
            }
        )
        try remapper.updateSession(isActive: true)
        restoring = true
        if failRestore {
            do {
                try remapper.stop()
                assertionFailure("Expected restoration to fail after Control was released")
            } catch is SimulatedRestoreFailure {}
            assert(files.fileExists(atPath: journalURL.path))
        } else {
            try remapper.stop()
        }
        assert(actions == [.controlUp])
        readFailure = false
        try remapper.stop()
        assert(actions == [.controlUp])
        assert(current == [caps])
        assert(!files.fileExists(atPath: journalURL.path))
    }

    for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
        var actions: [KeyAction] = []
        var refreshes = 0
        let mapping = KeyboardMapping(journalURL: directory.appendingPathComponent("disabled.plist"), keyboards: { [] })
        let remapper = KeyRemapper(
            mapping: mapping, behavior: held,
            eventCollector: {
                checkRelease($0, $1)
                actions.append($0)
            }
        )
        try remapper.updateSession(isActive: true)
        remapper.onInputSuspended = { error in
            assert(error == nil)
            refreshes += 1
        }
        let event = keyboardEvent(kVK_F20, type: .keyDown)
        let returned = remapper.handle(proxy: nil, type: type, event: event)
        assert(returned?.takeUnretainedValue() === event)
        assert(actions == [.controlUp])
        _ = remapper.handle(proxy: nil, type: type, event: event)
        waitOnMainRunLoop { refreshes == 1 }
        assert(refreshes == 1)
        try remapper.stop()
        assert(actions == [.controlUp])
    }
    print("Control cleanup: stop before restore, failed restore, and both tap-disabled paths passed")
}

private func waitOnMainRunLoop(timeout: TimeInterval = 2, until condition: () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: timeout)
    while !condition(), Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
    }
}
