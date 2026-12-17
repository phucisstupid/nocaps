#include <windows.h>
#include <shellapi.h>
#include <wtsapi32.h>
#include <dbt.h>

#include <cstddef>
#include <cstdint>
#include <type_traits>

#include "ControlState.h"
#include "KeyBehavior.h"

static_assert(std::is_trivially_destructible_v<KeyBehavior>, "KeyBehavior must stay trivially destructible");
static_assert(std::is_trivially_destructible_v<ControlState>, "ControlState must stay trivially destructible");

#if defined(_MSC_VER)
#define NOCAPS_NOINLINE __declspec(noinline)
#elif defined(__GNUC__) || defined(__clang__)
#define NOCAPS_NOINLINE __attribute__((noinline))
#else
#define NOCAPS_NOINLINE
#endif

namespace {
constexpr wchar_t appTitle[] = L"NoCaps " NOCAPS_VERSION;
constexpr wchar_t windowClass[] = L"NoCaps.Native.Windows";
constexpr wchar_t loginKey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t capsLockOnError[] = L"Turn Caps Lock off before enabling NoCaps.";
constexpr DWORD modulePathCapacity = 32768;
constexpr ULONG_PTR marker = 0x4E6F4361;
constexpr UINT trayMessage = WM_APP + 1;
constexpr UINT refreshMessage = WM_APP + 2;
constexpr UINT reopenMessage = WM_APP + 3;
constexpr UINT armMouseHookMessage = WM_APP + 4;
constexpr UINT disarmMouseHookMessage = WM_APP + 5;
constexpr UINT_PTR holdTimer = 1;
constexpr UINT_PTR safetyTimer = 2;
constexpr UINT fastSafetyInterval = 250;
constexpr ULONG fastSafetyTolerance = 50;
constexpr UINT slowSafetyInterval = 1000;
constexpr ULONG slowSafetyTolerance = 250;
constexpr UINT toggleCommand = 1, loginCommand = 2, errorCommand = 3, quitCommand = 4;
constexpr WORD activeIconResource = 1;
constexpr WORD pausedIconResource = 2;
constexpr GUID keyboardInterfaceGuid = {
    0x884B96C3u, 0x56EFu, 0x11D1u, {0xBC, 0x8C, 0x00, 0xA0, 0xC9, 0x14, 0x05, 0xDD}};

// Keep hot remapping state grouped together for cache locality.
KeyBehavior behavior;
ControlState control;
bool acceptingInput = false;
bool capsDown = false;
bool escapeReleasePending = false;
bool safetyTimerRunning = false;
UINT safetyTimerInterval = 0;
std::uint32_t pendingGeneration = 0;
bool enabled = true;
bool sessionActive = false;
bool sleeping = false;
bool endingSession = false;
bool modalUiOpen = false;
bool sessionNotificationRegistered = false;

constexpr std::size_t trayTipCapacity = sizeof(NOTIFYICONDATAW::szTip) / sizeof(wchar_t);
static_assert(trayTipCapacity == 128, "NOTIFYICONDATAW::szTip must hold 128 wide characters");

HWND window = nullptr;
HHOOK hook = nullptr;
HHOOK mouseHook = nullptr;
HWINEVENTHOOK desktopHook = nullptr;
HWINEVENTHOOK foregroundHook = nullptr;
HPOWERNOTIFY powerNotify = nullptr;
HDEVNOTIFY deviceNotify = nullptr;
HMODULE wtsModule = nullptr;
decltype(&WTSQuerySessionInformationW) wtsQuerySessionInformation = nullptr;
decltype(&WTSFreeMemory) wtsFreeMemory = nullptr;
decltype(&WTSRegisterSessionNotification) wtsRegisterSessionNotification = nullptr;
decltype(&WTSUnRegisterSessionNotification) wtsUnRegisterSessionNotification = nullptr;
HICON activeIcon = nullptr;
HICON pausedIcon = nullptr;
UINT iconDpi = 0;
bool trayRegistered = false;
wchar_t lastTrayTip[trayTipCapacity];
HICON lastTrayIcon = nullptr;
const wchar_t* lastError = nullptr;
bool releaseErrorPending = false;
UINT taskbarCreated = 0;

wchar_t threadDesktopName[256];
DWORD threadDesktopNameBytes = 0;
bool ownTokenInfoCached = false;
DWORD ownIntegrityLevel = 0;
bool ownUiAccess = false;

#ifdef NOCAPS_CHECKS
decltype(&SendInput) sendInput = SendInput;
decltype(&SetTimer) setTimer = SetTimer;
decltype(&SetCoalescableTimer) setCoalescableTimer = SetCoalescableTimer;
decltype(&KillTimer) killTimer = KillTimer;
decltype(&PostMessageW) postMessage = PostMessageW;
decltype(&GetTickCount64) tickCount = GetTickCount64;
decltype(&OpenInputDesktop) openInputDesktop = OpenInputDesktop;
decltype(&GetThreadDesktop) getThreadDesktop = GetThreadDesktop;
decltype(&GetUserObjectInformationW) getUserObjectInformation = GetUserObjectInformationW;
decltype(&CloseDesktop) closeDesktop = CloseDesktop;
decltype(&Shell_NotifyIconW) shellNotifyIcon = Shell_NotifyIconW;
decltype(&SetWindowsHookExW) setWindowsHookEx = SetWindowsHookExW;
decltype(&UnhookWindowsHookEx) unhookWindowsHookEx = UnhookWindowsHookEx;
decltype(&GetAsyncKeyState) getAsyncKeyState = GetAsyncKeyState;
decltype(&GetKeyState) getKeyState = GetKeyState;
decltype(&CallNextHookEx) callNextHookEx = CallNextHookEx;
decltype(&SetProcessWorkingSetSizeEx) setProcessWorkingSetSizeEx = SetProcessWorkingSetSizeEx;
decltype(&LoadImageW) loadImage = LoadImageW;
decltype(&DestroyIcon) destroyIcon = DestroyIcon;
decltype(&MessageBoxW) messageBox = MessageBoxW;
decltype(&DestroyWindow) destroyWindow = DestroyWindow;
decltype(&GetModuleFileNameW) getModuleFileName = GetModuleFileNameW;
decltype(&RegGetValueW) regGetValue = RegGetValueW;
decltype(&RegSetKeyValueW) regSetKeyValue = RegSetKeyValueW;
decltype(&RegDeleteKeyValueW) regDeleteKeyValue = RegDeleteKeyValueW;
decltype(&CreatePopupMenu) createPopupMenu = CreatePopupMenu;
decltype(&AppendMenuW) appendMenu = AppendMenuW;
decltype(&TrackPopupMenu) trackPopupMenu = TrackPopupMenu;
decltype(&DestroyMenu) destroyMenu = DestroyMenu;
decltype(&SetForegroundWindow) setForegroundWindow = SetForegroundWindow;
decltype(&GetLastActivePopup) getLastActivePopup = GetLastActivePopup;
decltype(&GetCursorPos) getCursorPos = GetCursorPos;
decltype(&FindWindowW) findWindow = FindWindowW;
decltype(&GetForegroundWindow) getForegroundWindow = GetForegroundWindow;
decltype(&GetCurrentProcessId) getCurrentProcessId = GetCurrentProcessId;
decltype(&GetWindowThreadProcessId) getWindowThreadProcessId = GetWindowThreadProcessId;
decltype(&AllowSetForegroundWindow) allowSetForegroundWindow = AllowSetForegroundWindow;
decltype(&OpenProcess) openProcess = OpenProcess;
decltype(&OpenProcessToken) openProcessToken = OpenProcessToken;
decltype(&GetTokenInformation) getTokenInformation = GetTokenInformation;
decltype(&GetSidSubAuthorityCount) getSidSubAuthorityCount = GetSidSubAuthorityCount;
decltype(&GetSidSubAuthority) getSidSubAuthority = GetSidSubAuthority;
decltype(&CloseHandle) closeHandle = CloseHandle;
decltype(&GetLastError) getLastError = GetLastError;
decltype(&UnhookWinEvent) unhookWinEvent = UnhookWinEvent;
decltype(&RegisterSuspendResumeNotification) registerSuspendResumeNotification =
    RegisterSuspendResumeNotification;
decltype(&UnregisterSuspendResumeNotification) unregisterSuspendResumeNotification =
    UnregisterSuspendResumeNotification;
decltype(&RegisterDeviceNotificationW) registerDeviceNotification = RegisterDeviceNotificationW;
decltype(&UnregisterDeviceNotification) unregisterDeviceNotification = UnregisterDeviceNotification;
decltype(&LoadLibraryExW) loadLibraryEx = LoadLibraryExW;
decltype(&GetProcAddress) getProcAddress = GetProcAddress;
decltype(&FreeLibrary) freeLibrary = FreeLibrary;
decltype(&PostQuitMessage) postQuitMessage = PostQuitMessage;
#else
#define sendInput SendInput
#define setTimer SetTimer
#define setCoalescableTimer SetCoalescableTimer
#define killTimer KillTimer
#define postMessage PostMessageW
#define tickCount GetTickCount64
#define openInputDesktop OpenInputDesktop
#define getThreadDesktop GetThreadDesktop
#define getUserObjectInformation GetUserObjectInformationW
#define closeDesktop CloseDesktop
#define shellNotifyIcon Shell_NotifyIconW
#define setWindowsHookEx SetWindowsHookExW
#define unhookWindowsHookEx UnhookWindowsHookEx
#define getAsyncKeyState GetAsyncKeyState
#define getKeyState GetKeyState
#define callNextHookEx CallNextHookEx
#define setProcessWorkingSetSizeEx SetProcessWorkingSetSizeEx
#define loadImage LoadImageW
#define destroyIcon DestroyIcon
#define messageBox MessageBoxW
#define destroyWindow DestroyWindow
#define getModuleFileName GetModuleFileNameW
#define regGetValue RegGetValueW
#define regSetKeyValue RegSetKeyValueW
#define regDeleteKeyValue RegDeleteKeyValueW
#define createPopupMenu CreatePopupMenu
#define appendMenu AppendMenuW
#define trackPopupMenu TrackPopupMenu
#define destroyMenu DestroyMenu
#define setForegroundWindow SetForegroundWindow
#define getLastActivePopup GetLastActivePopup
#define getCursorPos GetCursorPos
#define findWindow FindWindowW
#define getForegroundWindow GetForegroundWindow
#define getCurrentProcessId GetCurrentProcessId
#define getWindowThreadProcessId GetWindowThreadProcessId
#define allowSetForegroundWindow AllowSetForegroundWindow
#define openProcess OpenProcess
#define openProcessToken OpenProcessToken
#define getTokenInformation GetTokenInformation
#define getSidSubAuthorityCount GetSidSubAuthorityCount
#define getSidSubAuthority GetSidSubAuthority
#define closeHandle CloseHandle
#define getLastError GetLastError
#define unhookWinEvent UnhookWinEvent
#define registerSuspendResumeNotification RegisterSuspendResumeNotification
#define unregisterSuspendResumeNotification UnregisterSuspendResumeNotification
#define registerDeviceNotification RegisterDeviceNotificationW
#define unregisterDeviceNotification UnregisterDeviceNotification
#define loadLibraryEx LoadLibraryExW
#define getProcAddress GetProcAddress
#define freeLibrary FreeLibrary
#define postQuitMessage PostQuitMessage
#endif

class ScopedFlag {
public:
    explicit ScopedFlag(bool& flag) noexcept : flag_(flag) { flag_ = true; }
    ~ScopedFlag() { flag_ = false; }
    ScopedFlag(const ScopedFlag&) = delete;
    ScopedFlag& operator=(const ScopedFlag&) = delete;

private:
    bool& flag_;
};

class ScopedHandle {
public:
    explicit ScopedHandle(HANDLE handle = nullptr) noexcept : handle_(handle) {}
    ~ScopedHandle() { reset(); }
    ScopedHandle(const ScopedHandle&) = delete;
    ScopedHandle& operator=(const ScopedHandle&) = delete;

