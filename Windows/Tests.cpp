#include "ControlState.h"
#include "KeyBehavior.h"

#include <cassert>
#include <cstdio>

#ifdef NDEBUG
#error Build these checks with assertions enabled.
#endif

static void checkControlOwnership() {
    ControlState control;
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
    assert(caps.promote() == KeyAction::controlDown);
    assert(control.press());
    caps.reset();
    assert(!caps.isPressed());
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
    assert(!key.isPressed() && !key.isHoldingControl());
    assert(key.release(0) == KeyAction::none);
    assert(key.promote() == KeyAction::none);
    key.reset();

    // Escape is emitted only on release, strictly before the hold threshold.
    key.press(1000);
    assert(key.isPressed() && !key.isHoldingControl());
    assert(key.release(1179) == KeyAction::escape);
    assert(!key.isPressed());
    key.press(2000);
    assert(key.release(2180) == KeyAction::controlTap);
    key.press(3000);
    assert(key.release(4000) == KeyAction::controlTap);

    // A timer or fast chord promotes once, even before the hold threshold.
    key.press(5000);
    assert(key.promote() == KeyAction::controlDown);
    assert(key.isPressed() && key.isHoldingControl());
    assert(key.promote() == KeyAction::none);
    assert(key.release(5001) == KeyAction::controlUp);
    assert(!key.isPressed() && !key.isHoldingControl());
    assert(key.release(5002) == KeyAction::none);

    // Windows key repeats neither restart the clock nor add another press.
    key.press(6000);
    key.press(6179);
    assert(key.release(6180) == KeyAction::controlTap);
    key.press(7000);
    assert(key.promote() == KeyAction::controlDown);
    key.press(7001);
    assert(key.release(7002) == KeyAction::controlUp);

    // Pause/session cleanup cancels pending taps and releases Control once.
    key.press(8000);
    key.reset();
    assert(key.release(8001) == KeyAction::none);
    assert(key.promote() == KeyAction::none);
    key.press(9000);
    assert(key.promote() == KeyAction::controlDown);
    key.reset();
    assert(!key.isPressed() && !key.isHoldingControl());
    key.reset();
    assert(key.release(9001) == KeyAction::none);
    key.press(10000);
    assert(key.release(10001) == KeyAction::escape);

    std::puts("Windows KeyBehavior: taps, holds, chords, repeats, and cleanup passed");
}
