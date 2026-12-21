import Foundation
import ApplicationServices
import Darwin

/// Describes the system permission used to read and operate another application's menu.
enum MenuAccessPermission: String {
    case accessibility = "Accessibility"
    case deviceControlAndDataAccess = "Device Control and Data Access"
    case systemAppProtectionOverride = "System & App Protection Override"

    static func forVersion(_ version: OperatingSystemVersion) -> Self {
        if version.majorVersion > 27 || (version.majorVersion == 27 && version.minorVersion >= 3) {
            return .systemAppProtectionOverride
        }
        if version.majorVersion == 27 { return .deviceControlAndDataAccess }
        return .accessibility
    }

    var requiredMessage: String {
        if self == .systemAppProtectionOverride {
            return "Allow OLoveBar to control this app in System Settings → Privacy & Security → \(rawValue)."
        }
        return "Allow OLoveBar in System Settings → Privacy & Security → \(rawValue)."
    }

    static var current: Self { forVersion(ProcessInfo.processInfo.operatingSystemVersion) }

    /// Constructs a silent per-target check when the running OS exposes the public 27.3 option.
    static func targetedOptions(version: OperatingSystemVersion, targetBundleID: String?,
                                optionKey: String?) -> [String: String]? {
        guard forVersion(version) == .systemAppProtectionOverride,
              let targetBundleID, !targetBundleID.isEmpty,
              let optionKey, !optionKey.isEmpty else { return nil }
        return [optionKey: targetBundleID]
    }

    /// Rechecks the current external target without prompting or caching permission results.
    static func isTrusted(targetBundleID: String?) -> Bool {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        if let options = targetedOptions(version: version, targetBundleID: targetBundleID,
                                         optionKey: targetBundleIdentifierKey) {
            return AXIsProcessTrustedWithOptions(options as CFDictionary)
        }
        return AXIsProcessTrusted()
    }

    private static let targetBundleIdentifierKey: String? = {
        guard #available(macOS 27.3, *) else { return nil }
        // Resolve the documented exported CFStringRef so SDKs before 27.3 can still compile.
        return exportedStringConstant(named: "kAXTrustedCheckOptionTargetBundleIdentifier")
    }()

    static func exportedStringConstant(named symbol: String) -> String? {
        guard let handle = dlopen(nil, RTLD_LAZY) else { return nil }
        defer { dlclose(handle) }
        guard let address = dlsym(handle, symbol),
              let constant = address.assumingMemoryBound(to: Unmanaged<CFString>?.self).pointee else { return nil }
        return constant.takeUnretainedValue() as String
    }
}
