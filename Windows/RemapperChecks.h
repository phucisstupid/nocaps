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
std::vector<HWND> postedWindows;
std::vector<UINT> postedMessages;
std::vector<WPARAM> postedWParams;
std::vector<LPARAM> postedLParams;
bool postMessageSucceeds = true;
ULONGLONG fakeTicks = 1000;
int openDesktopCalls = 0, closeDesktopCalls = 0, threadDesktopQueries = 0;
bool openDesktopSucceeds = true;
std::wstring fakeInputDesktop = L"Default", fakeThreadDesktop = L"Default";
struct TrayCall { DWORD message; UINT flags; UINT version; HICON icon; std::wstring tip; };
std::vector<TrayCall> trayCalls;
bool traySucceeds = true;
bool traySetVersionSucceeds = true;
int hookInstalls = 0, hookUninstalls = 0, nextHookCalls = 0;
bool hookInstallSucceeds = true;
int mouseHookInstalls = 0, mouseHookUninstalls = 0;
bool mouseHookInstallSucceeds = true;
bool inMouseHookCallback = false;
bool inKeyboardHookCallback = false;
int syncMouseUnhooksInCallback = 0;
std::size_t capturedInputsAtNextHook = 0;
SHORT fakeAsyncKeyStates[256]{};
int asyncKeyStateCalls = 0;
SHORT& fakeAsyncCapsState = fakeAsyncKeyStates[VK_CAPITAL];
SHORT& fakeAsyncLeftControlState = fakeAsyncKeyStates[VK_LCONTROL];
SHORT fakeCapsKeyState = 0;
int messageBoxCalls = 0, destroyWindowCalls = 0;
std::wstring lastMessageBoxText;
UINT lastMessageBoxFlags = 0;
int fakeMessageBoxResult = IDOK;
void (*onMessageBox)() = nullptr;
bool loadImageSucceeds = true;
bool loadPausedImageSucceeds = true;
int loadImageCalls = 0, destroyIconCalls = 0;
int lastIconWidth = 0, lastIconHeight = 0;
std::vector<WORD> loadedIconResources;
std::vector<HICON> destroyedIcons;
std::uintptr_t nextFakeIconId = 100;
std::wstring fakeModulePath = L"C:\\Program Files\\NoCaps\\NoCaps.exe";
bool modulePathSucceeds = true;
int modulePathCalls = 0;
bool fakeLoginValuePresent = false;
std::wstring fakeLoginValue;
LSTATUS regGetStatusOverride = ERROR_SUCCESS;
LSTATUS regSetStatus = ERROR_SUCCESS;
LSTATUS regDeleteStatus = ERROR_SUCCESS;
int regGetCalls = 0, regSetCalls = 0, regDeleteCalls = 0;
struct MenuItem { UINT flags; UINT_PTR id; std::wstring text; };
std::vector<MenuItem> menuItems;
bool createPopupMenuSucceeds = true;
int createMenuCalls = 0, destroyMenuCalls = 0, setForegroundCalls = 0, getLastActivePopupCalls = 0,
    getCursorPosCalls = 0, trackMenuCalls = 0;
HWND lastForegroundWindow = nullptr;
HWND lastActivePopupQuery = nullptr;
HWND fakeLastActivePopup = nullptr;
int findWindowCalls = 0, windowThreadProcessIdCalls = 0, allowForegroundCalls = 0;
std::wstring lastFindWindowClass;
bool lastFindWindowTitleNull = false;
HWND fakeFoundWindow = nullptr;
HWND lastPidQueryWindow = nullptr;
DWORD fakeExistingThreadId = 1;
DWORD fakeExistingProcessId = 4242;
DWORD lastAllowedProcessId = 0;
std::size_t postedCountAtAllowForeground = 0;
int windowDpiCalls = 0;
HWND lastWindowDpiHandle = nullptr;
UINT fakeWindowDpi = 96;
POINT fakeCursorPos{320, 240};
POINT lastTrackPoint{0, 0};
UINT lastTrackFlags = 0;
BOOL fakeTrackCommand = 0;
bool modalUiOpenDuringTrack = false;
void (*onTrackPopupMenu)() = nullptr;
int unhookWinEventCalls = 0, wtsUnregisterCalls = 0, postQuitMessageCalls = 0;
std::vector<HWINEVENTHOOK> unhookedWinEvents;
int lastQuitCode = -1;
HWND fakeForegroundWindow = nullptr;
DWORD fakeOwnProcessId = 1000;
DWORD fakeForegroundThreadId = 2;
DWORD fakeForegroundPid = 5000;
DWORD fakeLastError = ERROR_SUCCESS;
int getForegroundWindowCalls = 0, openProcessCalls = 0, openProcessTokenCalls = 0,
    ownTokenQueries = 0, foregroundTokenQueries = 0, getTokenInfoCalls = 0,
    closeHandleCalls = 0, openHandleBalance = 0;
bool openProcessSucceeds = true;
DWORD openProcessFailureError = ERROR_ACCESS_DENIED;
bool openOwnTokenSucceeds = true;
bool openForegroundTokenSucceeds = true;
DWORD openForegroundTokenFailureError = ERROR_ACCESS_DENIED;
bool getOwnIntegritySucceeds = true, getOwnUiAccessSucceeds = true;
bool getForegroundIntegritySucceeds = true, getForegroundUiAccessSucceeds = true;
DWORD fakeOwnIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
DWORD fakeOwnUiAccess = 0;
DWORD fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
DWORD fakeForegroundUiAccess = 0;
UCHAR fakeOwnSidSubAuthCount = 1, fakeForegroundSidSubAuthCount = 1;
bool fakeForegroundNullSid = false;
bool fakeForegroundNullSubAuthPtr = false;
bool fakeForegroundNullRidPtr = false;
DWORD fakeIntegrityBytesOverride = 0;
DWORD fakeUiAccessBytesOverride = 0;
bool powerNotifySucceeds = true;
int registerPowerCalls = 0, unregisterPowerCalls = 0;
HANDLE lastPowerRecipient = nullptr;
DWORD lastPowerFlags = 0;
bool deviceNotifySucceeds = true;
int registerDeviceCalls = 0, unregisterDeviceCalls = 0;
HANDLE lastDeviceRecipient = nullptr;
DWORD lastDeviceFlags = 0;
DEV_BROADCAST_DEVICEINTERFACE_W lastDeviceFilter{};
bool wtsQuerySucceeds = true;
WTS_CONNECTSTATE_CLASS fakeSessionState = WTSActive;
DWORD fakeSessionBytesOverride = sizeof(WTS_CONNECTSTATE_CLASS);
bool wtsQueryReturnsNullBuffer = false;
int wtsQueryCalls = 0, wtsFreeCalls = 0;
bool wtsRegisterSucceeds = true;
int wtsRegisterCalls = 0;
HWND lastWtsRegisterWindow = nullptr;
DWORD lastWtsRegisterFlags = 0;
HWND lastWtsUnregisterWindow = nullptr;
bool loadLibrarySucceeds = true;
int loadLibraryCalls = 0, getProcAddressCalls = 0, freeLibraryCalls = 0, openWtsModuleBalance = 0;
std::wstring lastLoadLibraryName;
DWORD lastLoadLibraryFlags = 0;
std::vector<std::string> getProcAddressNames;
std::string missingWtsProc;
HMODULE lastFreedModule = nullptr;
int wtsUnregisterCallsAtFreeLibrary = 0;

HDESK fakeInputDesk() { return reinterpret_cast<HDESK>(&fakeInputDesktop); }
HDESK fakeThreadDesk() { return reinterpret_cast<HDESK>(&fakeThreadDesktop); }
HWINEVENTHOOK fakeDesktopHook() { return reinterpret_cast<HWINEVENTHOOK>(&behavior); }
HWINEVENTHOOK fakeForegroundHook() { return reinterpret_cast<HWINEVENTHOOK>(&foregroundHook); }
HPOWERNOTIFY fakePowerNotify() { return reinterpret_cast<HPOWERNOTIFY>(&powerNotifySucceeds); }
HDEVNOTIFY fakeDeviceNotify() { return reinterpret_cast<HDEVNOTIFY>(&deviceNotifySucceeds); }
HMODULE fakeWtsModule() { return reinterpret_cast<HMODULE>(&wtsQuerySucceeds); }
HHOOK fakeKeyHook() { return reinterpret_cast<HHOOK>(&control); }
HHOOK fakeMouseHook() { return reinterpret_cast<HHOOK>(&mouseHook); }
HMENU fakeMenuHandle() { return reinterpret_cast<HMENU>(&menuItems); }
HWND fakeWindow() { return reinterpret_cast<HWND>(&window); }
HWND fakePopupWindow() { return reinterpret_cast<HWND>(&fakeLastActivePopup); }
HWND fakeForegroundHwnd() { return reinterpret_cast<HWND>(&fakeForegroundPid); }
HWND fakeSecondForegroundHwnd() { return reinterpret_cast<HWND>(&fakeForegroundThreadId); }
HANDLE fakeProcessHandle() { return reinterpret_cast<HANDLE>(&openProcessCalls); }
HANDLE fakeOwnTokenHandle() { return reinterpret_cast<HANDLE>(&ownTokenQueries); }
HANDLE fakeForegroundTokenHandle() { return reinterpret_cast<HANDLE>(&foregroundTokenQueries); }
PSID fakeOwnSid() { return reinterpret_cast<PSID>(&fakeOwnIntegrity); }
PSID fakeForegroundSid() { return reinterpret_cast<PSID>(&fakeForegroundIntegrity); }
WPARAM packAnchor(short x, short y) noexcept {
    return MAKEWPARAM(static_cast<WORD>(x), static_cast<WORD>(y));
}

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
BOOL WINAPI mockPostMessage(HWND target, UINT msg, WPARAM wParam, LPARAM lParam) {
    postedWindows.push_back(target);
    postedMessages.push_back(msg);
    postedWParams.push_back(wParam);
    postedLParams.push_back(lParam);
    return postMessageSucceeds ? TRUE : FALSE;
}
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
    assert((msg != NIM_ADD && msg != NIM_MODIFY) || (d->uFlags & NIF_SHOWTIP) != 0);
    trayCalls.push_back({msg, d->uFlags, d->uVersion, d->hIcon, d->szTip});
    if (msg == NIM_SETVERSION) return (traySucceeds && traySetVersionSucceeds) ? TRUE : FALSE;
    return traySucceeds ? TRUE : FALSE;
}
HHOOK WINAPI mockSetHook(int idHook, HOOKPROC proc, HINSTANCE, DWORD) {
    if (idHook == WH_KEYBOARD_LL) {
        assert(proc == keyboardHook);
        ++hookInstalls;
        return hookInstallSucceeds ? fakeKeyHook() : nullptr;
    }
    if (idHook == WH_MOUSE_LL) {
        assert(proc == mouseHookProc);
        ++mouseHookInstalls;
        return mouseHookInstallSucceeds ? fakeMouseHook() : nullptr;
    }
    assert(false);
    return nullptr;
}
BOOL WINAPI mockUnhook(HHOOK h) {
    if (h == fakeKeyHook()) {
        ++hookUninstalls;
        return TRUE;
    }
    if (h == fakeMouseHook()) {
        if (inMouseHookCallback || inKeyboardHookCallback) ++syncMouseUnhooksInCallback;
        ++mouseHookUninstalls;
        return TRUE;
    }
    assert(false);
    return FALSE;
}
SHORT WINAPI mockAsyncKeyState(int vk) {
    assert(vk > 0 && vk <= 0xFF);
    ++asyncKeyStateCalls;
    return fakeAsyncKeyStates[vk];
}
SHORT WINAPI mockGetKeyState(int vk) { return vk == VK_CAPITAL ? fakeCapsKeyState : 0; }
LRESULT WINAPI mockNextHook(HHOOK, int, WPARAM, LPARAM) {
    ++nextHookCalls;
    capturedInputsAtNextHook = capturedInputs.size();
    return 0;
}
int WINAPI mockMessageBox(HWND, LPCWSTR text, LPCWSTR, UINT flags) {
    ++messageBoxCalls;
    lastMessageBoxText = text ? text : L"";
    lastMessageBoxFlags = flags;
    if (onMessageBox) onMessageBox();
    return fakeMessageBoxResult;
}
BOOL WINAPI mockDestroyWindow(HWND) { ++destroyWindowCalls; return TRUE; }
HANDLE WINAPI mockLoadImage(HINSTANCE, LPCWSTR name, UINT type, int cx, int cy, UINT flags) {
    assert(type == IMAGE_ICON && flags == LR_DEFAULTCOLOR);
    const auto resourceId = reinterpret_cast<std::uintptr_t>(name);
    assert(resourceId == activeIconResource || resourceId == pausedIconResource);
    ++loadImageCalls;
    loadedIconResources.push_back(static_cast<WORD>(resourceId));
    lastIconWidth = cx;
    lastIconHeight = cy;
    if (resourceId == activeIconResource && !loadImageSucceeds) return nullptr;
    if (resourceId == pausedIconResource && !loadPausedImageSucceeds) return nullptr;
    return reinterpret_cast<HANDLE>(++nextFakeIconId);
}
BOOL WINAPI mockDestroyIcon(HICON handle) {
    ++destroyIconCalls;
    destroyedIcons.push_back(handle);
    return TRUE;
}
DWORD WINAPI mockGetModuleFileName(HMODULE module, LPWSTR buffer, DWORD size) {
    assert(module == nullptr);
    ++modulePathCalls;
    if (!modulePathSucceeds || size == 0 || fakeModulePath.empty()) return 0;
    if (fakeModulePath.size() >= size) {
        if (size > 1) std::memcpy(buffer, fakeModulePath.c_str(), (size - 1) * sizeof(wchar_t));
        buffer[size - 1] = L'\0';
        return size;
    }
    std::memcpy(buffer, fakeModulePath.c_str(), (fakeModulePath.size() + 1) * sizeof(wchar_t));
    return static_cast<DWORD>(fakeModulePath.size());
}
LSTATUS WINAPI mockRegGetValue(HKEY key, LPCWSTR subKey, LPCWSTR value, DWORD flags,
                               LPDWORD type, PVOID data, LPDWORD bytes) {
    assert(key == HKEY_CURRENT_USER && subKey != nullptr && value != nullptr);
    assert(wideStringsEqual(subKey, loginKey) && wideStringsEqual(value, L"NoCaps"));
    assert(flags == static_cast<DWORD>(RRF_RT_REG_SZ) && type == nullptr && bytes != nullptr);
    ++regGetCalls;
    if (regGetStatusOverride != ERROR_SUCCESS) return regGetStatusOverride;
    if (!fakeLoginValuePresent) return ERROR_FILE_NOT_FOUND;
    const DWORD needed = static_cast<DWORD>((fakeLoginValue.size() + 1) * sizeof(wchar_t));
    if (*bytes < needed) {
        *bytes = needed;
        return ERROR_MORE_DATA;
    }
    if (data) std::memcpy(data, fakeLoginValue.c_str(), needed);
    *bytes = needed;
    return ERROR_SUCCESS;
}
LSTATUS WINAPI mockRegSetKeyValue(HKEY key, LPCWSTR subKey, LPCWSTR valueName, DWORD type,
                                  LPCVOID data, DWORD bytes) {
    assert(key == HKEY_CURRENT_USER && subKey != nullptr && valueName != nullptr);
    assert(wideStringsEqual(subKey, loginKey) && wideStringsEqual(valueName, L"NoCaps"));
    assert(type == REG_SZ && data != nullptr && bytes >= sizeof(wchar_t) && bytes % sizeof(wchar_t) == 0);
    ++regSetCalls;
    if (regSetStatus != ERROR_SUCCESS) return regSetStatus;
    const auto* text = static_cast<const wchar_t*>(data);
    const std::size_t chars = bytes / sizeof(wchar_t);
    assert(text[chars - 1] == L'\0');
    fakeLoginValue.assign(text, chars - 1);
    fakeLoginValuePresent = true;
    return ERROR_SUCCESS;
}
LSTATUS WINAPI mockRegDeleteKeyValue(HKEY key, LPCWSTR subKey, LPCWSTR valueName) {
    assert(key == HKEY_CURRENT_USER && subKey != nullptr && valueName != nullptr);
    assert(wideStringsEqual(subKey, loginKey) && wideStringsEqual(valueName, L"NoCaps"));
    ++regDeleteCalls;
    if (regDeleteStatus != ERROR_SUCCESS) return regDeleteStatus;
    fakeLoginValuePresent = false;
    fakeLoginValue.clear();
    return ERROR_SUCCESS;
}
HMENU WINAPI mockCreatePopupMenu() {
    ++createMenuCalls;
    if (!createPopupMenuSucceeds) return nullptr;
    menuItems.clear();
    return fakeMenuHandle();
}
BOOL WINAPI mockAppendMenu(HMENU menu, UINT flags, UINT_PTR itemId, LPCWSTR text) {
    assert(menu == fakeMenuHandle());
    menuItems.push_back({flags, itemId, text ? text : L""});
    return TRUE;
}
BOOL WINAPI mockSetForegroundWindow(HWND target) {
    assert(modalUiOpen);
    ++setForegroundCalls;
    lastForegroundWindow = target;
    return TRUE;
}
HWND WINAPI mockGetLastActivePopup(HWND owner) {
    ++getLastActivePopupCalls;
    lastActivePopupQuery = owner;
    return fakeLastActivePopup;
}
BOOL WINAPI mockTrackPopupMenu(HMENU menu, UINT flags, int x, int y, int reserved, HWND, const RECT* rect) {
    assert(menu == fakeMenuHandle() && reserved == 0 && rect == nullptr);
    ++trackMenuCalls;
    lastTrackFlags = flags;
    lastTrackPoint = {x, y};
    modalUiOpenDuringTrack = modalUiOpen;
    if (onTrackPopupMenu) onTrackPopupMenu();
    return fakeTrackCommand;
}
BOOL WINAPI mockDestroyMenu(HMENU menu) {
    assert(menu == fakeMenuHandle());
    ++destroyMenuCalls;
    return TRUE;
}
BOOL WINAPI mockGetCursorPos(LPPOINT point) {
    assert(point != nullptr);
    ++getCursorPosCalls;
    *point = fakeCursorPos;
    return TRUE;
}
HWND WINAPI mockFindWindow(LPCWSTR className, LPCWSTR windowName) {
    ++findWindowCalls;
    lastFindWindowClass = className ? className : L"";
    lastFindWindowTitleNull = windowName == nullptr;
    return fakeFoundWindow;
}
DWORD WINAPI mockGetWindowThreadProcessId(HWND target, LPDWORD processId) {
    ++windowThreadProcessIdCalls;
    lastPidQueryWindow = target;
    if (fakeForegroundWindow != nullptr && target == fakeForegroundWindow) {
        if (processId) *processId = fakeForegroundPid;
        return fakeForegroundThreadId;
    }
    if (processId) *processId = fakeExistingProcessId;
    return fakeExistingThreadId;
}
HWND WINAPI mockGetForegroundWindow() {
    ++getForegroundWindowCalls;
    return fakeForegroundWindow;
}
DWORD WINAPI mockGetCurrentProcessId() {
    return fakeOwnProcessId;
}
HANDLE WINAPI mockOpenProcess(DWORD access, BOOL inherit, DWORD pid) {
    assert(access == PROCESS_QUERY_LIMITED_INFORMATION && inherit == FALSE);
    assert(pid == fakeForegroundPid);
    ++openProcessCalls;
    if (!openProcessSucceeds) {
        fakeLastError = openProcessFailureError;
        return nullptr;
    }
    fakeLastError = ERROR_SUCCESS;
    ++openHandleBalance;
    return fakeProcessHandle();
}
BOOL WINAPI mockOpenProcessToken(HANDLE process, DWORD access, PHANDLE token) {
    assert(access == TOKEN_QUERY && token != nullptr);
    ++openProcessTokenCalls;
    if (process == GetCurrentProcess()) {
        ++ownTokenQueries;
        if (!openOwnTokenSucceeds) {
            fakeLastError = ERROR_ACCESS_DENIED;
            return FALSE;
        }
        *token = fakeOwnTokenHandle();
        ++openHandleBalance;
        return TRUE;
    }
    assert(process == fakeProcessHandle());
    ++foregroundTokenQueries;
    if (!openForegroundTokenSucceeds) {
        fakeLastError = openForegroundTokenFailureError;
        return FALSE;
    }
    *token = fakeForegroundTokenHandle();
    ++openHandleBalance;
    return TRUE;
}
BOOL WINAPI mockGetTokenInformation(HANDLE token, TOKEN_INFORMATION_CLASS infoClass,
                                    LPVOID info, DWORD length, PDWORD returnLength) {
    assert(returnLength != nullptr);
    ++getTokenInfoCalls;
    const bool isOwn = token == fakeOwnTokenHandle();
    assert(isOwn || token == fakeForegroundTokenHandle());
    if (infoClass == TokenIntegrityLevel) {
        if (isOwn ? !getOwnIntegritySucceeds : !getForegroundIntegritySucceeds) {
            fakeLastError = ERROR_INSUFFICIENT_BUFFER;
            return FALSE;
        }
        const DWORD needed = fakeIntegrityBytesOverride
            ? fakeIntegrityBytesOverride
            : static_cast<DWORD>(sizeof(TOKEN_MANDATORY_LABEL));
        *returnLength = needed;
        if (length < sizeof(TOKEN_MANDATORY_LABEL)) {
            fakeLastError = ERROR_INSUFFICIENT_BUFFER;
            return FALSE;
        }
        TOKEN_MANDATORY_LABEL label{};
        label.Label.Sid = isOwn ? fakeOwnSid() : (fakeForegroundNullSid ? nullptr : fakeForegroundSid());
        std::memcpy(info, &label, sizeof(label));
        return TRUE;
    }
    if (infoClass == TokenUIAccess) {
        if (isOwn ? !getOwnUiAccessSucceeds : !getForegroundUiAccessSucceeds) {
            fakeLastError = ERROR_ACCESS_DENIED;
            return FALSE;
        }
        const DWORD needed = fakeUiAccessBytesOverride
            ? fakeUiAccessBytesOverride
            : static_cast<DWORD>(sizeof(DWORD));
        *returnLength = needed;
        if (length < sizeof(DWORD)) {
            fakeLastError = ERROR_INSUFFICIENT_BUFFER;
            return FALSE;
        }
        const DWORD value = isOwn ? fakeOwnUiAccess : fakeForegroundUiAccess;
        std::memcpy(info, &value, sizeof(value));
        return TRUE;
    }
    assert(false);
    return FALSE;
}
PUCHAR WINAPI mockGetSidSubAuthorityCount(PSID sid) {
    if (sid == fakeOwnSid()) return &fakeOwnSidSubAuthCount;
    assert(sid == fakeForegroundSid());
    return fakeForegroundNullSubAuthPtr ? nullptr : &fakeForegroundSidSubAuthCount;
}
PDWORD WINAPI mockGetSidSubAuthority(PSID sid, DWORD index) {
    if (sid == fakeOwnSid()) {
        assert(index == static_cast<DWORD>(fakeOwnSidSubAuthCount - 1));
        return &fakeOwnIntegrity;
    }
    assert(sid == fakeForegroundSid());
    assert(index == static_cast<DWORD>(fakeForegroundSidSubAuthCount - 1));
    return fakeForegroundNullRidPtr ? nullptr : &fakeForegroundIntegrity;
}
BOOL WINAPI mockCloseHandle(HANDLE handle) {
    assert(handle == fakeProcessHandle() || handle == fakeOwnTokenHandle() || handle == fakeForegroundTokenHandle());
    ++closeHandleCalls;
    assert(openHandleBalance > 0);
    --openHandleBalance;
    return TRUE;
}
DWORD WINAPI mockGetLastError() {
    return fakeLastError;
}
BOOL WINAPI mockAllowSetForegroundWindow(DWORD processId) {
    ++allowForegroundCalls;
    lastAllowedProcessId = processId;
    postedCountAtAllowForeground = postedMessages.size();
    return TRUE;
}
UINT mockWindowDpi(HWND handle) noexcept {
    ++windowDpiCalls;
    lastWindowDpiHandle = handle;
    return handle ? fakeWindowDpi : 0;
}
BOOL WINAPI mockUnhookWinEvent(HWINEVENTHOOK handle) {
    assert(handle == fakeDesktopHook() || handle == fakeForegroundHook());
    ++unhookWinEventCalls;
    unhookedWinEvents.push_back(handle);
    return TRUE;
}
HPOWERNOTIFY WINAPI mockRegisterSuspendResumeNotification(HANDLE recipient, DWORD flags) {
    ++registerPowerCalls;
    lastPowerRecipient = recipient;
    lastPowerFlags = flags;
    return powerNotifySucceeds ? fakePowerNotify() : nullptr;
}
BOOL WINAPI mockUnregisterSuspendResumeNotification(HPOWERNOTIFY handle) {
    assert(handle == fakePowerNotify());
    ++unregisterPowerCalls;
    return TRUE;
}
HDEVNOTIFY WINAPI mockRegisterDeviceNotification(HANDLE recipient, LPVOID filter, DWORD flags) {
    assert(filter != nullptr);
    const auto* dev = static_cast<const DEV_BROADCAST_DEVICEINTERFACE_W*>(filter);
    assert(dev->dbcc_size == sizeof(DEV_BROADCAST_DEVICEINTERFACE_W));
    ++registerDeviceCalls;
    lastDeviceRecipient = recipient;
    lastDeviceFlags = flags;
    lastDeviceFilter = *dev;
    return deviceNotifySucceeds ? fakeDeviceNotify() : nullptr;
}
BOOL WINAPI mockUnregisterDeviceNotification(HDEVNOTIFY handle) {
    assert(handle == fakeDeviceNotify());
    ++unregisterDeviceCalls;
    return TRUE;
}
BOOL WINAPI mockWtsQuerySessionInformation(HANDLE server, DWORD sessionId, WTS_INFO_CLASS infoClass,
                                           LPWSTR* buffer, DWORD* bytes) {
    assert(server == WTS_CURRENT_SERVER_HANDLE && sessionId == WTS_CURRENT_SESSION && infoClass == WTSConnectState);
    assert(buffer != nullptr && bytes != nullptr);
    ++wtsQueryCalls;
    if (!wtsQuerySucceeds) {
        *buffer = nullptr;
        *bytes = 0;
        return FALSE;
    }
    *buffer = wtsQueryReturnsNullBuffer ? nullptr : reinterpret_cast<LPWSTR>(&fakeSessionState);
    *bytes = fakeSessionBytesOverride;
    return TRUE;
}
void WINAPI mockWtsFreeMemory(PVOID memory) {
    assert(memory == &fakeSessionState);
    ++wtsFreeCalls;
}
BOOL WINAPI mockWtsRegisterSessionNotification(HWND handle, DWORD flags) {
    ++wtsRegisterCalls;
    lastWtsRegisterWindow = handle;
    lastWtsRegisterFlags = flags;
    return wtsRegisterSucceeds ? TRUE : FALSE;
}
BOOL WINAPI mockWtsUnRegisterSessionNotification(HWND handle) {
    ++wtsUnregisterCalls;
    lastWtsUnregisterWindow = handle;
    return TRUE;
}
template <typename Source>
FARPROC toFarProc(Source fn) noexcept {
    static_assert(std::is_trivially_copyable_v<Source> && sizeof(Source) == sizeof(FARPROC));
    FARPROC proc = nullptr;
    std::memcpy(&proc, &fn, sizeof(FARPROC));
    return proc;
}
HMODULE WINAPI mockLoadLibraryEx(LPCWSTR fileName, HANDLE file, DWORD flags) {
    assert(fileName != nullptr && file == nullptr);
    ++loadLibraryCalls;
    lastLoadLibraryName = fileName;
    lastLoadLibraryFlags = flags;
    if (!loadLibrarySucceeds) return nullptr;
    ++openWtsModuleBalance;
    return fakeWtsModule();
}
FARPROC WINAPI mockGetProcAddress(HMODULE module, LPCSTR procName) {
    assert(module == fakeWtsModule() && procName != nullptr);
    ++getProcAddressCalls;
    getProcAddressNames.emplace_back(procName);
    if (!missingWtsProc.empty() && missingWtsProc == procName) return nullptr;
    if (std::strcmp(procName, "WTSQuerySessionInformationW") == 0) {
        return toFarProc(mockWtsQuerySessionInformation);
    }
    if (std::strcmp(procName, "WTSFreeMemory") == 0) {
        return toFarProc(mockWtsFreeMemory);
    }
    if (std::strcmp(procName, "WTSRegisterSessionNotification") == 0) {
        return toFarProc(mockWtsRegisterSessionNotification);
    }
    if (std::strcmp(procName, "WTSUnRegisterSessionNotification") == 0) {
        return toFarProc(mockWtsUnRegisterSessionNotification);
    }
    assert(false);
    return nullptr;
}
BOOL WINAPI mockFreeLibrary(HMODULE module) {
    assert(module == fakeWtsModule());
    assert(openWtsModuleBalance > 0);
    --openWtsModuleBalance;
    ++freeLibraryCalls;
    lastFreedModule = module;
    wtsUnregisterCallsAtFreeLibrary = wtsUnregisterCalls;
    return TRUE;
}
void WINAPI mockPostQuitMessage(int exitCode) {
    ++postQuitMessageCalls;
    lastQuitCode = exitCode;
}

