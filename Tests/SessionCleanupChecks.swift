import CoreGraphics
import Foundation

private struct SessionRestoreReadbackFailure: Error {}

func checkConsoleSession() {
    let key = kCGSessionOnConsoleKey as String
    assert(KeyRemapper.isConsoleSession([key: true] as CFDictionary))
    let inactive: [CFDictionary?] = [
        [key: false] as CFDictionary, nil, [:] as CFDictionary, [key: "unknown"] as CFDictionary,
        [key: 1] as CFDictionary,
    ]
    assert(inactive.allSatisfy { !KeyRemapper.isConsoleSession($0) })
    print("Console session: active, inactive, missing, and invalid state passed")
}

func checkInactiveSessionCleanup(in directory: URL) throws {
    let files = FileManager.default
    let journalA = directory.appendingPathComponent("a.plist")
    let journalB = directory.appendingPathComponent("b.plist")
    let source = KeyboardMapping.sourceKey
    let destination = KeyboardMapping.destinationKey
    let capsA: KeyboardMapping.Entry = [source: KeyboardMapping.capsUsage, destination: 0x7_0000_0004]
    let capsB: KeyboardMapping.Entry = [source: KeyboardMapping.capsUsage, destination: 0x7_0000_0005]
    let unrelated: KeyboardMapping.Entry = [source: 0x7_0000_00E3, destination: 0x7_0000_00E0]
    let owned: KeyboardMapping.Entry = [source: KeyboardMapping.capsUsage, destination: KeyboardMapping.reservedUsage]
    var current = [capsA, unrelated]
    var readsA = 0
    var writesA = 0
    var failAfterRestoreWrite = false
    var actions: [KeyAction] = []
    let keyboardA = KeyboardMapping.Keyboard(
        id: "shared",
        readProperty: {
            readsA += 1
            return current as CFArray
        },
        writeMappings: {
            writesA += 1
            current = $0
            if failAfterRestoreWrite {
                assert(actions == [.controlUp])
                throw SessionRestoreReadbackFailure()
            }
        }
    )
    let mappingA = KeyboardMapping(journalURL: journalA, keyboards: { [keyboardA] })
    let keyboardB = KeyboardMapping.Keyboard(
        id: "shared", readProperty: { current as CFArray }, writeMappings: { current = $0 })
    let mappingB = KeyboardMapping(journalURL: journalB, keyboards: { [keyboardB] })
    var held = KeyBehavior()
    held.press(at: 0)
    _ = held.promote()
    let remapper = KeyRemapper(
        mapping: mappingA, behavior: held, eventCollector: { action, _ in actions.append(action) })
    try remapper.updateSession(isActive: true)
    _ = try mappingA.apply()

    // A changed the property, but a persistent readback failure leaves its recovery journal behind.
    failAfterRestoreWrite = true
    do {
        try remapper.updateSession(isActive: false)
        assertionFailure("Expected restoration readback to fail")
    } catch is SessionRestoreReadbackFailure {}
    assert(actions == [.controlUp] && current == [unrelated, capsA])
    assert(files.fileExists(atPath: journalA.path))
    current = [unrelated, capsB]
    _ = try mappingB.apply()
    let savedA = try Data(contentsOf: journalA)
    let savedB = try Data(contentsOf: journalB)
    let readsBefore = readsA
    let writesBefore = writesA

    // Topology refreshes, duplicate suspension, quit, and inactive startup share the same gate.
    try remapper.updateSession(isActive: false)
    let stopped = try remapper.stop()
    var inactiveActions: [KeyAction] = []
    let inactiveLaunch = KeyRemapper(
        mapping: mappingA, behavior: held, eventCollector: { action, _ in inactiveActions.append(action) }
    )
    let inactiveStopped = try inactiveLaunch.stop()
    do {
        _ = try inactiveLaunch.start()
        assertionFailure("An inactive session must not start a keyboard event tap")
    } catch is NoCapsError {}
    assert(!stopped && !inactiveStopped)
    assert(inactiveActions == [.controlUp])
    assert(current == [unrelated, owned] && actions == [.controlUp])
    assert(readsA == readsBefore && writesA == writesBefore)
    let unchangedA = try Data(contentsOf: journalA)
    let unchangedB = try Data(contentsOf: journalB)
    assert(unchangedA == savedA && unchangedB == savedB)
    try mappingB.verify()

    try mappingB.restore()
    try remapper.updateSession(isActive: true)
    let activeRecovered = try remapper.stop()
    assert(activeRecovered && current == [unrelated, capsB])
    assert(!files.fileExists(atPath: journalA.path) && !files.fileExists(atPath: journalB.path))
    assert(writesA == writesBefore && actions == [.controlUp])
    print("Session cleanup: failed readback, inactive retries, shared keyboard ownership, and reactivation passed")
}
