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

bool allowHoldTimer = true;
bool allowSafetyTimer = true;
bool holdTimerRunning = false;
int holdTimerSetCount = 0;
int holdTimerKillCount = 0;
int safetyTimerSetCount = 0;
int safetyTimerKillCount = 0;

std::vector<UINT> postedMessages;
ULONGLONG fakeTicks = 1000;
int tickCountCalls = 0;

int openDesktopCalls = 0;
int closeDesktopCalls = 0;
int threadDesktopQueryCount = 0;
bool openDesktopSucceeds = true;
bool inputDesktopQuerySucceeds = true;
bool threadDesktopQuerySucceeds = true;
std::wstring fakeInputDesktopName = L"Default";
std::wstring fakeThreadDesktopName = L"Default";
bool hasOverrideInputDesktopBytes = false;
DWORD overrideInputDesktopBytes = 0;

struct TrayCall {
    DWORD message;
    UINT flags;
    UINT version;
    std::wstring tip;
};
std::vector<TrayCall> trayCalls;
bool trayNotifySucceeds = true;

int hookInstallCount = 0;
int hookUninstallCount = 0;
bool hookInstallSucceeds = true;
SHORT fakeCapsState = 0;
SHORT fakeLeftControlState = 0;

int nextHookCalls = 0;
HHOOK lastNextHookHandle = reinterpret_cast<HHOOK>(&behavior);

HDESK fakeInputDesktopHandle() { return reinterpret_cast<HDESK>(&fakeInputDesktopName); }
HDESK fakeThreadDesktopHandle() { return reinterpret_cast<HDESK>(&fakeThreadDesktopName); }
HWINEVENTHOOK fakeDesktopHookHandle() { return reinterpret_cast<HWINEVENTHOOK>(&behavior); }
HHOOK fakeKeyboardHookHandle() { return reinterpret_cast<HHOOK>(&control); }

UINT WINAPI captureInput(UINT count, LPINPUT inputs, int size) {
    assert(size == static_cast<int>(sizeof(INPUT)));
    capturedInputs.emplace_back(inputs, inputs + count);
    return count < acceptedCount ? count : acceptedCount;
}

UINT_PTR WINAPI mockSetTimer(HWND, UINT_PTR id, UINT, TIMERPROC) {
    if (id == holdTimer) {
        if (!allowHoldTimer) return 0;
        holdTimerRunning = true;
        ++holdTimerSetCount;
        return id;
    }
    if (id == safetyTimer) {
        if (!allowSafetyTimer) return 0;
        ++safetyTimerSetCount;
        return id;
    }
    return id;
}

BOOL WINAPI mockKillTimer(HWND, UINT_PTR id) {
    if (id == holdTimer) {
        holdTimerRunning = false;
        ++holdTimerKillCount;
    } else if (id == safetyTimer) {
        ++safetyTimerKillCount;
    }
    return TRUE;
}

BOOL WINAPI mockPostMessage(HWND, UINT message, WPARAM, LPARAM) {
    postedMessages.push_back(message);
    return TRUE;
}

ULONGLONG WINAPI mockTickCount() {
    ++tickCountCalls;
    return fakeTicks;
}

HDESK WINAPI mockOpenInputDesktop(DWORD, BOOL, ACCESS_MASK) {
    ++openDesktopCalls;
    return openDesktopSucceeds ? fakeInputDesktopHandle() : nullptr;
}

HDESK WINAPI mockGetThreadDesktop(DWORD) { return fakeThreadDesktopHandle(); }

BOOL WINAPI mockGetUserObjectInformation(HANDLE obj, int index, PVOID info, DWORD length, LPDWORD needed) {
    assert(index == UOI_NAME);
    const bool isThread = obj == fakeThreadDesktopHandle();
    if (isThread) ++threadDesktopQueryCount;
    const bool ok = isThread ? threadDesktopQuerySucceeds : inputDesktopQuerySucceeds;
    if (!ok) return FALSE;
    const std::wstring& name = isThread ? fakeThreadDesktopName : fakeInputDesktopName;
    const DWORD actualBytes = static_cast<DWORD>((name.size() + 1) * sizeof(wchar_t));
    if (!isThread && hasOverrideInputDesktopBytes) {
        if (needed) *needed = overrideInputDesktopBytes;
        if (info && actualBytes <= length) std::memcpy(info, name.c_str(), actualBytes);
        return TRUE;
    }
    if (needed) *needed = actualBytes;
    if (actualBytes > length) return FALSE;
    if (info) std::memcpy(info, name.c_str(), actualBytes);
    return TRUE;
}

