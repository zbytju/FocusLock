import Foundation
import AppKit
import ApplicationServices

public enum HitTestResult: Equatable, Sendable {
    case dock
    case systemOverlay(ownerName: String)
    case window(BackgroundWindowInfo)
    case desktop
}

// Optional private symbol lookup for exact CGWindowID <-> AXUIElement window matching.
private typealias AXUIElementGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

private let resolvedAXUIElementGetWindow: AXUIElementGetWindowFn? = {
    guard let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY),
          let sym = dlsym(handle, "_AXUIElementGetWindow") else {
        return nil
    }
    return unsafeBitCast(sym, to: AXUIElementGetWindowFn.self)
}()

public enum WindowCatalog {
    private static let systemOverlayOwners: Set<String> = [
        "NotificationCenter",
        "ControlCenter",
        "Spotlight",
        "WindowManager",
        "SystemUIServer",
        "TextInputMenuAgent",
        "TextInputSwitcher"
    ]

    /// Lists all running regular user applications (excluding FocusLock itself).
    public static func runningApps(excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier) -> [RunningAppInfo] {
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let windows = onScreenAppWindows(excludingPID: excludingPID)
        var countByPID: [pid_t: Int] = [:]
        for w in windows {
            countByPID[w.ownerPID, default: 0] += 1
        }

        let apps = NSWorkspace.shared.runningApplications
            .filter { app in
                app.activationPolicy == .regular
                    && !app.isTerminated
                    && app.processIdentifier != excludingPID
            }
            .map { app in
                RunningAppInfo(
                    pid: app.processIdentifier,
                    bundleIdentifier: app.bundleIdentifier ?? "pid.\(app.processIdentifier)",
                    name: app.localizedName ?? "未命名应用",
                    windowCount: countByPID[app.processIdentifier, default: 0],
                    isFrontmost: app.processIdentifier == frontPID,
                    bundleURL: app.bundleURL
                )
            }
            .sorted { lhs, rhs in
                if lhs.isFrontmost != rhs.isFrontmost { return lhs.isFrontmost }
                if (lhs.windowCount > 0) != (rhs.windowCount > 0) { return lhs.windowCount > 0 }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        return apps
    }

    /// Returns visible normal-layer application windows in front-to-back z-order.
    public static func onScreenAppWindows(
        excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        excludingAdditionalPID: pid_t? = nil
    ) -> [BackgroundWindowInfo] {
        guard let rawList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        var results: [BackgroundWindowInfo] = []
        for entry in rawList {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let pidNum = entry[kCGWindowOwnerPID as String] as? Int32,
                  let windowNum = entry[kCGWindowNumber as String] as? UInt32,
                  let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }
            if pidNum == excludingPID { continue }
            if let extra = excludingAdditionalPID, pidNum == extra { continue }

            let alpha = (entry[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0.01, bounds.width >= 30, bounds.height >= 30 else { continue }

            let ownerName = (entry[kCGWindowOwnerName as String] as? String) ?? "App(\(pidNum))"
            if ownerName == "Window Server" || ownerName == "Dock" || systemOverlayOwners.contains(ownerName) {
                continue
            }
            let title = (entry[kCGWindowName as String] as? String) ?? ""

            results.append(BackgroundWindowInfo(
                windowID: windowNum,
                ownerPID: pidNum,
                ownerName: ownerName,
                title: title,
                boundsQuartz: bounds,
                layer: layer
            ))
        }
        return results
    }

    /// Front-to-back hit test at a Quartz global point.
    public static func hitTest(
        quartzPoint: CGPoint,
        excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> HitTestResult {
        guard let rawList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return .desktop
        }

        for entry in rawList {
            guard let pidNum = entry[kCGWindowOwnerPID as String] as? Int32,
                  let windowNum = entry[kCGWindowNumber as String] as? UInt32,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }
            if pidNum == excludingPID { continue }

            let alpha = (entry[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0.01, bounds.width >= 8, bounds.height >= 8 else { continue }
            guard bounds.contains(quartzPoint) else { continue }

            let ownerName = (entry[kCGWindowOwnerName as String] as? String) ?? ""

            if ownerName == "Dock" {
                // Layer 20 is the actual Dock bar / tiles; ignore fullscreen desktop wallpaper layers.
                if layer >= 15 {
                    return .dock
                }
                continue
            }

            if systemOverlayOwners.contains(ownerName) && layer > 0 {
                return .systemOverlay(ownerName: ownerName)
            }

            if layer == 0 && ownerName != "Window Server" && ownerName != "Finder" || (layer == 0 && ownerName == "Finder" && bounds.width < 10000) {
                // Skip Finder's full-screen desktop window if it ever appears at layer 0 with empty title covering full display
                let title = (entry[kCGWindowName as String] as? String) ?? ""
                if ownerName == "Finder" && title.isEmpty && bounds.minX <= 0 && bounds.minY <= 0 {
                    // Check if it matches an entire screen bounds -> desktop icon surface
                    let isDesktopSurface = NSScreen.screens.contains { screen in
                        abs(bounds.width - screen.frame.width) < 2 && abs(bounds.height - screen.frame.height) < 2
                    }
                    if isDesktopSurface { continue }
                }
                return .window(BackgroundWindowInfo(
                    windowID: windowNum,
                    ownerPID: pidNum,
                    ownerName: ownerName,
                    title: title,
                    boundsQuartz: bounds,
                    layer: layer
                ))
            }
        }

        return .desktop
    }

    /// Raises a background window above other background windows and immediately re-raises
    /// the locked app's window on top — strictly via AXRaise with ZERO NSRunningApplication.activate calls.
    @discardableResult
    public static func raiseBackgroundWindowBeneathLocked(
        windowID: CGWindowID,
        backgroundPID: pid_t,
        lockedPID: pid_t
    ) -> Bool {
        let raisedBG = raiseAXWindow(pid: backgroundPID, preferredWindowID: windowID)
        _ = raiseAXWindow(pid: lockedPID, preferredWindowID: nil)
        return raisedBG
    }

    /// Keeps the locked app's main window visually on top using AXRaise (zero activation switch).
    @discardableResult
    public static func raiseLockedAppWindow(lockedPID: pid_t) -> Bool {
        raiseAXWindow(pid: lockedPID, preferredWindowID: nil)
    }

    private static func raiseAXWindow(pid: pid_t, preferredWindowID: CGWindowID?) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value)
        guard err == .success, let axWindows = value as? [AXUIElement], !axWindows.isEmpty else {
            return false
        }

        var chosen: AXUIElement?
        if let targetID = preferredWindowID, let getWindowID = resolvedAXUIElementGetWindow {
            for win in axWindows {
                var wid: CGWindowID = 0
                if getWindowID(win, &wid) == .success && wid == targetID {
                    chosen = win
                    break
                }
            }
        }

        let finalWin = chosen ?? axWindows[0]
        return AXUIElementPerformAction(finalWin, kAXRaiseAction as CFString) == .success
    }

    /// Captures current display metrics in AppKit coordinates plus primary screen height.
    public static func currentScreenMetrics() -> (screens: [ScreenMetrics], primaryHeight: CGFloat) {
        let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
        let metrics = NSScreen.screens.map {
            ScreenMetrics(frameAppKit: $0.frame, visibleFrameAppKit: $0.visibleFrame)
        }
        return (metrics, primaryHeight > 0 ? primaryHeight : (metrics.first?.frameAppKit.height ?? 900))
    }
}
