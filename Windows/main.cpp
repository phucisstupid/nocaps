#include <windows.h>
#include <shellapi.h>
#include <wtsapi32.h>
#include <dbt.h>

#include <memory>
#include <string>
#include <string_view>

#include "ControlState.h"
#include "KeyBehavior.h"

namespace {
constexpr wchar_t appTitle[] = L"NoCaps " NOCAPS_VERSION;
constexpr wchar_t windowClass[] = L"NoCaps.Native.Windows";
constexpr wchar_t loginKey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr DWORD modulePathCapacity = 32768;
constexpr ULONG_PTR marker = 0x4E6F4361;
constexpr UINT trayMessage = WM_APP + 1;
constexpr UINT failureMessage = WM_APP + 2;
constexpr UINT_PTR holdTimer = 1;
constexpr UINT_PTR safetyTimer = 2;
constexpr UINT toggleCommand = 1, loginCommand = 2, errorCommand = 3, quitCommand = 4;

HWND window = nullptr;
HHOOK hook = nullptr;
HICON icon = nullptr;
KeyBehavior behavior;
ControlState control;
bool enabled = true;
bool sessionActive = true;
bool sleeping = false;
bool acceptingInput = false;
bool capsDown = false;
bool escapeReleasePending = false;
std::wstring_view lastTrayStatus;
std::wstring launchCommand;
const wchar_t* lastError = nullptr;
UINT taskbarCreated = 0;
decltype(&SendInput) sendInput = SendInput;

void updateTray();

bool inputDesktopIsActive() {
    HDESK desktop = OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS);
    if (!desktop) return false;
    wchar_t inputName[256]{};
    // This thread owns the tray window and hook, so its desktop cannot change.
    // The input desktop can still change at any time and is always queried live.
    static wchar_t threadName[256]{};
    static bool haveThreadName = false;
    DWORD length = 0;
    const bool haveInputName =
        GetUserObjectInformationW(desktop, UOI_NAME, inputName, sizeof(inputName), &length) != FALSE;
    if (haveInputName && !haveThreadName) {
        haveThreadName = GetUserObjectInformationW(GetThreadDesktop(GetCurrentThreadId()), UOI_NAME,
                                                   threadName, sizeof(threadName), &length) != FALSE;
    }
    const bool active = haveInputName && haveThreadName && lstrcmpW(inputName, threadName) == 0;
    CloseDesktop(desktop);
    return active;
}

INPUT keyInput(WORD key, bool up) {
    INPUT input{};
    input.type = INPUT_KEYBOARD;
    input.ki.wVk = key;
    input.ki.dwFlags = up ? KEYEVENTF_KEYUP : 0;
    input.ki.dwExtraInfo = marker;
    return input;
}

void fail(const wchar_t* message) {
    acceptingInput = false;
    enabled = false;
    lastError = message;
    PostMessageW(window, failureMessage, 0, 0);
}

bool releaseKey(WORD key) {
    auto up = keyInput(key, true);
    return sendInput(1, &up, sizeof(up)) == 1;
}

bool releaseKeys() {
    if (!control.needsRelease() || releaseKey(VK_LCONTROL)) control.released();
    if (escapeReleasePending && releaseKey(VK_ESCAPE)) escapeReleasePending = false;
    return !control.syntheticLeftDown && !escapeReleasePending;
}

void cancelPress() {
    if (behavior.isPressed() && !behavior.isHoldingControl()) KillTimer(window, holdTimer);
    behavior.reset();
    if (!releaseKeys()) acceptingInput = false;
}

// Replay the first chord in the same batch so Control always reaches the app first.
bool sendAction(KeyAction action, const KBDLLHOOKSTRUCT* chord = nullptr) {
    INPUT inputs[2]{};
    UINT count = 0;
    switch (action) {
    case KeyAction::none:
        return false;
    case KeyAction::controlDown:
        if (!control.press()) return false;
        inputs[count++] = keyInput(VK_LCONTROL, false);
        if (chord) {
            const WORD scan = static_cast<WORD>(chord->scanCode);
            // Pause uses an E1 scan sequence rather than an extended E0 key.
            const bool useScan = scan != 0 && chord->vkCode != VK_PAUSE;
            auto replay = keyInput(useScan ? WORD{0} : static_cast<WORD>(chord->vkCode), false);
            if (useScan) {
                replay.ki.wScan = scan;
                replay.ki.dwFlags = KEYEVENTF_SCANCODE;
            }
            if (chord->flags & LLKHF_EXTENDED) replay.ki.dwFlags |= KEYEVENTF_EXTENDEDKEY;
            inputs[count++] = replay;
        }
        break;
    case KeyAction::controlTap:
        if (control.press()) inputs[count++] = keyInput(VK_LCONTROL, false);
        [[fallthrough]];
    case KeyAction::controlUp:
        if (!control.needsRelease()) {
            control.released();
            return false;
        }
        inputs[count++] = keyInput(VK_LCONTROL, true);
        break;
    case KeyAction::escape:
        inputs[count++] = keyInput(VK_ESCAPE, false);
        inputs[count++] = keyInput(VK_ESCAPE, true);
        escapeReleasePending = true;
        break;
    }
    if (sendInput(count, inputs, sizeof(INPUT)) != count) {
        fail(L"Windows could not send a key. NoCaps is paused. Elevated apps and secure desktops are not supported.");
        return false;
    }
    if (action == KeyAction::controlUp || action == KeyAction::controlTap) control.released();
    if (action == KeyAction::escape) escapeReleasePending = false;
    return action == KeyAction::controlDown && chord;
}

