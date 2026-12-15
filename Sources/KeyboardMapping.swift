import Darwin
import Foundation
import IOKit.hid
import IOKit.hidsystem

final class KeyboardMapping {
    typealias Entry = [String: UInt64]

    struct Keyboard {
        let id: String
        let readProperty: () throws -> CFTypeRef?
        let writeMappings: ([Entry]) throws -> Void
    }

    private enum KeyKind {
        case source, destination, other, invalid
    }

    // Group Core Foundation constants into one trivial, once-initialized struct to avoid repeated swift_once and ARC traffic.
    private struct CFConstants {
        let arrayTypeID: CFTypeID
        let dictionaryTypeID: CFTypeID
        let stringTypeID: CFTypeID
        let numberTypeID: CFTypeID
        let sourceKeyPtr: UnsafeRawPointer
        let destinationKeyPtr: UnsafeRawPointer

        init() {
            arrayTypeID = CFArrayGetTypeID()
            dictionaryTypeID = CFDictionaryGetTypeID()
            stringTypeID = CFStringGetTypeID()
            numberTypeID = CFNumberGetTypeID()
            let ascii = CFStringBuiltInEncodings.ASCII.rawValue
            let src = CFStringCreateWithCString(kCFAllocatorDefault, KeyboardMapping.sourceKey, ascii)!
            let dst = CFStringCreateWithCString(kCFAllocatorDefault, KeyboardMapping.destinationKey, ascii)!
            // Immortal process-lifetime keys backing the trivial pointers above.
            sourceKeyPtr = UnsafeRawPointer(Unmanaged.passRetained(src).toOpaque())
            destinationKeyPtr = UnsafeRawPointer(Unmanaged.passRetained(dst).toOpaque())
        }
    }

    static let capsUsage: UInt64 = 0x7_0000_0039
    static let reservedUsage: UInt64 = 0x7_0000_006F
    static let sourceKey = "HIDKeyboardModifierMappingSrc"
    static let destinationKey = "HIDKeyboardModifierMappingDst"
    private static let ownedEntry: Entry = [sourceKey: capsUsage, destinationKey: reservedUsage]
    private static let ownedMappings = [ownedEntry]
    private static let cf = CFConstants()
    private static let unreadable = NoCapsError(
        "The keyboard has an unreadable UserKeyMapping property. NoCaps left it unchanged.")
    private static let capsChanged = NoCapsError(
        "Another app changed Caps Lock. Disable NoCaps before enabling it again.")
    private static let reservedConflict = NoCapsError(
        "F20 is already used by another keyboard mapping. Remove that mapping before enabling NoCaps.")
    private static var cachedBootSession: String?

    private struct Journal {
        var bootSession: String
        var originalCaps: [String: [Entry]] = [:]
    }

    private var client: IOHIDEventSystemClient?
    private var notifications: KeyboardNotifications?
    private var manager: IOHIDManager?
    private var mappingReaders: [() throws -> CFTypeRef?] = []
    private var serviceCheckTimer: CFRunLoopTimer?
    private var keyboardChangePending = false
    var onKeyboardsChanged: ((Bool) -> Void)?
    private static let propertyKey = "UserKeyMapping" as CFString
    private let journalURL: URL
    private let listKeyboards: (() throws -> [Keyboard])?

    init(journalURL: URL? = nil, keyboards: (() throws -> [Keyboard])? = nil) {
        self.journalURL =
            journalURL
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NoCaps/keyboard-mapping.plist")
        listKeyboards = keyboards
    }

    deinit {
        if let serviceCheckTimer { CFRunLoopTimerInvalidate(serviceCheckTimer) }
        if let manager {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        }
    }