    void reset(HANDLE next = nullptr) noexcept {
        if (handle_) closeHandle(handle_);
        handle_ = next;
    }

    HANDLE get() const noexcept { return handle_; }
    explicit operator bool() const noexcept { return handle_ != nullptr; }

private:
    HANDLE handle_ = nullptr;
};

class HeapBuffer {
public:
    HeapBuffer() noexcept = default;
    explicit HeapBuffer(SIZE_T bytes) noexcept
        : data_(static_cast<wchar_t*>(HeapAlloc(GetProcessHeap(), 0, bytes))) {}
    ~HeapBuffer() { reset(); }
    HeapBuffer(const HeapBuffer&) = delete;
    HeapBuffer& operator=(const HeapBuffer&) = delete;

    void reset(wchar_t* next = nullptr) noexcept {
        if (data_) HeapFree(GetProcessHeap(), 0, data_);
        data_ = next;
    }

    wchar_t* get() const noexcept { return data_; }
    explicit operator bool() const noexcept { return data_ != nullptr; }

private:
    wchar_t* data_ = nullptr;
};

class LaunchCommand {
public:
    LaunchCommand() noexcept = default;
    LaunchCommand(const LaunchCommand&) = delete;
    LaunchCommand& operator=(const LaunchCommand&) = delete;

    bool load() noexcept {
        data_ = nullptr;
        length_ = 0;
        longBuffer_.reset();
        DWORD length = getModuleFileName(nullptr, shortBuffer_ + 1, MAX_PATH);
        wchar_t* buffer = shortBuffer_;
        if (length >= MAX_PATH) {
            longBuffer_.reset(static_cast<wchar_t*>(
                HeapAlloc(GetProcessHeap(), 0, (modulePathCapacity + 3) * sizeof(wchar_t))));
            if (!longBuffer_) return false;
            buffer = longBuffer_.get();
            length = getModuleFileName(nullptr, buffer + 1, modulePathCapacity);
        }
        if (!length || length >= modulePathCapacity) return false;
        buffer[0] = L'"';
        buffer[length + 1] = L'"';
        buffer[length + 2] = L'\0';
        data_ = buffer;
        length_ = length + 2;
        return true;
    }

