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
    private static let bootSessionKey = "bootSession"
    private static let originalCapsKey = "originalCaps"
    private static let unreadable = NoCapsError(
        "The keyboard has an unreadable UserKeyMapping property. NoCaps left it unchanged.")
    private static let capsChanged = NoCapsError(
        "Another app changed Caps Lock. NoCaps paused automatically — disable that app's Caps Lock mapping before enabling NoCaps again."
    )
    private static let reservedConflict = NoCapsError(
        "F20 is already used by another keyboard mapping. Remove that mapping before enabling NoCaps.")
    private static var cachedBootSession: String?

    private struct Journal {
        var bootSession: String
        var originalCaps: [String: [Entry]] = [:]
    }

    private struct CachedKeyboard<Handle> {
        let id: String
        let handle: Handle
    }

    #if NOCAPS_CHECKS
        typealias EventSystemClientRef = AnyObject
        typealias ServiceClientRef = AnyObject

        struct LiveHIDDriver {
            let createClient: () -> AnyObject
            let copyServices: (AnyObject) -> [AnyObject]?
            let conformsToKeyboard: (AnyObject) -> Bool
            let registryID: (AnyObject) -> CFTypeRef?
            let copyProperty: (AnyObject, CFString) -> CFTypeRef?
            let setProperty: (AnyObject, CFString, CFArray) -> Bool
        }
    #else
        private typealias EventSystemClientRef = IOHIDEventSystemClient
        private typealias ServiceClientRef = IOHIDServiceClient
    #endif

    private var client: EventSystemClientRef?
    private var manager: IOHIDManager?
    private(set) var trackedDevices: Set<UInt> = []
    private var isSeedingMonitor = false
    private var serviceClients: [CachedKeyboard<ServiceClientRef>] = []
    private var mappingReaders: [CachedKeyboard<() throws -> CFTypeRef?>] = []
    private var serviceCheckTimer: CFRunLoopTimer?
    private var keyboardChangePending = false
    private var pendingTopologyCancel = false
    var onKeyboardsChanged: ((Bool) -> Void)?
    private let journalPath: String
    private let listKeyboards: (() throws -> [Keyboard])?
    #if NOCAPS_CHECKS
        private let liveHIDDriver: LiveHIDDriver?
        var hasCachedClient: Bool { client != nil }
        var cachedServiceClientCount: Int { serviceClients.count }
    #endif

    var hasScheduledServiceCheck: Bool {
        serviceCheckTimer != nil
    }

    #if NOCAPS_CHECKS
        convenience init(
            journalURL: URL?, keyboards: (() throws -> [Keyboard])? = nil, liveHIDDriver: LiveHIDDriver? = nil
        ) {
            self.init(journalPath: journalURL?.path, keyboards: keyboards, liveHIDDriver: liveHIDDriver)
        }

        init(
            journalPath: String? = nil, keyboards: (() throws -> [Keyboard])? = nil, liveHIDDriver: LiveHIDDriver? = nil
        ) {
            self.journalPath = journalPath ?? Self.defaultJournalPath()
            listKeyboards = keyboards
            self.liveHIDDriver = liveHIDDriver
        }
    #else
        convenience init(journalURL: URL?, keyboards: (() throws -> [Keyboard])? = nil) {
            self.init(journalPath: journalURL?.path, keyboards: keyboards)
        }

        init(journalPath: String? = nil, keyboards: (() throws -> [Keyboard])? = nil) {
            self.journalPath = journalPath ?? Self.defaultJournalPath()
            listKeyboards = keyboards
        }
    #endif

    deinit {
        if let serviceCheckTimer { CFRunLoopTimerInvalidate(serviceCheckTimer) }
        if let manager {
            IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        }
        // Release cached IOHIDServiceClient handles before tearing down the owning IOHIDEventSystemClient.
        let retainedClient = client.map { Unmanaged.passRetained($0) }
        defer { retainedClient?.release() }
        clearCachedServices()
        client = nil
    }

    func startMonitoring() {
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOHIDManagerOptions.independentDevices.rawValue)
        self.manager = manager
        trackedDevices.removeAll()
        let matchingCallback: IOHIDDeviceCallback = { context, _, _, device in
            guard let context else { return }
            let token = UInt(bitPattern: Unmanaged.passUnretained(device).toOpaque())
            Unmanaged<KeyboardMapping>.fromOpaque(context).takeUnretainedValue().handleDeviceMatched(token)
        }
        let removalCallback: IOHIDDeviceCallback = { context, _, _, device in
            guard let context else { return }
            let token = UInt(bitPattern: Unmanaged.passUnretained(device).toOpaque())
            Unmanaged<KeyboardMapping>.fromOpaque(context).takeUnretainedValue().handleDeviceRemoved(token)
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        seedMonitor {
            IOHIDManagerRegisterDeviceMatchingCallback(manager, matchingCallback, context)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, removalCallback, context)
            IOHIDManagerSetDeviceMatching(
                manager, [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 6] as CFDictionary)
            IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            seedTrackedDevices(from: manager)
        }
    }

    func seedMonitor(_ setup: () -> Void) {
        isSeedingMonitor = true
        defer { isSeedingMonitor = false }
        setup()
    }

    private func seedTrackedDevices(from manager: IOHIDManager) {
        guard let devices = IOHIDManagerCopyDevices(manager) else { return }
        let count = CFSetGetCount(devices)
        guard count > 0 else { return }
        var rawDevices = [UnsafeRawPointer?](repeating: nil, count: count)
        withExtendedLifetime(devices) {
            CFSetGetValues(devices, &rawDevices)
            trackedDevices.reserveCapacity(trackedDevices.count + count)
            for raw in rawDevices {
                guard let raw else { continue }
                trackedDevices.insert(UInt(bitPattern: raw))
            }
        }
    }

    func handleDeviceMatched(_ deviceToken: UInt) {
        let inserted = trackedDevices.insert(deviceToken).inserted
        guard !isSeedingMonitor, inserted else { return }
        keyboardsChanged()
    }

    func handleDeviceRemoved(_ deviceToken: UInt) {
        trackedDevices.remove(deviceToken)
        guard !isSeedingMonitor else { return }
        keyboardsChanged()
    }

    private func keyboardsChanged() {
        serviceClients = []
        mappingReaders = []
        if let serviceCheckTimer {
            CFRunLoopTimerInvalidate(serviceCheckTimer)
            self.serviceCheckTimer = nil
        }
        scheduleTopologyRefresh(cancelPress: true)
    }

    private func scheduleTopologyRefresh(cancelPress: Bool) {
        guard onKeyboardsChanged != nil else { return }
        if cancelPress { pendingTopologyCancel = true }
        guard !keyboardChangePending else { return }
        keyboardChangePending = true
        let mainRunLoop = CFRunLoopGetMain()
        CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self else { return }
            let shouldCancel = pendingTopologyCancel
            keyboardChangePending = false
            pendingTopologyCancel = false
            onKeyboardsChanged?(shouldCancel)
            if manager != nil {
                scheduleServiceCheck()
            }
        }
        CFRunLoopWakeUp(mainRunLoop)
    }

    // A device can appear before its keyboard mapping service is ready.
    private func scheduleServiceCheck() {
        let fireDate = CFAbsoluteTimeGetCurrent() + 1
        if let serviceCheckTimer, CFRunLoopTimerIsValid(serviceCheckTimer) {
            CFRunLoopTimerSetNextFireDate(serviceCheckTimer, fireDate)
            return
        }
        if let serviceCheckTimer {
            CFRunLoopTimerInvalidate(serviceCheckTimer)
            self.serviceCheckTimer = nil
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
        guard CFGetTypeID(property) == CFArrayGetTypeID(), let entries = property as? NSArray else {
            throw unreadable
        }
        guard entries.count > 0 else { throw capsChanged }
        let dictTypeID = CFDictionaryGetTypeID()
        let stringTypeID = CFStringGetTypeID()
        let numberTypeID = CFNumberGetTypeID()
        var foundCaps = false

        for rawEntry in entries {
            let entryRef = rawEntry as AnyObject
            guard CFGetTypeID(entryRef) == dictTypeID, let dict = entryRef as? NSDictionary, dict.count >= 2 else {
                throw unreadable
            }
            var source: UInt64?
            var destination: UInt64?
            for (rawKey, rawValue) in dict {
                let keyRef = rawKey as AnyObject
                guard CFGetTypeID(keyRef) == stringTypeID else { throw unreadable }
                let value = try usage(rawValue, numberTypeID: numberTypeID)
                if CFEqual(keyRef, sourceCFKey) {
                    source = value
                } else if CFEqual(keyRef, destinationCFKey) {
                    destination = value
                }
            }
            guard let source, let destination else { throw unreadable }
            if source == capsUsage {
                guard !foundCaps, dict.count == 2, destination == reservedUsage else { throw capsChanged }
                foundCaps = true
            } else if source == reservedUsage || destination == reservedUsage {
                throw reservedConflict
            }
        }
        guard foundCaps else { throw capsChanged }
    }

    @inline(never)
    private func clearCachedServices() {
        serviceClients = []
        mappingReaders = []
    }

    @inline(never)
    private func verifyServiceClients() throws -> (vanishedIDs: Set<String>, error: Error?) {
        try verifyCached(
            serviceClients,
            read: { copyServiceProperty($0) },
            fetchLiveIDs: { Set(try liveKeyboards().map(\.id)) }
        )
    }

    func verify() throws {
        if !serviceClients.isEmpty {
            let retainedClient = client.map { Unmanaged.passRetained($0) }
            defer { retainedClient?.release() }
            let result = try verifyServiceClients()
            if !result.vanishedIDs.isEmpty {
                serviceClients.removeAll { result.vanishedIDs.contains($0.id) }
            }
            if serviceClients.isEmpty { client = nil }
            if let error = result.error { throw error }
            if !result.vanishedIDs.isEmpty {
                scheduleTopologyRefresh(cancelPress: serviceClients.isEmpty)
            }
        }
        if !mappingReaders.isEmpty {
            let result = try verifyCached(
                mappingReaders,
                read: { try $0() },
                fetchLiveIDs: {
                    guard let listKeyboards else { return [] }
                    return Set(try listKeyboards().map(\.id))
                }
            )
            if !result.vanishedIDs.isEmpty {
                mappingReaders.removeAll { result.vanishedIDs.contains($0.id) }
            }
            if let error = result.error { throw error }
            if !result.vanishedIDs.isEmpty {
                scheduleTopologyRefresh(cancelPress: mappingReaders.isEmpty)
            }
        }
    }

    @inline(never)
    private func verifyCached<Handle>(
        _ cached: [CachedKeyboard<Handle>],
        read: (Handle) throws -> CFTypeRef?,
        fetchLiveIDs: () throws -> Set<String>
    ) throws -> (vanishedIDs: Set<String>, error: Error?) {
        var liveIDs: Set<String>?
        var vanishedIDs: Set<String> = []
        var verifiedError: Error?

        for entry in cached {
            do {
                try Self.verify(property: read(entry.handle))
            } catch {
                let currentLiveIDs: Set<String>
                if let known = liveIDs {
                    currentLiveIDs = known
                } else {
                    let queried = try fetchLiveIDs()
                    liveIDs = queried
                    currentLiveIDs = queried
                }
                if currentLiveIDs.contains(entry.id) {
                    verifiedError = error
                    break
                }
                vanishedIDs.insert(entry.id)
            }
        }

        return (vanishedIDs: vanishedIDs, error: verifiedError)
    }

    private struct PendingInstall {
        let id: String
        let originalCaps: [Entry]
        let updated: [Entry]
        let write: ([Entry]) throws -> Void
    }

    private func prepareInstalls(
        for keyboards: [(id: String, read: () throws -> CFTypeRef?, write: ([Entry]) throws -> Void)],
        journal: inout Journal
    ) throws -> [PendingInstall] {
        var pending: [PendingInstall] = []
        var queuedIDs: Set<String> = []
        for keyboard in keyboards {
            if journal.originalCaps[keyboard.id] != nil {
                try Self.verify(property: keyboard.read())
            } else if queuedIDs.insert(keyboard.id).inserted {
                let current = try Self.decodeMappings(keyboard.read())
                let updated = try Self.installing(in: current)
                pending.append(
                    PendingInstall(
                        id: keyboard.id,
                        originalCaps: current.filter(Self.isCapsMapping),
                        updated: updated,
                        write: keyboard.write
                    ))
            }
        }
        if !pending.isEmpty {
            for item in pending {
                journal.originalCaps[item.id] = item.originalCaps
            }
            try saveJournal(journal)
        }
        return pending
    }

    func apply() throws -> Int {
        var journal = try loadJournal()
        if let listKeyboards {
            let keyboards = try listKeyboards()
            let pending = try prepareInstalls(
                for: keyboards.map { (id: $0.id, read: $0.readProperty, write: $0.writeMappings) },
                journal: &journal)
            for item in pending {
                try item.write(item.updated)
            }
            serviceClients = []
            mappingReaders = keyboards.map { CachedKeyboard(id: $0.id, handle: $0.readProperty) }
            return keyboards.count
        }
        let keyboards = try liveKeyboards()
        let pending = try prepareInstalls(
            for: keyboards.map { keyboard in
                let service = keyboard.service
                return (
                    id: keyboard.id,
                    read: { self.copyServiceProperty(service) },
                    write: { try self.setMappings($0, for: service, retainRecoveryHint: false) }
                )
            },
            journal: &journal)
        for item in pending {
            try item.write(item.updated)
        }
        mappingReaders = []
        serviceClients = keyboards.map { CachedKeyboard(id: $0.id, handle: $0.service) }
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
        var journalChanged = false
        func restoreOne(id: String, read: () throws -> CFTypeRef?, write: ([Entry]) throws -> Void) {
            guard let original = journal.originalCaps[id] else { return }
            do {
                let current = try Self.decodeMappings(read())
                let restored = try Self.restoring(in: current, originalCaps: original)
                if restored != current { try write(restored) }
                journal.originalCaps.removeValue(forKey: id)
                journalChanged = true
            } catch {
                firstError = firstError ?? error
            }
        }
        if let listKeyboards {
            for keyboard in try listKeyboards() {
                restoreOne(id: keyboard.id, read: keyboard.readProperty, write: keyboard.writeMappings)
            }
        } else {
            for keyboard in try liveKeyboards() {
                let service = keyboard.service
                restoreOne(
                    id: keyboard.id,
                    read: { self.copyServiceProperty(service) },
                    write: { try self.setMappings($0, for: service, retainRecoveryHint: true) })
            }
        }
        if journalChanged {
            do {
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

    private func createEventSystemClient() -> EventSystemClientRef {
        #if NOCAPS_CHECKS
            if let liveHIDDriver { return liveHIDDriver.createClient() }
        #endif
        return IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    }

    private func copyServiceProperty(_ service: ServiceClientRef) -> CFTypeRef? {
        #if NOCAPS_CHECKS
            if let liveHIDDriver { return liveHIDDriver.copyProperty(service, Self.propertyKey) }
            let hidService = Unmanaged<IOHIDServiceClient>.fromOpaque(
                Unmanaged.passUnretained(service).toOpaque()
            ).takeUnretainedValue()
        #else
            let hidService = service
        #endif
        return IOHIDServiceClientCopyProperty(hidService, Self.propertyKey)
    }

    private func setServiceProperty(_ mappings: [Entry], for service: ServiceClientRef) -> Bool {
        #if NOCAPS_CHECKS
            if let liveHIDDriver { return liveHIDDriver.setProperty(service, Self.propertyKey, mappings as CFArray) }
            let hidService = Unmanaged<IOHIDServiceClient>.fromOpaque(
                Unmanaged.passUnretained(service).toOpaque()
            ).takeUnretainedValue()
        #else
            let hidService = service
        #endif
        return IOHIDServiceClientSetProperty(hidService, Self.propertyKey, mappings as CFArray)
    }

    private func copyKeyboardServices(from client: EventSystemClientRef) throws -> [(
        id: String, service: ServiceClientRef
    )]? {
        #if NOCAPS_CHECKS
            if let liveHIDDriver {
                guard let services = liveHIDDriver.copyServices(client) else { return nil }
                var result: [(id: String, service: ServiceClientRef)] = []
                for service in services {
                    guard liveHIDDriver.conformsToKeyboard(service) else { continue }
                    guard let id = Self.registryIDString(liveHIDDriver.registryID(service)) else {
                        throw NoCapsError("macOS returned an invalid keyboard identifier. NoCaps left it unchanged.")
                    }
                    result.append((id: id, service: service))
                }
                return result
            }
            let hidClient = Unmanaged<IOHIDEventSystemClient>.fromOpaque(
                Unmanaged.passUnretained(client).toOpaque()
            ).takeUnretainedValue()
        #else
            let hidClient = client
        #endif
        guard let services = IOHIDEventSystemClientCopyServices(hidClient) else { return nil }
        let count = CFArrayGetCount(services)
        var result: [(id: String, service: ServiceClientRef)] = []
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

    private func liveKeyboards() throws -> [(id: String, service: ServiceClientRef)] {
        // IOKit requires keeping the client alive while any IOHIDServiceClient from it is queried.
        let client = self.client ?? createEventSystemClient()
        self.client = client
        guard let result = try copyKeyboardServices(from: client) else {
            let retainedClient = Unmanaged.passRetained(client)
            defer { retainedClient.release() }
            clearCachedServices()
            self.client = nil
            throw NoCapsError(
                "macOS did not provide access to keyboard services. Check NoCaps' permissions and reopen it.")
        }
        return result
    }

    private static func registryIDString(_ idRef: CFTypeRef?) -> String? {
        guard let idRef,
            CFGetTypeID(idRef) == CFNumberGetTypeID(),
            let number = idRef as? NSNumber,
            !CFNumberIsFloatType(number as CFNumber)
        else { return nil }
        if let value = UInt64(exactly: number) { return String(value) }
        if let value = Int64(exactly: number) { return String(value) }
        return nil
    }

    private static func usage(_ raw: Any, numberTypeID: CFTypeID) throws -> UInt64 {
        let ref = raw as AnyObject
        guard CFGetTypeID(ref) == numberTypeID,
            let number = ref as? NSNumber,
            !CFNumberIsFloatType(number as CFNumber),
            let value = UInt64(exactly: number)
        else { throw unreadable }
        return value
    }

    static func decodeMappings(_ property: CFTypeRef?) throws -> [Entry] {
        guard let property else { return [] }
        guard CFGetTypeID(property) == CFArrayGetTypeID(), let entries = property as? NSArray else {
            throw unreadable
        }
        if entries.count == 0 { return [] }
        let dictTypeID = CFDictionaryGetTypeID()
        let stringTypeID = CFStringGetTypeID()
        let numberTypeID = CFNumberGetTypeID()
        var result: [Entry] = []
        result.reserveCapacity(entries.count)

        for rawEntry in entries {
            let entryRef = rawEntry as AnyObject
            guard CFGetTypeID(entryRef) == dictTypeID, let dict = entryRef as? NSDictionary, dict.count >= 2 else {
                throw unreadable
            }
            var entry = Entry(minimumCapacity: dict.count)
            for (rawKey, rawValue) in dict {
                let keyRef = rawKey as AnyObject
                guard CFGetTypeID(keyRef) == stringTypeID, let key = rawKey as? String else {
                    throw unreadable
                }
                entry[key] = try usage(rawValue, numberTypeID: numberTypeID)
            }
            guard entry[sourceKey] != nil, entry[destinationKey] != nil else {
                throw NoCapsError("The keyboard has an invalid UserKeyMapping property. NoCaps left it unchanged.")
            }
            result.append(entry)
        }
        return result
    }

    private func setMappings(_ mappings: [Entry], for service: ServiceClientRef, retainRecoveryHint: Bool) throws {
        let suffix = retainRecoveryHint ? " NoCaps kept its recovery file; reopen it to restore the key." : ""
        guard setServiceProperty(mappings, for: service) else {
            throw NoCapsError("macOS refused to update Caps Lock.\(suffix)")
        }
        guard try Self.decodeMappings(copyServiceProperty(service)) == mappings else {
            throw NoCapsError("The Caps Lock mapping could not be verified.\(suffix)")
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

    private static func readFileBytes(atPath path: String) throws -> [UInt8]? {
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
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
        guard length > 0 else {
            throw NoCapsError("NoCaps could not create its recovery directory: \(directory)")
        }
        var index = 1
        while index <= length {
            if index == length || bytes[index] == 0x2F {
                let saved = bytes[index]
                bytes[index] = 0
                let created = mkdir(bytes, 0o755) == 0
                let existsDir = !created && stat(bytes, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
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
        let dirFD = open(directory, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        if dirFD >= 0 {
            while fsync(dirFD) != 0 && errno == EINTR {}
            _ = close(dirFD)
        }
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
                    let cfData = CFDataCreate(kCFAllocatorDefault, base, buffer.count)
                else { return nil }
                return CFPropertyListCreateWithData(kCFAllocatorDefault, cfData, 0, nil, nil)?.takeRetainedValue()
            }
            guard let plist,
                CFGetTypeID(plist) == CFDictionaryGetTypeID(),
                let root = plist as? NSDictionary,
                let rawSession = root.object(forKey: Self.bootSessionKey),
                CFGetTypeID(rawSession as AnyObject) == CFStringGetTypeID(),
                let session = rawSession as? String,
                let rawOriginals = root.object(forKey: Self.originalCapsKey),
                CFGetTypeID(rawOriginals as AnyObject) == CFDictionaryGetTypeID(),
                let originals = rawOriginals as? NSDictionary
            else { throw Self.unreadable }
            let matchesBoot = session == bootSession
            let stringTypeID = CFStringGetTypeID()
            var originalCaps: [String: [Entry]] = [:]
            if matchesBoot { originalCaps.reserveCapacity(originals.count) }
            for (rawKey, rawValue) in originals {
                let keyRef = rawKey as AnyObject
                guard CFGetTypeID(keyRef) == stringTypeID, let key = rawKey as? String else {
                    throw Self.unreadable
                }
                guard matchesBoot else { continue }
                let decoded = try Self.decodeMappings(rawValue as CFTypeRef)
                try Self.validateOriginalCaps(decoded)
                originalCaps[key] = decoded
            }
            return Journal(bootSession: bootSession, originalCaps: matchesBoot ? originalCaps : [:])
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
        let root: [String: Any] = [
            Self.bootSessionKey: journal.bootSession,
            Self.originalCapsKey: journal.originalCaps,
        ]
        guard
            let data = CFPropertyListCreateData(
                kCFAllocatorDefault, root as CFDictionary, .binaryFormat_v1_0, 0, nil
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
