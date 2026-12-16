import Foundation

func checkKeyboardAccess() {
    for legacy in [(13, 0), (15, 8), (26, 7)] {
        assert(KeyboardAccess.permissionModel(for: legacy) == .accessibility)
    }
    for deviceControl in [(27, 0), (27, 1), (27, 2)] {
        assert(KeyboardAccess.permissionModel(for: deviceControl) == .deviceControlAndDataAccess)
    }
    for override in [(27, 3), (27, 4), (28, 0)] {
        assert(KeyboardAccess.permissionModel(for: override) == .systemProtectionOverride)
    }

    assert(KeyboardAccess.settingsPaneName(for: .accessibility) == "Accessibility")
    assert(KeyboardAccess.settingsPaneName(for: .deviceControlAndDataAccess) == "Device Control and Data Access")
    assert(KeyboardAccess.settingsPaneName(for: .systemProtectionOverride) == "System & App Protection Override")

    assert(
        KeyboardAccess.settingsURLString(for: .accessibility)
            == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    assert(
        KeyboardAccess.settingsURLString(for: .deviceControlAndDataAccess)
            == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    assert(
        KeyboardAccess.settingsURLString(for: .systemProtectionOverride)
            == "x-apple.systempreferences:com.apple.preference.security?Privacy")

    assert(KeyboardAccess.tapDeniedErrorMessage(for: .accessibility).contains("Accessibility"))
    assert(
        KeyboardAccess.tapDeniedErrorMessage(for: .deviceControlAndDataAccess)
            .contains("Device Control and Data Access"))
    assert(
        KeyboardAccess.tapDeniedErrorMessage(for: .systemProtectionOverride)
            .contains("System & App Protection Override"))

    // macOS 27.3+ requires both post-event access and all-applications trust; per-app grants must never activate.
    let overrideMatrix: [(Bool, Bool, Bool, KeyboardAccess.AccessStatus)] = [
        (true, true, true, .granted),
        (true, false, true, .granted),
        (true, true, false, .limitedToSelectedApps),
        (true, false, false, .limitedToSelectedApps),
        (false, true, false, .limitedToSelectedApps),
        (false, true, true, .denied),
        (false, false, true, .denied),
        (false, false, false, .denied),
    ]
    for (postEvent, anyApp, allApps, expected) in overrideMatrix {
        let actual = KeyboardAccess.evaluateStatus(
            model: .systemProtectionOverride,
            postEventAccess: postEvent,
            anyAppAccessibilityTrust: anyApp,
            allAppsAccessibilityTrust: allApps
        )
        assert(actual == expected && actual.isGranted == (expected == .granted))
    }

    // Fallback without 27.3 target-bundle symbols and pre-27.3 models follow post-event access.
    for model in [
        KeyboardAccess.PermissionModel.accessibility, .deviceControlAndDataAccess, .systemProtectionOverride,
    ] {
        for postEvent in [false, true] {
            for anyApp in [false, true] {
                let allApps: Bool? = model == .systemProtectionOverride ? nil : anyApp
                let actual = KeyboardAccess.evaluateStatus(
                    model: model,
                    postEventAccess: postEvent,
                    anyAppAccessibilityTrust: anyApp,
                    allAppsAccessibilityTrust: allApps
                )
                assert(actual == (postEvent ? .granted : .denied))
            }
        }
    }

    for model in [KeyboardAccess.PermissionModel.accessibility, .deviceControlAndDataAccess] {
        for status in [KeyboardAccess.AccessStatus.denied, .limitedToSelectedApps, .granted] {
            assert(KeyboardAccess.guidance(for: status, model: model) == nil)
        }
    }
    assert(KeyboardAccess.guidance(for: .granted, model: .systemProtectionOverride) == nil)

    let deniedGuidance = KeyboardAccess.guidance(for: .denied, model: .systemProtectionOverride)!
    assert(deniedGuidance.message.contains("System & App Protection Override"))
    assert(deniedGuidance.message.contains("Bypass System Protections"))
    assert(deniedGuidance.message.contains("Choose Apps"))
    assert(deniedGuidance.message.contains("+"))

    let limitedGuidance = KeyboardAccess.guidance(for: .limitedToSelectedApps, model: .systemProtectionOverride)!
    assert(limitedGuidance.message.contains("System & App Protection Override"))
    assert(limitedGuidance.message.contains("Bypass System Protections"))
    assert(limitedGuidance.message.contains("−"))
    assert(limitedGuidance.message.contains("+"))

    if #available(macOS 27.3, *) {
        assert(KeyboardAccess.currentPermissionModel == .systemProtectionOverride)
        assert(KeyboardAccess.supportsAllApplicationsTrustCheck)
        _ = KeyboardAccess.hasAllApplicationsTrust()
        _ = KeyboardAccess.checkStatus()
    }
    print("Keyboard access: OS permission models, scoped-grant rejection, guidance, and 27.3 symbol resolution passed")
}
