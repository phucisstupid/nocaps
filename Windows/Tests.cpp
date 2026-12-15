#include "ControlState.h"
#include "KeyBehavior.h"

#include <cassert>
#include <cstdio>
#include <limits>

#ifdef NDEBUG
#error Build these checks with assertions enabled.
#endif

static_assert(sizeof(KeyAction) == 1, "KeyAction should use compact storage");
static_assert(sizeof(ControlState) == 2, "ControlState should stay compact");

constexpr bool checkConstexprBehavior() noexcept {
    KeyBehavior key;
    if (key.isPressed() || key.isPending() || key.isHoldingControl()) return false;
    key.press(100);
    if (!key.isPressed() || !key.isPending() || key.isHoldingControl()) return false;
    if (key.release(279) != KeyAction::escape) return false;
    if (key.isPressed() || key.isPending() || key.isHoldingControl()) return false;

    key.press(500);
    if (key.promote() != KeyAction::controlDown) return false;
    if (!key.isPressed() || key.isPending() || !key.isHoldingControl()) return false;
    if (key.release(501) != KeyAction::controlUp) return false;

    ControlState control;
    if (!control.press() || !control.needsRelease()) return false;
    if (control.physicalEvent(true, true) || control.needsRelease()) return false;
    if (!control.physicalEvent(false, true) || !control.needsRelease()) return false;
    control.released();
    return !control.needsRelease() && !control.syntheticLeftDown && !control.physicalLeftDown;
}

static_assert(checkConstexprBehavior(), "KeyBehavior and ControlState must work in constexpr");

static void checkControlOwnership() {
    ControlState control;
    static_assert(noexcept(control.press()));
    static_assert(noexcept(control.needsRelease()));
    static_assert(noexcept(control.released()));
    static_assert(noexcept(control.physicalEvent(true, false)));

    assert(!control.physicalLeftDown && !control.syntheticLeftDown);
    assert(!control.needsRelease());
    assert(control.press());
    assert(control.syntheticLeftDown && control.needsRelease());
    assert(!control.press());
    // A failed injection leaves ownership pending for the next cleanup attempt.
    assert(control.needsRelease() && control.syntheticLeftDown);
    control.released();
    assert(!control.needsRelease() && !control.syntheticLeftDown);

    // Caps neither duplicates nor releases a physical left Control already held.
    assert(!control.physicalEvent(true, false));
    assert(control.physicalLeftDown && !control.press());
    assert(!control.needsRelease());
    control.released();
    assert(control.physicalLeftDown);
    assert(!control.physicalEvent(false, false));
    assert(!control.physicalLeftDown && !control.syntheticLeftDown);

    // Releasing physical Control during a Caps hold transfers ownership to Caps.
    assert(!control.physicalEvent(true, false));
    assert(!control.press());
    assert(control.physicalEvent(false, true));
    assert(!control.physicalLeftDown && control.syntheticLeftDown);
    assert(control.needsRelease());
    control.released();

    assert(control.press());
    assert(!control.physicalEvent(true, true));
    assert(control.physicalEvent(false, true));
    assert(control.needsRelease());
    control.released();

    // Physical Control pressed during a synthetic hold survives Caps cleanup.
    assert(control.press());
    assert(!control.physicalEvent(true, true));
    assert(!control.needsRelease());
    control.released();
    assert(control.physicalLeftDown && !control.syntheticLeftDown);
    assert(!control.physicalEvent(false, false));

    // Resetting tap/hold behavior must not forget an unsuccessful Control-up.
    KeyBehavior caps;
    caps.press(0);
    assert(caps.isPending());
    assert(caps.promote() == KeyAction::controlDown);
    assert(!caps.isPending() && caps.isHoldingControl());
    assert(control.press());
    caps.reset();
    assert(!caps.isPressed() && !caps.isPending());
    assert(control.needsRelease());
    control.released();
    assert(!control.needsRelease());

    caps.press(1000);
    assert(caps.promote() == KeyAction::controlDown);
    assert(!control.physicalEvent(true, true));
    assert(!control.press());
    caps.reset();
    control.released();
    assert(control.physicalLeftDown);
    assert(!control.physicalEvent(false, false));

    std::puts("Windows ControlState: physical ownership, takeover, and failed cleanup passed");
}

int main() {
    checkControlOwnership();
    KeyBehavior key;
    static_assert(noexcept(key.isPressed()));
    static_assert(noexcept(key.isPending()));
    static_assert(noexcept(key.isHoldingControl()));
    static_assert(noexcept(key.press(0)));
    static_assert(noexcept(key.promote()));
    static_assert(noexcept(key.release(0)));
    static_assert(noexcept(key.reset()));

    assert(!key.isPressed() && !key.isPending() && !key.isHoldingControl());
    assert(key.release(0) == KeyAction::none);
    assert(key.promote() == KeyAction::none);
    key.reset();

    // Escape is emitted only on release, strictly before the hold threshold.
    key.press(1000);
    assert(key.isPressed() && key.isPending() && !key.isHoldingControl());
    assert(key.release(1179) == KeyAction::escape);
    assert(!key.isPressed() && !key.isPending());
    key.press(2000);
    assert(key.release(2180) == KeyAction::controlTap);
    key.press(3000);
    assert(key.release(4000) == KeyAction::controlTap);

    // Unsigned tick arithmetic handles wraparound cleanly.
    constexpr auto maxTick = std::numeric_limits<std::uint64_t>::max();
    key.press(maxTick - 10);
    assert(key.release(168) == KeyAction::escape);
    key.press(maxTick - 10);
    assert(key.release(169) == KeyAction::controlTap);

    // A timer or fast chord promotes once, even before the hold threshold.
    key.press(5000);
    assert(key.isPending());
    assert(key.promote() == KeyAction::controlDown);
    assert(key.isPressed() && !key.isPending() && key.isHoldingControl());
    assert(key.promote() == KeyAction::none);
    assert(key.release(5001) == KeyAction::controlUp);
    assert(!key.isPressed() && !key.isPending() && !key.isHoldingControl());
    assert(key.release(5002) == KeyAction::none);

    // Windows key repeats neither restart the clock nor add another press.
    key.press(6000);
    key.press(6179);
    assert(key.isPending());
    assert(key.release(6180) == KeyAction::controlTap);
    key.press(7000);
    assert(key.promote() == KeyAction::controlDown);
    key.press(7001);
    assert(!key.isPending() && key.isHoldingControl());
    assert(key.release(7002) == KeyAction::controlUp);

    // Pause/session cleanup cancels pending taps and releases Control once.
    key.press(8000);
    key.reset();
    assert(!key.isPressed() && !key.isPending() && !key.isHoldingControl());
    assert(key.release(8001) == KeyAction::none);
    assert(key.promote() == KeyAction::none);
    key.press(9000);
    assert(key.promote() == KeyAction::controlDown);
    key.reset();
    assert(!key.isPressed() && !key.isPending() && !key.isHoldingControl());
    key.reset();
    assert(key.release(9001) == KeyAction::none);
    key.press(10000);
    assert(key.release(10001) == KeyAction::escape);

    std::puts("Windows KeyBehavior: taps, holds, chords, repeats, wraparound, and cleanup passed");
}