BOOL WINAPI mockCloseDesktop(HDESK desktop) {
    assert(desktop == fakeInputDesktopHandle());
    ++closeDesktopCalls;
    return TRUE;
}

BOOL WINAPI mockShellNotifyIcon(DWORD message, PNOTIFYICONDATAW data) {
    trayCalls.push_back(TrayCall{message, data->uFlags, data->uVersion, data->szTip});
    return trayNotifySucceeds ? TRUE : FALSE;
}

HHOOK WINAPI mockSetWindowsHookEx(int, HOOKPROC, HINSTANCE, DWORD) {
    ++hookInstallCount;
    return hookInstallSucceeds ? fakeKeyboardHookHandle() : nullptr;
}

BOOL WINAPI mockUnhookWindowsHookEx(HHOOK handle) {
    assert(handle == fakeKeyboardHookHandle());
    ++hookUninstallCount;
    return TRUE;
}

SHORT WINAPI mockGetAsyncKeyState(int key) {
    if (key == VK_CAPITAL) return fakeCapsState;
    if (key == VK_LCONTROL) return fakeLeftControlState;
    return 0;
}

LRESULT WINAPI mockCallNextHookEx(HHOOK handle, int, WPARAM, LPARAM) {
    ++nextHookCalls;
    lastNextHookHandle = handle;
    return 0;
}

void installMocks() {
    sendInput = captureInput;
    setTimer = mockSetTimer;
    killTimer = mockKillTimer;
    postMessage = mockPostMessage;
    tickCount = mockTickCount;
    openInputDesktop = mockOpenInputDesktop;
    getThreadDesktop = mockGetThreadDesktop;
    getUserObjectInformation = mockGetUserObjectInformation;
    closeDesktop = mockCloseDesktop;
    shellNotifyIcon = mockShellNotifyIcon;
    setWindowsHookEx = mockSetWindowsHookEx;
    unhookWindowsHookEx = mockUnhookWindowsHookEx;
    getAsyncKeyState = mockGetAsyncKeyState;
    callNextHookEx = mockCallNextHookEx;
}

void resetRemapperCheck() {
    behavior = KeyBehavior{};
    control = ControlState{};
    acceptingInput = true;
    enabled = true;
    sessionActive = true;
    sleeping = false;
    capsDown = false;
    escapeReleasePending = false;
    safetyTimerRunning = false;
    lastError = nullptr;
    lastTrayStatus = L"Active";
    desktopHook = fakeDesktopHookHandle();
    hook = nullptr;
    threadDesktopNameBytes = 0;

    capturedInputs.clear();
    acceptedCount = std::numeric_limits<UINT>::max();

    allowHoldTimer = true;
    allowSafetyTimer = true;
    holdTimerRunning = false;
    holdTimerSetCount = 0;
    holdTimerKillCount = 0;
    safetyTimerSetCount = 0;
    safetyTimerKillCount = 0;

    postedMessages.clear();
    fakeTicks = 1000;
    tickCountCalls = 0;

    openDesktopCalls = 0;
    closeDesktopCalls = 0;
    threadDesktopQueryCount = 0;
    openDesktopSucceeds = true;
    inputDesktopQuerySucceeds = true;
    threadDesktopQuerySucceeds = true;
    fakeInputDesktopName = L"Default";
    fakeThreadDesktopName = L"Default";
    hasOverrideInputDesktopBytes = false;
    overrideInputDesktopBytes = 0;

    trayCalls.clear();
    trayNotifySucceeds = true;

    hookInstallCount = 0;
    hookUninstallCount = 0;
    hookInstallSucceeds = true;
    fakeCapsState = 0;
    fakeLeftControlState = 0;

    nextHookCalls = 0;
    lastNextHookHandle = fakeKeyboardHookHandle();
}

void expectKey(const INPUT& input, WORD key, bool up) {
    assert(input.type == INPUT_KEYBOARD);
    assert(input.ki.wVk == key && input.ki.wScan == 0);
    assert(input.ki.dwFlags == static_cast<DWORD>(up ? KEYEVENTF_KEYUP : 0));
    assert(input.ki.dwExtraInfo == marker);
}

