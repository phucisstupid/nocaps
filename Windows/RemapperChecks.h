#pragma once

#include <cassert>
#include <cstdint>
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
bool allowHoldTimer = true;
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
struct TrayCall { DWORD message; UINT flags; UINT version; HICON icon; std::wstring tip; };
std::vector<TrayCall> trayCalls;
bool traySucceeds = true;
int hookInstalls = 0, hookUninstalls = 0, nextHookCalls = 0;
bool hookInstallSucceeds = true;
SHORT fakeAsyncCapsState = 0, fakeAsyncLeftControlState = 0;
SHORT fakeCapsKeyState = 0;
int messageBoxCalls = 0, destroyWindowCalls = 0;
std::wstring lastMessageBoxText;
bool loadImageSucceeds = true;
int loadImageCalls = 0, destroyIconCalls = 0;
int lastIconWidth = 0, lastIconHeight = 0;
std::vector<HICON> destroyedIcons;
std::uintptr_t nextFakeIconId = 1;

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
    if (!allowHoldTimer) return 0;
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
    trayCalls.push_back({msg, d->uFlags, d->uVersion, d->hIcon, d->szTip});
    return traySucceeds ? TRUE : FALSE;
}
HHOOK WINAPI mockSetHook(int, HOOKPROC, HINSTANCE, DWORD) {
    ++hookInstalls;
    return hookInstallSucceeds ? fakeKeyHook() : nullptr;
}
BOOL WINAPI mockUnhook(HHOOK h) { assert(h == fakeKeyHook()); ++hookUninstalls; return TRUE; }
SHORT WINAPI mockAsyncKeyState(int vk) {
    if (vk == VK_CAPITAL) return fakeAsyncCapsState;
    if (vk == VK_LCONTROL) return fakeAsyncLeftControlState;
    return 0;
}
SHORT WINAPI mockGetKeyState(int vk) { return vk == VK_CAPITAL ? fakeCapsKeyState : 0; }
LRESULT WINAPI mockNextHook(HHOOK, int, WPARAM, LPARAM) { ++nextHookCalls; return 0; }
int WINAPI mockMessageBox(HWND, LPCWSTR text, LPCWSTR, UINT) {
    ++messageBoxCalls;
    lastMessageBoxText = text ? text : L"";
    return IDOK;
}
BOOL WINAPI mockDestroyWindow(HWND) { ++destroyWindowCalls; return TRUE; }
HANDLE WINAPI mockLoadImage(HINSTANCE, LPCWSTR, UINT type, int cx, int cy, UINT) {
    assert(type == IMAGE_ICON);
    ++loadImageCalls;
    lastIconWidth = cx;
    lastIconHeight = cy;
    if (!loadImageSucceeds) return nullptr;
    return reinterpret_cast<HANDLE>(++nextFakeIconId);
}
BOOL WINAPI mockDestroyIcon(HICON handle) {
    ++destroyIconCalls;
    destroyedIcons.push_back(handle);
    return TRUE;
}

