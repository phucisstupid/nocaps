import Carbon
import CoreGraphics
import Foundation

final class KeyRemapper {
    private enum InputState: UInt8 {
        case stopped = 0
        case active = 1
        case idle = 2
    }

    // Keep hot event-tap state together on the first cache line.
    private var inputState: InputState
    private var sawInput = true
    private var behavior: KeyBehavior
    private let mapping: KeyboardMapping
    private var eventTap: CFMachPort?
    private var holdTimer: CFRunLoopTimer?
    private let eventCollector: ((KeyAction, CGEvent) -> Void)?
    private let secureInputEnabled: () -> Bool
    private var eventSource: CGEventSource?
    // Retained unmanaged handles avoid retain/release pairs on every hot tap/chord emission.
    private var escapeDownTemplate: Unmanaged<CGEvent>?
    private var escapeUpTemplate: Unmanaged<CGEvent>?
    private var escapeLocation = CGPoint.zero
    private var controlDownTemplate: Unmanaged<CGEvent>?
    private var controlDownLocation = CGPoint.zero
    private var controlUpTemplate: Unmanaged<CGEvent>?
    private var controlUpLocation = CGPoint.zero
    // Compile-time constant avoids a swift_once check on the hot tap/chord path.
    private static let inactiveDeadline: CFAbsoluteTime = 63_113_904_000.0
    private static let marker: Int64 = 0x4E6F_4361_7073
    private static let controlFlags: CGEventFlags = [.maskControl, CGEventFlags(rawValue: 1)]
    private static let onConsoleKey: CFString = kCGSessionOnConsoleKey as CFString
    private(set) var sessionIsActive = false
    private var accessRefreshPending = false
    private var skippedMappingChecks = 0
    private static let idleMappingInterval = 10
    var onInputSuspended: ((Error?) -> Void)?
    var onWakeFromIdle: (() -> Void)?

    init(
        mapping: KeyboardMapping = KeyboardMapping(), behavior: KeyBehavior = KeyBehavior(),
        eventCollector: ((KeyAction, CGEvent) -> Void)? = nil, acceptingInput: Bool = false,
        secureInputEnabled: @escaping () -> Bool = { IsSecureEventInputEnabled() }
    ) {
        self.inputState = acceptingInput ? .active : .stopped
        self.behavior = behavior
        self.mapping = mapping
        self.eventCollector = eventCollector
        self.secureInputEnabled = secureInputEnabled
    }

    deinit {
        releaseTemplates()
        if let holdTimer { CFRunLoopTimerInvalidate(holdTimer) }
        if let eventTap { CFMachPortInvalidate(eventTap) }
    }

    var isRunning: Bool {
        eventTap != nil
    }

    var isIdle: Bool {
        inputState == .idle
    }

    static func isConsoleSession(_ session: CFDictionary? = CGSessionCopyCurrentDictionary()) -> Bool {
        guard let session,
            let raw = CFDictionaryGetValue(session, Unmanaged.passUnretained(Self.onConsoleKey).toOpaque())
        else { return false }
        return Unmanaged<AnyObject>.fromOpaque(raw)._withUnsafeGuaranteedRef { ref in
            CFGetTypeID(ref) == CFBooleanGetTypeID()
                && CFBooleanGetValue(unsafeBitCast(ref, to: CFBoolean.self))
        }
    }

    func updateSession(isActive: Bool) throws {
        // Finish suspension even if restoring the mapping fails.
        defer { sessionIsActive = isActive }
        if sessionIsActive, !isActive {
            try stop()
        }
    }

    func monitorKeyboards(_ callback: @escaping () -> Void) {
        mapping.onKeyboardsChanged = { [weak self] topologyChanged in
            if topologyChanged {
                self?.cancelPress()
            }
            callback()
        }
        mapping.startMonitoring()
    }