KBDLLHOOKSTRUCT makeKey(DWORD vk, DWORD scan = 0, DWORD flags = 0, ULONG_PTR extra = 0) {
    KBDLLHOOKSTRUCT key{};
    key.vkCode = vk;
    key.scanCode = scan;
    key.flags = flags;
    key.dwExtraInfo = extra;
    return key;
}

void checkSafetyTimer() {
    resetRemapperCheck();
    desktopHook = nullptr;
    assert(needsSafetyTimer()); // Registration failed, so poll the desktop.
    desktopHook = fakeDesktopHookHandle();
    assert(!needsSafetyTimer());
    behavior.press(1000);
    assert(needsSafetyTimer());
    behavior.promote();
    assert(needsSafetyTimer());
    behavior.release(1300);
    assert(!needsSafetyTimer());

    acceptingInput = false;
    assert(needsSafetyTimer()); // Waiting for the input desktop or for Caps Lock to come up.
    sessionActive = false;
    assert(!needsSafetyTimer());
    sessionActive = true;
    sleeping = true;
    assert(!needsSafetyTimer());
    sleeping = false;
    enabled = false;
    assert(!needsSafetyTimer());

    // Outstanding releases and failed tray registration still need retries while paused.
    control.syntheticLeftDown = true;
    assert(needsSafetyTimer());
    control.released();
    escapeReleasePending = true;
    assert(needsSafetyTimer());
    escapeReleasePending = false;
    lastTrayStatus = nullptr;
    assert(needsSafetyTimer());
    desktopHook = nullptr;
}

void checkInputDesktopCachingAndEdges() {
    resetRemapperCheck();
    // Cold call queries both desktops and caches the thread desktop name and length.
    assert(inputDesktopIsActive());
    assert(openDesktopCalls == 1 && closeDesktopCalls == 1 && threadDesktopQueryCount == 1);
    assert(threadDesktopNameBytes == static_cast<DWORD>(sizeof(L"Default")));

    // Second call reuses cached thread desktop without re-querying GetThreadDesktop.
    assert(inputDesktopIsActive());
    assert(openDesktopCalls == 2 && closeDesktopCalls == 2 && threadDesktopQueryCount == 1);

    // Different length desktop name fails quickly without leaks.
    fakeInputDesktopName = L"Winlogon";
    assert(!inputDesktopIsActive());
    assert(openDesktopCalls == 3 && closeDesktopCalls == 3 && threadDesktopQueryCount == 1);

    // Same length, different characters fails comparison.
    fakeInputDesktopName = L"Defaul2";
    assert(!inputDesktopIsActive());
    assert(openDesktopCalls == 4 && closeDesktopCalls == 4);

    // OpenInputDesktop failure (e.g. secure desktop) does not call CloseDesktop.
    openDesktopSucceeds = false;
    assert(!inputDesktopIsActive());
    assert(openDesktopCalls == 5 && closeDesktopCalls == 4);
    openDesktopSucceeds = true;

    // Input name query failure closes handle and returns false.
    inputDesktopQuerySucceeds = false;
    assert(!inputDesktopIsActive());
    assert(openDesktopCalls == 6 && closeDesktopCalls == 5);
    inputDesktopQuerySucceeds = true;

    // Zero or out-of-bounds byte counts reported by OS are rejected safely.
    fakeInputDesktopName = L"Default";
    hasOverrideInputDesktopBytes = true;
    overrideInputDesktopBytes = 0;
    assert(!inputDesktopIsActive());
    assert(openDesktopCalls == 7 && closeDesktopCalls == 6);
    overrideInputDesktopBytes = static_cast<DWORD>(sizeof(threadDesktopName) + sizeof(wchar_t));
    assert(!inputDesktopIsActive());
    assert(openDesktopCalls == 8 && closeDesktopCalls == 7);
    hasOverrideInputDesktopBytes = false;
    overrideInputDesktopBytes = 0;

    // Failed thread desktop query does not poison the cache and recovers later.
    resetRemapperCheck();
    threadDesktopQuerySucceeds = false;
    assert(!inputDesktopIsActive());
    assert(threadDesktopNameBytes == 0 && openDesktopCalls == 1 && closeDesktopCalls == 1);
    threadDesktopQuerySucceeds = true;
    assert(inputDesktopIsActive());
    assert(threadDesktopNameBytes == static_cast<DWORD>(sizeof(L"Default")) && threadDesktopQueryCount == 2);
}