    const wchar_t* data() const noexcept { return data_; }
    DWORD byteLength() const noexcept { return (length_ + 1) * static_cast<DWORD>(sizeof(wchar_t)); }

private:
    wchar_t shortBuffer_[MAX_PATH + 3];
    HeapBuffer longBuffer_;
    const wchar_t* data_ = nullptr;
    DWORD length_ = 0;
};

void refresh(bool allowTrim = true);

inline bool bytesEqual(const void* a, const void* b, std::size_t count) noexcept {
    const auto* lhs = static_cast<const unsigned char*>(a);
    const auto* rhs = static_cast<const unsigned char*>(b);
    for (std::size_t i = 0; i < count; ++i) {
        if (lhs[i] != rhs[i]) return false;
    }
    return true;
}

constexpr bool guidsEqual(const GUID& a, const GUID& b) noexcept {
    if (a.Data1 != b.Data1 || a.Data2 != b.Data2 || a.Data3 != b.Data3) return false;
    for (std::size_t i = 0; i < sizeof(a.Data4); ++i) {
        if (a.Data4[i] != b.Data4[i]) return false;
    }
    return true;
}

inline bool wideStringsEqual(const wchar_t* a, const wchar_t* b) noexcept {
    while (*a && *a == *b) {
        ++a;
        ++b;
    }
    return *a == *b;
}

inline bool wideStringsEqualIgnoreCase(const wchar_t* a, const wchar_t* b) noexcept {
    return a && b && CompareStringOrdinal(a, -1, b, -1, TRUE) == CSTR_EQUAL;
}

template <std::size_t Capacity>
void copyWideString(wchar_t (&destination)[Capacity], const wchar_t* source) noexcept {
    static_assert(Capacity > 0);
    std::size_t length = 0;
    if (source) {
        while (*source && length + 1 < Capacity) destination[length++] = *source++;
    }
    destination[length] = L'\0';
}

template <typename Target>
Target copyProcAddress(FARPROC proc) noexcept {
    static_assert(std::is_trivially_copyable_v<Target> && sizeof(Target) == sizeof(FARPROC));
    Target fn = nullptr;
    if (proc) {
        const auto* src = reinterpret_cast<const unsigned char*>(&proc);
        auto* dst = reinterpret_cast<unsigned char*>(&fn);
        for (std::size_t i = 0; i < sizeof(Target); ++i) dst[i] = src[i];
    }
    return fn;
}

template <typename Target>
Target loadModuleProc(HMODULE module, const char* name) noexcept {
    return copyProcAddress<Target>(module ? getProcAddress(module, name) : nullptr);
}

template <typename Target>
Target loadUser32Proc(const char* name) noexcept {
    const HMODULE user32 = GetModuleHandleW(L"user32.dll");
    return copyProcAddress<Target>(user32 ? GetProcAddress(user32, name) : nullptr);
}

UINT queryWindowDpi(HWND handle) noexcept {
    if (!handle) return 0;
    if (const auto getDpiForWindow = loadUser32Proc<UINT(WINAPI*)(HWND)>("GetDpiForWindow")) {
        return getDpiForWindow(handle);
    }
    return 0;
}

#ifdef NOCAPS_CHECKS
decltype(&queryWindowDpi) windowDpi = queryWindowDpi;
#else
#define windowDpi queryWindowDpi
#endif

void trayIconSize(UINT dpi, int& width, int& height) noexcept {
    width = 0;
    height = 0;
    if (dpi) {
        if (const auto getMetricsForDpi = loadUser32Proc<int(WINAPI*)(int, UINT)>("GetSystemMetricsForDpi")) {
            width = getMetricsForDpi(SM_CXSMICON, dpi);
            height = getMetricsForDpi(SM_CYSMICON, dpi);
        } else {
            width = static_cast<int>((16u * dpi + 48u) / 96u);
            height = width;
        }
    }
    if (width <= 0 || height <= 0) {
        width = GetSystemMetrics(SM_CXSMICON);
        height = GetSystemMetrics(SM_CYSMICON);
    }
}

HICON loadTrayIconResource(HINSTANCE instance, WORD resourceId, int width, int height) noexcept {
    return static_cast<HICON>(
        loadImage(instance, MAKEINTRESOURCEW(resourceId), IMAGE_ICON, width, height, LR_DEFAULTCOLOR));
}

void destroyTrayIcons() noexcept {
    HICON oldActive = activeIcon;
    HICON oldPaused = pausedIcon;
    activeIcon = nullptr;
    pausedIcon = nullptr;
    iconDpi = 0;
    if (oldActive) destroyIcon(oldActive);
    if (oldPaused && oldPaused != oldActive) destroyIcon(oldPaused);
}

void trimWorkingSet() {
    setProcessWorkingSetSizeEx(GetCurrentProcess(),
                               static_cast<SIZE_T>(-1),
                               static_cast<SIZE_T>(-1),
                               0);
}

bool foregroundWindowIsElevated() noexcept;

void CALLBACK desktopSwitched(HWINEVENTHOOK, DWORD, HWND, LONG, LONG, DWORD, DWORD) {
    if ((!enabled || !sessionNotificationRegistered || !sessionActive || sleeping || endingSession)
        && !hook && !behavior.isPressed() && !control.syntheticLeftDown && !escapeReleasePending) {
        return;
    }
    postMessage(window, refreshMessage, 0, 0);
}

void CALLBACK foregroundChanged(HWINEVENTHOOK, DWORD, HWND, LONG, LONG, DWORD, DWORD) {
    if (!behavior.isPressed() && !control.syntheticLeftDown && !escapeReleasePending) return;
    if (behavior.isPressed()) {
        if (foregroundWindowIsElevated()) postMessage(window, refreshMessage, 0, 0);
    } else if (!foregroundWindowIsElevated()) {
        postMessage(window, refreshMessage, 0, 0);
    }
}

UINT safetyTimerIntervalNeeded() noexcept {
    // Pending presses are bounded by holdTimer (180 ms), which checks the input desktop first.
    // Never depend on a desktop notification for held Control, failed release, or input recovery.
    if (behavior.isHoldingControl() || control.syntheticLeftDown || escapeReleasePending) return fastSafetyInterval;
    if (enabled && sessionNotificationRegistered && sessionActive && !sleeping && !endingSession && !acceptingInput) {
        return fastSafetyInterval;
    }
    // Poll less frequently when retrying tray/session registration or when SetWinEventHook failed.
    if (!endingSession
        && (!trayRegistered
            || (enabled && !sleeping && (!sessionNotificationRegistered || (sessionActive && !desktopHook))))) {
        return slowSafetyInterval;
    }
    return 0;
}

#ifdef NOCAPS_CHECKS
bool needsSafetyTimer() noexcept {
    return safetyTimerIntervalNeeded() != 0;
}
#endif

bool startSafetyTimer(UINT interval = fastSafetyInterval) {
    if (safetyTimerRunning && safetyTimerInterval == interval) return true;
    const ULONG tolerance = interval >= slowSafetyInterval ? slowSafetyTolerance : fastSafetyTolerance;
    if (setCoalescableTimer(window, safetyTimer, interval, nullptr, tolerance) != 0) {
        safetyTimerRunning = true;
        safetyTimerInterval = interval;
        return true;
    }
    return safetyTimerRunning && safetyTimerInterval <= interval;
}

void stopSafetyTimer() {
    if (!safetyTimerRunning) return;
    killTimer(window, safetyTimer);
    safetyTimerRunning = false;
    safetyTimerInterval = 0;
}

void updateSafetyTimer() {
    if (const UINT interval = safetyTimerIntervalNeeded()) {
        startSafetyTimer(interval);
    } else {
        stopSafetyTimer();
    }
}

bool inputDesktopIsActive() {
    HDESK desktop = openInputDesktop(0, FALSE, DESKTOP_READOBJECTS);
    if (!desktop) return false;
    wchar_t inputName[256];
    // This thread owns the tray window and hook, so its desktop cannot change.
    // The input desktop can still change at any time and is always queried live.
    DWORD inputNameBytes = 0;
    const bool haveInputName =
        getUserObjectInformation(desktop, UOI_NAME, inputName, sizeof(inputName), &inputNameBytes) != FALSE
        && inputNameBytes != 0 && inputNameBytes <= sizeof(inputName);
    closeDesktop(desktop);
    if (!haveInputName) return false;
    if (!threadDesktopNameBytes) {
        const HDESK threadDesktop = getThreadDesktop(GetCurrentThreadId());
        DWORD bytes = 0;
        if (!threadDesktop
            || getUserObjectInformation(threadDesktop, UOI_NAME,
                                        threadDesktopName, sizeof(threadDesktopName), &bytes) == FALSE
            || bytes == 0 || bytes > sizeof(threadDesktopName)) {
            return false;
        }
        threadDesktopNameBytes = bytes;
    }
    return inputNameBytes == threadDesktopNameBytes
        && bytesEqual(inputName, threadDesktopName, inputNameBytes);
}

bool queryTokenPrivilege(HANDLE token, DWORD& integrityRid, bool& uiAccess) noexcept {
    alignas(TOKEN_MANDATORY_LABEL) unsigned char labelBuffer[256];
    DWORD bytes = 0;
    if (getTokenInformation(token, TokenIntegrityLevel, labelBuffer,
                            static_cast<DWORD>(sizeof(labelBuffer)), &bytes) == FALSE
        || bytes < static_cast<DWORD>(sizeof(TOKEN_MANDATORY_LABEL))) {
        return false;
    }
    TOKEN_MANDATORY_LABEL label{};
    auto* dst = reinterpret_cast<unsigned char*>(&label);
    for (std::size_t i = 0; i < sizeof(label); ++i) dst[i] = labelBuffer[i];
    if (!label.Label.Sid) return false;
    const UCHAR* subAuthorityCount = getSidSubAuthorityCount(label.Label.Sid);
    if (!subAuthorityCount || *subAuthorityCount == 0) return false;
    const DWORD* rid = getSidSubAuthority(label.Label.Sid, static_cast<DWORD>(*subAuthorityCount - 1));
    if (!rid) return false;

    DWORD uiAccessValue = 0;
    DWORD uiAccessBytes = 0;
    if (getTokenInformation(token, TokenUIAccess, &uiAccessValue,
                            static_cast<DWORD>(sizeof(uiAccessValue)), &uiAccessBytes) == FALSE
        || uiAccessBytes < static_cast<DWORD>(sizeof(uiAccessValue))) {
        return false;
    }
    integrityRid = *rid;
    uiAccess = uiAccessValue != 0;
    return true;
}

bool ensureOwnTokenPrivilege() noexcept {
    if (ownTokenInfoCached) return true;
    HANDLE rawToken = nullptr;
    if (openProcessToken(GetCurrentProcess(), TOKEN_QUERY, &rawToken) == FALSE || !rawToken) {
        return false;
    }
    ScopedHandle token(rawToken);
    DWORD integrity = 0;
    bool uiAccess = false;
    if (!queryTokenPrivilege(token.get(), integrity, uiAccess)) return false;
    ownIntegrityLevel = integrity;
    ownUiAccess = uiAccess;
    ownTokenInfoCached = true;
    return true;
}

bool foregroundWindowIsElevated() noexcept {
    const HWND foreground = getForegroundWindow();
    if (!foreground) return false;
    DWORD foregroundPid = 0;
    if (!getWindowThreadProcessId(foreground, &foregroundPid)
        || foregroundPid == 0
        || foregroundPid == getCurrentProcessId()) {
        return false;
    }
    ScopedHandle process(openProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, foregroundPid));
    if (!process) return getLastError() == ERROR_ACCESS_DENIED;
    HANDLE rawToken = nullptr;
    if (openProcessToken(process.get(), TOKEN_QUERY, &rawToken) == FALSE) {
        return getLastError() == ERROR_ACCESS_DENIED;
    }
    if (!rawToken) return false;
    ScopedHandle token(rawToken);
    if (!ensureOwnTokenPrivilege()) return false;
    DWORD foregroundIntegrity = 0;
    bool foregroundUiAccess = false;
    if (!queryTokenPrivilege(token.get(), foregroundIntegrity, foregroundUiAccess)) return false;
    return foregroundIntegrity > ownIntegrityLevel
        || (foregroundIntegrity == ownIntegrityLevel && foregroundUiAccess && !ownUiAccess);
}

