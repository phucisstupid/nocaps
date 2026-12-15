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

    static let capsUsage: UInt64 = 0x7_0000_0039
    static let reservedUsage: UInt64 = 0x7_0000_006F
    static let sourceKey = "HIDKeyboardModifierMappingSrc"
    static let destinationKey = "HIDKeyboardModifierMappingDst"
    private static let ownedEntry: Entry = [sourceKey: capsUsage, destinationKey: reservedUsage]
    private static let ownedMappings = [ownedEntry]
    private static let sourceCFKey = sourceKey as CFString
    private static let destinationCFKey = destinationKey as CFString
    private static let propertyKey = "UserKeyMapping" as CFString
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
    private var manager: IOHIDManager?
    private var mappingReaders: [() throws -> CFTypeRef?] = []
    private var serviceCheckTimer: CFRunLoopTimer?
    private var keyboardChangePending = false
    var onKeyboardsChanged: ((Bool) -> Void)?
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
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOHIDManagerOptions.independentDevices.rawValue)
        self.manager = manager
        let callback: IOHIDDeviceCallback = { context, _, _, _ in
            guard let context else { return }
            Unmanaged<KeyboardMapping>.fromOpaque(context).takeUnretainedValue().keyboardsChanged()
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, callback, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, callback, context)
        IOHIDManagerSetDeviceMatching(
            manager, [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 6] as CFDictionary)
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

    static func verify(property: CFTypeRef?) throws {
        guard let property else { throw capsChanged }
        guard CFGetTypeID(property) == CFArrayGetTypeID() else { throw unreadable }
        let entries = unsafeBitCast(property, to: CFArray.self)
        let count = CFArrayGetCount(entries)
        guard count > 0 else { throw capsChanged }
        let dictTypeID = CFDictionaryGetTypeID()
        let stringTypeID = CFStringGetTypeID()
        let numberTypeID = CFNumberGetTypeID()
        var foundCaps = false

        for index in 0..<count {
            guard let rawEntry = CFArrayGetValueAtIndex(entries, index) else { throw unreadable }
            let entryRef = Unmanaged<AnyObject>.fromOpaque(rawEntry).takeUnretainedValue()
            guard CFGetTypeID(entryRef) == dictTypeID else { throw unreadable }
            let entry = unsafeBitCast(entryRef, to: CFDictionary.self)
            let entryCount = CFDictionaryGetCount(entry)
            guard entryCount >= 2 else { throw unreadable }
            try withUnsafeTemporaryAllocation(of: UnsafeRawPointer?.self, capacity: entryCount * 2) { buffer in
                let keys = buffer.baseAddress!
                let values = keys.advanced(by: entryCount)
                CFDictionaryGetKeysAndValues(entry, keys, values)
                var source: UInt64?
                var destination: UInt64?
                for idx in 0..<entryCount {
                    guard let keyPtr = keys[idx], let valPtr = values[idx] else { throw unreadable }
                    let keyRef = Unmanaged<AnyObject>.fromOpaque(keyPtr).takeUnretainedValue()
                    guard CFGetTypeID(keyRef) == stringTypeID else { throw unreadable }
                    let value = try usage(valPtr, numberTypeID: numberTypeID)
                    if CFEqual(keyRef, sourceCFKey) {
                        source = value
                    } else if CFEqual(keyRef, destinationCFKey) {
                        destination = value
                    }
                }
                guard let source, let destination else { throw unreadable }
                if source == capsUsage {
                    guard !foundCaps, entryCount == 2, destination == reservedUsage else { throw capsChanged }
                    foundCaps = true
                } else if source == reservedUsage || destination == reservedUsage {
                    throw reservedConflict
                }
            }
        }
        guard foundCaps else { throw capsChanged }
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
        mappingReaders = keyboards.map(\.readProperty)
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
        if let firstError { throw firstError }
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
        let numberTypeID = CFNumberGetTypeID()
        let count = CFArrayGetCount(services)
        var result: [Keyboard] = []
        for index in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(services, index) else { continue }
            let service = Unmanaged<IOHIDServiceClient>.fromOpaque(raw).takeUnretainedValue()
            guard IOHIDServiceClientConformsTo(service, 1, 6) != 0 else { continue }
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

    private static func usage(_ raw: UnsafeRawPointer, numberTypeID: CFTypeID) throws -> UInt64 {
        let ref = Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue()
        guard CFGetTypeID(ref) == numberTypeID else { throw unreadable }
        let number = unsafeBitCast(ref, to: CFNumber.self)
        guard !CFNumberIsFloatType(number) else { throw unreadable }
        var signed: Int64 = 0
        if CFNumberGetValue(number, .sInt64Type, &signed), signed >= 0 {
            return UInt64(bitPattern: signed)
        }
        guard let value = UInt64(exactly: unsafeBitCast(ref, to: NSNumber.self)) else { throw unreadable }
        return value
    }

    static func decodeMappings(_ property: CFTypeRef?) throws -> [Entry] {
        guard let property else { return [] }
        guard CFGetTypeID(property) == CFArrayGetTypeID() else { throw unreadable }
        let entries = unsafeBitCast(property, to: CFArray.self)
        let count = CFArrayGetCount(entries)
        if count == 0 { return [] }
        let dictTypeID = CFDictionaryGetTypeID()
        let stringTypeID = CFStringGetTypeID()
        let numberTypeID = CFNumberGetTypeID()
        var result: [Entry] = []
        result.reserveCapacity(count)

        for index in 0..<count {
            guard let rawEntry = CFArrayGetValueAtIndex(entries, index) else { throw unreadable }
            let entryRef = Unmanaged<AnyObject>.fromOpaque(rawEntry).takeUnretainedValue()
            guard CFGetTypeID(entryRef) == dictTypeID else { throw unreadable }
            let dict = unsafeBitCast(entryRef, to: CFDictionary.self)
            let entryCount = CFDictionaryGetCount(dict)
            guard entryCount >= 2 else { throw unreadable }
            let parsed = try withUnsafeTemporaryAllocation(of: UnsafeRawPointer?.self, capacity: entryCount * 2) {
                buffer -> Entry in
                let keys = buffer.baseAddress!
                let values = keys.advanced(by: entryCount)
                CFDictionaryGetKeysAndValues(dict, keys, values)
                var entry = Entry(minimumCapacity: entryCount)
                for idx in 0..<entryCount {
                    guard let keyPtr = keys[idx], let valPtr = values[idx] else { throw unreadable }
                    let keyRef = Unmanaged<AnyObject>.fromOpaque(keyPtr).takeUnretainedValue()
                    guard CFGetTypeID(keyRef) == stringTypeID else { throw unreadable }
                    entry[unsafeBitCast(keyRef, to: CFString.self) as String] = try usage(
                        valPtr, numberTypeID: numberTypeID)
                }
                guard entry[sourceKey] != nil, entry[destinationKey] != nil else {
                    throw NoCapsError("The keyboard has an invalid UserKeyMapping property. NoCaps left it unchanged.")
                }
                return entry
            }
            result.append(parsed)
        }
        return result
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
            if files.fileExists(atPath: journalURL.path) { try files.removeItem(at: journalURL) }
            return
        }
        try files.createDirectory(at: journalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fields: [String: Any] = ["bootSession": journal.bootSession, "originalCaps": journal.originalCaps]
        let data = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
        try data.write(to: journalURL, options: .atomic)
    }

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