    func startMonitoring() {
        guard notifications == nil, manager == nil else { return }
        let usage: [String: Any] = [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 6]
        notifications = KeyboardNotifications(usage: usage) { [weak self] in self?.keyboardsChanged() }
        if let notifications {
            // Launch already scans connected keyboards. Only the delayed service check is needed.
            if notifications.hasInitialDevices { scheduleServiceCheck() }
            return
        }

        // Keep device monitoring available if either registry notification could not be registered.
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOHIDManagerOptions.independentDevices.rawValue)
        self.manager = manager
        let callback: IOHIDDeviceCallback = { context, _, _, _ in
            guard let context else { return }
            Unmanaged<KeyboardMapping>.fromOpaque(context).takeUnretainedValue().keyboardsChanged()
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, callback, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, callback, context)
        IOHIDManagerSetDeviceMatching(manager, usage as CFDictionary)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    private func keyboardsChanged() {
        mappingReaders = []
        if let serviceCheckTimer {
            CFRunLoopTimerInvalidate(serviceCheckTimer)
            self.serviceCheckTimer = nil
        }
        guard !keyboardChangePending else { return }
        keyboardChangePending = true
        let mainRunLoop = CFRunLoopGetMain()
        CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self else { return }
            keyboardChangePending = false
            onKeyboardsChanged?(true)
            scheduleServiceCheck()
        }
        CFRunLoopWakeUp(mainRunLoop)
    }

    // A device can appear before its keyboard mapping service is ready.
    private func scheduleServiceCheck() {
        let fireDate = CFAbsoluteTimeGetCurrent() + 1
        if let serviceCheckTimer {
            CFRunLoopTimerSetNextFireDate(serviceCheckTimer, fireDate)
            return
        }
        var context = CFRunLoopTimerContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        guard
            let timer = CFRunLoopTimerCreate(
                kCFAllocatorDefault, fireDate, 0, 0, 0,
                { _, info in
                    guard let info else { return }
                    let mapping = Unmanaged<KeyboardMapping>.fromOpaque(info).takeUnretainedValue()
                    mapping.serviceCheckTimer = nil
                    mapping.onKeyboardsChanged?(false)
                }, &context)
        else { return }
        serviceCheckTimer = timer
        CFRunLoopAddTimer(CFRunLoopGetMain(), timer, .commonModes)
    }

    static func installing(in mappings: [Entry]) throws -> [Entry] {
        try validate(mappings)
        if mappings.contains(where: { $0[sourceKey] == reservedUsage || $0[destinationKey] == reservedUsage }) {
            throw reservedConflict
        }
        return mappings.filter { !isCapsMapping($0) } + [ownedEntry]
    }

    static func restoring(in mappings: [Entry], originalCaps: [Entry]) throws -> [Entry] {
        try validate(mappings)
        try validateOriginalCaps(originalCaps)
        guard mappings.lazy.filter(isCapsMapping).elementsEqual(ownedMappings) else { return mappings }
        return mappings.filter { !isCapsMapping($0) } + originalCaps
    }

    // Inspect each live property via Core Foundation without bridging or retaining intermediate objects.
    @inline(never)
    static func verify(property: CFTypeRef?) throws {
        guard let property else { throw capsChanged }
        let cf = Self.cf
        guard CFGetTypeID(property) == cf.arrayTypeID else { throw unreadable }
        let rawArray = Unmanaged.passUnretained(property).toOpaque()
        try Unmanaged<CFArray>.fromOpaque(rawArray)._withUnsafeGuaranteedRef { entries in
            let count = CFArrayGetCount(entries)
            guard count > 0 else { throw capsChanged }
            var foundCaps = false
            var lastSource: UnsafeRawPointer?
            var lastDest: UnsafeRawPointer?
            var lastOther: UnsafeRawPointer?

            for index in 0..<count {
                guard let rawEntry = CFArrayGetValueAtIndex(entries, index) else { throw unreadable }
                try Unmanaged<AnyObject>.fromOpaque(rawEntry)._withUnsafeGuaranteedRef { entryRef in
                    guard CFGetTypeID(entryRef) == cf.dictionaryTypeID else { throw unreadable }
                    try Unmanaged<CFDictionary>.fromOpaque(rawEntry)._withUnsafeGuaranteedRef { entry in
                        let entryCount = CFDictionaryGetCount(entry)
                        guard entryCount >= 2 else { throw unreadable }
                        if entryCount == 2 {
                            var keys: (UnsafeRawPointer?, UnsafeRawPointer?) = (nil, nil)
                            var vals: (UnsafeRawPointer?, UnsafeRawPointer?) = (nil, nil)
                            withUnsafeMutablePointer(to: &keys) { kp in
                                withUnsafeMutablePointer(to: &vals) { vp in
                                    kp.withMemoryRebound(to: UnsafeRawPointer?.self, capacity: 2) { kbuf in
                                        vp.withMemoryRebound(to: UnsafeRawPointer?.self, capacity: 2) { vbuf in
                                            CFDictionaryGetKeysAndValues(entry, kbuf, vbuf)
                                        }
                                    }
                                }
                            }
                            guard let k0 = keys.0, let k1 = keys.1 else { throw unreadable }
                            let kind0 = classifyKey(
                                k0, cf: cf, lastSource: &lastSource, lastDest: &lastDest, lastOther: &lastOther)
                            let kind1 = classifyKey(
                                k1, cf: cf, lastSource: &lastSource, lastDest: &lastDest, lastOther: &lastOther)
                            let srcPtr: UnsafeRawPointer?
                            let dstPtr: UnsafeRawPointer?
                            if kind0 == .source && kind1 == .destination {
                                srcPtr = vals.0
                                dstPtr = vals.1
                            } else if kind0 == .destination && kind1 == .source {
                                srcPtr = vals.1
                                dstPtr = vals.0
                            } else {
                                throw unreadable
                            }
                            let source = try usage(srcPtr, numberTypeID: cf.numberTypeID)
                            let destination = try usage(dstPtr, numberTypeID: cf.numberTypeID)
                            if source == capsUsage {
                                guard !foundCaps, destination == reservedUsage else { throw capsChanged }
                                foundCaps = true
                            } else if source == reservedUsage || destination == reservedUsage {
                                throw reservedConflict
                            }
                        } else {
                            try verifyMultiKeyEntry(
                                entry, count: entryCount, cf: cf,
                                lastSource: &lastSource, lastDest: &lastDest, lastOther: &lastOther)
                        }
                    }
                }
            }
            guard foundCaps else { throw capsChanged }
        }
    }

    @inline(never)
    private static func verifyMultiKeyEntry(
        _ entry: CFDictionary,
        count entryCount: Int,
        cf: CFConstants,
        lastSource: inout UnsafeRawPointer?,
        lastDest: inout UnsafeRawPointer?,
        lastOther: inout UnsafeRawPointer?
    ) throws {
        if entryCount <= 4 {
            var keys: (UnsafeRawPointer?, UnsafeRawPointer?, UnsafeRawPointer?, UnsafeRawPointer?) = (
                nil, nil, nil, nil
            )
            var vals: (UnsafeRawPointer?, UnsafeRawPointer?, UnsafeRawPointer?, UnsafeRawPointer?) = (
                nil, nil, nil, nil
            )
            try withUnsafeMutablePointer(to: &keys) { kp in
                try withUnsafeMutablePointer(to: &vals) { vp in
                    try kp.withMemoryRebound(to: UnsafeRawPointer?.self, capacity: 4) { kbuf in
                        try vp.withMemoryRebound(to: UnsafeRawPointer?.self, capacity: 4) { vbuf in
                            CFDictionaryGetKeysAndValues(entry, kbuf, vbuf)
                            try verifyKeyValuePairs(
                                keys: kbuf, values: vbuf, count: entryCount, cf: cf,
                                lastSource: &lastSource, lastDest: &lastDest, lastOther: &lastOther)
                        }
                    }
                }
            }
            return
        }
        let buffer = UnsafeMutablePointer<UnsafeRawPointer?>.allocate(capacity: entryCount * 2)
        defer { buffer.deallocate() }
        let vbuf = buffer.advanced(by: entryCount)
        CFDictionaryGetKeysAndValues(entry, buffer, vbuf)
        try verifyKeyValuePairs(
            keys: buffer, values: vbuf, count: entryCount, cf: cf,
            lastSource: &lastSource, lastDest: &lastDest, lastOther: &lastOther)
    }

    @inline(never)
    private static func verifyKeyValuePairs(
        keys: UnsafePointer<UnsafeRawPointer?>,
        values: UnsafePointer<UnsafeRawPointer?>,
        count entryCount: Int,
        cf: CFConstants,
        lastSource: inout UnsafeRawPointer?,
        lastDest: inout UnsafeRawPointer?,
        lastOther: inout UnsafeRawPointer?
    ) throws {
        var source: UInt64?
        var destination: UInt64?
        var hasBadExtra = false
        for idx in 0..<entryCount {
            guard let keyPtr = keys[idx], let valPtr = values[idx] else {
                hasBadExtra = true
                continue
            }
            switch classifyKey(
                keyPtr, cf: cf, lastSource: &lastSource, lastDest: &lastDest, lastOther: &lastOther)
            {
            case .source:
                source = try usage(valPtr, numberTypeID: cf.numberTypeID)
            case .destination:
                destination = try usage(valPtr, numberTypeID: cf.numberTypeID)
            case .other:
                if !hasBadExtra {
                    do {
                        _ = try usage(valPtr, numberTypeID: cf.numberTypeID)
                    } catch {
                        hasBadExtra = true
                    }
                }
            case .invalid:
                hasBadExtra = true
            }
        }
        guard let source, let destination else { throw unreadable }
        if source == capsUsage {
            throw capsChanged
        } else if source == reservedUsage || destination == reservedUsage {
            throw reservedConflict
        }
        if hasBadExtra { throw unreadable }
    }

    func verify() throws {
        for read in mappingReaders {
            try Self.verify(property: read())
        }
    }

    func apply() throws -> Int {
        var journal = try loadJournal()
        let keyboards = try keyboards()
        for keyboard in keyboards {
            if journal.originalCaps[keyboard.id] != nil {
                try Self.verify(property: keyboard.readProperty())
            } else {
                let current = try Self.decodeMappings(keyboard.readProperty())
                let updated = try Self.installing(in: current)
                journal.originalCaps[keyboard.id] = current.filter(Self.isCapsMapping)
                try saveJournal(journal)
                try keyboard.writeMappings(updated)
            }
        }
        // IDs and write closures are only needed while installing or restoring the mapping.
        mappingReaders = keyboards.map { $0.readProperty }
        if keyboards.isEmpty { client = nil }
        return keyboards.count
    }

    func restore() throws {
        mappingReaders = []
        defer { client = nil }
        var journal = try loadJournal()
        guard !journal.originalCaps.isEmpty else {
            try saveJournal(journal)
            return
        }
        var firstError: Error?
        for keyboard in try keyboards() {
            guard let original = journal.originalCaps[keyboard.id] else { continue }
            do {
                let current = try Self.decodeMappings(keyboard.readProperty())
                let restored = try Self.restoring(in: current, originalCaps: original)
                if restored != current {
                    try keyboard.writeMappings(restored)
                }
                journal.originalCaps.removeValue(forKey: keyboard.id)
                try saveJournal(journal)
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError {
            throw firstError
        }
    }

    private static func isCapsMapping(_ entry: Entry) -> Bool {
        entry[sourceKey] == capsUsage
    }

    private static func validateOriginalCaps(_ mappings: [Entry]) throws {
        try validate(mappings)
        guard mappings.allSatisfy(isCapsMapping) else {
            throw NoCapsError("NoCaps' recovery file contains an invalid Caps Lock mapping.")
        }
    }

    private static func validate(_ mappings: [Entry]) throws {
        guard mappings.allSatisfy({ $0[sourceKey] != nil && $0[destinationKey] != nil }) else {
            throw NoCapsError("The keyboard has an invalid UserKeyMapping property. NoCaps left it unchanged.")
        }
    }

    private func keyboards() throws -> [Keyboard] {
        if let listKeyboards { return try listKeyboards() }
        // IOKit requires keeping the client alive while any IOHIDServiceClient from it is queried.
        let client = self.client ?? IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        self.client = client
        guard let services = IOHIDEventSystemClientCopyServices(client) else {
            throw NoCapsError(
                "macOS did not provide access to keyboard services. Check NoCaps' permissions and reopen it.")
        }
        let numberTypeID = Self.cf.numberTypeID
        let count = CFArrayGetCount(services)
        var result: [Keyboard] = []
        for index in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(services, index) else { continue }
            let conforms = Unmanaged<IOHIDServiceClient>.fromOpaque(raw)._withUnsafeGuaranteedRef { service in
                IOHIDServiceClientConformsTo(service, 1, 6) != 0
            }
            guard conforms else { continue }
            let service = Unmanaged<IOHIDServiceClient>.fromOpaque(raw).takeUnretainedValue()
            guard let id = IOHIDServiceClientGetRegistryID(service) as? NSNumber,
                CFGetTypeID(id) == numberTypeID
            else {
                throw NoCapsError("macOS returned an invalid keyboard identifier. NoCaps left it unchanged.")
            }
            result.append(
                Keyboard(
                    id: id.stringValue,
                    readProperty: { IOHIDServiceClientCopyProperty(service, Self.propertyKey) },
                    writeMappings: { try Self.setMappings($0, for: service) }
                ))
        }
        return result
    }

    // Packed little-endian bytes of "HIDKeyboardModifierMappingSrc"/"Dst" (29 bytes).
    @inline(__always)
    private static func matchesMappingPrefix(_ cStr: UnsafePointer<CChar>) -> Bool {
        let p = UnsafeRawPointer(cStr)
        return UInt64(littleEndian: p.loadUnaligned(fromByteOffset: 0, as: UInt64.self)) == 0x6F62_7965_4B44_4948
            && UInt64(littleEndian: p.loadUnaligned(fromByteOffset: 8, as: UInt64.self)) == 0x6669_646F_4D64_7261
            && UInt64(littleEndian: p.loadUnaligned(fromByteOffset: 16, as: UInt64.self)) == 0x6970_7061_4D72_6569
    }

    @inline(__always)
    private static func classifyKey(
        _ keyPtr: UnsafeRawPointer,
        cf: CFConstants,
        lastSource: inout UnsafeRawPointer?,
        lastDest: inout UnsafeRawPointer?,
        lastOther: inout UnsafeRawPointer?
    ) -> KeyKind {
        if keyPtr == lastSource { return .source }
        if keyPtr == lastDest { return .destination }
        if keyPtr == lastOther { return .other }
        return classifyKeySlow(keyPtr, cf: cf, lastSource: &lastSource, lastDest: &lastDest, lastOther: &lastOther)
    }

    @inline(never)
    private static func classifyKeySlow(
        _ keyPtr: UnsafeRawPointer,
        cf: CFConstants,
        lastSource: inout UnsafeRawPointer?,
        lastDest: inout UnsafeRawPointer?,
        lastOther: inout UnsafeRawPointer?
    ) -> KeyKind {
        Unmanaged<AnyObject>.fromOpaque(keyPtr)._withUnsafeGuaranteedRef { keyRef in
            guard CFGetTypeID(keyRef) == cf.stringTypeID else { return .invalid }
            return Unmanaged<CFString>.fromOpaque(keyPtr)._withUnsafeGuaranteedRef { str in
                if let cStr = CFStringGetCStringPtr(str, 0x0600) {
                    if cStr[0] != 0x48 {
                        lastOther = keyPtr
                        return .other
                    }
                    if CFStringGetLength(str) == 29 {
                        let tail = UInt64(
                            littleEndian: UnsafeRawPointer(cStr).loadUnaligned(fromByteOffset: 21, as: UInt64.self))
                        if tail == 0x6372_5367_6E69_7070 && matchesMappingPrefix(cStr) {
                            lastSource = keyPtr
                            return .source
                        }
                        if tail == 0x7473_4467_6E69_7070 && matchesMappingPrefix(cStr) {
                            lastDest = keyPtr
                            return .destination
                        }
                    }
                    lastOther = keyPtr
                    return .other
                }
                let matchedSource = Unmanaged<AnyObject>.fromOpaque(cf.sourceKeyPtr)._withUnsafeGuaranteedRef {
                    CFEqual(keyRef, $0)
                }
                if matchedSource {
                    lastSource = keyPtr
                    return .source
                }
                let matchedDest = Unmanaged<AnyObject>.fromOpaque(cf.destinationKeyPtr)._withUnsafeGuaranteedRef {
                    CFEqual(keyRef, $0)
                }
                if matchedDest {
                    lastDest = keyPtr
                    return .destination
                }
                lastOther = keyPtr
                return .other
            }
        }
    }

    @inline(__always)
    private static func usage(_ raw: UnsafeRawPointer?, numberTypeID: CFTypeID) throws -> UInt64 {
        guard let raw else { throw unreadable }
        return try Unmanaged<AnyObject>.fromOpaque(raw)._withUnsafeGuaranteedRef { ref in
            guard CFGetTypeID(ref) == numberTypeID else { throw unreadable }
            return try Unmanaged<CFNumber>.fromOpaque(raw)._withUnsafeGuaranteedRef { number in
                guard !CFNumberIsFloatType(number) else { throw unreadable }
                var signed: Int64 = 0
                if CFNumberGetValue(number, .sInt64Type, &signed), signed >= 0 {
                    return UInt64(bitPattern: signed)
                }
                return try usageLargeUnsigned(raw)
            }
        }
    }

    @inline(never)
    private static func usageLargeUnsigned(_ raw: UnsafeRawPointer) throws -> UInt64 {
        try Unmanaged<NSNumber>.fromOpaque(raw)._withUnsafeGuaranteedRef { nsNumber in
            guard let value = UInt64(exactly: nsNumber) else { throw unreadable }
            return value
        }
    }

    @inline(never)
    private static func decodeUsage(_ raw: UnsafeRawPointer?, numberTypeID: CFTypeID) throws -> UInt64 {
        try usage(raw, numberTypeID: numberTypeID)
    }

    @inline(never)
    static func decodeMappings(_ property: CFTypeRef?) throws -> [Entry] {
        guard let property else { return [] }
        let cf = Self.cf
        guard CFGetTypeID(property) == cf.arrayTypeID else { throw unreadable }
        let rawArray = Unmanaged.passUnretained(property).toOpaque()
        return try Unmanaged<CFArray>.fromOpaque(rawArray)._withUnsafeGuaranteedRef { entries in
            let count = CFArrayGetCount(entries)
            if count == 0 { return [] }
            var result: [Entry] = []
            result.reserveCapacity(count)

            for index in 0..<count {
                guard let rawEntry = CFArrayGetValueAtIndex(entries, index) else { throw unreadable }
                let entry: Entry? = try Unmanaged<AnyObject>.fromOpaque(rawEntry)._withUnsafeGuaranteedRef { entryRef in
                    guard CFGetTypeID(entryRef) == cf.dictionaryTypeID else { throw unreadable }
                    return try Unmanaged<CFDictionary>.fromOpaque(rawEntry)._withUnsafeGuaranteedRef { dict in
                        let entryCount = CFDictionaryGetCount(dict)
                        guard entryCount >= 2 else { throw unreadable }
                        let buffer = UnsafeMutablePointer<UnsafeRawPointer?>.allocate(capacity: entryCount * 2)
                        defer { buffer.deallocate() }
                        let values = buffer.advanced(by: entryCount)
                        CFDictionaryGetKeysAndValues(dict, buffer, values)

                        var parsed = Entry(minimumCapacity: entryCount)
                        for idx in 0..<entryCount {
                            guard let keyPtr = buffer[idx], let valPtr = values[idx] else { throw unreadable }
                            let isString = Unmanaged<AnyObject>.fromOpaque(keyPtr)._withUnsafeGuaranteedRef {
                                CFGetTypeID($0) == cf.stringTypeID
                            }
                            guard isString else { throw unreadable }
                            let key = Unmanaged<CFString>.fromOpaque(keyPtr).takeUnretainedValue() as String
                            parsed[key] = try decodeUsage(valPtr, numberTypeID: cf.numberTypeID)
                        }
                        guard let sourceVal = parsed[sourceKey], let destVal = parsed[destinationKey] else {
                            throw NoCapsError(
                                "The keyboard has an invalid UserKeyMapping property. NoCaps left it unchanged.")
                        }
                        if count == 1 && entryCount == 2 && sourceVal == capsUsage && destVal == reservedUsage {
                            return nil
                        }
                        return parsed
                    }
                }
                if let entry {
                    result.append(entry)
                } else {
                    return ownedMappings
                }
            }
            return result
        }
    }

    private static func setMappings(_ mappings: [Entry], for service: IOHIDServiceClient) throws {
        guard IOHIDServiceClientSetProperty(service, propertyKey, mappings as CFArray) else {
            throw NoCapsError(
                "macOS refused to update Caps Lock. NoCaps kept its recovery file; reopen it to restore the key.")
        }
        guard try decodeMappings(IOHIDServiceClientCopyProperty(service, propertyKey)) == mappings else {
            throw NoCapsError(
                "The Caps Lock mapping could not be verified. NoCaps kept its recovery file; reopen it to restore the key."
            )
        }
    }

    private func loadJournal() throws -> Journal {
        let bootSession = try currentBootSession()
        guard FileManager.default.fileExists(atPath: journalURL.path) else { return Journal(bootSession: bootSession) }
        do {
            let data = try Data(contentsOf: journalURL)
            guard let fields = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                let session = fields["bootSession"] as? String,
                let originals = fields["originalCaps"] as? [String: Any]
            else { throw Self.unreadable }
            guard session == bootSession else { return Journal(bootSession: bootSession) }
            let originalCaps = try originals.mapValues { try Self.decodeMappings($0 as CFTypeRef) }
            try originalCaps.values.forEach(Self.validateOriginalCaps)
            return Journal(bootSession: session, originalCaps: originalCaps)
        } catch {
            throw NoCapsError(
                "NoCaps could not read its keyboard recovery file. Caps Lock was left unchanged. File: \(journalURL.path)"
            )
        }
    }

    private func saveJournal(_ journal: Journal) throws {
        let files = FileManager.default
        if journal.originalCaps.isEmpty {
            if files.fileExists(atPath: journalURL.path) {
                try files.removeItem(at: journalURL)
            }
            return
        }
        try files.createDirectory(at: journalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fields: [String: Any] = ["bootSession": journal.bootSession, "originalCaps": journal.originalCaps]
        let data = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
        try data.write(to: journalURL, options: .atomic)
    }

    @inline(never)
    private func currentBootSession() throws -> String {
        if let cached = Self.cachedBootSession { return cached }
        let unavailable = NoCapsError(
            "NoCaps could not identify this macOS boot session. Caps Lock was left unchanged.")
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { throw unavailable }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &bytes, &size, nil, 0) == 0,
            size > 1, size <= bytes.count, bytes[size - 1] == 0
        else { throw unavailable }
        let session = String(cString: bytes)
        Self.cachedBootSession = session
        return session
    }
}

