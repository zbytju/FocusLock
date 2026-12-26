import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FocusLockCore

enum FocusTheme {
    static let accent = Color(red: 0.22, green: 0.49, blue: 0.96)
    static let emerald = Color(red: 0.14, green: 0.72, blue: 0.49)
    static let amber = Color(red: 0.92, green: 0.62, blue: 0.16)
    static let coral = Color(red: 0.90, green: 0.30, blue: 0.32)
    static let indigo = Color(red: 0.42, green: 0.36, blue: 0.94)

    static let cardBackground = Color(nsColor: .controlBackgroundColor).opacity(0.65)
    static let subtleBorder = Color(nsColor: .separatorColor).opacity(0.45)
    static let windowBackground = Color(nsColor: .windowBackgroundColor)

    static func appIcon(for app: RunningAppInfo) -> NSImage {
        if let url = app.bundleURL {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 32, height: 32)
            return icon
        }
        let fallback = NSWorkspace.shared.icon(for: .applicationBundle)
        fallback.size = NSSize(width: 32, height: 32)
        return fallback
    }
}
