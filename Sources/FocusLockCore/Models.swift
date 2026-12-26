import Foundation
import CoreGraphics

public enum FocusLockMarker {
    /// Magic marker tagged on CGEvents re-posted by FocusLock so the event tap never loops.
    public static let injectedMagic: Int64 = 0x464C_4F43_4B01 // "FLOCK\x01"
}

public struct RunningAppInfo: Identifiable, Equatable, Sendable {
    public var id: pid_t { pid }
    public let pid: pid_t
    public let bundleIdentifier: String
    public let name: String
    public let windowCount: Int
    public let isFrontmost: Bool
    public let bundleURL: URL?

    public init(
        pid: pid_t,
        bundleIdentifier: String,
        name: String,
        windowCount: Int,
        isFrontmost: Bool,
        bundleURL: URL?
    ) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.windowCount = windowCount
        self.isFrontmost = isFrontmost
        self.bundleURL = bundleURL
    }
}

public struct BackgroundWindowInfo: Identifiable, Equatable, Sendable {
    public var id: CGWindowID { windowID }
    public let windowID: CGWindowID
    public let ownerPID: pid_t
    public let ownerName: String
    public let title: String
    public let boundsQuartz: CGRect
    public let layer: Int

    public init(
        windowID: CGWindowID,
        ownerPID: pid_t,
        ownerName: String,
        title: String,
        boundsQuartz: CGRect,
        layer: Int
    ) {
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.title = title
        self.boundsQuartz = boundsQuartz
        self.layer = layer
    }

    public var displayLabel: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == ownerName {
            return ownerName
        }
        return "\(ownerName) — \(trimmed)"
    }
}

public enum VirtualKeyboardTarget: Equatable, Sendable {
    case lockedApp
    case backgroundApp(pid: pid_t, name: String, windowID: CGWindowID?)

    public var displayName: String {
        switch self {
        case .lockedApp:
            return "锁定目标"
        case .backgroundApp(_, let name, _):
            return name
        }
    }

    public var backgroundPID: pid_t? {
        switch self {
        case .lockedApp: return nil
        case .backgroundApp(let pid, _, _): return pid
        }
    }
}

public enum TextDeliveryMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case smart
    case unicodeEvent
    case stealthPaste
    case axDirect

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .smart: return "智能直投（推荐）"
        case .unicodeEvent: return "Unicode 事件直投"
        case .stealthPaste: return "无痕剪贴板粘贴"
        case .axDirect: return "辅助功能直写"
        }
    }

    public var shortLabel: String {
        switch self {
        case .smart: return "智能"
        case .unicodeEvent: return "Unicode"
        case .stealthPaste: return "无痕粘贴"
        case .axDirect: return "AX直写"
        }
    }

    public var detail: String {
        switch self {
        case .smart:
            return "优先用辅助功能直写并校验是否写入成功，否则自动走无痕剪贴板粘贴，兼容浏览器、微信、Electron 与原生应用且全程零切焦。"
        case .unicodeEvent:
            return "直接向后台进程投递 Unicode 键盘事件（零剪贴板触碰），适合终端与部分支持非激活 Unicode 事件的应用。"
        case .stealthPaste:
            return "暂存并自动恢复原剪贴板，通过后台 Cmd+V 注入文本（支持连打防冲突），对几乎所有应用兼容性最高。"
        case .axDirect:
            return "仅通过 macOS 辅助功能向后台聚焦元素写入选区文本，适合原生 AppKit 应用。"
        }
    }
}

public enum PinyinScheme: String, CaseIterable, Codable, Sendable, Identifiable {
    case auto
    case quanpin
    case xiaohe
    case ziranma
    case microsoft
    case sogou
    case smartABC
    case ziguang

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "自动跟随系统（全拼 / 双拼）"
        case .quanpin: return "全拼"
        case .xiaohe: return "小鹤双拼"
        case .ziranma: return "自然码双拼"
        case .microsoft: return "微软双拼"
        case .sogou: return "搜狗双拼"
        case .smartABC: return "智能 ABC 双拼"
        case .ziguang: return "紫光双拼"
        }
    }

    public var shortLabel: String {
        switch self {
        case .auto: return "自动"
        case .quanpin: return "全拼"
        case .xiaohe: return "小鹤"
        case .ziranma: return "自然码"
        case .microsoft: return "微软"
        case .sogou: return "搜狗"
        case .smartABC: return "智能ABC"
        case .ziguang: return "紫光"
        }
    }

    public var isShuangpin: Bool {
        switch self {
        case .auto, .quanpin: return false
        default: return true
        }
    }
}

public struct LockPolicy: Codable, Equatable, Sendable {
    public var blockCmdTab: Bool = true
    public var blockSpotlight: Bool = true
    public var blockDockClicks: Bool = true
    public var blockMenuBarClicks: Bool = true
    public var blockSystemOverlays: Bool = true
    public var blockHideAndMinimizeLockedApp: Bool = true
    public var blockQuitLockedApp: Bool = true
    public var blockSpacesSwitch: Bool = true
    public var watchdogRestoreFocus: Bool = true
    public var keepLockedAppOnTop: Bool = true
    public var enableChineseBridge: Bool = true
    public var autoFollowSystemChineseIME: Bool = true
    public var pinyinScheme: PinyinScheme = .auto
    public var textDeliveryMode: TextDeliveryMode = .smart
    public var tripleRightOptionUnlock: Bool = true
    public var capsuleOpacity: Double = 0.94

    public init() {}
}