constexpr WORD syntheticScanCode(WORD key) noexcept {
    // PS/2 Set 1 make codes are layout-invariant; populate wScan alongside wVk so
    // scan-code-driven targets (WSLg, RDP, VMs, Parsec, SDL/GLFW) recognize synthetic keys.
    if (key == VK_LCONTROL) return 0x1D;
    if (key == VK_ESCAPE) return 0x01;
    return 0;
}

inline INPUT keyInput(WORD key, bool up) noexcept {
    INPUT input{};
    input.type = INPUT_KEYBOARD;
    input.ki.wVk = key;
    input.ki.wScan = syntheticScanCode(key);
    input.ki.dwFlags = up ? KEYEVENTF_KEYUP : 0;
    input.ki.dwExtraInfo = marker;
    return input;
}

void setFailure(const wchar_t* message) noexcept {
    acceptingInput = false;
    enabled = false;
    lastError = message;
    releaseErrorPending = false;
}

bool clearResolvedReleaseError() noexcept {
    if (!releaseErrorPending || control.syntheticLeftDown || escapeReleasePending) return false;
    releaseErrorPending = false;
    lastError = nullptr;
    return true;
}

void fail(const wchar_t* message) {
    setFailure(message);
    postMessage(window, refreshMessage, 0, 0);
}

void focusModalPopup() noexcept {
    if (!window) return;
    HWND popup = getLastActivePopup(window);
    if (popup && popup != window) setForegroundWindow(popup);
}

void showWarning(HWND owner, const wchar_t* message) {
    if (!message) return;
    if (modalUiOpen) {
        focusModalPopup();
        return;
    }
    {
        ScopedFlag guard(modalUiOpen);
        messageBox(owner, message, L"NoCaps", MB_OK | MB_ICONWARNING);
    }
    if (!behavior.isPressed()) trimWorkingSet();
}

bool releaseKey(WORD key) {
    auto up = keyInput(key, true);
    return sendInput(1, &up, sizeof(up)) == 1;
}

bool releaseKeys() {
    if (!control.needsRelease()) control.released();
    // SendInput targets the thread desktop and UIPI silently drops it to elevated windows while still
    // returning count, so refuse to emit key-ups until our desktop is active and focus is non-elevated.
    if ((control.needsRelease() || escapeReleasePending)
        && (!inputDesktopIsActive() || foregroundWindowIsElevated())) {
        return false;
    }
    if (control.needsRelease() && releaseKey(VK_LCONTROL)) control.released();
    if (escapeReleasePending && releaseKey(VK_ESCAPE)) escapeReleasePending = false;
    return !control.syntheticLeftDown && !escapeReleasePending;
}

void stopMouseHook() noexcept {
    if (mouseHook) {
        unhookWindowsHookEx(mouseHook);
        mouseHook = nullptr;
    }
}

void disarmMouseHookAsync() noexcept {
    if (mouseHook) postMessage(window, disarmMouseHookMessage, 0, 0);
}

void cancelPress(bool disarmMouseHookSync = true) {
    if (behavior.isPending()) killTimer(window, holdTimer);
    if (disarmMouseHookSync) stopMouseHook();
    behavior.reset();
    if (!releaseKeys()) {
        acceptingInput = false;
        startSafetyTimer(fastSafetyInterval);
        return;
    }
    if (!safetyTimerRunning) return;
    const UINT interval = safetyTimerIntervalNeeded();
    if (!interval) {
        stopSafetyTimer();
    } else if (interval > safetyTimerInterval) {
        startSafetyTimer(interval);
    }
}

constexpr bool isLeftControlKey(const KBDLLHOOKSTRUCT& key) noexcept {
    return key.vkCode == VK_LCONTROL || (key.vkCode == VK_CONTROL && !(key.flags & LLKHF_EXTENDED));
}

void selfHealPhysicalLeftControl(const KBDLLHOOKSTRUCT* chord = nullptr) {
    if (control.physicalLeftDown && !control.syntheticLeftDown
        && (!chord || !isLeftControlKey(*chord))
        && !(getAsyncKeyState(VK_LCONTROL) & 0x8000)) {
        control.physicalLeftDown = false;
    }
}

// Replay the first chord in the same batch so Control always reaches the app first.
bool sendAction(KeyAction action, const KBDLLHOOKSTRUCT* chord = nullptr) {
    INPUT inputs[2];
    UINT count = 0;
    bool pressedControl = false;
    switch (action) {
    case KeyAction::none:
        return false;
    case KeyAction::controlDown:
        selfHealPhysicalLeftControl(chord);
        if (!control.press()) return false;
        pressedControl = true;
        inputs[count++] = keyInput(VK_LCONTROL, false);
        if (chord) {
            const bool hasShortScan = chord->scanCode != 0 && chord->scanCode <= 0xFFu;
            const bool isPause = chord->vkCode == VK_PAUSE;
            const bool isNumLock = chord->vkCode == VK_NUMLOCK;
            const bool isRightShift = chord->vkCode == VK_RSHIFT;
            // Windows layout tables (ausVK) mark VK_RSHIFT (0x36) and VK_NUMLOCK (0x45) with
            // KBDEXT even though neither has an 0xE0 entry in aE0VscToVk, while VK_PAUSE uses
            // an E1 scan sequence. Replaying VK_RSHIFT or VK_NUMLOCK with
            // KEYEVENTF_SCANCODE | KEYEVENTF_EXTENDEDKEY fails E0 lookup in SendInput:
            // - VK_RSHIFT replays via non-extended scan code (0x36, no KEYEVENTF_EXTENDEDKEY).
            // - VK_NUMLOCK replays via wVk (preserving wScan and KEYEVENTF_EXTENDEDKEY) so it
            //   avoids E0 scan lookup while keeping the extended flag (0xE045 vs Pause 0x0045).
            // - VK_PAUSE replays via wVk without KEYEVENTF_SCANCODE or KEYEVENTF_EXTENDEDKEY.
            const bool useScan = hasShortScan && !isPause && !isNumLock;
            auto replay = keyInput(useScan ? WORD{0} : static_cast<WORD>(chord->vkCode), false);
            if (useScan) {
                replay.ki.wScan = static_cast<WORD>(chord->scanCode);
                replay.ki.dwFlags = KEYEVENTF_SCANCODE;
            } else if (isNumLock && hasShortScan) {
                replay.ki.wScan = static_cast<WORD>(chord->scanCode);
            }
            if ((chord->flags & LLKHF_EXTENDED) && !isRightShift && !isPause) {
                replay.ki.dwFlags |= KEYEVENTF_EXTENDEDKEY;
            }
            inputs[count++] = replay;
        }
        break;
    case KeyAction::controlTap:
        selfHealPhysicalLeftControl();
        if (control.press()) {
            pressedControl = true;
            inputs[count++] = keyInput(VK_LCONTROL, false);
        }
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
        break;
    }
    const UINT sent = sendInput(count, inputs, sizeof(INPUT));
    if (sent != count) {
        if (sent == 0 && pressedControl) control.released();
        if (action == KeyAction::escape && sent == 1) escapeReleasePending = true;
        fail(L"Windows could not send a key. NoCaps is paused. Elevated apps and secure desktops are not supported.");
        return false;
    }
    if (action == KeyAction::controlUp || action == KeyAction::controlTap) control.released();
    if (action == KeyAction::escape) escapeReleasePending = false;
    return action == KeyAction::controlDown && chord != nullptr;
}

