#pragma once

#include <cassert>
#include <cstdio>
#include <cstring>
#include <limits>
#include <string>
#include <vector>

#ifdef NDEBUG
#error Build these checks with assertions enabled.
#endif

namespace {
std::vector<std::vector<INPUT>> capturedInputs;
UINT acceptedCount = std::numeric_limits<UINT>::max();
bool allowSafetyTimer = true;
bool holdTimerRunning = false;
int holdTimerKills = 0, safetyTimerSets = 0, safetyTimerKills = 0;
UINT lastSafetyInterval = 0;
ULONG lastSafetyTolerance = 0;
int workingSetTrims = 0;
std::vector<UINT> postedMessages;
ULONGLONG fakeTicks = 1000;
int openDesktopCalls = 0, closeDesktopCalls = 0, threadDesktopQueries = 0;
bool openDesktopSucceeds = true;
std::wstring fakeInputDesktop = L"Default", fakeThreadDesktop = L"Default";
struct TrayCall { DWORD message; UINT flags; UINT version; std::wstring tip; };
std::vector<TrayCall> trayCalls;
bool traySucceeds = true;
int hookInstalls = 0, hookUninstalls = 0, nextHookCalls = 0;

HDESK fakeInputDesk() { return reinterpret_cast<HDESK>(&fakeInputDesktop); }
HDESK fakeThreadDesk() { return reinterpret_cast<HDESK>(&fakeThreadDesktop); }
HWINEVENTHOOK fakeDesktopHook() { return reinterpret_cast<HWINEVENTHOOK>(&behavior); }
HHOOK fakeKeyHook() { return reinterpret_cast<HHOOK>(&control); }

UINT WINAPI mockSendInput(UINT count, LPINPUT inputs, int size) {
    assert(size == static_cast<int>(sizeof(INPUT)));
    capturedInputs.emplace_back(inputs, inputs + count);
    return count < acceptedCount ? count : acceptedCount;
}
UINT_PTR WINAPI mockSetTimer(HWND, UINT_PTR id, UINT, TIMERPROC) {
    assert(id == holdTimer);
    holdTimerRunning = true;
    return id;
}
UINT_PTR WINAPI mockSetCoalescableTimer(HWND, UINT_PTR id, UINT interval, TIMERPROC, ULONG tolerance) {
    assert(id == safetyTimer);
    if (!allowSafetyTimer) return 0;
    ++safetyTimerSets;
    lastSafetyInterval = interval;
    lastSafetyTolerance = tolerance;
    return id;
}
BOOL WINAPI mockSetProcessWorkingSetSizeEx(HANDLE process, SIZE_T minSize, SIZE_T maxSize, DWORD flags) {
    assert(process == GetCurrentProcess());
    assert(minSize == static_cast<SIZE_T>(-1) && maxSize == static_cast<SIZE_T>(-1) && flags == 0);
    ++workingSetTrims;
    return TRUE;
}
BOOL WINAPI mockKillTimer(HWND, UINT_PTR id) {
    if (id == holdTimer) { holdTimerRunning = false; ++holdTimerKills; }
    if (id == safetyTimer) ++safetyTimerKills;
    return TRUE;
}
BOOL WINAPI mockPostMessage(HWND, UINT msg, WPARAM, LPARAM) { postedMessages.push_back(msg); return TRUE; }
ULONGLONG WINAPI mockTickCount() { return fakeTicks; }
HDESK WINAPI mockOpenInputDesktop(DWORD, BOOL, ACCESS_MASK) {
    ++openDesktopCalls;
    return openDesktopSucceeds ? fakeInputDesk() : nullptr;
}
HDESK WINAPI mockGetThreadDesktop(DWORD) { return fakeThreadDesk(); }
BOOL WINAPI mockGetUserObjectInfo(HANDLE obj, int index, PVOID info, DWORD length, LPDWORD needed) {
    assert(index == UOI_NAME);
    const bool isThread = obj == fakeThreadDesk();
    if (isThread) ++threadDesktopQueries;
    const std::wstring& name = isThread ? fakeThreadDesktop : fakeInputDesktop;
    const DWORD bytes = static_cast<DWORD>((name.size() + 1) * sizeof(wchar_t));
    if (needed) *needed = bytes;
    if (bytes > length) return FALSE;
    if (info) std::memcpy(info, name.c_str(), bytes);
    return TRUE;
}
BOOL WINAPI mockCloseDesktop(HDESK d) { assert(d == fakeInputDesk()); ++closeDesktopCalls; return TRUE; }
BOOL WINAPI mockShellNotify(DWORD msg, PNOTIFYICONDATAW d) {
    trayCalls.push_back({msg, d->uFlags, d->uVersion, d->szTip});
    return traySucceeds ? TRUE : FALSE;
}
HHOOK WINAPI mockSetHook(int, HOOKPROC, HINSTANCE, DWORD) { ++hookInstalls; return fakeKeyHook(); }
BOOL WINAPI mockUnhook(HHOOK h) { assert(h == fakeKeyHook()); ++hookUninstalls; return TRUE; }
SHORT WINAPI mockKeyState(int) { return 0; }
LRESULT WINAPI mockNextHook(HHOOK, int, WPARAM, LPARAM) { ++nextHookCalls; return 0; }

void resetCheck() {
    behavior = KeyBehavior{};
    control = ControlState{};
    acceptingInput = enabled = sessionActive = true;
    sleeping = capsDown = escapeReleasePending = safetyTimerRunning = false;
    safetyTimerInterval = 0;
    lastError = nullptr;
    lastTrayStatus = L"Active";
    desktopHook = fakeDesktopHook();
    hook = nullptr;
    threadDesktopNameBytes = 0;
    capturedInputs.clear();
    acceptedCount = std::numeric_limits<UINT>::max();
    allowSafetyTimer = true;
    holdTimerRunning = false;
    holdTimerKills = safetyTimerSets = safetyTimerKills = 0;
    lastSafetyInterval = 0;
    lastSafetyTolerance = 0;
    workingSetTrims = 0;
    postedMessages.clear();
    fakeTicks = 1000;
    openDesktopCalls = closeDesktopCalls = threadDesktopQueries = 0;
    openDesktopSucceeds = traySucceeds = true;
    fakeInputDesktop = fakeThreadDesktop = L"Default";
    trayCalls.clear();
    hookInstalls = hookUninstalls = nextHookCalls = 0;
}

KBDLLHOOKSTRUCT makeKey(DWORD vk, DWORD scan = 0, DWORD flags = 0, ULONG_PTR extra = 0) {
    KBDLLHOOKSTRUCT k{};
    k.vkCode = vk; k.scanCode = scan; k.flags = flags; k.dwExtraInfo = extra;
    return k;
}

void expectKey(const INPUT& input, WORD key, bool up) {
    assert(input.type == INPUT_KEYBOARD && input.ki.wVk == key && input.ki.wScan == 0);
    assert(input.ki.dwFlags == static_cast<DWORD>(up ? KEYEVENTF_KEYUP : 0) && input.ki.dwExtraInfo == marker);
}
} // namespace

