import Carbon
import CoreGraphics
import Darwin

final class KeyRemapper {
    enum TapKind {
        case keyboard
        case heldMouse
        case idleMouse
    }

    struct TapDriver {
        let create: (TapKind) -> CFMachPort?
        let isValid: (CFMachPort) -> Bool
        let setEnabled: (CFMachPort, Bool) -> Void
        let isEnabled: (CFMachPort) -> Bool
        let invalidate: (CFMachPort) -> Void

        init(
            create: @escaping (TapKind) -> CFMachPort?,
            isValid: @escaping (CFMachPort) -> Bool = { CFMachPortIsValid($0) },
            setEnabled: @escaping (CFMachPort, Bool) -> Void,
            isEnabled: @escaping (CFMachPort) -> Bool,
            invalidate: @escaping (CFMachPort) -> Void = { CFMachPortInvalidate($0) }
        ) {
            self.create = create
            self.isValid = isValid
            self.setEnabled = setEnabled
            self.isEnabled = isEnabled
            self.invalidate = invalidate
        }
    }

    private enum InputState: UInt8 {
        case stopped = 0
        case active = 1
        case idle = 2
    }

    private var inputState: InputState
    private var sawInput = false
    private var needsMappingVerify = false
    private var behavior: KeyBehavior
    private let mapping: KeyboardMapping
    private var eventTap: CFMachPort?
    private var eventTapSource: CFRunLoopSource?
    private var idleMouseTap: CFMachPort?
    private var idleMouseTapSource: CFRunLoopSource?
    private var heldMouseTap: CFMachPort?
    private var heldMouseTapSource: CFRunLoopSource?
    private var holdTimer: CFRunLoopTimer?
    private let eventCollector: ((KeyAction, CGEvent) -> Void)?
    private let secureInputEnabled: () -> Bool
    private let uptimeClock: (() -> UInt64)?
    private let physicalFlagsProvider: (() -> CGEventFlags)?
    private let idleMouseTapEnableOverride: ((Bool) -> Void)?
    private let heldMouseTapEnableOverride: ((Bool) -> Void)?
    private let tapDriver: TapDriver?
    private var eventSource: CGEventSource?
    private static let inactiveDeadline: CFAbsoluteTime = 63_113_904_000.0
    private static let reusableTimerInterval: CFTimeInterval = 31_536_000.0
    static let marker: Int64 = 0x4E6F_4361_7073
    static let holdTimeoutMarker: Int64 = 0x4E6F_4361_7074
    private static let controlFlags: CGEventFlags = [.maskControl, CGEventFlags(rawValue: 1)]
    private static let nonModifierKeyClassFlags: CGEventFlags = [.maskNumericPad, .maskHelp]
    private static let heldMouseEventMask: CGEventMask =
        (CGEventMask(1) << CGEventType.leftMouseDown.rawValue)
        | (CGEventMask(1) << CGEventType.leftMouseUp.rawValue)
        | (CGEventMask(1) << CGEventType.leftMouseDragged.rawValue)
        | (CGEventMask(1) << CGEventType.rightMouseDown.rawValue)
        | (CGEventMask(1) << CGEventType.rightMouseUp.rawValue)
        | (CGEventMask(1) << CGEventType.rightMouseDragged.rawValue)
        | (CGEventMask(1) << CGEventType.otherMouseDown.rawValue)
        | (CGEventMask(1) << CGEventType.otherMouseUp.rawValue)
        | (CGEventMask(1) << CGEventType.otherMouseDragged.rawValue)
        | (CGEventMask(1) << CGEventType.scrollWheel.rawValue)
    private static let onConsoleKey: CFString = kCGSessionOnConsoleKey as CFString
    private static let screenLockedKey: CFString = "CGSSessionScreenIsLocked" as CFString
    static let activeVerifyIntervalNanoseconds: UInt64 = 10_000_000_000
    private static let capsLockOnError = "Turn Caps Lock off before enabling NoCaps."
    private(set) var sessionIsActive = false
    private var accessRefreshPending = false
    private var suspendGeneration: UInt64 = 0
    private var pendingSuspendError: Error?
    private var mappingVerifyPending = false
    private var verifyGeneration: UInt64 = 0
    private var idleMouseTapAttempted = false
    private var idleMouseTapArmed = false
    private var idleMouseWakePending = false
    private var idleMouseDisablePending = false
    private var idleMouseRearmPending = false
    private var idleMouseGeneration: UInt64 = 0
    private var heldMouseTapAttempted = false
    private var heldMouseTapArmed = false
    private var heldMouseTapEnabled = false
    private var heldMouseTapNeedsEnable = false
    private var heldMouseEnablePending = false
    private var heldMouseDisablePending = false
    private var heldMouseRearmPending = false
    private var heldMouseGeneration: UInt64 = 0
    private var inEventTapCallback = false
    private var inHeldMouseCallback = false
    private var inIdleMouseCallback = false
    private var holdTimeoutControlDownPending = false
    private var lastVerifyNs: UInt64 = 0
    var onInputSuspended: ((Error?) -> Void)?
    var onWakeFromIdle: (() -> Void)?
    var onIdleMouseWake: (() -> Void)?