bool promotePending(const KBDLLHOOKSTRUCT* chord = nullptr) {
    if (!startSafetyTimer(fastSafetyInterval)) {
        behavior.reset();
        fail(L"Windows could not monitor the Caps Lock press safely.");
        return false;
    }
    return sendAction(behavior.promote(), chord);
}

constexpr bool isTrackedKey(DWORD vk) noexcept {
    return vk == VK_CAPITAL || vk == VK_LCONTROL || vk == VK_CONTROL;
}

bool interceptTrackedKey(const KBDLLHOOKSTRUCT& key, bool down) {
    if (key.dwExtraInfo == marker || (key.flags & LLKHF_INJECTED)) return false;
    const DWORD vk = key.vkCode;
    const bool caps = vk == VK_CAPITAL;
    const bool leftControl = !caps && isLeftControlKey(key);
    if (!acceptingInput) {
        capsDown = false;
        if (leftControl) control.physicalEvent(down, false);
        return false;
    }
    if (caps && down && capsDown) return true;
    if (caps || behavior.isPressed()) {
        const bool desktopInactive = !inputDesktopIsActive();
        if (desktopInactive || foregroundWindowIsElevated()) {
            if (!desktopInactive && !behavior.isPressed() && !control.syntheticLeftDown && !escapeReleasePending) {
                return false;
            }
            acceptingInput = false;
            capsDown = false;
            if (leftControl) control.physicalEvent(down, false);
            cancelPress(false);
            postMessage(window, refreshMessage, 0, 0);
            disarmMouseHookAsync();
            return false;
        }
    }
    if (leftControl && control.physicalEvent(down, behavior.isHoldingControl())) return true;

    if (caps) {
        // shortcut: hooks merge keyboards; overlapping Caps presses need a per-device driver.
        if (!down) {
            if (!capsDown && !behavior.isPressed()) return false;
            capsDown = false;
            KeyAction action;
            if (behavior.isPending()) {
                killTimer(window, holdTimer);
                action = behavior.release(tickCount());
            } else {
                action = behavior.release(0);
            }
            sendAction(action);
            updateSafetyTimer();
            disarmMouseHookAsync();
        } else {
            // Pass through when Caps Lock is toggled on or already physically down from an earlier
            // un-intercepted press (e.g., turning Caps Lock off or holding across elevated focus),
            // so hardware autorepeat cannot start a fresh press or swallow the matching key-up.
            if ((getKeyState(VK_CAPITAL) & 1) || (getAsyncKeyState(VK_CAPITAL) & 0x8000)) {
                capsDown = false;
                cancelPress(false);
                disarmMouseHookAsync();
                return false;
            }
            capsDown = true;
            behavior.press(tickCount());
            if (!setTimer(window, holdTimer, static_cast<UINT>(KeyBehavior::holdDelay), nullptr)) {
                behavior.reset();
                capsDown = false;
                fail(L"Windows could not monitor the Caps Lock press safely.");
            } else {
                ++pendingGeneration;
                postMessage(window, armMouseHookMessage, static_cast<WPARAM>(pendingGeneration), 0);
            }
        }
        return true;
    }
    if (down && behavior.isPending()) {
        // Ignore hardware autorepeat of keys already physically held down.
        if (vk > 0u && vk <= 0xFFu && (getAsyncKeyState(static_cast<int>(vk)) & 0x8000)) return false;
        killTimer(window, holdTimer);
        const bool consumed = promotePending(&key);
        disarmMouseHookAsync();
        return consumed;
    }
    return false;
}

#ifdef NOCAPS_CHECKS
bool interceptKey(const KBDLLHOOKSTRUCT& key, bool down) {
    if (!(down && behavior.isPending()) && !isTrackedKey(key.vkCode)) return false;
    return interceptTrackedKey(key, down);
}
#endif

NOCAPS_NOINLINE LRESULT keyboardHookSlow(WPARAM message, LPARAM data) {
    const auto& key = *reinterpret_cast<const KBDLLHOOKSTRUCT*>(data);
    if (interceptTrackedKey(key, message == WM_KEYDOWN || message == WM_SYSKEYDOWN)) return 1;
    return callNextHookEx(nullptr, HC_ACTION, message, data);
}

LRESULT CALLBACK keyboardHook(int code, WPARAM message, LPARAM data) {
    if (code == HC_ACTION) {
        const auto& key = *reinterpret_cast<const KBDLLHOOKSTRUCT*>(data);
        if ((behavior.isPending() && (message == WM_KEYDOWN || message == WM_SYSKEYDOWN))
            || isTrackedKey(key.vkCode)) {
            return keyboardHookSlow(message, data);
        }
    }
    return callNextHookEx(nullptr, code, message, data);
}

constexpr bool isMouseChordMessage(WPARAM message) noexcept {
    switch (message) {
    case WM_LBUTTONDOWN:
    case WM_RBUTTONDOWN:
    case WM_MBUTTONDOWN:
    case WM_XBUTTONDOWN:
    case WM_MOUSEWHEEL:
    case WM_MOUSEHWHEEL:
        return true;
    default:
        return false;
    }
}

NOCAPS_NOINLINE void handleMouseChord(LPARAM data) {
    if (!data) return;
    const auto& mouse = *reinterpret_cast<const MSLLHOOKSTRUCT*>(data);
    if (mouse.flags & LLMHF_INJECTED) return;
    if (!acceptingInput || !behavior.isPending()) return;
    if (!inputDesktopIsActive() || foregroundWindowIsElevated()) {
        acceptingInput = false;
        capsDown = false;
        cancelPress(false);
        postMessage(window, refreshMessage, 0, 0);
        disarmMouseHookAsync();
        return;
    }
    killTimer(window, holdTimer);
    promotePending();
    disarmMouseHookAsync();
}

LRESULT CALLBACK mouseHookProc(int code, WPARAM message, LPARAM data) {
    if (code == HC_ACTION && message != WM_MOUSEMOVE && isMouseChordMessage(message)) {
        handleMouseChord(data);
    }
    return callNextHookEx(nullptr, code, message, data);
}

bool launchesAtLogin(const LaunchCommand& command) {
    if (!command.data()) return false;
    const DWORD expectedBytes = command.byteLength();
    wchar_t value[MAX_PATH + 3];
    DWORD bytes = sizeof(value);
    const LSTATUS result = regGetValue(HKEY_CURRENT_USER, loginKey, L"NoCaps", RRF_RT_REG_SZ,
                                       nullptr, value, &bytes);
    if (result == ERROR_SUCCESS) {
        return bytes >= static_cast<DWORD>(sizeof(wchar_t))
            && wideStringsEqualIgnoreCase(value, command.data());
    }
    if (result != ERROR_MORE_DATA || bytes < expectedBytes
        || bytes > (modulePathCapacity + 3) * static_cast<DWORD>(sizeof(wchar_t))) {
        return false;
    }

    const DWORD capacity = bytes + static_cast<DWORD>(sizeof(wchar_t));
    HeapBuffer longValue(capacity);
    if (!longValue) return false;
    bytes = capacity;
    return regGetValue(HKEY_CURRENT_USER, loginKey, L"NoCaps", RRF_RT_REG_SZ,
                       nullptr, longValue.get(), &bytes) == ERROR_SUCCESS
        && bytes >= static_cast<DWORD>(sizeof(wchar_t))
        && wideStringsEqualIgnoreCase(longValue.get(), command.data());
}

