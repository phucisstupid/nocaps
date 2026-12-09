import AppKit
import Carbon

func runKeyRemapperChecks() throws {
    let source = CGEventSource(stateID: .privateState)
    let syntheticControl: CGEventFlags = [.maskControl, CGEventFlags(rawValue: 1)]
    let chordFlags = syntheticControl.union(.maskShift)
    let marker: Int64 = 0x4E6F_4361_7073

    func event(_ key: Int, type: CGEventType, flags: CGEventFlags) -> CGEvent {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: true) else {
            fatalError("Could not create an in-memory keyboard event")
        }
        event.type = type
        event.flags = flags
        return event
    }

    let chord = event(kVK_ANSI_A, type: .keyDown, flags: .maskShift)
    KeyRemapper.applyControl(to: chord, holdingControl: false)
    assert(chord.flags == .maskShift)
    KeyRemapper.applyControl(to: chord, holdingControl: true)
    assert(chord.flags == chordFlags)

    for key in [kVK_Control, kVK_RightControl] {
        let release = event(key, type: .flagsChanged, flags: .maskShift)
        assert(!KeyRemapper.isModifierDown(release))
        KeyRemapper.applyControl(to: release, holdingControl: true)
        assert(release.flags == chordFlags)
    }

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
    print("Control flag preservation and in-memory synthetic events passed")
    try withTestDirectory("control-cleanup", checkControlCleanup)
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
            readMappings: {
                if restoring {
                    assert(actions == [.controlUp])
                    if readFailure { throw SimulatedRestoreFailure() }
                }
                return current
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
        remapper.onAccessChanged = { refreshes += 1 }
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F20), keyDown: true) else {
            fatalError("Could not create an in-memory tap-disabled event")
        }
        let returned = remapper.handle(proxy: nil, type: type, event: event)
        assert(returned?.takeUnretainedValue() === event)
        assert(actions == [.controlUp])
        _ = remapper.handle(proxy: nil, type: type, event: event)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        assert(refreshes == 1)
        try remapper.stop()
        assert(actions == [.controlUp])
    }
    print("Control cleanup: stop before restore, failed restore, and both tap-disabled paths passed")
}
