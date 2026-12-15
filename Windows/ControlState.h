#pragma once

class ControlState {
public:
    bool physicalLeftDown = false;
    bool syntheticLeftDown = false;

    constexpr bool press() noexcept {
        if (physicalLeftDown || syntheticLeftDown) return false;
        syntheticLeftDown = true;
        return true;
    }

    constexpr bool needsRelease() const noexcept { return syntheticLeftDown && !physicalLeftDown; }

    constexpr void released() noexcept { syntheticLeftDown = false; }

    constexpr bool physicalEvent(bool down, bool capsHolding) noexcept {
        physicalLeftDown = down;
        if (down || !capsHolding) return false;
        // Suppress physical key-up until Caps releases its share of Control.
        syntheticLeftDown = true;
        return true;
    }
};