    func verifyMapping(afterIdleInterval: Bool = false) throws {
        if inputState != .stopped, let eventTap, !CGEvent.tapIsEnabled(tap: eventTap) {
            suspendInput()
            return
        }
        // Keep active checks at 1 s. After 10 quiet seconds, enter idle mode so polling backs off to 10 s.
        if !sawInput && !behavior.isPressed {
            if afterIdleInterval {
                releaseIdleResources()
                if inputState == .active { inputState = .idle }
            } else {
                skippedMappingChecks += 1
                guard skippedMappingChecks >= Self.idleMappingInterval else { return }
                releaseIdleResources()
                if inputState == .active { inputState = .idle }
            }
        } else if inputState == .idle {
            inputState = .active
        }
        try mapping.verify()
        skippedMappingChecks = 0
        sawInput = false
    }

    func start() throws -> Int {
        guard sessionIsActive else {
            throw NoCapsError("NoCaps cannot remap a keyboard while its session is inactive.")
        }
        if eventTap == nil {
            guard !physicalFlags().contains(.maskAlphaShift) else {
                throw NoCapsError("Turn Caps Lock off before enabling NoCaps.")
            }
            let mask: CGEventMask =
                (CGEventMask(1) << CGEventType.keyDown.rawValue)
                | (CGEventMask(1) << CGEventType.keyUp.rawValue)
                | (CGEventMask(1) << CGEventType.flagsChanged.rawValue)
            guard
                let newTap = CGEvent.tapCreate(
                    tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                    eventsOfInterest: mask,
                    callback: { proxy, type, event, pointer in
                        guard let pointer else { return Unmanaged.passUnretained(event) }
                        return Unmanaged<KeyRemapper>.fromOpaque(pointer).takeUnretainedValue()
                            .handle(proxy: proxy, type: type, event: event)
                    }, userInfo: Unmanaged.passUnretained(self).toOpaque()
                )
            else {
                throw NoCapsError("Allow NoCaps in Accessibility settings, then try again.")
            }
            guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0) else {
                CFMachPortInvalidate(newTap)
                throw NoCapsError("macOS could not start the keyboard event listener.")
            }
            eventTap = newTap
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        let count = try mapping.apply()
        sawInput = true
        skippedMappingChecks = 0
        guard count > 0 else {
            inputState = .stopped
            cancelPress()
            removeEventTap()
            return 0
        }
        inputState = .active
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: true)
        }
        return count
    }

    @discardableResult
    func stop() throws -> Bool {
        inputState = .stopped
        cancelPress()
        guard sessionIsActive else { return false }
        // Restore before invalidating the port and its attached run loop source.
        try mapping.restore()
        removeEventTap()
        return true
    }

    private func removeEventTap() {
        if let eventTap { CFMachPortInvalidate(eventTap) }
        eventTap = nil
    }

    func handle(proxy: CGEventTapProxy?, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let forwarded = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            suspendInput()
            return forwarded
        }
        if inputState != .active {
            return handleNonActive(proxy: proxy, type: type, event: event)
        }
        sawInput = true
        // F20 is reserved for the Caps Lock mapping while enabled.
        if type == .keyDown || type == .keyUp {
            let keycode = event.getIntegerValueField(.keyboardEventKeycode)
            if keycode == Int64(kVK_F20) {
                return handleCaps(proxy: proxy, type: type, event: event)
            }
            guard behavior.isPressed else { return forwarded }
            return handleHeldKey(proxy: proxy, type: type, event: event, keycode: keycode)
        }
        guard behavior.isPressed else { return forwarded }
        return handleHeldFlags(proxy: proxy, event: event)
    }

    // Keep idle wake-up, Caps Lock press/release, timer, and synthetic event work off the ordinary typing path.
    @inline(never)
    private func handleNonActive(proxy: CGEventTapProxy?, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        guard inputState == .idle else { return Unmanaged.passUnretained(event) }
        inputState = .active
        if skippedMappingChecks == 0 { skippedMappingChecks = 1 }
        onWakeFromIdle?()
        return handle(proxy: proxy, type: type, event: event)
    }

    @inline(never)
    private func handleCaps(proxy: CGEventTapProxy?, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let forwarded = Unmanaged.passUnretained(event)
        guard allowsInput() else { return forwarded }
        // Never turn a stale F20 mapping into Escape or Control after a quiet period.
        if type == .keyDown, skippedMappingChecks > 0 {
            do {
                try mapping.verify()
                skippedMappingChecks = 0
            } catch {
                suspendInput(error)
                return forwarded
            }
        }
        if type == .keyUp {
            let wasPending = behavior.isPending
            let time = wasPending ? event.timestamp : 0
            let actions = behavior.release(atNanoseconds: time)
            if wasPending && !behavior.isPressed { disarmHold() }
            switch actions {
            case .none:
                break
            case .one(.escape):
                emitEscape(flags: event.flags, location: event.location, proxy: proxy)
            case .one(.controlUp):
                emitControlUp(location: event.location, proxy: proxy)
            case .one(.controlDown):
                emitControlDown(flags: event.flags, location: event.location, proxy: proxy)
            case .controlTap:
                let location = event.location
                emitControlDown(flags: event.flags, location: location, proxy: proxy)
                emitControlUp(location: location, proxy: proxy)
            }
        } else if event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
            behavior.press(atNanoseconds: behavior.isPressed ? 0 : event.timestamp)
        {
            scheduleHold()
        }
        return nil
    }

    private func handleHeldKey(
        proxy: CGEventTapProxy?, type: CGEventType, event: CGEvent, keycode: Int64
    ) -> Unmanaged<CGEvent>? {
        let forwarded = Unmanaged.passUnretained(event)
        // Among keyDown/keyUp events, NoCaps only synthesizes Escape.
        if keycode == Int64(kVK_Escape) && event.getIntegerValueField(.eventSourceUserData) == Self.marker {
            return forwarded
        }
        guard allowsInput() else { return forwarded }
        let flags = event.flags
        if behavior.isPending {
            guard type == .keyDown else { return forwarded }
            disarmHold()
            _ = behavior.promote()
            emitControlDown(flags: flags, location: event.location, proxy: proxy)
        }
        if !flags.contains(Self.controlFlags) {
            event.flags = flags.union(Self.controlFlags)
        }
        return forwarded
    }

    private func handleHeldFlags(proxy: CGEventTapProxy?, event: CGEvent) -> Unmanaged<CGEvent>? {
        let forwarded = Unmanaged.passUnretained(event)
        guard event.getIntegerValueField(.eventSourceUserData) != Self.marker, allowsInput() else { return forwarded }
        let flags = event.flags
        if behavior.isPending {
            guard Self.isModifierDown(event) else { return forwarded }
            disarmHold()
            _ = behavior.promote()
            emitControlDown(flags: flags, location: event.location, proxy: proxy)
        }
        if !flags.contains(Self.controlFlags) {
            event.flags = flags.union(Self.controlFlags)
        }
        return forwarded
    }

    @inline(never)
    private func scheduleHold() {
        // Reuse the registered one-shot C-callback timer across taps and fast chords with zero block allocation.
        let deadline = CFAbsoluteTimeGetCurrent() + KeyBehavior.holdDelay
        if let holdTimer {
            CFRunLoopTimerSetNextFireDate(holdTimer, deadline)
            return
        }
        createHoldTimer(deadline: deadline)
    }

    @inline(never)
    private func createHoldTimer(deadline: CFAbsoluteTime) {
        var context = CFRunLoopTimerContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        let timer = CFRunLoopTimerCreate(
            kCFAllocatorDefault, deadline, 0, 0, 0,
            { _, info in
                guard let info else { return }
                Unmanaged<KeyRemapper>.fromOpaque(info).takeUnretainedValue().handleHoldTimeout()
            }, &context)
        guard let timer else { return }
        holdTimer = timer
        CFRunLoopAddTimer(CFRunLoopGetMain(), timer, .commonModes)
    }

    private func handleHoldTimeout() {
        holdTimer = nil
        guard inputState != .stopped, behavior.isPending, allowsInput() else { return }
        _ = behavior.promote()
        emitFreshControl(down: true, flags: physicalFlags())
    }

    @inline(never)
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
        cancelPress()
        guard !accessRefreshPending else { return }
        accessRefreshPending = true
        let mainRunLoop = CFRunLoopGetMain()
        CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            guard let self else { return }
            accessRefreshPending = false
            onInputSuspended?(error)
        }
        CFRunLoopWakeUp(mainRunLoop)
    }

    private func cancelPress() {
        if inputState == .idle { inputState = .active }
        skippedMappingChecks = 0
        if behavior.reset() == .one(.controlUp) {
            emitFreshControl(down: false, flags: physicalFlags())
        }
        releasePressResources()
    }

    private func releaseTemplates() {
        escapeDownTemplate?.release()
        escapeDownTemplate = nil
        escapeUpTemplate?.release()
        escapeUpTemplate = nil
        controlDownTemplate?.release()
        controlDownTemplate = nil
        controlUpTemplate?.release()
        controlUpTemplate = nil
    }

    // Retire the parked timer and template copies during quiet intervals while retaining the tiny CGEventSource
    // so the first tap after idle does not pay its ~35-55 us recreation cost.
    private func releaseIdleResources() {
        if let holdTimer { CFRunLoopTimerInvalidate(holdTimer) }
        holdTimer = nil
        releaseTemplates()
    }

    // Release all press resources on stop, disconnect, sleep, or suspension.
    private func releasePressResources() {
        releaseIdleResources()
        eventSource = nil
    }

    private func physicalFlags() -> CGEventFlags {
        CGEventSource.flagsState(.hidSystemState)
    }

    static func isModifierDown(_ event: CGEvent) -> Bool {
        let key = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let bit: UInt64
        switch key {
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

    @inline(never)
    private func ensureEventSource() -> CGEventSource? {
        if let eventSource { return eventSource }
        let source = CGEventSource(stateID: .privateState)
        eventSource = source
        return source
    }

    @inline(never)
    private func makeTemplate(key: Int, down: Bool, type: CGEventType?) -> CGEvent? {
        guard let event = CGEvent(keyboardEventSource: ensureEventSource(), virtualKey: CGKeyCode(key), keyDown: down)
        else {
            return nil
        }
        if let type { event.type = type }
        event.setIntegerValueField(.eventSourceUserData, value: Self.marker)
        return event
    }

    @inline(never)
    private func ensureEscapeTemplates(location: CGPoint) -> (Unmanaged<CGEvent>, Unmanaged<CGEvent>)? {
        guard let down = makeTemplate(key: kVK_Escape, down: true, type: nil),
            let up = makeTemplate(key: kVK_Escape, down: false, type: nil)
        else { return nil }
        down.location = location
        up.location = location
        let downHandle = Unmanaged.passRetained(down)
        let upHandle = Unmanaged.passRetained(up)
        escapeDownTemplate = downHandle
        escapeUpTemplate = upHandle
        escapeLocation = location
        return (downHandle, upHandle)
    }

    @inline(never)
    private func ensureControlTemplate(down: Bool, location: CGPoint) -> Unmanaged<CGEvent>? {
        guard let event = makeTemplate(key: kVK_Control, down: down, type: .flagsChanged) else { return nil }
        event.location = location
        let handle = Unmanaged.passRetained(event)
        if down {
            controlDownTemplate = handle
            controlDownLocation = location
        } else {
            controlUpTemplate = handle
            controlUpLocation = location
        }
        return handle
    }

    @inline(__always)
    private func deliver(_ action: KeyAction, event: CGEvent, proxy: CGEventTapProxy?) {
        if let eventCollector {
            eventCollector(action, event)
        } else if let proxy {
            event.tapPostEvent(proxy)
        } else {
            event.post(tap: .cgSessionEventTap)
        }
    }

    @inline(__always)
    private func deliverTemplate(
        _ handle: Unmanaged<CGEvent>, action: KeyAction, flags: CGEventFlags, proxy: CGEventTapProxy?
    ) {
        if let eventCollector {
            guard let copy = handle._withUnsafeGuaranteedRef({ $0.copy() }) else { return }
            copy.flags = flags
            eventCollector(action, copy)
            return
        }
        // CoreGraphics posts serialize synchronously without retaining or mutating the caller's CGEvent.
        handle._withUnsafeGuaranteedRef { event in
            event.flags = flags
            if let proxy {
                event.tapPostEvent(proxy)
            } else {
                event.post(tap: .cgSessionEventTap)
            }
        }
    }

    @inline(never)
    private func emitEscape(flags: CGEventFlags, location: CGPoint, proxy: CGEventTapProxy?) {
        let downHandle: Unmanaged<CGEvent>
        let upHandle: Unmanaged<CGEvent>
        if let d = escapeDownTemplate, let u = escapeUpTemplate {
            downHandle = d
            upHandle = u
            if escapeLocation != location {
                d._withUnsafeGuaranteedRef { $0.location = location }
                u._withUnsafeGuaranteedRef { $0.location = location }
                escapeLocation = location
            }
        } else {
            guard let created = ensureEscapeTemplates(location: location) else { return }
            downHandle = created.0
            upHandle = created.1
        }
        deliverTemplate(downHandle, action: .escape, flags: flags, proxy: proxy)
        deliverTemplate(upHandle, action: .escape, flags: flags, proxy: proxy)
    }

    @inline(never)
    private func emitControlDown(flags: CGEventFlags, location: CGPoint, proxy: CGEventTapProxy?) {
        let handle: Unmanaged<CGEvent>
        if let cached = controlDownTemplate {
            handle = cached
            if controlDownLocation != location {
                cached._withUnsafeGuaranteedRef { $0.location = location }
                controlDownLocation = location
            }
        } else {
            guard let created = ensureControlTemplate(down: true, location: location) else { return }
            handle = created
        }
        deliverTemplate(handle, action: .controlDown, flags: flags.union(Self.controlFlags), proxy: proxy)
    }

    @inline(never)
    private func emitControlUp(location: CGPoint, proxy: CGEventTapProxy?) {
        let handle: Unmanaged<CGEvent>
        if let cached = controlUpTemplate {
            handle = cached
            if controlUpLocation != location {
                cached._withUnsafeGuaranteedRef { $0.location = location }
                controlUpLocation = location
            }
        } else {
            guard let created = ensureControlTemplate(down: false, location: location) else { return }
            handle = created
        }
        deliverTemplate(handle, action: .controlUp, flags: physicalFlags(), proxy: proxy)
    }

    @inline(never)
    private func emitFreshControl(down: Bool, flags: CGEventFlags) {
        guard let event = makeTemplate(key: kVK_Control, down: down, type: .flagsChanged) else { return }
        event.flags = down ? flags.union(Self.controlFlags) : flags
        deliver(down ? .controlDown : .controlUp, event: event, proxy: nil)
    }

    static func emitEvents(
        for action: KeyAction, flags: CGEventFlags, physicalFlags: () -> CGEventFlags, source: CGEventSource?,
        emit: (CGEvent) -> Void
    ) {
        func emitKey(_ key: Int, down: Bool, type: CGEventType?, flags: CGEventFlags) {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down) else {
                return
            }
            if let type { event.type = type }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            emit(event)
        }
        switch action {
        case .controlDown:
            emitKey(kVK_Control, down: true, type: .flagsChanged, flags: flags.union(controlFlags))
        case .controlUp:
            emitKey(kVK_Control, down: false, type: .flagsChanged, flags: physicalFlags())
        case .escape:
            emitKey(kVK_Escape, down: true, type: nil, flags: flags)
            emitKey(kVK_Escape, down: false, type: nil, flags: flags)
        }
    }
}

struct NoCapsError: LocalizedError {
    let errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}
