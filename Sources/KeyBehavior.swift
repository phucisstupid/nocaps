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

    private enum State {
        case idle
        case pending(TimeInterval)
        case holding
    }

    private var state = State.idle

    var isPressed: Bool {
        if case .idle = state {
            return false
        }
        return true
    }

    var isHoldingControl: Bool {
        if case .holding = state {
            return true
        }
        return false
    }

    @discardableResult
    mutating func press(at time: TimeInterval) -> Bool {
        guard !isPressed else { return false }
        state = .pending(time)
        return true
    }

    mutating func promote() -> KeyActions {
        guard case .pending = state else { return .none }
        state = .holding
        return .one(.controlDown)
    }

    mutating func release(at time: TimeInterval) -> KeyActions {
        let previous = state
        state = .idle
        switch previous {
        case .idle: return .none
        case .pending(let pressedAt):
            return time - pressedAt < Self.holdDelay ? .one(.escape) : .controlTap
        case .holding: return .one(.controlUp)
        }
    }

    mutating func reset() -> KeyActions {
        let actions: KeyActions = isHoldingControl ? .one(.controlUp) : .none
        state = .idle
        return actions
    }
}
