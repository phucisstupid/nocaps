import Foundation

private struct StoredMappingJournal: Codable {
    let bootSession: String
    let originalCaps: [String: [KeyboardMapping.Entry]]
}

private struct SimulatedMappingFailure: Error {}

private func readMappingJournal(_ url: URL) throws -> StoredMappingJournal {
    try PropertyListDecoder().decode(StoredMappingJournal.self, from: Data(contentsOf: url))
}

func expectMappingError<T>(_ operation: () throws -> T) {
    do {
        _ = try operation()
        assertionFailure("Expected keyboard mapping operation to fail")
    } catch {}
}

func checkKeyboardMappingProperty() throws {
    let source = KeyboardMapping.sourceKey
    let destination = KeyboardMapping.destinationKey
    let owned = [source: KeyboardMapping.capsUsage, destination: KeyboardMapping.reservedUsage]
    let custom = [source: 0x7_0000_00E3, destination: 0x7_0000_00E0, "vendor": UInt64.max]
    for expected in [[owned], [owned, custom]] {
        let decoded = try KeyboardMapping.decodeMappings(expected as CFArray)
        assert(decoded == expected)
        try KeyboardMapping.verify(property: decoded as CFArray)
    }

    let reserved = [source: KeyboardMapping.reservedUsage, destination: 0x7_0000_00E0]
    let conflict = try KeyboardMapping.decodeMappings([owned, reserved] as CFArray)
    expectMappingError { try KeyboardMapping.verify(property: conflict as CFArray) }
    let malformed: [String: Any] = [source: true, destination: KeyboardMapping.reservedUsage]
    expectMappingError { try KeyboardMapping.decodeMappings([malformed] as CFArray) }
    let invalidValues: [Any] = [
        false, true, -1, Int64.min, 0.0, 1.0, 1.5, -1.0, Float(2.0), Double(UInt64.max), Double.nan, Double.infinity,
        NSDecimalNumber(string: "1"), "1", Data(), NSNull(),
    ]
    for value in invalidValues {
        for field in [source, destination, "vendor"] {
            var invalid: [String: Any] = [source: 1, destination: 2, "vendor": 0]
            invalid[field] = value
            let property = [owned, invalid] as CFArray
            expectMappingError { try KeyboardMapping.decodeMappings(property) }
            expectMappingError { try KeyboardMapping.verify(property: property) }
        }
    }
    try KeyboardMapping.verify(property: [owned, [source: 1, destination: 2, "vendor": 0]] as CFArray)
    // Boundary unsigned values > Int64.max must survive both direct bridging and binary/XML property lists.
    let boundaryValues: [UInt64] = [0, 1, UInt64(Int64.max), UInt64(Int64.max) + 1, UInt64.max]
    for value in boundaryValues {
        let entry: KeyboardMapping.Entry = [source: 1, destination: 2, "vendor": value]
        let list = [owned, entry]
        for format in [PropertyListSerialization.PropertyListFormat.binary, .xml] {
            let data = try PropertyListSerialization.data(fromPropertyList: list, format: format, options: 0)
            let decodedProperty =
                try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as CFTypeRef
            try KeyboardMapping.verify(property: decodedProperty)
            let decodedBoundary = try KeyboardMapping.decodeMappings(decodedProperty)
            assert(decodedBoundary == list)
        }
    }
    // Large dictionaries (>4 keys) exercise the temporary-buffer path for both valid and invalid entries.
    let largeEntry: KeyboardMapping.Entry = [
        source: 1, destination: 2, "vendorA": 10, "vendorB": 20, "vendorC": UInt64.max,
        "HIDKeyboardModifierMappingXyz": 30, "XIDKeyboardModifierMappingSrc": 40,
    ]
    try KeyboardMapping.verify(property: [owned, largeEntry] as CFArray)
    let decodedLarge = try KeyboardMapping.decodeMappings([owned, largeEntry] as CFArray)
    assert(decodedLarge == [owned, largeEntry])
    let largeCaps = owned.merging(["v1": 1, "v2": 2, "v3": 3]) { $1 }
    expectMappingError { try KeyboardMapping.verify(property: [largeCaps] as CFArray) }
    let largeReserved: KeyboardMapping.Entry = [
        source: KeyboardMapping.reservedUsage, destination: 2, "v1": 1, "v2": 2, "v3": 3,
    ]
    expectMappingError { try KeyboardMapping.verify(property: [owned, largeReserved] as CFArray) }
    // Reject non-string dictionary keys in 2-key, 3-key, and >4-key entries.
    let badKey2 = NSMutableDictionary()
    badKey2.setObject(NSNumber(value: 1), forKey: NSNumber(value: 42))
    badKey2.setObject(NSNumber(value: 2), forKey: destination as NSString)
    expectMappingError { try KeyboardMapping.verify(property: [owned, badKey2] as CFArray) }
    expectMappingError { try KeyboardMapping.decodeMappings([owned, badKey2] as CFArray) }
    let badKey3 = NSMutableDictionary(dictionary: [source: 1, destination: 2])
    badKey3.setObject(NSNumber(value: 3), forKey: NSNumber(value: 99))
    expectMappingError { try KeyboardMapping.verify(property: [owned, badKey3] as CFArray) }
    expectMappingError { try KeyboardMapping.decodeMappings([owned, badKey3] as CFArray) }
    let badKeyLarge = NSMutableDictionary(dictionary: largeEntry)
    badKeyLarge.setObject(NSNumber(value: 4), forKey: NSNumber(value: 100))
    expectMappingError { try KeyboardMapping.verify(property: [owned, badKeyLarge] as CFArray) }
    expectMappingError { try KeyboardMapping.decodeMappings([owned, badKeyLarge] as CFArray) }
    // UTF-16 CFString keys return nil from CFStringGetCStringPtr and must still verify and decode cleanly.
    let utf16SrcChars = Array(source.utf16)
    let utf16DstChars = Array(destination.utf16)
    let utf16Src = CFStringCreateWithCharacters(kCFAllocatorDefault, utf16SrcChars, utf16SrcChars.count)!
    let utf16Dst = CFStringCreateWithCharacters(kCFAllocatorDefault, utf16DstChars, utf16DstChars.count)!
    let utf16Owned = NSMutableDictionary()
    utf16Owned.setObject(NSNumber(value: KeyboardMapping.capsUsage), forKey: utf16Src as NSString)
    utf16Owned.setObject(NSNumber(value: KeyboardMapping.reservedUsage), forKey: utf16Dst as NSString)
    try KeyboardMapping.verify(property: [utf16Owned] as CFArray)
    let decodedUtf16 = try KeyboardMapping.decodeMappings([utf16Owned] as CFArray)
    assert(decodedUtf16 == [owned])
    // Distinct non-interned key instances across many entries exercise cache misses and hits alike.
    let manyEntries = (0..<12).map { index in
        let d = NSMutableDictionary()
        let srcCopy = CFStringCreateCopy(kCFAllocatorDefault, source as CFString)!
        let dstCopy = CFStringCreateCopy(kCFAllocatorDefault, destination as CFString)!
        let vendorCopy = CFStringCreateCopy(kCFAllocatorDefault, "vendor" as CFString)!
        d.setObject(NSNumber(value: 0x7_0000_0004 + UInt64(index)), forKey: srcCopy as NSString)
        d.setObject(NSNumber(value: 0x7_0000_0050 + UInt64(index)), forKey: dstCopy as NSString)
        d.setObject(NSNumber(value: UInt64(index)), forKey: vendorCopy as NSString)
        return d
    }
    try KeyboardMapping.verify(property: (manyEntries + [owned as NSDictionary]) as CFArray)
    expectMappingError { try KeyboardMapping.verify(property: nil) }
    expectMappingError { try KeyboardMapping.verify(property: [] as CFArray) }
    expectMappingError { try KeyboardMapping.verify(property: owned as CFDictionary) }
    expectMappingError { try KeyboardMapping.verify(property: [owned, NSNull()] as CFArray) }
    let modifiedCaps = owned.merging(["vendor": 7]) { $1 }
    expectMappingError { try KeyboardMapping.verify(property: [modifiedCaps, custom] as CFArray) }
    for badMultiKey in [
        [source: KeyboardMapping.capsUsage, destination: KeyboardMapping.reservedUsage, "vendor": "bad"],
        [source: KeyboardMapping.reservedUsage, destination: 2, "vendor": "bad"],
    ] as [[String: Any]] {
        do {
            try KeyboardMapping.verify(property: [owned, badMultiKey] as CFArray)
            assertionFailure("Expected unreadable error for malformed multi-key entry")
        } catch let error as NoCapsError {
            assert(error.errorDescription?.contains("unreadable") == true)
        }
    }
    expectMappingError { try KeyboardMapping.decodeMappings([owned, [source: 1]] as CFArray) }
    expectMappingError { try KeyboardMapping.decodeMappings(owned as CFDictionary) }
    expectMappingError { try KeyboardMapping.verify(property: [owned, custom, owned] as CFArray) }
    let duplicates = try KeyboardMapping.restoring(in: [owned, custom, owned], originalCaps: [])
    assert(duplicates == [owned, custom, owned])
}

