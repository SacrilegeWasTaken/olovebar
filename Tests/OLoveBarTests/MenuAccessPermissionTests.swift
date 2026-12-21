import Foundation
@preconcurrency import ApplicationServices
import Testing
@testable import OLoveBar

private func version(_ major: Int, _ minor: Int = 0, _ patch: Int = 0) -> OperatingSystemVersion {
    OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
}

@Test func applicationMenuPermissionLabelsFollowOSVersion() {
    #expect(MenuAccessPermission.forVersion(version(26, 6)).rawValue == "Accessibility")
    #expect(MenuAccessPermission.forVersion(version(27, 0, 1)).rawValue == "Device Control and Data Access")
    #expect(MenuAccessPermission.forVersion(version(27, 2, 9)).rawValue == "Device Control and Data Access")
    #expect(MenuAccessPermission.forVersion(version(27, 3)).rawValue == "System & App Protection Override")
    #expect(MenuAccessPermission.forVersion(version(28)).rawValue == "System & App Protection Override")
    #expect(MenuAccessPermission.forVersion(version(27, 3)).requiredMessage.contains("to control this app"))
    #expect(MenuAccessPermission.forVersion(version(27, 0, 1)).requiredMessage.contains("System Settings → Privacy & Security → Device Control and Data Access"))
}

@Test func targetedMenuPermissionOptionsAreSilentAndVersionGated() {
    let key = "test-target-key"
    #expect(MenuAccessPermission.targetedOptions(version: version(27, 3), targetBundleID: "com.example.target",
                                                 optionKey: key) == [key: "com.example.target"])
    #expect(MenuAccessPermission.targetedOptions(version: version(27, 2), targetBundleID: "com.example.target",
                                                 optionKey: key) == nil)
    #expect(MenuAccessPermission.targetedOptions(version: version(27, 3), targetBundleID: "", optionKey: key) == nil)
    #expect(MenuAccessPermission.targetedOptions(version: version(27, 3), targetBundleID: nil, optionKey: key) == nil)
    #expect(MenuAccessPermission.targetedOptions(version: version(27, 3), targetBundleID: "com.example.target",
                                                 optionKey: nil) == nil)
}

@Test @MainActor func publicAXConstantCanBeResolvedWithoutInvokingPermissionCheck() {
    let expected = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    #expect(MenuAccessPermission.exportedStringConstant(named: "kAXTrustedCheckOptionPrompt") == expected)
    #expect(MenuAccessPermission.exportedStringConstant(named: "OLoveBarNonexistentAXSymbol") == nil)
}
