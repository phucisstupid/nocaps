import ApplicationServices
import CoreGraphics
import Darwin

enum KeyboardAccess {
    enum PermissionModel: Equatable {
        case accessibility
        case deviceControlAndDataAccess
        case systemProtectionOverride
    }

    enum AccessStatus: UInt, Equatable {
        case denied = 0
        case limitedToSelectedApps = 1
        case granted = 2

        var isGranted: Bool {
            self == .granted
        }
    }

    struct PermissionGuidance: Equatable {
        let title: String
        let message: String
        let openButtonTitle: String
    }

    private struct TargetCheckSymbols {
        let targetBundleIdentifierKey: UnsafeRawPointer
        let allApplicationsTarget: UnsafeRawPointer
        let allApplicationsOptions: CFDictionary

        // Resolve the macOS 27.3 public constants dynamically so builds stay compatible with Xcode 27.0 and 27.3.
        static let resolved: TargetCheckSymbols? = {
            let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
            guard
                let keySymbol = dlsym(rtldDefault, "kAXTrustedCheckOptionTargetBundleIdentifier"),
                let allSymbol = dlsym(rtldDefault, "kAXTrustedCheckTargetAllApplications"),
                let key = keySymbol.assumingMemoryBound(to: UnsafeRawPointer?.self).pointee,
                let all = allSymbol.assumingMemoryBound(to: UnsafeRawPointer?.self).pointee
            else { return nil }
            let stringTypeID = CFStringGetTypeID()
            let keyValid = Unmanaged<AnyObject>.fromOpaque(key)._withUnsafeGuaranteedRef {
                CFGetTypeID($0) == stringTypeID
            }
            let allValid = Unmanaged<AnyObject>.fromOpaque(all)._withUnsafeGuaranteedRef {
                CFGetTypeID($0) == stringTypeID
            }
            guard keyValid, allValid else { return nil }
            var keyPtr: UnsafeRawPointer? = key
            var allPtr: UnsafeRawPointer? = all
            var keyCallbacks = kCFTypeDictionaryKeyCallBacks
            var valueCallbacks = kCFTypeDictionaryValueCallBacks
            guard
                let options = CFDictionaryCreate(
                    kCFAllocatorDefault, &keyPtr, &allPtr, 1, &keyCallbacks, &valueCallbacks)
            else { return nil }
            return TargetCheckSymbols(
                targetBundleIdentifierKey: key,
                allApplicationsTarget: all,
                allApplicationsOptions: options
            )
        }()
    }