bool interceptKey(const KBDLLHOOKSTRUCT& key, bool down) {
    if (key.dwExtraInfo == marker || (key.flags & LLKHF_INJECTED)) return false;
    const bool leftControl = key.vkCode == VK_LCONTROL
        || (key.vkCode == VK_CONTROL && !(key.flags & LLKHF_EXTENDED));
    if (acceptingInput && (key.vkCode == VK_CAPITAL || behavior.isPressed()) && !inputDesktopIsActive()) {
        acceptingInput = false;
        if (leftControl) control.physicalEvent(down, false);
        cancelPress();
        return false;
    }
    if (leftControl && control.physicalEvent(down, acceptingInput && behavior.isHoldingControl())) return true;
    if (!acceptingInput) return false;

    if (key.vkCode == VK_CAPITAL) {
        // shortcut: hooks merge keyboards; overlapping Caps presses need a per-device driver.
        if (!down) {
            capsDown = false;
            KillTimer(window, holdTimer);
            sendAction(behavior.release(GetTickCount64()));
        } else if (!capsDown) {
            capsDown = true;
            behavior.press(GetTickCount64());
            if (!SetTimer(window, holdTimer, static_cast<UINT>(KeyBehavior::holdDelay), nullptr)) {
                fail(L"Windows could not start the hold timer.");
            }
        }
        return true;
    }
    if (down && behavior.isPressed() && !behavior.isHoldingControl()) {
        KillTimer(window, holdTimer);
        return sendAction(behavior.promote(), &key);
    }
    return false;
}

LRESULT CALLBACK keyboardHook(int code, WPARAM message, LPARAM data) {
    if (code == HC_ACTION && interceptKey(*reinterpret_cast<const KBDLLHOOKSTRUCT*>(data),
                                          message == WM_KEYDOWN || message == WM_SYSKEYDOWN)) return 1;
    return CallNextHookEx(hook, code, message, data);
}

bool launchesAtLogin() {
    wchar_t value[MAX_PATH];
    DWORD bytes = sizeof(value);
    const LSTATUS result = RegGetValueW(HKEY_CURRENT_USER, loginKey, L"NoCaps", RRF_RT_REG_SZ,
                                        nullptr, value, &bytes);
    if (result == ERROR_SUCCESS) return launchCommand == value;
    if (result != ERROR_MORE_DATA || bytes > modulePathCapacity * sizeof(wchar_t)) return false;

    std::unique_ptr<wchar_t[]> longValue(new wchar_t[modulePathCapacity]);
    bytes = modulePathCapacity * sizeof(wchar_t);
    return RegGetValueW(HKEY_CURRENT_USER, loginKey, L"NoCaps", RRF_RT_REG_SZ,
                        nullptr, longValue.get(), &bytes) == ERROR_SUCCESS
        && launchCommand == longValue.get();
}

void toggleLogin() {
    const LSTATUS result = launchesAtLogin()
        ? RegDeleteKeyValueW(HKEY_CURRENT_USER, loginKey, L"NoCaps")
        : RegSetKeyValueW(HKEY_CURRENT_USER, loginKey, L"NoCaps", REG_SZ, launchCommand.c_str(),
                          static_cast<DWORD>((launchCommand.size() + 1) * sizeof(wchar_t)));
    if (result != ERROR_SUCCESS) {
        lastError = L"Could not change Launch at Login.";
        MessageBoxW(window, lastError, L"NoCaps", MB_OK | MB_ICONWARNING);
    }
    updateTray();
}

NOTIFYICONDATAW trayIcon(HWND owner) {
    NOTIFYICONDATAW tray{};
    tray.cbSize = sizeof(tray);
    tray.hWnd = owner;
    tray.uID = 1;
    return tray;
}