void checkFastPathAndHookSemantics() {
    resetRemapperCheck();
    // Ordinary idle keystrokes bypass desktop checks, SendInput, and timers,
    // and pass nullptr as the ignored HHOOK parameter to CallNextHookEx.
    const DWORD ordinaryKeys[] = {'A', VK_SPACE, VK_LSHIFT, VK_RCONTROL, VK_MENU, VK_RETURN};
    for (DWORD vk : ordinaryKeys) {
        auto key = makeKey(vk, 0x1E);
        assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&key)) == 0);
        assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&key)) == 0);
        assert(lastNextHookHandle == nullptr);
    }
    assert(nextHookCalls == 12);
    assert(openDesktopCalls == 0 && capturedInputs.empty());
    assert(holdTimerSetCount == 0 && safetyTimerSetCount == 0 && postedMessages.empty());

    // Non-HC_ACTION hook codes pass straight through without reading LPARAM.
    assert(keyboardHook(-1, WM_KEYDOWN, 0) == 0);
    assert(nextHookCalls == 13 && lastNextHookHandle == nullptr && openDesktopCalls == 0);

    // Injected and marker-tagged Caps/Control events are ignored.
    auto injectedCaps = makeKey(VK_CAPITAL, 0x3A, LLKHF_INJECTED);
    assert(!interceptKey(injectedCaps, true));
    auto markedCaps = makeKey(VK_CAPITAL, 0x3A, 0, marker);
    assert(!interceptKey(markedCaps, true));
    assert(!behavior.isPressed() && openDesktopCalls == 0 && safetyTimerSetCount == 0);

    // Non-extended VK_CONTROL tracks physicalLeftDown; extended VK_CONTROL does not.
    auto rightCtrlAlias = makeKey(VK_CONTROL, 0x1D, LLKHF_EXTENDED);
    assert(!interceptKey(rightCtrlAlias, true));
    assert(!control.physicalLeftDown);
    auto leftCtrlAlias = makeKey(VK_CONTROL, 0x1D, 0);
    assert(!interceptKey(leftCtrlAlias, true));
    assert(control.physicalLeftDown);
    assert(!interceptKey(leftCtrlAlias, false));
    assert(!control.physicalLeftDown);
    assert(openDesktopCalls == 0);

    // While paused (!acceptingInput), physical Control is still tracked without desktop checks.
    acceptingInput = false;
    auto leftCtrl = makeKey(VK_LCONTROL, 0x1D);
    assert(!interceptKey(leftCtrl, true));
    assert(control.physicalLeftDown && openDesktopCalls == 0);
    assert(!interceptKey(leftCtrl, false));
    assert(!control.physicalLeftDown && openDesktopCalls == 0);
    acceptingInput = true;
}

