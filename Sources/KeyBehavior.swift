import Foundation

enum KeyAction: Equatable {
    case controlDown, controlUp, escape
}

enum KeyActions: Equatable {
    case none
    case one(KeyAction)
    case controlTap
}

struct KeyBehavior {
    static let holdDelay: TimeInterval = 0.18
    static let holdDelayNanoseconds: UInt64 = 180_000_000

    private var pressedCount: Int32 = 0
    private var pending = false
    private var pendingSinceNanoseconds: UInt64 = 0

    var isPressed: Bool {
        pressedCount > 0
    }

    var isPending: Bool {
        pending
    }

    var isHoldingControl: Bool {
        pressedCount > 0 && !pending
    }

    @discardableResult
    mutating func press(at time: TimeInterval) -> Bool {
        press(atNanoseconds: Self.nanoseconds(for: time))
    }

    @discardableResult
    mutating func press(atNanoseconds time: UInt64) -> Bool {
        pressedCount += 1
        guard pressedCount == 1 else { return false }
        pending = true
        pendingSinceNanoseconds = time
        return true
    }

    mutating func promote() -> KeyActions {
        guard pending else { return .none }
        pending = false
        return .one(.controlDown)
    }

    mutating func release(at time: TimeInterval) -> KeyActions {
        release(atNanoseconds: Self.nanoseconds(for: time))
    }

    mutating func release(atNanoseconds time: UInt64) -> KeyActions {
        guard pressedCount > 0 else { return .none }
        pressedCount -= 1
        guard pressedCount == 0 else { return .none }
        guard pending else { return .one(.controlUp) }
        pending = false
        return time > pendingSinceNanoseconds && time - pendingSinceNanoseconds >= Self.holdDelayNanoseconds
            ? .controlTap : .one(.escape)
    }

    mutating func reset() -> KeyActions {
        let actions: KeyActions = isHoldingControl ? .one(.controlUp) : .none
        self = Self()
        return actions
    }

    private static func nanoseconds(for time: TimeInterval) -> UInt64 {
        guard time.isFinite, time > 0 else { return 0 }
        let scaled = (time * 1_000_000_000).rounded()
        guard scaled < Double(UInt64.max) else { return UInt64.max }
        return UInt64(scaled)
    }
}