// Observe arrivals and removals without retaining an IOHIDDevice for every keyboard.
private final class KeyboardNotifications {
    private let port: IONotificationPortRef
    private var terminatedIterator: io_iterator_t = 0
    private var matchedIterator: io_iterator_t = 0
    private let changed: () -> Void
    private(set) var hasInitialDevices = false

    init?(usage: [String: Any], changed: @escaping () -> Void) {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return nil }
        self.port = port
        self.changed = changed
        guard let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() else { return nil }
        var matching = usage
        matching[kIOProviderClassKey] = kIOHIDDeviceKey
        let callback: IOServiceMatchingCallback = { context, iterator in
            guard let context, KeyboardNotifications.drain(iterator) else { return }
            Unmanaged<KeyboardNotifications>.fromOpaque(context).takeUnretainedValue().changed()
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard
            IOServiceAddMatchingNotification(
                port, kIOTerminatedNotification, matching as CFDictionary, callback, context, &terminatedIterator
            ) == KERN_SUCCESS
        else { return nil }
        if Self.drain(terminatedIterator) { hasInitialDevices = true }
        guard
            IOServiceAddMatchingNotification(
                port, kIOFirstMatchNotification, matching as CFDictionary, callback, context, &matchedIterator
            ) == KERN_SUCCESS
        else { return nil }
        if Self.drain(matchedIterator) { hasInitialDevices = true }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    // Draining the iterator arms it for the next notification, including at registration.
    private static func drain(_ iterator: io_iterator_t) -> Bool {
        var found = false
        while true {
            let device = IOIteratorNext(iterator)
            guard device != 0 else { return found }
            IOObjectRelease(device)
            found = true
        }
    }

    deinit {
        if terminatedIterator != 0 { IOObjectRelease(terminatedIterator) }
        if matchedIterator != 0 { IOObjectRelease(matchedIterator) }
        IONotificationPortDestroy(port)
    }
}