void updateTray() {
    const wchar_t* status = lastError ? L"Needs attention"
        : !enabled ? L"Paused" : acceptingInput ? L"Active" : L"Waiting for your desktop";
    if (lastTrayStatus == status) return;
    auto tray = trayIcon(window);
    tray.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
    tray.uCallbackMessage = trayMessage;
    tray.hIcon = icon;
    const auto tip = std::wstring(appTitle) + L" - " + status;
    lstrcpynW(tray.szTip, tip.c_str(), ARRAYSIZE(tray.szTip));
    const bool notified = Shell_NotifyIconW(lastTrayStatus.empty() ? NIM_ADD : NIM_MODIFY, &tray);
    if (notified && lastTrayStatus.empty()) {
        tray.uVersion = NOTIFYICON_VERSION_4;
        Shell_NotifyIconW(NIM_SETVERSION, &tray);
    }
    lastTrayStatus = notified ? status : L"";
}

void stopHook() {
    acceptingInput = false;
    cancelPress();
    if (hook) UnhookWindowsHookEx(hook);
    hook = nullptr;
}

void refresh() {
    const bool canRemap = enabled && sessionActive && !sleeping && inputDesktopIsActive();
    if (!canRemap || !acceptingInput) stopHook();
    // Finish pending releases and wait for Caps to come up before installing the hook.
    if (canRemap && !hook && releaseKeys() && !(GetAsyncKeyState(VK_CAPITAL) & 0x8000)) {
        capsDown = false;
        control.physicalLeftDown = (GetAsyncKeyState(VK_LCONTROL) & 0x8000) != 0;
        hook = SetWindowsHookExW(WH_KEYBOARD_LL, keyboardHook, GetModuleHandleW(nullptr), 0);
        if (!hook) fail(L"Windows could not start the keyboard listener.");
        acceptingInput = hook != nullptr;
    }
    updateTray();
}

void showMenu() {
    HMENU menu = CreatePopupMenu();
    if (!menu) return;
    AppendMenuW(menu, MF_STRING | MF_DISABLED, 0, appTitle);
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING | (enabled ? MF_CHECKED : 0), toggleCommand, L"Enable NoCaps");
    AppendMenuW(menu, MF_STRING | (launchesAtLogin() ? MF_CHECKED : 0), loginCommand, L"Launch at Login");
    if (lastError) AppendMenuW(menu, MF_STRING, errorCommand, L"Show Error...");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, quitCommand, L"Quit NoCaps");
    POINT point{};
    GetCursorPos(&point);
    SetForegroundWindow(window);
    const UINT command = static_cast<UINT>(TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON,
                                                         point.x, point.y, 0, window, nullptr));
    DestroyMenu(menu);
    PostMessageW(window, WM_NULL, 0, 0);
    if (command) PostMessageW(window, WM_COMMAND, command, 0);
}

LRESULT CALLBACK windowProcedure(HWND handle, UINT message, WPARAM wParam, LPARAM lParam) {
    if (taskbarCreated && message == taskbarCreated) {
        lastTrayStatus = {};
        updateTray();
        return 0;
    }
    switch (message) {
    case trayMessage:
        if (LOWORD(lParam) == WM_CONTEXTMENU || LOWORD(lParam) == NIN_SELECT
            || LOWORD(lParam) == NIN_KEYSELECT) showMenu();
        return 0;
    case failureMessage:
        refresh();
        return 0;
    case WM_COMMAND:
        switch (LOWORD(wParam)) {
        case toggleCommand:
            enabled = !enabled;
            lastError = nullptr;
            refresh();
            break;
        case loginCommand:
            toggleLogin();
            break;
        case errorCommand:
            if (lastError) MessageBoxW(handle, lastError, L"NoCaps", MB_OK | MB_ICONWARNING);
            break;
        case quitCommand:
            SendMessageW(handle, WM_CLOSE, 0, 0);
            break;
        }
        return 0;
    case WM_TIMER:
        if (wParam == holdTimer) {
            KillTimer(handle, holdTimer);
            if (acceptingInput && inputDesktopIsActive()) sendAction(behavior.promote());
            else cancelPress();
        } else if (wParam == safetyTimer) {
            refresh();
        }
        return 0;
    case WM_WTSSESSION_CHANGE:
        switch (wParam) {
        case WTS_SESSION_LOCK:
        case WTS_CONSOLE_DISCONNECT:
        case WTS_REMOTE_DISCONNECT:
        case WTS_SESSION_LOGOFF:
            sessionActive = false;
            break;
        case WTS_SESSION_UNLOCK:
        case WTS_CONSOLE_CONNECT:
        case WTS_REMOTE_CONNECT:
        case WTS_SESSION_LOGON:
            sessionActive = true;
            break;
        }
        refresh();
        return 0;
    case WM_POWERBROADCAST:
        if (wParam == PBT_APMSUSPEND) sleeping = true;
        if (wParam == PBT_APMRESUMEAUTOMATIC || wParam == PBT_APMRESUMESUSPEND) sleeping = false;
        refresh();
        return TRUE;
    case WM_DEVICECHANGE:
        if (wParam == DBT_DEVNODES_CHANGED || wParam == DBT_DEVICEREMOVECOMPLETE) cancelPress();
        return TRUE;
    case WM_QUERYENDSESSION:
        acceptingInput = false;
        cancelPress();
        return TRUE;
    case WM_ENDSESSION:
        if (wParam) DestroyWindow(handle);
        else refresh();
        return 0;
    case WM_CLOSE:
        acceptingInput = false;
        cancelPress();
        if (!releaseKeys()) {
            enabled = false;
            lastError = L"Control could not be released. Return to your normal desktop and try quitting again.";
            refresh();
            MessageBoxW(handle, lastError, L"NoCaps", MB_OK | MB_ICONWARNING);
        } else {
            DestroyWindow(handle);
        }
        return 0;
    case WM_DESTROY: {
        stopHook();
        KillTimer(handle, safetyTimer);
        WTSUnRegisterSessionNotification(handle);
        auto tray = trayIcon(handle);
        Shell_NotifyIconW(NIM_DELETE, &tray);
        PostQuitMessage(0);
        return 0;
    }
    }
    return DefWindowProcW(handle, message, wParam, lParam);
}

