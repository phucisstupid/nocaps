import AppKit
import Carbon
import Foundation

private struct SimulatedFailure: Error {}

func withTestDirectory(_ name: String, _ body: (URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nocaps-\(name)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try body(directory)
}

func expectMappingError(_ body: () throws -> Void) {
    do {
        try body()
        assertionFailure("Expected NoCapsError")
    } catch is NoCapsError {} catch {
        assertionFailure("Unexpected error: \(error)")
    }
}

private func checkKeyBehavior() {
    var key = KeyBehavior()
    assert(!key.isPressed && !key.isPending && !key.isHoldingControl)
    assert(key.release(at: 0) == .none && key.promote() == .none)

    // Tap emits Escape; threshold or longer emits controlTap.
    assert(key.press(at: 0) && key.isPressed && key.isPending)
    assert(key.release(at: 0.05) == .one(.escape) && !key.isPressed)
    assert(key.press(at: 0) && key.release(at: KeyBehavior.holdDelay) == .controlTap)
    assert(key.press(atNanoseconds: 1_000_000_000))
    assert(key.release(atNanoseconds: 1_000_000_000 + KeyBehavior.holdDelayNanoseconds - 1) == .one(.escape))
    assert(key.press(atNanoseconds: 500_000_000) && key.release(atNanoseconds: 100_000_000) == .one(.escape))
    assert(key.press(atNanoseconds: UInt64.max - 10) && key.release(atNanoseconds: UInt64.max) == .one(.escape))

    // Promotion, overlapping presses, and cancellation.
    assert(key.press(at: 0) && key.promote() == .one(.controlDown) && key.isHoldingControl)
    assert(key.promote() == .none && !key.press(at: 0.1) && key.release(at: 0.15) == .none)
    assert(key.release(at: 0.2) == .one(.controlUp) && !key.isPressed)
    assert(key.press(at: 0) && !key.press(at: 0.01) && key.promote() == .one(.controlDown))
    assert(key.reset() == .one(.controlUp) && !key.isPressed && key.reset() == .none)
}

private func checkKeyboardMapping(in directory: URL) throws {
    let src = KeyboardMapping.sourceKey
    let dst = KeyboardMapping.destinationKey
    let caps: KeyboardMapping.Entry = [src: KeyboardMapping.capsUsage, dst: 0x7_0000_0004, "vendor": UInt64.max]
    let unrelated: KeyboardMapping.Entry = [src: 0x7_0000_00E3, dst: 0x7_0000_00E0]
    let owned: KeyboardMapping.Entry = [src: KeyboardMapping.capsUsage, dst: KeyboardMapping.reservedUsage]

    // Install, restore, conflict, and validation checks.
    let installed = try KeyboardMapping.installing(in: [caps, unrelated])
    let restored = try KeyboardMapping.restoring(in: [unrelated, owned], originalCaps: [caps])
    let keptDuplicates = try KeyboardMapping.restoring(in: [owned, unrelated, owned], originalCaps: [])
    assert(installed == [unrelated, owned])
    assert(restored == [unrelated, caps])
    assert(keptDuplicates == [owned, unrelated, owned])
    try KeyboardMapping.verify(property: [unrelated, owned] as CFArray)
    let decoded = try KeyboardMapping.decodeMappings([owned, caps] as CFArray)
    assert(decoded == [owned, caps])

    // Reject nil, empty, non-array, F20 conflicts, duplicates, invalid values, and non-string keys.
    expectMappingError { try KeyboardMapping.verify(property: nil) }
    expectMappingError { try KeyboardMapping.verify(property: [] as CFArray) }
    expectMappingError { try KeyboardMapping.verify(property: owned as CFDictionary) }
    expectMappingError { try KeyboardMapping.verify(property: [owned, owned] as CFArray) }
    expectMappingError {
        try KeyboardMapping.verify(property: [owned, [src: KeyboardMapping.reservedUsage, dst: 2]] as CFArray)
    }
    for bad: Any in [false, -1, 1.5, "1", NSNull()] {
        let entry: [String: Any] = [src: 1, dst: 2, "vendor": bad]
        expectMappingError { try KeyboardMapping.verify(property: [owned, entry] as CFArray) }
        expectMappingError { _ = try KeyboardMapping.decodeMappings([owned, entry] as CFArray) }
    }
    // Malformed multi-key Caps/reserved entry must fail as unreadable first.
    let badCaps: [String: Any] = [src: KeyboardMapping.capsUsage, dst: KeyboardMapping.reservedUsage, "vendor": "bad"]
    do {
        try KeyboardMapping.verify(property: [owned, badCaps] as CFArray)
        assertionFailure("Expected unreadable error")
    } catch let error as NoCapsError {
        assert(error.errorDescription?.contains("unreadable") == true)
    }
    let badKey = NSMutableDictionary(dictionary: [dst: 2])
    badKey.setObject(NSNumber(value: 1), forKey: NSNumber(value: 42))
    expectMappingError { try KeyboardMapping.verify(property: [owned, badKey] as CFArray) }

    // UTF-16 CFString keys and boundary UInt64 values round-trip through property lists.
    let utf16Src = CFStringCreateWithCharacters(kCFAllocatorDefault, Array(src.utf16), src.utf16.count)!
    let utf16Dst = CFStringCreateWithCharacters(kCFAllocatorDefault, Array(dst.utf16), dst.utf16.count)!
    let utf16Owned = NSMutableDictionary()
    utf16Owned.setObject(NSNumber(value: KeyboardMapping.capsUsage), forKey: utf16Src as NSString)
    utf16Owned.setObject(NSNumber(value: KeyboardMapping.reservedUsage), forKey: utf16Dst as NSString)
    try KeyboardMapping.verify(property: [utf16Owned] as CFArray)
    let decodedUTF16 = try KeyboardMapping.decodeMappings([utf16Owned] as CFArray)
    assert(decodedUTF16 == [owned])

    // Write-ahead recovery journal, failed-restore retention, and reader lifetime.
    let journalURL = directory.appendingPathComponent("NoCaps/keyboard-mapping.plist")
    var current = ["first": [caps, unrelated], "second": [unrelated]]
    var failSecondRestore = false
    let keyboards = ["first", "second"].map { id in
        KeyboardMapping.Keyboard(
            id: id,
            readProperty: { current[id]! as CFArray },
            writeMappings: { updated in
                assert(FileManager.default.fileExists(atPath: journalURL.path))
                if failSecondRestore && id == "second" { throw SimulatedFailure() }
                current[id] = updated
            })
    }
    let mapping = KeyboardMapping(journalURL: journalURL, keyboards: { keyboards })
    let appliedCount = try mapping.apply()
    assert(appliedCount == 2)
    assert(current == ["first": [unrelated, owned], "second": [unrelated, owned]])
    try mapping.verify()
    failSecondRestore = true
    do {
        try mapping.restore()
        assertionFailure("Expected restore failure")
    } catch is SimulatedFailure {}
    assert(current["first"] == [unrelated, caps] && FileManager.default.fileExists(atPath: journalURL.path))
    failSecondRestore = false
    try mapping.restore()
    assert(current == ["first": [unrelated, caps], "second": [unrelated]])
    assert(!FileManager.default.fileExists(atPath: journalURL.path))

    // Stale boot-session journals are ignored and removed on restore.
    let staleFields: [String: Any] = [
        "bootSession": "00000000-0000-0000-0000-000000000000", "originalCaps": ["first": [caps]],
    ]
    let staleData = try PropertyListSerialization.data(fromPropertyList: staleFields, format: .xml, options: 0)
    try staleData.write(to: journalURL)
    current["first"] = [unrelated, owned]
    let staleRecovery = KeyboardMapping(journalPath: journalURL.path, keyboards: { keyboards })
    try staleRecovery.restore()
    assert(current["first"] == [unrelated, owned])
    assert(!FileManager.default.fileExists(atPath: journalURL.path))

    // Non-regular FIFO journals fail immediately without blocking on open().
    let fifoPath = directory.appendingPathComponent("journal.fifo").path
    assert(mkfifo(fifoPath, 0o600) == 0)
    let fifoMapping = KeyboardMapping(journalPath: fifoPath, keyboards: { keyboards })
    expectMappingError { _ = try fifoMapping.apply() }
    expectMappingError { try fifoMapping.restore() }

    // Empty and corrupt non-plist journals fail apply() and restore() without modifying or deleting the file.
    for corrupt in [Data(), Data("not a plist".utf8)] {
        try corrupt.write(to: journalURL)
        let corruptMapping = KeyboardMapping(journalPath: journalURL.path, keyboards: { keyboards })
        expectMappingError { _ = try corruptMapping.apply() }
        expectMappingError { try corruptMapping.restore() }
        let retained = try Data(contentsOf: journalURL)
        assert(retained == corrupt)
    }
    try FileManager.default.removeItem(at: journalURL)

    // Blocked journal write must abort before touching the keyboard.
    let blockedDir = directory.appendingPathComponent("blocked")
    try Data("x".utf8).write(to: blockedDir)
    let blocked = KeyboardMapping(journalURL: blockedDir.appendingPathComponent("j.plist")) {
        [
            KeyboardMapping.Keyboard(
                id: "b", readProperty: { [caps] as CFArray }, writeMappings: { _ in assertionFailure() })
        ]
    }
    do {
        _ = try blocked.apply()
        assertionFailure("Expected journal persistence failure")
    } catch {}
}

checkKeyBehavior()
checkKeyboardAccess()
try withTestDirectory("mapping", checkKeyboardMapping)
try runKeyRemapperChecks()
print("NoCaps macOS checks: behavior, permissions, mapping recovery, session cleanup, dispatch, and idle passed")