void checkTimerLifecycleOnCapsRelease() {
    // 1. Caps tap starts safetyTimer and stops it immediately on release.
    resetRemapperCheck();
    auto caps = makeKey(VK_CAPITAL, 0x3A);
    fakeTicks = 2000;
    assert(interceptKey(caps, true));
    assert(behavior.isPending() && safetyTimerRunning && holdTimerRunning);
    assert(safetyTimerSetCount == 1 && safetyTimerKillCount == 0);
    assert(holdTimerSetCount == 1 && holdTimerKillCount == 0);

    fakeTicks = 2050;
    assert(interceptKey(caps, false));
    assert(!behavior.isPressed() && !capsDown);
    assert(!safetyTimerRunning && !holdTimerRunning);
    assert(safetyTimerKillCount == 1 && holdTimerKillCount == 1);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_ESCAPE, false);
    expectKey(capturedInputs[0][1], VK_ESCAPE, true);

    // 2. Fast chord promotes Control, stops holdTimer, skips GetTickCount64 on release, and stops safetyTimer.
    resetRemapperCheck();
    fakeTicks = 3000;
    assert(interceptKey(caps, true));
    assert(tickCountCalls == 1);
    auto keyC = makeKey('C', 0x2E);
    assert(interceptKey(keyC, true));
    assert(behavior.isHoldingControl() && !holdTimerRunning && safetyTimerRunning);
    assert(holdTimerKillCount == 1 && safetyTimerKillCount == 0);
    fakeTicks = 3060;
    assert(interceptKey(caps, false));
    assert(tickCountCalls == 1); // No GetTickCount64 call needed when releasing an already-promoted hold.
    assert(!behavior.isPressed() && !safetyTimerRunning && safetyTimerKillCount == 1);
    assert(capturedInputs.size() == 2 && capturedInputs[1].size() == 1);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true);
    // Orphan Caps key-up while idle also skips GetTickCount64.
    assert(interceptKey(caps, false));
    assert(tickCountCalls == 1);

    // 3. Partial Escape send on Caps release keeps safetyTimer active for cleanup retries.
    resetRemapperCheck();
    assert(interceptKey(caps, true));
    acceptedCount = 1;
    fakeTicks = 1020;
    assert(interceptKey(caps, false));
    assert(escapeReleasePending && !acceptingInput && !enabled);
    assert(safetyTimerRunning && safetyTimerKillCount == 0);

    // 4. Missing desktopHook keeps safetyTimer running even after a clean Caps tap.
    resetRemapperCheck();
    desktopHook = nullptr;
    assert(interceptKey(caps, true));
    fakeTicks = 1020;
    assert(interceptKey(caps, false));
    assert(!behavior.isPressed() && safetyTimerRunning && safetyTimerKillCount == 0);

    // 5. Device change cancelPress stops safetyTimer when idle and cleanup succeeds.
    resetRemapperCheck();
    assert(interceptKey(caps, true));
    assert(safetyTimerRunning && holdTimerRunning);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVNODES_CHANGED, 0) == TRUE);
    assert(!behavior.isPressed() && !holdTimerRunning && !safetyTimerRunning);
    assert(holdTimerKillCount == 1 && safetyTimerKillCount == 1);

    // 6. Physical Left Control pressed while Caps is pending promotes Caps without synthetic Control.
    resetRemapperCheck();
    assert(interceptKey(caps, true));
    assert(behavior.isPending());
    auto leftCtrl = makeKey(VK_LCONTROL, 0x1D);
    assert(!interceptKey(leftCtrl, true));
    assert(control.physicalLeftDown && behavior.isHoldingControl() && !holdTimerRunning);
    assert(capturedInputs.empty() && !control.syntheticLeftDown);
    fakeTicks = 1020;
    assert(interceptKey(caps, false));
    assert(capturedInputs.empty() && control.physicalLeftDown && !safetyTimerRunning);

    // 7. Hold timer firing after a desktop switch cancels press, closes gate, keeps safetyTimer, posts refresh.
    resetRemapperCheck();
    assert(interceptKey(caps, true));
    fakeInputDesktopName = L"Winlogon";
    assert(windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(!acceptingInput && !behavior.isPressed() && !holdTimerRunning);
    assert(safetyTimerRunning && safetyTimerKillCount == 0);
    assert(!postedMessages.empty() && postedMessages.back() == refreshMessage);
}

void checkPowerAndSessionNoOpFiltering() {
    // Power broadcast filtering: unrelated events and duplicate states must not call refresh().
    resetRemapperCheck();
    hook = fakeKeyboardHookHandle();
    assert(!handlePowerBroadcast(PBT_APMPOWERSTATUSCHANGE));
    assert(!handlePowerBroadcast(0x9999));
    assert(openDesktopCalls == 0 && hookUninstallCount == 0 && hookInstallCount == 0);

    // Already awake: resume events are no-ops.
    assert(!handlePowerBroadcast(PBT_APMRESUMEAUTOMATIC));
    assert(!handlePowerBroadcast(PBT_APMRESUMESUSPEND));
    assert(openDesktopCalls == 0);

    // Suspend transitions sleeping -> true and calls refresh() (unhooking).
    assert(handlePowerBroadcast(PBT_APMSUSPEND));
    assert(sleeping && !acceptingInput && hook == nullptr && hookUninstallCount == 1);

    // Duplicate suspend is a no-op.
    const int openAfterSuspend = openDesktopCalls;
    assert(!handlePowerBroadcast(PBT_APMSUSPEND));
    assert(openDesktopCalls == openAfterSuspend);

    // Resume transitions sleeping -> false and calls refresh() (reinstalling hook).
    assert(handlePowerBroadcast(PBT_APMRESUMEAUTOMATIC));
    assert(!sleeping && acceptingInput && hook == fakeKeyboardHookHandle() && hookInstallCount == 1);

    // Follow-up PBT_APMRESUMESUSPEND while already awake is a no-op.
    const int openAfterResume = openDesktopCalls;
    assert(!handlePowerBroadcast(PBT_APMRESUMESUSPEND));
    assert(openDesktopCalls == openAfterResume);

    // Session change filtering: unrelated and duplicate notifications must not call refresh().
    resetRemapperCheck();
    hook = fakeKeyboardHookHandle();
    assert(!handleSessionChange(WTS_SESSION_REMOTE_CONTROL));
    assert(!handleSessionChange(WTS_SESSION_UNLOCK));
    assert(!handleSessionChange(WTS_CONSOLE_CONNECT));
    assert(openDesktopCalls == 0 && hookUninstallCount == 0);

    assert(handleSessionChange(WTS_SESSION_LOCK));
    assert(!sessionActive && !acceptingInput && hook == nullptr && hookUninstallCount == 1);

    // Duplicate inactive event (e.g. disconnect after lock) is a no-op.
    const int openAfterLock = openDesktopCalls;
    assert(!handleSessionChange(WTS_CONSOLE_DISCONNECT));
    assert(openDesktopCalls == openAfterLock);

    // Unlock transitions back to active and reinstalls hook.
    assert(handleSessionChange(WTS_SESSION_UNLOCK));
    assert(sessionActive && acceptingInput && hook == fakeKeyboardHookHandle() && hookInstallCount == 1);

    // Duplicate active event after unlock is a no-op.
    const int openAfterUnlock = openDesktopCalls;
    assert(!handleSessionChange(WTS_SESSION_LOGON));
    assert(openDesktopCalls == openAfterUnlock);
}

