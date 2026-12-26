import Foundation
import AppKit
import ApplicationServices

public struct PermissionStatus: Equatable, Sendable {
    public let accessibilityGranted: Bool
    public let inputMonitoringGranted: Bool

    public init(accessibilityGranted: Bool, inputMonitoringGranted: Bool) {
        self.accessibilityGranted = accessibilityGranted
        self.inputMonitoringGranted = inputMonitoringGranted
    }

    public var allReady: Bool {
        accessibilityGranted && inputMonitoringGranted
    }
}

public enum PermissionChecker {
    public static func check() -> PermissionStatus {
        let ax = AXIsProcessTrusted()
        let listen = CGPreflightListenEventAccess()
        return PermissionStatus(accessibilityGranted: ax, inputMonitoringGranted: listen)
    }

    public static func requestAccessibilityPrompt() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    public static func requestInputMonitoringPrompt() {
        _ = CGRequestListenEventAccess()
    }

    @MainActor
    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @MainActor
    public static func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }
}
