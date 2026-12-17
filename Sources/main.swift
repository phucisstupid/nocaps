import AppKit
import Carbon
import Darwin
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, AppLifecycleHost {
    private static let reusableTimerInterval: CFTimeInterval = 31_536_000.0
    private static let screenIsLockedNotification = Notification.Name("com.apple.screenIsLocked")
    private static let screenIsUnlockedNotification = Notification.Name("com.apple.screenIsUnlocked")
    static let reopenNotification = Notification.Name("app.nocaps.NoCaps.reopen")
    static let terminationSignals: [Int32] = [SIGTERM, SIGINT, SIGHUP]

    private let remapper = KeyRemapper()
    private let appTitle = "NoCaps \(appVersion())"
    private var lifecycle: AppLifecycle!
    private var preflightThread: pthread_t?
    private var signalSources: [DispatchSourceSignal] = []
    private var terminatingBySignal = false
    private var observersRegistered = false
    private var statusItem: NSStatusItem?
    private var statusHeader: NSMenuItem?
    private var toggle: NSMenuItem?
    private var launchAtLogin: NSMenuItem?
    private var permissions: NSMenuItem?
    private var details: NSMenuItem?
    private var timer: CFRunLoopTimer?
    private var displayedDisabled: Bool?
    private var displayedAccessibilityDescription: String?
    private var displayedToolTipKey: String?
    private var displayedToolTipIsError = false
    #if NOCAPS_CHECKS
        struct TestHooks {
            var sessionIsActive: (() -> Bool)?
            var isRemapperRunning: (() -> Bool)?
            var hasRemapperEventTap: (() -> Bool)?
            var isRemapperIdle: (() -> Bool)?
            var isRemapperKeyPressed: (() -> Bool)?
            var hasModalWindow: (() -> Bool)?
            var isConsoleSession: (() -> Bool)?
            var isScreenLocked: (() -> Bool)?
            var isSecureInputEnabled: (() -> Bool)?
            var checkAccessStatus: (() -> KeyboardAccess.AccessStatus)?
            var hasAllApplicationsTrust: (() -> Bool)?
            var startRemapper: (() throws -> Int)?
            var stopRemapper: (() throws -> Bool)?
            var updateSession: ((Bool) throws -> Void)?
            var permissionModel: KeyboardAccess.PermissionModel?
            var requestAccess: (() -> KeyboardAccess.AccessStatus)?
            var activateApp: (() -> Void)?
            var focusModalWindow: (() -> Void)?
            var openSettingsURL: ((URL) -> Void)?
            var presentGuidanceModal: ((KeyboardAccess.PermissionGuidance) -> Bool)?
            var presentErrorModal: ((String) -> Void)?
            var presentQuitRestoreFailureModal: ((String) -> Bool)?
            var loginItemStatus: (() -> SMAppService.Status)?
            var registerLoginItem: (() throws -> Void)?
            var unregisterLoginItem: (() throws -> Void)?
            var openLoginItemsSettings: (() -> Void)?
            var isAppRunning: (() -> Bool)?
            var exitProcess: ((Int32) -> Void)?
            var terminateApplication: (() -> Void)?
            var currentAppleEvent: (() -> NSAppleEventDescriptor?)?
            var onSafetyTimerFired: (() -> Void)?
        }

        static let toggleEnabledSelector = #selector(toggleEnabled)
        static let toggleLaunchAtLoginSelector = #selector(toggleLaunchAtLogin)
        static let openPermissionsSelector = #selector(openPermissions)
        static let showLastErrorSelector = #selector(showLastError)

        var testHooks: TestHooks?
        var testStatusButton: NSStatusBarButton?
        var testStatusMenu: NSMenu?
        var currentSafetyTimer: CFRunLoopTimer? { timer }
        var appLifecycle: AppLifecycle { lifecycle }
        var hasPreflightThread: Bool { preflightThread != nil }
        var installedSignalSourceCount: Int { signalSources.count }
        var testTerminatingBySignal: Bool {
            get { terminatingBySignal }
            set { terminatingBySignal = newValue }
        }

        func configureTestUI(
            header: NSMenuItem, toggle: NSMenuItem, permissions: NSMenuItem, details: NSMenuItem,
            button: NSStatusBarButton
        ) {
            statusHeader = header
            self.toggle = toggle
            self.permissions = permissions
            self.details = details
            testStatusButton = button
        }

        func testDispatchSafetyTimer(_ firedTimer: CFRunLoopTimer?) {
            handleSafetyTimerFired(firedTimer)
        }

        func testRegisterReopenObserver(name: Notification.Name = AppDelegate.reopenNotification) {
            registerReopenObserver(name: name)
        }

        func testSetPreflightThread(_ thread: pthread_t) {
            preflightThread = thread
        }

        func testInstallSignalHandlers() {
            installSignalHandlers()
        }

        func testHandleTerminationSignal() {
            handleTerminationSignal()
        }
    #endif

    private var statusButton: NSStatusBarButton? {
        #if NOCAPS_CHECKS
            if let testStatusButton { return testStatusButton }
        #endif
        return statusItem?.button
    }

    private var statusMenu: NSMenu? {
        #if NOCAPS_CHECKS
            if let testStatusMenu { return testStatusMenu }
        #endif
        return statusItem?.menu
    }

    override init() {
        super.init()
        lifecycle = AppLifecycle(appTitle: appTitle, host: self)
    }

    deinit {
        cancelSignalHandlers()
        if let thread = preflightThread { pthread_join(thread, nil) }
        if let timer { CFRunLoopTimerInvalidate(timer) }
        if observersRegistered {
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            DistributedNotificationCenter.default().removeObserver(self)
        }
    }

    fileprivate func installSignalHandlers() {
        guard signalSources.isEmpty else { return }
        for sig in Self.terminationSignals {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                self?.handleTerminationSignal()
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func cancelSignalHandlers() {
        for source in signalSources {
            source.cancel()
        }
        signalSources.removeAll()
    }

    private func isApplicationRunning() -> Bool {
        #if NOCAPS_CHECKS
            if let override = testHooks?.isAppRunning { return override() }
        #endif
        return NSApp.isRunning
    }

    private func exitProcess(_ code: Int32) {
        #if NOCAPS_CHECKS
            if let override = testHooks?.exitProcess {
                override(code)
                return
            }
        #endif
        exit(code)
    }

    private func terminateApplication() {
        #if NOCAPS_CHECKS
            if let override = testHooks?.terminateApplication {
                override()
                return
            }
        #endif
        NSApp.terminate(nil)
    }

    private func handleTerminationSignal() {
        guard !terminatingBySignal else { return }
        terminatingBySignal = true
        cancelSignalHandlers()
        _ = lifecycle.handleSignalTerminate()
        _ = joinAccessPreflight()
        if lifecycle.isModalAlertOpen || !isApplicationRunning() {
            exitProcess(0)
            return
        }
        statusMenu?.cancelTrackingWithoutAnimation()
        terminateApplication()
    }

    fileprivate func beginAccessPreflight() {
        var thread: pthread_t?
        if pthread_create(
            &thread, nil,
            { _ in
                let status = autoreleasepool { KeyboardAccess.checkStatus() }
                return UnsafeMutableRawPointer(bitPattern: status.rawValue + 1)
            }, nil) == 0
        {
            preflightThread = thread
        }
    }

    private func joinAccessPreflight() -> KeyboardAccess.AccessStatus? {
        guard let thread = preflightThread else { return nil }
        var result: UnsafeMutableRawPointer?
        pthread_join(thread, &result)
        preflightThread = nil
        let encoded = result.map { UInt(bitPattern: $0) } ?? 0
        return encoded > 0 ? KeyboardAccess.AccessStatus(rawValue: encoded - 1) : nil
    }

    func applicationDidFinishLaunching(_: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            drawIcon(in: context, size: bounds.width, monochrome: true)
            context.restoreGState()
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = appTitle
        item.button?.image = icon
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item

        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
        ] {
            center.addObserver(self, selector: #selector(sessionChanged), name: name, object: nil)
        }
        for name in [
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
        ] {
            center.addObserver(self, selector: #selector(screenSleepChanged), name: name, object: nil)
        }
        center.addObserver(
            self, selector: #selector(applicationActivated),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        let distributedCenter = DistributedNotificationCenter.default()
        for name in [Self.screenIsLockedNotification, Self.screenIsUnlockedNotification] {
            distributedCenter.addObserver(
                self, selector: #selector(screenLockChanged), name: name, object: nil,
                suspensionBehavior: .deliverImmediately)
        }
        registerReopenObserver(on: distributedCenter, name: Self.reopenNotification)

        remapper.onInputSuspended = { [weak self] error in
            self?.lifecycle.handleInputSuspended(error: error)
        }
        remapper.onWakeFromIdle = { [weak self] in
            self?.lifecycle.handleWakeFromIdle()
        }
        remapper.onIdleMouseWake = { [weak self] in
            self?.lifecycle.handleIdleMouseWake()
        }
        remapper.monitorKeyboards { [weak self] in
            self?.lifecycle.refresh(keyboardsChanged: true)
        }

        if lifecycle.launch(preflightedStatus: { self.joinAccessPreflight() }) {
            promptForPermissions(
                checkPermission: false, showActivationError: false, openSettingsWithoutGuidance: false)
        }
    }

    // MARK: - AppLifecycleHost

    var sessionIsActive: Bool {
        #if NOCAPS_CHECKS
            if let override = testHooks?.sessionIsActive { return override() }
        #endif
        return remapper.sessionIsActive
    }

    var isRemapperRunning: Bool {
        #if NOCAPS_CHECKS
            if let override = testHooks?.isRemapperRunning { return override() }
        #endif
        return remapper.isRunning
    }

    var hasRemapperEventTap: Bool {
        #if NOCAPS_CHECKS
            if let override = testHooks?.hasRemapperEventTap { return override() }
        #endif
        return remapper.hasEventTap
    }

    var isRemapperIdle: Bool {
        #if NOCAPS_CHECKS
            if let override = testHooks?.isRemapperIdle { return override() }
        #endif
        return remapper.isIdle
    }

    var isRemapperKeyPressed: Bool {
        #if NOCAPS_CHECKS
            if let override = testHooks?.isRemapperKeyPressed { return override() }
        #endif
        return remapper.isKeyPressed
    }

    var hasModalWindow: Bool {
        #if NOCAPS_CHECKS
            if let override = testHooks?.hasModalWindow { return override() }
        #endif
        return NSApp?.modalWindow != nil
    }

    func isConsoleSession() -> Bool {
        #if NOCAPS_CHECKS
            if let override = testHooks?.isConsoleSession { return override() }
        #endif
        return KeyRemapper.isConsoleSession()
    }

    func isScreenLocked() -> Bool {
        #if NOCAPS_CHECKS
            if let override = testHooks?.isScreenLocked { return override() }
        #endif
        return KeyRemapper.isScreenLocked()
    }

    func isSecureInputEnabled() -> Bool {
        #if NOCAPS_CHECKS
            if let override = testHooks?.isSecureInputEnabled { return override() }
        #endif
        return IsSecureEventInputEnabled()
    }

    func checkAccessStatus() -> KeyboardAccess.AccessStatus {
        #if NOCAPS_CHECKS
            if let override = testHooks?.checkAccessStatus { return override() }
        #endif
        return KeyboardAccess.checkStatus()
    }

    func hasAllApplicationsTrust() -> Bool {
        #if NOCAPS_CHECKS
            if let override = testHooks?.hasAllApplicationsTrust { return override() }
        #endif
        return KeyboardAccess.hasAllApplicationsTrust()
    }

    func consumeRecentInput() -> Bool { remapper.consumeRecentInput() }
    func checkEventTapEnabled() -> Bool { remapper.checkEventTapEnabled() }
    func verifyMapping() throws -> Bool { try remapper.verifyMapping() }
    func verifyMappingIfNeeded() throws -> Bool { try remapper.verifyMappingIfNeeded() }
    func enterIdle() -> Bool { remapper.enterIdle() }
    func disableIdleMouseTap() { remapper.disableIdleMouseTap() }
    func rearmIdleMouseTap() { remapper.rearmIdleMouseTap() }

    func startRemapper() throws -> Int {
        #if NOCAPS_CHECKS
            if let override = testHooks?.startRemapper { return try override() }
        #endif
        return try remapper.start()
    }

    func stopRemapper() throws -> Bool {
        #if NOCAPS_CHECKS
            if let override = testHooks?.stopRemapper { return try override() }
        #endif
        return try remapper.stop()
    }

    func updateSession(isActive: Bool) throws {
        #if NOCAPS_CHECKS
            if let override = testHooks?.updateSession {
                try override(isActive)
                return
            }
        #endif
        try remapper.updateSession(isActive: isActive)
    }

    func reclaimMemory() { malloc_zone_pressure_relief(nil, 0) }

    private func activateApp() {
        #if NOCAPS_CHECKS
            if let override = testHooks?.activateApp {
                override()
                return
            }
        #endif
        NSApp.activate(ignoringOtherApps: true)
    }

    private func currentPermissionModel() -> KeyboardAccess.PermissionModel {
        #if NOCAPS_CHECKS
            if let override = testHooks?.permissionModel { return override }
        #endif
        return KeyboardAccess.currentPermissionModel
    }

    private func requestKeyboardAccess() -> KeyboardAccess.AccessStatus {
        #if NOCAPS_CHECKS
            if let override = testHooks?.requestAccess { return override() }
        #endif
        return KeyboardAccess.requestAccess()
    }

    private func openSettingsURL(_ url: URL) {
        #if NOCAPS_CHECKS
            if let override = testHooks?.openSettingsURL {
                override(url)
                return
            }
        #endif
        NSWorkspace.shared.open(url)
    }

    func focusModalWindow() {
        #if NOCAPS_CHECKS
            if let override = testHooks?.focusModalWindow {
                override()
                return
            }
        #endif
        activateApp()
        NSApp?.modalWindow?.makeKeyAndOrderFront(nil)
    }

    func scheduleSafetyTimer(_ schedule: AppLifecycle.TimerSchedule) -> Bool {
        let fireDate = CFAbsoluteTimeGetCurrent() + schedule.delay
        if let timer, CFRunLoopTimerIsValid(timer) {
            CFRunLoopTimerSetTolerance(timer, schedule.tolerance)
            CFRunLoopTimerSetNextFireDate(timer, fireDate)
            return true
        }
        if let timer {
            CFRunLoopTimerInvalidate(timer)
            self.timer = nil
        }
        var context = CFRunLoopTimerContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        guard
            let next = CFRunLoopTimerCreate(
                kCFAllocatorDefault, fireDate, Self.reusableTimerInterval, 0, 0,
                { firedTimer, info in
                    guard let info else { return }
                    Unmanaged<AppDelegate>.fromOpaque(info).takeUnretainedValue().handleSafetyTimerFired(firedTimer)
                }, &context)
        else {
            return false
        }
        CFRunLoopTimerSetTolerance(next, schedule.tolerance)
        timer = next
        CFRunLoopAddTimer(CFRunLoopGetMain(), next, .commonModes)
        return true
    }

    func cancelSafetyTimer() {
        if let timer {
            CFRunLoopTimerInvalidate(timer)
            self.timer = nil
        }
    }

    func statusDidChange(_ snapshot: AppLifecycle.StatusSnapshot) {
        if let statusHeader, statusHeader.title != snapshot.menuTitle {
            statusHeader.title = snapshot.menuTitle
        }
        if let toggle, let permissions, let details {
            let toggleState: NSControl.StateValue = snapshot.enabled ? .on : .off
            if toggle.state != toggleState { toggle.state = toggleState }
            if permissions.isHidden != snapshot.trusted { permissions.isHidden = snapshot.trusted }
            if permissions.title != snapshot.permissionsTitle { permissions.title = snapshot.permissionsTitle }
            let hideDetails = snapshot.lastError == nil
            if details.isHidden != hideDetails { details.isHidden = hideDetails }
        }
        if let button = statusButton {
            if displayedDisabled != snapshot.appearsDisabled {
                displayedDisabled = snapshot.appearsDisabled
                button.appearsDisabled = snapshot.appearsDisabled
            }
            if displayedAccessibilityDescription != snapshot.accessibilityDescription {
                displayedAccessibilityDescription = snapshot.accessibilityDescription
                button.image?.accessibilityDescription = snapshot.accessibilityDescription
                button.setAccessibilityLabel(snapshot.accessibilityDescription)
            }
            if displayedToolTipKey != snapshot.toolTipKey || displayedToolTipIsError != snapshot.toolTipIsError {
                displayedToolTipKey = snapshot.toolTipKey
                displayedToolTipIsError = snapshot.toolTipIsError
                button.toolTip = snapshot.toolTip
            }
        }
    }

    private func handleSafetyTimerFired(_ firedTimer: CFRunLoopTimer?) {
        guard let firedTimer, timer === firedTimer else { return }
        #if NOCAPS_CHECKS
            if let override = testHooks?.onSafetyTimerFired {
                override()
                return
            }
        #endif
        lifecycle.handleSafetyTimerFired()
    }

    private func registerReopenObserver(
        on center: DistributedNotificationCenter = .default(),
        name: Notification.Name = AppDelegate.reopenNotification
    ) {
        center.addObserver(
            self, selector: #selector(reopenRequested), name: name, object: nil,
            suspensionBehavior: .deliverImmediately)
        observersRegistered = true
    }

    // MARK: - Menu & AppKit Actions

    private func currentLoginItemStatus() -> SMAppService.Status {
        #if NOCAPS_CHECKS
            if let override = testHooks?.loginItemStatus { return override() }
        #endif
        return SMAppService.mainApp.status
    }

    private func registerLoginItem() throws {
        #if NOCAPS_CHECKS
            if let override = testHooks?.registerLoginItem {
                try override()
                return
            }
        #endif
        try SMAppService.mainApp.register()
    }

    private func unregisterLoginItem() throws {
        #if NOCAPS_CHECKS
            if let override = testHooks?.unregisterLoginItem {
                try override()
                return
            }
        #endif
        try SMAppService.mainApp.unregister()
    }

    private func openLoginItemsSettings() {
        #if NOCAPS_CHECKS
            if let override = testHooks?.openLoginItemsSettings {
                override()
                return
            }
        #endif
        SMAppService.openSystemSettingsLoginItems()
    }

    private func updateLoginItem() {
        guard let launchAtLogin else { return }
        let status = currentLoginItemStatus()
        launchAtLogin.state = status == .enabled ? .on : .off
        launchAtLogin.title = status == .requiresApproval ? "Launch at Login — Allow in Settings…" : "Launch at Login"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if toggle == nil {
            let header = NSMenuItem(title: lifecycle.statusSnapshot.menuTitle, action: nil, keyEquivalent: "")
            header.isEnabled = false
            let items = [
                NSMenuItem(title: "Enable NoCaps", action: #selector(toggleEnabled), keyEquivalent: ""),
                NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: ""),
                NSMenuItem(title: "Allow Keyboard Access…", action: #selector(openPermissions), keyEquivalent: ""),
                NSMenuItem(title: "Show Error…", action: #selector(showLastError), keyEquivalent: ""),
            ]
            menu.addItem(header)
            menu.addItem(.separator())
            for item in items {
                item.target = self
                menu.addItem(item)
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit NoCaps", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
                .target = NSApp
            (statusHeader, toggle, launchAtLogin, permissions, details) = (
                header, items[0], items[1], items[2], items[3]
            )
        }
        lifecycle.handleMenuWillOpen()
        updateLoginItem()
    }

    func menuDidClose(_: NSMenu) {
        malloc_zone_pressure_relief(nil, 0)
    }

    @objc private func toggleEnabled() {
        guard !lifecycle.focusExistingModalAlert() else { return }
        if lifecycle.toggleEnabled() {
            promptForPermissions(
                checkPermission: false, showActivationError: true, openSettingsWithoutGuidance: true)
            return
        }
        showLastError()
    }

    @objc private func openPermissions() {
        promptForPermissions(
            checkPermission: true, showActivationError: true, openSettingsWithoutGuidance: true)
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        handleReopen()
    }

    func handleReopen() -> Bool {
        guard isConsoleSession(), !isScreenLocked() else {
            return false
        }
        if lifecycle.focusExistingModalAlert() {
            return false
        }
        statusButton?.performClick(nil)
        return false
    }

    func promptForPermissions(
        checkPermission: Bool, showActivationError: Bool, openSettingsWithoutGuidance: Bool
    ) {
        guard !lifecycle.focusExistingModalAlert() else { return }
        let model = currentPermissionModel()
        let result = lifecycle.runPermissionPrompt(
            checkPermission: checkPermission,
            showActivationError: showActivationError,
            openSettingsWithoutGuidance: openSettingsWithoutGuidance,
            permissionModel: model,
            confirmGuidance: { showPermissionGuidance($0) },
            requestAccess: {
                activateApp()
                return requestKeyboardAccess()
            }
        )
        if result.shouldOpenSettings, let url = URL(string: KeyboardAccess.settingsURLString(for: model)) {
            openSettingsURL(url)
        }
        if let error = result.errorToShow {
            showError(error)
        }
    }

    @objc private func reopenRequested(_: Notification) {
        _ = handleReopen()
    }

    @objc private func toggleLaunchAtLogin() {
        guard !lifecycle.focusExistingModalAlert() else { return }
        do {
            switch currentLoginItemStatus() {
            case .enabled: try unregisterLoginItem()
            case .requiresApproval: openLoginItemsSettings()
            default:
                try registerLoginItem()
                if currentLoginItemStatus() == .requiresApproval { openLoginItemsSettings() }
            }
        } catch {
            if currentLoginItemStatus() == .requiresApproval {
                openLoginItemsSettings()
            } else {
                showError("Could not change Launch at Login. \(AppLifecycle.errorMessage(for: error))")
            }
        }
        updateLoginItem()
    }

    @objc private func applicationActivated(_: NSNotification) {
        lifecycle.handleApplicationActivated()
    }

    @objc private func screenSleepChanged(_ notification: NSNotification) {
        lifecycle.handleScreenSleepChanged(sleeping: notification.name == NSWorkspace.screensDidSleepNotification)
    }

    @objc private func screenLockChanged(_ notification: Notification) {
        lifecycle.handleScreenLockChanged(locked: notification.name == Self.screenIsLockedNotification)
    }

    @objc private func sessionChanged(_ notification: NSNotification) {
        let event: AppLifecycle.SessionEvent
        switch notification.name {
        case NSWorkspace.willSleepNotification:
            event = .willSleep
        case NSWorkspace.sessionDidResignActiveNotification:
            event = .didResignActive
        case NSWorkspace.didWakeNotification:
            event = .didWake
        case NSWorkspace.sessionDidBecomeActiveNotification:
            event = .didBecomeActive
        default:
            return
        }
        lifecycle.handleSessionChanged(event)
    }

    @objc private func showLastError() {
        guard !lifecycle.focusExistingModalAlert() else { return }
        if let lastError = lifecycle.lastError { showError(lastError) }
    }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        if terminatingBySignal {
            return .terminateNow
        }
        let currentEvent: NSAppleEventDescriptor?
        #if NOCAPS_CHECKS
            if let override = testHooks?.currentAppleEvent {
                currentEvent = override()
            } else {
                currentEvent = NSAppleEventManager.shared().currentAppleEvent
            }
        #else
            currentEvent = NSAppleEventManager.shared().currentAppleEvent
        #endif
        let isSystemShutdown = AppLifecycle.isSystemSessionEndQuitEvent(currentEvent)
        let decision = lifecycle.handleShouldTerminate(isSystemShutdown: isSystemShutdown) { message in
            presentQuitRestoreFailureAlert(message)
        }
        return decision == .terminateNow ? .terminateNow : .terminateCancel
    }

    private func presentQuitRestoreFailureAlert(_ message: String) -> Bool {
        activateApp()
        #if NOCAPS_CHECKS
            if let override = testHooks?.presentQuitRestoreFailureModal {
                return override(message)
            }
        #endif
        let shouldQuitAnyway = autoreleasepool {
            let alert = NSAlert()
            alert.messageText = "NoCaps needs attention"
            alert.informativeText = message
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Keep Running")
            let quitButton = alert.addButton(withTitle: "Quit Anyway")
            quitButton.hasDestructiveAction = true
            return alert.runModal() == .alertSecondButtonReturn
        }
        malloc_zone_pressure_relief(nil, 0)
        return shouldQuitAnyway
    }

    private func showPermissionGuidance(_ guidance: KeyboardAccess.PermissionGuidance) -> Bool {
        lifecycle.performModalAlert(fallback: false) {
            activateApp()
            #if NOCAPS_CHECKS
                if let override = testHooks?.presentGuidanceModal {
                    return override(guidance)
                }
            #endif
            let shouldOpen = autoreleasepool {
                let alert = NSAlert()
                alert.messageText = guidance.title
                alert.informativeText = guidance.message
                alert.alertStyle = .informational
                alert.addButton(withTitle: guidance.openButtonTitle)
                alert.addButton(withTitle: "Later").keyEquivalent = "\u{1b}"
                return alert.runModal() == .alertFirstButtonReturn
            }
            malloc_zone_pressure_relief(nil, 0)
            return shouldOpen
        }
    }

    private func showError(_ message: String) {
        lifecycle.performModalAlert(fallback: ()) {
            activateApp()
            #if NOCAPS_CHECKS
                if let override = testHooks?.presentErrorModal {
                    override(message)
                    return
                }
            #endif
            autoreleasepool {
                let alert = NSAlert()
                alert.messageText = "NoCaps needs attention"
                alert.informativeText = message
                alert.alertStyle = .warning
                alert.runModal()
            }
            malloc_zone_pressure_relief(nil, 0)
        }
    }
}

func postReopenNotification(name: String = AppDelegate.reopenNotification.rawValue) {
    guard let center = CFNotificationCenterGetDistributedCenter() else { return }
    CFNotificationCenterPostNotification(center, CFNotificationName(name as CFString), nil, nil, true)
}

private func signalExistingInstanceAndExit() -> Never {
    postReopenNotification()
    _exit(0)
}

private func acquireInstanceLock() -> Int32? {
    let length = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
    guard length > 1 else { return nil }
    var buffer = [CChar](repeating: 0, count: length)
    let written = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, length)
    guard written > 1, written <= length else { return nil }
    return acquireInstanceLock(in: String(cString: buffer))
}

func acquireInstanceLock(
    in directory: String,
    onContention: () -> Void = { signalExistingInstanceAndExit() }
) -> Int32? {
    let dir = directory.hasSuffix("/") ? directory : "\(directory)/"
    let lockPath = "\(dir)app.nocaps.NoCaps.lock"
    let fd = open(lockPath, O_CREAT | O_RDONLY | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { return nil }
    while flock(fd, LOCK_EX | LOCK_NB) != 0 {
        if errno == EINTR { continue }
        let err = errno
        _ = close(fd)
        if err == EWOULDBLOCK { onContention() }
        return nil
    }
    return fd
}

private func appVersion() -> String {
    let key = "CFBundleShortVersionString" as CFString
    guard let bundle = CFBundleGetMainBundle(),
        let info = CFBundleGetInfoDictionary(bundle),
        let raw = withExtendedLifetime(key, { CFDictionaryGetValue(info, Unmanaged.passUnretained(key).toOpaque()) })
    else { return "?" }
    return Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue() as? String ?? "?"
}

#if !NOCAPS_CHECKS
    // Keep the lock file descriptor open for the process lifetime; the kernel releases the flock on exit.
    _ = acquireInstanceLock()
    let delegate = AppDelegate()
    delegate.installSignalHandlers()
    delegate.beginAccessPreflight()
    let app = NSApplication.shared
    let pid = getpid()
    if let bundleID = CFBundleGetMainBundle().flatMap(CFBundleGetIdentifier) as String?,
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains(where: {
            $0.processIdentifier != pid
        })
    {
        signalExistingInstanceAndExit()
    }
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    app.run()
#else
    try runNoCapsChecks()
#endif