public struct LockStatistics: Equatable, Sendable {
    public var lockedSince: Date?
    public var interceptedMouseEvents: Int = 0
    public var forwardedKeyEvents: Int = 0
    public var blockedFocusStealActions: Int = 0
    public var committedChineseSegments: Int = 0
    public var unexpectedFocusLossCount: Int = 0

    public init(lockedSince: Date? = nil) {
        self.lockedSince = lockedSince
    }
}

public enum AuditLevel: String, Sendable {
    case info
    case shield
    case warning
    case error
}

public struct AuditEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let level: AuditLevel
    public let message: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), level: AuditLevel, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.message = message
    }
}

public struct PinyinCandidate: Identifiable, Equatable, Sendable {
    public let id: String
    public let text: String
    public let matchedLength: Int
    public let score: Int

    public init(text: String, matchedLength: Int, score: Int) {
        self.id = "\(text)_\(matchedLength)"
        self.text = text
        self.matchedLength = matchedLength
        self.score = score
    }
}

public struct PinyinBridgeState: Equatable, Sendable {
    public var isEnabled: Bool = false
    public var rawInput: String = ""
    public var segmentedDisplay: String = ""
    public var candidates: [PinyinCandidate] = []
    public var selectedIndex: Int = 0
    public var pageIndex: Int = 0
    public let pageSize: Int = 5

    public init() {}

    public var isComposing: Bool {
        !rawInput.isEmpty
    }

    public var currentPageCandidates: [PinyinCandidate] {
        let start = pageIndex * pageSize
        guard start < candidates.count else { return [] }
        let end = min(start + pageSize, candidates.count)
        return Array(candidates[start..<end])
    }

    public var totalPages: Int {
        guard !candidates.isEmpty else { return 0 }
        return (candidates.count + pageSize - 1) / pageSize
    }
}

public enum HUDAction: Equatable, Sendable {
    case toggleKeyboardToLocked
    case toggleDrawer
    case toggleChineseBridge
    case cycleDeliveryMode
    case unlock
    case raiseBackgroundWindow(windowID: CGWindowID, pid: pid_t, ownerName: String)
    case selectPinyinCandidate(indexInPage: Int)
    case prevPinyinPage
    case nextPinyinPage
}

public struct HUDHitZone: Equatable, Sendable {
    public let rectQuartz: CGRect
    public let action: HUDAction

    public init(rectQuartz: CGRect, action: HUDAction) {
        self.rectQuartz = rectQuartz
        self.action = action
    }
}

public struct HUDGeometrySnapshot: Equatable, Sendable {
    public var capsuleFrameQuartz: CGRect = .zero
    public var dragHandleQuartz: CGRect = .zero
    public var drawerFrameQuartz: CGRect = .zero
    public var pinyinBarFrameQuartz: CGRect = .zero
    public var hitZones: [HUDHitZone] = []

    public init(
        capsuleFrameQuartz: CGRect = .zero,
        dragHandleQuartz: CGRect = .zero,
        drawerFrameQuartz: CGRect = .zero,
        pinyinBarFrameQuartz: CGRect = .zero,
        hitZones: [HUDHitZone] = []
    ) {
        self.capsuleFrameQuartz = capsuleFrameQuartz
        self.dragHandleQuartz = dragHandleQuartz
        self.drawerFrameQuartz = drawerFrameQuartz
        self.pinyinBarFrameQuartz = pinyinBarFrameQuartz
        self.hitZones = hitZones
    }

    public func contains(_ pointQuartz: CGPoint) -> Bool {
        if !capsuleFrameQuartz.isEmpty && capsuleFrameQuartz.contains(pointQuartz) { return true }
        if !drawerFrameQuartz.isEmpty && drawerFrameQuartz.contains(pointQuartz) { return true }
        if !pinyinBarFrameQuartz.isEmpty && pinyinBarFrameQuartz.contains(pointQuartz) { return true }
        return false
    }

    public func hitAction(at pointQuartz: CGPoint) -> HUDAction? {
        for zone in hitZones {
            if zone.rectQuartz.contains(pointQuartz) {
                return zone.action
            }
        }
        return nil
    }
}

public struct LockStateSnapshot: Equatable, Sendable {
    public var isLocked: Bool = false
    public var lockedApp: RunningAppInfo? = nil
    public var virtualKeyboardTarget: VirtualKeyboardTarget = .lockedApp
    public var pinyinState: PinyinBridgeState = PinyinBridgeState()
    public var activePinyinScheme: PinyinScheme = .quanpin
    public var lastBackgroundClickQuartz: CGPoint? = nil
    public var statistics: LockStatistics = LockStatistics()
    public var lastGuardNotice: String? = nil

    public init(
        isLocked: Bool = false,
        lockedApp: RunningAppInfo? = nil,
        virtualKeyboardTarget: VirtualKeyboardTarget = .lockedApp,
        pinyinState: PinyinBridgeState = PinyinBridgeState(),
        activePinyinScheme: PinyinScheme = .quanpin,
        lastBackgroundClickQuartz: CGPoint? = nil,
        statistics: LockStatistics = LockStatistics(),
        lastGuardNotice: String? = nil
    ) {
        self.isLocked = isLocked
        self.lockedApp = lockedApp
        self.virtualKeyboardTarget = virtualKeyboardTarget
        self.pinyinState = pinyinState
        self.activePinyinScheme = activePinyinScheme
        self.lastBackgroundClickQuartz = lastBackgroundClickQuartz
        self.statistics = statistics
        self.lastGuardNotice = lastGuardNotice
    }
}