bool loadLaunchCommand() {
    wchar_t shortPath[MAX_PATH];
    DWORD length = GetModuleFileNameW(nullptr, shortPath, ARRAYSIZE(shortPath));
    const wchar_t* path = shortPath;
    std::unique_ptr<wchar_t[]> longPath;
    if (length == ARRAYSIZE(shortPath)) {
        longPath.reset(new wchar_t[modulePathCapacity]);
        path = longPath.get();
        length = GetModuleFileNameW(nullptr, longPath.get(), modulePathCapacity);
    }
    if (!length || length >= modulePathCapacity) return false;
    launchCommand.assign(1, L'"');
    launchCommand.append(path, length).push_back(L'"');
    return true;
}

int run(HINSTANCE instance) {
    if (!loadLaunchCommand()) return 1;
    LPWSTR sessionData = nullptr;
    DWORD sessionBytes = 0;
    sessionActive = WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE, WTS_CURRENT_SESSION,
                                                WTSConnectState, &sessionData, &sessionBytes)
        && sessionBytes >= sizeof(WTS_CONNECTSTATE_CLASS)
        && *reinterpret_cast<WTS_CONNECTSTATE_CLASS*>(sessionData) == WTSActive;
    if (sessionData) WTSFreeMemory(sessionData);
    icon = LoadIconW(instance, MAKEINTRESOURCEW(1));
    WNDCLASSW type{};
    type.lpfnWndProc = windowProcedure;
    type.hInstance = instance;
    type.lpszClassName = windowClass;
    type.hIcon = icon;
    if (!RegisterClassW(&type)) return 1;
    taskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
    window = CreateWindowExW(WS_EX_TOOLWINDOW, windowClass, L"NoCaps", WS_OVERLAPPED,
                             0, 0, 0, 0, nullptr, nullptr, instance, nullptr);
    if (!window || !icon) {
        MessageBoxW(nullptr, L"Windows could not create the NoCaps tray app.", L"NoCaps", MB_OK | MB_ICONERROR);
        if (window) DestroyWindow(window);
        return 1;
    }
    if (!WTSRegisterSessionNotification(window, NOTIFY_FOR_THIS_SESSION)
        || !SetTimer(window, safetyTimer, 250, nullptr)) {
        MessageBoxW(window, L"Windows could not monitor session changes safely.", L"NoCaps", MB_OK | MB_ICONERROR);
        DestroyWindow(window);
        return 1;
    }
    refresh();
    MSG message{};
    int result = 0;
    while ((result = static_cast<int>(GetMessageW(&message, nullptr, 0, 0))) > 0) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }
    if (result == -1 && IsWindow(window)) DestroyWindow(window);
    return result == -1 ? 1 : 0;
}
} // namespace

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, PWSTR, int) {
    HANDLE singleton = CreateMutexW(nullptr, FALSE, L"Local\\NoCaps.Native.Windows");
    if (!singleton) return 1;
    const int result = GetLastError() == ERROR_ALREADY_EXISTS ? 0 : run(instance);
    CloseHandle(singleton);
    return result;
}

#ifdef NOCAPS_CHECKS
#include "RemapperChecks.h"
#endif
