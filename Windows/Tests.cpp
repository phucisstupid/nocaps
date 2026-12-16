#include "ControlState.h"
#include "KeyBehavior.h"

#include <cassert>
#include <cstdio>
#include <limits>
#include <type_traits>

#ifdef NDEBUG
#error Build these checks with assertions enabled.
#endif

static_assert(sizeof(KeyAction) == 1 && sizeof(ControlState) == 2);
static_assert(std::is_trivially_destructible_v<KeyBehavior>);
static_assert(std::is_trivially_destructible_v<ControlState>);

constexpr bool checkConstexpr() noexcept {
    KeyBehavior k;
    k.press(100);
    if (!k.isPending() || k.release(279) != KeyAction::escape || k.isPressed()) return false;
    k.press(500);
    if (k.release(100) != KeyAction::escape || k.isPressed()) return false;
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
    // Repeated physical Control keydowns while holding remain pass-through and preserve state.
    assert(!control.physicalEvent(true, true) && control.physicalLeftDown && !control.needsRelease());
    assert(control.physicalEvent(false, true) && control.needsRelease());
    control.released();
    assert(!control.needsRelease());

    ControlState physicalOnly;
    assert(!physicalOnly.physicalEvent(true, false) && physicalOnly.physicalLeftDown);
    assert(!physicalOnly.press() && !physicalOnly.needsRelease());
    physicalOnly.released();
    assert(physicalOnly.physicalLeftDown && !physicalOnly.syntheticLeftDown);
    assert(!physicalOnly.physicalEvent(false, false) && !physicalOnly.physicalLeftDown && !physicalOnly.needsRelease());

    // Physical Control held before Caps promotes, then released while Caps still holds Control.
    ControlState handoff;
    assert(!handoff.physicalEvent(true, false));
    assert(!handoff.press() && !handoff.syntheticLeftDown && !handoff.needsRelease());
    assert(handoff.physicalEvent(false, true) && !handoff.physicalLeftDown && handoff.syntheticLeftDown && handoff.needsRelease());
    handoff.released();
    assert(!handoff.syntheticLeftDown && !handoff.needsRelease());

    // Orphan physical key-up while idle passes through; while Caps holds Control it is suppressed and transfers ownership.
    ControlState orphanUp;
    assert(!orphanUp.physicalEvent(false, false) && !orphanUp.physicalLeftDown && !orphanUp.syntheticLeftDown);
    assert(orphanUp.physicalEvent(false, true) && !orphanUp.physicalLeftDown && orphanUp.syntheticLeftDown && orphanUp.needsRelease());
    orphanUp.released();
    assert(!orphanUp.syntheticLeftDown && !orphanUp.needsRelease());

    // Rollback of synthetic press (e.g. SendInput returned 0) leaves ControlState completely clean.
    ControlState rollback;
    assert(rollback.press() && rollback.syntheticLeftDown && rollback.needsRelease());
    rollback.released();
    assert(!rollback.syntheticLeftDown && !rollback.needsRelease());
    assert(rollback.press() && rollback.syntheticLeftDown);

    KeyBehavior key;
    assert(key.release(0) == KeyAction::none && key.promote() == KeyAction::none);
    key.press(0);
    assert(key.release(0) == KeyAction::escape);
    key.press(0);
    assert(key.release(KeyBehavior::holdDelay - 1) == KeyAction::escape);
    key.press(0);
    assert(key.release(KeyBehavior::holdDelay) == KeyAction::controlTap);
    key.press(1000);
    assert(key.release(1000) == KeyAction::escape);
    key.press(1000);
    assert(key.release(1179) == KeyAction::escape);
    key.press(2000);
    assert(key.release(2180) == KeyAction::controlTap);
    // Autorepeat press while pending must not reset the original timestamp.
    key.press(3000);
    key.press(3150);
    assert(key.isPending() && key.release(3180) == KeyAction::controlTap);
    // Equal or backward timestamps emit Escape without unsigned underflow wraparound (parity with macOS/web).
    key.press(500);
    assert(key.release(100) == KeyAction::escape);
    key.press(1000);
    assert(key.release(999) == KeyAction::escape);
    key.press(1000);
    assert(key.release(0) == KeyAction::escape);
    constexpr auto maxTick = std::numeric_limits<std::uint64_t>::max();
    key.press(maxTick - 10);
    assert(key.release(maxTick) == KeyAction::escape);
    key.press(maxTick - 10);
    assert(key.release(168) == KeyAction::escape);
    key.press(maxTick - 10);
    assert(key.release(169) == KeyAction::escape);
    key.press(maxTick - KeyBehavior::holdDelay + 1);
    assert(key.release(maxTick) == KeyAction::escape);
    key.press(maxTick - KeyBehavior::holdDelay);
    assert(key.release(maxTick) == KeyAction::controlTap);
    key.press(maxTick);
    assert(key.release(maxTick) == KeyAction::escape);
    key.press(maxTick);
    assert(key.release(0) == KeyAction::escape);
    key.press(0);
    assert(key.release(maxTick) == KeyAction::controlTap);

    key.press(5000);
    assert(key.promote() == KeyAction::controlDown && key.promote() == KeyAction::none);
    key.press(5001);
    assert(key.isHoldingControl() && key.release(5002) == KeyAction::controlUp);
    key.press(6000);
    key.reset();
    assert(!key.isPressed() && !key.isPending() && !key.isHoldingControl());
    assert(key.promote() == KeyAction::none && key.release(6001) == KeyAction::none);
    key.press(7000);
    key.promote();
    key.reset();
    assert(!key.isPressed() && key.release(7001) == KeyAction::none);

    std::puts("Windows KeyBehavior and ControlState checks passed");
}