void resetCheck() {
    behavior = KeyBehavior{};
    control = ControlState{};
    acceptingInput = enabled = sessionActive = sessionNotificationRegistered = true;
    sleeping = endingSession = modalUiOpen = capsDown = escapeReleasePending = safetyTimerRunning = false;
    safetyTimerInterval = 0;
    pendingGeneration = 0;
    lastError = nullptr;
    releaseErrorPending = false;
    trayRegistered = true;
    formatTrayTip(lastTrayTip, L"Active");
    lastTrayIcon = nullptr;
    window = nullptr;
    desktopHook = fakeDesktopHook();
    foregroundHook = fakeForegroundHook();
    powerNotify = fakePowerNotify();
    deviceNotify = fakeDeviceNotify();
    wtsModule = fakeWtsModule();
    wtsQuerySessionInformation = mockWtsQuerySessionInformation;
    wtsFreeMemory = mockWtsFreeMemory;
    wtsRegisterSessionNotification = mockWtsRegisterSessionNotification;
    wtsUnRegisterSessionNotification = mockWtsUnRegisterSessionNotification;
    hook = nullptr;
    mouseHook = nullptr;
    activeIcon = nullptr;
    pausedIcon = nullptr;
    iconDpi = 0;
    taskbarCreated = 0;
    threadDesktopNameBytes = 0;
    ownTokenInfoCached = false;
    ownIntegrityLevel = 0;
    ownUiAccess = false;
    capturedInputs.clear();
    acceptedCount = std::numeric_limits<UINT>::max();
    allowHoldTimer = allowSafetyTimer = true;
    holdTimerRunning = false;
    holdTimerKills = safetyTimerSets = safetyTimerKills = 0;
    lastSafetyInterval = 0;
    lastSafetyTolerance = 0;
    workingSetTrims = 0;
    postedWindows.clear();
    postedMessages.clear();
    postedWParams.clear();
    postedLParams.clear();
    postMessageSucceeds = true;
    fakeTicks = 1000;
    openDesktopCalls = closeDesktopCalls = threadDesktopQueries = 0;
    openDesktopSucceeds = traySucceeds = traySetVersionSucceeds = true;
    fakeInputDesktop = fakeThreadDesktop = L"Default";
    trayCalls.clear();
    hookInstalls = hookUninstalls = nextHookCalls = 0;
    hookInstallSucceeds = true;
    mouseHookInstalls = mouseHookUninstalls = 0;
    mouseHookInstallSucceeds = true;
    inMouseHookCallback = false;
    inKeyboardHookCallback = false;
    syncMouseUnhooksInCallback = 0;
    capturedInputsAtNextHook = 0;
    std::memset(fakeAsyncKeyStates, 0, sizeof(fakeAsyncKeyStates));
    asyncKeyStateCalls = 0;
    fakeCapsKeyState = 0;
    messageBoxCalls = destroyWindowCalls = 0;
    lastMessageBoxText.clear();
    lastMessageBoxFlags = 0;
    fakeMessageBoxResult = IDOK;
    onMessageBox = nullptr;
    loadImageSucceeds = true;
    loadPausedImageSucceeds = true;
    loadImageCalls = destroyIconCalls = 0;
    lastIconWidth = lastIconHeight = 0;
    loadedIconResources.clear();
    destroyedIcons.clear();
    nextFakeIconId = 100;
    fakeModulePath = L"C:\\Program Files\\NoCaps\\NoCaps.exe";
    modulePathSucceeds = true;
    modulePathCalls = 0;
    fakeLoginValuePresent = false;
    fakeLoginValue.clear();
    regGetStatusOverride = ERROR_SUCCESS;
    regSetStatus = ERROR_SUCCESS;
    regDeleteStatus = ERROR_SUCCESS;
    regGetCalls = regSetCalls = regDeleteCalls = 0;
    menuItems.clear();
    createPopupMenuSucceeds = true;
    createMenuCalls = destroyMenuCalls = setForegroundCalls = getLastActivePopupCalls = getCursorPosCalls =
        trackMenuCalls = 0;
    lastForegroundWindow = nullptr;
    lastActivePopupQuery = nullptr;
    fakeLastActivePopup = nullptr;
    findWindowCalls = windowThreadProcessIdCalls = allowForegroundCalls = 0;
    lastFindWindowClass.clear();
    lastFindWindowTitleNull = false;
    fakeFoundWindow = nullptr;
    lastPidQueryWindow = nullptr;
    fakeExistingThreadId = 1;
    fakeExistingProcessId = 4242;
    lastAllowedProcessId = 0;
    postedCountAtAllowForeground = 0;
    windowDpiCalls = 0;
    lastWindowDpiHandle = nullptr;
    fakeWindowDpi = 96;
    fakeCursorPos = {320, 240};
    lastTrackPoint = {0, 0};
    lastTrackFlags = 0;
    fakeTrackCommand = 0;
    modalUiOpenDuringTrack = false;
    onTrackPopupMenu = nullptr;
    unhookWinEventCalls = wtsUnregisterCalls = postQuitMessageCalls = 0;
    unhookedWinEvents.clear();
    lastQuitCode = -1;
    fakeForegroundWindow = nullptr;
    fakeOwnProcessId = 1000;
    fakeForegroundThreadId = 2;
    fakeForegroundPid = 5000;
    fakeLastError = ERROR_SUCCESS;
    getForegroundWindowCalls = openProcessCalls = openProcessTokenCalls = 0;
    ownTokenQueries = foregroundTokenQueries = getTokenInfoCalls = closeHandleCalls = openHandleBalance = 0;
    openProcessSucceeds = true;
    openProcessFailureError = ERROR_ACCESS_DENIED;
    openOwnTokenSucceeds = true;
    openForegroundTokenSucceeds = true;
    openForegroundTokenFailureError = ERROR_ACCESS_DENIED;
    getOwnIntegritySucceeds = getOwnUiAccessSucceeds = true;
    getForegroundIntegritySucceeds = getForegroundUiAccessSucceeds = true;
    fakeOwnIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    fakeOwnUiAccess = 0;
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    fakeForegroundUiAccess = 0;
    fakeOwnSidSubAuthCount = fakeForegroundSidSubAuthCount = 1;
    fakeForegroundNullSid = false;
    fakeForegroundNullSubAuthPtr = false;
    fakeForegroundNullRidPtr = false;
    fakeIntegrityBytesOverride = 0;
    fakeUiAccessBytesOverride = 0;
    powerNotifySucceeds = true;
    registerPowerCalls = unregisterPowerCalls = 0;
    lastPowerRecipient = nullptr;
    lastPowerFlags = 0;
    deviceNotifySucceeds = true;
    registerDeviceCalls = unregisterDeviceCalls = 0;
    lastDeviceRecipient = nullptr;
    lastDeviceFlags = 0;
    lastDeviceFilter = {};
    wtsQuerySucceeds = true;
    fakeSessionState = WTSActive;
    fakeSessionBytesOverride = sizeof(WTS_CONNECTSTATE_CLASS);
    wtsQueryReturnsNullBuffer = false;
    wtsQueryCalls = wtsFreeCalls = 0;
    wtsRegisterSucceeds = true;
    wtsRegisterCalls = 0;
    lastWtsRegisterWindow = nullptr;
    lastWtsRegisterFlags = 0;
    lastWtsUnregisterWindow = nullptr;
    loadLibrarySucceeds = true;
    loadLibraryCalls = getProcAddressCalls = freeLibraryCalls = 0;
    openWtsModuleBalance = 1;
    lastLoadLibraryName.clear();
    lastLoadLibraryFlags = 0;
    getProcAddressNames.clear();
    missingWtsProc.clear();
    lastFreedModule = nullptr;
    wtsUnregisterCallsAtFreeLibrary = 0;
}

void resetUnloadedWts() {
    wtsModule = nullptr;
    clearWtsApi();
    openWtsModuleBalance = 0;
}

void setAsyncKeyDown(DWORD vk, bool down) {
    assert(vk > 0u && vk <= 0xFFu);
    fakeAsyncKeyStates[vk] = down ? static_cast<SHORT>(0x8000) : SHORT{0};
}

KBDLLHOOKSTRUCT makeKey(DWORD vk, DWORD scan = 0, DWORD flags = 0, ULONG_PTR extra = 0) {
    KBDLLHOOKSTRUCT k{};
    k.vkCode = vk; k.scanCode = scan; k.flags = flags; k.dwExtraInfo = extra;
    return k;
}

MSLLHOOKSTRUCT makeMouse(DWORD flags = 0, DWORD mouseData = 0, ULONG_PTR extra = 0) {
    MSLLHOOKSTRUCT m{};
    m.mouseData = mouseData;
    m.flags = flags;
    m.dwExtraInfo = extra;
    return m;
}

LRESULT callMouseHook(int code, WPARAM msg, LPARAM data) {
    const int before = syncMouseUnhooksInCallback;
    inMouseHookCallback = true;
    const LRESULT result = mouseHookProc(code, msg, data);
    inMouseHookCallback = false;
    assert(syncMouseUnhooksInCallback == before);
    return result;
}

LRESULT callKeyboardHook(int code, WPARAM msg, LPARAM data) {
    const int before = syncMouseUnhooksInCallback;
    inKeyboardHookCallback = true;
    const LRESULT result = keyboardHook(code, msg, data);
    inKeyboardHookCallback = false;
    assert(syncMouseUnhooksInCallback == before);
    return result;
}

DEV_BROADCAST_DEVICEINTERFACE_W makeDeviceInterface(
    const GUID& guid, DWORD size = static_cast<DWORD>(sizeof(DEV_BROADCAST_DEVICEINTERFACE_W))) {
    DEV_BROADCAST_DEVICEINTERFACE_W dev{};
    dev.dbcc_size = size;
    dev.dbcc_devicetype = DBT_DEVTYP_DEVICEINTERFACE;
    dev.dbcc_classguid = guid;
    return dev;
}

void expectKey(const INPUT& input, WORD key, bool up, WORD scan) {
    assert(input.type == INPUT_KEYBOARD && input.ki.wVk == key && input.ki.wScan == scan);
    assert(input.ki.dwFlags == static_cast<DWORD>(up ? KEYEVENTF_KEYUP : 0) && input.ki.dwExtraInfo == marker);
}