int main() {
    sendInput = mockSendInput;
    setTimer = mockSetTimer;
    setCoalescableTimer = mockSetCoalescableTimer;
    killTimer = mockKillTimer;
    postMessage = mockPostMessage;
    tickCount = mockTickCount;
    openInputDesktop = mockOpenInputDesktop;
    getThreadDesktop = mockGetThreadDesktop;
    getUserObjectInformation = mockGetUserObjectInfo;
    closeDesktop = mockCloseDesktop;
    shellNotifyIcon = mockShellNotify;
    setWindowsHookEx = mockSetHook;
    unhookWindowsHookEx = mockUnhook;
    getAsyncKeyState = mockKeyState;
    callNextHookEx = mockNextHook;
    setProcessWorkingSetSizeEx = mockSetProcessWorkingSetSizeEx;

    // 1. Desktop cache, secure-desktop rejection, and dual-rate coalescable safety timer.
    resetCheck();
    assert(!needsSafetyTimer() && safetyTimerIntervalNeeded() == 0);
    assert(inputDesktopIsActive() && inputDesktopIsActive());
    assert(openDesktopCalls == 2 && closeDesktopCalls == 2 && threadDesktopQueries == 1);
    fakeInputDesktop = L"Winlogon";
    assert(!inputDesktopIsActive());
    openDesktopSucceeds = false;
    assert(!inputDesktopIsActive() && closeDesktopCalls == 3);

    resetCheck();
    desktopHook = nullptr;
    assert(needsSafetyTimer() && safetyTimerIntervalNeeded() == slowSafetyInterval);
    desktopHook = fakeDesktopHook();
    acceptingInput = false;
    assert(safetyTimerIntervalNeeded() == fastSafetyInterval);
    acceptingInput = true;
    lastTrayStatus = nullptr;
    assert(safetyTimerIntervalNeeded() == slowSafetyInterval);
    lastTrayStatus = L"Active";
    assert(startSafetyTimer(slowSafetyInterval) && safetyTimerInterval == slowSafetyInterval);
    assert(lastSafetyInterval == slowSafetyInterval && lastSafetyTolerance == slowSafetyTolerance);
    allowSafetyTimer = false;
    assert(!startSafetyTimer(fastSafetyInterval));
    allowSafetyTimer = true;
    assert(startSafetyTimer(fastSafetyInterval) && safetyTimerInterval == fastSafetyInterval);
    assert(lastSafetyTolerance == fastSafetyTolerance);
    allowSafetyTimer = false;
    assert(startSafetyTimer(slowSafetyInterval) && safetyTimerInterval == fastSafetyInterval);

    // 2. Tighter hook fast path: ordinary keys, rolling key-ups while pending, and chorded keys while holding Control.
    resetCheck();
    auto keyA = makeKey('A', 0x1E);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&keyA)) == 0);
    assert(nextHookCalls == 1 && openDesktopCalls == 0);
    assert(!interceptKey(makeKey(VK_CAPITAL, 0x3A, LLKHF_INJECTED), true));
    assert(!interceptKey(makeKey(VK_CAPITAL, 0x3A, 0, marker), true));

    auto caps = makeKey(VK_CAPITAL, 0x3A);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(behavior.isPending() && openDesktopCalls == 1);
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&keyA)) == 0);
    assert(keyboardHook(HC_ACTION, WM_SYSKEYUP, reinterpret_cast<LPARAM>(&keyA)) == 0);
    assert(behavior.isPending() && openDesktopCalls == 1 && nextHookCalls == 3);
    auto keyJ = makeKey('J', 0x24);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&keyJ)) == 1);
    assert(behavior.isHoldingControl() && openDesktopCalls == 2);
    auto keyK = makeKey('K', 0x25);
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&keyJ)) == 0);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&keyK)) == 0);
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&keyK)) == 0);
    assert(openDesktopCalls == 2 && nextHookCalls == 6);
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(!behavior.isPressed() && !control.syntheticLeftDown && openDesktopCalls == 3);

    // 3. Caps tap, fast chord batch replay, and safetyTimer stop/relaxation on release & cancelPress.
    resetCheck();
    assert(interceptKey(caps, true) && safetyTimerRunning && holdTimerRunning);
    fakeTicks = 1050;
    assert(interceptKey(caps, false) && !safetyTimerRunning && !holdTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_ESCAPE, false);
    expectKey(capturedInputs[0][1], VK_ESCAPE, true);

    resetCheck();
    assert(interceptKey(caps, true));
    auto right = makeKey(VK_RIGHT, 0x4D, LLKHF_EXTENDED);
    assert(interceptKey(right, true) && behavior.isHoldingControl() && !holdTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    assert(capturedInputs[0][1].ki.wScan == 0x4D
           && capturedInputs[0][1].ki.dwFlags == (KEYEVENTF_SCANCODE | KEYEVENTF_EXTENDEDKEY)
           && capturedInputs[0][1].ki.dwExtraInfo == marker);
    assert(interceptKey(caps, false) && !safetyTimerRunning);
    assert(capturedInputs.size() == 2 && capturedInputs[1].size() == 1);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true);

    // Missing desktopHook relaxes fast -> slow after Caps tap or WM_DEVICECHANGE cancelPress.
    resetCheck();
    desktopHook = nullptr;
    assert(interceptKey(caps, true) && safetyTimerInterval == fastSafetyInterval);
    fakeTicks = 1020;
    assert(interceptKey(caps, false) && safetyTimerRunning && safetyTimerInterval == slowSafetyInterval);
    assert(safetyTimerKills == 0 && lastSafetyTolerance == slowSafetyTolerance);

    resetCheck();
    desktopHook = nullptr;
    assert(interceptKey(caps, true) && safetyTimerInterval == fastSafetyInterval);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVNODES_CHANGED, 0) == TRUE);
    assert(!behavior.isPressed() && !holdTimerRunning && safetyTimerRunning);
    assert(safetyTimerInterval == slowSafetyInterval && safetyTimerKills == 0);

    // WM_QUERYENDSESSION while idle and refreshMessage round-trip never spuriously start safetyTimer.
    resetCheck();
    assert(windowProcedure(nullptr, WM_QUERYENDSESSION, 0, 0) == TRUE);
    assert(!acceptingInput && !safetyTimerRunning && safetyTimerSets == 0 && safetyTimerKills == 0);

    resetCheck();
    hook = fakeKeyHook();
    assert(windowProcedure(nullptr, refreshMessage, 0, 0) == 0);
    assert(acceptingInput && hook == fakeKeyHook() && !safetyTimerRunning);
    assert(safetyTimerSets == 0 && safetyTimerKills == 0 && workingSetTrims == 1);

    // 4. Partial SendInput failure & failed cancelPress release keep fast retry state until release succeeds.
    resetCheck();
    assert(interceptKey(caps, true));
    acceptedCount = 1;
    fakeTicks = 1020;
    assert(interceptKey(caps, false) && escapeReleasePending && !enabled && safetyTimerRunning);
    assert(capturedInputs.size() == 1 && releaseKeys() && !escapeReleasePending);
    assert(capturedInputs.size() == 2 && capturedInputs[1].size() == 1);
    expectKey(capturedInputs[1][0], VK_ESCAPE, true);

    resetCheck();
    behavior.press(6000);
    assert(!sendAction(behavior.promote()));
    acceptedCount = 0;
    cancelPress();
    assert(!acceptingInput && !behavior.isPressed() && control.syntheticLeftDown);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
    acceptedCount = 1;
    assert(releaseKeys() && !control.syntheticLeftDown);

    // 5. Power/session no-op filtering, working-set trim lifecycle, desktopSwitched filtering, and tray updates.
    resetCheck();
    hook = fakeKeyHook();
    assert(!handlePowerBroadcast(PBT_APMPOWERSTATUSCHANGE) && !handlePowerBroadcast(PBT_APMRESUMEAUTOMATIC));
    assert(handlePowerBroadcast(PBT_APMSUSPEND) && hook == nullptr && hookUninstalls == 1 && workingSetTrims == 1);
    assert(handlePowerBroadcast(PBT_APMRESUMEAUTOMATIC) && hook == fakeKeyHook() && hookInstalls == 1
           && workingSetTrims == 2);
    assert(!handleSessionChange(WTS_SESSION_UNLOCK) && handleSessionChange(WTS_SESSION_LOCK) && hook == nullptr
           && workingSetTrims == 3);
    assert(handleSessionChange(WTS_SESSION_UNLOCK) && hook == fakeKeyHook() && workingSetTrims == 4);

    resetCheck();
    refresh();
    assert(acceptingInput && !safetyTimerRunning && workingSetTrims == 1);
    fakeInputDesktop = L"Winlogon";
    refresh();
    assert(!acceptingInput && safetyTimerRunning && safetyTimerInterval == fastSafetyInterval && workingSetTrims == 1);
    fakeInputDesktop = L"Default";
    refresh();
    assert(acceptingInput && !safetyTimerRunning && workingSetTrims == 2);
    behavior.press(1000);
    refresh();
    assert(safetyTimerRunning && workingSetTrims == 2);
    behavior.reset();
    enabled = false;
    refresh();
    assert(!acceptingInput && !safetyTimerRunning && workingSetTrims == 3);

    postedMessages.clear();
    desktopSwitched(nullptr, EVENT_SYSTEM_DESKTOPSWITCH, nullptr, 0, 0, 0, 0);
    assert(postedMessages.empty());
    control.syntheticLeftDown = true;
    desktopSwitched(nullptr, EVENT_SYSTEM_DESKTOPSWITCH, nullptr, 0, 0, 0, 0);
    assert(postedMessages.size() == 1 && postedMessages.back() == refreshMessage);
    control.released();
    enabled = true;
    postedMessages.clear();
    desktopSwitched(nullptr, EVENT_SYSTEM_DESKTOPSWITCH, nullptr, 0, 0, 0, 0);
    assert(postedMessages.size() == 1 && postedMessages.back() == refreshMessage);

    resetCheck();
    lastTrayStatus = nullptr;
    updateTray();
    updateTray();
    assert(trayCalls.size() == 2 && trayCalls[0].message == NIM_ADD
           && trayCalls[1].message == NIM_SETVERSION && trayCalls[1].version == NOTIFYICON_VERSION_4);
    enabled = false;
    updateTray();
    assert(trayCalls.size() == 3 && trayCalls[2].message == NIM_MODIFY);

    std::puts("Windows remapper checks passed");
}