bool toggleLogin() {
    LSTATUS result = ERROR_OUTOFMEMORY;
    {
        LaunchCommand command;
        if (command.load()) {
            result = launchesAtLogin(command)
                ? regDeleteKeyValue(HKEY_CURRENT_USER, loginKey, L"NoCaps")
                : regSetKeyValue(HKEY_CURRENT_USER, loginKey, L"NoCaps", REG_SZ, command.data(),
                                 command.byteLength());
        }
    }
    const bool failed = result != ERROR_SUCCESS;
    if (failed) showWarning(window, L"Could not change Launch at Login.");
    refresh();
    return !failed;
}

const wchar_t* trayStatusText() noexcept {
    if (lastError) return L"Needs attention";
    if (!acceptingInput) {
        if (control.syntheticLeftDown) return L"Waiting to release Control";
        if (escapeReleasePending) return L"Waiting to release Escape";
    }
    if (!enabled) return L"Paused";
    if (!sessionNotificationRegistered) return L"Waiting for your session";
    return acceptingInput ? L"Active" : L"Waiting for your desktop";
}

bool trayShowsActiveIcon() noexcept {
    return enabled && sessionNotificationRegistered && acceptingInput && !lastError;
}

HICON currentTrayIcon() noexcept {
    if (trayShowsActiveIcon()) return activeIcon;
    return pausedIcon ? pausedIcon : activeIcon;
}

NOTIFYICONDATAW trayIcon(HWND owner) noexcept {
    NOTIFYICONDATAW tray{};
    tray.cbSize = sizeof(tray);
    tray.hWnd = owner;
    tray.uID = 1;
    return tray;
}

void resetTrayState() noexcept {
    trayRegistered = false;
    lastTrayTip[0] = L'\0';
    lastTrayIcon = nullptr;
}

bool reloadTrayIcons(UINT dpi, HINSTANCE instance = nullptr, bool force = false) {
    if (!force && dpi && activeIcon && dpi == iconDpi) return true;
    int width = 0;
    int height = 0;
    trayIconSize(dpi, width, height);
    if (!instance) instance = GetModuleHandleW(nullptr);
    HICON nextActive = loadTrayIconResource(instance, activeIconResource, width, height);
    if (!nextActive) return false;
    HICON nextPaused = loadTrayIconResource(instance, pausedIconResource, width, height);
    if (nextPaused == nextActive) nextPaused = nullptr;
    HICON previousActive = activeIcon;
    HICON previousPaused = pausedIcon;
    activeIcon = nextActive;
    pausedIcon = nextPaused;
    iconDpi = dpi;
    if (trayRegistered) {
        auto tray = trayIcon(window);
        tray.uFlags = NIF_ICON | NIF_SHOWTIP;
        tray.hIcon = currentTrayIcon();
        if (shellNotifyIcon(NIM_MODIFY, &tray) != FALSE) {
            lastTrayIcon = tray.hIcon;
        } else {
            resetTrayState();
            updateSafetyTimer();
        }
    }
    if (previousActive) destroyIcon(previousActive);
    if (previousPaused && previousPaused != previousActive) destroyIcon(previousPaused);
    return true;
}

template <std::size_t Capacity>
void formatTrayTip(wchar_t (&destination)[Capacity], const wchar_t* status,
                   const wchar_t* error = nullptr) noexcept {
    static_assert(Capacity > 0);
    if (error && *error) {
        copyWideString(destination, error);
        return;
    }
    std::size_t length = 0;
    auto append = [&](const wchar_t* text) noexcept {
        if (!text) return;
        while (*text && length + 1 < Capacity) destination[length++] = *text++;
    };
    append(appTitle);
    append(L" - ");
    append(status);
    destination[length] = L'\0';
}

void updateTray() {
    wchar_t tip[trayTipCapacity];
    formatTrayTip(tip, trayStatusText(), lastError);
    HICON desiredIcon = currentTrayIcon();
    const bool adding = !trayRegistered;
    const bool tipChanged = adding || !wideStringsEqual(lastTrayTip, tip);
    const bool iconChanged = adding || lastTrayIcon != desiredIcon;
    if (!tipChanged && !iconChanged) return;
    auto tray = trayIcon(window);
    if (adding) {
        tray.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
        tray.uCallbackMessage = trayMessage;
        tray.hIcon = desiredIcon;
        copyWideString(tray.szTip, tip);
    } else {
        tray.uFlags = NIF_SHOWTIP;
        if (tipChanged) {
            tray.uFlags |= NIF_TIP;
            copyWideString(tray.szTip, tip);
        }
        if (iconChanged) {
            tray.uFlags |= NIF_ICON;
            tray.hIcon = desiredIcon;
        }
    }
    bool notified = shellNotifyIcon(adding ? NIM_ADD : NIM_MODIFY, &tray) != FALSE;
    if (notified && adding) {
        tray.uVersion = NOTIFYICON_VERSION_4;
        if (shellNotifyIcon(NIM_SETVERSION, &tray) == FALSE) {
            auto remove = trayIcon(window);
            shellNotifyIcon(NIM_DELETE, &remove);
            notified = false;
        }
    }
    if (notified) {
        trayRegistered = true;
        copyWideString(lastTrayTip, tip);
        lastTrayIcon = desiredIcon;
    } else {
        resetTrayState();
    }
}

bool stopHook() {
    acceptingInput = false;
    capsDown = false;
    cancelPress();
    if (hook) unhookWindowsHookEx(hook);
    hook = nullptr;
    return !control.syntheticLeftDown && !escapeReleasePending;
}

void clearWtsApi() noexcept {
    wtsQuerySessionInformation = nullptr;
    wtsFreeMemory = nullptr;
    wtsRegisterSessionNotification = nullptr;
    wtsUnRegisterSessionNotification = nullptr;
}

void unloadWtsApi() noexcept {
    clearWtsApi();
    if (wtsModule) {
        freeLibrary(wtsModule);
        wtsModule = nullptr;
    }
}

bool ensureWtsApi() noexcept {
    if (wtsModule && wtsQuerySessionInformation && wtsFreeMemory
        && wtsRegisterSessionNotification && wtsUnRegisterSessionNotification) {
        return true;
    }
    if (wtsModule) unloadWtsApi();
    // wtsapi32.dll is not a KnownDLL; load strictly from System32 to block DLL planting.
    const HMODULE module = loadLibraryEx(L"wtsapi32.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!module) {
        clearWtsApi();
        return false;
    }
    const auto query = loadModuleProc<decltype(wtsQuerySessionInformation)>(module, "WTSQuerySessionInformationW");
    const auto freeMem = query ? loadModuleProc<decltype(wtsFreeMemory)>(module, "WTSFreeMemory") : nullptr;
    const auto reg = freeMem
        ? loadModuleProc<decltype(wtsRegisterSessionNotification)>(module, "WTSRegisterSessionNotification")
        : nullptr;
    const auto unreg = reg
        ? loadModuleProc<decltype(wtsUnRegisterSessionNotification)>(module, "WTSUnRegisterSessionNotification")
        : nullptr;
    if (!query || !freeMem || !reg || !unreg) {
        clearWtsApi();
        freeLibrary(module);
        return false;
    }
    wtsModule = module;
    wtsQuerySessionInformation = query;
    wtsFreeMemory = freeMem;
    wtsRegisterSessionNotification = reg;
    wtsUnRegisterSessionNotification = unreg;
    return true;
}

bool querySessionIsActive() noexcept {
    if (!wtsQuerySessionInformation || !wtsFreeMemory) return false;
    LPWSTR sessionData = nullptr;
    DWORD sessionBytes = 0;
    const bool active = wtsQuerySessionInformation(WTS_CURRENT_SERVER_HANDLE, WTS_CURRENT_SESSION,
                                                   WTSConnectState, &sessionData, &sessionBytes) != FALSE
        && sessionData != nullptr
        && sessionBytes >= sizeof(WTS_CONNECTSTATE_CLASS)
        && *reinterpret_cast<const WTS_CONNECTSTATE_CLASS*>(sessionData) == WTSActive;
    if (sessionData) wtsFreeMemory(sessionData);
    return active;
}

bool ensureSessionMonitoring(HWND handle) noexcept {
    if (sessionNotificationRegistered) return true;
    if (!handle || !ensureWtsApi()
        || wtsRegisterSessionNotification(handle, NOTIFY_FOR_THIS_SESSION) == FALSE) {
        sessionActive = false;
        return false;
    }
    sessionNotificationRegistered = true;
    sessionActive = querySessionIsActive();
    return true;
}

