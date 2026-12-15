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
bool holdTimerRunning = false;
int holdTimerKills = 0, safetyTimerSets = 0, safetyTimerKills = 0;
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
    if (id == holdTimer) holdTimerRunning = true;
    if (id == safetyTimer) ++safetyTimerSets;
    return id;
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
    lastError = nullptr;
    lastTrayStatus = L"Active";
    desktopHook = fakeDesktopHook();
    hook = nullptr;
    threadDesktopNameBytes = 0;
    capturedInputs.clear();
    acceptedCount = std::numeric_limits<UINT>::max();
    holdTimerRunning = false;
    holdTimerKills = safetyTimerSets = safetyTimerKills = 0;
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

    // 1. Desktop cache, secure-desktop rejection, and safety timer conditions.
    resetCheck();
    assert(!needsSafetyTimer() && inputDesktopIsActive() && inputDesktopIsActive());
    assert(openDesktopCalls == 2 && closeDesktopCalls == 2 && threadDesktopQueries == 1);
    fakeInputDesktop = L"Winlogon";
    assert(!inputDesktopIsActive());
    openDesktopSucceeds = false;
    assert(!inputDesktopIsActive() && closeDesktopCalls == 3);

    // 2. Fast-path ordinary keystrokes skip desktop checks; injected/marker Caps ignored.
    resetCheck();
    auto keyA = makeKey('A', 0x1E);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&keyA)) == 0);
    assert(nextHookCalls == 1 && openDesktopCalls == 0);
    assert(!interceptKey(makeKey(VK_CAPITAL, 0x3A, LLKHF_INJECTED), true));
    assert(!interceptKey(makeKey(VK_CAPITAL, 0x3A, 0, marker), true));

    // 3. Caps tap, fast chord batch replay, and safetyTimer stop on release.
    resetCheck();
    auto caps = makeKey(VK_CAPITAL, 0x3A);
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

    // 4. Partial SendInput failure pauses safely and keeps retry state until release succeeds.
    resetCheck();
    assert(interceptKey(caps, true));
    acceptedCount = 1;
    fakeTicks = 1020;
    assert(interceptKey(caps, false) && escapeReleasePending && !enabled && safetyTimerRunning);
    assert(capturedInputs.size() == 1 && releaseKeys() && !escapeReleasePending);
    assert(capturedInputs.size() == 2 && capturedInputs[1].size() == 1);
    expectKey(capturedInputs[1][0], VK_ESCAPE, true);

    // 5. Power/session no-op filtering and tray state transitions.
    resetCheck();
    hook = fakeKeyHook();
    assert(!handlePowerBroadcast(PBT_APMPOWERSTATUSCHANGE) && !handlePowerBroadcast(PBT_APMRESUMEAUTOMATIC));
    assert(handlePowerBroadcast(PBT_APMSUSPEND) && hook == nullptr && hookUninstalls == 1);
    assert(handlePowerBroadcast(PBT_APMRESUMEAUTOMATIC) && hook == fakeKeyHook() && hookInstalls == 1);
    assert(!handleSessionChange(WTS_SESSION_UNLOCK) && handleSessionChange(WTS_SESSION_LOCK) && hook == nullptr);
    assert(handleSessionChange(WTS_SESSION_UNLOCK) && hook == fakeKeyHook());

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
