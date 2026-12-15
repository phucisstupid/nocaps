#include "ControlState.h"
#include "KeyBehavior.h"

#include <cassert>
#include <cstdio>
#include <limits>

#ifdef NDEBUG
#error Build these checks with assertions enabled.
#endif

static_assert(sizeof(KeyAction) == 1 && sizeof(ControlState) == 2);

constexpr bool checkConstexpr() noexcept {
    KeyBehavior k;
    k.press(100);
    if (!k.isPending() || k.release(279) != KeyAction::escape || k.isPressed()) return false;
    k.press(500);
    if (k.promote() != KeyAction::controlDown || !k.isHoldingControl() || k.release(501) != KeyAction::controlUp) return false;
    ControlState c;
    return c.press() && !c.physicalEvent(true, true) && c.physicalEvent(false, true) && c.needsRelease();
}
static_assert(checkConstexpr());

int main() {
    ControlState control;
    assert(!control.needsRelease() && control.press() && !control.press() && control.needsRelease());
    assert(!control.physicalEvent(true, true) && !control.needsRelease());
    assert(control.physicalEvent(false, true) && control.needsRelease());
    control.released();
    assert(!control.needsRelease());
    ControlState physicalOnly;
    assert(!physicalOnly.physicalEvent(true, false) && physicalOnly.physicalLeftDown);
    assert(!physicalOnly.press() && !physicalOnly.needsRelease());
    physicalOnly.released();
    assert(physicalOnly.physicalLeftDown && !physicalOnly.syntheticLeftDown);

    KeyBehavior key;
    assert(key.release(0) == KeyAction::none && key.promote() == KeyAction::none);
    key.press(1000);
    assert(key.release(1179) == KeyAction::escape);
    key.press(2000);
    assert(key.release(2180) == KeyAction::controlTap);
    constexpr auto maxTick = std::numeric_limits<std::uint64_t>::max();
    key.press(maxTick - 10);
    assert(key.release(168) == KeyAction::escape);
    key.press(maxTick - 10);
    assert(key.release(169) == KeyAction::controlTap);

    key.press(5000);
    assert(key.promote() == KeyAction::controlDown && key.promote() == KeyAction::none);
    key.press(5001);
    assert(key.release(5002) == KeyAction::controlUp);
    key.press(6000);
    key.promote();
    key.reset();
    assert(!key.isPressed() && key.release(6001) == KeyAction::none);

    std::puts("Windows KeyBehavior and ControlState checks passed");
}
