#pragma once

#include <cstdint>

enum class KeyAction : std::uint8_t { none, controlDown, controlUp, controlTap, escape };

class KeyBehavior {
public:
    static constexpr std::uint64_t holdDelay = 180;

    constexpr bool isPressed() const noexcept { return state_ != State::idle; }
    constexpr bool isPending() const noexcept { return state_ == State::pending; }
    constexpr bool isHoldingControl() const noexcept { return state_ == State::holding; }

    constexpr void press(std::uint64_t time) noexcept {
        if (isPressed()) return;
        state_ = State::pending;
        pressedAt_ = time;
    }

    constexpr KeyAction promote() noexcept {
        if (state_ != State::pending) return KeyAction::none;
        state_ = State::holding;
        return KeyAction::controlDown;
    }

    constexpr KeyAction release(std::uint64_t time) noexcept {
        const auto previous = state_;
        state_ = State::idle;
        if (previous == State::pending) {
            return time > pressedAt_ && time - pressedAt_ >= holdDelay ? KeyAction::controlTap : KeyAction::escape;
        }
        return previous == State::holding ? KeyAction::controlUp : KeyAction::none;
    }

    constexpr void reset() noexcept { state_ = State::idle; }

private:
    enum class State : std::uint8_t { idle, pending, holding };
    State state_ = State::idle;
    std::uint64_t pressedAt_ = 0;
};