void resetCheck() {
    behavior = KeyBehavior{};
    control = ControlState{};
    acceptingInput = enabled = sessionActive = true;
    sleeping = endingSession = modalUiOpen = sessionNotificationRegistered = capsDown = escapeReleasePending = safetyTimerRunning = false;
    safetyTimerInterval = 0;
    lastError = nullptr;
    lastTrayStatus = L"Active";
    desktopHook = fakeDesktopHook();
    hook = nullptr;
    icon = nullptr;
    iconDpi = 0;
    taskbarCreated = 0;
    threadDesktopNameBytes = 0;
    capturedInputs.clear();
    acceptedCount = std::numeric_limits<UINT>::max();
    allowHoldTimer = allowSafetyTimer = true;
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
    hookInstallSucceeds = true;
    fakeAsyncCapsState = fakeAsyncLeftControlState = fakeCapsKeyState = 0;
    messageBoxCalls = destroyWindowCalls = 0;
    lastMessageBoxText.clear();
    loadImageSucceeds = true;
    loadImageCalls = destroyIconCalls = 0;
    lastIconWidth = lastIconHeight = 0;
    destroyedIcons.clear();
    nextFakeIconId = 1;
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
    getAsyncKeyState = mockAsyncKeyState;
    getKeyState = mockGetKeyState;
    callNextHookEx = mockNextHook;
    setProcessWorkingSetSizeEx = mockSetProcessWorkingSetSizeEx;
    loadImage = mockLoadImage;
    destroyIcon = mockDestroyIcon;
    messageBox = mockMessageBox;
    destroyWindow = mockDestroyWindow;

    // 1. Desktop cache, secure-desktop rejection, and dual-rate coalescable safety timer.
    resetCheck();
    assert(!needsSafetyTimer() && safetyTimerIntervalNeeded() == 0);
    behavior.press(1000);
    assert(!needsSafetyTimer() && safetyTimerIntervalNeeded() == 0);
    assert(behavior.promote() == KeyAction::controlDown && safetyTimerIntervalNeeded() == fastSafetyInterval);
    behavior.reset();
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
    endingSession = true;
    assert(safetyTimerIntervalNeeded() == 0);
    endingSession = false;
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

    // 2. Tighter hook fast path, Caps autorepeat short-circuit, rolling key-ups, and chorded keys.
    resetCheck();
    auto keyA = makeKey('A', 0x1E);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&keyA)) == 0);
    assert(nextHookCalls == 1 && openDesktopCalls == 0);
    assert(!interceptKey(makeKey(VK_CAPITAL, 0x3A, LLKHF_INJECTED), true));
    assert(!interceptKey(makeKey(VK_CAPITAL, 0x3A, 0, marker), true));

    auto caps = makeKey(VK_CAPITAL, 0x3A);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(behavior.isPending() && capsDown && holdTimerRunning && !safetyTimerRunning && safetyTimerSets == 0);
    assert(openDesktopCalls == 1);
    // Caps Lock autorepeat while pending must not re-query the input desktop.
    for (int i = 0; i < 5; ++i) {
        assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    }
    assert(keyboardHook(HC_ACTION, WM_SYSKEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(behavior.isPending() && openDesktopCalls == 1 && safetyTimerSets == 0 && capturedInputs.empty());
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&keyA)) == 0);
    assert(keyboardHook(HC_ACTION, WM_SYSKEYUP, reinterpret_cast<LPARAM>(&keyA)) == 0);
    assert(behavior.isPending() && openDesktopCalls == 1 && nextHookCalls == 3);
    auto keyJ = makeKey('J', 0x24);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&keyJ)) == 1);
    assert(behavior.isHoldingControl() && !holdTimerRunning && safetyTimerRunning);
    assert(safetyTimerInterval == fastSafetyInterval && safetyTimerSets == 1 && openDesktopCalls == 2);
    // Caps Lock autorepeat while holding Control must not re-query the input desktop (~30 Hz hot path).
    for (int i = 0; i < 10; ++i) {
        assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    }
    assert(openDesktopCalls == 2 && capturedInputs.size() == 1);
    // Injected Caps events still pass through even while capsDown is true.
    assert(!interceptKey(makeKey(VK_CAPITAL, 0x3A, LLKHF_INJECTED), true));
    auto keyK = makeKey('K', 0x25);
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&keyJ)) == 0);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&keyK)) == 0);
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&keyK)) == 0);
    assert(openDesktopCalls == 2 && nextHookCalls == 6);
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(!behavior.isPressed() && !capsDown && !control.syntheticLeftDown && !safetyTimerRunning);
    assert(safetyTimerKills == 1 && openDesktopCalls == 3);
    // When not accepting input, Caps down must pass through even if capsDown was set.
    capsDown = true;
    acceptingInput = false;
    assert(!interceptKey(caps, true));

    // 3. Deferred safetyTimer: zero churn on Escape tap, promotion on chord/hold, failures, and physical Control.
    resetCheck();
    assert(interceptKey(caps, true) && !safetyTimerRunning && safetyTimerSets == 0 && holdTimerRunning);
    fakeTicks = 1050;
    assert(interceptKey(caps, false) && !safetyTimerRunning && safetyTimerSets == 0 && safetyTimerKills == 0 && !holdTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_ESCAPE, false);
    expectKey(capturedInputs[0][1], VK_ESCAPE, true);

    resetCheck();
    assert(interceptKey(caps, true) && !safetyTimerRunning && holdTimerRunning);
    auto right = makeKey(VK_RIGHT, 0x4D, LLKHF_EXTENDED);
    assert(interceptKey(right, true) && behavior.isHoldingControl() && !holdTimerRunning);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval && safetyTimerSets == 1);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    assert(capturedInputs[0][1].ki.wScan == 0x4D
           && capturedInputs[0][1].ki.dwFlags == (KEYEVENTF_SCANCODE | KEYEVENTF_EXTENDEDKEY)
           && capturedInputs[0][1].ki.dwExtraInfo == marker);
    assert(interceptKey(caps, false) && !safetyTimerRunning && safetyTimerKills == 1);
    assert(capturedInputs.size() == 2 && capturedInputs[1].size() == 1);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true);

    // Pause and >0xFF scan codes fall back to wVk replay.
    resetCheck();
    assert(interceptKey(caps, true));
    auto pauseKey = makeKey(VK_PAUSE, 0x45);
    assert(interceptKey(pauseKey, true) && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][1], VK_PAUSE, false);
    resetCheck();
    assert(interceptKey(caps, true));
    auto wideScan = makeKey('B', 0xE11D);
    assert(interceptKey(wideScan, true) && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][1], 'B', false);

    // Hold timeout promotes cleanly, arms safetyTimer, and ignores stale holdTimer notifications.
    resetCheck();
    assert(interceptKey(caps, true) && holdTimerRunning && !safetyTimerRunning);
    assert(windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(!holdTimerRunning && behavior.isHoldingControl() && safetyTimerRunning);
    assert(safetyTimerInterval == fastSafetyInterval && capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    const int desktopCallsAfterHold = openDesktopCalls;
    assert(windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(openDesktopCalls == desktopCallsAfterHold && capturedInputs.size() == 1);
    assert(interceptKey(caps, false) && !safetyTimerRunning && capturedInputs.size() == 2);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true);

    // Desktop switch during pending window is caught on holdTimer without sending Control.
    resetCheck();
    assert(interceptKey(caps, true) && holdTimerRunning && !safetyTimerRunning);
    fakeInputDesktop = L"Winlogon";
    assert(windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(!acceptingInput && !behavior.isPressed() && !holdTimerRunning && capturedInputs.empty());
    assert(!postedMessages.empty() && postedMessages.back() == refreshMessage);

    // Timer creation failures fail safe without leaving Control pressed or behavior pending.
    resetCheck();
    allowHoldTimer = false;
    assert(interceptKey(caps, true));
    assert(!behavior.isPressed() && !capsDown && !acceptingInput && !enabled && lastError != nullptr);
    assert(!safetyTimerRunning && safetyTimerSets == 0 && !postedMessages.empty() && postedMessages.back() == refreshMessage);

    resetCheck();
    assert(interceptKey(caps, true) && holdTimerRunning && !safetyTimerRunning);
    allowSafetyTimer = false;
    assert(windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(!behavior.isPressed() && !control.syntheticLeftDown && capturedInputs.empty());
    assert(!acceptingInput && !enabled && lastError != nullptr && !postedMessages.empty() && postedMessages.back() == refreshMessage);

    resetCheck();
    assert(interceptKey(caps, true) && holdTimerRunning && !safetyTimerRunning);
    allowSafetyTimer = false;
    assert(!interceptKey(keyA, true));
    assert(!holdTimerRunning && !behavior.isPressed() && !control.syntheticLeftDown && capturedInputs.empty());
    assert(!acceptingInput && !enabled && lastError != nullptr && !postedMessages.empty() && postedMessages.back() == refreshMessage);

    resetCheck();
    desktopHook = nullptr;
    assert(startSafetyTimer(slowSafetyInterval) && safetyTimerInterval == slowSafetyInterval);
    assert(interceptKey(caps, true) && holdTimerRunning && safetyTimerInterval == slowSafetyInterval);
    allowSafetyTimer = false;
    assert(!interceptKey(keyA, true));
    assert(!behavior.isPressed() && capturedInputs.empty() && !enabled && safetyTimerInterval == slowSafetyInterval);

    // Physical Left Control handoff still starts safetyTimer on promotion even without synthetic Control down.
    resetCheck();
    auto leftCtrl = makeKey(VK_LCONTROL, 0x1D);
    assert(!interceptKey(leftCtrl, true) && control.physicalLeftDown);
    assert(interceptKey(caps, true) && holdTimerRunning && !safetyTimerRunning);
    assert(!interceptKey(keyA, true) && behavior.isHoldingControl() && !holdTimerRunning);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval && capturedInputs.empty());
    assert(interceptKey(leftCtrl, false) && !control.physicalLeftDown && control.syntheticLeftDown);
    assert(interceptKey(caps, false) && !control.syntheticLeftDown && !safetyTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, true);

    resetCheck();
    assert(interceptKey(caps, true) && holdTimerRunning && !safetyTimerRunning);
    assert(!interceptKey(leftCtrl, true) && behavior.isHoldingControl() && control.physicalLeftDown);
    assert(!control.syntheticLeftDown && !holdTimerRunning && safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
    assert(capturedInputs.empty());
    assert(interceptKey(caps, false) && !safetyTimerRunning && capturedInputs.empty());

    // Missing desktopHook avoids fast/slow churn on Escape tap and relaxes fast -> slow after held release/cancelPress.
    resetCheck();
    desktopHook = nullptr;
    assert(startSafetyTimer(slowSafetyInterval) && safetyTimerSets == 1 && safetyTimerInterval == slowSafetyInterval);
    assert(interceptKey(caps, true) && safetyTimerInterval == slowSafetyInterval && safetyTimerSets == 1);
    fakeTicks = 1020;
    assert(interceptKey(caps, false) && safetyTimerRunning && safetyTimerInterval == slowSafetyInterval);
    assert(safetyTimerSets == 1 && safetyTimerKills == 0);

    resetCheck();
    desktopHook = nullptr;
    assert(startSafetyTimer(slowSafetyInterval));
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(safetyTimerInterval == fastSafetyInterval);
    assert(interceptKey(caps, false) && safetyTimerRunning && safetyTimerInterval == slowSafetyInterval);
    assert(safetyTimerKills == 0 && lastSafetyTolerance == slowSafetyTolerance);

    resetCheck();
    desktopHook = nullptr;
    assert(startSafetyTimer(slowSafetyInterval));
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(safetyTimerInterval == fastSafetyInterval);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVNODES_CHANGED, 0) == TRUE);
    assert(!behavior.isPressed() && !holdTimerRunning && !control.syntheticLeftDown && safetyTimerRunning);
    assert(safetyTimerInterval == slowSafetyInterval && safetyTimerKills == 0);

    // 4. Shutdown isolation (WM_QUERYENDSESSION/WM_ENDSESSION), refreshMessage round-trip, and partial SendInput failures.
    resetCheck();
    assert(windowProcedure(nullptr, WM_QUERYENDSESSION, 0, 0) == TRUE);
    assert(endingSession && !acceptingInput && !safetyTimerRunning && safetyTimerSets == 0 && safetyTimerKills == 0);

    resetCheck();
    hook = fakeKeyHook();
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(behavior.isHoldingControl() && safetyTimerRunning);
    assert(windowProcedure(nullptr, WM_QUERYENDSESSION, 0, 0) == TRUE);
    assert(endingSession && !acceptingInput && hook == nullptr && hookUninstalls == 1);
    assert(!behavior.isPressed() && !control.syntheticLeftDown && !safetyTimerRunning);
    postedMessages.clear();
    desktopSwitched(nullptr, EVENT_SYSTEM_DESKTOPSWITCH, nullptr, 0, 0, 0, 0);
    assert(postedMessages.empty());
    refresh();
    assert(!acceptingInput && hook == nullptr && workingSetTrims == 1);
    assert(windowProcedure(nullptr, WM_ENDSESSION, FALSE, 0) == 0);
    assert(!endingSession && acceptingInput && hook == fakeKeyHook() && workingSetTrims == 1);

    resetCheck();
    hook = fakeKeyHook();
    assert(windowProcedure(nullptr, refreshMessage, 0, 0) == 0);
    assert(acceptingInput && hook == fakeKeyHook() && !safetyTimerRunning);
    assert(safetyTimerSets == 0 && safetyTimerKills == 0 && workingSetTrims == 0);

    resetCheck();
    assert(interceptKey(caps, true));
    acceptedCount = 1;
    fakeTicks = 1020;
    assert(interceptKey(caps, false) && escapeReleasePending && !enabled);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
    assert(capturedInputs.size() == 1 && releaseKeys() && !escapeReleasePending);
    assert(capturedInputs.size() == 2 && capturedInputs[1].size() == 1);
    expectKey(capturedInputs[1][0], VK_ESCAPE, true);

    // Delayed release (>= 180 ms before holdTimer runs) partial failure also arms fast safetyTimer.
    resetCheck();
    assert(interceptKey(caps, true) && !safetyTimerRunning);
    acceptedCount = 1;
    fakeTicks = 1200;
    assert(interceptKey(caps, false) && control.syntheticLeftDown && !enabled);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    expectKey(capturedInputs[0][1], VK_LCONTROL, true);
    assert(releaseKeys() && !control.syntheticLeftDown);

    resetCheck();
    behavior.press(6000);
    assert(!sendAction(behavior.promote()));
    acceptedCount = 0;
    cancelPress();
    assert(!acceptingInput && !behavior.isPressed() && control.syntheticLeftDown);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
    acceptedCount = 1;
    assert(releaseKeys() && !control.syntheticLeftDown);

    // 5. Power/session no-op filtering, working-set trim lifecycle, desktopSwitched filtering, tray, and DPI reload.
    resetCheck();
    hook = fakeKeyHook();
    assert(!handlePowerBroadcast(PBT_APMPOWERSTATUSCHANGE) && !handlePowerBroadcast(PBT_APMRESUMEAUTOMATIC));
    assert(handlePowerBroadcast(PBT_APMSUSPEND) && hook == nullptr && hookUninstalls == 1 && workingSetTrims == 1);
    assert(handlePowerBroadcast(PBT_APMRESUMEAUTOMATIC) && hook == fakeKeyHook() && hookInstalls == 1
           && workingSetTrims == 1);
    assert(!handleSessionChange(WTS_SESSION_UNLOCK) && handleSessionChange(WTS_SESSION_LOCK) && hook == nullptr
           && workingSetTrims == 2);
    assert(handleSessionChange(WTS_SESSION_UNLOCK) && hook == fakeKeyHook() && workingSetTrims == 2);

    resetCheck();
    refresh();
    assert(acceptingInput && !safetyTimerRunning && workingSetTrims == 0);
    fakeInputDesktop = L"Winlogon";
    refresh();
    assert(!acceptingInput && safetyTimerRunning && safetyTimerInterval == fastSafetyInterval && workingSetTrims == 0);
    fakeInputDesktop = L"Default";
    refresh();
    assert(acceptingInput && !safetyTimerRunning && workingSetTrims == 0);
    behavior.press(1000);
    refresh();
    assert(!safetyTimerRunning && workingSetTrims == 0);
    assert(behavior.promote() == KeyAction::controlDown);
    refresh();
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval && workingSetTrims == 0);
    behavior.reset();
    enabled = false;
    refresh();
    assert(!acceptingInput && !hook && !safetyTimerRunning && workingSetTrims == 1);

    // Menu toggleCommand trims once when pausing (inside dormant refresh) and once when re-enabling (menu teardown).
    resetCheck();
    hook = fakeKeyHook();
    assert(windowProcedure(nullptr, WM_COMMAND, MAKEWPARAM(toggleCommand, 0), 0) == 0);
    assert(!enabled && !acceptingInput && hook == nullptr && !safetyTimerRunning && workingSetTrims == 1);
    assert(windowProcedure(nullptr, WM_COMMAND, MAKEWPARAM(toggleCommand, 0), 0) == 0);
    assert(enabled && acceptingInput && hook == fakeKeyHook() && !safetyTimerRunning && workingSetTrims == 2);

    postedMessages.clear();
    enabled = false;
    hook = nullptr;
    acceptingInput = false;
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

    // DPI change reloads tray icon, updates NIF_ICON, handles failures cleanly, and Explorer restart re-adds without trimming.
    resetCheck();
    HICON initialIcon = reinterpret_cast<HICON>(static_cast<std::uintptr_t>(1));
    icon = initialIcon;
    iconDpi = 96;
    assert(windowProcedure(nullptr, WM_DPICHANGED, MAKEWPARAM(96, 96), 0) == 0);
    assert(loadImageCalls == 0 && destroyIconCalls == 0 && trayCalls.empty());
    assert(windowProcedure(nullptr, WM_DPICHANGED, MAKEWPARAM(144, 144), 0) == 0);
    assert(loadImageCalls == 1 && lastIconWidth > 0 && lastIconHeight > 0);
    assert(icon != initialIcon && iconDpi == 144);
    assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_MODIFY
           && trayCalls[0].flags == NIF_ICON && trayCalls[0].icon == icon);
    assert(destroyIconCalls == 1 && destroyedIcons.size() == 1 && destroyedIcons[0] == initialIcon);

    HICON dpi144Icon = icon;
    loadImageSucceeds = false;
    assert(windowProcedure(nullptr, WM_DPICHANGED, MAKEWPARAM(192, 192), 0) == 0);
    assert(icon == dpi144Icon && iconDpi == 144 && destroyIconCalls == 1 && trayCalls.size() == 1);

    loadImageSucceeds = true;
    traySucceeds = false;
    assert(windowProcedure(nullptr, WM_DPICHANGED, MAKEWPARAM(192, 192), 0) == 0);
    assert(icon != dpi144Icon && iconDpi == 192 && lastTrayStatus == nullptr);
    assert(destroyIconCalls == 2 && destroyedIcons.back() == dpi144Icon);
    assert(safetyTimerRunning && safetyTimerInterval == slowSafetyInterval);

    resetCheck();
    hook = fakeKeyHook();
    icon = initialIcon;
    iconDpi = 96;
    taskbarCreated = WM_APP + 100;
    assert(windowProcedure(nullptr, taskbarCreated, 0, 0) == 0);
    assert(loadImageCalls == 1 && destroyIconCalls == 1 && destroyedIcons[0] == initialIcon);
    assert(trayCalls.size() == 2 && trayCalls[0].message == NIM_ADD && trayCalls[0].icon == icon
           && trayCalls[1].message == NIM_SETVERSION);
    assert(lastTrayStatus != nullptr && workingSetTrims == 0);

    // 6. Caps Lock toggle-state parity across launch, wake, unlock, desktop switch, toggleCommand, and active hook.
    resetCheck();
    acceptingInput = false;
    lastTrayStatus = nullptr;
    fakeCapsKeyState = 1;
    refresh();
    assert(!enabled && !acceptingInput && hook == nullptr && hookInstalls == 0);
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError));
    assert(!safetyTimerRunning && workingSetTrims == 1 && messageBoxCalls == 0);
    assert(!trayCalls.empty() && trayCalls[0].tip.find(L"Needs attention") != std::wstring::npos);

    // Caps Lock toggled ON while also physically held still fails immediately without installing the hook.
    resetCheck();
    acceptingInput = false;
    fakeCapsKeyState = 1;
    fakeAsyncCapsState = static_cast<SHORT>(0x8000);
    refresh();
    assert(!enabled && !acceptingInput && hook == nullptr && hookInstalls == 0);
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError) && messageBoxCalls == 0);

    // Caps Lock toggled OFF while physically held waits cleanly and installs once released.
    resetCheck();
    acceptingInput = false;
    fakeAsyncCapsState = static_cast<SHORT>(0x8000);
    refresh();
    assert(enabled && !acceptingInput && hook == nullptr && hookInstalls == 0 && lastError == nullptr);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval && messageBoxCalls == 0);
    fakeAsyncCapsState = 0;
    refresh();
    assert(enabled && acceptingInput && hook == fakeKeyHook() && hookInstalls == 1 && !safetyTimerRunning);

    // Unlock, wake (automatic & user resume), and desktop return with Caps Lock toggled ON pause safely without modal spam.
    resetCheck();
    hook = fakeKeyHook();
    assert(handleSessionChange(WTS_SESSION_LOCK) && hook == nullptr);
    fakeCapsKeyState = 1;
    assert(handleSessionChange(WTS_SESSION_UNLOCK) && !enabled && !acceptingInput && hook == nullptr && hookInstalls == 0);
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError) && messageBoxCalls == 0);

    resetCheck();
    hook = fakeKeyHook();
    assert(handlePowerBroadcast(PBT_APMSUSPEND) && hook == nullptr);
    fakeCapsKeyState = 1;
    assert(handlePowerBroadcast(PBT_APMRESUMEAUTOMATIC) && !enabled && !acceptingInput && hook == nullptr && hookInstalls == 0);
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError) && messageBoxCalls == 0);

    resetCheck();
    hook = fakeKeyHook();
    assert(handlePowerBroadcast(PBT_APMSUSPEND) && hook == nullptr);
    fakeCapsKeyState = 1;
    assert(handlePowerBroadcast(PBT_APMRESUMESUSPEND) && !enabled && !acceptingInput && hook == nullptr && hookInstalls == 0);
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError) && messageBoxCalls == 0);

    resetCheck();
    hook = fakeKeyHook();
    fakeInputDesktop = L"Winlogon";
    refresh();
    assert(!acceptingInput && hook == nullptr && safetyTimerRunning);
    fakeInputDesktop = L"Default";
    fakeCapsKeyState = 1;
    assert(windowProcedure(nullptr, refreshMessage, 0, 0) == 0);
    assert(!enabled && !acceptingInput && hook == nullptr && hookInstalls == 0 && !safetyTimerRunning);
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError) && messageBoxCalls == 0);

    // Explicit enable via toggleCommand with Caps Lock toggled ON shows warning dialog (respecting modalUiOpen), then recovers when turned off.
    resetCheck();
    enabled = false;
    acceptingInput = false;
    fakeCapsKeyState = 1;
    assert(windowProcedure(nullptr, WM_COMMAND, MAKEWPARAM(toggleCommand, 0), 0) == 0);
    assert(!enabled && !acceptingInput && hook == nullptr && hookInstalls == 0);
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError));
    assert(messageBoxCalls == 1 && lastMessageBoxText == capsLockOnError);
    modalUiOpen = true;
    assert(windowProcedure(nullptr, WM_COMMAND, MAKEWPARAM(toggleCommand, 0), 0) == 0);
    assert(!enabled && hook == nullptr && messageBoxCalls == 1);
    modalUiOpen = false;
    fakeCapsKeyState = 0;
    assert(windowProcedure(nullptr, WM_COMMAND, MAKEWPARAM(toggleCommand, 0), 0) == 0);
    assert(enabled && acceptingInput && hook == fakeKeyHook() && lastError == nullptr && messageBoxCalls == 1);

    // Active hook seeing Caps Lock toggled ON externally (e.g., elevated app) passes key through and pauses safely.
    resetCheck();
    hook = fakeKeyHook();
    fakeCapsKeyState = 1;
    assert(!interceptKey(caps, true));
    assert(!enabled && !acceptingInput && !capsDown && !behavior.isPressed());
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError));
    assert(!postedMessages.empty() && postedMessages.back() == refreshMessage);
    assert(!interceptKey(caps, false));

    // Orphan Caps Lock key-up when not pressed passes through instead of being swallowed.
    resetCheck();
    assert(!interceptKey(caps, false) && capturedInputs.empty());

    // 7. SendInput returning 0 (total UIPI block) vs 1 (partial) and >16-bit scanCode narrowing safety.
    resetCheck();
    assert(interceptKey(caps, true));
    acceptedCount = 0;
    fakeTicks = 1020;
    assert(interceptKey(caps, false) && !escapeReleasePending && !enabled && !acceptingInput && !safetyTimerRunning);

    resetCheck();
    assert(interceptKey(caps, true));
    acceptedCount = 0;
    fakeTicks = 1200;
    assert(interceptKey(caps, false) && !control.syntheticLeftDown && !enabled && !acceptingInput && !safetyTimerRunning);

    resetCheck();
    assert(interceptKey(caps, true));
    acceptedCount = 0;
    assert(windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(!control.syntheticLeftDown && !enabled && !acceptingInput);
    assert(windowProcedure(nullptr, refreshMessage, 0, 0) == 0);
    assert(!behavior.isPressed() && !control.syntheticLeftDown && !safetyTimerRunning);

    resetCheck();
    assert(interceptKey(caps, true));
    acceptedCount = 0;
    assert(!interceptKey(keyA, true) && !control.syntheticLeftDown && !enabled && !acceptingInput);

    resetCheck();
    assert(interceptKey(caps, true));
    acceptedCount = 1;
    assert(!interceptKey(keyA, true) && control.syntheticLeftDown && !enabled && !acceptingInput);
    acceptedCount = std::numeric_limits<UINT>::max();
    assert(releaseKeys() && !control.syntheticLeftDown);

    resetCheck();
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    acceptedCount = 0;
    assert(interceptKey(caps, false) && control.syntheticLeftDown && !enabled && safetyTimerRunning);
    assert(safetyTimerInterval == fastSafetyInterval);

    // 32-bit scanCode whose low 16 bits are <= 0xFF must not narrow and must fall back to wVk replay.
    resetCheck();
    assert(interceptKey(caps, true));
    auto highBitScan = makeKey('A', 0x1001E);
    assert(interceptKey(highBitScan, true) && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][1], 'A', false);

    // 8. WM_DEVICECHANGE recovery, WM_CLOSE / WM_ENDSESSION, refresh failures, and Right Control / AltGr.
    resetCheck();
    assert(!interceptKey(leftCtrl, true) && control.physicalLeftDown);
    assert(interceptKey(caps, true) && capsDown && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    fakeAsyncLeftControlState = 0;
    fakeAsyncCapsState = 0;
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE, 0) == TRUE);
    assert(!behavior.isPressed() && !capsDown && !control.physicalLeftDown && !control.syntheticLeftDown);
    // Next Caps Lock press after keyboard removal works immediately and presses synthetic Control.
    assert(interceptKey(caps, true) && capsDown && behavior.isPending());
    assert(windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0 && control.syntheticLeftDown);

    // WM_DEVICECHANGE preserves physicalLeftDown when another keyboard still holds Left Control, and releases synthetic Control first.
    resetCheck();
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0 && control.syntheticLeftDown);
    fakeAsyncLeftControlState = static_cast<SHORT>(0x8000);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVNODES_CHANGED, 0) == TRUE);
    assert(!control.syntheticLeftDown && control.physicalLeftDown && capturedInputs.size() == 2);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true);

    // Failed release on WM_DEVICECHANGE does not clobber physicalLeftDown.
    resetCheck();
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0 && control.syntheticLeftDown);
    acceptedCount = 0;
    fakeAsyncLeftControlState = static_cast<SHORT>(0x8000);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVNODES_CHANGED, 0) == TRUE);
    assert(control.syntheticLeftDown && !control.physicalLeftDown);

    // WM_CLOSE destroys cleanly when keys release; blocks with accurate error and single SendInput when release fails.
    resetCheck();
    hook = fakeKeyHook();
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(windowProcedure(nullptr, WM_CLOSE, 0, 0) == 0);
    assert(hook == nullptr && hookUninstalls == 1 && !control.syntheticLeftDown);
    assert(destroyWindowCalls == 1 && messageBoxCalls == 0);

    resetCheck();
    hook = fakeKeyHook();
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    capturedInputs.clear();
    acceptedCount = 0;
    assert(windowProcedure(nullptr, WM_CLOSE, 0, 0) == 0);
    assert(hook == nullptr && hookUninstalls == 1 && destroyWindowCalls == 0);
    assert(capturedInputs.size() == 1 && control.syntheticLeftDown && !enabled && safetyTimerRunning);
    assert(messageBoxCalls == 1 && lastMessageBoxText.find(L"Control could not be released") != std::wstring::npos);
    modalUiOpen = true;
    assert(windowProcedure(nullptr, WM_CLOSE, 0, 0) == 0 && destroyWindowCalls == 0 && messageBoxCalls == 1);

    resetCheck();
    hook = fakeKeyHook();
    escapeReleasePending = true;
    acceptedCount = 0;
    assert(windowProcedure(nullptr, WM_CLOSE, 0, 0) == 0);
    assert(hook == nullptr && destroyWindowCalls == 0 && escapeReleasePending && !enabled && safetyTimerRunning);
    assert(messageBoxCalls == 1 && lastMessageBoxText.find(L"Escape could not be released") != std::wstring::npos);

    // WM_ENDSESSION(TRUE) marks endingSession and destroys window; endingSession suppresses tray-retry timer.
    resetCheck();
    endingSession = true;
    lastTrayStatus = nullptr;
    assert(safetyTimerIntervalNeeded() == 0);
    endingSession = false;
    assert(windowProcedure(nullptr, WM_ENDSESSION, TRUE, 0) == 0);
    assert(endingSession && destroyWindowCalls == 1);

    // Hook install failure and safety timer failure during refresh fail safely and notify on toggleCommand.
    resetCheck();
    enabled = false;
    acceptingInput = false;
    hookInstallSucceeds = false;
    assert(windowProcedure(nullptr, WM_COMMAND, MAKEWPARAM(toggleCommand, 0), 0) == 0);
    assert(!enabled && !acceptingInput && hook == nullptr && lastError != nullptr && messageBoxCalls == 1);

    resetCheck();
    enabled = false;
    acceptingInput = false;
    desktopHook = nullptr;
    allowSafetyTimer = false;
    assert(windowProcedure(nullptr, WM_COMMAND, MAKEWPARAM(toggleCommand, 0), 0) == 0);
    assert(!enabled && !acceptingInput && hook == nullptr && hookUninstalls == 1);
    assert(lastError != nullptr && messageBoxCalls == 1);

    // errorCommand displays lastError and respects modalUiOpen.
    resetCheck();
    lastError = capsLockOnError;
    assert(windowProcedure(nullptr, WM_COMMAND, MAKEWPARAM(errorCommand, 0), 0) == 0);
    assert(messageBoxCalls == 1 && lastMessageBoxText == capsLockOnError);
    modalUiOpen = true;
    assert(windowProcedure(nullptr, WM_COMMAND, MAKEWPARAM(errorCommand, 0), 0) == 0 && messageBoxCalls == 1);

    // Right Control passes through independently and chords cleanly with pending Caps Lock.
    resetCheck();
    auto rightCtrl = makeKey(VK_RCONTROL, 0x1D, LLKHF_EXTENDED);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&rightCtrl)) == 0);
    assert(!control.physicalLeftDown && nextHookCalls == 1);
    assert(interceptKey(caps, true) && interceptKey(rightCtrl, true));
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    assert(capturedInputs[0][1].ki.wScan == 0x1D
           && capturedInputs[0][1].ki.dwFlags == (KEYEVENTF_SCANCODE | KEYEVENTF_EXTENDEDKEY));
    assert(interceptKey(caps, false) && capturedInputs.size() == 2);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true);

    // AltGr (synthetic VK_LCONTROL scanCode 0x21D + VK_RMENU) overlapping Caps Lock hold releases Control cleanly.
    resetCheck();
    auto altGrCtrl = makeKey(VK_LCONTROL, 0x21D);
    auto altGrMenu = makeKey(VK_RMENU, 0x38, LLKHF_EXTENDED);
    assert(!interceptKey(altGrCtrl, true) && control.physicalLeftDown);
    assert(!interceptKey(altGrMenu, true));
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(behavior.isHoldingControl() && !control.syntheticLeftDown && capturedInputs.empty());
    assert(interceptKey(altGrCtrl, false) && !control.physicalLeftDown && control.syntheticLeftDown);
    assert(!interceptKey(altGrMenu, false));
    assert(interceptKey(caps, false) && !control.syntheticLeftDown && capturedInputs.size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, true);

    std::puts("Windows remapper checks passed");
}
