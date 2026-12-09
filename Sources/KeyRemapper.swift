import AppKit
import Carbon

final class KeyRemapper {
    private let mapping: KeyboardMapping
    private var eventTap: CFMachPort?
    private var holdTimer: Timer?
    private var behavior: KeyBehavior
    private let eventCollector: ((KeyAction, CGEvent) -> Void)?
    private let eventSource = CGEventSource(stateID: .privateState)
    private static let marker: Int64 = 0x4E6F_4361_7073
    private static let controlFlags: CGEventFlags = [.maskControl, CGEventFlags(rawValue: 1)]
    private var acceptingInput = false
    private var accessRefreshPending = false
    var onAccessChanged: (() -> Void)?

    init(
        mapping: KeyboardMapping = KeyboardMapping(), behavior: KeyBehavior = KeyBehavior(),
        eventCollector: ((KeyAction, CGEvent) -> Void)? = nil
    ) {
        self.mapping = mapping
        self.behavior = behavior
        self.eventCollector = eventCollector
    }

    var isRunning: Bool {
        eventTap != nil
    }

    func recoverMapping() throws {
        try mapping.restore()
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

    func verifyMapping() throws {
        if acceptingInput, let eventTap, !CGEvent.tapIsEnabled(tap: eventTap) {
            suspendInput()
        } else {
            try mapping.verify()
        }
    }

    func start() throws -> Int {
        if eventTap == nil {
            guard !physicalFlags().contains(.maskAlphaShift) else {
                throw NoCapsError("Turn Caps Lock off before enabling NoCaps.")
            }
            let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
            let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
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
        acceptingInput = true
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: true)
        }
        return count
    }

    func stop() throws {
        acceptingInput = false
        cancelPress()
        // Restore before invalidating the port and its attached run loop source.
        try mapping.restore()
        if let eventTap { CFMachPortInvalidate(eventTap) }
        eventTap = nil
    }

    func handle(proxy: CGEventTapProxy?, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let forwarded = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            suspendInput()
            return forwarded
        }
        guard acceptingInput else { return forwarded }
        let handling = Self.handling(type: type, event: event, capsPressed: behavior.isPressed)
        guard handling.needed, event.getIntegerValueField(.eventSourceUserData) != Self.marker, allowsInput() else {
            return forwarded
        }

        if handling.isCaps {
            let time = TimeInterval(event.timestamp) / 1_000_000_000
            if type == .keyUp {
                cancelHoldTimer()
                send(behavior.release(at: time), flags: event.flags, proxy: proxy)
            } else if event.getIntegerValueField(.keyboardEventAutorepeat) == 0, behavior.press(at: time) {
                scheduleHold()
            }
            return nil
        }

        if type == .keyDown || (type == .flagsChanged && Self.isModifierDown(event)) {
            cancelHoldTimer()
            send(behavior.promote(), flags: event.flags, proxy: proxy)
        }
        Self.applyControl(to: event, holdingControl: behavior.isHoldingControl)
        return forwarded
    }

    static func applyControl(to event: CGEvent, holdingControl: Bool) {
        if holdingControl { event.flags.formUnion(controlFlags) }
    }

    static func handling(type: CGEventType, event: CGEvent, capsPressed: Bool) -> (needed: Bool, isCaps: Bool) {
        // F20 is reserved for the Caps Lock mapping while enabled.
        let isCaps =
            (type == .keyDown || type == .keyUp)
            && event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_F20)
        return (isCaps || capsPressed, isCaps)
    }

    private func scheduleHold() {
        let timer = Timer(timeInterval: KeyBehavior.holdDelay, repeats: false) { [weak self] _ in
            guard let self, acceptingInput, allowsInput() else { return }
            send(behavior.promote(), flags: physicalFlags(), proxy: nil)
        }
        holdTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func allowsInput() -> Bool {
        if !IsSecureEventInputEnabled() { return true }
        suspendInput()
        return false
    }

    private func suspendInput() {
        acceptingInput = false
        cancelPress()
        guard !accessRefreshPending else { return }
        accessRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            accessRefreshPending = false
            onAccessChanged?()
        }
    }

    private func cancelPress() {
        cancelHoldTimer()
        send(behavior.reset(), flags: [], proxy: nil)
    }

    private func cancelHoldTimer() {
        holdTimer?.invalidate()
        holdTimer = nil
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

    private func send(_ actions: KeyActions, flags: @autoclosure () -> CGEventFlags, proxy: CGEventTapProxy?) {
        func post(_ action: KeyAction, flags: CGEventFlags) {
            Self.emitEvents(for: action, flags: flags, physicalFlags: physicalFlags, source: eventSource) { event in
                if let eventCollector {
                    eventCollector(action, event)
                } else if let proxy {
                    event.tapPostEvent(proxy)
                } else {
                    event.post(tap: .cgSessionEventTap)
                }
            }
        }
        switch actions {
        case .none:
            break
        case .one(let action):
            post(action, flags: action == .controlUp ? [] : flags())
        case .controlTap:
            post(.controlDown, flags: flags())
            post(.controlUp, flags: [])
        }
    }

    static func emitEvents(
        for action: KeyAction, flags: CGEventFlags, physicalFlags: () -> CGEventFlags, source: CGEventSource?,
        emit: (CGEvent) -> Void
    ) {
        func emitKey(_ key: Int, down: Bool, type: CGEventType, flags: CGEventFlags) {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down) else {
                return
            }
            event.type = type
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
            emitKey(kVK_Escape, down: true, type: .keyDown, flags: flags)
            emitKey(kVK_Escape, down: false, type: .keyUp, flags: flags)
        }
    }
}

struct NoCapsError: LocalizedError {
    let errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}
