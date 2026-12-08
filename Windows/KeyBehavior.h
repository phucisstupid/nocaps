#pragma once

#include <cstdint>

enum class KeyAction { none, controlDown, controlUp, controlTap, escape };

class KeyBehavior {
public:
    static constexpr std::uint64_t holdDelay = 180;

    bool isPressed() const { return state_ != State::idle; }
    bool isHoldingControl() const { return state_ == State::holding; }

    void press(std::uint64_t time) {
        if (isPressed()) return;
        state_ = State::pending;
        pressedAt_ = time;
    }

    KeyAction promote() {
        if (state_ != State::pending) return KeyAction::none;
        state_ = State::holding;
        return KeyAction::controlDown;
    }

    KeyAction release(std::uint64_t time) {
        const auto previous = state_;
        reset();
        if (previous == State::holding) return KeyAction::controlUp;
        if (previous == State::idle) return KeyAction::none;
        return time - pressedAt_ < holdDelay ? KeyAction::escape : KeyAction::controlTap;
    }

    void reset() { state_ = State::idle; }

private:
    enum class State { idle, pending, holding };
    State state_ = State::idle;
    std::uint64_t pressedAt_ = 0;
};