void expectKey(const INPUT& input, WORD key, bool up) {
    const WORD expectedScan = key == VK_LCONTROL ? WORD{0x1D}
        : (key == VK_ESCAPE ? WORD{0x01} : WORD{0});
    expectKey(input, key, up, expectedScan);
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
    getModuleFileName = mockGetModuleFileName;
    regGetValue = mockRegGetValue;
    regSetKeyValue = mockRegSetKeyValue;
    regDeleteKeyValue = mockRegDeleteKeyValue;
    createPopupMenu = mockCreatePopupMenu;
    appendMenu = mockAppendMenu;
    trackPopupMenu = mockTrackPopupMenu;
    destroyMenu = mockDestroyMenu;
    setForegroundWindow = mockSetForegroundWindow;
    getLastActivePopup = mockGetLastActivePopup;
    getCursorPos = mockGetCursorPos;
    findWindow = mockFindWindow;
    getForegroundWindow = mockGetForegroundWindow;
    getCurrentProcessId = mockGetCurrentProcessId;
    getWindowThreadProcessId = mockGetWindowThreadProcessId;
    allowSetForegroundWindow = mockAllowSetForegroundWindow;
    openProcess = mockOpenProcess;
    openProcessToken = mockOpenProcessToken;
    getTokenInformation = mockGetTokenInformation;
    getSidSubAuthorityCount = mockGetSidSubAuthorityCount;
    getSidSubAuthority = mockGetSidSubAuthority;
    closeHandle = mockCloseHandle;
    getLastError = mockGetLastError;
    windowDpi = mockWindowDpi;
    unhookWinEvent = mockUnhookWinEvent;
    registerSuspendResumeNotification = mockRegisterSuspendResumeNotification;
    unregisterSuspendResumeNotification = mockUnregisterSuspendResumeNotification;
    registerDeviceNotification = mockRegisterDeviceNotification;
    unregisterDeviceNotification = mockUnregisterDeviceNotification;
    loadLibraryEx = mockLoadLibraryEx;
    getProcAddress = mockGetProcAddress;
    freeLibrary = mockFreeLibrary;
    postQuitMessage = mockPostQuitMessage;

    // 0. Synthetic PS/2 Set 1 hardware scan codes (wVk + wScan without KEYEVENTF_SCANCODE).
    expectKey(keyInput(VK_LCONTROL, false), VK_LCONTROL, false, 0x1D);
    expectKey(keyInput(VK_LCONTROL, true), VK_LCONTROL, true, 0x1D);
    expectKey(keyInput(VK_ESCAPE, false), VK_ESCAPE, false, 0x01);
    expectKey(keyInput(VK_ESCAPE, true), VK_ESCAPE, true, 0x01);
    expectKey(keyInput(VK_PAUSE, false), VK_PAUSE, false, 0);
    expectKey(keyInput(VK_RSHIFT, false), VK_RSHIFT, false, 0);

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
    resetTrayState();
    assert(safetyTimerIntervalNeeded() == slowSafetyInterval);
    trayRegistered = true;
    formatTrayTip(lastTrayTip, L"Active");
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

    // Hardware autorepeat of already-held keys during pending Caps Lock tap must not promote or drop Escape.
    auto checkHeldAutorepeatAllowsEscape = [&caps](const KBDLLHOOKSTRUCT& heldKey, WPARAM repeatMsg, SHORT asyncState) {
        resetCheck();
        assert(heldKey.vkCode > 0u && heldKey.vkCode <= 0xFFu);
        fakeAsyncKeyStates[heldKey.vkCode] = asyncState;
        assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
        assert(behavior.isPending() && capsDown && holdTimerRunning && !safetyTimerRunning);
        nextHookCalls = 0;
        asyncKeyStateCalls = 0;
        for (int i = 0; i < 3; ++i) {
            auto repeatKey = heldKey;
            assert(keyboardHook(HC_ACTION, repeatMsg, reinterpret_cast<LPARAM>(&repeatKey)) == 0);
        }
        assert(nextHookCalls == 3 && asyncKeyStateCalls == 3);
        assert(behavior.isPending() && holdTimerRunning && !safetyTimerRunning && capturedInputs.empty());
        fakeTicks = 1050;
        assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 1);
        assert(!behavior.isPressed() && !capsDown && !holdTimerRunning && !safetyTimerRunning);
        assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
        expectKey(capturedInputs[0][0], VK_ESCAPE, false);
        expectKey(capturedInputs[0][1], VK_ESCAPE, true);
    };
    checkHeldAutorepeatAllowsEscape(makeKey(VK_BACK, 0x0E), WM_KEYDOWN, static_cast<SHORT>(0x8000));
    checkHeldAutorepeatAllowsEscape(makeKey('J', 0x24), WM_KEYDOWN, static_cast<SHORT>(0x8001));
    checkHeldAutorepeatAllowsEscape(makeKey(VK_RIGHT, 0x4D, LLKHF_EXTENDED), WM_KEYDOWN, static_cast<SHORT>(0x8000));
    checkHeldAutorepeatAllowsEscape(makeKey(VK_LSHIFT, 0x2A), WM_KEYDOWN, static_cast<SHORT>(0x8000));
    checkHeldAutorepeatAllowsEscape(makeKey(VK_RSHIFT, 0x36, LLKHF_EXTENDED), WM_KEYDOWN, static_cast<SHORT>(0x8000));
    checkHeldAutorepeatAllowsEscape(makeKey(VK_LMENU, 0x38), WM_SYSKEYDOWN, static_cast<SHORT>(0x8000));

    // Held physical VK_LCONTROL autorepeating during pending Caps Lock tap preserves physicalLeftDown and emits Escape.
    resetCheck();
    auto heldLeftCtrl = makeKey(VK_LCONTROL, 0x1D);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&heldLeftCtrl)) == 0);
    assert(control.physicalLeftDown);
    setAsyncKeyDown(VK_LCONTROL, true);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(behavior.isPending() && holdTimerRunning && !safetyTimerRunning);
    nextHookCalls = 0;
    for (int i = 0; i < 3; ++i) {
        assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&heldLeftCtrl)) == 0);
    }
    assert(nextHookCalls == 3 && behavior.isPending() && holdTimerRunning && !safetyTimerRunning);
    assert(control.physicalLeftDown && !control.syntheticLeftDown && capturedInputs.empty());
    fakeTicks = 1040;
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(!behavior.isPressed() && !holdTimerRunning && control.physicalLeftDown && !control.syntheticLeftDown);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_ESCAPE, false);
    expectKey(capturedInputs[0][1], VK_ESCAPE, true);

    // Key previously pressed & released (LSB 0x0001 only, MSB 0x8000 clear) still promotes immediately on fresh press.
    resetCheck();
    fakeAsyncKeyStates['J'] = 0x0001;
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&keyJ)) == 1);
    assert(behavior.isHoldingControl() && !holdTimerRunning && safetyTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    assert(capturedInputs[0][1].ki.wScan == 0x24 && capturedInputs[0][1].ki.dwFlags == KEYEVENTF_SCANCODE);

    // Autorepeats AFTER promotion to holding Control take the fast path with zero GetAsyncKeyState/desktop overhead.
    setAsyncKeyDown('J', true);
    asyncKeyStateCalls = 0;
    nextHookCalls = 0;
    openDesktopCalls = 0;
    for (int i = 0; i < 5; ++i) {
        assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&keyJ)) == 0);
    }
    assert(nextHookCalls == 5 && asyncKeyStateCalls == 0 && openDesktopCalls == 0);
    assert(behavior.isHoldingControl() && control.syntheticLeftDown && capturedInputs.size() == 1);
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(!behavior.isPressed() && !control.syntheticLeftDown && !safetyTimerRunning && capturedInputs.size() == 2);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true);

    // Fresh non-held modifiers (VK_LSHIFT, VK_RSHIFT with LLKHF_EXTENDED) and fresh WM_SYSKEYDOWN chord promote immediately.
    resetCheck();
    auto leftShift = makeKey(VK_LSHIFT, 0x2A);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&leftShift)) == 1);
    assert(behavior.isHoldingControl() && !holdTimerRunning && safetyTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    assert(capturedInputs[0][1].ki.wVk == 0 && capturedInputs[0][1].ki.wScan == 0x2A
           && capturedInputs[0][1].ki.dwFlags == KEYEVENTF_SCANCODE && capturedInputs[0][1].ki.dwExtraInfo == marker);
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 1);

    // VK_RSHIFT carries KBDEXT in ausVK (so WH_KEYBOARD_LL sets LLKHF_EXTENDED), but 0x36 is a non-extended scan code.
    resetCheck();
    auto rightShift = makeKey(VK_RSHIFT, 0x36, LLKHF_EXTENDED);
    auto keyC = makeKey('C', 0x2E);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&rightShift)) == 1);
    assert(behavior.isHoldingControl() && !holdTimerRunning && safetyTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    assert(capturedInputs[0][1].type == INPUT_KEYBOARD && capturedInputs[0][1].ki.wVk == 0
           && capturedInputs[0][1].ki.wScan == 0x36 && capturedInputs[0][1].ki.dwFlags == KEYEVENTF_SCANCODE
           && capturedInputs[0][1].ki.dwExtraInfo == marker);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&keyC)) == 0);
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&keyC)) == 0);
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&rightShift)) == 0);
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(!behavior.isPressed() && !control.syntheticLeftDown && !safetyTimerRunning && capturedInputs.size() == 2);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true);

    resetCheck();
    auto leftAlt = makeKey(VK_LMENU, 0x38);
    auto keyF = makeKey('F', 0x21);
    setAsyncKeyDown(VK_LMENU, true);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(keyboardHook(HC_ACTION, WM_SYSKEYDOWN, reinterpret_cast<LPARAM>(&leftAlt)) == 0);
    assert(behavior.isPending() && holdTimerRunning && capturedInputs.empty());
    assert(keyboardHook(HC_ACTION, WM_SYSKEYDOWN, reinterpret_cast<LPARAM>(&keyF)) == 1);
    assert(behavior.isHoldingControl() && !holdTimerRunning && safetyTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    assert(capturedInputs[0][1].ki.wScan == 0x21 && capturedInputs[0][1].ki.dwFlags == KEYEVENTF_SCANCODE);
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 1);

    // Releasing a held key and pressing it freshly while Caps Lock is still pending promotes immediately.
    resetCheck();
    auto backKey = makeKey(VK_BACK, 0x0E);
    setAsyncKeyDown(VK_BACK, true);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&backKey)) == 0);
    assert(behavior.isPending() && holdTimerRunning && capturedInputs.empty());
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&backKey)) == 0);
    setAsyncKeyDown(VK_BACK, false);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&backKey)) == 1);
    assert(behavior.isHoldingControl() && !holdTimerRunning && safetyTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    assert(capturedInputs[0][1].ki.wScan == 0x0E && capturedInputs[0][1].ki.dwFlags == KEYEVENTF_SCANCODE);

    // Desktop switch arriving during a held-key autorepeat still cancels the pending press safely.
    resetCheck();
    setAsyncKeyDown(VK_BACK, true);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    fakeInputDesktop = L"Winlogon";
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&backKey)) == 0);
    assert(!acceptingInput && !behavior.isPressed() && !holdTimerRunning && capturedInputs.empty());
    assert(!postedMessages.empty() && postedMessages.back() == refreshMessage);

    // Out-of-range vkCode (0 and > 0xFF) skips GetAsyncKeyState cleanly and promotes without asserting.
    resetCheck();
    auto zeroVk = makeKey(0, 0x1E);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    asyncKeyStateCalls = 0;
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&zeroVk)) == 1);
    assert(asyncKeyStateCalls == 0 && behavior.isHoldingControl() && capturedInputs.size() == 1);

    resetCheck();
    auto overVk = makeKey(0x100, 0x1E);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    asyncKeyStateCalls = 0;
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&overVk)) == 1);
    assert(asyncKeyStateCalls == 0 && behavior.isHoldingControl() && capturedInputs.size() == 1);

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
    assert(capturedInputs[0][1].type == INPUT_KEYBOARD && capturedInputs[0][1].ki.wVk == 0
           && capturedInputs[0][1].ki.wScan == 0x4D
           && capturedInputs[0][1].ki.dwFlags == (KEYEVENTF_SCANCODE | KEYEVENTF_EXTENDEDKEY)
           && capturedInputs[0][1].ki.dwExtraInfo == marker);
    assert(interceptKey(caps, false) && !safetyTimerRunning && safetyTimerKills == 1);
    assert(capturedInputs.size() == 2 && capturedInputs[1].size() == 1);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true);

    // True E0-extended keys in aE0VscToVk (PrintScreen 0x37, Ctrl+Break 0x46) preserve KEYEVENTF_SCANCODE | KEYEVENTF_EXTENDEDKEY.
    resetCheck();
    assert(interceptKey(caps, true));
    auto printScreen = makeKey(VK_SNAPSHOT, 0x37, LLKHF_EXTENDED);
    assert(interceptKey(printScreen, true) && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    assert(capturedInputs[0][1].type == INPUT_KEYBOARD && capturedInputs[0][1].ki.wVk == 0
           && capturedInputs[0][1].ki.wScan == 0x37
           && capturedInputs[0][1].ki.dwFlags == (KEYEVENTF_SCANCODE | KEYEVENTF_EXTENDEDKEY)
           && capturedInputs[0][1].ki.dwExtraInfo == marker);

    resetCheck();
    assert(interceptKey(caps, true));
    auto ctrlBreak = makeKey(VK_CANCEL, 0x46, LLKHF_EXTENDED);
    assert(interceptKey(ctrlBreak, true) && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    assert(capturedInputs[0][1].type == INPUT_KEYBOARD && capturedInputs[0][1].ki.wVk == 0
           && capturedInputs[0][1].ki.wScan == 0x46
           && capturedInputs[0][1].ki.dwFlags == (KEYEVENTF_SCANCODE | KEYEVENTF_EXTENDEDKEY)
           && capturedInputs[0][1].ki.dwExtraInfo == marker);

    // VK_RSHIFT without a valid short scan code falls back to wVk without KEYEVENTF_EXTENDEDKEY.
    resetCheck();
    assert(interceptKey(caps, true));
    auto rightShiftNoScan = makeKey(VK_RSHIFT, 0, LLKHF_EXTENDED);
    assert(interceptKey(rightShiftNoScan, true) && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    expectKey(capturedInputs[0][1], VK_RSHIFT, false);

    // VK_NUMLOCK (KBDEXT in ausVK without an E0 table entry) replays via wVk while preserving wScan and KEYEVENTF_EXTENDEDKEY.
    resetCheck();
    assert(interceptKey(caps, true));
    auto numLock = makeKey(VK_NUMLOCK, 0x45, LLKHF_EXTENDED);
    assert(interceptKey(numLock, true) && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    assert(capturedInputs[0][1].type == INPUT_KEYBOARD && capturedInputs[0][1].ki.wVk == VK_NUMLOCK
           && capturedInputs[0][1].ki.wScan == 0x45 && capturedInputs[0][1].ki.dwFlags == KEYEVENTF_EXTENDEDKEY
           && capturedInputs[0][1].ki.dwExtraInfo == marker);

    resetCheck();
    assert(interceptKey(caps, true));
    auto numLockNoScan = makeKey(VK_NUMLOCK, 0, LLKHF_EXTENDED);
    assert(interceptKey(numLockNoScan, true) && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    assert(capturedInputs[0][1].type == INPUT_KEYBOARD && capturedInputs[0][1].ki.wVk == VK_NUMLOCK
           && capturedInputs[0][1].ki.wScan == 0 && capturedInputs[0][1].ki.dwFlags == KEYEVENTF_EXTENDEDKEY
           && capturedInputs[0][1].ki.dwExtraInfo == marker);

    resetCheck();
    assert(interceptKey(caps, true));
    auto numLockWideScan = makeKey(VK_NUMLOCK, 0x10045, LLKHF_EXTENDED);
    assert(interceptKey(numLockWideScan, true) && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    assert(capturedInputs[0][1].type == INPUT_KEYBOARD && capturedInputs[0][1].ki.wVk == VK_NUMLOCK
           && capturedInputs[0][1].ki.wScan == 0 && capturedInputs[0][1].ki.dwFlags == KEYEVENTF_EXTENDEDKEY
           && capturedInputs[0][1].ki.dwExtraInfo == marker);

    resetCheck();
    assert(interceptKey(caps, true));
    auto numLockPlain = makeKey(VK_NUMLOCK, 0x45, 0);
    assert(interceptKey(numLockPlain, true) && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    assert(capturedInputs[0][1].type == INPUT_KEYBOARD && capturedInputs[0][1].ki.wVk == VK_NUMLOCK
           && capturedInputs[0][1].ki.wScan == 0x45 && capturedInputs[0][1].ki.dwFlags == 0
           && capturedInputs[0][1].ki.dwExtraInfo == marker);

    // Pause (even if LLKHF_EXTENDED is unexpectedly set) and >0xFF scan codes fall back to wVk replay.
    resetCheck();
    assert(interceptKey(caps, true));
    auto pauseKey = makeKey(VK_PAUSE, 0x45);
    assert(interceptKey(pauseKey, true) && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false, 0x1D);
    expectKey(capturedInputs[0][1], VK_PAUSE, false, 0);
    resetCheck();
    assert(interceptKey(caps, true));
    auto pauseKeyExt = makeKey(VK_PAUSE, 0x45, LLKHF_EXTENDED);
    assert(interceptKey(pauseKeyExt, true) && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][1], VK_PAUSE, false, 0);
    resetCheck();
    assert(interceptKey(caps, true));
    auto wideScan = makeKey('B', 0xE11D);
    assert(interceptKey(wideScan, true) && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][1], 'B', false, 0);
    resetCheck();
    assert(interceptKey(caps, true));
    auto escNoScan = makeKey(VK_ESCAPE, 0);
    assert(interceptKey(escNoScan, true) && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false, 0x1D);
    expectKey(capturedInputs[0][1], VK_ESCAPE, false, 0x01);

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

    // Physical Left Control handoff still starts safetyTimer on promotion even without synthetic Control down,
    // including when physical Left Control autorepeats before the fresh chord or hold timeout.
    resetCheck();
    auto leftCtrl = makeKey(VK_LCONTROL, 0x1D);
    assert(!interceptKey(leftCtrl, true) && control.physicalLeftDown);
    setAsyncKeyDown(VK_LCONTROL, true);
    assert(interceptKey(caps, true) && holdTimerRunning && !safetyTimerRunning);
    assert(!interceptKey(leftCtrl, true) && behavior.isPending() && holdTimerRunning && !safetyTimerRunning);
    assert(!interceptKey(keyA, true) && behavior.isHoldingControl() && !holdTimerRunning);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval && capturedInputs.empty());
    setAsyncKeyDown(VK_LCONTROL, false);
    assert(interceptKey(leftCtrl, false) && !control.physicalLeftDown && control.syntheticLeftDown);
    assert(interceptKey(caps, false) && !control.syntheticLeftDown && !safetyTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, true);

    resetCheck();
    assert(!interceptKey(leftCtrl, true) && control.physicalLeftDown);
    setAsyncKeyDown(VK_LCONTROL, true);
    assert(interceptKey(caps, true) && holdTimerRunning && !safetyTimerRunning);
    assert(!interceptKey(leftCtrl, true) && behavior.isPending() && holdTimerRunning && !safetyTimerRunning);
    assert(windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(behavior.isHoldingControl() && !holdTimerRunning && safetyTimerRunning && capturedInputs.empty());
    setAsyncKeyDown(VK_LCONTROL, false);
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
    auto keyboardRemovedSlow = makeDeviceInterface(keyboardInterfaceGuid);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&keyboardRemovedSlow)) == TRUE);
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
    HICON initialActive = reinterpret_cast<HICON>(static_cast<std::uintptr_t>(1));
    HICON initialPaused = reinterpret_cast<HICON>(static_cast<std::uintptr_t>(2));
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    resetTrayState();
    updateTray();
    updateTray();
    assert(trayCalls.size() == 2 && trayCalls[0].message == NIM_ADD && trayCalls[0].icon == initialActive
           && trayCalls[0].tip == std::wstring(appTitle) + L" - Active"
           && trayCalls[1].message == NIM_SETVERSION && trayCalls[1].version == NOTIFYICON_VERSION_4);
    enabled = false;
    updateTray();
    assert(trayCalls.size() == 3 && trayCalls[2].message == NIM_MODIFY
           && trayCalls[2].flags == static_cast<UINT>(NIF_ICON | NIF_TIP | NIF_SHOWTIP)
           && trayCalls[2].icon == initialPaused
           && trayCalls[2].tip == std::wstring(appTitle) + L" - Paused");
    lastError = capsLockOnError;
    updateTray();
    assert(trayCalls.size() == 4 && trayCalls[3].message == NIM_MODIFY
           && trayCalls[3].flags == static_cast<UINT>(NIF_TIP | NIF_SHOWTIP)
           && trayCalls[3].tip == capsLockOnError);
    // Repeated updateTray with the same lastError text (even in a separate buffer) is a no-op.
    const std::wstring sameErrorCopy(capsLockOnError);
    lastError = sameErrorCopy.c_str();
    updateTray();
    assert(trayCalls.size() == 4);
    // Changing from one lastError message to another must call NIM_MODIFY and update szTip.
    constexpr wchar_t sendKeyError[] =
        L"Windows could not send a key. NoCaps is paused. Elevated apps and secure desktops are not supported.";
    lastError = sendKeyError;
    updateTray();
    assert(trayCalls.size() == 5 && trayCalls[4].message == NIM_MODIFY
           && trayCalls[4].flags == static_cast<UINT>(NIF_TIP | NIF_SHOWTIP)
           && trayCalls[4].tip == sendKeyError);
    // Clearing lastError while still paused updates szTip back to "<appTitle> - Paused".
    lastError = nullptr;
    updateTray();
    assert(trayCalls.size() == 6 && trayCalls[5].message == NIM_MODIFY
           && trayCalls[5].flags == static_cast<UINT>(NIF_TIP | NIF_SHOWTIP)
           && trayCalls[5].tip == std::wstring(appTitle) + L" - Paused");
    // Error matching a status label ("Paused") still differs from "<appTitle> - Paused" and updates szTip.
    lastError = L"Paused";
    updateTray();
    assert(trayCalls.size() == 7 && trayCalls[6].message == NIM_MODIFY
           && trayCalls[6].flags == static_cast<UINT>(NIF_TIP | NIF_SHOWTIP)
           && trayCalls[6].tip == L"Paused");
    // Empty error falls back to "<appTitle> - Needs attention" instead of a blank tooltip.
    lastError = L"";
    updateTray();
    assert(trayCalls.size() == 8 && trayCalls[7].message == NIM_MODIFY
           && trayCalls[7].flags == static_cast<UINT>(NIF_TIP | NIF_SHOWTIP)
           && trayCalls[7].tip == std::wstring(appTitle) + L" - Needs attention");
    // Overlong error safely truncates to 127 wide chars, deduplicates identical truncated prefixes, and updates when visible prefix changes.
    std::wstring longErrorA(140, L'E');
    std::wstring longErrorB = longErrorA;
    longErrorB[135] = L'Z';
    lastError = longErrorA.c_str();
    updateTray();
    assert(trayCalls.size() == 9 && trayCalls[8].message == NIM_MODIFY
           && trayCalls[8].flags == static_cast<UINT>(NIF_TIP | NIF_SHOWTIP)
           && trayCalls[8].tip.size() == trayTipCapacity - 1
           && trayCalls[8].tip == longErrorA.substr(0, trayTipCapacity - 1));
    lastError = longErrorB.c_str();
    updateTray();
    assert(trayCalls.size() == 9);
    longErrorB[trayTipCapacity - 2] = L'X';
    updateTray();
    assert(trayCalls.size() == 10 && trayCalls[9].message == NIM_MODIFY
           && trayCalls[9].flags == static_cast<UINT>(NIF_TIP | NIF_SHOWTIP)
           && trayCalls[9].tip.size() == trayTipCapacity - 1
           && trayCalls[9].tip == longErrorB.substr(0, trayTipCapacity - 1));
    lastError = nullptr;
    enabled = true;
    acceptingInput = false;
    updateTray();
    assert(trayCalls.size() == 11 && trayCalls[10].message == NIM_MODIFY
           && trayCalls[10].flags == static_cast<UINT>(NIF_TIP | NIF_SHOWTIP)
           && trayCalls[10].tip == std::wstring(appTitle) + L" - Waiting for your desktop");
    control.syntheticLeftDown = true;
    escapeReleasePending = true;
    assert(wideStringsEqual(trayStatusText(), L"Waiting to release Control"));
    updateTray();
    assert(trayCalls.size() == 12 && trayCalls[11].message == NIM_MODIFY
           && trayCalls[11].flags == static_cast<UINT>(NIF_TIP | NIF_SHOWTIP)
           && trayCalls[11].tip == std::wstring(appTitle) + L" - Waiting to release Control");
    control.syntheticLeftDown = false;
    assert(wideStringsEqual(trayStatusText(), L"Waiting to release Escape"));
    updateTray();
    assert(trayCalls.size() == 13 && trayCalls[12].message == NIM_MODIFY
           && trayCalls[12].flags == static_cast<UINT>(NIF_TIP | NIF_SHOWTIP)
           && trayCalls[12].tip == std::wstring(appTitle) + L" - Waiting to release Escape");
    // Pending release status when !acceptingInput takes precedence over both !enabled ("Paused")
    // and !sessionNotificationRegistered ("Waiting for your session"), while lastError ("Needs attention")
    // remains highest and normal active holds (acceptingInput == true) still report "Active".
    sessionNotificationRegistered = false;
    assert(wideStringsEqual(trayStatusText(), L"Waiting to release Escape"));
    control.syntheticLeftDown = true;
    assert(wideStringsEqual(trayStatusText(), L"Waiting to release Control"));
    enabled = false;
    assert(wideStringsEqual(trayStatusText(), L"Waiting to release Control"));
    control.syntheticLeftDown = false;
    assert(wideStringsEqual(trayStatusText(), L"Waiting to release Escape"));
    lastError = capsLockOnError;
    assert(wideStringsEqual(trayStatusText(), L"Needs attention"));
    enabled = true;
    control.syntheticLeftDown = true;
    assert(wideStringsEqual(trayStatusText(), L"Needs attention"));
    lastError = nullptr;
    control.syntheticLeftDown = false;
    escapeReleasePending = false;
    enabled = false;
    assert(wideStringsEqual(trayStatusText(), L"Paused"));
    enabled = true;
    sessionNotificationRegistered = true;
    acceptingInput = true;
    control.syntheticLeftDown = true;
    assert(wideStringsEqual(trayStatusText(), L"Active") && trayShowsActiveIcon());
    control.syntheticLeftDown = false;
    updateTray();
    assert(trayCalls.size() == 14 && trayCalls[13].message == NIM_MODIFY
           && trayCalls[13].flags == static_cast<UINT>(NIF_ICON | NIF_TIP | NIF_SHOWTIP)
           && trayCalls[13].icon == initialActive
           && trayCalls[13].tip == std::wstring(appTitle) + L" - Active");
    lastError = capsLockOnError;
    updateTray();
    assert(trayCalls.size() == 15 && trayCalls[14].message == NIM_MODIFY
           && trayCalls[14].flags == static_cast<UINT>(NIF_ICON | NIF_TIP | NIF_SHOWTIP)
           && trayCalls[14].icon == initialPaused
           && trayCalls[14].tip == capsLockOnError);

    // Pausing via toggleCommand while synthetic Control or Escape cannot be released shows
    // "Waiting to release ..." (never hides stuck key behind "Paused"), then updates to "Paused" on recovery.
    for (int keyMode = 0; keyMode < 2; ++keyMode) {
        resetCheck();
        window = fakeWindow();
        hook = fakeKeyHook();
        activeIcon = initialActive;
        pausedIcon = initialPaused;
        lastTrayIcon = initialActive;
        if (keyMode == 0) {
            assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
            assert(behavior.isHoldingControl() && control.syntheticLeftDown);
            assert(wideStringsEqual(trayStatusText(), L"Active") && trayShowsActiveIcon());
            capturedInputs.clear();
        } else {
            escapeReleasePending = true;
        }
        fakeInputDesktop = L"Winlogon";
        assert(windowProcedure(fakeWindow(), WM_COMMAND, MAKEWPARAM(toggleCommand, 0), 0) == 0);
        assert(!enabled && !acceptingInput && hook == nullptr && hookUninstalls == 1 && lastError == nullptr);
        assert(capturedInputs.empty() && safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
        assert(keyMode == 0 ? control.syntheticLeftDown : escapeReleasePending);
        const wchar_t* expectedWaiting = keyMode == 0 ? L"Waiting to release Control" : L"Waiting to release Escape";
        assert(wideStringsEqual(trayStatusText(), expectedWaiting) && !trayShowsActiveIcon());
        assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_MODIFY
               && trayCalls[0].flags == static_cast<UINT>(NIF_ICON | NIF_TIP | NIF_SHOWTIP)
               && trayCalls[0].icon == initialPaused
               && trayCalls[0].tip == std::wstring(appTitle) + L" - " + expectedWaiting);
        fakeInputDesktop = L"Default";
        assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
        assert(!enabled && !acceptingInput && !control.syntheticLeftDown && !escapeReleasePending);
        assert(!safetyTimerRunning && capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
        expectKey(capturedInputs[0][0], keyMode == 0 ? VK_LCONTROL : VK_ESCAPE, true);
        assert(wideStringsEqual(trayStatusText(), L"Paused"));
        assert(trayCalls.size() == 2 && trayCalls[1].message == NIM_MODIFY
               && trayCalls[1].flags == static_cast<UINT>(NIF_TIP | NIF_SHOWTIP)
               && trayCalls[1].tip == std::wstring(appTitle) + L" - Paused");
    }

    // Icon-only updateTray() (iconChanged && !tipChanged) preserves NIF_SHOWTIP without resending NIF_TIP.
    resetCheck();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialPaused;
    updateTray();
    assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_MODIFY
           && trayCalls[0].flags == static_cast<UINT>(NIF_ICON | NIF_SHOWTIP)
           && trayCalls[0].icon == initialActive && trayCalls[0].tip.empty()
           && lastTrayIcon == initialActive);
    updateTray();
    assert(trayCalls.size() == 1);

    // Fallback when paused icon failed to load: paused/waiting/error reuse active icon cleanly.
    resetCheck();
    resetTrayState();
    loadPausedImageSucceeds = false;
    assert(reloadTrayIcons(96) && activeIcon != nullptr && pausedIcon == nullptr && iconDpi == 96);
    assert(loadImageCalls == 2 && loadedIconResources.size() == 2
           && loadedIconResources[0] == activeIconResource && loadedIconResources[1] == pausedIconResource);
    assert(trayCalls.empty());
    enabled = false;
    updateTray();
    assert(trayCalls.size() == 2 && trayCalls[0].message == NIM_ADD && trayCalls[0].icon == activeIcon
           && trayCalls[0].tip == std::wstring(appTitle) + L" - Paused");
    enabled = true;
    updateTray();
    assert(trayCalls.size() == 3 && trayCalls[2].message == NIM_MODIFY
           && trayCalls[2].flags == static_cast<UINT>(NIF_TIP | NIF_SHOWTIP)
           && trayCalls[2].tip == std::wstring(appTitle) + L" - Active");

    // DPI change reloads both icons, updates NIF_ICON | NIF_SHOWTIP to the active or paused icon, handles failures cleanly,
    // and Explorer restart re-adds without trimming.
    resetCheck();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    iconDpi = 96;
    assert(windowProcedure(nullptr, WM_DPICHANGED, MAKEWPARAM(96, 96), 0) == 0);
    assert(loadImageCalls == 0 && destroyIconCalls == 0 && trayCalls.empty());
    assert(windowProcedure(nullptr, WM_DPICHANGED, MAKEWPARAM(144, 144), 0) == 0);
    assert(loadImageCalls == 2 && lastIconWidth > 0 && lastIconHeight > 0);
    assert(loadedIconResources[0] == activeIconResource && loadedIconResources[1] == pausedIconResource);
    assert(activeIcon != initialActive && pausedIcon != initialPaused && activeIcon != pausedIcon && iconDpi == 144);
    assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_MODIFY
           && trayCalls[0].flags == static_cast<UINT>(NIF_ICON | NIF_SHOWTIP)
           && trayCalls[0].icon == activeIcon && trayCalls[0].tip.empty() && lastTrayIcon == activeIcon);
    assert(destroyIconCalls == 2 && destroyedIcons.size() == 2
           && destroyedIcons[0] == initialActive && destroyedIcons[1] == initialPaused);

    // DPI change while paused updates tray to the new paused icon.
    HICON dpi144Active = activeIcon;
    HICON dpi144Paused = pausedIcon;
    enabled = false;
    formatTrayTip(lastTrayTip, L"Paused");
    lastTrayIcon = dpi144Paused;
    assert(windowProcedure(nullptr, WM_DPICHANGED, MAKEWPARAM(168, 168), 0) == 0);
    assert(loadImageCalls == 4 && iconDpi == 168);
    assert(activeIcon != dpi144Active && pausedIcon != dpi144Paused);
    assert(trayCalls.size() == 2 && trayCalls[1].message == NIM_MODIFY
           && trayCalls[1].flags == static_cast<UINT>(NIF_ICON | NIF_SHOWTIP)
           && trayCalls[1].icon == pausedIcon && trayCalls[1].tip.empty() && lastTrayIcon == pausedIcon);
    assert(destroyIconCalls == 4 && destroyedIcons[2] == dpi144Active && destroyedIcons[3] == dpi144Paused);

    // Active icon failure preserves both existing icons and skips resource 2.
    HICON dpi168Active = activeIcon;
    HICON dpi168Paused = pausedIcon;
    loadImageSucceeds = false;
    assert(windowProcedure(nullptr, WM_DPICHANGED, MAKEWPARAM(192, 192), 0) == 0);
    assert(loadImageCalls == 5 && activeIcon == dpi168Active && pausedIcon == dpi168Paused && iconDpi == 168);
    assert(destroyIconCalls == 4 && trayCalls.size() == 2);

    // Paused icon failure on DPI change falls back to the new active icon and destroys both stale icons.
    loadImageSucceeds = true;
    loadPausedImageSucceeds = false;
    assert(windowProcedure(nullptr, WM_DPICHANGED, MAKEWPARAM(192, 192), 0) == 0);
    assert(loadImageCalls == 7 && activeIcon != dpi168Active && pausedIcon == nullptr && iconDpi == 192);
    assert(trayCalls.size() == 3 && trayCalls[2].message == NIM_MODIFY
           && trayCalls[2].flags == static_cast<UINT>(NIF_ICON | NIF_SHOWTIP)
           && trayCalls[2].icon == activeIcon && trayCalls[2].tip.empty() && lastTrayIcon == activeIcon);
    assert(destroyIconCalls == 6 && destroyedIcons[4] == dpi168Active && destroyedIcons[5] == dpi168Paused);

    // NIM_MODIFY failure on DPI change clears tray state, arms slow retry timer, and destroys old icon once.
    HICON dpi192Active = activeIcon;
    loadPausedImageSucceeds = true;
    traySucceeds = false;
    assert(windowProcedure(nullptr, WM_DPICHANGED, MAKEWPARAM(240, 240), 0) == 0);
    assert(activeIcon != dpi192Active && pausedIcon != nullptr && iconDpi == 240);
    assert(!trayRegistered && lastTrayTip[0] == L'\0' && lastTrayIcon == nullptr);
    assert(destroyIconCalls == 7 && destroyedIcons.back() == dpi192Active);
    assert(safetyTimerRunning && safetyTimerInterval == slowSafetyInterval);

    // WM_DISPLAYCHANGE: unchanged DPI is a free no-op; changed DPI reloads both icons (active & paused),
    // and zero DPI (pre-1607 fallback) reloads via GetSystemMetrics cleanly.
    resetCheck();
    assert(queryWindowDpi(nullptr) == 0);
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    iconDpi = 96;
    fakeWindowDpi = 96;
    assert(windowProcedure(fakeWindow(), WM_DISPLAYCHANGE, 32, MAKELPARAM(1920, 1080)) == 0);
    assert(windowDpiCalls == 1 && lastWindowDpiHandle == fakeWindow());
    assert(loadImageCalls == 0 && destroyIconCalls == 0 && trayCalls.empty() && iconDpi == 96);
    fakeWindowDpi = 144;
    assert(windowProcedure(fakeWindow(), WM_DISPLAYCHANGE, 32, MAKELPARAM(3840, 2160)) == 0);
    assert(windowDpiCalls == 2 && lastWindowDpiHandle == fakeWindow());
    assert(loadImageCalls == 2 && lastIconWidth > 0 && lastIconHeight > 0);
    assert(loadedIconResources[0] == activeIconResource && loadedIconResources[1] == pausedIconResource);
    assert(activeIcon != initialActive && pausedIcon != initialPaused && activeIcon != pausedIcon && iconDpi == 144);
    assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_MODIFY
           && trayCalls[0].flags == static_cast<UINT>(NIF_ICON | NIF_SHOWTIP)
           && trayCalls[0].icon == activeIcon && trayCalls[0].tip.empty() && lastTrayIcon == activeIcon);
    assert(destroyIconCalls == 2 && destroyedIcons.size() == 2
           && destroyedIcons[0] == initialActive && destroyedIcons[1] == initialPaused);
    HICON display144Active = activeIcon;
    HICON display144Paused = pausedIcon;
    enabled = false;
    formatTrayTip(lastTrayTip, L"Paused");
    lastTrayIcon = display144Paused;
    fakeWindowDpi = 192;
    assert(windowProcedure(fakeWindow(), WM_DISPLAYCHANGE, 32, MAKELPARAM(2560, 1440)) == 0);
    assert(windowDpiCalls == 3 && loadImageCalls == 4 && iconDpi == 192);
    assert(activeIcon != display144Active && pausedIcon != display144Paused);
    assert(trayCalls.size() == 2 && trayCalls[1].message == NIM_MODIFY
           && trayCalls[1].flags == static_cast<UINT>(NIF_ICON | NIF_SHOWTIP)
           && trayCalls[1].icon == pausedIcon && trayCalls[1].tip.empty() && lastTrayIcon == pausedIcon);
    assert(destroyIconCalls == 4 && destroyedIcons[2] == display144Active && destroyedIcons[3] == display144Paused);
    HICON display192Active = activeIcon;
    HICON display192Paused = pausedIcon;
    fakeWindowDpi = 0;
    assert(windowProcedure(fakeWindow(), WM_DISPLAYCHANGE, 32, MAKELPARAM(1920, 1080)) == 0);
    assert(windowDpiCalls == 4 && loadImageCalls == 6 && iconDpi == 0);
    assert(activeIcon != display192Active && pausedIcon != display192Paused);
    assert(destroyIconCalls == 6 && destroyedIcons[4] == display192Active && destroyedIcons[5] == display192Paused);

    resetCheck();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    iconDpi = 96;
    taskbarCreated = WM_APP + 100;
    assert(windowProcedure(nullptr, taskbarCreated, 0, 0) == 0);
    assert(loadImageCalls == 2 && destroyIconCalls == 2
           && destroyedIcons[0] == initialActive && destroyedIcons[1] == initialPaused);
    assert(trayCalls.size() == 2 && trayCalls[0].message == NIM_ADD && trayCalls[0].icon == activeIcon
           && trayCalls[1].message == NIM_SETVERSION);
    assert(trayRegistered && lastTrayIcon == activeIcon && workingSetTrims == 0);

    // TaskbarCreated while paused re-adds with the reloaded paused icon.
    HICON reloadedActive = activeIcon;
    HICON reloadedPaused = pausedIcon;
    enabled = false;
    acceptingInput = false;
    hook = nullptr;
    trayCalls.clear();
    assert(windowProcedure(nullptr, taskbarCreated, 0, 0) == 0);
    assert(loadImageCalls == 4 && destroyIconCalls == 4
           && destroyedIcons[2] == reloadedActive && destroyedIcons[3] == reloadedPaused);
    assert(trayCalls.size() == 2 && trayCalls[0].message == NIM_ADD && trayCalls[0].icon == pausedIcon
           && trayCalls[0].tip == std::wstring(appTitle) + L" - Paused"
           && trayCalls[1].message == NIM_SETVERSION);

    // 6. Caps Lock toggle-state parity across launch, wake, unlock, desktop switch, toggleCommand, and active hook.
    resetCheck();
    acceptingInput = false;
    resetTrayState();
    fakeCapsKeyState = 1;
    refresh();
    assert(!enabled && !acceptingInput && hook == nullptr && hookInstalls == 0);
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError));
    assert(!safetyTimerRunning && workingSetTrims == 1 && messageBoxCalls == 0);
    assert(!trayCalls.empty() && trayCalls[0].tip == capsLockOnError);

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

    // Active hook seeing Caps Lock toggled ON externally during refresh() (e.g. safetyTimer tick) pauses and unhooks cleanly.
    resetCheck();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    fakeCapsKeyState = 1;
    refresh();
    assert(!enabled && !acceptingInput && hook == nullptr && hookUninstalls == 1 && hookInstalls == 0);
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError));
    assert(!safetyTimerRunning && workingSetTrims == 1 && messageBoxCalls == 0);
    assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_MODIFY
           && trayCalls[0].icon == initialPaused && trayCalls[0].tip == capsLockOnError);

    // Active hook seeing Caps Lock toggled ON externally (e.g., elevated app or injected input) passes key-down
    // through to turn Caps Lock OFF cleanly without disabling NoCaps; key-up passes through and next tap works.
    resetCheck();
    hook = fakeKeyHook();
    fakeCapsKeyState = 1;
    assert(!interceptKey(caps, true));
    assert(enabled && acceptingInput && !capsDown && !behavior.isPressed());
    assert(lastError == nullptr && postedMessages.empty() && capturedInputs.empty());
    fakeCapsKeyState = 0;
    assert(!interceptKey(caps, false));
    assert(enabled && acceptingInput && !capsDown && !behavior.isPressed() && capturedInputs.empty());
    assert(interceptKey(caps, true) && behavior.isPending() && capsDown);
    fakeTicks = 1040;
    assert(interceptKey(caps, false) && !behavior.isPressed() && !capsDown && capturedInputs.size() == 1);
    expectKey(capturedInputs[0][0], VK_ESCAPE, false);
    expectKey(capturedInputs[0][1], VK_ESCAPE, true);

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

    // 8. Notification registration, filtered WM_DEVICECHANGE recovery, WM_CLOSE / quitCommand / WM_ENDSESSION,
    // refresh failures, and Right Control / AltGr.
    // Power (Modern Standby S0ix) and keyboard device notification registration + idempotency + failure fallback.
    resetCheck();
    powerNotify = nullptr;
    deviceNotify = nullptr;
    assert(!registerPowerNotifications(nullptr) && registerPowerCalls == 0 && powerNotify == nullptr);
    assert(registerPowerNotifications(fakeWindow()) && registerPowerCalls == 1 && powerNotify == fakePowerNotify());
    assert(lastPowerRecipient == fakeWindow() && lastPowerFlags == DEVICE_NOTIFY_WINDOW_HANDLE);
    assert(registerPowerNotifications(fakeWindow()) && registerPowerCalls == 1);
    powerNotify = nullptr;
    powerNotifySucceeds = false;
    assert(!registerPowerNotifications(fakeWindow()) && registerPowerCalls == 2 && powerNotify == nullptr);
    // Legacy WM_POWERBROADCAST still works when RegisterSuspendResumeNotification fails.
    hook = fakeKeyHook();
    assert(windowProcedure(nullptr, WM_POWERBROADCAST, PBT_APMSUSPEND, 0) == TRUE);
    assert(sleeping && hook == nullptr && hookUninstalls == 1);
    assert(windowProcedure(nullptr, WM_POWERBROADCAST, PBT_APMRESUMEAUTOMATIC, 0) == TRUE);
    assert(!sleeping && hook == fakeKeyHook() && hookInstalls == 1);

    resetCheck();
    deviceNotify = nullptr;
    assert(!registerKeyboardNotifications(nullptr) && registerDeviceCalls == 0 && deviceNotify == nullptr);
    assert(registerKeyboardNotifications(fakeWindow()) && registerDeviceCalls == 1 && deviceNotify == fakeDeviceNotify());
    assert(lastDeviceRecipient == fakeWindow() && lastDeviceFlags == DEVICE_NOTIFY_WINDOW_HANDLE);
    assert(lastDeviceFilter.dbcc_size == sizeof(DEV_BROADCAST_DEVICEINTERFACE_W)
           && lastDeviceFilter.dbcc_devicetype == DBT_DEVTYP_DEVICEINTERFACE);
    constexpr GUID expectedKeyboardGuid = {
        0x884B96C3u, 0x56EFu, 0x11D1u, {0xBC, 0x8C, 0x00, 0xA0, 0xC9, 0x14, 0x05, 0xDD}};
    assert(guidsEqual(lastDeviceFilter.dbcc_classguid, expectedKeyboardGuid));
    assert(registerKeyboardNotifications(fakeWindow()) && registerDeviceCalls == 1);
    deviceNotify = nullptr;
    deviceNotifySucceeds = false;
    assert(!registerKeyboardNotifications(fakeWindow()) && registerDeviceCalls == 2 && deviceNotify == nullptr);

    // When deviceNotify != nullptr, unrelated DBT_DEVNODES_CHANGED, DBT_DEVICEARRIVAL, and non-keyboard
    // DBT_DEVICEREMOVECOMPLETE events must NOT cancel an active Caps Lock hold or reset capsDown.
    resetCheck();
    assert(interceptKey(caps, true) && capsDown && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(behavior.isHoldingControl() && control.syntheticLeftDown && safetyTimerRunning && capturedInputs.size() == 1);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVNODES_CHANGED, 0) == TRUE);
    assert(behavior.isHoldingControl() && capsDown && control.syntheticLeftDown && safetyTimerRunning
           && capturedInputs.size() == 1);
    // Subsequent 30 Hz Caps Lock autorepeat stays swallowed instead of starting a bogus pending press.
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(behavior.isHoldingControl() && capsDown && capturedInputs.size() == 1);
    auto keyboardArrival = makeDeviceInterface(expectedKeyboardGuid);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVICEARRIVAL,
                           reinterpret_cast<LPARAM>(&keyboardArrival)) == TRUE);
    assert(behavior.isHoldingControl() && capsDown && control.syntheticLeftDown && capturedInputs.size() == 1);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE, 0) == TRUE);
    assert(behavior.isHoldingControl() && capsDown && control.syntheticLeftDown && capturedInputs.size() == 1);
    DEV_BROADCAST_HDR volumeRemoved{};
    volumeRemoved.dbch_size = static_cast<DWORD>(sizeof(volumeRemoved));
    volumeRemoved.dbch_devicetype = DBT_DEVTYP_VOLUME;
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&volumeRemoved)) == TRUE);
    assert(behavior.isHoldingControl() && capsDown && control.syntheticLeftDown && capturedInputs.size() == 1);
    constexpr GUID mouseInterfaceGuid = {
        0x378DE44Cu, 0x56EFu, 0x11D1u, {0xBC, 0x8C, 0x00, 0xA0, 0xC9, 0x14, 0x05, 0xDD}};
    auto mouseRemoved = makeDeviceInterface(mouseInterfaceGuid);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&mouseRemoved)) == TRUE);
    assert(behavior.isHoldingControl() && capsDown && control.syntheticLeftDown && capturedInputs.size() == 1);
    DEV_BROADCAST_HDR truncatedInterface{};
    truncatedInterface.dbch_size = static_cast<DWORD>(sizeof(truncatedInterface));
    truncatedInterface.dbch_devicetype = DBT_DEVTYP_DEVICEINTERFACE;
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&truncatedInterface)) == TRUE);
    assert(behavior.isHoldingControl() && capsDown && control.syntheticLeftDown && capturedInputs.size() == 1);
    // Releasing Caps Lock after ignored device events emits a single clean VK_LCONTROL up.
    assert(interceptKey(caps, false) && !behavior.isPressed() && !capsDown && !control.syntheticLeftDown
           && !safetyTimerRunning && capturedInputs.size() == 2);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true, 0x1D);

    // Pending Caps Lock tap also survives unrelated DBT_DEVNODES_CHANGED / non-keyboard removal,
    // while genuine keyboard removal cancels pending press and kills holdTimer cleanly.
    resetCheck();
    assert(interceptKey(caps, true) && behavior.isPending() && capsDown && holdTimerRunning);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVNODES_CHANGED, 0) == TRUE);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&mouseRemoved)) == TRUE);
    assert(behavior.isPending() && capsDown && holdTimerRunning && capturedInputs.empty());
    fakeTicks = 1050;
    assert(interceptKey(caps, false) && !behavior.isPressed() && !capsDown && !holdTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_ESCAPE, false, 0x01);
    expectKey(capturedInputs[0][1], VK_ESCAPE, true, 0x01);

    resetCheck();
    assert(interceptKey(caps, true) && behavior.isPending() && capsDown && holdTimerRunning);
    auto keyboardRemovedPending = makeDeviceInterface(expectedKeyboardGuid);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&keyboardRemovedPending)) == TRUE);
    assert(!behavior.isPressed() && !capsDown && !holdTimerRunning && holdTimerKills == 1 && capturedInputs.empty());

    // Genuine keyboard DBT_DEVICEREMOVECOMPLETE cancels hold, unconditionally clears capsDown (even if
    // GetAsyncKeyState(VK_CAPITAL) reports down), and resamples physicalLeftDown.
    resetCheck();
    assert(!interceptKey(leftCtrl, true) && control.physicalLeftDown);
    setAsyncKeyDown(VK_LCONTROL, true);
    assert(interceptKey(caps, true) && capsDown && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    fakeAsyncLeftControlState = 0;
    fakeAsyncCapsState = static_cast<SHORT>(0x8000);
    asyncKeyStateCalls = 0;
    auto keyboardRemoved = makeDeviceInterface(expectedKeyboardGuid);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&keyboardRemoved)) == TRUE);
    assert(!behavior.isPressed() && !capsDown && !control.physicalLeftDown && !control.syntheticLeftDown);
    assert(asyncKeyStateCalls == 1); // Only VK_LCONTROL resampled; no ineffective VK_CAPITAL check.
    // Next Caps Lock press after keyboard removal works immediately and presses synthetic Control.
    // On real Windows, intercepted Caps Lock never sets gafAsyncKeyState, so a fresh press sees async state up.
    fakeAsyncCapsState = 0;
    assert(interceptKey(caps, true) && capsDown && behavior.isPending());
    assert(windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0 && control.syntheticLeftDown);

    // Genuine keyboard removal preserves physicalLeftDown when another keyboard still holds Left Control.
    resetCheck();
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0 && control.syntheticLeftDown);
    fakeAsyncLeftControlState = static_cast<SHORT>(0x8000);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&keyboardRemoved)) == TRUE);
    assert(!control.syntheticLeftDown && !capsDown && control.physicalLeftDown && capturedInputs.size() == 2);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true, 0x1D);

    // Failed release on genuine keyboard removal clears capsDown without clobbering physicalLeftDown.
    resetCheck();
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0 && control.syntheticLeftDown);
    acceptedCount = 0;
    fakeAsyncLeftControlState = static_cast<SHORT>(0x8000);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&keyboardRemoved)) == TRUE);
    assert(control.syntheticLeftDown && !control.physicalLeftDown && !capsDown);

    // Fallback when RegisterDeviceNotificationW failed (deviceNotify == nullptr): DBT_DEVNODES_CHANGED cancels
    // active holds and clears capsDown, while non-keyboard volume removals are still ignored.
    resetCheck();
    deviceNotify = nullptr;
    assert(interceptKey(caps, true) && capsDown && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0
           && control.syntheticLeftDown);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&volumeRemoved)) == TRUE);
    assert(behavior.isHoldingControl() && capsDown && control.syntheticLeftDown && capturedInputs.size() == 1);
    fakeAsyncLeftControlState = static_cast<SHORT>(0x8000);
    fakeAsyncCapsState = static_cast<SHORT>(0x8000);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVNODES_CHANGED, 0) == TRUE);
    assert(!behavior.isPressed() && !capsDown && !control.syntheticLeftDown && control.physicalLeftDown
           && capturedInputs.size() == 2);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true, 0x1D);

    // Failed release on DBT_DEVNODES_CHANGED fallback does not clobber physicalLeftDown.
    resetCheck();
    deviceNotify = nullptr;
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0 && control.syntheticLeftDown);
    acceptedCount = 0;
    fakeAsyncLeftControlState = static_cast<SHORT>(0x8000);
    assert(windowProcedure(nullptr, WM_DEVICECHANGE, DBT_DEVNODES_CHANGED, 0) == TRUE);
    assert(control.syntheticLeftDown && !control.physicalLeftDown && !capsDown);

    // WM_CLOSE and WM_COMMAND(quitCommand) destroy cleanly when keys release; block with accurate error when release fails.
    resetCheck();
    hook = fakeKeyHook();
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(windowProcedure(nullptr, WM_CLOSE, 0, 0) == 0);
    assert(hook == nullptr && hookUninstalls == 1 && !control.syntheticLeftDown);
    assert(destroyWindowCalls == 1 && messageBoxCalls == 0);

    resetCheck();
    hook = fakeKeyHook();
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(windowProcedure(nullptr, WM_COMMAND, MAKEWPARAM(quitCommand, 0), 0) == 0);
    assert(hook == nullptr && hookUninstalls == 1 && !control.syntheticLeftDown);
    assert(destroyWindowCalls == 1 && messageBoxCalls == 0 && capturedInputs.size() == 2);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true, 0x1D);

    // handleClose release failure: IDNO keeps running (arms safety timer, sets releaseErrorPending, trims working set),
    // Show Error... shows the concise error without the Quit Anyway prompt, and deferred safetyTimer recovery clears
    // stale lastError and updates tray/menu back to Paused.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    capturedInputs.clear();
    acceptedCount = 0;
    fakeMessageBoxResult = IDNO;
    assert(windowProcedure(fakeWindow(), WM_COMMAND, MAKEWPARAM(quitCommand, 0), 0) == 0);
    assert(hook == nullptr && hookUninstalls == 1 && destroyWindowCalls == 0);
    assert(capturedInputs.size() == 1 && control.syntheticLeftDown && !enabled && releaseErrorPending);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval && workingSetTrims == 1);
    assert(messageBoxCalls == 1
           && lastMessageBoxFlags == static_cast<UINT>(MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2)
           && lastMessageBoxText.find(L"Control could not be released") != std::wstring::npos
           && lastMessageBoxText.find(L"Quit NoCaps anyway?") != std::wstring::npos);
    assert(lastError != nullptr
           && std::wstring(lastError).find(L"Control could not be released") != std::wstring::npos
           && std::wstring(lastError).find(L"Quit NoCaps anyway?") == std::wstring::npos);
    assert(wideStringsEqual(trayStatusText(), L"Needs attention"));
    assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_MODIFY
           && trayCalls[0].icon == initialPaused && trayCalls[0].tip == lastError);
    // Show Error... presents the concise error with MB_OK | MB_ICONWARNING.
    fakeMessageBoxResult = IDOK;
    assert(windowProcedure(fakeWindow(), WM_COMMAND, MAKEWPARAM(errorCommand, 0), 0) == 0);
    assert(messageBoxCalls == 2 && lastMessageBoxFlags == static_cast<UINT>(MB_OK | MB_ICONWARNING)
           && lastMessageBoxText == lastError && workingSetTrims == 2);
    // Re-entering handleClose while modalUiOpen focuses existing modal popup without stacking or destroying.
    fakeLastActivePopup = fakePopupWindow();
    modalUiOpen = true;
    assert(windowProcedure(fakeWindow(), WM_COMMAND, MAKEWPARAM(quitCommand, 0), 0) == 0
           && destroyWindowCalls == 0 && messageBoxCalls == 2
           && getLastActivePopupCalls == 1 && setForegroundCalls == 1 && lastForegroundWindow == fakePopupWindow()
           && workingSetTrims == 2);
    modalUiOpen = false;
    // Returning to normal desktop and firing safetyTimer releases Control, clears stale lastError, and updates tray to Paused.
    acceptedCount = std::numeric_limits<UINT>::max();
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(!control.syntheticLeftDown && !releaseErrorPending && lastError == nullptr && !enabled);
    assert(!safetyTimerRunning && workingSetTrims == 3 && wideStringsEqual(trayStatusText(), L"Paused"));
    assert(trayCalls.size() == 2 && trayCalls[1].message == NIM_MODIFY
           && trayCalls[1].flags == static_cast<UINT>(NIF_TIP | NIF_SHOWTIP)
           && trayCalls[1].tip == std::wstring(appTitle) + L" - Paused");
    fakeTrackCommand = 0;
    assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(10, 20), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(menuItems.size() == 6 && menuItems[0].text == std::wstring(appTitle) + L" - Paused");

    // handleClose release failure + IDYES ("Quit Anyway") destroys the window cleanly so elevated windows never trap the user.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    capturedInputs.clear();
    acceptedCount = 0;
    fakeMessageBoxResult = IDYES;
    assert(windowProcedure(fakeWindow(), WM_COMMAND, MAKEWPARAM(quitCommand, 0), 0) == 0);
    assert(hook == nullptr && hookUninstalls == 1 && capturedInputs.size() == 1);
    assert(messageBoxCalls == 1
           && lastMessageBoxFlags == static_cast<UINT>(MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2)
           && lastMessageBoxText.find(L"Control could not be released") != std::wstring::npos
           && lastMessageBoxText.find(L"Quit NoCaps anyway?") != std::wstring::npos);
    assert(destroyWindowCalls == 1 && workingSetTrims == 0 && !modalUiOpen);

    // handleClose Control failure + recovery via showMenu() (before safetyTimer fires) clears stale error and omits Show Error....
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    capturedInputs.clear();
    acceptedCount = 0;
    fakeMessageBoxResult = IDNO;
    assert(windowProcedure(fakeWindow(), WM_CLOSE, 0, 0) == 0);
    assert(hook == nullptr && hookUninstalls == 1 && destroyWindowCalls == 0);
    assert(capturedInputs.size() == 1 && control.syntheticLeftDown && !enabled && releaseErrorPending);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval && workingSetTrims == 1);
    assert(messageBoxCalls == 1
           && lastMessageBoxFlags == static_cast<UINT>(MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2)
           && lastMessageBoxText.find(L"Control could not be released") != std::wstring::npos
           && lastMessageBoxText.find(L"Quit NoCaps anyway?") != std::wstring::npos);
    fakeLastActivePopup = fakePopupWindow();
    modalUiOpen = true;
    assert(windowProcedure(fakeWindow(), WM_CLOSE, 0, 0) == 0 && destroyWindowCalls == 0 && messageBoxCalls == 1
           && getLastActivePopupCalls == 1 && setForegroundCalls == 1 && lastForegroundWindow == fakePopupWindow());
    modalUiOpen = false;
    acceptedCount = std::numeric_limits<UINT>::max();
    fakeTrackCommand = 0;
    assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(40, 50), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(!control.syntheticLeftDown && !releaseErrorPending && lastError == nullptr && !safetyTimerRunning);
    assert(wideStringsEqual(trayStatusText(), L"Paused"));
    assert(trayCalls.size() == 2 && trayCalls[1].message == NIM_MODIFY
           && trayCalls[1].tip == std::wstring(appTitle) + L" - Paused");
    assert(menuItems.size() == 6 && menuItems[0].text == std::wstring(appTitle) + L" - Paused");

    // handleClose Control failure + recovery via safetyTimer while confirmation dialog is open + IDNO leaves clean Paused state.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    acceptedCount = 0;
    fakeMessageBoxResult = IDNO;
    onMessageBox = []() {
        assert(modalUiOpen && releaseErrorPending && lastError != nullptr);
        acceptedCount = std::numeric_limits<UINT>::max();
        assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
        assert(!control.syntheticLeftDown && !releaseErrorPending && lastError == nullptr && !safetyTimerRunning);
    };
    assert(windowProcedure(fakeWindow(), WM_CLOSE, 0, 0) == 0);
    assert(!modalUiOpen && destroyWindowCalls == 0 && !releaseErrorPending && lastError == nullptr);
    assert(wideStringsEqual(trayStatusText(), L"Paused")
           && trayCalls.size() == 2 && trayCalls[1].tip == std::wstring(appTitle) + L" - Paused");

    // handleClose Control failure + recovery via keyboard removal (WM_DEVICECHANGE) clears stale release error too.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    acceptedCount = 0;
    fakeMessageBoxResult = IDNO;
    assert(windowProcedure(fakeWindow(), WM_CLOSE, 0, 0) == 0);
    assert(control.syntheticLeftDown && releaseErrorPending && lastError != nullptr && safetyTimerRunning);
    acceptedCount = std::numeric_limits<UINT>::max();
    assert(windowProcedure(fakeWindow(), WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&keyboardRemoved)) == TRUE);
    assert(!control.syntheticLeftDown && !releaseErrorPending && lastError == nullptr && !safetyTimerRunning);
    assert(trayCalls.size() == 2 && trayCalls[1].tip == std::wstring(appTitle) + L" - Paused");

    // handleClose escapeReleasePending variant: IDNO keeps running & clears on recovery; IDYES destroys cleanly.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    escapeReleasePending = true;
    acceptedCount = 0;
    fakeMessageBoxResult = IDNO;
    assert(windowProcedure(fakeWindow(), WM_COMMAND, MAKEWPARAM(quitCommand, 0), 0) == 0);
    assert(hook == nullptr && destroyWindowCalls == 0 && escapeReleasePending && !enabled && releaseErrorPending);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval && workingSetTrims == 1);
    assert(messageBoxCalls == 1
           && lastMessageBoxFlags == static_cast<UINT>(MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2)
           && lastMessageBoxText.find(L"Escape could not be released") != std::wstring::npos
           && lastMessageBoxText.find(L"Quit NoCaps anyway?") != std::wstring::npos);
    assert(lastError != nullptr
           && std::wstring(lastError).find(L"Escape could not be released") != std::wstring::npos
           && std::wstring(lastError).find(L"Quit NoCaps anyway?") == std::wstring::npos);
    acceptedCount = std::numeric_limits<UINT>::max();
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(!escapeReleasePending && !releaseErrorPending && lastError == nullptr && !safetyTimerRunning);
    assert(trayCalls.size() == 2 && trayCalls[1].tip == std::wstring(appTitle) + L" - Paused");

    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    escapeReleasePending = true;
    acceptedCount = 0;
    fakeMessageBoxResult = IDYES;
    assert(windowProcedure(fakeWindow(), WM_CLOSE, 0, 0) == 0);
    assert(hook == nullptr && destroyWindowCalls == 1 && workingSetTrims == 0 && messageBoxCalls == 1);
    assert(lastMessageBoxFlags == static_cast<UINT>(MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2)
           && lastMessageBoxText.find(L"Escape could not be released") != std::wstring::npos
           && lastMessageBoxText.find(L"Quit NoCaps anyway?") != std::wstring::npos);

    // Unrelated SendInput failure errors (and Caps Lock ON errors) must NOT be prematurely cleared when pending keys release.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    assert(interceptKey(caps, true));
    acceptedCount = 1;
    fakeTicks = 1020;
    assert(interceptKey(caps, false) && escapeReleasePending && !enabled && !releaseErrorPending);
    assert(lastError != nullptr
           && std::wstring(lastError).find(L"Windows could not send a key") != std::wstring::npos);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
    acceptedCount = 0;
    refresh();
    assert(escapeReleasePending && lastError != nullptr && !releaseErrorPending && trayCalls.size() == 1);
    acceptedCount = std::numeric_limits<UINT>::max();
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(!escapeReleasePending && !safetyTimerRunning && !releaseErrorPending);
    assert(lastError != nullptr
           && std::wstring(lastError).find(L"Windows could not send a key") != std::wstring::npos);
    assert(wideStringsEqual(trayStatusText(), L"Needs attention"));
    assert(trayCalls.size() == 1 && trayCalls[0].tip == lastError);
    fakeTrackCommand = 0;
    assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(20, 30), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(menuItems.size() == 7 && menuItems[0].text == std::wstring(appTitle) + L" - Needs attention"
           && menuItems[4].id == errorCommand && menuItems[4].text == L"&Show Error...");

    // Partial SendInput failure on chord promotion preserves its SendInput error even after showMenu() releases Control.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    assert(interceptKey(caps, true));
    acceptedCount = 1;
    assert(!interceptKey(keyA, true) && control.syntheticLeftDown && !enabled && !releaseErrorPending);
    assert(lastError != nullptr
           && std::wstring(lastError).find(L"Windows could not send a key") != std::wstring::npos);
    acceptedCount = 0;
    assert(windowProcedure(fakeWindow(), refreshMessage, 0, 0) == 0);
    assert(!behavior.isPressed() && !capsDown && control.syntheticLeftDown && safetyTimerRunning);
    acceptedCount = std::numeric_limits<UINT>::max();
    fakeTrackCommand = 0;
    assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(25, 35), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(!control.syntheticLeftDown && !safetyTimerRunning && !releaseErrorPending);
    assert(lastError != nullptr
           && std::wstring(lastError).find(L"Windows could not send a key") != std::wstring::npos);
    assert(menuItems.size() == 7 && menuItems[0].text == std::wstring(appTitle) + L" - Needs attention"
           && menuItems[4].id == errorCommand);

    // setFailure() and toggleCommand always clear releaseErrorPending so subsequent unrelated errors stay visible.
    resetCheck();
    releaseErrorPending = true;
    setFailure(capsLockOnError);
    assert(!releaseErrorPending && lastError != nullptr && wideStringsEqual(lastError, capsLockOnError));
    refresh();
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError));
    releaseErrorPending = true;
    assert(windowProcedure(fakeWindow(), WM_COMMAND, MAKEWPARAM(toggleCommand, 0), 0) == 0);
    assert(!releaseErrorPending && lastError == nullptr && enabled && acceptingInput);

    // WM_QUERYENDSESSION / WM_ENDSESSION remain 100% non-blocking even when key release fails.
    resetCheck();
    hook = fakeKeyHook();
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    acceptedCount = 0;
    assert(windowProcedure(fakeWindow(), WM_QUERYENDSESSION, 0, 0) == TRUE);
    assert(endingSession && hook == nullptr && control.syntheticLeftDown && messageBoxCalls == 0);
    assert(windowProcedure(fakeWindow(), WM_ENDSESSION, TRUE, 0) == 0);
    assert(endingSession && destroyWindowCalls == 1 && messageBoxCalls == 0);

    // WM_ENDSESSION(TRUE) marks endingSession and destroys window; endingSession suppresses tray-retry timer.
    resetCheck();
    endingSession = true;
    resetTrayState();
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
    setAsyncKeyDown(VK_LCONTROL, true);
    assert(!interceptKey(altGrMenu, true));
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(behavior.isHoldingControl() && !control.syntheticLeftDown && capturedInputs.empty());
    setAsyncKeyDown(VK_LCONTROL, false);
    assert(interceptKey(altGrCtrl, false) && !control.physicalLeftDown && control.syntheticLeftDown);
    assert(!interceptKey(altGrMenu, false));
    assert(interceptKey(caps, false) && !control.syntheticLeftDown && capturedInputs.size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, true);

    // 9. LaunchCommand, launchesAtLogin, toggleLogin, formatTrayTip, showMenu, and WM_DESTROY cleanup.
    resetCheck();
    {
        LaunchCommand cmd;
        assert(cmd.load());
        assert(modulePathCalls == 1);
        const std::wstring expectedQuoted = L"\"" + fakeModulePath + L"\"";
        assert(wideStringsEqual(cmd.data(), expectedQuoted.c_str()));
        assert(cmd.byteLength() == static_cast<DWORD>((expectedQuoted.size() + 1) * sizeof(wchar_t)));

        // Exact MAX_PATH - 1 fits in shortBuffer_ without heap allocation.
        modulePathCalls = 0;
        fakeModulePath = std::wstring(MAX_PATH - 1, L'a');
        assert(cmd.load() && modulePathCalls == 1);
        const std::wstring expectedBoundary = L"\"" + fakeModulePath + L"\"";
        assert(wideStringsEqual(cmd.data(), expectedBoundary.c_str()));
        assert(cmd.byteLength() == static_cast<DWORD>((expectedBoundary.size() + 1) * sizeof(wchar_t)));

        // Exact MAX_PATH and > MAX_PATH fall back to heap buffer.
        modulePathCalls = 0;
        fakeModulePath = std::wstring(MAX_PATH, L'b');
        assert(cmd.load() && modulePathCalls == 2);
        const std::wstring expectedExactMax = L"\"" + fakeModulePath + L"\"";
        assert(wideStringsEqual(cmd.data(), expectedExactMax.c_str()));

        modulePathCalls = 0;
        fakeModulePath = L"\\\\?\\C:\\" + std::wstring(MAX_PATH + 80, L'x') + L"\\NoCaps.exe";
        assert(cmd.load() && modulePathCalls == 2);
        const std::wstring expectedLong = L"\"" + fakeModulePath + L"\"";
        assert(wideStringsEqual(cmd.data(), expectedLong.c_str()));
        assert(cmd.byteLength() == static_cast<DWORD>((expectedLong.size() + 1) * sizeof(wchar_t)));

        // Reloading a short path resets cleanly.
        modulePathCalls = 0;
        fakeModulePath = L"C:\\NoCaps.exe";
        assert(cmd.load() && modulePathCalls == 1 && wideStringsEqual(cmd.data(), L"\"C:\\NoCaps.exe\""));

        // Empty path, API failure, and >= modulePathCapacity overflow all fail cleanly.
        fakeModulePath.clear();
        assert(!cmd.load() && cmd.data() == nullptr);
        fakeModulePath = L"C:\\NoCaps.exe";
        modulePathSucceeds = false;
        assert(!cmd.load() && cmd.data() == nullptr);
        modulePathSucceeds = true;
        modulePathCalls = 0;
        fakeModulePath = std::wstring(modulePathCapacity, L'z');
        assert(!cmd.load() && cmd.data() == nullptr && modulePathCalls == 2);
    }

    // launchesAtLogin: missing key, short match/case-insensitive match/mismatch, ERROR_MORE_DATA long values, oversized rejection, error.
    resetCheck();
    {
        LaunchCommand unloadedCmd;
        assert(!launchesAtLogin(unloadedCmd) && regGetCalls == 0);

        LaunchCommand shortCmd;
        assert(shortCmd.load());
        assert(!launchesAtLogin(shortCmd) && regGetCalls == 1);
        fakeLoginValuePresent = true;
        fakeLoginValue = std::wstring(shortCmd.data());
        assert(launchesAtLogin(shortCmd) && regGetCalls == 2);
        // Case-insensitive match on drive, directories, and executable name.
        fakeLoginValue = L"\"c:\\program files\\nocaps\\nocaps.exe\"";
        assert(launchesAtLogin(shortCmd) && regGetCalls == 3);
        fakeLoginValue = L"\"c:\\PROGRAM files\\NoCaps\\NOCAPS.EXE\"";
        assert(launchesAtLogin(shortCmd) && regGetCalls == 4);
        fakeLoginValue = fakeModulePath; // unquoted mismatch
        assert(!launchesAtLogin(shortCmd) && regGetCalls == 5);
        fakeLoginValue = L"\"C:\\Other\\NoCaps.exe\"";
        assert(!launchesAtLogin(shortCmd) && regGetCalls == 6);

        // Long registry value triggers ERROR_MORE_DATA and heap read, returning false against shortCmd.
        regGetCalls = 0;
        fakeLoginValue = L"\"" + std::wstring(MAX_PATH + 60, L'q') + L"\"";
        assert(!launchesAtLogin(shortCmd) && regGetCalls == 2);

        // Long LaunchCommand matching (exact & mixed-case) and mismatching long registry value.
        fakeModulePath = L"\\\\?\\C:\\" + std::wstring(MAX_PATH + 80, L'p') + L"\\NoCaps.exe";
        LaunchCommand longCmd;
        assert(longCmd.load());
        regGetCalls = 0;
        fakeLoginValue = std::wstring(longCmd.data());
        assert(launchesAtLogin(longCmd) && regGetCalls == 2);
        regGetCalls = 0;
        fakeLoginValue = L"\"\\\\?\\c:\\" + std::wstring(MAX_PATH + 80, L'P') + L"\\nocaps.exe\"";
        assert(launchesAtLogin(longCmd) && regGetCalls == 2);
        regGetCalls = 0;
        fakeLoginValue[10] = L'Q';
        assert(!launchesAtLogin(longCmd) && regGetCalls == 2);
        // Short registry value against long command fails on first call without heap allocation.
        regGetCalls = 0;
        fakeLoginValue = L"\"C:\\NoCaps.exe\"";
        assert(!launchesAtLogin(longCmd) && regGetCalls == 1);
        // Oversized registry value (> modulePathCapacity + 3) is rejected without second RegGetValueW call.
        regGetCalls = 0;
        fakeLoginValue = std::wstring(modulePathCapacity + 10, L'w');
        assert(!launchesAtLogin(longCmd) && regGetCalls == 1);
        // Registry access error fails closed.
        regGetCalls = 0;
        regGetStatusOverride = ERROR_ACCESS_DENIED;
        assert(!launchesAtLogin(shortCmd) && regGetCalls == 1);
    }

    // toggleLogin: enable, disable, case-insensitive unregister (short & >MAX_PATH), error handling without overwriting lastError.
    resetCheck();
    hook = fakeKeyHook();
    assert(toggleLogin());
    assert(regSetCalls == 1 && regDeleteCalls == 0 && fakeLoginValuePresent);
    assert(fakeLoginValue == L"\"" + fakeModulePath + L"\"");
    assert(messageBoxCalls == 0 && lastError == nullptr && enabled && acceptingInput);
    assert(toggleLogin());
    assert(regSetCalls == 1 && regDeleteCalls == 1 && !fakeLoginValuePresent);
    assert(messageBoxCalls == 0 && lastError == nullptr && enabled && acceptingInput);

    // Differently-cased registered short path unregisters cleanly via RegDeleteKeyValueW instead of overwriting.
    regSetCalls = regDeleteCalls = 0;
    fakeLoginValuePresent = true;
    fakeLoginValue = L"\"c:\\program files\\nocaps\\nocaps.exe\"";
    assert(toggleLogin());
    assert(regSetCalls == 0 && regDeleteCalls == 1 && !fakeLoginValuePresent);
    assert(messageBoxCalls == 0 && lastError == nullptr && enabled && acceptingInput);

    // Differently-cased registered >MAX_PATH path (ERROR_MORE_DATA) also unregisters cleanly.
    regSetCalls = regDeleteCalls = 0;
    fakeModulePath = L"\\\\?\\C:\\" + std::wstring(MAX_PATH + 80, L'p') + L"\\NoCaps.exe";
    fakeLoginValuePresent = true;
    fakeLoginValue = L"\"\\\\?\\c:\\" + std::wstring(MAX_PATH + 80, L'P') + L"\\nocaps.exe\"";
    assert(toggleLogin());
    assert(regSetCalls == 0 && regDeleteCalls == 1 && !fakeLoginValuePresent);
    assert(messageBoxCalls == 0 && lastError == nullptr && enabled && acceptingInput);
    fakeModulePath = L"C:\\Program Files\\NoCaps\\NoCaps.exe";

    // Registry write failure warns user while leaving remapping active and lastError untouched.
    regSetStatus = ERROR_ACCESS_DENIED;
    assert(!toggleLogin());
    assert(messageBoxCalls == 1 && lastMessageBoxText == L"Could not change Launch at Login.");
    assert(lastError == nullptr && enabled && acceptingInput && !fakeLoginValuePresent);

    // Registry delete failure while paused with an existing remapping error preserves lastError.
    regSetStatus = ERROR_SUCCESS;
    fakeLoginValuePresent = true;
    fakeLoginValue = L"\"" + fakeModulePath + L"\"";
    enabled = false;
    acceptingInput = false;
    hook = nullptr;
    lastError = capsLockOnError;
    regDeleteStatus = ERROR_ACCESS_DENIED;
    assert(!toggleLogin());
    assert(messageBoxCalls == 2 && lastMessageBoxText == L"Could not change Launch at Login.");
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError) && !enabled);

    // LaunchCommand failure inside toggleLogin warns without writing registry or overwriting lastError.
    regDeleteStatus = ERROR_SUCCESS;
    regSetCalls = regDeleteCalls = 0;
    modulePathSucceeds = false;
    assert(!toggleLogin());
    assert(regSetCalls == 0 && regDeleteCalls == 0 && messageBoxCalls == 3);
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError));

    // WM_COMMAND loginCommand trims once on success while active, and does not double-trim on failure.
    resetCheck();
    hook = fakeKeyHook();
    assert(windowProcedure(nullptr, WM_COMMAND, MAKEWPARAM(loginCommand, 0), 0) == 0);
    assert(fakeLoginValuePresent && workingSetTrims == 1 && messageBoxCalls == 0);
    regDeleteStatus = ERROR_ACCESS_DENIED;
    assert(windowProcedure(nullptr, WM_COMMAND, MAKEWPARAM(loginCommand, 0), 0) == 0);
    assert(messageBoxCalls == 1 && workingSetTrims == 2);

    // formatTrayTip: normal formatting, direct lastError formatting, exact-fit & truncation boundaries, and null/empty safety.
    resetCheck();
    {
        wchar_t normal[trayTipCapacity];
        formatTrayTip(normal, L"Active");
        const std::wstring expected = std::wstring(appTitle) + L" - Active";
        assert(wideStringsEqual(normal, expected.c_str()));

        wchar_t exact[sizeof(appTitle) / sizeof(wchar_t) + 3 + 6]; // appTitle + " - " + "Paused" (NUL counted in appTitle)
        formatTrayTip(exact, L"Paused");
        assert(wideStringsEqual(exact, (std::wstring(appTitle) + L" - Paused").c_str()));

        wchar_t truncated[12];
        formatTrayTip(truncated, L"Waiting for your desktop");
        const std::wstring expectedPrefix = (std::wstring(appTitle) + L" - Waiting for your desktop").substr(0, 11);
        assert(wideStringsEqual(truncated, expectedPrefix.c_str()) && truncated[11] == L'\0');

        wchar_t single[1];
        formatTrayTip(single, L"Active");
        assert(single[0] == L'\0');
        formatTrayTip(single, L"Needs attention", capsLockOnError);
        assert(single[0] == L'\0');

        wchar_t nullStatus[64];
        formatTrayTip(nullStatus, nullptr);
        assert(wideStringsEqual(nullStatus, (std::wstring(appTitle) + L" - ").c_str()));

        // Direct error formatting surfaces lastError verbatim up to Capacity - 1 chars.
        wchar_t directError[trayTipCapacity];
        formatTrayTip(directError, L"Needs attention", capsLockOnError);
        assert(wideStringsEqual(directError, capsLockOnError));

        constexpr wchar_t longestError[] =
            L"Windows could not send a key. NoCaps is paused. Elevated apps and secure desktops are not supported.";
        formatTrayTip(directError, L"Needs attention", longestError);
        assert(wideStringsEqual(directError, longestError));

        // Exact 127-char error fits completely; 128+ char error truncates cleanly to 127 chars + NUL.
        const std::wstring exact127(trayTipCapacity - 1, L'A');
        formatTrayTip(directError, L"Needs attention", exact127.c_str());
        assert(wideStringsEqual(directError, exact127.c_str()) && directError[trayTipCapacity - 1] == L'\0');

        const std::wstring overlongError = exact127 + L"BCD";
        formatTrayTip(directError, L"Needs attention", overlongError.c_str());
        assert(wideStringsEqual(directError, exact127.c_str()) && directError[trayTipCapacity - 1] == L'\0');

        wchar_t truncatedError[12];
        formatTrayTip(truncatedError, L"Needs attention", capsLockOnError);
        const std::wstring expectedErrorPrefix = std::wstring(capsLockOnError).substr(0, 11);
        assert(wideStringsEqual(truncatedError, expectedErrorPrefix.c_str()) && truncatedError[11] == L'\0');

        // Empty error falls back to "<appTitle> - <status>".
        wchar_t emptyError[trayTipCapacity];
        formatTrayTip(emptyError, L"Needs attention", L"");
        assert(wideStringsEqual(emptyError, (std::wstring(appTitle) + L" - Needs attention").c_str()));
    }

    // showMenu: live status header text, case-insensitive Launch at Login check, WM_CONTEXTMENU keyboard anchor vs cursor fallback,
    // command posting, modalUiOpen guard, Show Error... visibility, and stale-state / external Caps Lock refresh.
    resetCheck();
    fakeLoginValuePresent = true;
    fakeLoginValue = L"\"c:\\program files\\nocaps\\nocaps.exe\"";
    fakeTrackCommand = static_cast<BOOL>(toggleCommand);
    assert(windowProcedure(nullptr, trayMessage, packAnchor(-120, 40), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(createMenuCalls == 1 && destroyMenuCalls == 1 && setForegroundCalls == 1 && trackMenuCalls == 1);
    assert(getCursorPosCalls == 0 && lastTrackPoint.x == -120 && lastTrackPoint.y == 40);
    assert(lastTrackFlags == static_cast<UINT>(TPM_RETURNCMD | TPM_RIGHTBUTTON));
    assert(modalUiOpenDuringTrack && !modalUiOpen);
    assert(menuItems.size() == 6);
    assert(menuItems[0].flags == static_cast<UINT>(MF_STRING | MF_DISABLED | MF_GRAYED)
           && menuItems[0].text == std::wstring(appTitle) + L" - Active");
    assert(menuItems[2].id == toggleCommand && (menuItems[2].flags & static_cast<UINT>(MF_CHECKED)) != 0
           && menuItems[2].text == L"&Enable NoCaps");
    assert(menuItems[3].id == loginCommand && (menuItems[3].flags & static_cast<UINT>(MF_CHECKED)) != 0
           && menuItems[3].text == L"&Launch at Login");
    assert(menuItems[5].id == quitCommand && menuItems[5].text == L"&Quit NoCaps");
    assert(postedMessages.size() == 2 && postedMessages[0] == WM_NULL && postedWParams[0] == 0
           && postedMessages[1] == WM_COMMAND && postedWParams[1] == toggleCommand);
    assert(workingSetTrims == 0);

    // Normal showMenu does not query WTS when sessionActive is already true.
    assert(wtsQueryCalls == 0 && wtsFreeCalls == 0);

    // querySessionIsActive covers WTSActive, WTSDisconnected, short buffers, null buffers, and API failure.
    resetCheck();
    fakeSessionState = WTSActive;
    assert(querySessionIsActive() && wtsQueryCalls == 1 && wtsFreeCalls == 1);
    fakeSessionState = WTSDisconnected;
    assert(!querySessionIsActive() && wtsQueryCalls == 2 && wtsFreeCalls == 2);
    fakeSessionState = WTSActive;
    fakeSessionBytesOverride = sizeof(WTS_CONNECTSTATE_CLASS) - 1;
    assert(!querySessionIsActive() && wtsQueryCalls == 3 && wtsFreeCalls == 3);
    fakeSessionBytesOverride = sizeof(WTS_CONNECTSTATE_CLASS);
    wtsQueryReturnsNullBuffer = true;
    assert(!querySessionIsActive() && wtsQueryCalls == 4 && wtsFreeCalls == 3);
    wtsQueryReturnsNullBuffer = false;
    wtsQuerySucceeds = false;
    assert(!querySessionIsActive() && wtsQueryCalls == 5 && wtsFreeCalls == 3);

    // Opening the menu after a missed resume broadcast (sleeping == true) self-heals sleeping and restores Active.
    resetCheck();
    sleeping = true;
    acceptingInput = false;
    hook = nullptr;
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialPaused;
    formatTrayTip(lastTrayTip, L"Waiting for your desktop");
    fakeTrackCommand = 0;
    assert(windowProcedure(nullptr, trayMessage, packAnchor(120, 220), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(!sleeping && sessionActive && enabled && acceptingInput && hook == fakeKeyHook() && hookInstalls == 1);
    assert(wtsQueryCalls == 0 && wtsFreeCalls == 0);
    assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_MODIFY
           && trayCalls[0].icon == initialActive && trayCalls[0].tip == std::wstring(appTitle) + L" - Active");
    assert(menuItems.size() == 6 && menuItems[0].text == std::wstring(appTitle) + L" - Active");

    // Opening the menu after a missed session-unlock/connect broadcast (!sessionActive) re-queries WTS and self-heals.
    resetCheck();
    sessionActive = false;
    acceptingInput = false;
    hook = nullptr;
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialPaused;
    formatTrayTip(lastTrayTip, L"Waiting for your desktop");
    fakeSessionState = WTSActive;
    fakeTrackCommand = 0;
    assert(windowProcedure(nullptr, trayMessage, packAnchor(130, 230), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(sessionActive && enabled && acceptingInput && hook == fakeKeyHook() && hookInstalls == 1);
    assert(wtsQueryCalls == 1 && wtsFreeCalls == 1);
    assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_MODIFY
           && trayCalls[0].icon == initialActive && trayCalls[0].tip == std::wstring(appTitle) + L" - Active");
    assert(menuItems.size() == 6 && menuItems[0].text == std::wstring(appTitle) + L" - Active");

    // Opening the menu when both sleeping and !sessionActive are stale heals both at once.
    resetCheck();
    sleeping = true;
    sessionActive = false;
    acceptingInput = false;
    hook = nullptr;
    fakeSessionState = WTSActive;
    assert(windowProcedure(nullptr, trayMessage, packAnchor(135, 235), MAKELPARAM(NIN_SELECT, 1)) == 0);
    assert(!sleeping && sessionActive && acceptingInput && hook == fakeKeyHook() && wtsQueryCalls == 1 && wtsFreeCalls == 1);
    assert(menuItems.size() == 6 && menuItems[0].text == std::wstring(appTitle) + L" - Active");

    // Opening the menu when !sessionActive and WTS still reports disconnected (or fails) keeps sessionActive false.
    resetCheck();
    sessionActive = false;
    acceptingInput = false;
    hook = nullptr;
    fakeSessionState = WTSDisconnected;
    assert(windowProcedure(nullptr, trayMessage, packAnchor(140, 240), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(!sessionActive && !acceptingInput && hook == nullptr && hookInstalls == 0 && wtsQueryCalls == 1 && wtsFreeCalls == 1);
    assert(menuItems.size() == 6 && menuItems[0].text == std::wstring(appTitle) + L" - Waiting for your desktop");

    resetCheck();
    sessionActive = false;
    acceptingInput = false;
    hook = nullptr;
    wtsQuerySucceeds = false;
    assert(windowProcedure(nullptr, trayMessage, packAnchor(141, 241), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(!sessionActive && !acceptingInput && hook == nullptr && hookInstalls == 0 && wtsQueryCalls == 1 && wtsFreeCalls == 0);
    assert(menuItems.size() == 6 && menuItems[0].text == std::wstring(appTitle) + L" - Waiting for your desktop");

    // Opening the menu on a non-interactive Winlogon desktop returns early without mutating state,
    // querying WTS, arming the safety timer, or tracking a popup menu on the background desktop.
    resetCheck();
    sleeping = true;
    sessionActive = false;
    acceptingInput = false;
    hook = nullptr;
    fakeSessionState = WTSActive;
    fakeInputDesktop = L"Winlogon";
    assert(windowProcedure(nullptr, trayMessage, packAnchor(142, 242), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(sleeping && !sessionActive && !acceptingInput && hook == nullptr && !safetyTimerRunning
           && safetyTimerSets == 0 && wtsQueryCalls == 0 && createMenuCalls == 0 && trackMenuCalls == 0
           && setForegroundCalls == 0 && menuItems.empty() && workingSetTrims == 0);

    // Stale sleeping + Caps Lock toggled ON transitions cleanly to Needs attention on menu open.
    resetCheck();
    sleeping = true;
    acceptingInput = false;
    hook = nullptr;
    fakeCapsKeyState = 1;
    assert(windowProcedure(nullptr, trayMessage, packAnchor(143, 243), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(!sleeping && !enabled && !acceptingInput && hook == nullptr);
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError));
    assert(menuItems.size() == 7 && menuItems[0].text == std::wstring(appTitle) + L" - Needs attention");

    // Intentionally paused with stale sleeping/!sessionActive heals both without auto-enabling, so toggleCommand enables cleanly.
    resetCheck();
    enabled = false;
    sleeping = true;
    sessionActive = false;
    acceptingInput = false;
    hook = nullptr;
    fakeSessionState = WTSActive;
    assert(windowProcedure(nullptr, trayMessage, packAnchor(144, 244), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(!enabled && !sleeping && sessionActive && !acceptingInput && hook == nullptr && wtsQueryCalls == 1);
    assert(menuItems.size() == 6 && menuItems[0].text == std::wstring(appTitle) + L" - Paused");
    assert(windowProcedure(nullptr, WM_COMMAND, MAKEWPARAM(toggleCommand, 0), 0) == 0);
    assert(enabled && acceptingInput && hook == fakeKeyHook());

    // Opening the menu after an external Caps Lock toggle ON (e.g. in an elevated window) pauses immediately,
    // updates the tray icon + tooltip to capsLockOnError, keeps the menu header concise, and shows Show Error....
    resetCheck();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    fakeCapsKeyState = 1;
    fakeTrackCommand = 0;
    assert(windowProcedure(nullptr, trayMessage, packAnchor(200, 300), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(!enabled && !acceptingInput && hook == nullptr && hookUninstalls == 1 && hookInstalls == 0);
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError));
    assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_MODIFY
           && trayCalls[0].flags == static_cast<UINT>(NIF_ICON | NIF_TIP | NIF_SHOWTIP)
           && trayCalls[0].icon == initialPaused && trayCalls[0].tip == capsLockOnError);
    assert(menuItems.size() == 7);
    assert(menuItems[0].flags == static_cast<UINT>(MF_STRING | MF_DISABLED | MF_GRAYED)
           && menuItems[0].text == std::wstring(appTitle) + L" - Needs attention");
    assert(menuItems[2].id == toggleCommand && (menuItems[2].flags & static_cast<UINT>(MF_CHECKED)) == 0
           && menuItems[2].text == L"&Enable NoCaps");
    assert(menuItems[3].id == loginCommand && menuItems[3].text == L"&Launch at Login");
    assert(menuItems[4].id == errorCommand && menuItems[4].text == L"&Show Error...");
    assert(menuItems[6].id == quitCommand && menuItems[6].text == L"&Quit NoCaps");
    assert(workingSetTrims == 1);

    // Opening the menu while waiting for desktop recovers cleanly to Active when desktop is available and Caps Lock is off.
    resetCheck();
    acceptingInput = false;
    hook = nullptr;
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialPaused;
    formatTrayTip(lastTrayTip, L"Waiting for your desktop");
    assert(startSafetyTimer(fastSafetyInterval));
    fakeTrackCommand = static_cast<BOOL>(toggleCommand);
    assert(windowProcedure(nullptr, trayMessage, packAnchor(150, 250), MAKELPARAM(NIN_SELECT, 1)) == 0);
    assert(enabled && acceptingInput && hook == fakeKeyHook() && hookInstalls == 1 && !safetyTimerRunning);
    assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_MODIFY
           && trayCalls[0].flags == static_cast<UINT>(NIF_ICON | NIF_TIP | NIF_SHOWTIP)
           && trayCalls[0].icon == initialActive && trayCalls[0].tip == std::wstring(appTitle) + L" - Active");
    assert(menuItems.size() == 6 && menuItems[0].text == std::wstring(appTitle) + L" - Active");
    assert(workingSetTrims == 0);

    // Opening the menu while waiting for desktop with Caps Lock toggled ON transitions immediately to Needs attention.
    resetCheck();
    acceptingInput = false;
    hook = nullptr;
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialPaused;
    formatTrayTip(lastTrayTip, L"Waiting for your desktop");
    fakeCapsKeyState = 1;
    fakeTrackCommand = static_cast<BOOL>(errorCommand);
    assert(windowProcedure(nullptr, trayMessage, packAnchor(160, 260), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(!enabled && !acceptingInput && hook == nullptr && hookInstalls == 0);
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError));
    assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_MODIFY
           && trayCalls[0].flags == static_cast<UINT>(NIF_TIP | NIF_SHOWTIP)
           && trayCalls[0].tip == capsLockOnError);
    assert(menuItems.size() == 7 && menuItems[0].text == std::wstring(appTitle) + L" - Needs attention");
    assert(menuItems[4].id == errorCommand && menuItems[4].text == L"&Show Error...");
    assert(workingSetTrims == 0);

    // Opening the menu while physically holding Caps Lock must not disrupt the active press or uninstall the hook.
    resetCheck();
    hook = fakeKeyHook();
    assert(interceptKey(caps, true) && behavior.isPending() && capsDown);
    fakeCapsKeyState = 1;
    fakeTrackCommand = 0;
    assert(windowProcedure(nullptr, trayMessage, packAnchor(50, 60), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(enabled && acceptingInput && hook == fakeKeyHook() && hookUninstalls == 0);
    assert(behavior.isPending() && capsDown && lastError == nullptr && workingSetTrims == 0);
    assert(menuItems.size() == 6 && menuItems[0].text == std::wstring(appTitle) + L" - Active");

    // Opening the menu (or focusing a modal) while the input desktop is Winlogon is a clean UI no-op.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    fakeInputDesktop = L"Winlogon";
    fakeTrackCommand = 0;
    assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(70, 80), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(enabled && acceptingInput && hook == fakeKeyHook() && hookUninstalls == 0 && !safetyTimerRunning
           && createMenuCalls == 0 && trackMenuCalls == 0 && setForegroundCalls == 0
           && trayCalls.empty() && menuItems.empty() && workingSetTrims == 0);
    modalUiOpen = true;
    fakeLastActivePopup = fakePopupWindow();
    assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(70, 80), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(getLastActivePopupCalls == 0 && setForegroundCalls == 0 && createMenuCalls == 0 && trackMenuCalls == 0
           && modalUiOpen);

    // Paused state + NIN_KEYSELECT anchor + Caps Lock ON stays Paused (user intentionally paused) and trims working set on cancel.
    resetCheck();
    enabled = false;
    acceptingInput = false;
    fakeCapsKeyState = 1;
    fakeTrackCommand = 0;
    assert(windowProcedure(nullptr, trayMessage, packAnchor(900, 1040), MAKELPARAM(NIN_KEYSELECT, 1)) == 0);
    assert(getCursorPosCalls == 0 && lastTrackPoint.x == 900 && lastTrackPoint.y == 1040);
    assert(lastError == nullptr && !enabled && menuItems.size() == 6);
    assert(menuItems[0].flags == static_cast<UINT>(MF_STRING | MF_DISABLED | MF_GRAYED)
           && menuItems[0].text == std::wstring(appTitle) + L" - Paused");
    assert(menuItems[2].id == toggleCommand && (menuItems[2].flags & static_cast<UINT>(MF_CHECKED)) == 0);
    assert(menuItems[3].id == loginCommand && (menuItems[3].flags & static_cast<UINT>(MF_CHECKED)) == 0);
    assert(postedMessages.size() == 1 && postedMessages[0] == WM_NULL && workingSetTrims == 1);

    // Waiting for your desktop + NIN_SELECT negative-Y anchor + Caps pressed skips working-set trim on cancel.
    resetCheck();
    acceptingInput = false;
    behavior.press(1000);
    assert(windowProcedure(nullptr, trayMessage, packAnchor(12, -34), MAKELPARAM(NIN_SELECT, 1)) == 0);
    assert(getCursorPosCalls == 0 && lastTrackPoint.x == 12 && lastTrackPoint.y == -34);
    assert(menuItems.size() == 6
           && menuItems[0].flags == static_cast<UINT>(MF_STRING | MF_DISABLED | MF_GRAYED)
           && menuItems[0].text == std::wstring(appTitle) + L" - Waiting for your desktop");
    assert(menuItems[2].id == toggleCommand && (menuItems[2].flags & static_cast<UINT>(MF_CHECKED)) != 0);
    assert(workingSetTrims == 0);

    // Needs attention state shows Show Error..., and anchor == 0 falls back to GetCursorPos for WM_CONTEXTMENU & NIN_SELECT.
    resetCheck();
    enabled = false;
    acceptingInput = false;
    lastError = capsLockOnError;
    fakeCursorPos = {640, 480};
    fakeTrackCommand = static_cast<BOOL>(errorCommand);
    assert(windowProcedure(nullptr, trayMessage, 0, MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(getCursorPosCalls == 1 && lastTrackPoint.x == 640 && lastTrackPoint.y == 480);
    assert(menuItems.size() == 7);
    assert(menuItems[0].flags == static_cast<UINT>(MF_STRING | MF_DISABLED | MF_GRAYED)
           && menuItems[0].text == std::wstring(appTitle) + L" - Needs attention");
    assert(menuItems[2].id == toggleCommand && (menuItems[2].flags & static_cast<UINT>(MF_CHECKED)) == 0
           && menuItems[2].text == L"&Enable NoCaps");
    assert(menuItems[4].id == errorCommand && menuItems[4].text == L"&Show Error...");
    assert(postedMessages.size() == 2 && postedMessages[1] == WM_COMMAND && postedWParams[1] == errorCommand);

    fakeCursorPos = {111, 222};
    assert(windowProcedure(nullptr, trayMessage, 0, MAKELPARAM(NIN_SELECT, 1)) == 0);
    assert(getCursorPosCalls == 2 && lastTrackPoint.x == 111 && lastTrackPoint.y == 222);

    // modalUiOpen guard focuses an owned modal popup instead of silently dropping tray clicks or stacking dialogs.
    resetCheck();
    modalUiOpen = true;
    // window == nullptr aborts safely without querying GetLastActivePopup or focusing.
    showMenu(packAnchor(10, 20));
    assert(createMenuCalls == 0 && trackMenuCalls == 0 && getLastActivePopupCalls == 0 && setForegroundCalls == 0
           && postedMessages.empty() && workingSetTrims == 0 && modalUiOpen);

    // Owned modal popup (popup != nullptr && popup != window) is surfaced across WM_CONTEXTMENU, NIN_SELECT, NIN_KEYSELECT.
    resetCheck();
    window = fakeWindow();
    fakeLastActivePopup = fakePopupWindow();
    modalUiOpen = true;
    sleeping = true;
    sessionActive = false;
    assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(10, 20), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(getLastActivePopupCalls == 1 && lastActivePopupQuery == fakeWindow());
    assert(setForegroundCalls == 1 && lastForegroundWindow == fakePopupWindow());
    assert(createMenuCalls == 0 && trackMenuCalls == 0 && destroyMenuCalls == 0 && getCursorPosCalls == 0
           && postedMessages.empty() && workingSetTrims == 0 && wtsQueryCalls == 0);
    assert(sleeping && !sessionActive && modalUiOpen);
    assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(30, 40), MAKELPARAM(NIN_SELECT, 1)) == 0);
    assert(getLastActivePopupCalls == 2 && setForegroundCalls == 2 && lastForegroundWindow == fakePopupWindow());
    assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(50, 60), MAKELPARAM(NIN_KEYSELECT, 1)) == 0);
    assert(getLastActivePopupCalls == 3 && setForegroundCalls == 3 && lastForegroundWindow == fakePopupWindow());
    assert(createMenuCalls == 0 && trackMenuCalls == 0 && postedMessages.empty());

    // GetLastActivePopup returning window itself (e.g. open popup menu) or nullptr does not call SetForegroundWindow or open a second menu.
    fakeLastActivePopup = fakeWindow();
    lastForegroundWindow = nullptr;
    showMenu(packAnchor(70, 80));
    assert(getLastActivePopupCalls == 4 && lastActivePopupQuery == fakeWindow()
           && setForegroundCalls == 3 && lastForegroundWindow == nullptr
           && createMenuCalls == 0 && trackMenuCalls == 0 && postedMessages.empty());
    fakeLastActivePopup = nullptr;
    showMenu(packAnchor(90, 100));
    assert(getLastActivePopupCalls == 5 && lastActivePopupQuery == fakeWindow()
           && setForegroundCalls == 3 && lastForegroundWindow == nullptr
           && createMenuCalls == 0 && trackMenuCalls == 0 && postedMessages.empty());

    // showWarning while modalUiOpen == true focuses the active popup instead of stacking a second MessageBoxW.
    resetCheck();
    window = fakeWindow();
    fakeLastActivePopup = fakePopupWindow();
    modalUiOpen = true;
    showWarning(fakeWindow(), L"Second warning");
    assert(messageBoxCalls == 0 && workingSetTrims == 0);
    assert(getLastActivePopupCalls == 1 && lastActivePopupQuery == fakeWindow());
    assert(setForegroundCalls == 1 && lastForegroundWindow == fakePopupWindow());
    // Null warning message is a pure no-op even while modalUiOpen is true.
    showWarning(fakeWindow(), nullptr);
    assert(messageBoxCalls == 0 && getLastActivePopupCalls == 1 && setForegroundCalls == 1);
    // Popup equal to window, null popup, and null window do not call SetForegroundWindow.
    fakeLastActivePopup = fakeWindow();
    showWarning(fakeWindow(), L"Popup is owner");
    assert(messageBoxCalls == 0 && getLastActivePopupCalls == 2 && setForegroundCalls == 1);
    fakeLastActivePopup = nullptr;
    showWarning(fakeWindow(), L"No popup");
    assert(messageBoxCalls == 0 && getLastActivePopupCalls == 3 && setForegroundCalls == 1);
    window = nullptr;
    fakeLastActivePopup = fakePopupWindow();
    showWarning(nullptr, L"No window");
    assert(messageBoxCalls == 0 && getLastActivePopupCalls == 3 && setForegroundCalls == 1);

    // WM_COMMAND / WM_CLOSE warning paths while modalUiOpen == true focus the existing modal popup without stacking dialogs.
    resetCheck();
    window = fakeWindow();
    fakeLastActivePopup = fakePopupWindow();
    modalUiOpen = true;
    lastError = capsLockOnError;
    assert(windowProcedure(fakeWindow(), WM_COMMAND, MAKEWPARAM(errorCommand, 0), 0) == 0);
    assert(messageBoxCalls == 0 && getLastActivePopupCalls == 1 && setForegroundCalls == 1
           && lastForegroundWindow == fakePopupWindow());
    enabled = false;
    acceptingInput = false;
    fakeCapsKeyState = 1;
    assert(windowProcedure(fakeWindow(), WM_COMMAND, MAKEWPARAM(toggleCommand, 0), 0) == 0);
    assert(messageBoxCalls == 0 && getLastActivePopupCalls == 2 && setForegroundCalls == 2
           && lastForegroundWindow == fakePopupWindow());
    regSetStatus = ERROR_ACCESS_DENIED;
    assert(windowProcedure(fakeWindow(), WM_COMMAND, MAKEWPARAM(loginCommand, 0), 0) == 0);
    assert(messageBoxCalls == 0 && getLastActivePopupCalls == 3 && setForegroundCalls == 3
           && lastForegroundWindow == fakePopupWindow());
    escapeReleasePending = true;
    acceptedCount = 0;
    assert(windowProcedure(fakeWindow(), WM_CLOSE, 0, 0) == 0);
    assert(destroyWindowCalls == 0 && messageBoxCalls == 0 && getLastActivePopupCalls == 4
           && setForegroundCalls == 4 && lastForegroundWindow == fakePopupWindow());

    // Re-entrant tray click and warning during an active MessageBoxW focus the dialog without stacking UI.
    resetCheck();
    window = fakeWindow();
    fakeLastActivePopup = fakePopupWindow();
    onMessageBox = []() {
        assert(modalUiOpen);
        assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(15, 25), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
        assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(16, 26), MAKELPARAM(NIN_SELECT, 1)) == 0);
        showWarning(fakeWindow(), L"Nested warning");
        assert(messageBoxCalls == 1 && createMenuCalls == 0 && trackMenuCalls == 0);
        assert(getLastActivePopupCalls == 3 && setForegroundCalls == 3 && lastForegroundWindow == fakePopupWindow());
    };
    showWarning(fakeWindow(), L"First warning");
    assert(!modalUiOpen && messageBoxCalls == 1 && lastMessageBoxText == L"First warning");
    assert(getLastActivePopupCalls == 3 && setForegroundCalls == 3 && lastForegroundWindow == fakePopupWindow());
    assert(createMenuCalls == 0 && trackMenuCalls == 0 && workingSetTrims == 1);

    // Re-entrant showMenu/showWarning during an active TrackPopupMenu (GetLastActivePopup returns window) leave menu undisturbed.
    resetCheck();
    window = fakeWindow();
    fakeLastActivePopup = fakeWindow();
    fakeTrackCommand = 0;
    onTrackPopupMenu = []() {
        assert(modalUiOpen && setForegroundCalls == 1 && lastForegroundWindow == fakeWindow());
        showMenu(packAnchor(20, 30));
        showWarning(fakeWindow(), L"Warning during menu");
        assert(getLastActivePopupCalls == 2 && setForegroundCalls == 1 && lastForegroundWindow == fakeWindow());
        assert(createMenuCalls == 1 && trackMenuCalls == 1 && messageBoxCalls == 0);
    };
    showMenu(packAnchor(10, 20));
    assert(!modalUiOpen && createMenuCalls == 1 && trackMenuCalls == 1 && destroyMenuCalls == 1);
    assert(getLastActivePopupCalls == 2 && setForegroundCalls == 1 && lastForegroundWindow == fakeWindow());
    assert(messageBoxCalls == 0 && workingSetTrims == 1);

    // Normal showMenu and showWarning when modalUiOpen == false do not query GetLastActivePopup.
    resetCheck();
    window = fakeWindow();
    fakeLastActivePopup = fakePopupWindow();
    fakeTrackCommand = 0;
    showMenu(packAnchor(10, 20));
    assert(!modalUiOpen && getLastActivePopupCalls == 0 && setForegroundCalls == 1
           && lastForegroundWindow == fakeWindow() && createMenuCalls == 1 && trackMenuCalls == 1
           && destroyMenuCalls == 1 && workingSetTrims == 1);
    showWarning(fakeWindow(), L"Normal warning");
    assert(!modalUiOpen && getLastActivePopupCalls == 0 && setForegroundCalls == 1
           && messageBoxCalls == 1 && lastMessageBoxText == L"Normal warning" && workingSetTrims == 2);

    // CreatePopupMenu failure aborts cleanly.
    resetCheck();
    createPopupMenuSucceeds = false;
    showMenu(packAnchor(10, 20));
    assert(createMenuCalls == 1 && trackMenuCalls == 0 && destroyMenuCalls == 0 && postedMessages.empty());

    // WM_DESTROY cleanup: tears down hook, Control, desktopHook, powerNotify, deviceNotify, safetyTimer,
    // session notification, tray, both icons, and quits.
    resetCheck();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    iconDpi = 144;
    sessionNotificationRegistered = true;
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(control.syntheticLeftDown && safetyTimerRunning);
    assert(windowProcedure(fakeWindow(), WM_DESTROY, 0, 0) == 0);
    assert(hook == nullptr && hookUninstalls == 1 && !control.syntheticLeftDown);
    assert(desktopHook == nullptr && foregroundHook == nullptr && unhookWinEventCalls == 2);
    assert(unhookedWinEvents.size() == 2 && unhookedWinEvents[0] == fakeDesktopHook()
           && unhookedWinEvents[1] == fakeForegroundHook());
    assert(powerNotify == nullptr && unregisterPowerCalls == 1);
    assert(deviceNotify == nullptr && unregisterDeviceCalls == 1);
    assert(!safetyTimerRunning && safetyTimerKills == 1);
    assert(!sessionNotificationRegistered && wtsUnregisterCalls == 1 && lastWtsUnregisterWindow == fakeWindow());
    assert(wtsModule == nullptr && !wtsQuerySessionInformation && !wtsFreeMemory
           && !wtsRegisterSessionNotification && !wtsUnRegisterSessionNotification);
    assert(freeLibraryCalls == 1 && lastFreedModule == fakeWtsModule()
           && wtsUnregisterCallsAtFreeLibrary == 1 && openWtsModuleBalance == 0);
    assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_DELETE);
    assert(!trayRegistered && lastTrayTip[0] == L'\0' && lastTrayIcon == nullptr);
    assert(activeIcon == nullptr && pausedIcon == nullptr && iconDpi == 0);
    assert(destroyIconCalls == 2 && destroyedIcons.size() == 2
           && destroyedIcons[0] == initialActive && destroyedIcons[1] == initialPaused);
    assert(postQuitMessageCalls == 1 && lastQuitCode == 0);

    // WM_DESTROY with pausedIcon fallback (nullptr) and unregistered power/device/session/foreground notifications skips those cleanups cleanly.
    resetCheck();
    foregroundHook = nullptr;
    powerNotify = nullptr;
    deviceNotify = nullptr;
    sessionNotificationRegistered = false;
    activeIcon = initialActive;
    pausedIcon = nullptr;
    iconDpi = 96;
    assert(windowProcedure(fakeWindow(), WM_DESTROY, 0, 0) == 0);
    assert(desktopHook == nullptr && foregroundHook == nullptr && unhookWinEventCalls == 1
           && unhookedWinEvents.size() == 1 && unhookedWinEvents[0] == fakeDesktopHook());
    assert(powerNotify == nullptr && unregisterPowerCalls == 0);
    assert(deviceNotify == nullptr && unregisterDeviceCalls == 0);
    assert(!sessionNotificationRegistered && wtsUnregisterCalls == 0 && lastWtsUnregisterWindow == nullptr);
    assert(wtsModule == nullptr && !wtsQuerySessionInformation && !wtsFreeMemory
           && !wtsRegisterSessionNotification && !wtsUnRegisterSessionNotification);
    assert(freeLibraryCalls == 1 && lastFreedModule == fakeWtsModule() && openWtsModuleBalance == 0);
    assert(activeIcon == nullptr && pausedIcon == nullptr && iconDpi == 0);
    assert(destroyIconCalls == 1 && destroyedIcons.size() == 1 && destroyedIcons[0] == initialActive);
    assert(postQuitMessageCalls == 1 && lastQuitCode == 0);

    // 10. Graceful WTS session-monitoring registration retry (early Launch at Login before TermSrv binds).
    // Direct ensureSessionMonitoring: null handle, failure, success (active & disconnected), and idempotency.
    resetCheck();
    sessionNotificationRegistered = false;
    sessionActive = true;
    assert(!ensureSessionMonitoring(nullptr));
    assert(!sessionNotificationRegistered && !sessionActive && wtsRegisterCalls == 0 && wtsQueryCalls == 0);
    wtsRegisterSucceeds = false;
    sessionActive = true;
    assert(!ensureSessionMonitoring(fakeWindow()));
    assert(!sessionNotificationRegistered && !sessionActive);
    assert(wtsRegisterCalls == 1 && lastWtsRegisterWindow == fakeWindow()
           && lastWtsRegisterFlags == static_cast<DWORD>(NOTIFY_FOR_THIS_SESSION));
    assert(wtsQueryCalls == 0 && wtsFreeCalls == 0);
    wtsRegisterSucceeds = true;
    fakeSessionState = WTSActive;
    assert(ensureSessionMonitoring(fakeWindow()));
    assert(sessionNotificationRegistered && sessionActive && wtsRegisterCalls == 2 && wtsQueryCalls == 1 && wtsFreeCalls == 1);
    // Already registered -> idempotent no-op without re-registering or re-querying WTS.
    assert(ensureSessionMonitoring(fakeWindow()) && ensureSessionMonitoring(nullptr));
    assert(wtsRegisterCalls == 2 && wtsQueryCalls == 1 && wtsFreeCalls == 1);
    sessionNotificationRegistered = false;
    sessionActive = true;
    fakeSessionState = WTSDisconnected;
    assert(ensureSessionMonitoring(fakeWindow()));
    assert(sessionNotificationRegistered && !sessionActive && wtsRegisterCalls == 3 && wtsQueryCalls == 2 && wtsFreeCalls == 2);

    // Startup WTS registration failure stays safely paused without modal or hook, arms slowSafetyInterval,
    // shows paused tray icon + "Waiting for your session", and recovers automatically on WM_TIMER(safetyTimer).
    resetCheck();
    window = fakeWindow();
    sessionNotificationRegistered = false;
    sessionActive = false;
    acceptingInput = false;
    hook = nullptr;
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    resetTrayState();
    wtsRegisterSucceeds = false;
    assert(!ensureSessionMonitoring(window));
    refresh();
    assert(enabled && !sessionNotificationRegistered && !sessionActive && !acceptingInput);
    assert(hook == nullptr && hookInstalls == 0 && messageBoxCalls == 0 && lastError == nullptr);
    assert(wtsRegisterCalls == 2 && wtsQueryCalls == 0);
    assert(safetyTimerRunning && safetyTimerInterval == slowSafetyInterval
           && lastSafetyInterval == slowSafetyInterval && lastSafetyTolerance == slowSafetyTolerance);
    assert(trayRegistered && !trayShowsActiveIcon() && wideStringsEqual(trayStatusText(), L"Waiting for your session"));
    assert(trayCalls.size() == 2 && trayCalls[0].message == NIM_ADD && trayCalls[0].icon == initialPaused
           && trayCalls[0].tip == std::wstring(appTitle) + L" - Waiting for your session"
           && trayCalls[1].message == NIM_SETVERSION);
    // desktopSwitched stays quiet while waiting for TermSrv.
    postedMessages.clear();
    desktopSwitched(nullptr, EVENT_SYSTEM_DESKTOPSWITCH, nullptr, 0, 0, 0, 0);
    assert(postedMessages.empty());
    // Subsequent WM_TIMER retry succeeds -> queries WTSActive, installs hook, stops safety timer, switches to active icon.
    wtsRegisterSucceeds = true;
    fakeSessionState = WTSActive;
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(sessionNotificationRegistered && sessionActive && acceptingInput && hook == fakeKeyHook() && hookInstalls == 1);
    assert(wtsRegisterCalls == 3 && lastWtsRegisterWindow == fakeWindow()
           && lastWtsRegisterFlags == static_cast<DWORD>(NOTIFY_FOR_THIS_SESSION));
    assert(wtsQueryCalls == 1 && wtsFreeCalls == 1 && messageBoxCalls == 0 && workingSetTrims == 0);
    assert(!safetyTimerRunning && safetyTimerKills == 1);
    assert(trayShowsActiveIcon() && wideStringsEqual(trayStatusText(), L"Active"));
    assert(trayCalls.size() == 3 && trayCalls[2].message == NIM_MODIFY
           && trayCalls[2].flags == static_cast<UINT>(NIF_ICON | NIF_TIP | NIF_SHOWTIP)
           && trayCalls[2].icon == initialActive && trayCalls[2].tip == std::wstring(appTitle) + L" - Active");

    // WTS retry succeeding while session is disconnected/locked (WTSDisconnected) stays safely paused without hook,
    // stops polling until WM_WTSSESSION_CHANGE unlock arrives, and activates cleanly upon unlock.
    resetCheck();
    window = fakeWindow();
    sessionNotificationRegistered = false;
    sessionActive = false;
    acceptingInput = false;
    hook = nullptr;
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    resetTrayState();
    wtsRegisterSucceeds = false;
    refresh();
    assert(!sessionNotificationRegistered && !sessionActive && !acceptingInput && hook == nullptr);
    assert(safetyTimerRunning && safetyTimerInterval == slowSafetyInterval && trayCalls.size() == 2);
    wtsRegisterSucceeds = true;
    fakeSessionState = WTSDisconnected;
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(sessionNotificationRegistered && !sessionActive && enabled && !acceptingInput);
    assert(hook == nullptr && hookInstalls == 0 && wtsQueryCalls == 1 && wtsFreeCalls == 1);
    assert(!safetyTimerRunning && safetyTimerKills == 1 && workingSetTrims == 1 && messageBoxCalls == 0);
    assert(!trayShowsActiveIcon() && wideStringsEqual(trayStatusText(), L"Waiting for your desktop"));
    assert(trayCalls.size() == 3 && trayCalls[2].message == NIM_MODIFY
           && trayCalls[2].flags == static_cast<UINT>(NIF_TIP | NIF_SHOWTIP)
           && trayCalls[2].tip == std::wstring(appTitle) + L" - Waiting for your desktop");
    assert(windowProcedure(fakeWindow(), WM_WTSSESSION_CHANGE, WTS_SESSION_UNLOCK, 0) == 0);
    assert(sessionActive && acceptingInput && hook == fakeKeyHook() && hookInstalls == 1 && !safetyTimerRunning);
    assert(trayShowsActiveIcon() && trayCalls.size() == 4 && trayCalls[3].icon == initialActive
           && trayCalls[3].tip == std::wstring(appTitle) + L" - Active");

    // WTS retry succeeding on Winlogon/UAC desktop transitions slowSafetyInterval -> fastSafetyInterval without hooking.
    resetCheck();
    window = fakeWindow();
    sessionNotificationRegistered = false;
    sessionActive = false;
    acceptingInput = false;
    hook = nullptr;
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    resetTrayState();
    wtsRegisterSucceeds = false;
    fakeInputDesktop = L"Winlogon";
    refresh();
    assert(!sessionNotificationRegistered && safetyTimerRunning && safetyTimerInterval == slowSafetyInterval);
    wtsRegisterSucceeds = true;
    fakeSessionState = WTSActive;
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(sessionNotificationRegistered && sessionActive && !acceptingInput && hook == nullptr);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
    assert(wideStringsEqual(trayStatusText(), L"Waiting for your desktop"));
    fakeInputDesktop = L"Default";
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(acceptingInput && hook == fakeKeyHook() && !safetyTimerRunning);

    // showMenu() while !sessionNotificationRegistered must NOT force sessionActive = true without session notifications,
    // and instead delegates registration retry to refresh(false) -> ensureSessionMonitoring(window).
    resetCheck();
    window = fakeWindow();
    sessionNotificationRegistered = false;
    sessionActive = false;
    acceptingInput = false;
    hook = nullptr;
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialPaused;
    formatTrayTip(lastTrayTip, L"Waiting for your session");
    wtsRegisterSucceeds = false;
    fakeSessionState = WTSActive;
    fakeTrackCommand = 0;
    assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(120, 220), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(!sessionNotificationRegistered && !sessionActive && !acceptingInput && hook == nullptr && hookInstalls == 0);
    assert(wtsRegisterCalls == 1 && wtsQueryCalls == 0 && safetyTimerRunning && safetyTimerInterval == slowSafetyInterval);
    assert(menuItems.size() == 6 && menuItems[0].text == std::wstring(appTitle) + L" - Waiting for your session");
    // Now TermSrv is ready and sleeping was stale: opening the menu heals sleeping, registers WTS, and activates immediately.
    wtsRegisterSucceeds = true;
    sleeping = true;
    assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(125, 225), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(!sleeping && sessionNotificationRegistered && sessionActive && acceptingInput && hook == fakeKeyHook() && hookInstalls == 1);
    assert(wtsRegisterCalls == 2 && wtsQueryCalls == 1 && wtsFreeCalls == 1 && !safetyTimerRunning);
    assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_MODIFY
           && trayCalls[0].icon == initialActive && trayCalls[0].tip == std::wstring(appTitle) + L" - Active");
    assert(menuItems.size() == 6 && menuItems[0].text == std::wstring(appTitle) + L" - Active");

    // showMenu() while !sessionNotificationRegistered when WTS registers but session is disconnected stays safely paused.
    resetCheck();
    window = fakeWindow();
    sessionNotificationRegistered = false;
    sessionActive = false;
    acceptingInput = false;
    hook = nullptr;
    wtsRegisterSucceeds = true;
    fakeSessionState = WTSDisconnected;
    fakeTrackCommand = 0;
    assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(126, 226), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(sessionNotificationRegistered && !sessionActive && !acceptingInput && hook == nullptr && hookInstalls == 0);
    assert(wtsRegisterCalls == 1 && wtsQueryCalls == 1 && wtsFreeCalls == 1 && !safetyTimerRunning);
    assert(menuItems.size() == 6 && menuItems[0].text == std::wstring(appTitle) + L" - Waiting for your desktop");

    // Intentionally paused (!enabled) while !sessionNotificationRegistered skips WTS calls and polling until re-enabled.
    resetCheck();
    window = fakeWindow();
    enabled = false;
    sessionNotificationRegistered = false;
    sessionActive = false;
    acceptingInput = false;
    hook = nullptr;
    wtsRegisterSucceeds = false;
    assert(safetyTimerIntervalNeeded() == 0);
    assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(127, 227), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(!enabled && !sessionNotificationRegistered && !sessionActive && wtsRegisterCalls == 0 && wtsQueryCalls == 0);
    assert(!safetyTimerRunning && menuItems.size() == 6 && menuItems[0].text == std::wstring(appTitle) + L" - Paused");
    // Re-enabling while TermSrv is still unavailable enters Waiting for your session quietly without an error modal.
    assert(windowProcedure(fakeWindow(), WM_COMMAND, MAKEWPARAM(toggleCommand, 0), 0) == 0);
    assert(enabled && !sessionNotificationRegistered && !sessionActive && !acceptingInput && hook == nullptr);
    assert(wtsRegisterCalls == 1 && messageBoxCalls == 0 && lastError == nullptr);
    assert(safetyTimerRunning && safetyTimerInterval == slowSafetyInterval);

    // Sleep, shutdown, TaskbarCreated, and defense-in-depth invariants while !sessionNotificationRegistered.
    resetCheck();
    window = fakeWindow();
    sessionNotificationRegistered = false;
    sessionActive = false;
    acceptingInput = false;
    hook = nullptr;
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    wtsRegisterSucceeds = false;
    refresh();
    assert(safetyTimerRunning && safetyTimerInterval == slowSafetyInterval && wtsRegisterCalls == 1);
    assert(handlePowerBroadcast(PBT_APMSUSPEND));
    assert(sleeping && !safetyTimerRunning && wtsRegisterCalls == 1 && workingSetTrims == 1);
    assert(handlePowerBroadcast(PBT_APMRESUMEAUTOMATIC));
    assert(!sleeping && safetyTimerRunning && safetyTimerInterval == slowSafetyInterval && wtsRegisterCalls == 2);
    assert(windowProcedure(fakeWindow(), WM_QUERYENDSESSION, 0, 0) == TRUE);
    assert(endingSession && !safetyTimerRunning && safetyTimerIntervalNeeded() == 0);
    assert(windowProcedure(fakeWindow(), WM_ENDSESSION, FALSE, 0) == 0);
    assert(!endingSession && safetyTimerRunning && safetyTimerInterval == slowSafetyInterval && wtsRegisterCalls == 3);
    // Explorer restart (TaskbarCreated) while waiting for TermSrv re-adds paused tray icon and retries WTS.
    taskbarCreated = WM_APP + 100;
    trayCalls.clear();
    assert(windowProcedure(fakeWindow(), taskbarCreated, 0, 0) == 0);
    assert(!sessionNotificationRegistered && wtsRegisterCalls == 4 && trayRegistered);
    assert(trayCalls.size() == 2 && trayCalls[0].message == NIM_ADD && trayCalls[0].icon == pausedIcon
           && trayCalls[0].tip == std::wstring(appTitle) + L" - Waiting for your session");
    // Defense-in-depth: even if sessionActive were true and window == nullptr while !sessionNotificationRegistered,
    // never install a keyboard hook and keep slowSafetyInterval (not fastSafetyInterval).
    window = nullptr;
    sessionActive = true;
    acceptingInput = false;
    assert(safetyTimerIntervalNeeded() == slowSafetyInterval);
    assert(!trayShowsActiveIcon() && wideStringsEqual(trayStatusText(), L"Waiting for your session"));
    refresh();
    assert(!acceptingInput && hook == nullptr && hookInstalls == 0);
    // Quitting while still waiting for TermSrv destroys cleanly without calling WTSUnRegisterSessionNotification.
    assert(windowProcedure(fakeWindow(), WM_DESTROY, 0, 0) == 0);
    assert(!sessionNotificationRegistered && wtsUnregisterCalls == 0 && postQuitMessageCalls == 1 && lastQuitCode == 0);

    // 11. Second-launch reopen signal: signalExistingInstance() and reopenMessage handling.
    // No running window found -> returns false without querying PID, granting foreground, or posting.
    resetCheck();
    fakeFoundWindow = nullptr;
    assert(!signalExistingInstance());
    assert(findWindowCalls == 1 && lastFindWindowClass == windowClass && lastFindWindowTitleNull);
    assert(windowThreadProcessIdCalls == 0 && allowForegroundCalls == 0 && postedMessages.empty());

    // Running window found -> grants foreground permission to its PID before posting reopenMessage.
    resetCheck();
    fakeFoundWindow = fakeWindow();
    fakeExistingThreadId = 77;
    fakeExistingProcessId = 8080;
    assert(signalExistingInstance());
    assert(findWindowCalls == 1 && lastFindWindowClass == windowClass && lastFindWindowTitleNull);
    assert(windowThreadProcessIdCalls == 1 && lastPidQueryWindow == fakeWindow());
    assert(allowForegroundCalls == 1 && lastAllowedProcessId == 8080 && postedCountAtAllowForeground == 0);
    assert(postedMessages.size() == 1 && postedWindows[0] == fakeWindow() && postedMessages[0] == reopenMessage
           && postedWParams[0] == 0 && postedLParams[0] == 0);

    // GetWindowThreadProcessId failure / zero PID skips AllowSetForegroundWindow and still posts reopenMessage.
    resetCheck();
    fakeFoundWindow = fakeWindow();
    fakeExistingThreadId = 0;
    fakeExistingProcessId = 0;
    assert(signalExistingInstance());
    assert(windowThreadProcessIdCalls == 1 && allowForegroundCalls == 0);
    assert(postedMessages.size() == 1 && postedWindows[0] == fakeWindow() && postedMessages[0] == reopenMessage);

    // PostMessageW failure reports false cleanly.
    resetCheck();
    fakeFoundWindow = fakeWindow();
    postMessageSucceeds = false;
    assert(!signalExistingInstance());
    assert(postedMessages.size() == 1 && postedMessages[0] == reopenMessage);

    // reopenMessage when modalUiOpen == false opens the tray menu at the cursor position.
    resetCheck();
    window = fakeWindow();
    fakeCursorPos = {410, 520};
    fakeTrackCommand = 0;
    assert(windowProcedure(fakeWindow(), reopenMessage, 0, 0) == 0);
    assert(createMenuCalls == 1 && trackMenuCalls == 1 && destroyMenuCalls == 1);
    assert(getCursorPosCalls == 1 && lastTrackPoint.x == 410 && lastTrackPoint.y == 520);
    assert(getLastActivePopupCalls == 0 && setForegroundCalls == 1 && lastForegroundWindow == fakeWindow());
    assert(postedMessages.size() == 1 && postedMessages[0] == WM_NULL && workingSetTrims == 1);

    // reopenMessage when modalUiOpen == true surfaces the buried modal popup without opening a menu.
    resetCheck();
    window = fakeWindow();
    fakeLastActivePopup = fakePopupWindow();
    modalUiOpen = true;
    assert(windowProcedure(fakeWindow(), reopenMessage, 0, 0) == 0);
    assert(getLastActivePopupCalls == 1 && lastActivePopupQuery == fakeWindow());
    assert(setForegroundCalls == 1 && lastForegroundWindow == fakePopupWindow());
    assert(createMenuCalls == 0 && trackMenuCalls == 0 && getCursorPosCalls == 0
           && postedMessages.empty() && workingSetTrims == 0 && modalUiOpen);

    // Re-entrant reopenMessage while the "Quit NoCaps anyway?" confirmation dialog is open focuses that dialog.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    fakeLastActivePopup = fakePopupWindow();
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    acceptedCount = 0;
    fakeMessageBoxResult = IDNO;
    onMessageBox = []() {
        assert(modalUiOpen);
        assert(windowProcedure(fakeWindow(), reopenMessage, 0, 0) == 0);
        assert(getLastActivePopupCalls == 1 && setForegroundCalls == 1 && lastForegroundWindow == fakePopupWindow());
        assert(createMenuCalls == 0 && trackMenuCalls == 0 && messageBoxCalls == 1);
    };
    assert(windowProcedure(fakeWindow(), WM_CLOSE, 0, 0) == 0);
    assert(!modalUiOpen && messageBoxCalls == 1 && destroyWindowCalls == 0 && workingSetTrims == 1);

    // reopenMessage while locked (!sessionActive, sleeping, WTSActive, Winlogon desktop) neither opens TrackPopupMenu,
    // nor mutates sessionActive/sleeping, nor arms the 250 ms fastSafetyInterval timer.
    resetCheck();
    window = fakeWindow();
    sessionActive = false;
    sleeping = true;
    acceptingInput = false;
    hook = nullptr;
    fakeSessionState = WTSActive;
    fakeInputDesktop = L"Winlogon";
    assert(windowProcedure(fakeWindow(), reopenMessage, 0, 0) == 0);
    assert(!sessionActive && sleeping && !acceptingInput && hook == nullptr && hookInstalls == 0);
    assert(!safetyTimerRunning && safetyTimerSets == 0 && safetyTimerInterval == 0);
    assert(wtsQueryCalls == 0 && createMenuCalls == 0 && trackMenuCalls == 0 && setForegroundCalls == 0
           && getLastActivePopupCalls == 0 && getCursorPosCalls == 0 && postedMessages.empty()
           && workingSetTrims == 0 && !modalUiOpen);

    // reopenMessage on Winlogon with a modal popup open also returns early without focusing background UI.
    modalUiOpen = true;
    fakeLastActivePopup = fakePopupWindow();
    assert(windowProcedure(fakeWindow(), reopenMessage, 0, 0) == 0);
    assert(getLastActivePopupCalls == 0 && setForegroundCalls == 0 && createMenuCalls == 0 && trackMenuCalls == 0
           && !safetyTimerRunning && modalUiOpen);
    modalUiOpen = false;

    // reopenMessage on a secure desktop (sessionActive == true, Winlogon) or when OpenInputDesktop fails is also a no-op.
    sessionActive = true;
    sleeping = false;
    assert(windowProcedure(fakeWindow(), reopenMessage, 0, 0) == 0);
    assert(createMenuCalls == 0 && trackMenuCalls == 0 && setForegroundCalls == 0 && !safetyTimerRunning
           && safetyTimerSets == 0 && hook == nullptr);
    fakeInputDesktop = L"Default";
    openDesktopSucceeds = false;
    sessionActive = false;
    sleeping = true;
    assert(windowProcedure(fakeWindow(), reopenMessage, 0, 0) == 0);
    assert(!sessionActive && sleeping && createMenuCalls == 0 && trackMenuCalls == 0 && setForegroundCalls == 0
           && !safetyTimerRunning && safetyTimerSets == 0 && wtsQueryCalls == 0);

    // Once back on the active Default desktop, reopenMessage recovers cleanly and opens the menu as usual.
    openDesktopSucceeds = true;
    fakeInputDesktop = L"Default";
    fakeCursorPos = {320, 240};
    fakeTrackCommand = 0;
    assert(windowProcedure(fakeWindow(), reopenMessage, 0, 0) == 0);
    assert(sessionActive && !sleeping && acceptingInput && hook == fakeKeyHook() && hookInstalls == 1);
    assert(!safetyTimerRunning && wtsQueryCalls == 1 && wtsFreeCalls == 1);
    assert(createMenuCalls == 1 && trackMenuCalls == 1 && destroyMenuCalls == 1 && setForegroundCalls == 1
           && lastForegroundWindow == fakeWindow() && lastTrackPoint.x == 320 && lastTrackPoint.y == 240);
    assert(menuItems.size() == 6 && menuItems[0].text == std::wstring(appTitle) + L" - Active");
    assert(postedMessages.size() == 1 && postedMessages[0] == WM_NULL && workingSetTrims == 1);

    // 12. Elevated foreground detection (UIPI), foregroundChanged hook, and stuck-Control prevention.
    // 12a. foregroundWindowIsElevated() edge cases + own-token caching + zero handle leaks.
    resetCheck();
    fakeForegroundWindow = nullptr;
    assert(!foregroundWindowIsElevated());
    assert(getForegroundWindowCalls == 1 && windowThreadProcessIdCalls == 0 && openProcessCalls == 0
           && openHandleBalance == 0);

    // Zero PID or GetWindowThreadProcessId failure -> false without OpenProcess.
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundThreadId = 0;
    fakeForegroundPid = 5000;
    assert(!foregroundWindowIsElevated() && openProcessCalls == 0 && openHandleBalance == 0);
    fakeForegroundThreadId = 2;
    fakeForegroundPid = 0;
    assert(!foregroundWindowIsElevated() && openProcessCalls == 0 && openHandleBalance == 0);

    // Same PID (NoCaps's own window) -> false without OpenProcess.
    fakeForegroundPid = fakeOwnProcessId;
    assert(!foregroundWindowIsElevated() && openProcessCalls == 0 && openHandleBalance == 0);

    // OpenProcess failure: ERROR_ACCESS_DENIED (PPL/higher privilege) -> true; exited PID -> false.
    fakeForegroundPid = 5000;
    openProcessSucceeds = false;
    openProcessFailureError = ERROR_ACCESS_DENIED;
    assert(foregroundWindowIsElevated() && openProcessCalls == 1 && openProcessTokenCalls == 0
           && openHandleBalance == 0);
    openProcessFailureError = ERROR_INVALID_PARAMETER;
    assert(!foregroundWindowIsElevated() && openProcessCalls == 2 && openProcessTokenCalls == 0
           && openHandleBalance == 0);

    // OpenProcessToken failure: ERROR_ACCESS_DENIED -> true; other error -> false; process handle always closed.
    openProcessSucceeds = true;
    openForegroundTokenSucceeds = false;
    openForegroundTokenFailureError = ERROR_ACCESS_DENIED;
    assert(foregroundWindowIsElevated() && openHandleBalance == 0);
    openForegroundTokenFailureError = ERROR_INVALID_HANDLE;
    assert(!foregroundWindowIsElevated() && openHandleBalance == 0);

    // Normal Medium IL foreground vs Medium IL own process -> false; own token lazily queried once and cached.
    openForegroundTokenSucceeds = true;
    fakeOwnIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    fakeOwnUiAccess = 0;
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    fakeForegroundUiAccess = 0;
    ownTokenQueries = 0;
    foregroundTokenQueries = 0;
    getTokenInfoCalls = 0;
    closeHandleCalls = 0;
    assert(!foregroundWindowIsElevated() && ownTokenInfoCached && ownTokenQueries == 1
           && foregroundTokenQueries == 1 && getTokenInfoCalls == 4 && closeHandleCalls == 3
           && openHandleBalance == 0);
    assert(!foregroundWindowIsElevated() && ownTokenQueries == 1 && foregroundTokenQueries == 2
           && getTokenInfoCalls == 6 && closeHandleCalls == 5 && openHandleBalance == 0);

    // Lower IL (Low/AppContainer) -> false; Higher IL (High/Taskmgr, System) -> true; own token stays cached.
    fakeForegroundIntegrity = SECURITY_MANDATORY_LOW_RID;
    assert(!foregroundWindowIsElevated() && ownTokenQueries == 1 && openHandleBalance == 0);
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    assert(foregroundWindowIsElevated() && ownTokenQueries == 1 && openHandleBalance == 0);
    fakeForegroundIntegrity = SECURITY_MANDATORY_SYSTEM_RID;
    assert(foregroundWindowIsElevated() && ownTokenQueries == 1 && openHandleBalance == 0);

    // Multi-subauthority SID uses the final subauthority RID.
    fakeForegroundSidSubAuthCount = 3;
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    assert(foregroundWindowIsElevated() && openHandleBalance == 0);
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(!foregroundWindowIsElevated() && openHandleBalance == 0);
    fakeForegroundSidSubAuthCount = 1;

    // Equal IL + UIAccess: elevated when ownUiAccess == false, not elevated when ownUiAccess == true.
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    fakeForegroundUiAccess = 1;
    assert(foregroundWindowIsElevated() && ownTokenQueries == 1 && openHandleBalance == 0);
    // Lower IL + UIAccess is NOT higher privilege than Medium IL.
    fakeForegroundIntegrity = SECURITY_MANDATORY_LOW_RID;
    assert(!foregroundWindowIsElevated() && openHandleBalance == 0);
    // Re-cache own token with UIAccess enabled: equal IL + UIAccess is no longer elevated.
    ownTokenInfoCached = false;
    fakeOwnUiAccess = 1;
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    fakeForegroundUiAccess = 1;
    assert(!foregroundWindowIsElevated() && ownTokenInfoCached && ownUiAccess && ownTokenQueries == 2
           && openHandleBalance == 0);

    // Token query / malformed SID error paths fail safely with zero handle leaks.
    resetCheck();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    openOwnTokenSucceeds = false;
    assert(!foregroundWindowIsElevated() && !ownTokenInfoCached && openHandleBalance == 0);
    openOwnTokenSucceeds = true;
    getOwnIntegritySucceeds = false;
    assert(!foregroundWindowIsElevated() && !ownTokenInfoCached && openHandleBalance == 0);
    getOwnIntegritySucceeds = true;
    getOwnUiAccessSucceeds = false;
    assert(!foregroundWindowIsElevated() && !ownTokenInfoCached && openHandleBalance == 0);
    getOwnUiAccessSucceeds = true;
    assert(foregroundWindowIsElevated() && ownTokenInfoCached && openHandleBalance == 0);
    getForegroundIntegritySucceeds = false;
    assert(!foregroundWindowIsElevated() && openHandleBalance == 0);
    getForegroundIntegritySucceeds = true;
    getForegroundUiAccessSucceeds = false;
    assert(!foregroundWindowIsElevated() && openHandleBalance == 0);
    getForegroundUiAccessSucceeds = true;
    fakeForegroundNullSid = true;
    assert(!foregroundWindowIsElevated() && openHandleBalance == 0);
    fakeForegroundNullSid = false;
    fakeForegroundSidSubAuthCount = 0;
    assert(!foregroundWindowIsElevated() && openHandleBalance == 0);
    fakeForegroundSidSubAuthCount = 1;
    fakeForegroundNullSubAuthPtr = true;
    assert(!foregroundWindowIsElevated() && openHandleBalance == 0);
    fakeForegroundNullSubAuthPtr = false;
    fakeForegroundNullRidPtr = true;
    assert(!foregroundWindowIsElevated() && openHandleBalance == 0);
    fakeForegroundNullRidPtr = false;
    fakeIntegrityBytesOverride = static_cast<DWORD>(sizeof(TOKEN_MANDATORY_LABEL) - 1);
    assert(!foregroundWindowIsElevated() && openHandleBalance == 0);
    fakeIntegrityBytesOverride = 0;
    fakeUiAccessBytesOverride = static_cast<DWORD>(sizeof(DWORD) - 1);
    assert(!foregroundWindowIsElevated() && openHandleBalance == 0);
    fakeUiAccessBytesOverride = 0;

    // 12b. foregroundChanged idle fast path (ZERO PostMessageW & ZERO GetForegroundWindow when idle) and normal-window switching.
    resetCheck();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    foregroundChanged(nullptr, EVENT_SYSTEM_FOREGROUND, fakeForegroundHwnd(), 0, 0, 0, 0);
    assert(postedMessages.empty() && getForegroundWindowCalls == 0);

    // Switching between normal (non-elevated) windows while holding Control must NOT cancel or post refreshMessage.
    resetCheck();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(interceptKey(caps, true) && windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(behavior.isHoldingControl() && control.syntheticLeftDown);
    postedMessages.clear();
    fakeForegroundWindow = fakeSecondForegroundHwnd();
    foregroundChanged(nullptr, EVENT_SYSTEM_FOREGROUND, fakeSecondForegroundHwnd(), 0, 0, 0, 0);
    assert(postedMessages.empty() && behavior.isHoldingControl() && control.syntheticLeftDown);

    // Fast path untouched: normal keys, idle Left Control, and 30 Hz Caps autorepeat never query GetForegroundWindow.
    resetCheck();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&keyA)) == 0);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&leftCtrl)) == 0);
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&leftCtrl)) == 0);
    assert(getForegroundWindowCalls == 0);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    const int fgCallsAfterCapsDown = getForegroundWindowCalls;
    assert(fgCallsAfterCapsDown == 1);
    for (int i = 0; i < 5; ++i) {
        assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    }
    assert(getForegroundWindowCalls == fgCallsAfterCapsDown);

    // 12c. CapsLock + Shift + Esc -> Task Manager elevated foreground -> lost VK_CAPITAL up ->
    // foregroundChanged + refresh recovers automatically when normal focus returns, without ever disabling NoCaps.
    // Keep acceptedCount unblocked (UINT_MAX) to faithfully model Windows UIPI silently dropping SendInput while returning 1.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&leftShift)) == 1);
    assert(behavior.isHoldingControl() && capsDown && control.syntheticLeftDown && safetyTimerRunning);
    auto escKey = makeKey(VK_ESCAPE, 0x01);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&escKey)) == 0);
    // Task Manager launches elevated on Default desktop; SendInput would silently return 1 while UIPI drops it.
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    postedMessages.clear();
    capturedInputs.clear();
    foregroundChanged(nullptr, EVENT_SYSTEM_FOREGROUND, fakeForegroundHwnd(), 0, 0, 0, 0);
    assert(postedMessages.size() == 1 && postedMessages[0] == refreshMessage);
    assert(windowProcedure(fakeWindow(), refreshMessage, 0, 0) == 0);
    assert(!behavior.isPressed() && !capsDown && !acceptingInput && hook == nullptr && hookUninstalls == 1);
    assert(control.syntheticLeftDown && enabled && lastError == nullptr);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
    assert(capturedInputs.empty());
    // Switching to another elevated window does not spam refreshMessage; safetyTimer ticks skip doomed SendInput & hook install.
    postedMessages.clear();
    fakeForegroundWindow = fakeSecondForegroundHwnd();
    foregroundChanged(nullptr, EVENT_SYSTEM_FOREGROUND, fakeSecondForegroundHwnd(), 0, 0, 0, 0);
    assert(postedMessages.empty());
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(capturedInputs.empty() && hook == nullptr && hookInstalls == 0);
    assert(control.syntheticLeftDown && enabled && lastError == nullptr && safetyTimerRunning);
    // Returning focus to a normal window: foregroundChanged triggers immediate release of VK_LCONTROL and hook resume.
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    foregroundChanged(nullptr, EVENT_SYSTEM_FOREGROUND, fakeForegroundHwnd(), 0, 0, 0, 0);
    assert(postedMessages.size() == 1 && postedMessages[0] == refreshMessage);
    assert(windowProcedure(fakeWindow(), refreshMessage, 0, 0) == 0);
    assert(!control.syntheticLeftDown && !behavior.isPressed() && !capsDown);
    assert(enabled && lastError == nullptr && acceptingInput && hook == fakeKeyHook() && hookInstalls == 1);
    assert(!safetyTimerRunning && capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, true);
    assert(openHandleBalance == 0);

    // 12d. Defense-in-depth: safetyTimer alone catches elevated foreground while holding Control (even if foregroundHook missed event),
    // with unblocked SendInput (acceptedCount = UINT_MAX) proving zero doomed key-ups are emitted while elevated.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    assert(behavior.isHoldingControl() && capsDown && control.syntheticLeftDown && safetyTimerRunning);
    capturedInputs.clear();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(!behavior.isPressed() && !capsDown && !acceptingInput && hook == nullptr && hookUninstalls == 1);
    assert(control.syntheticLeftDown && enabled && lastError == nullptr);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval && capturedInputs.empty());
    // Repeated safetyTimer tick while still elevated does not reinstall hook, call fail(), or emit doomed SendInput.
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(hook == nullptr && hookInstalls == 0 && capturedInputs.empty() && control.syntheticLeftDown
           && enabled && lastError == nullptr && safetyTimerRunning);
    // Focus returns to normal window -> next safetyTimer releases VK_LCONTROL and resumes automatically.
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(!control.syntheticLeftDown && enabled && lastError == nullptr && acceptingInput && hook == fakeKeyHook());
    assert(!safetyTimerRunning && capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, true);
    assert(openHandleBalance == 0);

    // 12e. Direct releaseKeys() UIPI silent-drop & inactive-desktop (Winlogon) invariants (acceptedCount = UINT_MAX).
    resetCheck();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    control.syntheticLeftDown = true;
    control.physicalLeftDown = false;
    assert(!releaseKeys() && control.syntheticLeftDown && capturedInputs.empty());
    // Physical Left Control holding Control needs no SendInput, so releaseKeys() clears syntheticLeftDown without querying desktop/foreground.
    control.physicalLeftDown = true;
    const int desktopCallsBeforePhysicalRelease = openDesktopCalls;
    const int fgCallsBeforePhysicalRelease = getForegroundWindowCalls;
    assert(releaseKeys() && !control.syntheticLeftDown && capturedInputs.empty()
           && openDesktopCalls == desktopCallsBeforePhysicalRelease
           && getForegroundWindowCalls == fgCallsBeforePhysicalRelease);
    // Physical Left Control held + escapeReleasePending while elevated clears syntheticLeftDown while preserving escapeReleasePending.
    control.syntheticLeftDown = true;
    control.physicalLeftDown = true;
    escapeReleasePending = true;
    assert(!releaseKeys() && !control.syntheticLeftDown && escapeReleasePending && capturedInputs.empty());
    assert(openHandleBalance == 0);

    // Parallel inactive-desktop (Winlogon / disconnected desktop) releaseKeys() guard with non-elevated foreground and acceptedCount = UINT_MAX.
    resetCheck();
    fakeInputDesktop = L"Winlogon";
    fakeForegroundWindow = nullptr;
    control.syntheticLeftDown = true;
    control.physicalLeftDown = false;
    assert(!releaseKeys() && control.syntheticLeftDown && capturedInputs.empty() && getForegroundWindowCalls == 0);
    // Physical Left Control handoff on Winlogon still clears syntheticLeftDown without SendInput or desktop queries.
    control.physicalLeftDown = true;
    const int winlogonDesktopCallsBeforePhysical = openDesktopCalls;
    assert(releaseKeys() && !control.syntheticLeftDown && capturedInputs.empty()
           && openDesktopCalls == winlogonDesktopCallsBeforePhysical && getForegroundWindowCalls == 0);
    // Physical Left Control held + escapeReleasePending on Winlogon clears syntheticLeftDown while preserving escapeReleasePending.
    control.syntheticLeftDown = true;
    control.physicalLeftDown = true;
    escapeReleasePending = true;
    assert(!releaseKeys() && !control.syntheticLeftDown && escapeReleasePending && capturedInputs.empty()
           && getForegroundWindowCalls == 0);
    // Disconnected/inaccessible desktop (OpenInputDesktop fails) also refuses SendInput and retains pending releases.
    fakeInputDesktop = L"Default";
    openDesktopSucceeds = false;
    control.syntheticLeftDown = true;
    control.physicalLeftDown = false;
    assert(!releaseKeys() && control.syntheticLeftDown && escapeReleasePending && capturedInputs.empty());
    openDesktopSucceeds = true;
    assert(releaseKeys() && !control.syntheticLeftDown && !escapeReleasePending && capturedInputs.size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, true);
    expectKey(capturedInputs[1][0], VK_ESCAPE, true);

    resetCheck();
    window = fakeWindow();
    acceptingInput = false;
    escapeReleasePending = true;
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(escapeReleasePending && !acceptingInput && hook == nullptr && hookInstalls == 0);
    assert(capturedInputs.empty() && enabled && lastError == nullptr
           && safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    postedMessages.clear();
    foregroundChanged(nullptr, EVENT_SYSTEM_FOREGROUND, fakeForegroundHwnd(), 0, 0, 0, 0);
    assert(postedMessages.size() == 1 && postedMessages[0] == refreshMessage);
    assert(windowProcedure(fakeWindow(), refreshMessage, 0, 0) == 0);
    assert(!escapeReleasePending && enabled && lastError == nullptr && acceptingInput && hook == fakeKeyHook());
    assert(!safetyTimerRunning && capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_ESCAPE, true);
    assert(openHandleBalance == 0);

    // safetyTimer / desktopSwitched recovery from Winlogon with pending Control or Escape (acceptedCount = UINT_MAX).
    for (int keyMode = 0; keyMode < 2; ++keyMode) {
        resetCheck();
        window = fakeWindow();
        acceptingInput = false;
        if (keyMode == 0) {
            control.syntheticLeftDown = true;
        } else {
            escapeReleasePending = true;
        }
        fakeInputDesktop = L"Winlogon";
        assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
        assert((keyMode == 0 ? control.syntheticLeftDown : escapeReleasePending)
               && !acceptingInput && hook == nullptr && hookInstalls == 0 && capturedInputs.empty());
        assert(enabled && lastError == nullptr && safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
        fakeInputDesktop = L"Default";
        postedMessages.clear();
        desktopSwitched(nullptr, EVENT_SYSTEM_DESKTOPSWITCH, nullptr, 0, 0, 0, 0);
        assert(postedMessages.size() == 1 && postedMessages[0] == refreshMessage);
        assert(windowProcedure(fakeWindow(), refreshMessage, 0, 0) == 0);
        assert(!control.syntheticLeftDown && !escapeReleasePending && enabled && lastError == nullptr);
        assert(acceptingInput && hook == fakeKeyHook() && !safetyTimerRunning);
        assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
        expectKey(capturedInputs[0][0], keyMode == 0 ? VK_LCONTROL : VK_ESCAPE, true);
    }

    // 12f. Elevated focus across WM_TIMER(holdTimer) and interceptTrackedKey (acceptedCount = UINT_MAX):
    // cancels safely with zero doomed SendInput and preserves pending synthetic releases until normal focus returns.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(interceptKey(caps, true) && behavior.isPending() && capsDown && holdTimerRunning);
    assert(windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0 && mouseHook == fakeMouseHook());
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    postedMessages.clear();
    assert(windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    assert(!acceptingInput && !behavior.isPressed() && !capsDown && !holdTimerRunning && mouseHook == nullptr);
    assert(mouseHookUninstalls == 1 && capturedInputs.empty() && enabled && lastError == nullptr);
    assert(postedMessages.size() == 1 && postedMessages[0] == refreshMessage);

    // WM_TIMER(holdTimer) while elevated with pending synthetic release (both active pending & stale !acceptingInput branches).
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(interceptKey(caps, true) && behavior.isPending() && capsDown && holdTimerRunning);
    escapeReleasePending = true;
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    postedMessages.clear();
    assert(windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    assert(!acceptingInput && !behavior.isPressed() && !capsDown && !holdTimerRunning);
    assert(escapeReleasePending && capturedInputs.empty() && enabled && lastError == nullptr);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
    assert(postedMessages.size() == 1 && postedMessages[0] == refreshMessage);
    assert(windowProcedure(fakeWindow(), refreshMessage, 0, 0) == 0);
    assert(escapeReleasePending && hook == nullptr && capturedInputs.empty() && enabled && lastError == nullptr);
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(!escapeReleasePending && !safetyTimerRunning && acceptingInput && hook == fakeKeyHook());
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_ESCAPE, true);

    resetCheck();
    window = fakeWindow();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialPaused;
    acceptingInput = false;
    enabled = false;
    control.syntheticLeftDown = true;
    releaseErrorPending = true;
    lastError = L"Control could not be released. Return to your normal desktop and try quitting again.";
    formatTrayTip(lastTrayTip, trayStatusText(), lastError);
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    assert(windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    assert(control.syntheticLeftDown && releaseErrorPending && lastError != nullptr && capturedInputs.empty());
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval && trayCalls.empty());
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(!control.syntheticLeftDown && !releaseErrorPending && lastError == nullptr && !safetyTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, true);
    assert(trayCalls.size() == 1 && trayCalls[0].tip == std::wstring(appTitle) + L" - Paused");

    // Idle Caps Lock toggle ON then OFF inside an elevated foreground window passes through without clearing
    // acceptingInput or posting refreshMessage, leaving NoCaps cleanly active when returning to normal windows.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    postedMessages.clear();
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 0);
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 0);
    fakeCapsKeyState = 1;
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 0);
    assert(enabled && acceptingInput && hook == fakeKeyHook() && hookUninstalls == 0);
    assert(!behavior.isPressed() && !capsDown && !holdTimerRunning && !safetyTimerRunning);
    assert(capturedInputs.empty() && postedMessages.empty() && lastError == nullptr && openHandleBalance == 0);
    // Tapping Caps Lock OFF inside the elevated window also passes through cleanly.
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 0);
    fakeCapsKeyState = 0;
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 0);
    assert(enabled && acceptingInput && hook == fakeKeyHook() && hookUninstalls == 0 && nextHookCalls == 5);
    assert(!behavior.isPressed() && !capsDown && !holdTimerRunning && !safetyTimerRunning);
    assert(capturedInputs.empty() && postedMessages.empty() && lastError == nullptr && openHandleBalance == 0);
    // Returning to a normal window works immediately without ever pausing or needing recovery.
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(behavior.isPending() && capsDown && holdTimerRunning);
    fakeTicks = 1050;
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(!behavior.isPressed() && !capsDown && !holdTimerRunning && !safetyTimerRunning);
    assert(enabled && acceptingInput && lastError == nullptr && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_ESCAPE, false);
    expectKey(capturedInputs[0][1], VK_ESCAPE, true);
    assert(openHandleBalance == 0);

    // Idle Caps Lock down on an inactive input desktop (Winlogon) still drops acceptingInput and posts refreshMessage
    // without querying the foreground window.
    resetCheck();
    window = fakeWindow();
    fakeInputDesktop = L"Winlogon";
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    postedMessages.clear();
    assert(!interceptKey(caps, true));
    assert(!acceptingInput && !behavior.isPressed() && !capsDown && capturedInputs.empty());
    assert(enabled && lastError == nullptr && getForegroundWindowCalls == 0);
    assert(postedMessages.size() == 1 && postedMessages[0] == refreshMessage);

    // Leaving Caps Lock ON inside an elevated window and pressing Caps Lock back in a normal window
    // passes that key-down through to turn Caps Lock OFF cleanly without permanently disabling NoCaps;
    // key-up passes through and the very next Caps Lock tap emits Escape immediately.
    // Opening the tray menu (refresh) while Caps Lock is still ON continues to pause safely with capsLockOnError.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    postedMessages.clear();
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 0);
    fakeCapsKeyState = 1;
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 0);
    assert(enabled && acceptingInput && hook == fakeKeyHook() && postedMessages.empty() && lastError == nullptr);
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    // Key-down passes through to Windows (turns Caps Lock OFF) while keeping NoCaps enabled and active.
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 0);
    assert(enabled && acceptingInput && hook == fakeKeyHook() && hookUninstalls == 0 && lastError == nullptr);
    assert(!behavior.isPressed() && !capsDown && !holdTimerRunning && !safetyTimerRunning);
    assert(capturedInputs.empty() && postedMessages.empty() && trayCalls.empty());
    // Windows turns Caps Lock OFF; key-up passes through cleanly.
    fakeCapsKeyState = 0;
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 0);
    assert(enabled && acceptingInput && hook == fakeKeyHook() && lastError == nullptr && postedMessages.empty());
    assert(!behavior.isPressed() && !capsDown && capturedInputs.empty());
    // Very next Caps Lock tap emits Escape immediately with zero friction.
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(behavior.isPending() && capsDown && holdTimerRunning);
    fakeTicks = 1040;
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(!behavior.isPressed() && !capsDown && !holdTimerRunning && !safetyTimerRunning);
    assert(enabled && acceptingInput && lastError == nullptr && capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_ESCAPE, false);
    expectKey(capturedInputs[0][1], VK_ESCAPE, true);
    assert(openHandleBalance == 0);

    // Defensive: if behavior somehow remained pending with holdTimer/mouseHook when Caps Lock ON key-down arrives,
    // pass-through cleanly cancels the timer, disarms mouseHook off-callback, and stays active without failing.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
    assert(behavior.isPending() && holdTimerRunning && mouseHook == fakeMouseHook());
    capsDown = false;
    fakeCapsKeyState = 1;
    postedMessages.clear();
    assert(callKeyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 0);
    assert(enabled && acceptingInput && hook == fakeKeyHook() && lastError == nullptr);
    assert(!behavior.isPressed() && !capsDown && !holdTimerRunning && capturedInputs.empty());
    assert(mouseHook == fakeMouseHook() && mouseHookUninstalls == 0 && syncMouseUnhooksInCallback == 0);
    assert(postedMessages.size() == 1 && postedMessages[0] == disarmMouseHookMessage);
    assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0);
    assert(mouseHook == nullptr && mouseHookUninstalls == 1);

    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    postedMessages.clear();
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 0);
    fakeCapsKeyState = 1;
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 0);
    assert(enabled && acceptingInput && hook == fakeKeyHook() && postedMessages.empty() && lastError == nullptr);
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    fakeTrackCommand = 0;
    assert(windowProcedure(fakeWindow(), trayMessage, packAnchor(200, 300), MAKELPARAM(WM_CONTEXTMENU, 1)) == 0);
    assert(!enabled && !acceptingInput && hook == nullptr && hookUninstalls == 1 && !safetyTimerRunning);
    assert(lastError != nullptr && wideStringsEqual(lastError, capsLockOnError));
    assert(trayCalls.size() == 1 && trayCalls[0].icon == initialPaused && trayCalls[0].tip == capsLockOnError);
    assert(menuItems.size() == 7 && menuItems[0].text == std::wstring(appTitle) + L" - Needs attention");
    assert(menuItems[4].id == errorCommand && menuItems[4].text == L"&Show Error...");
    assert(openHandleBalance == 0);

    // Pending synthetic release (control.syntheticLeftDown or escapeReleasePending) while elevated or on Winlogon
    // cancels safely via acceptingInput = false + refreshMessage without doomed SendInput (acceptedCount = UINT_MAX)
    // and releases cleanly once normal focus / Default desktop returns.
    for (int blockMode = 0; blockMode < 2; ++blockMode) {
        for (int pendingMode = 0; pendingMode < 2; ++pendingMode) {
            resetCheck();
            window = fakeWindow();
            hook = fakeKeyHook();
            if (blockMode == 0) {
                fakeForegroundWindow = fakeForegroundHwnd();
                fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
            } else {
                fakeInputDesktop = L"Winlogon";
            }
            if (pendingMode == 0) {
                control.syntheticLeftDown = true;
            } else {
                escapeReleasePending = true;
            }
            postedMessages.clear();
            assert(!interceptKey(caps, true));
            assert(!acceptingInput && !behavior.isPressed() && !capsDown && capturedInputs.empty());
            assert(pendingMode == 0 ? control.syntheticLeftDown : escapeReleasePending);
            assert(enabled && lastError == nullptr && safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
            assert(postedMessages.size() == 1 && postedMessages[0] == refreshMessage);
            assert(windowProcedure(fakeWindow(), refreshMessage, 0, 0) == 0);
            assert(hook == nullptr && hookUninstalls == 1 && capturedInputs.empty());
            assert(pendingMode == 0 ? control.syntheticLeftDown : escapeReleasePending);
            assert(enabled && lastError == nullptr && safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
            assert(wideStringsEqual(trayStatusText(),
                                    pendingMode == 0 ? L"Waiting to release Control" : L"Waiting to release Escape"));
            assert(trayCalls.size() == 1
                   && trayCalls[0].tip
                       == std::wstring(appTitle) + L" - "
                           + (pendingMode == 0 ? L"Waiting to release Control" : L"Waiting to release Escape"));
            postedMessages.clear();
            if (blockMode == 0) {
                fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
                foregroundChanged(nullptr, EVENT_SYSTEM_FOREGROUND, fakeForegroundHwnd(), 0, 0, 0, 0);
            } else {
                fakeInputDesktop = L"Default";
                desktopSwitched(nullptr, EVENT_SYSTEM_DESKTOPSWITCH, nullptr, 0, 0, 0, 0);
            }
            assert(postedMessages.size() == 1 && postedMessages[0] == refreshMessage);
            assert(windowProcedure(fakeWindow(), refreshMessage, 0, 0) == 0);
            assert(!control.syntheticLeftDown && !escapeReleasePending && acceptingInput && hook == fakeKeyHook());
            assert(wideStringsEqual(trayStatusText(), L"Active"));
            assert(!safetyTimerRunning && capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
            expectKey(capturedInputs[0][0], pendingMode == 0 ? VK_LCONTROL : VK_ESCAPE, true);
            assert(openHandleBalance == 0);
        }
    }

    // Active pending press (chord key down or Caps Lock up) seeing elevated foreground cancels cleanly
    // and disarms mouseHook off-callback (zero synchronous UnhookWindowsHookEx inside WH_KEYBOARD_LL).
    resetCheck();
    window = fakeWindow();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(interceptKey(caps, true) && behavior.isPending() && capsDown);
    assert(windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0 && mouseHook == fakeMouseHook());
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    postedMessages.clear();
    assert(callKeyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&keyA)) == 0);
    assert(!acceptingInput && !behavior.isPressed() && !capsDown && !holdTimerRunning);
    assert(mouseHook == fakeMouseHook() && mouseHookUninstalls == 0 && syncMouseUnhooksInCallback == 0);
    assert(capturedInputs.empty() && enabled && lastError == nullptr);
    assert(postedMessages.size() == 2 && postedMessages[0] == refreshMessage
           && postedMessages[1] == disarmMouseHookMessage);
    assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0);
    assert(mouseHook == nullptr && mouseHookUninstalls == 1);

    resetCheck();
    window = fakeWindow();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(interceptKey(caps, true) && behavior.isPending() && capsDown);
    assert(windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0 && mouseHook == fakeMouseHook());
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    postedMessages.clear();
    assert(callKeyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 0);
    assert(!acceptingInput && !behavior.isPressed() && !capsDown && !holdTimerRunning);
    assert(mouseHook == fakeMouseHook() && mouseHookUninstalls == 0 && syncMouseUnhooksInCallback == 0);
    assert(capturedInputs.empty() && enabled && lastError == nullptr);
    assert(postedMessages.size() == 2 && postedMessages[0] == refreshMessage
           && postedMessages[1] == disarmMouseHookMessage);
    assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0);
    assert(mouseHook == nullptr && mouseHookUninstalls == 1);

    // Holding Control when elevated foreground or Winlogon desktop arrives and Caps Lock up reaches interceptTrackedKey:
    // refuses doomed VK_LCONTROL key-up, preserves control.syntheticLeftDown, and releases on return to normal desktop/focus.
    for (int blockMode = 0; blockMode < 2; ++blockMode) {
        resetCheck();
        window = fakeWindow();
        hook = fakeKeyHook();
        fakeForegroundWindow = fakeForegroundHwnd();
        fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
        assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
        assert(behavior.isHoldingControl() && capsDown && control.syntheticLeftDown && safetyTimerRunning);
        capturedInputs.clear();
        postedMessages.clear();
        if (blockMode == 0) {
            fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
        } else {
            fakeInputDesktop = L"Winlogon";
        }
        assert(!interceptKey(caps, false));
        assert(!acceptingInput && !behavior.isPressed() && !capsDown && control.syntheticLeftDown);
        assert(capturedInputs.empty() && enabled && lastError == nullptr);
        assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
        assert(postedMessages.size() == 1 && postedMessages[0] == refreshMessage);
        assert(windowProcedure(fakeWindow(), refreshMessage, 0, 0) == 0);
        assert(hook == nullptr && hookUninstalls == 1 && control.syntheticLeftDown && capturedInputs.empty());
        assert(enabled && lastError == nullptr && safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
        postedMessages.clear();
        if (blockMode == 0) {
            fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
            foregroundChanged(nullptr, EVENT_SYSTEM_FOREGROUND, fakeForegroundHwnd(), 0, 0, 0, 0);
        } else {
            fakeInputDesktop = L"Default";
            desktopSwitched(nullptr, EVENT_SYSTEM_DESKTOPSWITCH, nullptr, 0, 0, 0, 0);
        }
        assert(postedMessages.size() == 1 && postedMessages[0] == refreshMessage);
        assert(windowProcedure(fakeWindow(), refreshMessage, 0, 0) == 0);
        assert(!control.syntheticLeftDown && acceptingInput && hook == fakeKeyHook() && !safetyTimerRunning);
        assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
        expectKey(capturedInputs[0][0], VK_LCONTROL, true);
    }

    // Holding Control + elevated foreground when physical Left Control UP arrives preserves synthetic Control;
    // physical Left Control DOWN hands ownership to the physical key without calling SendInput.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    capturedInputs.clear();
    postedMessages.clear();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    assert(!interceptKey(leftCtrl, false));
    assert(!acceptingInput && !behavior.isPressed() && !capsDown && control.syntheticLeftDown && !control.physicalLeftDown);
    assert(capturedInputs.empty() && enabled && lastError == nullptr && safetyTimerRunning);
    assert(postedMessages.size() == 1 && postedMessages[0] == refreshMessage);
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(windowProcedure(fakeWindow(), refreshMessage, 0, 0) == 0);
    assert(!control.syntheticLeftDown && acceptingInput && hook == fakeKeyHook() && !safetyTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, true);

    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    capturedInputs.clear();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    assert(!interceptKey(leftCtrl, true));
    assert(!acceptingInput && !behavior.isPressed() && !capsDown && control.physicalLeftDown && !control.syntheticLeftDown);
    assert(capturedInputs.empty() && enabled && lastError == nullptr);

    // 12g. handleClose (WM_CLOSE / quitCommand) and WM_QUERYENDSESSION / WM_ENDSESSION while foreground is elevated
    // with unblocked SendInput (acceptedCount = UINT_MAX).
    // Control pending + elevated + IDNO: emits zero SendInput, prompts "Quit NoCaps anyway?", keeps running, retries on normal focus.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    assert(behavior.isHoldingControl() && control.syntheticLeftDown);
    capturedInputs.clear();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    fakeMessageBoxResult = IDNO;
    assert(windowProcedure(fakeWindow(), WM_CLOSE, 0, 0) == 0);
    assert(hook == nullptr && hookUninstalls == 1 && destroyWindowCalls == 0);
    assert(capturedInputs.empty() && control.syntheticLeftDown && !behavior.isPressed() && !capsDown);
    assert(!enabled && !acceptingInput && releaseErrorPending && lastError != nullptr);
    assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval && workingSetTrims == 1);
    assert(messageBoxCalls == 1
           && lastMessageBoxFlags == static_cast<UINT>(MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2)
           && lastMessageBoxText.find(L"Control could not be released") != std::wstring::npos
           && lastMessageBoxText.find(L"Quit NoCaps anyway?") != std::wstring::npos);
    assert(wideStringsEqual(trayStatusText(), L"Needs attention"));
    // Still elevated: safetyTimer does not emit doomed SendInput or clear releaseErrorPending.
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(capturedInputs.empty() && control.syntheticLeftDown && releaseErrorPending && lastError != nullptr
           && safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
    // Focus returns to normal window: foregroundChanged -> refreshMessage emits VK_LCONTROL up and clears error to Paused.
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    postedMessages.clear();
    foregroundChanged(nullptr, EVENT_SYSTEM_FOREGROUND, fakeForegroundHwnd(), 0, 0, 0, 0);
    assert(postedMessages.size() == 1 && postedMessages[0] == refreshMessage);
    assert(windowProcedure(fakeWindow(), refreshMessage, 0, 0) == 0);
    assert(!control.syntheticLeftDown && !releaseErrorPending && lastError == nullptr && !enabled);
    assert(!safetyTimerRunning && wideStringsEqual(trayStatusText(), L"Paused"));
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, true);
    assert(openHandleBalance == 0);

    // Control pending + elevated + IDYES ("Quit NoCaps anyway?"): zero doomed SendInput, exits cleanly.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    capturedInputs.clear();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    fakeMessageBoxResult = IDYES;
    assert(windowProcedure(fakeWindow(), WM_COMMAND, MAKEWPARAM(quitCommand, 0), 0) == 0);
    assert(hook == nullptr && hookUninstalls == 1 && capturedInputs.empty() && control.syntheticLeftDown);
    assert(messageBoxCalls == 1
           && lastMessageBoxFlags == static_cast<UINT>(MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2)
           && lastMessageBoxText.find(L"Control could not be released") != std::wstring::npos
           && lastMessageBoxText.find(L"Quit NoCaps anyway?") != std::wstring::npos);
    assert(destroyWindowCalls == 1 && workingSetTrims == 0 && !modalUiOpen);
    assert(windowProcedure(fakeWindow(), WM_DESTROY, 0, 0) == 0);
    assert(capturedInputs.empty() && !safetyTimerRunning && postQuitMessageCalls == 1 && lastQuitCode == 0);

    // escapeReleasePending + elevated + handleClose: IDNO keeps running & retries on normal focus; IDYES destroys cleanly.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    escapeReleasePending = true;
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    fakeMessageBoxResult = IDNO;
    assert(windowProcedure(fakeWindow(), WM_CLOSE, 0, 0) == 0);
    assert(hook == nullptr && destroyWindowCalls == 0 && capturedInputs.empty());
    assert(escapeReleasePending && !enabled && releaseErrorPending && safetyTimerRunning
           && safetyTimerInterval == fastSafetyInterval);
    assert(messageBoxCalls == 1
           && lastMessageBoxFlags == static_cast<UINT>(MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2)
           && lastMessageBoxText.find(L"Escape could not be released") != std::wstring::npos
           && lastMessageBoxText.find(L"Quit NoCaps anyway?") != std::wstring::npos);
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(!escapeReleasePending && !releaseErrorPending && lastError == nullptr && !safetyTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_ESCAPE, true);

    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    escapeReleasePending = true;
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    fakeMessageBoxResult = IDYES;
    assert(windowProcedure(fakeWindow(), WM_CLOSE, 0, 0) == 0);
    assert(hook == nullptr && destroyWindowCalls == 1 && capturedInputs.empty() && messageBoxCalls == 1);
    assert(lastMessageBoxText.find(L"Escape could not be released") != std::wstring::npos
           && lastMessageBoxText.find(L"Quit NoCaps anyway?") != std::wstring::npos);

    // handleClose (WM_CLOSE) on an inactive desktop (Winlogon) with pending Control or Escape (acceptedCount = UINT_MAX):
    // must NOT exit silently or emit doomed SendInput; shows the normal-desktop warning and recovers on return to Default.
    for (int keyMode = 0; keyMode < 2; ++keyMode) {
        resetCheck();
        window = fakeWindow();
        hook = fakeKeyHook();
        activeIcon = initialActive;
        pausedIcon = initialPaused;
        lastTrayIcon = initialActive;
        if (keyMode == 0) {
            assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
            assert(behavior.isHoldingControl() && control.syntheticLeftDown);
            capturedInputs.clear();
        } else {
            escapeReleasePending = true;
        }
        fakeInputDesktop = L"Winlogon";
        fakeMessageBoxResult = IDNO;
        assert(windowProcedure(fakeWindow(), WM_CLOSE, 0, 0) == 0);
        assert(hook == nullptr && hookUninstalls == 1 && destroyWindowCalls == 0);
        assert(capturedInputs.empty() && !behavior.isPressed() && !capsDown);
        assert(keyMode == 0 ? control.syntheticLeftDown : escapeReleasePending);
        assert(!enabled && !acceptingInput && releaseErrorPending && lastError != nullptr);
        assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval && workingSetTrims == 1);
        const wchar_t* expectedPrefix = keyMode == 0 ? L"Control could not be released." : L"Escape could not be released.";
        assert(messageBoxCalls == 1
               && lastMessageBoxFlags == static_cast<UINT>(MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2)
               && lastMessageBoxText.find(expectedPrefix) != std::wstring::npos
               && lastMessageBoxText.find(L"Return to your normal desktop and try quitting again.") != std::wstring::npos
               && lastMessageBoxText.find(L"Quit NoCaps anyway?") != std::wstring::npos);
        assert(wideStringsEqual(trayStatusText(), L"Needs attention"));
        // Still on Winlogon: safetyTimer skips doomed SendInput and keeps pending state + releaseErrorPending.
        assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
        assert(capturedInputs.empty() && (keyMode == 0 ? control.syntheticLeftDown : escapeReleasePending)
               && releaseErrorPending && lastError != nullptr && safetyTimerRunning);
        // Returning to Default desktop: desktopSwitched -> refreshMessage releases the key and clears error to Paused.
        fakeInputDesktop = L"Default";
        postedMessages.clear();
        desktopSwitched(nullptr, EVENT_SYSTEM_DESKTOPSWITCH, nullptr, 0, 0, 0, 0);
        assert(postedMessages.size() == 1 && postedMessages[0] == refreshMessage);
        assert(windowProcedure(fakeWindow(), refreshMessage, 0, 0) == 0);
        assert(!control.syntheticLeftDown && !escapeReleasePending && !releaseErrorPending && lastError == nullptr);
        assert(!enabled && !safetyTimerRunning && wideStringsEqual(trayStatusText(), L"Paused"));
        assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
        expectKey(capturedInputs[0][0], keyMode == 0 ? VK_LCONTROL : VK_ESCAPE, true);

        // IDYES ("Quit NoCaps anyway?") on Winlogon destroys cleanly with zero doomed SendInput.
        resetCheck();
        window = fakeWindow();
        hook = fakeKeyHook();
        if (keyMode == 0) {
            control.syntheticLeftDown = true;
        } else {
            escapeReleasePending = true;
        }
        fakeInputDesktop = L"Winlogon";
        fakeMessageBoxResult = IDYES;
        assert(windowProcedure(fakeWindow(), WM_CLOSE, 0, 0) == 0);
        assert(hook == nullptr && destroyWindowCalls == 1 && capturedInputs.empty() && messageBoxCalls == 1);
        assert(lastMessageBoxText.find(L"Return to your normal desktop and try quitting again.") != std::wstring::npos
               && lastMessageBoxText.find(L"Quit NoCaps anyway?") != std::wstring::npos);
        assert(windowProcedure(fakeWindow(), WM_DESTROY, 0, 0) == 0);
        assert(capturedInputs.empty() && !safetyTimerRunning && postQuitMessageCalls == 1 && lastQuitCode == 0);
    }

    // WM_QUERYENDSESSION / WM_ENDSESSION remain 100% non-blocking when an elevated window is foreground (acceptedCount = UINT_MAX).
    // Aborted shutdown (WM_ENDSESSION(FALSE)) preserves pending release while elevated and recovers on normal focus.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    capturedInputs.clear();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    assert(windowProcedure(fakeWindow(), WM_QUERYENDSESSION, 0, 0) == TRUE);
    assert(endingSession && hook == nullptr && hookUninstalls == 1 && control.syntheticLeftDown);
    assert(capturedInputs.empty() && messageBoxCalls == 0 && destroyWindowCalls == 0);
    assert(windowProcedure(fakeWindow(), WM_ENDSESSION, FALSE, 0) == 0);
    assert(!endingSession && control.syntheticLeftDown && enabled && lastError == nullptr);
    assert(capturedInputs.empty() && messageBoxCalls == 0 && safetyTimerRunning
           && safetyTimerInterval == fastSafetyInterval);
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(!control.syntheticLeftDown && acceptingInput && hook == fakeKeyHook() && !safetyTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, true);

    // Confirmed shutdown (WM_QUERYENDSESSION -> WM_ENDSESSION(TRUE)) destroys immediately with zero prompts and zero SendInput.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    capturedInputs.clear();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    assert(windowProcedure(fakeWindow(), WM_QUERYENDSESSION, 0, 0) == TRUE);
    assert(endingSession && hook == nullptr && control.syntheticLeftDown && capturedInputs.empty() && messageBoxCalls == 0);
    assert(windowProcedure(fakeWindow(), WM_ENDSESSION, TRUE, 0) == 0);
    assert(endingSession && destroyWindowCalls == 1 && messageBoxCalls == 0 && capturedInputs.empty());
    assert(windowProcedure(fakeWindow(), WM_DESTROY, 0, 0) == 0);
    assert(capturedInputs.empty() && !safetyTimerRunning && postQuitMessageCalls == 1 && lastQuitCode == 0);

    // 12h. WM_DEVICECHANGE keyboard removal while foreground is elevated or desktop is Winlogon (acceptedCount = UINT_MAX)
    // or SendInput fails: emits zero doomed SendInput, preserves pending synthetic state without clobbering physicalLeftDown,
    // immediately updates the tray icon & tooltip without waiting for WM_TIMER, and recovers cleanly.
    for (int failMode = 0; failMode < 3; ++failMode) {
        resetCheck();
        window = fakeWindow();
        hook = fakeKeyHook();
        activeIcon = initialActive;
        pausedIcon = initialPaused;
        lastTrayIcon = initialActive;
        fakeForegroundWindow = fakeForegroundHwnd();
        fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
        assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
        assert(behavior.isHoldingControl() && capsDown && control.syntheticLeftDown);
        capturedInputs.clear();
        trayCalls.clear();
        if (failMode == 0) {
            fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
        } else if (failMode == 1) {
            fakeInputDesktop = L"Winlogon";
        } else {
            acceptedCount = 0;
        }
        fakeAsyncLeftControlState = static_cast<SHORT>(0x8000);
        assert(windowProcedure(fakeWindow(), WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                               reinterpret_cast<LPARAM>(&keyboardRemoved)) == TRUE);
        assert(!behavior.isPressed() && !capsDown && !acceptingInput && control.syntheticLeftDown && !control.physicalLeftDown);
        assert((failMode < 2 ? capturedInputs.empty() : capturedInputs.size() == 1) && enabled && lastError == nullptr
               && safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
        assert(wideStringsEqual(trayStatusText(), L"Waiting to release Control") && !trayShowsActiveIcon());
        // Immediate tray update on WM_DEVICECHANGE (no 250 ms lag waiting for WM_TIMER).
        assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_MODIFY
               && trayCalls[0].flags == static_cast<UINT>(NIF_ICON | NIF_TIP | NIF_SHOWTIP)
               && trayCalls[0].icon == initialPaused
               && trayCalls[0].tip == std::wstring(appTitle) + L" - Waiting to release Control");
        if (failMode == 0) {
            fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
        } else if (failMode == 1) {
            fakeInputDesktop = L"Default";
        } else {
            acceptedCount = std::numeric_limits<UINT>::max();
        }
        capturedInputs.clear();
        fakeAsyncLeftControlState = 0;
        assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
        assert(!control.syntheticLeftDown && !control.physicalLeftDown && acceptingInput && hook == fakeKeyHook());
        assert(!safetyTimerRunning && capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
        expectKey(capturedInputs[0][0], VK_LCONTROL, true);
        assert(wideStringsEqual(trayStatusText(), L"Active") && trayShowsActiveIcon());
        assert(trayCalls.size() == 2 && trayCalls[1].message == NIM_MODIFY
               && trayCalls[1].flags == static_cast<UINT>(NIF_ICON | NIF_TIP | NIF_SHOWTIP)
               && trayCalls[1].icon == initialActive
               && trayCalls[1].tip == std::wstring(appTitle) + L" - Active");
    }

    // WM_DEVICECHANGE with failing escapeReleasePending also updates tray immediately without waiting for WM_TIMER,
    // while a successful WM_DEVICECHANGE cancelPress() while active causes zero redundant tray updates.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    escapeReleasePending = true;
    fakeInputDesktop = L"Winlogon";
    assert(windowProcedure(fakeWindow(), WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&keyboardRemoved)) == TRUE);
    assert(!acceptingInput && escapeReleasePending && capturedInputs.empty()
           && safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
    assert(trayCalls.size() == 1 && trayCalls[0].message == NIM_MODIFY
           && trayCalls[0].flags == static_cast<UINT>(NIF_ICON | NIF_TIP | NIF_SHOWTIP)
           && trayCalls[0].icon == initialPaused
           && trayCalls[0].tip == std::wstring(appTitle) + L" - Waiting to release Escape");
    fakeInputDesktop = L"Default";
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(!escapeReleasePending && acceptingInput && !safetyTimerRunning && capturedInputs.size() == 1);
    expectKey(capturedInputs[0][0], VK_ESCAPE, true);
    assert(trayCalls.size() == 2 && trayCalls[1].icon == initialActive
           && trayCalls[1].tip == std::wstring(appTitle) + L" - Active");
    // Successful active WM_DEVICECHANGE cancellation leaves tray untouched (zero extra Shell_NotifyIconW calls).
    assert(windowProcedure(fakeWindow(), WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&keyboardRemoved)) == TRUE);
    assert(acceptingInput && trayCalls.size() == 2);

    // WM_DEVICECHANGE while releaseErrorPending and elevated does not clear releaseErrorPending until normal focus returns.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    lastTrayIcon = initialActive;
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    capturedInputs.clear();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    fakeMessageBoxResult = IDNO;
    assert(windowProcedure(fakeWindow(), WM_CLOSE, 0, 0) == 0);
    assert(control.syntheticLeftDown && releaseErrorPending && lastError != nullptr && capturedInputs.empty());
    assert(windowProcedure(fakeWindow(), WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&keyboardRemoved)) == TRUE);
    assert(control.syntheticLeftDown && releaseErrorPending && lastError != nullptr && capturedInputs.empty()
           && safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    assert(windowProcedure(fakeWindow(), WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&keyboardRemoved)) == TRUE);
    assert(!control.syntheticLeftDown && !releaseErrorPending && lastError == nullptr && !safetyTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, true);
    assert(trayCalls.size() == 2 && trayCalls[1].tip == std::wstring(appTitle) + L" - Paused");
    assert(openHandleBalance == 0);

    // 13. Sub-180 ms mouse-chord promotion via deferred, short-lived WH_MOUSE_LL hook.
    // 13a. Fast Escape tap before armMouseHookMessage runs installs ZERO mouse hooks.
    resetCheck();
    window = fakeWindow();
    assert(interceptKey(caps, true) && behavior.isPending() && pendingGeneration == 1 && mouseHookInstalls == 0);
    assert(postedMessages.size() == 1 && postedMessages[0] == armMouseHookMessage && postedWParams[0] == 1);
    fakeTicks = 1050;
    assert(interceptKey(caps, false) && !behavior.isPressed() && mouseHook == nullptr && mouseHookInstalls == 0);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_ESCAPE, false);
    expectKey(capturedInputs[0][1], VK_ESCAPE, true);
    assert(windowProcedure(fakeWindow(), armMouseHookMessage, 1, 0) == 0);
    assert(mouseHook == nullptr && mouseHookInstalls == 0 && mouseHookUninstalls == 0);

    // 13b. Stale armMouseHookMessage generation, !acceptingInput, idempotent arm, and WH_MOUSE_LL failure fallback.
    resetCheck();
    window = fakeWindow();
    assert(interceptKey(caps, true) && pendingGeneration == 1);
    fakeTicks = 1040;
    assert(interceptKey(caps, false) && !behavior.isPressed());
    fakeTicks = 1080;
    assert(interceptKey(caps, true) && behavior.isPending() && pendingGeneration == 2);
    assert(windowProcedure(fakeWindow(), armMouseHookMessage, 1, 0) == 0);
    assert(mouseHook == nullptr && mouseHookInstalls == 0);
    assert(windowProcedure(fakeWindow(), armMouseHookMessage, 2, 0) == 0);
    assert(mouseHook == fakeMouseHook() && mouseHookInstalls == 1);
    // Duplicate armMouseHookMessage for same generation is a no-op while already armed.
    assert(windowProcedure(fakeWindow(), armMouseHookMessage, 2, 0) == 0);
    assert(mouseHook == fakeMouseHook() && mouseHookInstalls == 1);
    // Stale disarmMouseHookMessage while a press is still pending & acceptingInput must NOT unhook the active mouseHook.
    assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0);
    assert(mouseHook == fakeMouseHook() && mouseHookUninstalls == 0);
    // Releasing Caps Lock disarms mouseHook asynchronously (zero sync UnhookWindowsHookEx in WH_KEYBOARD_LL).
    postedMessages.clear();
    fakeTicks = 1120;
    assert(callKeyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(!behavior.isPressed() && mouseHook == fakeMouseHook() && mouseHookUninstalls == 0
           && syncMouseUnhooksInCallback == 0);
    assert(postedMessages.size() == 1 && postedMessages[0] == disarmMouseHookMessage);
    // Rapid next press before disarmMouseHookMessage runs must NOT have its active mouseHook disarmed.
    fakeTicks = 1130;
    assert(callKeyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(behavior.isPending() && pendingGeneration == 3);
    assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0);
    assert(mouseHook == fakeMouseHook() && mouseHookUninstalls == 0);
    // Releasing the second press posts disarmMouseHookMessage, which now unhooks cleanly off-callback.
    postedMessages.clear();
    fakeTicks = 1160;
    assert(callKeyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(!behavior.isPressed() && mouseHook == fakeMouseHook() && mouseHookUninstalls == 0
           && syncMouseUnhooksInCallback == 0);
    assert(postedMessages.size() == 1 && postedMessages[0] == disarmMouseHookMessage);
    assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0);
    assert(mouseHook == nullptr && mouseHookUninstalls == 1 && mouseHookInstalls == mouseHookUninstalls);

    resetCheck();
    window = fakeWindow();
    assert(interceptKey(caps, true) && pendingGeneration == 1);
    acceptingInput = false;
    assert(windowProcedure(fakeWindow(), armMouseHookMessage, 1, 0) == 0);
    assert(mouseHook == nullptr && mouseHookInstalls == 0);

    resetCheck();
    window = fakeWindow();
    mouseHookInstallSucceeds = false;
    assert(interceptKey(caps, true) && pendingGeneration == 1);
    assert(windowProcedure(fakeWindow(), armMouseHookMessage, 1, 0) == 0);
    assert(mouseHook == nullptr && mouseHookInstalls == 1 && enabled && lastError == nullptr && behavior.isPending());

    // 13c. mouseHookProc ignores non-HC_ACTION, WM_MOUSEMOVE, button-ups, LLMHF_INJECTED, and null data.
    resetCheck();
    window = fakeWindow();
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
    assert(mouseHook == fakeMouseHook());
    postedMessages.clear();
    auto normalMouse = makeMouse();
    auto injectedMouse = makeMouse(LLMHF_INJECTED);
    openDesktopCalls = 0;
    getForegroundWindowCalls = 0;
    assert(callMouseHook(-1, WM_LBUTTONDOWN, reinterpret_cast<LPARAM>(&normalMouse)) == 0);
    assert(callMouseHook(HC_ACTION, WM_MOUSEMOVE, reinterpret_cast<LPARAM>(&normalMouse)) == 0);
    assert(callMouseHook(HC_ACTION, WM_LBUTTONUP, reinterpret_cast<LPARAM>(&normalMouse)) == 0);
    assert(callMouseHook(HC_ACTION, WM_RBUTTONUP, reinterpret_cast<LPARAM>(&normalMouse)) == 0);
    assert(callMouseHook(HC_ACTION, WM_MBUTTONUP, reinterpret_cast<LPARAM>(&normalMouse)) == 0);
    assert(callMouseHook(HC_ACTION, WM_XBUTTONUP, reinterpret_cast<LPARAM>(&normalMouse)) == 0);
    assert(callMouseHook(HC_ACTION, WM_LBUTTONDOWN, reinterpret_cast<LPARAM>(&injectedMouse)) == 0);
    assert(callMouseHook(HC_ACTION, WM_MOUSEWHEEL, reinterpret_cast<LPARAM>(&injectedMouse)) == 0);
    assert(callMouseHook(HC_ACTION, WM_LBUTTONDOWN, 0) == 0);
    assert(nextHookCalls == 9 && openDesktopCalls == 0 && getForegroundWindowCalls == 0);
    assert(behavior.isPending() && holdTimerRunning && !safetyTimerRunning && capturedInputs.empty());
    assert(postedMessages.empty() && mouseHook == fakeMouseHook() && mouseHookUninstalls == 0);

    // 13d. All 6 mouse-chord messages promote immediately to VK_LCONTROL down before callNextHookEx and disarm off-callback.
    constexpr WPARAM mouseChordMessages[] = {
        WM_LBUTTONDOWN, WM_RBUTTONDOWN, WM_MBUTTONDOWN, WM_XBUTTONDOWN, WM_MOUSEWHEEL, WM_MOUSEHWHEEL};
    for (const WPARAM mouseMsg : mouseChordMessages) {
        resetCheck();
        window = fakeWindow();
        assert(interceptKey(caps, true) && behavior.isPending() && holdTimerRunning);
        assert(windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
        assert(mouseHook == fakeMouseHook() && mouseHookInstalls == 1);
        postedMessages.clear();
        auto mouseEvent = makeMouse(
            0, mouseMsg == WM_MOUSEWHEEL || mouseMsg == WM_MOUSEHWHEEL ? static_cast<DWORD>(120u << 16) : DWORD{0});
        assert(callMouseHook(HC_ACTION, mouseMsg, reinterpret_cast<LPARAM>(&mouseEvent)) == 0);
        assert(nextHookCalls == 1 && capturedInputsAtNextHook == 1);
        assert(behavior.isHoldingControl() && !holdTimerRunning && holdTimerKills == 1);
        assert(safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
        assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
        expectKey(capturedInputs[0][0], VK_LCONTROL, false);
        assert(mouseHook == fakeMouseHook() && mouseHookUninstalls == 0);
        assert(postedMessages.size() == 1 && postedMessages[0] == disarmMouseHookMessage);
        // Second mouse click arriving before disarmMouseHookMessage runs is a safe no-op.
        assert(callMouseHook(HC_ACTION, WM_RBUTTONDOWN, reinterpret_cast<LPARAM>(&mouseEvent)) == 0);
        assert(nextHookCalls == 2 && capturedInputs.size() == 1 && postedMessages.size() == 1);
        // Off-callback disarmMouseHookMessage unhooks cleanly.
        assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0);
        assert(mouseHook == nullptr && mouseHookUninstalls == 1);
        // Releasing Caps Lock releases VK_LCONTROL and stops safetyTimer cleanly.
        assert(interceptKey(caps, false) && !behavior.isPressed() && !control.syntheticLeftDown && !safetyTimerRunning);
        assert(capturedInputs.size() == 2 && capturedInputs[1].size() == 1);
        expectKey(capturedInputs[1][0], VK_LCONTROL, true);
        assert(mouseHookInstalls == mouseHookUninstalls);
    }

    // 13e. Winlogon desktop & elevated foreground during mouse chord cancel safely off-callback without fail(),
    // and preserve any pending synthetic release with zero doomed SendInput (acceptedCount = UINT_MAX) until normal focus returns.
    for (int mode = 0; mode < 2; ++mode) {
        resetCheck();
        window = fakeWindow();
        assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
        assert(mouseHook == fakeMouseHook());
        if (mode == 0) {
            fakeInputDesktop = L"Winlogon";
        } else {
            fakeForegroundWindow = fakeForegroundHwnd();
            fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
        }
        postedMessages.clear();
        auto click = makeMouse();
        assert(callMouseHook(HC_ACTION, WM_LBUTTONDOWN, reinterpret_cast<LPARAM>(&click)) == 0);
        assert(nextHookCalls == 1 && !acceptingInput && !capsDown && !behavior.isPressed());
        assert(!holdTimerRunning && holdTimerKills == 1 && capturedInputs.empty());
        assert(enabled && lastError == nullptr);
        assert(mouseHook == fakeMouseHook() && mouseHookUninstalls == 0);
        assert(postedMessages.size() == 2 && postedMessages[0] == refreshMessage
               && postedMessages[1] == disarmMouseHookMessage);
        assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0);
        assert(mouseHook == nullptr && mouseHookUninstalls == 1 && mouseHookInstalls == mouseHookUninstalls);
    }

    for (int blockMode = 0; blockMode < 2; ++blockMode) {
        for (int keyMode = 0; keyMode < 2; ++keyMode) {
            resetCheck();
            window = fakeWindow();
            hook = fakeKeyHook();
            fakeForegroundWindow = fakeForegroundHwnd();
            fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
            assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
            assert(mouseHook == fakeMouseHook());
            if (keyMode == 0) {
                control.syntheticLeftDown = true;
            } else {
                escapeReleasePending = true;
            }
            if (blockMode == 0) {
                fakeInputDesktop = L"Winlogon";
            } else {
                fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
            }
            postedMessages.clear();
            auto blockedClick = makeMouse();
            assert(callMouseHook(HC_ACTION, WM_LBUTTONDOWN, reinterpret_cast<LPARAM>(&blockedClick)) == 0);
            assert(nextHookCalls == 1 && !acceptingInput && !capsDown && !behavior.isPressed());
            assert(!holdTimerRunning && holdTimerKills == 1 && capturedInputs.empty());
            assert(enabled && lastError == nullptr && safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
            assert(keyMode == 0 ? control.syntheticLeftDown : escapeReleasePending);
            assert(mouseHook == fakeMouseHook() && mouseHookUninstalls == 0);
            assert(postedMessages.size() == 2 && postedMessages[0] == refreshMessage
                   && postedMessages[1] == disarmMouseHookMessage);
            assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0);
            assert(mouseHook == nullptr && mouseHookUninstalls == 1);
            assert(windowProcedure(fakeWindow(), refreshMessage, 0, 0) == 0);
            assert(hook == nullptr && hookUninstalls == 1 && capturedInputs.empty());
            assert(keyMode == 0 ? control.syntheticLeftDown : escapeReleasePending);
            assert(enabled && lastError == nullptr && safetyTimerRunning && safetyTimerInterval == fastSafetyInterval);
            if (blockMode == 0) {
                fakeInputDesktop = L"Default";
            } else {
                fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
            }
            assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
            assert(!control.syntheticLeftDown && !escapeReleasePending && acceptingInput && hook == fakeKeyHook());
            assert(!safetyTimerRunning && capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
            expectKey(capturedInputs[0][0], keyMode == 0 ? VK_LCONTROL : VK_ESCAPE, true);
            assert(mouseHookInstalls == mouseHookUninstalls && openHandleBalance == 0);
        }
    }

    // 13f. Physical Left Control held + sub-180 ms mouse chord promotes cleanly without duplicate VK_LCONTROL down.
    resetCheck();
    window = fakeWindow();
    assert(!interceptKey(leftCtrl, true) && control.physicalLeftDown);
    setAsyncKeyDown(VK_LCONTROL, true);
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
    postedMessages.clear();
    auto click = makeMouse();
    assert(callMouseHook(HC_ACTION, WM_LBUTTONDOWN, reinterpret_cast<LPARAM>(&click)) == 0);
    assert(behavior.isHoldingControl() && !holdTimerRunning && safetyTimerRunning && capturedInputs.empty());
    assert(postedMessages.size() == 1 && postedMessages[0] == disarmMouseHookMessage);
    assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0 && mouseHook == nullptr);
    setAsyncKeyDown(VK_LCONTROL, false);
    assert(interceptKey(leftCtrl, false) && !control.physicalLeftDown && control.syntheticLeftDown);
    assert(interceptKey(caps, false) && !control.syntheticLeftDown && !safetyTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, true);

    // Mouse-chord promotion failure (safetyTimer or SendInput failure) still disarms mouseHook cleanly off-callback.
    resetCheck();
    window = fakeWindow();
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
    allowSafetyTimer = false;
    postedMessages.clear();
    assert(callMouseHook(HC_ACTION, WM_LBUTTONDOWN, reinterpret_cast<LPARAM>(&click)) == 0);
    assert(!behavior.isPressed() && !enabled && !acceptingInput && lastError != nullptr);
    assert(mouseHook == fakeMouseHook() && mouseHookUninstalls == 0);
    assert(postedMessages.size() == 2 && postedMessages[0] == refreshMessage
           && postedMessages[1] == disarmMouseHookMessage);
    assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0);
    assert(mouseHook == nullptr && mouseHookUninstalls == 1 && mouseHookInstalls == mouseHookUninstalls);

    // 13g. Async off-callback mouseHook disarm across all WH_KEYBOARD_LL paths (zero sync UnhookWindowsHookEx in callback).
    // Keyboard chord promotion:
    resetCheck();
    window = fakeWindow();
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
    postedMessages.clear();
    assert(callKeyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&keyJ)) == 1 && behavior.isHoldingControl());
    assert(mouseHook == fakeMouseHook() && mouseHookInstalls == 1 && mouseHookUninstalls == 0
           && syncMouseUnhooksInCallback == 0);
    assert(postedMessages.size() == 1 && postedMessages[0] == disarmMouseHookMessage);
    assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0);
    assert(mouseHook == nullptr && mouseHookInstalls == 1 && mouseHookUninstalls == 1);

    // Keyboard chord promotion failure (safetyTimer failure) still disarms mouseHook off-callback:
    resetCheck();
    window = fakeWindow();
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
    allowSafetyTimer = false;
    postedMessages.clear();
    assert(callKeyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&keyJ)) == 0);
    assert(!behavior.isPressed() && !enabled && !acceptingInput && lastError != nullptr);
    assert(mouseHook == fakeMouseHook() && mouseHookUninstalls == 0 && syncMouseUnhooksInCallback == 0);
    assert(postedMessages.size() == 2 && postedMessages[0] == refreshMessage
           && postedMessages[1] == disarmMouseHookMessage);
    assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0);
    assert(mouseHook == nullptr && mouseHookInstalls == 1 && mouseHookUninstalls == 1);

    // Desktop switch (Winlogon) inside WH_KEYBOARD_LL disarms mouseHook off-callback:
    resetCheck();
    window = fakeWindow();
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
    fakeInputDesktop = L"Winlogon";
    postedMessages.clear();
    assert(callKeyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&keyJ)) == 0);
    assert(!acceptingInput && !behavior.isPressed() && !capsDown && !holdTimerRunning);
    assert(mouseHook == fakeMouseHook() && mouseHookUninstalls == 0 && syncMouseUnhooksInCallback == 0);
    assert(postedMessages.size() == 2 && postedMessages[0] == refreshMessage
           && postedMessages[1] == disarmMouseHookMessage);
    assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0);
    assert(mouseHook == nullptr && mouseHookInstalls == 1 && mouseHookUninstalls == 1);

    // Caps Lock already ON while a stale mouseHook is still armed passes through cleanly and disarms mouseHook off-callback:
    resetCheck();
    window = fakeWindow();
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
    fakeTicks = 1040;
    assert(callKeyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(mouseHook == fakeMouseHook() && mouseHookUninstalls == 0);
    fakeCapsKeyState = 1;
    postedMessages.clear();
    assert(callKeyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 0);
    assert(enabled && acceptingInput && lastError == nullptr && !capsDown && !behavior.isPressed());
    assert(mouseHook == fakeMouseHook() && mouseHookUninstalls == 0 && syncMouseUnhooksInCallback == 0);
    assert(postedMessages.size() == 1 && postedMessages[0] == disarmMouseHookMessage);
    assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0);
    assert(mouseHook == nullptr && mouseHookInstalls == 1 && mouseHookUninstalls == 1);

    // 13h. Synchronous off-callback mouseHook cleanup across holdTimer, WM_DEVICECHANGE, stopHook(), and WM_DESTROY.
    // holdTimer timeout:
    resetCheck();
    window = fakeWindow();
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
    assert(windowProcedure(fakeWindow(), WM_TIMER, holdTimer, 0) == 0);
    assert(behavior.isHoldingControl() && mouseHook == nullptr && mouseHookInstalls == 1 && mouseHookUninstalls == 1);

    // Keyboard removal (WM_DEVICECHANGE):
    resetCheck();
    window = fakeWindow();
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
    auto kbRemovedMouse = makeDeviceInterface(expectedKeyboardGuid);
    assert(windowProcedure(fakeWindow(), WM_DEVICECHANGE, DBT_DEVICEREMOVECOMPLETE,
                           reinterpret_cast<LPARAM>(&kbRemovedMouse)) == TRUE);
    assert(!behavior.isPressed() && mouseHook == nullptr && mouseHookInstalls == 1 && mouseHookUninstalls == 1);

    // stopHook() (suspend/lock/pause):
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
    stopHook();
    assert(hook == nullptr && hookUninstalls == 1 && mouseHook == nullptr && mouseHookInstalls == 1
           && mouseHookUninstalls == 1);

    // WM_DESTROY with mouseHook and foregroundHook both active:
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
    assert(mouseHook == fakeMouseHook());
    assert(windowProcedure(fakeWindow(), WM_DESTROY, 0, 0) == 0);
    assert(hook == nullptr && hookUninstalls == 1 && mouseHook == nullptr && mouseHookUninstalls == 1);
    assert(desktopHook == nullptr && foregroundHook == nullptr && unhookWinEventCalls == 2);

    // 14. Dynamic LOAD_LIBRARY_SEARCH_SYSTEM32 loading and cleanup of non-KnownDLL wtsapi32.dll.
    // 14a. ensureWtsApi() loads strictly from System32, resolves all 4 exports, is idempotent, and unloads cleanly.
    resetCheck();
    resetUnloadedWts();
    assert(!querySessionIsActive() && wtsQueryCalls == 0 && wtsFreeCalls == 0);
    assert(ensureWtsApi());
    assert(loadLibraryCalls == 1 && lastLoadLibraryName == L"wtsapi32.dll"
           && lastLoadLibraryFlags == static_cast<DWORD>(LOAD_LIBRARY_SEARCH_SYSTEM32));
    assert(getProcAddressCalls == 4 && getProcAddressNames.size() == 4);
    assert(getProcAddressNames[0] == "WTSQuerySessionInformationW"
           && getProcAddressNames[1] == "WTSFreeMemory"
           && getProcAddressNames[2] == "WTSRegisterSessionNotification"
           && getProcAddressNames[3] == "WTSUnRegisterSessionNotification");
    assert(wtsModule == fakeWtsModule() && openWtsModuleBalance == 1 && freeLibraryCalls == 0);
    assert(wtsQuerySessionInformation != nullptr && wtsFreeMemory != nullptr
           && wtsRegisterSessionNotification != nullptr && wtsUnRegisterSessionNotification != nullptr);
    fakeSessionState = WTSActive;
    assert(querySessionIsActive() && wtsQueryCalls == 1 && wtsFreeCalls == 1);
    // Repeated ensureWtsApi() is an idempotent no-op without re-loading the DLL.
    assert(ensureWtsApi() && loadLibraryCalls == 1 && getProcAddressCalls == 4 && openWtsModuleBalance == 1);
    unloadWtsApi();
    assert(wtsModule == nullptr && !wtsQuerySessionInformation && !wtsFreeMemory
           && !wtsRegisterSessionNotification && !wtsUnRegisterSessionNotification);
    assert(freeLibraryCalls == 1 && lastFreedModule == fakeWtsModule() && openWtsModuleBalance == 0);
    unloadWtsApi();
    assert(freeLibraryCalls == 1 && openWtsModuleBalance == 0);

    // ensureSessionMonitoring(nullptr) does not load wtsapi32.dll.
    resetCheck();
    resetUnloadedWts();
    sessionNotificationRegistered = false;
    sessionActive = true;
    assert(!ensureSessionMonitoring(nullptr));
    assert(!sessionNotificationRegistered && !sessionActive && loadLibraryCalls == 0 && wtsModule == nullptr
           && openWtsModuleBalance == 0);

    // 14b. LoadLibraryExW failure stays safely unhooked in "Waiting for your session" with slowSafetyInterval,
    // then recovers cleanly on retry when LoadLibraryExW succeeds, and WM_DESTROY unregisters before FreeLibrary.
    resetCheck();
    resetUnloadedWts();
    window = fakeWindow();
    sessionNotificationRegistered = false;
    sessionActive = false;
    acceptingInput = false;
    hook = nullptr;
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    resetTrayState();
    loadLibrarySucceeds = false;
    assert(!ensureSessionMonitoring(window));
    refresh();
    assert(loadLibraryCalls == 2 && lastLoadLibraryName == L"wtsapi32.dll"
           && lastLoadLibraryFlags == static_cast<DWORD>(LOAD_LIBRARY_SEARCH_SYSTEM32));
    assert(getProcAddressCalls == 0 && freeLibraryCalls == 0 && openWtsModuleBalance == 0);
    assert(wtsModule == nullptr && !wtsQuerySessionInformation && !wtsFreeMemory
           && !wtsRegisterSessionNotification && !wtsUnRegisterSessionNotification);
    assert(wtsRegisterCalls == 0 && wtsQueryCalls == 0 && wtsFreeCalls == 0);
    assert(enabled && !sessionNotificationRegistered && !sessionActive && !acceptingInput);
    assert(hook == nullptr && hookInstalls == 0 && messageBoxCalls == 0 && lastError == nullptr);
    assert(safetyTimerRunning && safetyTimerInterval == slowSafetyInterval
           && lastSafetyInterval == slowSafetyInterval && lastSafetyTolerance == slowSafetyTolerance);
    assert(trayRegistered && !trayShowsActiveIcon() && wideStringsEqual(trayStatusText(), L"Waiting for your session"));
    assert(trayCalls.size() == 2 && trayCalls[0].message == NIM_ADD && trayCalls[0].icon == initialPaused
           && trayCalls[0].tip == std::wstring(appTitle) + L" - Waiting for your session");
    // Retry succeeds when LoadLibraryExW succeeds -> registers session notifications, queries WTSActive, hooks cleanly.
    loadLibrarySucceeds = true;
    fakeSessionState = WTSActive;
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(loadLibraryCalls == 3 && getProcAddressCalls == 4 && freeLibraryCalls == 0 && openWtsModuleBalance == 1);
    assert(wtsModule == fakeWtsModule() && sessionNotificationRegistered && sessionActive && acceptingInput);
    assert(hook == fakeKeyHook() && hookInstalls == 1 && !safetyTimerRunning && safetyTimerKills == 1);
    assert(wtsRegisterCalls == 1 && lastWtsRegisterWindow == fakeWindow()
           && lastWtsRegisterFlags == static_cast<DWORD>(NOTIFY_FOR_THIS_SESSION));
    assert(wtsQueryCalls == 1 && wtsFreeCalls == 1 && trayShowsActiveIcon()
           && wideStringsEqual(trayStatusText(), L"Active"));
    // WM_DESTROY unregisters session notification BEFORE freeing wtsModule, leaving zero leaked handles.
    assert(windowProcedure(fakeWindow(), WM_DESTROY, 0, 0) == 0);
    assert(!sessionNotificationRegistered && wtsUnregisterCalls == 1 && lastWtsUnregisterWindow == fakeWindow());
    assert(wtsUnregisterCallsAtFreeLibrary == 1 && freeLibraryCalls == 1 && lastFreedModule == fakeWtsModule());
    assert(wtsModule == nullptr && !wtsQuerySessionInformation && !wtsFreeMemory
           && !wtsRegisterSessionNotification && !wtsUnRegisterSessionNotification && openWtsModuleBalance == 0);

    // 14c. Partial GetProcAddress failure (any of the 4 exports missing) frees the loaded module immediately
    // with zero handle leak, leaves all 4 pointers nullptr, stays safely unhooked, and recovers once exports resolve.
    constexpr const char* requiredWtsProcs[] = {
        "WTSQuerySessionInformationW",
        "WTSFreeMemory",
        "WTSRegisterSessionNotification",
        "WTSUnRegisterSessionNotification",
    };
    for (const char* missingProc : requiredWtsProcs) {
        resetCheck();
        resetUnloadedWts();
        window = fakeWindow();
        sessionNotificationRegistered = false;
        sessionActive = false;
        acceptingInput = false;
        hook = nullptr;
        activeIcon = initialActive;
        pausedIcon = initialPaused;
        resetTrayState();
        missingWtsProc = missingProc;
        refresh();
        assert(loadLibraryCalls == 1 && lastLoadLibraryName == L"wtsapi32.dll"
               && lastLoadLibraryFlags == static_cast<DWORD>(LOAD_LIBRARY_SEARCH_SYSTEM32));
        assert(freeLibraryCalls == 1 && lastFreedModule == fakeWtsModule() && openWtsModuleBalance == 0);
        assert(wtsModule == nullptr && !wtsQuerySessionInformation && !wtsFreeMemory
               && !wtsRegisterSessionNotification && !wtsUnRegisterSessionNotification);
        assert(wtsRegisterCalls == 0 && wtsQueryCalls == 0 && wtsFreeCalls == 0);
        assert(enabled && !sessionNotificationRegistered && !sessionActive && !acceptingInput);
        assert(hook == nullptr && hookInstalls == 0 && messageBoxCalls == 0 && lastError == nullptr);
        assert(safetyTimerRunning && safetyTimerInterval == slowSafetyInterval);
        assert(wideStringsEqual(trayStatusText(), L"Waiting for your session"));
        // Once all exports resolve, safety-timer retry loads cleanly and activates without leaking.
        missingWtsProc.clear();
        fakeSessionState = WTSActive;
        assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
        assert(loadLibraryCalls == 2 && freeLibraryCalls == 1 && openWtsModuleBalance == 1);
        assert(wtsModule == fakeWtsModule() && sessionNotificationRegistered && sessionActive && acceptingInput
               && hook == fakeKeyHook() && !safetyTimerRunning);
        assert(windowProcedure(fakeWindow(), WM_DESTROY, 0, 0) == 0);
        assert(!sessionNotificationRegistered && wtsUnregisterCalls == 1 && wtsUnregisterCallsAtFreeLibrary == 1);
        assert(freeLibraryCalls == 2 && wtsModule == nullptr && openWtsModuleBalance == 0);
    }

    // 14d. LoadLibraryExW succeeds once while WTSRegisterSessionNotification keeps failing (TermSrv not ready):
    // retries reuse the loaded wtsModule without re-calling LoadLibraryExW, and WM_DESTROY frees wtsModule cleanly
    // without calling WTSUnRegisterSessionNotification.
    resetCheck();
    resetUnloadedWts();
    window = fakeWindow();
    sessionNotificationRegistered = false;
    sessionActive = false;
    acceptingInput = false;
    hook = nullptr;
    wtsRegisterSucceeds = false;
    refresh();
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(loadLibraryCalls == 1 && getProcAddressCalls == 4 && freeLibraryCalls == 0 && openWtsModuleBalance == 1);
    assert(wtsRegisterCalls == 2 && !sessionNotificationRegistered && hook == nullptr
           && safetyTimerRunning && safetyTimerInterval == slowSafetyInterval);
    assert(windowProcedure(fakeWindow(), WM_DESTROY, 0, 0) == 0);
    assert(wtsUnregisterCalls == 0 && freeLibraryCalls == 1 && lastFreedModule == fakeWtsModule());
    assert(wtsModule == nullptr && !wtsQuerySessionInformation && !wtsFreeMemory
           && !wtsRegisterSessionNotification && !wtsUnRegisterSessionNotification && openWtsModuleBalance == 0);

    // 14e. WM_DESTROY when wtsapi32.dll never loaded skips both WTSUnRegisterSessionNotification and FreeLibrary;
    // defensive reload of a stale partial wtsModule frees the old module cleanly before reloading.
    resetCheck();
    resetUnloadedWts();
    sessionNotificationRegistered = false;
    assert(windowProcedure(fakeWindow(), WM_DESTROY, 0, 0) == 0);
    assert(wtsUnregisterCalls == 0 && freeLibraryCalls == 0 && openWtsModuleBalance == 0 && wtsModule == nullptr);
    assert(windowProcedure(fakeWindow(), WM_DESTROY, 0, 0) == 0);
    assert(wtsUnregisterCalls == 0 && freeLibraryCalls == 0 && openWtsModuleBalance == 0);

    resetCheck();
    wtsUnRegisterSessionNotification = nullptr;
    assert(ensureWtsApi());
    assert(freeLibraryCalls == 1 && loadLibraryCalls == 1 && openWtsModuleBalance == 1 && wtsModule == fakeWtsModule());
    assert(wtsUnRegisterSessionNotification != nullptr);
    unloadWtsApi();
    assert(freeLibraryCalls == 2 && openWtsModuleBalance == 0 && wtsModule == nullptr);

    // 15. Self-healing stale control.physicalLeftDown when a physical VK_LCONTROL key-up is missed while active.
    // 15a. Missed physical VK_LCONTROL key-up self-heals on hold timeout, key chord, mouse chord, and late controlTap.
    resetCheck();
    assert(!interceptKey(leftCtrl, true) && control.physicalLeftDown && !control.syntheticLeftDown);
    // Physical VK_LCONTROL was released without the hook seeing WM_KEYUP (async key state is up).
    setAsyncKeyDown(VK_LCONTROL, false);
    assert(interceptKey(caps, true));
    asyncKeyStateCalls = 0;
    assert(windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(behavior.isHoldingControl() && !control.physicalLeftDown && control.syntheticLeftDown);
    assert(asyncKeyStateCalls == 1 && capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    assert(interceptKey(caps, false) && !control.syntheticLeftDown && capturedInputs.size() == 2);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true);

    // Missed physical VK_LCONTROL key-up self-heals on immediate keyboard chord promotion.
    resetCheck();
    assert(!interceptKey(leftCtrl, true) && control.physicalLeftDown && !control.syntheticLeftDown);
    setAsyncKeyDown(VK_LCONTROL, false);
    assert(interceptKey(caps, true) && interceptKey(keyA, true));
    assert(behavior.isHoldingControl() && !control.physicalLeftDown && control.syntheticLeftDown);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    assert(capturedInputs[0][1].ki.wScan == 0x1E && capturedInputs[0][1].ki.dwFlags == KEYEVENTF_SCANCODE);
    assert(interceptKey(caps, false) && !control.syntheticLeftDown && capturedInputs.size() == 2);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true);

    // Missed physical VK_LCONTROL key-up self-heals on sub-180 ms mouse chord promotion.
    resetCheck();
    window = fakeWindow();
    assert(!interceptKey(leftCtrl, true) && control.physicalLeftDown && !control.syntheticLeftDown);
    setAsyncKeyDown(VK_LCONTROL, false);
    assert(interceptKey(caps, true) && windowProcedure(fakeWindow(), armMouseHookMessage, pendingGeneration, 0) == 0);
    assert(callMouseHook(HC_ACTION, WM_LBUTTONDOWN, reinterpret_cast<LPARAM>(&click)) == 0);
    assert(behavior.isHoldingControl() && !control.physicalLeftDown && control.syntheticLeftDown);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    assert(windowProcedure(fakeWindow(), disarmMouseHookMessage, 0, 0) == 0 && mouseHook == nullptr);
    assert(interceptKey(caps, false) && !control.syntheticLeftDown && capturedInputs.size() == 2);
    expectKey(capturedInputs[1][0], VK_LCONTROL, true);

    // Missed physical VK_LCONTROL key-up self-heals on late >= 180 ms release (controlTap).
    resetCheck();
    assert(!interceptKey(leftCtrl, true) && control.physicalLeftDown && !control.syntheticLeftDown);
    setAsyncKeyDown(VK_LCONTROL, false);
    assert(interceptKey(caps, true));
    fakeTicks = 1000 + KeyBehavior::holdDelay;
    assert(interceptKey(caps, false) && !control.physicalLeftDown && !control.syntheticLeftDown);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_LCONTROL, false);
    expectKey(capturedInputs[0][1], VK_LCONTROL, true);

    // 15b. Genuinely held physical Left Control (GetAsyncKeyState(VK_LCONTROL) & 0x8000) is still respected
    // across hold, key chord, and controlTap without injecting duplicate VK_LCONTROL down.
    resetCheck();
    assert(!interceptKey(leftCtrl, true) && control.physicalLeftDown && !control.syntheticLeftDown);
    setAsyncKeyDown(VK_LCONTROL, true);
    assert(interceptKey(caps, true) && !interceptKey(keyA, true));
    assert(behavior.isHoldingControl() && control.physicalLeftDown && !control.syntheticLeftDown
           && capturedInputs.empty());
    setAsyncKeyDown(VK_LCONTROL, false);
    assert(interceptKey(leftCtrl, false) && !control.physicalLeftDown && control.syntheticLeftDown);
    assert(interceptKey(caps, false) && !control.syntheticLeftDown && capturedInputs.size() == 1);
    expectKey(capturedInputs[0][0], VK_LCONTROL, true);

    resetCheck();
    assert(!interceptKey(leftCtrl, true) && control.physicalLeftDown);
    setAsyncKeyDown(VK_LCONTROL, true);
    assert(interceptKey(caps, true));
    fakeTicks = 1000 + KeyBehavior::holdDelay;
    assert(interceptKey(caps, false) && control.physicalLeftDown && !control.syntheticLeftDown
           && capturedInputs.empty());

    // 15c. Zero GetAsyncKeyState overhead on hold/controlTap when control.physicalLeftDown == false,
    // and fresh VK_LCONTROL down while Caps Lock is pending is not falsely self-healed.
    resetCheck();
    asyncKeyStateCalls = 0;
    assert(interceptKey(caps, true) && asyncKeyStateCalls == 1); // Only the VK_CAPITAL autorepeat guard on key-down.
    asyncKeyStateCalls = 0;
    assert(windowProcedure(nullptr, WM_TIMER, holdTimer, 0) == 0);
    assert(control.syntheticLeftDown && asyncKeyStateCalls == 0);
    assert(interceptKey(caps, false) && !control.syntheticLeftDown && asyncKeyStateCalls == 0);

    resetCheck();
    assert(interceptKey(caps, true) && holdTimerRunning);
    setAsyncKeyDown(VK_LCONTROL, false);
    asyncKeyStateCalls = 0;
    assert(!interceptKey(leftCtrl, true) && behavior.isHoldingControl() && control.physicalLeftDown
           && !control.syntheticLeftDown && capturedInputs.empty());
    assert(asyncKeyStateCalls == 1); // Only the chord-autorepeat check in interceptTrackedKey, no self-heal query.
    assert(interceptKey(caps, false) && control.physicalLeftDown && !control.syntheticLeftDown
           && capturedInputs.empty());

    // 16. WH_KEYBOARD_LL autorepeat guard for un-intercepted VK_CAPITAL presses.
    // 16a. Caps Lock ON passthrough -> Windows toggles Caps Lock OFF and marks VK_CAPITAL async-down ->
    // holding past repeat delay passes autorepeats AND matching WM_KEYUP through cleanly without starting a press.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    fakeCapsKeyState = 1;
    fakeAsyncCapsState = 0;
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 0);
    assert(enabled && acceptingInput && !capsDown && !behavior.isPressed() && !holdTimerRunning);
    assert(capturedInputs.empty() && postedMessages.empty() && lastError == nullptr);
    // Windows processes the passed-through keydown: toggles Caps Lock OFF and sets VK_CAPITAL down in gafAsyncKeyState.
    fakeCapsKeyState = 0;
    fakeAsyncCapsState = static_cast<SHORT>(0x8000);
    for (int i = 0; i < 3; ++i) {
        assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 0);
    }
    assert(enabled && acceptingInput && !capsDown && !behavior.isPressed() && !holdTimerRunning && !safetyTimerRunning);
    assert(capturedInputs.empty() && postedMessages.empty() && lastError == nullptr);
    // Physical release passes through to Windows so its original keydown is matched cleanly.
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 0);
    assert(enabled && acceptingInput && !capsDown && !behavior.isPressed() && capturedInputs.empty());
    // Windows clears MSB (0x8000) on key-up (LSB 0x0001 may remain set); next fresh tap emits Escape cleanly.
    fakeAsyncCapsState = 0x0001;
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(behavior.isPending() && capsDown && holdTimerRunning);
    fakeTicks = 1040;
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(!behavior.isPressed() && !capsDown && !holdTimerRunning && !safetyTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_ESCAPE, false);
    expectKey(capturedInputs[0][1], VK_ESCAPE, true);

    // 16b. Elevated-window passthrough -> focus switches to normal window while still holding Caps Lock ->
    // hardware autorepeats and matching WM_KEYUP pass through cleanly without hijacking or swallowing key-up.
    resetCheck();
    window = fakeWindow();
    hook = fakeKeyHook();
    fakeForegroundWindow = fakeForegroundHwnd();
    fakeForegroundIntegrity = SECURITY_MANDATORY_HIGH_RID;
    fakeCapsKeyState = 1;
    fakeAsyncCapsState = 0;
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 0);
    assert(enabled && acceptingInput && !capsDown && !behavior.isPressed() && capturedInputs.empty());
    // Windows handles the passed-through keydown in the elevated window (toggle becomes OFF, async state down).
    fakeCapsKeyState = 0;
    fakeAsyncCapsState = static_cast<SHORT>(0x8000);
    // Focus switches to a normal window while the user is still holding Caps Lock.
    fakeForegroundIntegrity = SECURITY_MANDATORY_MEDIUM_RID;
    for (int i = 0; i < 3; ++i) {
        assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 0);
    }
    assert(enabled && acceptingInput && !capsDown && !behavior.isPressed() && !holdTimerRunning && !safetyTimerRunning);
    assert(capturedInputs.empty() && postedMessages.empty() && lastError == nullptr);
    // Matching WM_KEYUP in the normal window passes through cleanly to Windows.
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 0);
    assert(enabled && acceptingInput && !capsDown && !behavior.isPressed() && capturedInputs.empty());
    // Once released, the next fresh Caps Lock tap in the normal window emits Escape immediately.
    fakeAsyncCapsState = 0;
    assert(keyboardHook(HC_ACTION, WM_KEYDOWN, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(behavior.isPending() && capsDown && holdTimerRunning);
    fakeTicks = 1045;
    assert(keyboardHook(HC_ACTION, WM_KEYUP, reinterpret_cast<LPARAM>(&caps)) == 1);
    assert(!behavior.isPressed() && !capsDown && !holdTimerRunning && !safetyTimerRunning);
    assert(capturedInputs.size() == 1 && capturedInputs[0].size() == 2);
    expectKey(capturedInputs[0][0], VK_ESCAPE, false);
    expectKey(capturedInputs[0][1], VK_ESCAPE, true);
    assert(openHandleBalance == 0);

    // 17. updateTray() handles NIM_SETVERSION failure by deleting the v0 icon, resetting tray state,
    // keeping slowSafetyInterval scheduled, and recovering cleanly on a subsequent safety-timer retry.
    resetCheck();
    window = fakeWindow();
    activeIcon = initialActive;
    pausedIcon = initialPaused;
    resetTrayState();
    traySetVersionSucceeds = false;
    refresh();
    assert(trayCalls.size() == 3);
    assert(trayCalls[0].message == NIM_ADD && trayCalls[0].icon == initialActive
           && trayCalls[0].tip == std::wstring(appTitle) + L" - Active");
    assert(trayCalls[1].message == NIM_SETVERSION && trayCalls[1].version == NOTIFYICON_VERSION_4);
    assert(trayCalls[2].message == NIM_DELETE && trayCalls[2].flags == 0 && trayCalls[2].version == 0);
    assert(!trayRegistered && lastTrayTip[0] == L'\0' && lastTrayIcon == nullptr);
    assert(enabled && acceptingInput && hook == fakeKeyHook() && lastError == nullptr);
    assert(safetyTimerRunning && safetyTimerInterval == slowSafetyInterval
           && lastSafetyInterval == slowSafetyInterval && lastSafetyTolerance == slowSafetyTolerance);
    // Later retry succeeds once Shell_NotifyIconW(NIM_SETVERSION) succeeds, registering v4 and stopping the timer.
    traySetVersionSucceeds = true;
    trayCalls.clear();
    assert(windowProcedure(fakeWindow(), WM_TIMER, safetyTimer, 0) == 0);
    assert(trayCalls.size() == 2);
    assert(trayCalls[0].message == NIM_ADD && trayCalls[0].icon == initialActive
           && trayCalls[0].tip == std::wstring(appTitle) + L" - Active");
    assert(trayCalls[1].message == NIM_SETVERSION && trayCalls[1].version == NOTIFYICON_VERSION_4);
    assert(trayRegistered && lastTrayIcon == initialActive
           && wideStringsEqual(lastTrayTip, (std::wstring(appTitle) + L" - Active").c_str()));
    assert(!safetyTimerRunning && safetyTimerKills == 1);

    std::puts("Windows remapper checks passed");
}