func checkMappingReaderLifetime(in directory: URL) throws {
    final class Counter { var calls = 0 }
    weak var reader: Counter?
    weak var writer: Counter?
    var property: [KeyboardMapping.Entry] = []
    let mapping = KeyboardMapping(journalURL: directory.appendingPathComponent("mapping.plist")) {
        let reads = Counter()
        let writes = Counter()
        reader = reads
        writer = writes
        return [
            KeyboardMapping.Keyboard(
                id: "test",
                readProperty: {
                    reads.calls += 1
                    return property as CFArray
                },
                writeMappings: {
                    writes.calls += 1
                    property = $0
                })
        ]
    }

    _ = try mapping.apply()
    weak var cachedReader = reader
    assert(reader?.calls == 1 && writer == nil)
    try mapping.verify()
    assert(reader?.calls == 2)
    _ = try mapping.apply()
    assert(cachedReader == nil && reader != nil && writer == nil)
    cachedReader = reader
    try mapping.restore()
    assert(cachedReader == nil && reader == nil && writer == nil && property.isEmpty)
    print("Mapping cache releases write closures on install and readers on replacement or restore")
}

func checkKeyboardMappingRecovery(in directory: URL) throws {
    let files = FileManager.default
    let journalURL = directory.appendingPathComponent("NoCaps/keyboard-mapping.plist")
    let source = KeyboardMapping.sourceKey
    let destination = KeyboardMapping.destinationKey
    let caps: KeyboardMapping.Entry = [
        source: KeyboardMapping.capsUsage, destination: 0x7_0000_0004, "vendor": UInt64.max,
    ]
    let unrelated: KeyboardMapping.Entry = [source: 0x7_0000_00E3, destination: 0x7_0000_00E0, "vendor": 99]
    let owned: KeyboardMapping.Entry = [source: KeyboardMapping.capsUsage, destination: KeyboardMapping.reservedUsage]
    var current = ["first": [caps, unrelated], "second": [unrelated]]
    var writes: [String] = []
    var failFirstRestore = false
    var failSecondInstallAfterChange: Bool?
    let keyboards = ["first", "second"].map { id in
        KeyboardMapping.Keyboard(
            id: id,
            readProperty: { current[id]! as CFArray },
            writeMappings: { updated in
                // Every write must already have durable recovery data, including an empty original mapping.
                let journal = try readMappingJournal(journalURL)
                assert(!journal.bootSession.isEmpty)
                assert(journal.originalCaps[id] == (id == "first" ? [caps] : []))
                writes.append(id)
                if failFirstRestore && id == "first" { throw SimulatedMappingFailure() }
                if id == "second", failSecondInstallAfterChange == false { throw SimulatedMappingFailure() }
                current[id] = updated
                if id == "second", failSecondInstallAfterChange == true { throw SimulatedMappingFailure() }
            }
        )
    }
    let mapping = KeyboardMapping(journalURL: journalURL, keyboards: { keyboards })
    let count = try mapping.apply()
    assert(count == 2)
    assert(current == ["first": [unrelated, owned], "second": [unrelated, owned]])
    let installedJournal = try readMappingJournal(journalURL)
    assert(installedJournal.originalCaps == ["first": [caps], "second": []])
    // Reject malformed originals before touching any keyboard or deleting the recovery file.
    for invalid in [false, -1, 1.5, "1"] as [Any] {
        let entry: [String: Any] = [source: KeyboardMapping.capsUsage, destination: invalid]
        let fields: [String: Any] = ["bootSession": installedJournal.bootSession, "originalCaps": ["first": [entry]]]
        let data = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
        try data.write(to: journalURL)
        expectMappingError { try mapping.restore() }
        let retained = try Data(contentsOf: journalURL)
        assert(retained == data && writes == ["first", "second"])
    }
    // The previous version used Codable. Its journal must still restore both keyboards in full.
    try PropertyListEncoder().encode(installedJournal).write(to: journalURL)
    let reloadedCount = try mapping.apply()
    assert(reloadedCount == 2 && writes == ["first", "second"])
    try mapping.verify()
    // Re-read every device, even after a previous successful safety check.
    current["second"] = [unrelated]
    expectMappingError { try mapping.verify() }
    expectMappingError { try mapping.apply() }
    current["second"] = [unrelated, owned]
    try mapping.verify()
    let repeatedCount = try mapping.apply()
    assert(repeatedCount == 2 && writes == ["first", "second"])

    let changedUnrelated: KeyboardMapping.Entry = [source: 0x7_0000_00E3, destination: 0x7_0000_00E1, "vendor": 101]
    let addedUnrelated: KeyboardMapping.Entry = [source: 0x7_0000_0005, destination: 0x7_0000_0006]
    current["first"] = [changedUnrelated, owned, addedUnrelated]
    failFirstRestore = true
    expectMappingError { try mapping.restore() }
    assert(current["first"] == [changedUnrelated, owned, addedUnrelated])
    assert(current["second"] == [unrelated])
    let retainedJournal = try readMappingJournal(journalURL)
    assert(retainedJournal.originalCaps == ["first": [caps]])

    // A new instance must recover from disk after the failed restore, preserving later unrelated edits.
    failFirstRestore = false
    let recovery = KeyboardMapping(journalURL: journalURL, keyboards: { keyboards })
    try recovery.restore()
    assert(current["first"] == [changedUnrelated, addedUnrelated, caps])
    assert(current["second"] == [unrelated])
    assert(writes == ["first", "second", "first", "second", "first"])
    assert(!files.fileExists(atPath: journalURL.path))
    try recovery.restore()
    assert(writes.count == 5)

    // The second install can fail before or after changing its property; the first must still recover.
    for failAfterChange in [false, true] {
        current = ["first": [caps, unrelated], "second": [unrelated]]
        failSecondInstallAfterChange = failAfterChange
        let partial = KeyboardMapping(journalURL: journalURL, keyboards: { keyboards })
        expectMappingError { try partial.apply() }
        assert(current["first"] == [unrelated, owned])
        assert(current["second"] == (failAfterChange ? [unrelated, owned] : [unrelated]))
        let partialJournal = try readMappingJournal(journalURL)
        assert(partialJournal.originalCaps == ["first": [caps], "second": []])

        failSecondInstallAfterChange = nil
        let partialRecovery = KeyboardMapping(journalURL: journalURL, keyboards: { keyboards })
        try partialRecovery.restore()
        assert(current == ["first": [unrelated, caps], "second": [unrelated]])
        assert(!files.fileExists(atPath: journalURL.path))
    }

    // A file where the recovery directory belongs makes persistence fail deterministically.
    let blockedDirectory = directory.appendingPathComponent("blocked")
    try Data("not a directory".utf8).write(to: blockedDirectory)
    let blockedKeyboard = KeyboardMapping.Keyboard(
        id: "blocked", readProperty: { [caps, unrelated] as CFArray },
        writeMappings: { _ in assertionFailure("Attempted to change Caps Lock before saving recovery data") }
    )
    let blocked = KeyboardMapping(
        journalURL: blockedDirectory.appendingPathComponent("keyboard-mapping.plist"),
        keyboards: { [blockedKeyboard] }
    )
    expectMappingError { try blocked.apply() }
    print(
        "Keyboard recovery: write-ahead journal, partial installs, persistence failure, and failed-restore retry passed"
    )
}