void refresh(bool allowTrim) {
    if (enabled && !sleeping && !endingSession && !sessionNotificationRegistered && window) {
        ensureSessionMonitoring(window);
    }
    bool canRemap = enabled && sessionNotificationRegistered && sessionActive && !sleeping && !endingSession
        && inputDesktopIsActive();
    if (canRemap && (getKeyState(VK_CAPITAL) & 1)) {
        setFailure(capsLockOnError);
        canRemap = false;
    }
    const bool elevatedWhilePressed = canRemap && behavior.isPressed() && foregroundWindowIsElevated();
    bool keysReleased = true;
    if (!canRemap || !acceptingInput || elevatedWhilePressed) {
        keysReleased = stopHook();
    }
    // Finish pending releases and wait for Caps to come up before installing the hook.
    if (canRemap && !hook && !elevatedWhilePressed && keysReleased && releaseKeys()) {
        if (!(getAsyncKeyState(VK_CAPITAL) & 0x8000)) {
            capsDown = false;
            control.physicalLeftDown = (getAsyncKeyState(VK_LCONTROL) & 0x8000) != 0;
            hook = setWindowsHookEx(WH_KEYBOARD_LL, keyboardHook, GetModuleHandleW(nullptr), 0);
            if (!hook) setFailure(L"Windows could not start the keyboard listener.");
            acceptingInput = hook != nullptr;
        }
    }
    clearResolvedReleaseError();
    updateTray();
    if (const UINT interval = safetyTimerIntervalNeeded()) {
        if (!startSafetyTimer(interval) && enabled) {
            setFailure(L"Windows could not start the safety timer.");
            stopHook();
            updateTray();
            if (!safetyTimerIntervalNeeded()) {
                stopSafetyTimer();
                if (allowTrim && !acceptingInput && !hook) trimWorkingSet();
            }
        }
    } else {
        stopSafetyTimer();
        // Only trim during refresh when dormant (paused, locked, sleeping, or ending session)
        // so active hook pages are not evicted right before the next keystroke.
        if (allowTrim && !acceptingInput && !hook) trimWorkingSet();
    }
}

bool handleSessionChange(WPARAM event) {
    bool next = sessionActive;
    switch (event) {
    case WTS_SESSION_LOCK:
    case WTS_CONSOLE_DISCONNECT:
    case WTS_REMOTE_DISCONNECT:
    case WTS_SESSION_LOGOFF:
        next = false;
        break;
    case WTS_SESSION_UNLOCK:
    case WTS_CONSOLE_CONNECT:
    case WTS_REMOTE_CONNECT:
    case WTS_SESSION_LOGON:
        next = true;
        break;
    default:
        return false;
    }
    if (next == sessionActive) return false;
    sessionActive = next;
    refresh();
    return true;
}

bool handlePowerBroadcast(WPARAM event) {
    bool next = sleeping;
    if (event == PBT_APMSUSPEND) {
        next = true;
    } else if (event == PBT_APMRESUMEAUTOMATIC || event == PBT_APMRESUMESUSPEND) {
        next = false;
    } else {
        return false;
    }
    if (next == sleeping) return false;
    sleeping = next;
    refresh();
    return true;
}

bool registerPowerNotifications(HWND handle) noexcept {
    if (!handle || powerNotify) return powerNotify != nullptr;
    powerNotify = registerSuspendResumeNotification(handle, DEVICE_NOTIFY_WINDOW_HANDLE);
    return powerNotify != nullptr;
}

bool registerKeyboardNotifications(HWND handle) noexcept {
    if (!handle || deviceNotify) return deviceNotify != nullptr;
    DEV_BROADCAST_DEVICEINTERFACE_W filter{};
    filter.dbcc_size = static_cast<DWORD>(sizeof(filter));
    filter.dbcc_devicetype = DBT_DEVTYP_DEVICEINTERFACE;
    filter.dbcc_classguid = keyboardInterfaceGuid;
    deviceNotify = registerDeviceNotification(handle, &filter, DEVICE_NOTIFY_WINDOW_HANDLE);
    return deviceNotify != nullptr;
}

bool isKeyboardDeviceRemoval(WPARAM event, LPARAM data) noexcept {
    if (event == DBT_DEVICEREMOVECOMPLETE) {
        if (!data) return false;
        const auto* header = reinterpret_cast<const DEV_BROADCAST_HDR*>(data);
        if (header->dbch_size < offsetof(DEV_BROADCAST_DEVICEINTERFACE_W, dbcc_classguid) + sizeof(GUID)
            || header->dbch_devicetype != DBT_DEVTYP_DEVICEINTERFACE) {
            return false;
        }
        const auto* device = reinterpret_cast<const DEV_BROADCAST_DEVICEINTERFACE_W*>(header);
        return guidsEqual(device->dbcc_classguid, keyboardInterfaceGuid);
    }
    return deviceNotify == nullptr && event == DBT_DEVNODES_CHANGED;
}

void handleClose(HWND handle) {
    stopHook();
    if (control.syntheticLeftDown || escapeReleasePending) {
        const bool controlPending = control.syntheticLeftDown;
        enabled = false;
        lastError = controlPending
            ? L"Control could not be released. Return to your normal desktop and try quitting again."
            : L"Escape could not be released. Return to your normal desktop and try quitting again.";
        releaseErrorPending = true;
        updateTray();
        updateSafetyTimer();
        if (modalUiOpen) {
            focusModalPopup();
            return;
        }
        const wchar_t* prompt = controlPending
            ? L"Control could not be released. Return to your normal desktop and try quitting again.\n\nQuit NoCaps anyway?"
            : L"Escape could not be released. Return to your normal desktop and try quitting again.\n\nQuit NoCaps anyway?";
        int choice = IDNO;
        {
            ScopedFlag guard(modalUiOpen);
            choice = messageBox(handle, prompt, L"NoCaps", MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2);
        }
        if (choice == IDYES) {
            destroyWindow(handle);
        } else if (!behavior.isPressed()) {
            trimWorkingSet();
        }
    } else {
        destroyWindow(handle);
    }
}

void showMenu(WPARAM anchor) {
    if (!inputDesktopIsActive()) return;
    if (modalUiOpen) {
        focusModalPopup();
        return;
    }
    HMENU menu = createPopupMenu();
    if (!menu) return;
    // Recover from a missed resume or session-activate broadcast when the user opens the tray menu.
    if (sleeping) sleeping = false;
    if (sessionNotificationRegistered && !sessionActive && querySessionIsActive()) sessionActive = true;
    if (!behavior.isPressed() && !capsDown
        && (enabled || hook || control.syntheticLeftDown || escapeReleasePending || releaseErrorPending
            || !trayRegistered)) {
        refresh(false);
    }
    bool atLogin = false;
    {
        LaunchCommand command;
        atLogin = command.load() && launchesAtLogin(command);
    }
    wchar_t header[trayTipCapacity];
    formatTrayTip(header, trayStatusText());
    appendMenu(menu, MF_STRING | MF_DISABLED | MF_GRAYED, 0, header);
    appendMenu(menu, MF_SEPARATOR, 0, nullptr);
    appendMenu(menu, MF_STRING | (enabled ? MF_CHECKED : 0), toggleCommand, L"&Enable NoCaps");
    appendMenu(menu, MF_STRING | (atLogin ? MF_CHECKED : 0), loginCommand, L"&Launch at Login");
    if (lastError) appendMenu(menu, MF_STRING, errorCommand, L"&Show Error...");
    appendMenu(menu, MF_SEPARATOR, 0, nullptr);
    appendMenu(menu, MF_STRING, quitCommand, L"&Quit NoCaps");
    POINT point{};
    if (anchor != 0) {
        point.x = static_cast<short>(LOWORD(anchor));
        point.y = static_cast<short>(HIWORD(anchor));
    } else {
        getCursorPos(&point);
    }
    UINT command = 0;
    {
        ScopedFlag guard(modalUiOpen);
        setForegroundWindow(window);
        command = static_cast<UINT>(trackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON,
                                                   point.x, point.y, 0, window, nullptr));
    }
    destroyMenu(menu);
    postMessage(window, WM_NULL, 0, 0);
    if (command) {
        postMessage(window, WM_COMMAND, command, 0);
    } else if (!behavior.isPressed()) {
        trimWorkingSet();
    }
}