void checkTrayFormattingAndUpdates() {
    resetRemapperCheck();
    wchar_t truncated[8]{};
    formatTrayTip(truncated, L"Active");
    assert(std::wstring(truncated) == L"NoCaps ");

    lastTrayStatus = nullptr;
    updateTray();
    assert(trayCalls.size() == 2);
    assert(trayCalls[0].message == NIM_ADD);
    assert(trayCalls[0].flags == (NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP));
    assert(trayCalls[0].tip == std::wstring(appTitle) + L" - Active");
    assert(trayCalls[1].message == NIM_SETVERSION && trayCalls[1].version == NOTIFYICON_VERSION_4);
    assert(lastTrayStatus != nullptr);

    // Unchanged status skips Shell_NotifyIconW completely.
    updateTray();
    assert(trayCalls.size() == 2);

    // Changing status sends lean NIM_MODIFY with tooltip flags only.
    enabled = false;
    updateTray();
    assert(trayCalls.size() == 3);
    assert(trayCalls[2].message == NIM_MODIFY);
    assert(trayCalls[2].flags == (NIF_TIP | NIF_SHOWTIP));
    assert(trayCalls[2].tip == std::wstring(appTitle) + L" - Paused");

    // Failed NIM_MODIFY clears lastTrayStatus so the next update retries NIM_ADD.
    trayNotifySucceeds = false;
    lastError = L"Failure";
    updateTray();
    assert(lastTrayStatus == nullptr);
    trayNotifySucceeds = true;
    updateTray();
    assert(trayCalls.size() == 6);
    assert(trayCalls[4].message == NIM_ADD);
    assert(trayCalls[4].tip == std::wstring(appTitle) + L" - Needs attention");
    assert(trayCalls[5].message == NIM_SETVERSION);
}
} // namespace