    init(
        mapping: KeyboardMapping = KeyboardMapping(), behavior: KeyBehavior = KeyBehavior(),
        eventCollector: ((KeyAction, CGEvent) -> Void)? = nil, acceptingInput: Bool = false,
        secureInputEnabled: @escaping () -> Bool = { IsSecureEventInputEnabled() },
        uptimeNanoseconds: (() -> UInt64)? = nil,
        physicalFlags: (() -> CGEventFlags)? = nil,
        idleMouseTapEnable: ((Bool) -> Void)? = nil,
        heldMouseTapEnable: ((Bool) -> Void)? = nil,
        tapDriver: TapDriver? = nil
    ) {
        self.inputState = acceptingInput ? .active : .stopped
        self.behavior = behavior
        self.mapping = mapping
        self.eventCollector = eventCollector
        self.secureInputEnabled = secureInputEnabled
        self.uptimeClock = uptimeNanoseconds
        self.physicalFlagsProvider = physicalFlags
        self.idleMouseTapEnableOverride = idleMouseTapEnable
        self.heldMouseTapEnableOverride = heldMouseTapEnable
        self.tapDriver = tapDriver
        self.lastVerifyNs = uptimeNanoseconds?() ?? clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    deinit {
        if let holdTimer { CFRunLoopTimerInvalidate(holdTimer) }
        if let eventTap, isTapValid(eventTap) { setTapEnabled(eventTap, enabled: false) }
        if let eventTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), eventTapSource, .commonModes)
            CFRunLoopSourceInvalidate(eventTapSource)
        }
        if let eventTap { invalidateTap(eventTap) }
        if let idleMouseTap, isTapValid(idleMouseTap) { setTapEnabled(idleMouseTap, enabled: false) }
        if let idleMouseTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), idleMouseTapSource, .commonModes)
            CFRunLoopSourceInvalidate(idleMouseTapSource)
        }
        if let idleMouseTap { invalidateTap(idleMouseTap) }
        if let heldMouseTap, isTapValid(heldMouseTap) { setTapEnabled(heldMouseTap, enabled: false) }
        if let heldMouseTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), heldMouseTapSource, .commonModes)
            CFRunLoopSourceInvalidate(heldMouseTapSource)
        }
        if let heldMouseTap { invalidateTap(heldMouseTap) }
    }

    var isRunning: Bool { eventTap != nil && inputState != .stopped }
    var hasEventTap: Bool { eventTap != nil }
    var isIdle: Bool { inputState == .idle }
    var isKeyPressed: Bool { behavior.isPressed }

    func consumeRecentInput() -> Bool {
        let recent = sawInput
        sawInput = false
        return recent
    }

    static func isConsoleSession(_ session: CFDictionary? = CGSessionCopyCurrentDictionary()) -> Bool {
        guard let session else { return false }
        return withExtendedLifetime(session) {
            guard
                let raw = CFDictionaryGetValue(session, Unmanaged.passUnretained(Self.onConsoleKey).toOpaque())
            else { return false }
            let ref = Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue()
            return CFGetTypeID(ref) == CFBooleanGetTypeID() && CFEqual(ref, kCFBooleanTrue)
        }
    }

    static func isScreenLocked(_ session: CFDictionary? = CGSessionCopyCurrentDictionary()) -> Bool {
        guard let session else { return false }
        return withExtendedLifetime(session) {
            guard
                let raw = CFDictionaryGetValue(session, Unmanaged.passUnretained(Self.screenLockedKey).toOpaque())
            else { return false }
            let ref = Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue()
            let typeID = CFGetTypeID(ref)
            if typeID == CFBooleanGetTypeID() {
                return CFEqual(ref, kCFBooleanTrue)
            }
            if typeID == CFNumberGetTypeID() {
                let number = Unmanaged<CFNumber>.fromOpaque(raw).takeUnretainedValue()
                guard !CFNumberIsFloatType(number) else { return false }
                var value: Int64 = 0
                return CFNumberGetValue(number, .sInt64Type, &value) && value != 0
            }
            return false
        }
    }

    func updateSession(isActive: Bool) throws {
        defer { sessionIsActive = isActive }
        if sessionIsActive, !isActive { try stop() }
    }

    func monitorKeyboards(_ callback: @escaping () -> Void) {
        mapping.onKeyboardsChanged = { [weak self] topologyChanged in
            if topologyChanged { self?.cancelPress() }
            callback()
        }
        mapping.startMonitoring()
    }

    @discardableResult
    func checkEventTapEnabled() -> Bool {
        guard let eventTap else { return true }
        if inputState == .stopped { return false }
        if !isTapValid(eventTap) || !isTapEnabled(eventTap) {
            suspendInput()
            return false
        }
        return true
    }

    @discardableResult
    func verifyMapping() throws -> Bool {
        guard checkEventTapEnabled() else { return false }
        try mapping.verify()
        lastVerifyNs = currentUptimeNs()
        needsMappingVerify = false
        return true
    }

    @discardableResult
    func verifyMappingIfNeeded(minIntervalNanoseconds: UInt64 = activeVerifyIntervalNanoseconds) throws -> Bool {
        guard checkEventTapEnabled() else { return false }
        let now = currentUptimeNs()
        guard needsMappingVerify || now < lastVerifyNs || now - lastVerifyNs >= minIntervalNanoseconds else {
            return true
        }
        try mapping.verify()
        lastVerifyNs = now
        needsMappingVerify = false
        return true
    }

    @discardableResult
    func enterIdle() -> Bool {
        guard inputState == .active, !behavior.isPressed else { return false }
        if let holdTimer { CFRunLoopTimerInvalidate(holdTimer) }
        holdTimer = nil
        holdTimeoutControlDownPending = false
        disableHeldMouseTap()
        needsMappingVerify = true
        sawInput = false
        inputState = .idle
        enableIdleMouseTap()
        return true
    }

    func rearmIdleMouseTap() {
        guard inputState == .idle, idleMouseTapEnableOverride != nil || eventTap.map(isTapValid) == true else {
            return
        }
        enableIdleMouseTap()
    }

    func disableIdleMouseTap() {
        idleMouseTapArmed = false
        idleMouseGeneration &+= 1
        idleMouseWakePending = false
        idleMouseDisablePending = false
        idleMouseRearmPending = false
        setIdleMouseTap(enabled: false)
    }

    func start() throws -> Int {
        guard sessionIsActive else {
            throw NoCapsError("NoCaps cannot remap a keyboard while its session is inactive.")
        }
        guard !physicalFlags().contains(.maskAlphaShift) else {
            throw NoCapsError(Self.capsLockOnError)
        }
        var hadInvalidTap = false
        if let existingTap = eventTap, !isTapValid(existingTap) {
            hadInvalidTap = true
            removeEventTap()
        }
        let reusedTap = eventTap != nil
        if !reusedTap {
            do {
                try installEventTap()
            } catch {
                if hadInvalidTap { abortStart(restoreMapping: true) }
                throw error
            }
        }
        let count: Int
        do {
            count = try mapping.apply()
        } catch {
            abortStart(restoreMapping: true)
            throw error
        }
        lastVerifyNs = currentUptimeNs()
        needsMappingVerify = false
        verifyGeneration &+= 1
        suspendGeneration &+= 1
        mappingVerifyPending = false
        accessRefreshPending = false
        pendingSuspendError = nil
        sawInput = false
        guard count > 0 else {
            inputState = .stopped
            disableIdleMouseTap()
            cancelPress()
            removeEventTap()
            return 0
        }
        inputState = .active
        disableIdleMouseTap()
        do {
            try enableEventTap(reusedTap: reusedTap)
        } catch {
            abortStart(restoreMapping: true)
            throw error
        }
        if idleMouseTap == nil {
            idleMouseTapAttempted = false
        }
        prepareHeldMouseTap(retryMissing: true)
        return count
    }

    private func installEventTap() throws {
        guard let newTap = createTap(.keyboard) else {
            throw NoCapsError(KeyboardAccess.tapDeniedErrorMessage())
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0) else {
            if isTapValid(newTap) { setTapEnabled(newTap, enabled: false) }
            invalidateTap(newTap)
            throw NoCapsError("macOS could not start the keyboard event listener.")
        }
        eventTap = newTap
        eventTapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private func enableEventTap(reusedTap: Bool) throws {
        guard let tap = eventTap else {
            throw NoCapsError(KeyboardAccess.tapDeniedErrorMessage())
        }
        if isTapValid(tap) {
            setTapEnabled(tap, enabled: true)
            if isTapValid(tap) && isTapEnabled(tap) {
                return
            }
        }
        if reusedTap {
            removeEventTap()
            try installEventTap()
            if let recreated = eventTap, isTapValid(recreated) {
                setTapEnabled(recreated, enabled: true)
                if isTapValid(recreated) && isTapEnabled(recreated) {
                    return
                }
            }
        }
        throw NoCapsError(KeyboardAccess.tapDeniedErrorMessage())
    }

    private func abortStart(restoreMapping: Bool) {
        inputState = .stopped
        verifyGeneration &+= 1
        suspendGeneration &+= 1
        mappingVerifyPending = false
        accessRefreshPending = false
        pendingSuspendError = nil
        disableIdleMouseTap()
        cancelPress()
        removeEventTap()
        if restoreMapping {
            try? mapping.restore()
        }
    }

    private func createTap(_ kind: TapKind) -> CFMachPort? {
        if let tapDriver {
            return tapDriver.create(kind)
        }
        switch kind {
        case .keyboard:
            let mask: CGEventMask =
                (CGEventMask(1) << CGEventType.keyDown.rawValue)
                | (CGEventMask(1) << CGEventType.keyUp.rawValue)
                | (CGEventMask(1) << CGEventType.flagsChanged.rawValue)
            return CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask,
                callback: { proxy, type, event, pointer in
                    guard let pointer else { return Unmanaged.passUnretained(event) }
                    return Unmanaged<KeyRemapper>.fromOpaque(pointer).takeUnretainedValue()
                        .handle(proxy: proxy, type: type, event: event)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque()
            )
        case .heldMouse:
            // Use .defaultTap (same post-event/override permission as eventTap), never .listenOnly.
            return CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: Self.heldMouseEventMask,
                callback: { proxy, type, event, pointer in
                    guard let pointer else { return Unmanaged.passUnretained(event) }
                    return Unmanaged<KeyRemapper>.fromOpaque(pointer).takeUnretainedValue()
                        .handleHeldMouse(proxy: proxy, type: type, event: event)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque()
            )
        case .idleMouse:
            // Use .defaultTap (same post-event/override permission as eventTap), never .listenOnly.
            let mask: CGEventMask = CGEventMask(1) << CGEventType.leftMouseDown.rawValue
            return CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                eventsOfInterest: mask,
                callback: { _, type, event, pointer in
                    guard let pointer else { return Unmanaged.passUnretained(event) }
                    return Unmanaged<KeyRemapper>.fromOpaque(pointer).takeUnretainedValue()
                        .handleIdleMouse(type: type, event: event)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque()
            )
        }
    }

    private func isTapValid(_ tap: CFMachPort) -> Bool {
        tapDriver?.isValid(tap) ?? CFMachPortIsValid(tap)
    }

    private func setTapEnabled(_ tap: CFMachPort, enabled: Bool) {
        if let tapDriver {
            tapDriver.setEnabled(tap, enabled)
        } else {
            CGEvent.tapEnable(tap: tap, enable: enabled)
        }
    }

    private func isTapEnabled(_ tap: CFMachPort) -> Bool {
        tapDriver?.isEnabled(tap) ?? CGEvent.tapIsEnabled(tap: tap)
    }

    private func invalidateTap(_ tap: CFMachPort) {
        if let tapDriver {
            tapDriver.invalidate(tap)
        } else {
            CFMachPortInvalidate(tap)
        }
    }

    @discardableResult
    func stop() throws -> Bool {
        inputState = .stopped
        verifyGeneration &+= 1
        suspendGeneration &+= 1
        mappingVerifyPending = false
        accessRefreshPending = false
        pendingSuspendError = nil
        disableIdleMouseTap()
        cancelPress()
        removeEventTap()
        guard sessionIsActive else { return false }
        try mapping.restore()
        return true
    }

    private func removeEventTap() {
        if let eventTap, isTapValid(eventTap) { setTapEnabled(eventTap, enabled: false) }
        if let eventTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), eventTapSource, .commonModes)
            CFRunLoopSourceInvalidate(eventTapSource)
        }
        if let eventTap { invalidateTap(eventTap) }
        eventTapSource = nil
        eventTap = nil
        removeIdleMouseTap()
        removeHeldMouseTap()
    }

    private var inAnyTapCallback: Bool {
        inEventTapCallback || inHeldMouseCallback || inIdleMouseCallback
    }

    private func prepareHeldMouseTap(retryMissing: Bool = false) {
        guard heldMouseTapEnableOverride == nil else { return }
        guard let eventTap, isTapValid(eventTap) else { return }
        if let existingTap = heldMouseTap {
            if isTapValid(existingTap) {
                if !behavior.isPressed {
                    heldMouseGeneration &+= 1
                    heldMouseTapArmed = false
                    heldMouseEnablePending = false
                    heldMouseDisablePending = false
                    heldMouseRearmPending = false
                    if heldMouseTapEnabled || isTapEnabled(existingTap) {
                        setTapEnabled(existingTap, enabled: false)
                    }
                    heldMouseTapEnabled = false
                    heldMouseTapNeedsEnable = false
                }
                return
            }
            removeHeldMouseTap()
        }
        if retryMissing {
            heldMouseTapAttempted = false
        }
        guard !heldMouseTapAttempted else { return }
        heldMouseTapAttempted = true
        guard let newTap = createTap(.heldMouse) else { return }
        let shouldEnable = behavior.isPressed
        if isTapValid(newTap) {
            setTapEnabled(newTap, enabled: shouldEnable)
        }
        guard isTapValid(newTap) else {
            invalidateTap(newTap)
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0) else {
            if isTapValid(newTap) { setTapEnabled(newTap, enabled: false) }
            invalidateTap(newTap)
            return
        }
        heldMouseGeneration &+= 1
        heldMouseTapArmed = shouldEnable
        heldMouseEnablePending = false
        heldMouseDisablePending = false
        heldMouseRearmPending = false
        heldMouseTap = newTap
        heldMouseTapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        if shouldEnable {
            if isTapValid(newTap) && isTapEnabled(newTap) {
                heldMouseTapEnabled = true
                heldMouseTapNeedsEnable = false
            } else {
                removeHeldMouseTap()
                heldMouseTapAttempted = true
            }
        } else {
            heldMouseTapEnabled = false
            heldMouseTapNeedsEnable = false
        }
    }

    private func removeHeldMouseTap() {
        heldMouseGeneration &+= 1
        if let heldMouseTap, isTapValid(heldMouseTap) { setTapEnabled(heldMouseTap, enabled: false) }
        if let heldMouseTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), heldMouseTapSource, .commonModes)
            CFRunLoopSourceInvalidate(heldMouseTapSource)
        }
        if let heldMouseTap { invalidateTap(heldMouseTap) }
        heldMouseTapSource = nil
        heldMouseTap = nil
        heldMouseTapAttempted = false
        heldMouseTapArmed = false
        heldMouseTapEnabled = false
        heldMouseTapNeedsEnable = false
        heldMouseEnablePending = false
        heldMouseDisablePending = false
        heldMouseRearmPending = false
    }

    private var hasHeldMouseTap: Bool {
        heldMouseTap != nil || heldMouseTapEnableOverride != nil
    }

    private var canEnableHeldMouseTap: Bool {
        heldMouseTapEnableOverride != nil || (eventTap != nil && (heldMouseTap != nil || !heldMouseTapAttempted))
    }

    private func setHeldMouseTap(enabled: Bool) {
        if let heldMouseTapEnableOverride {
            heldMouseTapEnabled = enabled
            if !enabled { heldMouseTapNeedsEnable = false }
            heldMouseTapEnableOverride(enabled)
        } else if let heldMouseTap, isTapValid(heldMouseTap) {
            setTapEnabled(heldMouseTap, enabled: enabled)
            heldMouseTapEnabled = enabled
            if !enabled { heldMouseTapNeedsEnable = false }
        } else if !enabled {
            heldMouseTapEnabled = false
            heldMouseTapNeedsEnable = false
        }
    }

    private func scheduleHeldMouseTapEnable() {
        heldMouseGeneration &+= 1
        heldMouseTapArmed = true
        heldMouseDisablePending = false
        heldMouseRearmPending = false
        guard canEnableHeldMouseTap, !heldMouseTapEnabled || heldMouseTapNeedsEnable else {
            heldMouseEnablePending = false
            return
        }
        heldMouseEnablePending = true
        let generation = heldMouseGeneration
        let mainRunLoop = CFRunLoopGetMain()
        CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self, heldMouseGeneration == generation else { return }
            heldMouseEnablePending = false
            guard heldMouseTapArmed, behavior.isPressed, inputState == .active else { return }
            enableHeldMouseTap()
        }
        CFRunLoopWakeUp(mainRunLoop)
    }

    @inline(never)
    private func enableHeldMouseTap() {
        guard heldMouseTapArmed, behavior.isPressed, inputState == .active else { return }
        if let heldMouseTapEnableOverride {
            heldMouseGeneration &+= 1
            heldMouseEnablePending = false
            heldMouseDisablePending = false
            heldMouseRearmPending = false
            heldMouseTapEnabled = true
            heldMouseTapNeedsEnable = false
            heldMouseTapEnableOverride(true)
            return
        }
        guard let eventTap, isTapValid(eventTap) else { return }
        if let existingTap = heldMouseTap {
            if isTapValid(existingTap) {
                heldMouseGeneration &+= 1
                heldMouseEnablePending = false
                heldMouseDisablePending = false
                heldMouseRearmPending = false
                setTapEnabled(existingTap, enabled: true)
                if isTapValid(existingTap) && isTapEnabled(existingTap) {
                    heldMouseTapEnabled = true
                    heldMouseTapNeedsEnable = false
                    return
                }
            }
            removeHeldMouseTap()
        }
        guard !heldMouseTapAttempted else { return }
        heldMouseTapAttempted = true
        guard let newTap = createTap(.heldMouse) else { return }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0) else {
            if isTapValid(newTap) { setTapEnabled(newTap, enabled: false) }
            invalidateTap(newTap)
            return
        }
        heldMouseGeneration &+= 1
        heldMouseEnablePending = false
        heldMouseDisablePending = false
        heldMouseRearmPending = false
        heldMouseTap = newTap
        heldMouseTapSource = source
        heldMouseTapArmed = true
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        if isTapValid(newTap) {
            setTapEnabled(newTap, enabled: true)
        }
        if isTapValid(newTap) && isTapEnabled(newTap) {
            heldMouseTapEnabled = true
            heldMouseTapNeedsEnable = false
        } else {
            removeHeldMouseTap()
            heldMouseTapAttempted = true
        }
    }

    private func disableHeldMouseTap() {
        guard
            heldMouseTapArmed || heldMouseTapEnabled || heldMouseEnablePending || heldMouseRearmPending
                || heldMouseDisablePending
        else {
            return
        }
        heldMouseTapArmed = false
        heldMouseGeneration &+= 1
        heldMouseEnablePending = false
        heldMouseRearmPending = false
        heldMouseDisablePending = false
        guard heldMouseTapEnabled else { return }
        if inAnyTapCallback {
            disableHeldMouseTapAsync()
        } else {
            setHeldMouseTap(enabled: false)
        }
    }

    private func disableHeldMouseTapAsync() {
        guard hasHeldMouseTap, heldMouseTapEnabled, !heldMouseDisablePending else { return }
        heldMouseDisablePending = true
        let generation = heldMouseGeneration
        let mainRunLoop = CFRunLoopGetMain()
        CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self, heldMouseGeneration == generation else { return }
            heldMouseDisablePending = false
            if !heldMouseTapArmed && heldMouseTapEnabled {
                setHeldMouseTap(enabled: false)
            }
        }
        CFRunLoopWakeUp(mainRunLoop)
    }

    @inline(never)
    func handleHeldMouse(proxy: CGEventTapProxy?, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let wasInCallback = inHeldMouseCallback
        inHeldMouseCallback = true
        defer { inHeldMouseCallback = wasInCallback }
        let forwarded = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout {
            if heldMouseTapEnabled { heldMouseTapNeedsEnable = true }
            // Rearm off-callback only while still active, pressed, and armed; never suspend keyboard remapping.
            guard
                inputState == .active, behavior.isPressed, heldMouseTapArmed,
                !heldMouseEnablePending, !heldMouseRearmPending
            else {
                return forwarded
            }
            heldMouseRearmPending = true
            let generation = heldMouseGeneration
            let mainRunLoop = CFRunLoopGetMain()
            CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
                guard let self, heldMouseGeneration == generation else { return }
                heldMouseRearmPending = false
                guard inputState == .active, behavior.isPressed, heldMouseTapArmed else { return }
                enableHeldMouseTap()
            }
            CFRunLoopWakeUp(mainRunLoop)
            return forwarded
        }
        if type == .tapDisabledByUserInput {
            if heldMouseTapEnabled { heldMouseTapNeedsEnable = true }
            // Never suspend keyboard remapping for heldMouseTap.
            return forwarded
        }
        guard inputState == .active, behavior.isPressed else { return forwarded }
        let isPromotionTrigger: Bool
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            isPromotionTrigger = true
        case .scrollWheel:
            let momentumPhase = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
            let scrollPhase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
            isPromotionTrigger =
                momentumPhase == Int64(CGMomentumScrollPhase.none.rawValue)
                && scrollPhase != Int64(CGScrollPhase.ended.rawValue)
                && scrollPhase != Int64(CGScrollPhase.cancelled.rawValue)
                && scrollPhase != Int64(CGScrollPhase.mayBegin.rawValue)
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseUp, .rightMouseUp, .otherMouseUp:
            isPromotionTrigger = false
        default:
            return forwarded
        }
        guard allowsInput() else { return forwarded }
        if !sawInput { sawInput = true }
        let flags = event.flags
        if behavior.isPending {
            guard isPromotionTrigger else { return forwarded }
            disarmHold()
            send(behavior.promote(), flags: flags, location: event.location, proxy: proxy)
        }
        if !flags.contains(Self.controlFlags) {
            event.flags = flags.union(Self.controlFlags)
        }
        return forwarded
    }

    private func removeIdleMouseTap() {
        idleMouseGeneration &+= 1
        if let idleMouseTap, isTapValid(idleMouseTap) { setTapEnabled(idleMouseTap, enabled: false) }
        if let idleMouseTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), idleMouseTapSource, .commonModes)
            CFRunLoopSourceInvalidate(idleMouseTapSource)
        }
        if let idleMouseTap { invalidateTap(idleMouseTap) }
        idleMouseTapSource = nil
        idleMouseTap = nil
        idleMouseTapAttempted = false
        idleMouseTapArmed = false
        idleMouseWakePending = false
        idleMouseDisablePending = false
        idleMouseRearmPending = false
    }

    private var hasIdleMouseTap: Bool {
        idleMouseTap != nil || idleMouseTapEnableOverride != nil
    }

    private func setIdleMouseTap(enabled: Bool) {
        if let idleMouseTapEnableOverride {
            idleMouseTapEnableOverride(enabled)
        } else if let idleMouseTap, isTapValid(idleMouseTap) {
            setTapEnabled(idleMouseTap, enabled: enabled)
        }
    }

    @inline(never)
    private func enableIdleMouseTap() {
        if let idleMouseTapEnableOverride {
            idleMouseGeneration &+= 1
            idleMouseWakePending = false
            idleMouseDisablePending = false
            idleMouseRearmPending = false
            idleMouseTapArmed = true
            idleMouseTapEnableOverride(true)
            return
        }
        guard let eventTap, isTapValid(eventTap) else { return }
        if let existingTap = idleMouseTap {
            if isTapValid(existingTap) {
                idleMouseGeneration &+= 1
                idleMouseWakePending = false
                idleMouseDisablePending = false
                idleMouseRearmPending = false
                idleMouseTapArmed = true
                setTapEnabled(existingTap, enabled: true)
                if isTapValid(existingTap) && isTapEnabled(existingTap) {
                    return
                }
            }
            removeIdleMouseTap()
        }
        guard !idleMouseTapAttempted else { return }
        idleMouseTapAttempted = true
        guard let newTap = createTap(.idleMouse) else { return }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0) else {
            if isTapValid(newTap) { setTapEnabled(newTap, enabled: false) }
            invalidateTap(newTap)
            return
        }
        idleMouseGeneration &+= 1
        idleMouseWakePending = false
        idleMouseDisablePending = false
        idleMouseRearmPending = false
        idleMouseTap = newTap
        idleMouseTapSource = source
        idleMouseTapArmed = true
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        if isTapValid(newTap) {
            setTapEnabled(newTap, enabled: true)
        }
        if !isTapValid(newTap) || !isTapEnabled(newTap) {
            removeIdleMouseTap()
            idleMouseTapAttempted = true
        }
    }

    private func disableIdleMouseTapAsync() {
        guard hasIdleMouseTap, !idleMouseDisablePending else { return }
        idleMouseDisablePending = true
        let generation = idleMouseGeneration
        let mainRunLoop = CFRunLoopGetMain()
        CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self, idleMouseGeneration == generation else { return }
            idleMouseDisablePending = false
            if !idleMouseTapArmed {
                setIdleMouseTap(enabled: false)
            }
        }
        CFRunLoopWakeUp(mainRunLoop)
    }

    @inline(never)
    func handleIdleMouse(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let wasInCallback = inIdleMouseCallback
        inIdleMouseCallback = true
        defer { inIdleMouseCallback = wasInCallback }
        let forwarded = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout {
            // Rearm off-callback only while still idle and armed; never suspend keyboard remapping.
            guard inputState == .idle, idleMouseTapArmed, !idleMouseRearmPending else { return forwarded }
            idleMouseRearmPending = true
            let generation = idleMouseGeneration
            let mainRunLoop = CFRunLoopGetMain()
            CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
                guard let self, idleMouseGeneration == generation else { return }
                idleMouseRearmPending = false
                guard inputState == .idle, idleMouseTapArmed else { return }
                enableIdleMouseTap()
            }
            CFRunLoopWakeUp(mainRunLoop)
            return forwarded
        }
        // Ignore .tapDisabledByUserInput and other types; never suspend keyboard remapping for idleMouseTap.
        guard type == .leftMouseDown, inputState == .idle, idleMouseTapArmed, !idleMouseWakePending else {
            return forwarded
        }
        idleMouseTapArmed = false
        idleMouseWakePending = true
        let generation = idleMouseGeneration
        let mainRunLoop = CFRunLoopGetMain()
        CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self, idleMouseGeneration == generation else { return }
            idleMouseWakePending = false
            setIdleMouseTap(enabled: false)
            guard inputState == .idle else { return }
            onIdleMouseWake?()
        }
        CFRunLoopWakeUp(mainRunLoop)
        return forwarded
    }

    @inline(__always)
    private func currentUptimeNs() -> UInt64 {
        uptimeClock?() ?? clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    func handle(proxy: CGEventTapProxy?, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let wasInCallback = inEventTapCallback
        inEventTapCallback = true
        defer { inEventTapCallback = wasInCallback }
        let forwarded = Unmanaged.passUnretained(event)
        if type.rawValue >= CGEventType.tapDisabledByTimeout.rawValue {
            suspendInput()
            return forwarded
        }
        if type == .flagsChanged && event.getIntegerValueField(.eventSourceUserData) == Self.holdTimeoutMarker {
            return handleHoldTimeoutControlDown(event: event)
        }
        if inputState != .active {
            return handleNonActive(proxy: proxy, type: type, event: event)
        }
        if !sawInput { sawInput = true }
        // F20 is reserved for the Caps Lock mapping while enabled.
        if type == .keyDown || type == .keyUp {
            let keycode = event.getIntegerValueField(.keyboardEventKeycode)
            if keycode == Int64(kVK_F20) {
                return handleCaps(proxy: proxy, type: type, event: event)
            }
            guard behavior.isPressed else { return forwarded }
            return handleHeldKey(proxy: proxy, type: type, event: event, keycode: keycode)
        }
        guard behavior.isPressed, type == .flagsChanged else { return forwarded }
        return handleHeldFlags(proxy: proxy, event: event)
    }

    @inline(never)
    private func handleHoldTimeoutControlDown(event: CGEvent) -> Unmanaged<CGEvent>? {
        guard inputState == .active, behavior.isHoldingControl, holdTimeoutControlDownPending else {
            return nil
        }
        holdTimeoutControlDownPending = false
        guard allowsInput() else { return nil }
        if !sawInput { sawInput = true }
        return Unmanaged.passUnretained(event)
    }

    @inline(never)
    private func handleNonActive(proxy: CGEventTapProxy?, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        guard inputState == .idle else {
            if (type == .keyDown || type == .keyUp)
                && event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_F20)
            {
                return nil
            }
            return Unmanaged.passUnretained(event)
        }
        inputState = .active
        idleMouseTapArmed = false
        disableIdleMouseTapAsync()
        onWakeFromIdle?()
        return handle(proxy: proxy, type: type, event: event)
    }

    @inline(never)
    private func handleCaps(proxy: CGEventTapProxy?, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        guard allowsInput() else { return nil }
        if type == .keyUp {
            let wasPending = behavior.isPending
            let actions = behavior.release(atNanoseconds: wasPending ? event.timestamp : 0)
            if !behavior.isPressed {
                holdTimeoutControlDownPending = false
                if wasPending { disarmHold() }
                disableHeldMouseTap()
            }
            send(actions, flags: event.flags, location: event.location, proxy: proxy)
        } else if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            if event.flags.contains(.maskAlphaShift) {
                suspendInput(NoCapsError(Self.capsLockOnError))
                return nil
            }
            let now = currentUptimeNs()
            if needsMappingVerify || now < lastVerifyNs || now - lastVerifyNs >= Self.activeVerifyIntervalNanoseconds {
                scheduleMappingVerify()
            }
            if behavior.press(atNanoseconds: behavior.isPressed ? 0 : event.timestamp) {
                scheduleHeldMouseTapEnable()
                scheduleHold()
            }
        }
        return nil
    }

    private func scheduleMappingVerify() {
        guard !mappingVerifyPending else { return }
        mappingVerifyPending = true
        let generation = verifyGeneration
        let mainRunLoop = CFRunLoopGetMain()
        CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self, verifyGeneration == generation else { return }
            mappingVerifyPending = false
            guard inputState != .stopped else { return }
            do {
                _ = try verifyMappingIfNeeded()
            } catch {
                suspendInput(error)
            }
        }
        CFRunLoopWakeUp(mainRunLoop)
    }

    @inline(never)
    private func handleHeldKey(
        proxy: CGEventTapProxy?, type: CGEventType, event: CGEvent, keycode: Int64
    ) -> Unmanaged<CGEvent>? {
        let forwarded = Unmanaged.passUnretained(event)
        if keycode == Int64(kVK_Escape) && event.getIntegerValueField(.eventSourceUserData) == Self.marker {
            return forwarded
        }
        guard allowsInput() else { return forwarded }
        let flags = event.flags
        if behavior.isPending {
            guard type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return forwarded }
            disarmHold()
            send(behavior.promote(), flags: flags, location: event.location, proxy: proxy)
        }
        if !flags.contains(Self.controlFlags) {
            event.flags = flags.union(Self.controlFlags)
        }
        return forwarded
    }

    @inline(never)
    private func handleHeldFlags(proxy: CGEventTapProxy?, event: CGEvent) -> Unmanaged<CGEvent>? {
        let forwarded = Unmanaged.passUnretained(event)
        guard event.getIntegerValueField(.eventSourceUserData) != Self.marker, allowsInput() else { return forwarded }
        let flags = event.flags
        if behavior.isPending {
            guard Self.isModifierDown(event) else { return forwarded }
            disarmHold()
            send(behavior.promote(), flags: flags, location: event.location, proxy: proxy)
        }
        if !flags.contains(Self.controlFlags) {
            event.flags = flags.union(Self.controlFlags)
        }
        return forwarded
    }

    private func scheduleHold() {
        let deadline = CFAbsoluteTimeGetCurrent() + KeyBehavior.holdDelay
        if let holdTimer, CFRunLoopTimerIsValid(holdTimer) {
            CFRunLoopTimerSetNextFireDate(holdTimer, deadline)
            return
        }
        if let holdTimer {
            CFRunLoopTimerInvalidate(holdTimer)
            self.holdTimer = nil
        }
        var context = CFRunLoopTimerContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        guard
            let timer = CFRunLoopTimerCreate(
                kCFAllocatorDefault, deadline, Self.reusableTimerInterval, 0, 0,
                { _, info in
                    guard let info else { return }
                    Unmanaged<KeyRemapper>.fromOpaque(info).takeUnretainedValue().handleHoldTimeout()
                }, &context)
        else { return }
        holdTimer = timer
        CFRunLoopAddTimer(CFRunLoopGetMain(), timer, .commonModes)
    }

    private func handleHoldTimeout() {
        guard inputState == .active, behavior.isPending, allowsInput() else { return }
        send(behavior.promote(), flags: physicalFlags(), location: nil, proxy: nil, marker: Self.holdTimeoutMarker)
    }

    private func disarmHold() {
        if let holdTimer { CFRunLoopTimerSetNextFireDate(holdTimer, Self.inactiveDeadline) }
    }

    private func allowsInput() -> Bool {
        if !secureInputEnabled() { return true }
        suspendInput()
        return false
    }

    @inline(never)
    private func suspendInput(_ error: Error? = nil) {
        inputState = .stopped
        verifyGeneration &+= 1
        mappingVerifyPending = false
        idleMouseTapArmed = false
        disableIdleMouseTapAsync()
        cancelPress()
        if pendingSuspendError == nil, let error {
            pendingSuspendError = error
        }
        guard !accessRefreshPending else { return }
        accessRefreshPending = true
        let generation = suspendGeneration
        let mainRunLoop = CFRunLoopGetMain()
        CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self, suspendGeneration == generation else { return }
            let reportedError = pendingSuspendError
            pendingSuspendError = nil
            accessRefreshPending = false
            onInputSuspended?(reportedError)
        }
        CFRunLoopWakeUp(mainRunLoop)
    }

    private func cancelPress() {
        holdTimeoutControlDownPending = false
        if inputState == .idle {
            inputState = .active
            idleMouseTapArmed = false
            disableIdleMouseTapAsync()
        }
        disableHeldMouseTap()
        if behavior.reset() == .one(.controlUp) {
            emit(.controlUp, flags: [], location: nil, proxy: nil)
        }
        if let holdTimer { CFRunLoopTimerInvalidate(holdTimer) }
        holdTimer = nil
        eventSource = nil
    }

    private func physicalFlags() -> CGEventFlags {
        physicalFlagsProvider?() ?? CGEventSource.flagsState(.hidSystemState)
    }

    private func sanitizedSyntheticFlags(_ flags: CGEventFlags) -> CGEventFlags {
        var sanitized = flags.subtracting(Self.nonModifierKeyClassFlags)
        if sanitized.contains(.maskSecondaryFn), !physicalFlags().contains(.maskSecondaryFn) {
            sanitized.remove(.maskSecondaryFn)
        }
        return sanitized
    }

    static func isModifierDown(_ event: CGEvent) -> Bool {
        let bit: UInt64
        switch Int(event.getIntegerValueField(.keyboardEventKeycode)) {
        case kVK_Control: bit = 0x1
        case kVK_RightControl: bit = 0x2000
        case kVK_Shift: bit = 0x2
        case kVK_RightShift: bit = 0x4
        case kVK_Command: bit = 0x8
        case kVK_RightCommand: bit = 0x10
        case kVK_Option: bit = 0x20
        case kVK_RightOption: bit = 0x40
        case kVK_Function: bit = CGEventFlags.maskSecondaryFn.rawValue
        case kVK_CapsLock: bit = CGEventFlags.maskAlphaShift.rawValue
        default: return false
        }
        return event.flags.rawValue & bit != 0
    }

    private func send(
        _ actions: KeyActions, flags: CGEventFlags, location: CGPoint?, proxy: CGEventTapProxy?,
        marker: Int64 = KeyRemapper.marker
    ) {
        switch actions {
        case .none: break
        case .one(let action): emit(action, flags: flags, location: location, proxy: proxy, marker: marker)
        case .controlTap:
            emit(.controlDown, flags: flags, location: location, proxy: proxy, marker: marker)
            emit(.controlUp, flags: flags, location: location, proxy: proxy, marker: marker)
        }
    }

    private func emit(
        _ action: KeyAction, flags: CGEventFlags, location: CGPoint?, proxy: CGEventTapProxy?,
        marker: Int64 = KeyRemapper.marker
    ) {
        let source: CGEventSource?
        if let eventSource {
            source = eventSource
        } else {
            source = CGEventSource(stateID: .privateState)
            eventSource = source
        }
        func make(_ key: Int, down: Bool, type: CGEventType?, eventFlags: CGEventFlags) -> CGEvent? {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down) else {
                return nil
            }
            if let type { event.type = type }
            if let location { event.location = location }
            event.flags = eventFlags
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            return event
        }
        func deliver(_ event: CGEvent) {
            if let eventCollector {
                eventCollector(action, event)
            } else if let proxy {
                event.tapPostEvent(proxy)
            } else {
                event.post(tap: .cgSessionEventTap)
            }
        }
        switch action {
        case .controlDown:
            let sanitized = sanitizedSyntheticFlags(flags)
            if let event = make(
                kVK_Control, down: true, type: .flagsChanged, eventFlags: sanitized.union(Self.controlFlags))
            {
                if marker == Self.holdTimeoutMarker {
                    holdTimeoutControlDownPending = true
                }
                deliver(event)
            }
        case .controlUp:
            if let event = make(kVK_Control, down: false, type: .flagsChanged, eventFlags: physicalFlags()) {
                deliver(event)
            }
        case .escape:
            let sanitized = sanitizedSyntheticFlags(flags)
            guard let down = make(kVK_Escape, down: true, type: nil, eventFlags: sanitized),
                let up = make(kVK_Escape, down: false, type: nil, eventFlags: sanitized)
            else { return }
            deliver(down)
            deliver(up)
        }
    }
}

struct NoCapsError: Error {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
