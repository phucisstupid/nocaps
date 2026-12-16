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
    private static let bootSessionKey = "bootSession" as CFString
    private static let originalCapsKey = "originalCaps" as CFString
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
    private var serviceClients: [IOHIDServiceClient] = []
    private var mappingReaders: [() throws -> CFTypeRef?] = []
    private var serviceCheckTimer: CFRunLoopTimer?
    private var keyboardChangePending = false
    var onKeyboardsChanged: ((Bool) -> Void)?
    private let journalPath: String
    private let listKeyboards: (() throws -> [Keyboard])?

    convenience init(journalURL: URL?, keyboards: (() throws -> [Keyboard])? = nil) {
        self.init(journalPath: journalURL?.path, keyboards: keyboards)
    }

    init(journalPath: String? = nil, keyboards: (() throws -> [Keyboard])? = nil) {
        self.journalPath = journalPath ?? Self.defaultJournalPath()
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
        IOHIDManagerSetDeviceMatching(manager, Self.makeKeyboardMatchingDictionary())
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    private func keyboardsChanged() {
        serviceClients = []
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
        for service in serviceClients {
            try Self.verify(property: IOHIDServiceClientCopyProperty(service, Self.propertyKey))
        }
        for read in mappingReaders {
            try Self.verify(property: read())
        }
    }

    private func installMapping(
        id: String, read: () throws -> CFTypeRef?, write: ([Entry]) throws -> Void, journal: inout Journal
    ) throws {
        if journal.originalCaps[id] != nil {
            try Self.verify(property: read())
        } else {
            let current = try Self.decodeMappings(read())
            let updated = try Self.installing(in: current)
            journal.originalCaps[id] = current.filter(Self.isCapsMapping)
            try saveJournal(journal)
            try write(updated)
        }
    }

    private func restoreMapping(
        id: String, read: () throws -> CFTypeRef?, write: ([Entry]) throws -> Void, journal: inout Journal
    ) throws {
        guard let original = journal.originalCaps[id] else { return }
        let current = try Self.decodeMappings(read())
        let restored = try Self.restoring(in: current, originalCaps: original)
        if restored != current { try write(restored) }
        journal.originalCaps.removeValue(forKey: id)
        try saveJournal(journal)
    }

    func apply() throws -> Int {
        var journal = try loadJournal()
        if let listKeyboards {
            let keyboards = try listKeyboards()
            for keyboard in keyboards {
                try installMapping(
                    id: keyboard.id, read: keyboard.readProperty, write: keyboard.writeMappings, journal: &journal)
            }
            serviceClients = []
            mappingReaders = keyboards.map(\.readProperty)
            return keyboards.count
        }
        let keyboards = try liveKeyboards()
        for keyboard in keyboards {
            let service = keyboard.service
            try installMapping(
                id: keyboard.id,
                read: { IOHIDServiceClientCopyProperty(service, Self.propertyKey) },
                write: { try Self.setMappings($0, for: service) },
                journal: &journal)
        }
        mappingReaders = []
        serviceClients = keyboards.map(\.service)
        if serviceClients.isEmpty { client = nil }
        return serviceClients.count
    }

    func restore() throws {
        serviceClients = []
        mappingReaders = []
        defer { client = nil }
        var journal = try loadJournal()
        guard !journal.originalCaps.isEmpty else {
            try saveJournal(journal)
            return
        }
        var firstError: Error?
        if let listKeyboards {
            for keyboard in try listKeyboards() {
                do {
                    try restoreMapping(
                        id: keyboard.id, read: keyboard.readProperty, write: keyboard.writeMappings, journal: &journal)
                } catch {
                    firstError = firstError ?? error
                }
            }
        } else {
            for keyboard in try liveKeyboards() {
                let service = keyboard.service
                do {
                    try restoreMapping(
                        id: keyboard.id,
                        read: { IOHIDServiceClientCopyProperty(service, Self.propertyKey) },
                        write: { try Self.setMappings($0, for: service) },
                        journal: &journal)
                } catch {
                    firstError = firstError ?? error
                }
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

    private func liveKeyboards() throws -> [(id: String, service: IOHIDServiceClient)] {
        // IOKit requires keeping the client alive while any IOHIDServiceClient from it is queried.
        let client = self.client ?? IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        self.client = client
        guard let services = IOHIDEventSystemClientCopyServices(client) else {
            throw NoCapsError(
                "macOS did not provide access to keyboard services. Check NoCaps' permissions and reopen it.")
        }
        let count = CFArrayGetCount(services)
        var result: [(id: String, service: IOHIDServiceClient)] = []
        try withExtendedLifetime(services) {
            for index in 0..<count {
                guard let raw = CFArrayGetValueAtIndex(services, index) else { continue }
                let service = Unmanaged<IOHIDServiceClient>.fromOpaque(raw).takeUnretainedValue()
                guard IOHIDServiceClientConformsTo(service, 1, 6) != 0 else { continue }
                guard let id = Self.registryIDString(IOHIDServiceClientGetRegistryID(service)) else {
                    throw NoCapsError("macOS returned an invalid keyboard identifier. NoCaps left it unchanged.")
                }
                result.append((id: id, service: service))
            }
        }
        return result
    }

    private static func registryIDString(_ idRef: CFTypeRef?) -> String? {
        guard let idRef, CFGetTypeID(idRef) == CFNumberGetTypeID() else { return nil }
        return withExtendedLifetime(idRef) {
            let number = unsafeBitCast(idRef, to: CFNumber.self)
            guard !CFNumberIsFloatType(number) else { return nil }
            var signed: Int64 = 0
            if CFNumberGetValue(number, .sInt64Type, &signed) {
                return String(signed)
            }
            if let value = UInt64(exactly: unsafeBitCast(idRef, to: NSNumber.self)) {
                return String(value)
            }
            return nil
        }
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
        guard IOHIDServiceClientSetProperty(service, propertyKey, makeCFMappings(mappings)) else {
            throw NoCapsError(
                "macOS refused to update Caps Lock. NoCaps kept its recovery file; reopen it to restore the key.")
        }
        guard try decodeMappings(IOHIDServiceClientCopyProperty(service, propertyKey)) == mappings else {
            throw NoCapsError(
                "The Caps Lock mapping could not be verified. NoCaps kept its recovery file; reopen it to restore the key."
            )
        }
    }

    private static func defaultJournalPath() -> String {
        let home: String
        if let env = getenv("HOME"), env[0] != 0 {
            home = String(cString: env)
        } else if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir, dir[0] != 0 {
            home = String(cString: dir)
        } else {
            home = ""
        }
        let base = home.hasSuffix("/") ? String(home.dropLast()) : home
        return "\(base)/Library/Application Support/NoCaps/keyboard-mapping.plist"
    }

    private static func cfDictValue(_ dict: CFDictionary, key: CFString) -> UnsafeRawPointer? {
        withExtendedLifetime(key) {
            CFDictionaryGetValue(dict, Unmanaged.passUnretained(key).toOpaque())
        }
    }

    private static func cfDictSet(_ dict: CFMutableDictionary, key: CFString, value: CFTypeRef) {
        withExtendedLifetime(key) {
            withExtendedLifetime(value) {
                CFDictionarySetValue(
                    dict,
                    Unmanaged.passUnretained(key).toOpaque(),
                    Unmanaged.passUnretained(value).toOpaque()
                )
            }
        }
    }

    private static func makeCFNumber(_ value: UInt64) -> CFNumber {
        if value <= UInt64(Int64.max) {
            var signed = Int64(value)
            return CFNumberCreate(kCFAllocatorDefault, .sInt64Type, &signed)
        }
        return NSNumber(value: value) as CFNumber
    }

    private static func makeCFMappings(_ mappings: [Entry]) -> CFArray {
        var arrayCallbacks = kCFTypeArrayCallBacks
        var keyCallbacks = kCFTypeDictionaryKeyCallBacks
        var valueCallbacks = kCFTypeDictionaryValueCallBacks
        let array = CFArrayCreateMutable(kCFAllocatorDefault, mappings.count, &arrayCallbacks)!
        for entry in mappings {
            let dict = CFDictionaryCreateMutable(kCFAllocatorDefault, entry.count, &keyCallbacks, &valueCallbacks)!
            for (key, value) in entry {
                cfDictSet(dict, key: key as CFString, value: makeCFNumber(value))
            }
            withExtendedLifetime(dict) {
                CFArrayAppendValue(array, Unmanaged.passUnretained(dict).toOpaque())
            }
        }
        return array
    }

    private static func makeKeyboardMatchingDictionary() -> CFDictionary {
        var keyCallbacks = kCFTypeDictionaryKeyCallBacks
        var valueCallbacks = kCFTypeDictionaryValueCallBacks
        let dict = CFDictionaryCreateMutable(kCFAllocatorDefault, 2, &keyCallbacks, &valueCallbacks)!
        var page: Int32 = 1
        var usage: Int32 = 6
        let pageNum = CFNumberCreate(kCFAllocatorDefault, .sInt32Type, &page)!
        let usageNum = CFNumberCreate(kCFAllocatorDefault, .sInt32Type, &usage)!
        cfDictSet(dict, key: kIOHIDDeviceUsagePageKey as CFString, value: pageNum)
        cfDictSet(dict, key: kIOHIDDeviceUsageKey as CFString, value: usageNum)
        return dict
    }

    private static func readFileBytes(atPath path: String) throws -> [UInt8]? {
        let fd = open(path, O_RDONLY | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT { return nil }
            throw unreadable
        }
        defer { _ = close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { throw unreadable }
        let maxBytes = 16 * 1024 * 1024
        guard st.st_size > 0, st.st_size <= maxBytes else { throw unreadable }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(Int(st.st_size))
        var chunk = [UInt8](repeating: 0, count: min(Int(st.st_size), 16384))
        while true {
            let count = chunk.withUnsafeMutableBytes { buf in
                read(fd, buf.baseAddress, buf.count)
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw unreadable
            }
            if count == 0 { break }
            if bytes.count + count > maxBytes { throw unreadable }
            bytes.append(contentsOf: chunk[..<count])
        }
        return bytes
    }

    private static func parentDirectory(of path: String) -> String {
        var trimmed = path
        while trimmed.count > 1 && trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let slash = trimmed.lastIndex(of: "/") else { return "." }
        if slash == trimmed.startIndex { return "/" }
        return String(trimmed[..<slash])
    }

    private static func ensureDirectoryExists(_ directory: String) throws {
        var st = stat()
        if stat(directory, &st) == 0 {
            guard (st.st_mode & S_IFMT) == S_IFDIR else {
                throw NoCapsError("NoCaps could not create its recovery directory: \(directory)")
            }
            return
        }
        var bytes = Array(directory.utf8CString)
        let length = bytes.count - 1
        var index = 1
        while index <= length {
            if index == length || bytes[index] == 0x2F {
                let saved = bytes[index]
                bytes[index] = 0
                let created = mkdir(bytes, 0o755) == 0
                let existsDir =
                    !created && errno == EEXIST && stat(bytes, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
                bytes[index] = saved
                if !created && !existsDir {
                    throw NoCapsError("NoCaps could not create its recovery directory: \(directory)")
                }
            }
            index += 1
        }
    }

    private static func writeAtomically(_ data: CFData, toPath destination: String, inDirectory directory: String)
        throws
    {
        let writeError = NoCapsError("NoCaps could not save its keyboard recovery file. File: \(destination)")
        let prefix =
            directory == "/" ? "/.keyboard-mapping.tmp.XXXXXX" : "\(directory)/.keyboard-mapping.tmp.XXXXXX"
        var template = Array(prefix.utf8CString)
        let fd = mkstemp(&template)
        guard fd >= 0 else { throw writeError }
        let tmpPath = String(cString: template)
        var closed = false
        var renamed = false
        defer {
            if !closed { _ = close(fd) }
            if !renamed { _ = unlink(tmpPath) }
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        try withExtendedLifetime(data) {
            let total = CFDataGetLength(data)
            if total > 0, let bytes = CFDataGetBytePtr(data) {
                var offset = 0
                while offset < total {
                    let written = write(fd, bytes.advanced(by: offset), total - offset)
                    if written < 0 {
                        if errno == EINTR { continue }
                        throw writeError
                    }
                    if written == 0 { throw writeError }
                    offset += written
                }
            }
        }
        while fsync(fd) != 0 {
            if errno == EINTR { continue }
            throw writeError
        }
        closed = true
        if close(fd) != 0 { throw writeError }
        guard rename(tmpPath, destination) == 0 else { throw writeError }
        renamed = true
    }

    private func loadJournal() throws -> Journal {
        let bootSession = try currentBootSession()
        let journalError = NoCapsError(
            "NoCaps could not read its keyboard recovery file. Caps Lock was left unchanged. File: \(journalPath)"
        )
        let bytes: [UInt8]
        do {
            guard let loaded = try Self.readFileBytes(atPath: journalPath) else {
                return Journal(bootSession: bootSession)
            }
            bytes = loaded
        } catch {
            throw journalError
        }
        do {
            let plist: CFPropertyList? = bytes.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress,
                    let cfData = CFDataCreateWithBytesNoCopy(
                        kCFAllocatorDefault, base, buffer.count, kCFAllocatorNull)
                else { return nil }
                return CFPropertyListCreateWithData(kCFAllocatorDefault, cfData, 0, nil, nil)?.takeRetainedValue()
            }
            guard let plist, CFGetTypeID(plist) == CFDictionaryGetTypeID() else { throw Self.unreadable }
            return try withExtendedLifetime(plist) {
                let root = unsafeBitCast(plist, to: CFDictionary.self)
                guard let rawSession = Self.cfDictValue(root, key: Self.bootSessionKey),
                    let rawOriginals = Self.cfDictValue(root, key: Self.originalCapsKey)
                else { throw Self.unreadable }
                let sessionRef = Unmanaged<AnyObject>.fromOpaque(rawSession).takeUnretainedValue()
                guard CFGetTypeID(sessionRef) == CFStringGetTypeID() else { throw Self.unreadable }
                let session = unsafeBitCast(sessionRef, to: CFString.self) as String
                let originalsRef = Unmanaged<AnyObject>.fromOpaque(rawOriginals).takeUnretainedValue()
                guard CFGetTypeID(originalsRef) == CFDictionaryGetTypeID() else { throw Self.unreadable }
                let originals = unsafeBitCast(originalsRef, to: CFDictionary.self)
                let count = CFDictionaryGetCount(originals)
                var originalCaps: [String: [Entry]] = [:]
                if count > 0 {
                    let matchesBoot = session == bootSession
                    let stringTypeID = CFStringGetTypeID()
                    try withExtendedLifetime(originals) {
                        try withUnsafeTemporaryAllocation(of: UnsafeRawPointer?.self, capacity: count * 2) { buffer in
                            let keys = buffer.baseAddress!
                            let values = keys.advanced(by: count)
                            CFDictionaryGetKeysAndValues(originals, keys, values)
                            if matchesBoot { originalCaps.reserveCapacity(count) }
                            for idx in 0..<count {
                                guard let keyPtr = keys[idx], let valPtr = values[idx] else { throw Self.unreadable }
                                let keyRef = Unmanaged<AnyObject>.fromOpaque(keyPtr).takeUnretainedValue()
                                guard CFGetTypeID(keyRef) == stringTypeID else { throw Self.unreadable }
                                guard matchesBoot else { continue }
                                let key = unsafeBitCast(keyRef, to: CFString.self) as String
                                let valRef = Unmanaged<AnyObject>.fromOpaque(valPtr).takeUnretainedValue() as CFTypeRef
                                let decoded = try Self.decodeMappings(valRef)
                                try Self.validateOriginalCaps(decoded)
                                originalCaps[key] = decoded
                            }
                        }
                    }
                    if !matchesBoot { return Journal(bootSession: bootSession) }
                } else if session != bootSession {
                    return Journal(bootSession: bootSession)
                }
                return Journal(bootSession: session, originalCaps: originalCaps)
            }
        } catch {
            throw journalError
        }
    }

    private func saveJournal(_ journal: Journal) throws {
        if journal.originalCaps.isEmpty {
            if unlink(journalPath) != 0 && errno != ENOENT {
                throw NoCapsError("NoCaps could not remove its keyboard recovery file. File: \(journalPath)")
            }
            return
        }
        let parentDir = Self.parentDirectory(of: journalPath)
        try Self.ensureDirectoryExists(parentDir)
        var keyCallbacks = kCFTypeDictionaryKeyCallBacks
        var valueCallbacks = kCFTypeDictionaryValueCallBacks
        let originalsDict = CFDictionaryCreateMutable(
            kCFAllocatorDefault, journal.originalCaps.count, &keyCallbacks, &valueCallbacks)!
        for (id, entries) in journal.originalCaps {
            Self.cfDictSet(originalsDict, key: id as CFString, value: Self.makeCFMappings(entries))
        }
        let rootDict = CFDictionaryCreateMutable(kCFAllocatorDefault, 2, &keyCallbacks, &valueCallbacks)!
        Self.cfDictSet(rootDict, key: Self.bootSessionKey, value: journal.bootSession as CFString)
        Self.cfDictSet(rootDict, key: Self.originalCapsKey, value: originalsDict)
        guard
            let data = CFPropertyListCreateData(
                kCFAllocatorDefault, rootDict, .binaryFormat_v1_0, 0, nil
            )?.takeRetainedValue()
        else {
            throw NoCapsError("NoCaps could not encode its keyboard recovery file. File: \(journalPath)")
        }
        try Self.writeAtomically(data, toPath: journalPath, inDirectory: parentDir)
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