LRESULT CALLBACK windowProcedure(HWND handle, UINT message, WPARAM wParam, LPARAM lParam) {
    if (taskbarCreated && message == taskbarCreated) {
        resetTrayState();
        reloadTrayIcons(windowDpi(handle), nullptr, true);
        refresh();
        return 0;
    }
    switch (message) {
    case trayMessage: {
        const WORD event = LOWORD(lParam);
        if (event == WM_CONTEXTMENU || event == NIN_SELECT || event == NIN_KEYSELECT) {
            showMenu(wParam);
        }
        return 0;
    }
    case refreshMessage:
        // A round trip to another desktop can finish before this message arrives.
        // Drop the old press and resample physical Control even if our desktop is active again.
        acceptingInput = false;
        refresh();
        return 0;
    case reopenMessage:
        if (!inputDesktopIsActive()) return 0;
        if (modalUiOpen) {
            focusModalPopup();
        } else {
            showMenu(0);
        }
        return 0;
    case armMouseHookMessage:
        if (acceptingInput && behavior.isPending()
            && wParam == static_cast<WPARAM>(pendingGeneration) && !mouseHook) {
            mouseHook = setWindowsHookEx(WH_MOUSE_LL, mouseHookProc, GetModuleHandleW(nullptr), 0);
        }
        return 0;
    case disarmMouseHookMessage:
        if (!behavior.isPending() || !acceptingInput) stopMouseHook();
        return 0;
    case WM_DPICHANGED:
        if (const UINT dpi = LOWORD(wParam)) reloadTrayIcons(dpi);
        return 0;
    case WM_DISPLAYCHANGE:
        reloadTrayIcons(windowDpi(handle));
        return 0;
    case WM_COMMAND:
        switch (LOWORD(wParam)) {
        case toggleCommand:
            enabled = !enabled;
            lastError = nullptr;
            releaseErrorPending = false;
            refresh();
            if (lastError) {
                showWarning(handle, lastError);
            } else if ((acceptingInput || safetyTimerRunning) && !behavior.isPressed()) {
                trimWorkingSet();
            }
            break;
        case loginCommand:
            if (toggleLogin() && (acceptingInput || safetyTimerRunning) && !behavior.isPressed()) {
                trimWorkingSet();
            }
            break;
        case errorCommand:
            showWarning(handle, lastError);
            break;
        case quitCommand:
            handleClose(handle);
            break;
        }
        return 0;
    case WM_TIMER:
        if (wParam == holdTimer) {
            killTimer(handle, holdTimer);
            stopMouseHook();
            if (!acceptingInput) {
                capsDown = false;
                cancelPress();
                if (clearResolvedReleaseError()) updateTray();
            } else if (!behavior.isPending()) {
                return 0;
            } else if (!inputDesktopIsActive() || foregroundWindowIsElevated()) {
                acceptingInput = false;
                capsDown = false;
                cancelPress();
                postMessage(handle, refreshMessage, 0, 0);
            } else {
                promotePending();
            }
        } else if (wParam == safetyTimer) {
            refresh();
        }
        return 0;
    case WM_WTSSESSION_CHANGE:
        handleSessionChange(wParam);
        return 0;
    case WM_POWERBROADCAST:
        handlePowerBroadcast(wParam);
        return TRUE;
    case WM_DEVICECHANGE:
        if (isKeyboardDeviceRemoval(wParam, lParam)) {
            cancelPress();
            capsDown = false;
            if (!control.syntheticLeftDown) {
                control.physicalLeftDown = (getAsyncKeyState(VK_LCONTROL) & 0x8000) != 0;
            }
            if (clearResolvedReleaseError() || !acceptingInput) updateTray();
        }
        return TRUE;
    case WM_QUERYENDSESSION:
        endingSession = true;
        stopHook();
        return TRUE;
    case WM_ENDSESSION:
        if (wParam) {
            endingSession = true;
            destroyWindow(handle);
        } else {
            endingSession = false;
            refresh();
        }
        return 0;
    case WM_CLOSE:
        handleClose(handle);
        return 0;
    case WM_DESTROY: {
        stopHook();
        if (desktopHook) unhookWinEvent(desktopHook);
        desktopHook = nullptr;
        if (foregroundHook) unhookWinEvent(foregroundHook);
        foregroundHook = nullptr;
        if (powerNotify) {
            unregisterSuspendResumeNotification(powerNotify);
            powerNotify = nullptr;
        }
        if (deviceNotify) {
            unregisterDeviceNotification(deviceNotify);
            deviceNotify = nullptr;
        }
        stopSafetyTimer();
        if (sessionNotificationRegistered) {
            if (wtsUnRegisterSessionNotification) wtsUnRegisterSessionNotification(handle);
            sessionNotificationRegistered = false;
        }
        unloadWtsApi();
        auto tray = trayIcon(handle);
        shellNotifyIcon(NIM_DELETE, &tray);
        resetTrayState();
        destroyTrayIcons();
        postQuitMessage(0);
        return 0;
    }
    }
    return DefWindowProcW(handle, message, wParam, lParam);
}

int run(HINSTANCE instance) {
    WNDCLASSW type{};
    type.lpfnWndProc = windowProcedure;
    type.hInstance = instance;
    type.lpszClassName = windowClass;
    if (!RegisterClassW(&type)) return 1;
    window = CreateWindowExW(WS_EX_TOOLWINDOW, windowClass, L"NoCaps", WS_OVERLAPPED,
                             0, 0, 0, 0, nullptr, nullptr, instance, nullptr);
    const UINT initialDpi = window ? windowDpi(window) : 0;
    const bool haveIcons = window && reloadTrayIcons(initialDpi, instance, true);
    if (!window || !haveIcons) {
        enabled = false;
        messageBox(nullptr, L"Windows could not create the NoCaps tray app.", L"NoCaps", MB_OK | MB_ICONERROR);
        if (window) destroyWindow(window);
        return 1;
    }
    taskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
    ensureSessionMonitoring(window);
    desktopHook = SetWinEventHook(EVENT_SYSTEM_DESKTOPSWITCH, EVENT_SYSTEM_DESKTOPSWITCH, nullptr,
                                  desktopSwitched, 0, 0, WINEVENT_OUTOFCONTEXT);
    foregroundHook = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, nullptr,
                                     foregroundChanged, 0, 0, WINEVENT_OUTOFCONTEXT);
    registerPowerNotifications(window);
    registerKeyboardNotifications(window);
    refresh();
    if ((acceptingInput || safetyTimerRunning) && !behavior.isPressed()) trimWorkingSet();
    MSG message{};
    int result = 0;
    while ((result = static_cast<int>(GetMessageW(&message, nullptr, 0, 0))) > 0) {
        DispatchMessageW(&message);
    }
    if (result == -1 && IsWindow(window)) DestroyWindow(window);
    return result == -1 ? 1 : 0;
}

bool signalExistingInstance() {
    HWND existing = findWindow(windowClass, nullptr);
    if (!existing) return false;
    DWORD processId = 0;
    if (getWindowThreadProcessId(existing, &processId) && processId) {
        allowSetForegroundWindow(processId);
    }
    return postMessage(existing, reopenMessage, 0, 0) != FALSE;
}
} // namespace

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, PWSTR, int) {
    SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32);
    HANDLE singleton = CreateMutexW(nullptr, FALSE, L"Local\\NoCaps.Native.Windows");
    if (!singleton) return 1;
    int result = 0;
    if (GetLastError() == ERROR_ALREADY_EXISTS) {
        signalExistingInstance();
    } else {
        result = run(instance);
    }
    CloseHandle(singleton);
    return result;
}

#if defined(_MSC_VER) && !defined(NOCAPS_CHECKS) && defined(NOCAPS_NO_CRT)
// Release builds link with /NODEFAULTLIB /ENTRY:NoCapsEntry, so CRT global constructors
// (.CRT$XCU) and atexit handlers do not run. Keep all globals constant-initialized and
// trivially destructible.
extern "C" void __cdecl __security_init_cookie(void);

namespace {
NOCAPS_NOINLINE UINT runNoCapsProcess() {
    return static_cast<UINT>(wWinMain(GetModuleHandleW(nullptr), nullptr, nullptr, SW_SHOWDEFAULT));
}
} // namespace

extern "C" void WINAPI NoCapsEntry(void) {
    __security_init_cookie();
    ExitProcess(runNoCapsProcess());
}
#endif

#ifdef NOCAPS_CHECKS
#include "RemapperChecks.h"
#endif