int main() {
    installMocks();
    checkSafetyTimer();
    checkInputDesktopCachingAndEdges();
    checkFastPathAndHookSemantics();
    checkTimerLifecycleOnCapsRelease();
    checkPowerAndSessionNoOpFiltering();
    checkTrayFormattingAndUpdates();

    resetRemapperCheck();
    KBDLLHOOKSTRUCT chord{};
    chord.vkCode = VK_RIGHT;
    chord.scanCode = 0x4D;
    chord.flags = LLKHF_EXTENDED;
    behavior.press(1000);
    assert(sendAction(behavior.promote(), &chord));
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    const auto& replay = capturedInputs[0][1];
    assert(replay.type == INPUT_KEYBOARD && replay.ki.wVk == 0);
    assert(replay.ki.wScan == chord.scanCode);
    assert(replay.ki.dwFlags == (KEYEVENTF_SCANCODE | KEYEVENTF_EXTENDEDKEY));
    assert(replay.ki.dwExtraInfo == marker);
    assert(control.syntheticLeftDown && acceptingInput && enabled);
    assert(!sendAction(behavior.release(1001)));
    assert(capturedInputs.size() == 2 && capturedInputs[1].size() == 1);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true);
    assert(!control.syntheticLeftDown);

    const struct { WORD key; DWORD scan; } virtualKeyCases[] = {{VK_MEDIA_PLAY_PAUSE, 0}, {VK_PAUSE, 0x45}};
    chord.flags = 0;
    for (const auto& fallback : virtualKeyCases) {
        resetRemapperCheck();
        chord.vkCode = fallback.key;
        chord.scanCode = fallback.scan;
        assert(sendAction(KeyAction::controlDown, &chord));
        assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
        expectKey(capturedInputs[0][1], fallback.key, false);
    }

    const struct { std::uint64_t hold; WORD key; } tapCases[] = {{1, VK_ESCAPE}, {KeyBehavior::holdDelay, VK_LCONTROL}};
    for (const auto& tap : tapCases) {
        resetRemapperCheck();
        behavior.press(2000);
        assert(!sendAction(behavior.release(2000 + tap.hold)));
        assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
        expectKey(capturedInputs[0][0], tap.key, false);
        expectKey(capturedInputs[0][1], tap.key, true);
        assert(!escapeReleasePending && !control.syntheticLeftDown);
    }

    // Existing physical Control needs neither a synthetic press nor chord replay.
    resetRemapperCheck();
    assert(!control.physicalEvent(true, false));
    behavior.press(3000);
    assert(!sendAction(behavior.promote(), &chord));
    assert(capturedInputs.empty() && !control.syntheticLeftDown);
    assert(!sendAction(behavior.release(3001)));
    assert(capturedInputs.empty() && control.physicalLeftDown);

    // Suppressing physical key-up transfers the eventual release to NoCaps.
    behavior.press(4000);
    assert(!sendAction(behavior.promote(), &chord));
    assert(control.physicalEvent(false, behavior.isHoldingControl()));
    assert(control.syntheticLeftDown && control.needsRelease());
    assert(!sendAction(behavior.release(4001)));
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, true);
    assert(!control.syntheticLeftDown);

    resetRemapperCheck();
    assert(!sendAction(KeyAction::controlDown));
    assert(!control.physicalEvent(true, true));
    capturedInputs.clear();
    assert(releaseKeys());
    assert(capturedInputs.empty() && control.physicalLeftDown && !control.syntheticLeftDown);

    // A partial chord injection pauses input and retains Control for cleanup.
    resetRemapperCheck();
    acceptedCount = 1;
    assert(!sendAction(KeyAction::controlDown, &chord));
    assert(!acceptingInput && !enabled && lastError);
    assert(control.syntheticLeftDown);
    acceptedCount = 0;
    assert(!releaseKeys() && control.syntheticLeftDown);
    acceptedCount = 1;
    assert(releaseKeys() && !control.syntheticLeftDown);
    expectKey(capturedInputs.back()[0], VK_LCONTROL, true);

    // A failed Control-up remains pending even after the behavior has reset.
    resetRemapperCheck();
    behavior.press(5000);
    assert(!sendAction(behavior.promote()));
    acceptedCount = 0;
    assert(!sendAction(behavior.release(5001)));
    assert(!acceptingInput && !enabled && control.syntheticLeftDown);
    assert(!behavior.isPressed());
    acceptedCount = 1;
    assert(releaseKeys() && !control.syntheticLeftDown);

    // Partial Escape pairs retain their key-up across empty actions and retries.
    resetRemapperCheck();
    acceptedCount = 1;
    assert(!sendAction(KeyAction::escape));
    assert(escapeReleasePending && !acceptingInput && !enabled);
    const auto callsBeforeEmpty = capturedInputs.size();
    assert(!sendAction(KeyAction::none));
    assert(escapeReleasePending && capturedInputs.size() == callsBeforeEmpty);
    acceptedCount = 0;
    assert(!releaseKeys() && escapeReleasePending);
    acceptedCount = 1;
    assert(releaseKeys() && !escapeReleasePending);
    expectKey(capturedInputs.back()[0], VK_ESCAPE, true);

    // Device/session cancellation closes the input gate if key-up cannot be sent.
    resetRemapperCheck();
    behavior.press(6000);
    assert(!sendAction(behavior.promote()));
    acceptedCount = 0;
    cancelPress();
    assert(!acceptingInput && !behavior.isPressed() && control.syntheticLeftDown);
    acceptedCount = 1;
    assert(releaseKeys() && !control.syntheticLeftDown);

    std::puts("Windows remapper: fast path, desktop cache, timers, power/session filtering, tray, and cleanup passed");
}
