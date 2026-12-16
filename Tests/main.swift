import AppKit
import Carbon
import Foundation

private struct SimulatedFailure: Error {}

func check(
    _ condition: @autoclosure () -> Bool,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #file,
    line: UInt = #line
) {
    precondition(condition(), message(), file: file, line: line)
}

func failCheck(
    _ message: @autoclosure () -> String = "",
    file: StaticString = #file,
    line: UInt = #line
) -> Never {
    preconditionFailure(message(), file: file, line: line)
}

func withTestDirectory(_ name: String, _ body: (URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nocaps-\(name)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try body(directory)
}

func expectMappingError(_ body: () throws -> Void) {
    do {
        try body()
        failCheck("Expected NoCapsError")
    } catch is NoCapsError {} catch {
        failCheck("Unexpected error: \(error)")
    }
}

private func checkKeyBehavior() {
    var key = KeyBehavior()
    check(!key.isPressed && !key.isPending && !key.isHoldingControl)
    check(key.release(at: 0) == .none && key.promote() == .none)

    // Tap emits Escape; threshold or longer emits controlTap.
    check(key.press(at: 0) && key.isPressed && key.isPending)
    check(key.release(at: 0.05) == .one(.escape) && !key.isPressed)
    check(key.press(at: 0) && key.release(at: KeyBehavior.holdDelay) == .controlTap)
    check(key.press(atNanoseconds: 1_000_000_000))
    check(key.release(atNanoseconds: 1_000_000_000 + KeyBehavior.holdDelayNanoseconds - 1) == .one(.escape))
    check(key.press(atNanoseconds: 500_000_000) && key.release(atNanoseconds: 100_000_000) == .one(.escape))
    check(key.press(atNanoseconds: UInt64.max - 10) && key.release(atNanoseconds: UInt64.max) == .one(.escape))
    check(key.press(at: -1) && key.release(at: .nan) == .one(.escape))
    check(key.press(at: 0) && key.release(at: .infinity) == .one(.escape))

    // Promotion, overlapping presses, and cancellation.
    check(key.press(at: 0) && key.promote() == .one(.controlDown) && key.isHoldingControl)
    check(key.promote() == .none && !key.press(at: 0.1) && key.release(at: 0.15) == .none)
    check(key.release(at: 0.2) == .one(.controlUp) && !key.isPressed)
    check(key.press(at: 0) && !key.press(at: 0.01) && key.promote() == .one(.controlDown))
    check(key.reset() == .one(.controlUp) && !key.isPressed && key.reset() == .none)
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
    check(installed == [unrelated, owned])
    check(restored == [unrelated, caps])
    check(keptDuplicates == [owned, unrelated, owned])
    try KeyboardMapping.verify(property: [unrelated, owned] as CFArray)
    let decoded = try KeyboardMapping.decodeMappings([owned, caps] as CFArray)
    check(decoded == [owned, caps])

    // Reject nil, empty, non-array, F20 conflicts, duplicates, invalid values, and non-string keys.
    do {
        try KeyboardMapping.verify(property: nil)
        failCheck("Expected capsChanged error")
    } catch let error as NoCapsError {
        let message = error.errorDescription ?? ""
        check(message.contains("paused automatically") && !message.contains("Disable NoCaps"))
    }
    expectMappingError { try KeyboardMapping.verify(property: [] as CFArray) }
    expectMappingError { try KeyboardMapping.verify(property: owned as CFDictionary) }
    expectMappingError { try KeyboardMapping.verify(property: [owned, owned] as CFArray) }
    expectMappingError {
        try KeyboardMapping.verify(property: [owned, [src: KeyboardMapping.reservedUsage, dst: 2]] as CFArray)
    }
    for bad: Any in [false, -1, 1.0, 1.5, "1", NSNull()] {
        let entry: [String: Any] = [src: 1, dst: 2, "vendor": bad]
        expectMappingError { try KeyboardMapping.verify(property: [owned, entry] as CFArray) }
        expectMappingError { _ = try KeyboardMapping.decodeMappings([owned, entry] as CFArray) }
    }
    // Malformed multi-key Caps/reserved entry must fail as unreadable first.
    let badCaps: [String: Any] = [src: KeyboardMapping.capsUsage, dst: KeyboardMapping.reservedUsage, "vendor": "bad"]
    do {
        try KeyboardMapping.verify(property: [owned, badCaps] as CFArray)
        failCheck("Expected unreadable error")
    } catch let error as NoCapsError {
        check(error.errorDescription?.contains("unreadable") == true)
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
    check(decodedUTF16 == [owned])

    // Write-ahead recovery journal: batched multi-keyboard fsync, pre-validation, failed-restore retention, and recovery.
    func fileInode(_ path: String) -> UInt64? {
        var st = stat()
        return stat(path, &st) == 0 ? st.st_ino : nil
    }

    let journalURL = directory.appendingPathComponent("NoCaps/keyboard-mapping.plist")
    var current = ["first": [caps, unrelated], "second": [unrelated], "third": [unrelated]]
    var failSecondRestore = false
    var applyJournalInodes: [UInt64] = []
    var restoreWriteIDs: [String] = []
    var restoreJournalInodes: [UInt64] = []
    let keyboards = ["first", "second", "third"].map { id in
        KeyboardMapping.Keyboard(
            id: id,
            readProperty: { current[id]! as CFArray },
            writeMappings: { updated in
                let ino = fileInode(journalURL.path)
                check(ino != nil)
                if updated.contains(where: { $0[dst] == KeyboardMapping.reservedUsage }) {
                    applyJournalInodes.append(ino!)
                } else {
                    restoreWriteIDs.append(id)
                    restoreJournalInodes.append(ino!)
                }
                if failSecondRestore && id == "second" { throw SimulatedFailure() }
                current[id] = updated
            })
    }
    let mapping = KeyboardMapping(journalURL: journalURL, keyboards: { keyboards })
    let appliedCount = try mapping.apply()
    check(appliedCount == 3)
    // All three keyboards share a single batched write-ahead journal write before any HID mutation.
    check(applyJournalInodes.count == 3 && Set(applyJournalInodes).count == 1)
    check(
        current == [
            "first": [unrelated, owned], "second": [unrelated, owned], "third": [unrelated, owned],
        ])
    try mapping.verify()

    // Partial restore writes updated journal once after restoring all healthy keyboards.
    let inodeBeforeRestore = fileInode(journalURL.path)!
    failSecondRestore = true
    do {
        try mapping.restore()
        failCheck("Expected restore failure")
    } catch is SimulatedFailure {}
    check(
        current["first"] == [unrelated, caps] && current["second"] == [unrelated, owned]
            && current["third"] == [unrelated])
    check(restoreJournalInodes == [inodeBeforeRestore, inodeBeforeRestore, inodeBeforeRestore])
    let inodeAfterPartialRestore = fileInode(journalURL.path)
    check(inodeAfterPartialRestore != nil && inodeAfterPartialRestore != inodeBeforeRestore)

    // Retry restores only the remaining keyboard using a fresh instance (verifying UInt64.max plist round-trip too).
    failSecondRestore = false
    restoreWriteIDs.removeAll()
    restoreJournalInodes.removeAll()
    let freshRecovery = KeyboardMapping(journalURL: journalURL, keyboards: { keyboards })
    try freshRecovery.restore()
    check(restoreWriteIDs == ["second"] && restoreJournalInodes == [inodeAfterPartialRestore!])
    check(current == ["first": [unrelated, caps], "second": [unrelated], "third": [unrelated]])
    check(!FileManager.default.fileExists(atPath: journalURL.path))

    // UInt64.max original caps entry round-trips cleanly across a fresh process/instance recovery.
    current = ["first": [caps, unrelated]]
    let roundTripApply = KeyboardMapping(journalURL: journalURL, keyboards: { [keyboards[0]] })
    let roundTripCount = try roundTripApply.apply()
    check(roundTripCount == 1)
    check(current["first"] == [unrelated, owned])
    let roundTripRestore = KeyboardMapping(journalURL: journalURL, keyboards: { [keyboards[0]] })
    try roundTripRestore.restore()
    check(current["first"] == [unrelated, caps] && !FileManager.default.fileExists(atPath: journalURL.path))

    // Pre-validation rejects F20 conflicts across keyboards before writing journal or mutating earlier keyboards.
    var mutatedEarlier = false
    let conflictKeyboards = [
        KeyboardMapping.Keyboard(
            id: "clean", readProperty: { [unrelated] as CFArray },
            writeMappings: { _ in mutatedEarlier = true }),
        KeyboardMapping.Keyboard(
            id: "conflict",
            readProperty: { [[src: KeyboardMapping.reservedUsage, dst: 2]] as CFArray },
            writeMappings: { _ in failCheck("Must not write conflicting keyboard") }),
    ]
    let prevalidate = KeyboardMapping(journalURL: journalURL, keyboards: { conflictKeyboards })
    expectMappingError { _ = try prevalidate.apply() }
    check(!mutatedEarlier && !FileManager.default.fileExists(atPath: journalURL.path))

    // Disconnected keyboard stays in journal on restore without redundant rewrites, and restores on reconnect.
    var detachedCurrent: [String: [KeyboardMapping.Entry]] = ["attached": [caps], "detached": [unrelated]]
    var attachedIDs = ["attached", "detached"]
    let dynamicMapping = KeyboardMapping(journalURL: journalURL) {
        attachedIDs.map { id in
            KeyboardMapping.Keyboard(
                id: id,
                readProperty: { detachedCurrent[id]! as CFArray },
                writeMappings: { detachedCurrent[id] = $0 })
        }
    }
    let dynamicCount = try dynamicMapping.apply()
    check(dynamicCount == 2)
    attachedIDs = ["attached"]
    try dynamicMapping.restore()
    check(detachedCurrent["attached"] == [caps] && detachedCurrent["detached"] == [unrelated, owned])
    let retainedInode = fileInode(journalURL.path)
    check(retainedInode != nil)
    try dynamicMapping.restore()
    check(fileInode(journalURL.path) == retainedInode)
    attachedIDs = ["attached", "detached"]
    try dynamicMapping.restore()
    check(detachedCurrent["detached"] == [unrelated] && !FileManager.default.fileExists(atPath: journalURL.path))

    // Vanished keyboard returning nil during verify() is dropped cleanly and schedules a refresh instead of throwing.
    var verifyProps: [String: CFTypeRef?] = ["builtin": [unrelated] as CFArray, "external": [caps] as CFArray]
    var liveVerifyIDs = ["builtin", "external"]
    var listCalls = 0
    var externalReads = 0
    var topologyCallbacks: [Bool] = []
    var failLiveQuery = false
    let disconnectMapping = KeyboardMapping(journalURL: journalURL) {
        listCalls += 1
        if failLiveQuery { throw SimulatedFailure() }
        return liveVerifyIDs.map { id in
            KeyboardMapping.Keyboard(
                id: id,
                readProperty: {
                    if id == "external" { externalReads += 1 }
                    return verifyProps[id] ?? nil
                },
                writeMappings: { verifyProps[id] = $0 as CFArray })
        }
    }
    disconnectMapping.onKeyboardsChanged = { topologyCallbacks.append($0) }
    let initialApplied = try disconnectMapping.apply()
    check(initialApplied == 2)
    listCalls = 0
    externalReads = 0
    // External keyboard disconnects before IOHIDManager drains: its stale client returns nil and disappears from live list.
    liveVerifyIDs = ["builtin"]
    verifyProps["external"] = nil
    try disconnectMapping.verify()
    check(listCalls == 1 && externalReads == 1)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(topologyCallbacks == [false])
    // Subsequent verify() no longer queries the dropped keyboard and still verifies the remaining attached keyboard.
    try disconnectMapping.verify()
    check(listCalls == 1 && externalReads == 1)
    // Tampering with the still-attached keyboard (cleared to nil or empty) still throws capsChanged.
    verifyProps["builtin"] = nil
    do {
        try disconnectMapping.verify()
        failCheck("Expected capsChanged for still-attached keyboard returning nil")
    } catch let error as NoCapsError {
        check(error.errorDescription?.contains("Another app changed Caps Lock") == true)
    }
    verifyProps["builtin"] = [] as CFArray
    expectMappingError { try disconnectMapping.verify() }
    // Re-apply with both keyboards, then disconnect one while simultaneously tampering with the attached one.
    verifyProps = ["builtin": [unrelated] as CFArray, "external": [caps] as CFArray]
    liveVerifyIDs = ["builtin", "external"]
    try disconnectMapping.restore()
    let reapplied = try disconnectMapping.apply()
    check(reapplied == 2)
    topologyCallbacks.removeAll()
    liveVerifyIDs = ["builtin"]
    verifyProps["external"] = nil
    verifyProps["builtin"] = [] as CFArray
    expectMappingError { try disconnectMapping.verify() }
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(topologyCallbacks.isEmpty)
    // Live-keyboard query failure during verify() propagates instead of falsely treating the keyboard as vanished.
    verifyProps["builtin"] = [unrelated, owned] as CFArray
    failLiveQuery = true
    verifyProps["builtin"] = nil
    do {
        try disconnectMapping.verify()
        failCheck("Expected live query failure")
    } catch is SimulatedFailure {}
    failLiveQuery = false
    // Disconnecting the final remaining keyboard drops cleanly and requests press cancellation (topologyChanged == true).
    liveVerifyIDs = []
    verifyProps["builtin"] = nil
    try disconnectMapping.verify()
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(topologyCallbacks == [true])
    liveVerifyIDs = ["builtin", "external"]
    verifyProps = ["builtin": [unrelated, owned] as CFArray, "external": [owned] as CFArray]
    try disconnectMapping.restore()
    check(!FileManager.default.fileExists(atPath: journalURL.path))

    // Stale boot-session journals are ignored and removed on restore.
    let staleFields: [String: Any] = [
        "bootSession": "00000000-0000-0000-0000-000000000000", "originalCaps": ["first": [caps]],
    ]
    let staleData = try PropertyListSerialization.data(fromPropertyList: staleFields, format: .xml, options: 0)
    try staleData.write(to: journalURL)
    current["first"] = [unrelated, owned]
    let staleRecovery = KeyboardMapping(journalPath: journalURL.path, keyboards: { keyboards })
    try staleRecovery.restore()
    check(current["first"] == [unrelated, owned])
    check(!FileManager.default.fileExists(atPath: journalURL.path))

    // Non-regular FIFO journals fail immediately without blocking on open().
    let fifoPath = directory.appendingPathComponent("journal.fifo").path
    check(mkfifo(fifoPath, 0o600) == 0)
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
        check(retained == corrupt)
    }
    try FileManager.default.removeItem(at: journalURL)

    // Blocked journal write must abort before touching the keyboard.
    let blockedDir = directory.appendingPathComponent("blocked")
    try Data("x".utf8).write(to: blockedDir)
    let blocked = KeyboardMapping(journalURL: blockedDir.appendingPathComponent("j.plist")) {
        [
            KeyboardMapping.Keyboard(
                id: "b", readProperty: { [caps] as CFArray }, writeMappings: { _ in failCheck() })
        ]
    }
    do {
        _ = try blocked.apply()
        failCheck("Expected journal persistence failure")
    } catch {}
}

private func checkKeyboardMonitoring(in directory: URL) throws {
    let src = KeyboardMapping.sourceKey
    let dst = KeyboardMapping.destinationKey
    let unrelated: KeyboardMapping.Entry = [src: 0x7_0000_00E3, dst: 0x7_0000_00E0]
    let journalURL = directory.appendingPathComponent("monitor.plist")

    // Deterministic device-set seeding suppresses initial/duplicate matches while firing on genuine hotplug changes.
    var props: [KeyboardMapping.Entry] = [unrelated]
    var listCalls = 0
    var callbacks: [Bool] = []
    let monitor = KeyboardMapping(journalURL: journalURL) {
        listCalls += 1
        return [
            KeyboardMapping.Keyboard(
                id: "builtin",
                readProperty: { props as CFArray },
                writeMappings: { props = $0 })
        ]
    }
    monitor.onKeyboardsChanged = { callbacks.append($0) }
    let initialApplied = try monitor.apply()
    check(initialApplied == 1)
    listCalls = 0

    monitor.seedMonitor {
        monitor.handleDeviceMatched(101)
        monitor.handleDeviceMatched(202)
        monitor.handleDeviceRemoved(202)
    }
    check(monitor.trackedDevices == [101])
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(callbacks.isEmpty)

    // Initial enumeration matching callback for already-seeded device is ignored without clearing cached readers.
    monitor.handleDeviceMatched(101)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(callbacks.isEmpty && !monitor.hasScheduledServiceCheck)
    try monitor.verify()
    check(listCalls == 0)

    // Genuine hotplug arrival triggers topology refresh and clears cached readers.
    monitor.handleDeviceMatched(303)
    check(monitor.trackedDevices == [101, 303])
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(callbacks == [true])
    callbacks.removeAll()
    let reapplied = try monitor.apply()
    check(reapplied == 1)
    listCalls = 0

    // Duplicate match for an already-tracked device is ignored.
    monitor.handleDeviceMatched(303)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(callbacks.isEmpty)
    try monitor.verify()
    check(listCalls == 0)

    // Removal of a seeded device triggers topology refresh, and re-plugging with the same token triggers again.
    monitor.handleDeviceRemoved(101)
    check(monitor.trackedDevices == [303])
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(callbacks == [true])
    callbacks.removeAll()

    monitor.handleDeviceMatched(101)
    check(monitor.trackedDevices == [101, 303])
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(callbacks == [true])
    callbacks.removeAll()

    // Removal of an unknown token fails safe and still triggers topology refresh.
    monitor.handleDeviceRemoved(999)
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
    check(callbacks == [true])
    try monitor.restore()

    // Live IOHIDManager startup: already-attached keyboards fire zero redundant callbacks or +1s service checks.
    do {
        var liveProps: [KeyboardMapping.Entry] = [unrelated]
        var liveListCalls = 0
        var liveCallbacks: [Bool] = []
        let liveJournalURL = directory.appendingPathComponent("live-monitor.plist")
        let liveMapping = KeyboardMapping(journalURL: liveJournalURL) {
            liveListCalls += 1
            return [
                KeyboardMapping.Keyboard(
                    id: "live-builtin",
                    readProperty: { liveProps as CFArray },
                    writeMappings: { liveProps = $0 })
            ]
        }
        liveMapping.onKeyboardsChanged = { liveCallbacks.append($0) }
        liveMapping.startMonitoring()
        let liveApplied = try liveMapping.apply()
        check(liveApplied == 1)
        liveListCalls = 0

        // Drain the main runloop so IOHIDManager delivers any queued initial matching notifications.
        let drainDeadline = Date(timeIntervalSinceNow: 0.08)
        while Date() < drainDeadline {
            RunLoop.main.run(mode: .default, before: drainDeadline)
        }
        check(liveCallbacks.isEmpty && !liveMapping.hasScheduledServiceCheck)
        try liveMapping.verify()
        check(liveListCalls == 0)

        // Verify a duplicate match for a seeded live device stays silent, while a new arrival fires and arms service check.
        if let existingToken = liveMapping.trackedDevices.first {
            liveMapping.handleDeviceMatched(existingToken)
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
            check(liveCallbacks.isEmpty && !liveMapping.hasScheduledServiceCheck)
        }
        var syntheticToken: UInt = 1
        while liveMapping.trackedDevices.contains(syntheticToken) {
            syntheticToken &+= 1
        }
        liveMapping.handleDeviceMatched(syntheticToken)
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
        check(liveCallbacks == [true] && liveMapping.hasScheduledServiceCheck)
        liveCallbacks.removeAll()

        liveMapping.handleDeviceRemoved(syntheticToken)
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
        check(liveCallbacks == [true])
        try liveMapping.restore()
    }
}

private func checkLiveHIDClientLifetime(in directory: URL) throws {
    final class TrackedHIDClient {
        let id: Int
        var liveServices = 0
        var released = false
        let onRelease: (Int, Int) -> Void

        init(id: Int, onRelease: @escaping (Int, Int) -> Void) {
            self.id = id
            self.onRelease = onRelease
        }

        deinit {
            released = true
            onRelease(id, liveServices)
        }
    }

    final class TrackedHIDService {
        let registryID: UInt64
        unowned let owner: TrackedHIDClient
        var property: CFTypeRef?
        let onRelease: (UInt64, Bool) -> Void

        init(
            registryID: UInt64, owner: TrackedHIDClient, property: CFTypeRef?,
            onRelease: @escaping (UInt64, Bool) -> Void
        ) {
            self.registryID = registryID
            self.owner = owner
            self.property = property
            self.onRelease = onRelease
            owner.liveServices += 1
        }

        deinit {
            owner.liveServices -= 1
            onRelease(registryID, owner.released)
        }
    }

    let src = KeyboardMapping.sourceKey
    let dst = KeyboardMapping.destinationKey
    let unrelated: KeyboardMapping.Entry = [src: 0x7_0000_00E3, dst: 0x7_0000_00E0]
    let journalURL = directory.appendingPathComponent("hid-lifetime.plist")

    var events: [String] = []
    var nextClientID = 0
    var failCopyServices = false
    var returnEmptyServices = false
    var currentProperty: CFTypeRef? = [unrelated] as CFArray

    func makeDriver() -> KeyboardMapping.LiveHIDDriver {
        KeyboardMapping.LiveHIDDriver(
            createClient: {
                nextClientID += 1
                let id = nextClientID
                return TrackedHIDClient(id: id) { releasedID, remainingServices in
                    check(
                        remainingServices == 0,
                        "IOHIDEventSystemClient \(releasedID) released with \(remainingServices) live service handle(s)"
                    )
                    events.append("client-deinit:\(releasedID)")
                }
            },
            copyServices: { rawClient in
                if failCopyServices { return nil }
                if returnEmptyServices { return [] }
                let client = rawClient as! TrackedHIDClient
                let service = TrackedHIDService(registryID: 42, owner: client, property: currentProperty) {
                    regID, ownerAlreadyReleased in
                    check(!ownerAlreadyReleased, "IOHIDServiceClient \(regID) outlived its IOHIDEventSystemClient")
                    events.append("service-deinit:\(regID)")
                }
                return [service]
            },
            conformsToKeyboard: { _ in true },
            registryID: { rawService in
                let service = rawService as! TrackedHIDService
                return NSNumber(value: service.registryID)
            },
            copyProperty: { rawService, _ in
                let service = rawService as! TrackedHIDService
                return service.property
            },
            setProperty: { rawService, _, value in
                let service = rawService as! TrackedHIDService
                service.property = value
                currentProperty = value
                return true
            }
        )
    }

    // 1. Re-apply() when IOHIDEventSystemClientCopyServices returns nil clears serviceClients BEFORE releasing client.
    do {
        events.removeAll()
        nextClientID = 0
        failCopyServices = false
        returnEmptyServices = false
        currentProperty = [unrelated] as CFArray
        let mapping = KeyboardMapping(journalURL: journalURL, liveHIDDriver: makeDriver())
        let applied = try mapping.apply()
        check(applied == 1)
        check(mapping.hasCachedClient && mapping.cachedServiceClientCount == 1)
        failCopyServices = true
        expectMappingError { _ = try mapping.apply() }
        check(!mapping.hasCachedClient && mapping.cachedServiceClientCount == 0)
        check(events == ["service-deinit:42", "client-deinit:1"])
        failCopyServices = false
        try mapping.restore()
    }

    // 2. verify() when read fails and liveKeyboards() fails keeps old client alive until verifyCached's stack copy unwinds.
    do {
        events.removeAll()
        nextClientID = 0
        failCopyServices = false
        returnEmptyServices = false
        currentProperty = [unrelated] as CFArray
        weak var liveService: TrackedHIDService?
        let baseDriver = makeDriver()
        let verifyDriver = KeyboardMapping.LiveHIDDriver(
            createClient: baseDriver.createClient,
            copyServices: { rawClient in
                let services = baseDriver.copyServices(rawClient)
                liveService = services?.first as? TrackedHIDService
                return services
            },
            conformsToKeyboard: baseDriver.conformsToKeyboard,
            registryID: baseDriver.registryID,
            copyProperty: baseDriver.copyProperty,
            setProperty: baseDriver.setProperty
        )
        let mapping = KeyboardMapping(journalURL: journalURL, liveHIDDriver: verifyDriver)
        let applied = try mapping.apply()
        check(applied == 1)
        check(mapping.hasCachedClient && mapping.cachedServiceClientCount == 1)
        liveService?.property = nil
        liveService = nil
        failCopyServices = true
        expectMappingError { try mapping.verify() }
        check(!mapping.hasCachedClient && mapping.cachedServiceClientCount == 0)
        check(events == ["service-deinit:42", "client-deinit:1"])
        failCopyServices = false
        try mapping.restore()
    }

    // 3. verify() when the final keyboard vanishes releases its handle before dropping the client, and deinit does too.
    do {
        events.removeAll()
        nextClientID = 0
        failCopyServices = false
        returnEmptyServices = false
        currentProperty = [unrelated] as CFArray
        weak var liveService: TrackedHIDService?
        let baseDriver = makeDriver()
        let vanishDriver = KeyboardMapping.LiveHIDDriver(
            createClient: baseDriver.createClient,
            copyServices: { rawClient in
                let services = baseDriver.copyServices(rawClient)
                liveService = services?.first as? TrackedHIDService
                return services
            },
            conformsToKeyboard: baseDriver.conformsToKeyboard,
            registryID: baseDriver.registryID,
            copyProperty: baseDriver.copyProperty,
            setProperty: baseDriver.setProperty
        )
        let mapping = KeyboardMapping(journalURL: journalURL, liveHIDDriver: vanishDriver)
        let applied = try mapping.apply()
        check(applied == 1)
        liveService?.property = nil
        liveService = nil
        returnEmptyServices = true
        try mapping.verify()
        check(!mapping.hasCachedClient && mapping.cachedServiceClientCount == 0)
        check(events == ["service-deinit:42", "client-deinit:1"])
        returnEmptyServices = false
        try mapping.restore()
    }

    // 4. deinit releases cached serviceClients strictly before releasing the owning client.
    do {
        events.removeAll()
        nextClientID = 0
        failCopyServices = false
        returnEmptyServices = false
        currentProperty = [unrelated] as CFArray
        do {
            let mapping = KeyboardMapping(journalURL: journalURL, liveHIDDriver: makeDriver())
            let applied = try mapping.apply()
            check(applied == 1)
        }
        check(events == ["service-deinit:42", "client-deinit:1"])
        let cleanup = KeyboardMapping(journalURL: journalURL, liveHIDDriver: makeDriver())
        try cleanup.restore()
    }
}

private func checkLiveHIDSetMappingsFailures(in directory: URL) throws {
    final class DummyClient {}
    final class DummyService {
        var property: CFTypeRef?
        init(property: CFTypeRef?) { self.property = property }
    }

    let src = KeyboardMapping.sourceKey
    let dst = KeyboardMapping.destinationKey
    let unrelated: KeyboardMapping.Entry = [src: 0x7_0000_00E3, dst: 0x7_0000_00E0]
    let owned: KeyboardMapping.Entry = [src: KeyboardMapping.capsUsage, dst: KeyboardMapping.reservedUsage]
    let journalURL = directory.appendingPathComponent("set-mappings-failures.plist")

    var service = DummyService(property: [unrelated] as CFArray)
    var setPropertyResult = true
    var mutateOnSet = true
    var readbackOverride: CFTypeRef?
    var useReadbackOverride = false

    let driver = KeyboardMapping.LiveHIDDriver(
        createClient: { DummyClient() },
        copyServices: { _ in [service] },
        conformsToKeyboard: { _ in true },
        registryID: { _ in NSNumber(value: 77 as UInt64) },
        copyProperty: { rawService, _ in
            if useReadbackOverride { return readbackOverride }
            return (rawService as! DummyService).property
        },
        setProperty: { rawService, _, value in
            guard setPropertyResult else { return false }
            if mutateOnSet {
                (rawService as! DummyService).property = value
            }
            return true
        }
    )

    func expectExactError(_ expected: String, _ body: () throws -> Void) {
        do {
            try body()
            failCheck("Expected NoCapsError: \(expected)")
        } catch let error as NoCapsError {
            check(
                error.errorDescription == expected,
                "Expected '\(expected)', got '\(error.errorDescription ?? "<nil>")'")
        } catch {
            failCheck("Unexpected error: \(error)")
        }
    }

    let mapping = KeyboardMapping(journalURL: journalURL, liveHIDDriver: driver)

    // 1. apply() failure when IOHIDServiceClientSetProperty returns false omits recovery-file wording.
    setPropertyResult = false
    mutateOnSet = true
    useReadbackOverride = false
    expectExactError("macOS refused to update Caps Lock.") {
        _ = try mapping.apply()
    }
    setPropertyResult = true
    try mapping.restore()
    check(!FileManager.default.fileExists(atPath: journalURL.path))

    // 2. apply() failure on readback mismatch omits recovery-file wording.
    service = DummyService(property: [unrelated] as CFArray)
    setPropertyResult = true
    mutateOnSet = false
    useReadbackOverride = false
    expectExactError("The Caps Lock mapping could not be verified.") {
        _ = try mapping.apply()
    }
    mutateOnSet = true
    try mapping.restore()
    check(!FileManager.default.fileExists(atPath: journalURL.path))

    // 3. restore() failure when IOHIDServiceClientSetProperty returns false keeps recovery-file wording and retains journal.
    service = DummyService(property: [unrelated] as CFArray)
    let appliedCount = try mapping.apply()
    let appliedMappings = try KeyboardMapping.decodeMappings(service.property)
    check(appliedCount == 1 && appliedMappings == [unrelated, owned])
    check(FileManager.default.fileExists(atPath: journalURL.path))

    setPropertyResult = false
    expectExactError(
        "macOS refused to update Caps Lock. NoCaps kept its recovery file; reopen it to restore the key."
    ) {
        try mapping.restore()
    }
    check(FileManager.default.fileExists(atPath: journalURL.path))
    let retainedMappings = try KeyboardMapping.decodeMappings(service.property)
    check(retainedMappings == [unrelated, owned])

    // 4. restore() failure on readback mismatch keeps recovery-file wording and retains journal.
    setPropertyResult = true
    mutateOnSet = false
    expectExactError(
        "The Caps Lock mapping could not be verified. NoCaps kept its recovery file; reopen it to restore the key."
    ) {
        try mapping.restore()
    }
    check(FileManager.default.fileExists(atPath: journalURL.path))

    // 5. Unreadable readback after setProperty succeeds fails as unreadable and retains journal.
    mutateOnSet = true
    useReadbackOverride = true
    readbackOverride = "corrupt" as CFString
    do {
        try mapping.restore()
        failCheck("Expected unreadable error on corrupt readback")
    } catch let error as NoCapsError {
        check(error.errorDescription?.contains("unreadable") == true)
    }
    check(FileManager.default.fileExists(atPath: journalURL.path))

    // 6. Once writes and readback succeed again, restore() clears the journal cleanly.
    useReadbackOverride = false
    service.property = [unrelated, owned] as CFArray
    try mapping.restore()
    let restoredMappings = try KeyboardMapping.decodeMappings(service.property)
    check(restoredMappings == [unrelated])
    check(!FileManager.default.fileExists(atPath: journalURL.path))
}

func runNoCapsChecks() throws {
    checkKeyBehavior()
    checkIcon()
    checkKeyboardAccess()
    checkAppLifecycle()
    try withTestDirectory("main-host", checkMainHost)
    try withTestDirectory("mapping", checkKeyboardMapping)
    try withTestDirectory("hid-lifetime", checkLiveHIDClientLifetime)
    try withTestDirectory("set-mappings", checkLiveHIDSetMappingsFailures)
    try withTestDirectory("monitoring", checkKeyboardMonitoring)
    try runKeyRemapperChecks()
    print(
        "NoCaps macOS checks: behavior, icons, permissions, lifecycle, main host, mapping recovery, HID lifetime, session cleanup, dispatch, mouse chords, and idle passed"
    )
}