    static var currentPermissionModel: PermissionModel {
        if #available(macOS 27.3, *) {
            return .systemProtectionOverride
        }
        if #available(macOS 27.0, *) {
            return .deviceControlAndDataAccess
        }
        return .accessibility
    }

    static var supportsAllApplicationsTrustCheck: Bool {
        currentPermissionModel == .systemProtectionOverride && TargetCheckSymbols.resolved != nil
    }

    static func permissionModel(for version: (major: Int, minor: Int)) -> PermissionModel {
        if version.major >= 28 || (version.major == 27 && version.minor >= 3) {
            return .systemProtectionOverride
        }
        if version.major == 27 {
            return .deviceControlAndDataAccess
        }
        return .accessibility
    }

    static func settingsPaneName(for model: PermissionModel = currentPermissionModel) -> String {
        switch model {
        case .accessibility:
            return "Accessibility"
        case .deviceControlAndDataAccess:
            return "Device Control and Data Access"
        case .systemProtectionOverride:
            return "System & App Protection Override"
        }
    }

    static func settingsURLString(for model: PermissionModel = currentPermissionModel) -> String {
        switch model {
        case .accessibility, .deviceControlAndDataAccess:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .systemProtectionOverride:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy"
        }
    }

    static func tapDeniedErrorMessage(for model: PermissionModel = currentPermissionModel) -> String {
        switch model {
        case .accessibility:
            return "Allow NoCaps in Accessibility settings, then try again."
        case .deviceControlAndDataAccess:
            return "Allow NoCaps in Device Control and Data Access settings, then try again."
        case .systemProtectionOverride:
            return "Allow NoCaps for all apps in System & App Protection Override settings, then try again."
        }
    }

    static func guidance(for status: AccessStatus, model: PermissionModel = currentPermissionModel)
        -> PermissionGuidance?
    {
        guard model == .systemProtectionOverride else { return nil }
        switch status {
        case .granted:
            return nil
        case .denied:
            return PermissionGuidance(
                title: "Allow Keyboard Access in System Settings",
                message: """
                    NoCaps needs system-wide keyboard access to remap Caps Lock across all apps. \
                    It runs locally, never logs keystrokes, and makes no network requests.

                    1. Open Privacy & Security → System & App Protection Override.
                    2. Click + and choose NoCaps (under Recently Requested or Applications).
                    3. Choose Bypass System Protections (or Override System Protections) — not Choose Apps — \
                    confirm the prompts, then quit and reopen NoCaps once.
                    """,
                openButtonTitle: "Open Privacy & Security"
            )
        case .limitedToSelectedApps:
            return PermissionGuidance(
                title: "Full Keyboard Access Required",
                message: """
                    NoCaps is currently limited to selected apps. macOS does not deliver Caps Lock events \
                    to NoCaps under per-app access, so Caps Lock remapping is paused.

                    1. Open Privacy & Security → System & App Protection Override.
                    2. Select NoCaps, click − to remove it, then click + to add NoCaps again.
                    3. Choose Bypass System Protections (or Override System Protections) — not Choose Apps — \
                    confirm the prompts, then quit and reopen NoCaps once.
                    """,
                openButtonTitle: "Open Privacy & Security"
            )
        }
    }

    static func evaluateStatus(
        model: PermissionModel,
        postEventAccess: Bool,
        anyAppAccessibilityTrust: Bool,
        allAppsAccessibilityTrust: Bool?
    ) -> AccessStatus {
        if model == .systemProtectionOverride, let allAppsAccessibilityTrust {
            if postEventAccess && allAppsAccessibilityTrust {
                return .granted
            }
            if !allAppsAccessibilityTrust && (anyAppAccessibilityTrust || postEventAccess) {
                return .limitedToSelectedApps
            }
            return .denied
        }
        return postEventAccess ? .granted : .denied
    }

    // Fast (~10 us) check on macOS 27.3+ to detect revocation or downgrade to per-app ("Choose Apps") access.
    static func hasAllApplicationsTrust(model: PermissionModel = currentPermissionModel) -> Bool {
        guard model == .systemProtectionOverride, let symbols = TargetCheckSymbols.resolved else {
            return true
        }
        return AXIsProcessTrustedWithOptions(symbols.allApplicationsOptions)
    }

    static func checkStatus(model: PermissionModel = currentPermissionModel) -> AccessStatus {
        if model == .systemProtectionOverride, let symbols = TargetCheckSymbols.resolved {
            let allApps = AXIsProcessTrustedWithOptions(symbols.allApplicationsOptions)
            if !allApps {
                return evaluateStatus(
                    model: model,
                    postEventAccess: false,
                    anyAppAccessibilityTrust: AXIsProcessTrusted(),
                    allAppsAccessibilityTrust: false
                )
            }
            return evaluateStatus(
                model: model,
                postEventAccess: CGPreflightPostEventAccess(),
                anyAppAccessibilityTrust: true,
                allAppsAccessibilityTrust: true
            )
        }
        return CGPreflightPostEventAccess() ? .granted : .denied
    }

    static func requestAccess(model: PermissionModel = currentPermissionModel) -> AccessStatus {
        let postEvent = CGRequestPostEventAccess()
        guard model == .systemProtectionOverride, let symbols = TargetCheckSymbols.resolved else {
            return postEvent ? .granted : .denied
        }
        let allApps = isTrustedForAllApplications(prompt: true, symbols: symbols)
        if postEvent && allApps {
            return .granted
        }
        let anyApp = allApps ? true : AXIsProcessTrusted()
        return evaluateStatus(
            model: model,
            postEventAccess: postEvent,
            anyAppAccessibilityTrust: anyApp,
            allAppsAccessibilityTrust: allApps
        )
    }

    private static func isTrustedForAllApplications(prompt: Bool, symbols: TargetCheckSymbols) -> Bool {
        if !prompt {
            return AXIsProcessTrustedWithOptions(symbols.allApplicationsOptions)
        }
        guard let options = makeAllApplicationsPromptOptions(symbols: symbols) else {
            return AXIsProcessTrustedWithOptions(symbols.allApplicationsOptions)
        }
        return AXIsProcessTrustedWithOptions(options)
    }

    private static func makeAllApplicationsPromptOptions(symbols: TargetCheckSymbols) -> CFDictionary? {
        var keyCallbacks = kCFTypeDictionaryKeyCallBacks
        var valueCallbacks = kCFTypeDictionaryValueCallBacks
        let promptKey: CFString = kAXTrustedCheckOptionPrompt.takeUnretainedValue()
        let promptValue: CFBoolean = kCFBooleanTrue
        var keys: (UnsafeRawPointer?, UnsafeRawPointer?) = (
            symbols.targetBundleIdentifierKey,
            UnsafeRawPointer(Unmanaged.passUnretained(promptKey).toOpaque())
        )
        var values: (UnsafeRawPointer?, UnsafeRawPointer?) = (
            symbols.allApplicationsTarget,
            UnsafeRawPointer(Unmanaged.passUnretained(promptValue).toOpaque())
        )
        return withUnsafeMutablePointer(to: &keys) { kp in
            withUnsafeMutablePointer(to: &values) { vp in
                kp.withMemoryRebound(to: UnsafeRawPointer?.self, capacity: 2) { kbuf in
                    vp.withMemoryRebound(to: UnsafeRawPointer?.self, capacity: 2) { vbuf in
                        CFDictionaryCreate(kCFAllocatorDefault, kbuf, vbuf, 2, &keyCallbacks, &valueCallbacks)
                    }
                }
            }
        }
    }
}
