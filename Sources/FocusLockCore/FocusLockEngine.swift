import Foundation
import AppKit
import Carbon.HIToolbox

public enum ShortcutDecision: Equatable, Sendable {
    case emergencyUnlock
    case cycleBackgroundWindow
    case toggleChineseBridge
    case blockFocusSteal(reason: String)
    case passOrRoute
}

/// Pure, testable classifier for keyboard shortcuts during FocusLock.
public enum ShortcutClassifier {
    public static func classify(
        keyCode: UInt16,
        flags: CGEventFlags,
        target: VirtualKeyboardTarget,
        policy: LockPolicy
    ) -> ShortcutDecision {
        let cmd = flags.contains(.maskCommand)
        let opt = flags.contains(.maskAlternate)
        let ctrl = flags.contains(.maskControl)
        let shift = flags.contains(.maskShift)

        // 1. Emergency Unlock: Control + Option + Command + L (keyCode 37)
        if ctrl && opt && cmd && keyCode == UInt16(kVK_ANSI_L) {
            return .emergencyUnlock
        }

        // 2. Cycle Background Window beneath locked app: Control + Option + Tab (keyCode 48)
        if ctrl && opt && !cmd && keyCode == UInt16(kVK_Tab) {
            return .cycleBackgroundWindow
        }

        // 3. Toggle Chinese Input Bridge: Control + Option + Space (keyCode 49)
        if ctrl && opt && !cmd && keyCode == UInt16(kVK_Space) {
            return .toggleChineseBridge
        }

        // 4. Proactive Focus-Stealing Shortcut Blockers
        if policy.blockCmdTab && cmd && !ctrl && !opt && keyCode == UInt16(kVK_Tab) {
            return .blockFocusSteal(reason: "已拦截 Cmd+Tab 应用切换")
        }

        if policy.blockSpotlight && cmd && !ctrl && !opt && !shift && keyCode == UInt16(kVK_Space) {
            return .blockFocusSteal(reason: "已拦截 Cmd+Space 聚焦搜索")
        }

        if policy.blockSpacesSwitch && ctrl && !cmd && !opt {
            if keyCode == UInt16(kVK_UpArrow) || keyCode == UInt16(kVK_DownArrow)
                || keyCode == UInt16(kVK_LeftArrow) || keyCode == UInt16(kVK_RightArrow) {
                return .blockFocusSteal(reason: "已拦截调度中心/桌面空间切换")
            }
        }

        // 5. Protect locked app from being hidden, minimized, or accidentally quit
        if case .lockedApp = target {
            if policy.blockHideAndMinimizeLockedApp && cmd && !ctrl && !opt && !shift {
                if keyCode == UInt16(kVK_ANSI_H) {
                    return .blockFocusSteal(reason: "已拦截 Cmd+H 隐藏锁定应用")
                }
                if keyCode == UInt16(kVK_ANSI_M) {
                    return .blockFocusSteal(reason: "已拦截 Cmd+M 最小化锁定应用")
                }
            }
            if policy.blockQuitLockedApp && cmd && !ctrl && !opt && !shift && keyCode == UInt16(kVK_ANSI_Q) {
                return .blockFocusSteal(reason: "已拦截 Cmd+Q 退出锁定应用")
            }
        }

        return .passOrRoute
    }

    /// Maps macOS US ANSI virtual key codes for a-z, 0-9, and common punctuation.
    public static func asciiCharacter(for keyCode: UInt16, shift: Bool) -> Character? {
        let unshifted: [UInt16: Character] = [
            UInt16(kVK_ANSI_A): "a", UInt16(kVK_ANSI_B): "b", UInt16(kVK_ANSI_C): "c",
            UInt16(kVK_ANSI_D): "d", UInt16(kVK_ANSI_E): "e", UInt16(kVK_ANSI_F): "f",
            UInt16(kVK_ANSI_G): "g", UInt16(kVK_ANSI_H): "h", UInt16(kVK_ANSI_I): "i",
            UInt16(kVK_ANSI_J): "j", UInt16(kVK_ANSI_K): "k", UInt16(kVK_ANSI_L): "l",
            UInt16(kVK_ANSI_M): "m", UInt16(kVK_ANSI_N): "n", UInt16(kVK_ANSI_O): "o",
            UInt16(kVK_ANSI_P): "p", UInt16(kVK_ANSI_Q): "q", UInt16(kVK_ANSI_R): "r",
            UInt16(kVK_ANSI_S): "s", UInt16(kVK_ANSI_T): "t", UInt16(kVK_ANSI_U): "u",
            UInt16(kVK_ANSI_V): "v", UInt16(kVK_ANSI_W): "w", UInt16(kVK_ANSI_X): "x",
            UInt16(kVK_ANSI_Y): "y", UInt16(kVK_ANSI_Z): "z",
            UInt16(kVK_ANSI_0): "0", UInt16(kVK_ANSI_1): "1", UInt16(kVK_ANSI_2): "2",
            UInt16(kVK_ANSI_3): "3", UInt16(kVK_ANSI_4): "4", UInt16(kVK_ANSI_5): "5",
            UInt16(kVK_ANSI_6): "6", UInt16(kVK_ANSI_7): "7", UInt16(kVK_ANSI_8): "8",
            UInt16(kVK_ANSI_9): "9",
            UInt16(kVK_ANSI_Comma): ",", UInt16(kVK_ANSI_Period): ".",
            UInt16(kVK_ANSI_Slash): "/", UInt16(kVK_ANSI_Semicolon): ";",
            UInt16(kVK_ANSI_Backslash): "\\", UInt16(kVK_ANSI_Minus): "-",
            UInt16(kVK_ANSI_Equal): "=", UInt16(kVK_ANSI_LeftBracket): "[",
            UInt16(kVK_ANSI_RightBracket): "]"
        ]
        let shifted: [UInt16: Character] = [
            UInt16(kVK_ANSI_1): "!", UInt16(kVK_ANSI_9): "(", UInt16(kVK_ANSI_0): ")",
            UInt16(kVK_ANSI_Comma): "<", UInt16(kVK_ANSI_Period): ">",
            UInt16(kVK_ANSI_Slash): "?", UInt16(kVK_ANSI_Semicolon): ":"
        ]
        if shift, let s = shifted[keyCode] {
            return s
        }
        return unshifted[keyCode]
    }
}

/// Core event-tap engine implementing strict zero-focus-switch locking,
/// background PID mouse/keyboard forwarding, HUD hit-testing, and Chinese Pinyin bridging.
public final class FocusLockEngine: @unchecked Sendable {
    public var onStateChanged: ((LockStateSnapshot) -> Void)?
    public var onAuditEntry: ((AuditEntry) -> Void)?
    public var onHUDAction: ((HUDAction) -> Void)?
    public var onHUDDragDelta: ((CGFloat, CGFloat) -> Void)?
    public var onUnlocked: ((String) -> Void)?

    public let pinyinEngine: PinyinEngine

    private let stateLock = NSLock()
    private var isLocked: Bool = false
    private var lockedApp: RunningAppInfo? = nil
    private var policy: LockPolicy = LockPolicy()
    private var virtualTarget: VirtualKeyboardTarget = .lockedApp
    private var stats: LockStatistics = LockStatistics()
    private var pinyinState: PinyinBridgeState = PinyinBridgeState()
    private var systemInputSource: SystemInputSourceInfo = SystemInputSourceInfo(
        sourceID: "", languages: [], isChineseIME: false, isShuangpin: false, detectedShuangpinScheme: .xiaohe
    )
    private var lastBackgroundClickQuartz: CGPoint? = nil
    private var hudGeometry: HUDGeometrySnapshot = HUDGeometrySnapshot()
    private var lastGuardNotice: String? = nil

    // Cached screen metrics updated on MainActor so CGEventTap never touches AppKit directly
    private var cachedScreens: [ScreenMetrics] = []
    private var cachedPrimaryHeight: CGFloat = 900

    // Active drag tracking inside CGEventTap
    private var activeMouseForwardPID: pid_t? = nil
    private var isDraggingHUD: Bool = false
    private var lastHUDDragQuartz: CGPoint = .zero
    private var swallowedKeyDownCodes: Set<UInt16> = []

    // Triple Right-Option emergency unlock tracker & single-tap Shift toggle tracker
    private var rightOptionTapTimes: [CFAbsoluteTime] = []
    private var rightOptionWasDown: Bool = false
    private var shiftDownTimestamp: CFAbsoluteTime? = nil
    private var shiftDirtiedByKey: Bool = false

    // Background window cycle index
    private var bgCycleIndex: Int = 0

    // Dedicated thread + CFRunLoop for CGEventTap (prevents UI stalls from timing out tap)
    private var tapThread: Thread?
    private var tapRunLoop: CFRunLoop?
    private var eventTap: CFMachPort?
    private var tapRunLoopSource: CFRunLoopSource?
    private let myPID: pid_t = ProcessInfo.processInfo.processIdentifier

    // Workspace & Input Source observers (registered on MainActor)
    private var activateObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private let inputSourceDetector = InputSourceDetector()

    public init(pinyinEngine: PinyinEngine = PinyinEngine()) {
        self.pinyinEngine = pinyinEngine
        refreshScreenMetricsSync()
    }

    deinit {
        stopEventTap()
        removeWorkspaceObservers()
    }

    public func updatePolicy(_ newPolicy: LockPolicy) {
        stateLock.lock()
        policy = newPolicy
        if !newPolicy.enableChineseBridge {
            pinyinState.isEnabled = false
            clearPinyinCompositionLocked()
        }
        let snap = buildSnapshotLocked()
        stateLock.unlock()
        emitState(snap)
    }

    public func updateHUDGeometry(_ geometry: HUDGeometrySnapshot) {
        stateLock.lock()
        hudGeometry = geometry
        stateLock.unlock()
    }

    public func refreshScreenMetricsSync() {
        let update = {
            let (screens, primaryH) = WindowCatalog.currentScreenMetrics()
            self.stateLock.lock()
            self.cachedScreens = screens
            self.cachedPrimaryHeight = primaryH
            self.stateLock.unlock()
        }
        if Thread.isMainThread {
            update()
        } else {
            DispatchQueue.main.async(execute: update)
        }
    }

    public func currentSnapshot() -> LockStateSnapshot {
        stateLock.lock()
        let snap = buildSnapshotLocked()
        stateLock.unlock()
        return snap
    }

    /// Engages FocusLock on the chosen target application.
    /// Activates the target app ONCE before enabling the lock barrier so that
    /// ZERO focus switches occur while locked.
    @MainActor
    public func engageLock(targetApp: RunningAppInfo, policy: LockPolicy, completion: @escaping (Result<Void, Error>) -> Void) {
        let perms = PermissionChecker.check()
        guard perms.accessibilityGranted else {
            completion(.failure(NSError(
                domain: "FocusLock",
                code: 1001,
                userInfo: [NSLocalizedDescriptionKey: "缺少“辅助功能”权限，请先在系统设置中授权 FocusLock。"]
            )))
            return
        }

        guard let running = NSRunningApplication(processIdentifier: targetApp.pid), !running.isTerminated else {
            completion(.failure(NSError(
                domain: "FocusLock",
                code: 1002,
                userInfo: [NSLocalizedDescriptionKey: "目标应用「\(targetApp.name)」未运行或已退出。"]
            )))
            return
        }

        refreshScreenMetricsSync()

        // Step 1: Bring Target App to front BEFORE engaging the lock barrier.
        if running.isHidden {
            running.unhide()
        }
        running.activate(options: [.activateIgnoringOtherApps])
        _ = WindowCatalog.raiseLockedAppWindow(lockedPID: targetApp.pid)

        // Wait briefly for WindowServer to settle Target App as frontmostApplication
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            guard let self else { return }

            let detectedSource = InputSourceDetector.current()

            self.stateLock.lock()
            self.policy = policy
            self.lockedApp = targetApp
            self.virtualTarget = .lockedApp
            self.stats = LockStatistics(lockedSince: Date())
            self.systemInputSource = detectedSource
            self.pinyinState = PinyinBridgeState()
            if policy.enableChineseBridge && policy.autoFollowSystemChineseIME && detectedSource.isChineseIME {
                self.pinyinState.isEnabled = true
            }
            self.lastBackgroundClickQuartz = nil
            self.lastGuardNotice = nil
            self.activeMouseForwardPID = nil
            self.isDraggingHUD = false
            self.swallowedKeyDownCodes.removeAll()
            self.rightOptionTapTimes.removeAll()
            self.shiftDownTimestamp = nil
            self.shiftDirtiedByKey = false
            self.isLocked = true
            let activeScheme = self.resolvedPinyinSchemeLocked()
            let autoBridgeOn = self.pinyinState.isEnabled
            let snap = self.buildSnapshotLocked()
            self.stateLock.unlock()

            let started = self.startEventTap()
            if !started {
                self.stateLock.lock()
                self.isLocked = false
                self.lockedApp = nil
                let failSnap = self.buildSnapshotLocked()
                self.stateLock.unlock()
                self.emitState(failSnap)
                completion(.failure(NSError(
                    domain: "FocusLock",
                    code: 1003,
                    userInfo: [NSLocalizedDescriptionKey: "无法创建全局事件拦截器（CGEventTap），请确认已授予“辅助功能”与“输入监控”权限后重启 FocusLock。"]
                )))
                return
            }

            self.installWorkspaceObservers()
            self.inputSourceDetector.startMonitoring { [weak self] info in
                self?.handleSystemInputSourceChanged(info)
            }
            self.emitState(snap)
            let imeNote = autoBridgeOn
                ? "；已自动跟随系统中文输入法（\(activeScheme.shortLabel)）接管后台中文输入"
                : ""
            self.emitAudit(.info, "已锁定焦点至「\(targetApp.name)」(PID \(targetApp.pid))，零切焦屏障已生效\(imeNote)")
            completion(.success(()))
        }
    }

    private func handleSystemInputSourceChanged(_ info: SystemInputSourceInfo) {
        stateLock.lock()
        systemInputSource = info
        guard isLocked, policy.enableChineseBridge, policy.autoFollowSystemChineseIME else {
            let snap = buildSnapshotLocked()
            stateLock.unlock()
            emitState(snap)
            return
        }
        let changed = (pinyinState.isEnabled != info.isChineseIME)
        pinyinState.isEnabled = info.isChineseIME
        if !pinyinState.isEnabled {
            clearPinyinCompositionLocked()
        }
        let activeScheme = resolvedPinyinSchemeLocked()
        let snap = buildSnapshotLocked()
        stateLock.unlock()

        emitState(snap)
        if changed {
            emitAudit(.info, info.isChineseIME
                ? "检测到系统切换为中文输入法，已自动开启零切焦拼音桥（\(activeScheme.shortLabel)）"
                : "检测到系统切换为英文输入法，后台输入已切回英文直传")
        }
    }

    /// Disengages FocusLock cleanly.
    public func disengageLock(reason: String = "手动解锁") {
        stateLock.lock()
        guard isLocked else {
            stateLock.unlock()
            return
        }
        let appName = lockedApp?.name ?? "目标应用"
        let lossCount = stats.unexpectedFocusLossCount
        isLocked = false
        lockedApp = nil
        virtualTarget = .lockedApp
        activeMouseForwardPID = nil
        isDraggingHUD = false
        swallowedKeyDownCodes.removeAll()
        clearPinyinCompositionLocked()
        pinyinState.isEnabled = false
        lastGuardNotice = nil
        let snap = buildSnapshotLocked()
        stateLock.unlock()

        stopEventTap()
        removeWorkspaceObservers()
        inputSourceDetector.stopMonitoring()
        emitState(snap)
        emitAudit(.info, "已解除「\(appName)」焦点锁定（\(reason)，期间意外失焦次数：\(lossCount)）")
        DispatchQueue.main.async { [weak self] in
            self?.onUnlocked?(reason)
        }
    }

    /// Switches virtual keyboard focus back to locked app without any system focus switch.
    public func setVirtualKeyboardToLockedApp() {
        stateLock.lock()
        guard isLocked else { stateLock.unlock(); return }
        virtualTarget = .lockedApp
        clearPinyinCompositionLocked()
        let snap = buildSnapshotLocked()
        stateLock.unlock()
        emitState(snap)
    }

    /// Toggles the zero-focus Chinese Pinyin Input Bridge.
    public func toggleChineseBridge() {
        stateLock.lock()
        guard isLocked, policy.enableChineseBridge else { stateLock.unlock(); return }
        pinyinState.isEnabled.toggle()
        if !pinyinState.isEnabled {
            clearPinyinCompositionLocked()
        }
        let enabled = pinyinState.isEnabled
        let snap = buildSnapshotLocked()
        stateLock.unlock()
        emitState(snap)
        emitAudit(.info, enabled ? "中文输入桥已开启（零切焦悬浮拼音模式）" : "中文输入桥已关闭（英文/快捷键直传模式）")
    }

    /// Cycles the Chinese/text delivery strategy on the fly.
    public func cycleDeliveryMode() {
        let all = TextDeliveryMode.allCases
        stateLock.lock()
        let idx = all.firstIndex(of: policy.textDeliveryMode) ?? 0
        let next = all[(idx + 1) % all.count]
        policy.textDeliveryMode = next
        let snap = buildSnapshotLocked()
        stateLock.unlock()
        emitState(snap)
        emitAudit(.info, "后台文本投递模式已切换为：\(next.displayName)")
    }

    /// Raises a specific background window above other background windows while keeping
    /// the locked app visually on top — ZERO focus switch.
    public func raiseBackgroundWindow(windowID: CGWindowID, pid: pid_t, ownerName: String) {
        stateLock.lock()
        guard isLocked, let locked = lockedApp else { stateLock.unlock(); return }
        virtualTarget = .backgroundApp(pid: pid, name: ownerName, windowID: windowID)
        clearPinyinCompositionLocked()
        let snap = buildSnapshotLocked()
        stateLock.unlock()

        _ = WindowCatalog.raiseBackgroundWindowBeneathLocked(
            windowID: windowID,
            backgroundPID: pid,
            lockedPID: locked.pid
        )
        emitState(snap)
        emitAudit(.info, "已无切焦抬升后台窗口「\(ownerName)」至其余后台窗口前方（保持在锁定应用之下）")
    }

    /// Cycles through visible background windows beneath the locked app (Control+Option+Tab).
    public func cycleNextBackgroundWindow() {
        stateLock.lock()
        guard isLocked, let locked = lockedApp else { stateLock.unlock(); return }
        stateLock.unlock()

        let bgWindows = WindowCatalog.onScreenAppWindows(
            excludingPID: myPID,
            excludingAdditionalPID: locked.pid
        )
        guard !bgWindows.isEmpty else { return }

        stateLock.lock()
        let chosen = bgWindows[bgCycleIndex % bgWindows.count]
        bgCycleIndex = (bgCycleIndex + 1) % bgWindows.count
        stateLock.unlock()

        raiseBackgroundWindow(windowID: chosen.windowID, pid: chosen.ownerPID, ownerName: chosen.ownerName)
    }

    /// Commits a Pinyin candidate at indexInPage (called from HUD click or number key).
    public func commitPinyinCandidate(indexInPage: Int) {
        stateLock.lock()
        guard isLocked,
              case .backgroundApp(let pidB, _, _) = virtualTarget else {
            stateLock.unlock()
            return
        }
        let pageItems = pinyinState.currentPageCandidates
        guard indexInPage >= 0 && indexInPage < pageItems.count else {
            stateLock.unlock()
            return
        }
        let chosen = pageItems[indexInPage]
        let deliveryMode = policy.textDeliveryMode

        // Consume matched prefix of rawInput (supports multi-segment incremental commit!)
        if chosen.matchedLength >= pinyinState.rawInput.count {
            clearPinyinCompositionLocked()
        } else {
            let remaining = String(pinyinState.rawInput.dropFirst(chosen.matchedLength))
            updatePinyinQueryLocked(raw: remaining)
        }
        stats.committedChineseSegments += 1
        let snap = buildSnapshotLocked()
        stateLock.unlock()

        pinyinEngine.recordSelection(word: chosen.text)
        _ = TextInjector.inject(text: chosen.text, to: pidB, mode: deliveryMode)
        emitState(snap)
    }

    public func stepPinyinPage(delta: Int) {
        stateLock.lock()
        let total = pinyinState.totalPages
        guard total > 0 else { stateLock.unlock(); return }
        pinyinState.pageIndex = max(0, min(total - 1, pinyinState.pageIndex + delta))
        pinyinState.selectedIndex = 0
        let snap = buildSnapshotLocked()
        stateLock.unlock()
        emitState(snap)
    }

    // MARK: - Workspace Watchdog & Lifecycle Observers

    private func installWorkspaceObservers() {
        let register = { [weak self] in
            guard let self else { return }
            self.removeWorkspaceObservers()
            let nc = NSWorkspace.shared.notificationCenter

            self.activateObserver = nc.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let self else { return }
                guard let activated = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                    return
                }
                self.handleExternalActivation(activated)
            }

            self.terminateObserver = nc.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let self else { return }
                guard let terminated = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                    return
                }
                self.stateLock.lock()
                let isTarget = self.isLocked && self.lockedApp?.pid == terminated.processIdentifier
                self.stateLock.unlock()
                if isTarget {
                    self.disengageLock(reason: "目标应用已退出，自动解锁")
                }
            }

            self.screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.refreshScreenMetricsSync()
            }
        }
        if Thread.isMainThread {
            register()
        } else {
            DispatchQueue.main.async(execute: register)
        }
    }

    private func removeWorkspaceObservers() {
        let unregister = {
            let wsNC = NSWorkspace.shared.notificationCenter
            if let obs = self.activateObserver { wsNC.removeObserver(obs); self.activateObserver = nil }
            if let obs = self.terminateObserver { wsNC.removeObserver(obs); self.terminateObserver = nil }
            if let obs = self.screenObserver { NotificationCenter.default.removeObserver(obs); self.screenObserver = nil }
        }
        if Thread.isMainThread {
            unregister()
        } else {
            DispatchQueue.main.async(execute: unregister)
        }
    }

    private func handleExternalActivation(_ activated: NSRunningApplication) {
        stateLock.lock()
        guard isLocked, let locked = lockedApp else {
            stateLock.unlock()
            return
        }
        if activated.processIdentifier == locked.pid {
            stateLock.unlock()
            return
        }
        let shouldRestore = policy.watchdogRestoreFocus
        stats.unexpectedFocusLossCount += 1
        let thiefName = activated.localizedName ?? "PID \(activated.processIdentifier)"
        lastGuardNotice = "检测到外部抢焦：\(thiefName)"
        let snap = buildSnapshotLocked()
        stateLock.unlock()

        emitState(snap)
        emitAudit(.warning, "看门狗捕获外部程序「\(thiefName)」尝试抢占系统焦点" + (shouldRestore ? "，已立即拉回「\(locked.name)」" : ""))

        if shouldRestore, let target = NSRunningApplication(processIdentifier: locked.pid), !target.isTerminated {
            target.activate(options: [.activateIgnoringOtherApps])
            _ = WindowCatalog.raiseLockedAppWindow(lockedPID: locked.pid)
        }
    }

    // MARK: - Dedicated-Thread CGEventTap

    private func startEventTap() -> Bool {
        stopEventTap()

        let maskBits: UInt64 =
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.rightMouseUp.rawValue) |
            (1 << CGEventType.rightMouseDragged.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue) |
            (1 << CGEventType.otherMouseUp.rawValue) |
            (1 << CGEventType.otherMouseDragged.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        let readySem = DispatchSemaphore(value: 0)
        var createdOK = false

        let thread = Thread { [weak self] in
            guard let self else {
                readySem.signal()
                return
            }
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: CGEventMask(maskBits),
                callback: { _, type, event, refcon in
                    guard let refcon else {
                        return Unmanaged.passUnretained(event)
                    }
                    let engine = Unmanaged<FocusLockEngine>.fromOpaque(refcon).takeUnretainedValue()
                    return engine.handleTapEvent(type: type, event: event)
                },
                userInfo: userInfo
            ) else {
                readySem.signal()
                return
            }

            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            let rl = CFRunLoopGetCurrent()
            CFRunLoopAddSource(rl, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)

            self.stateLock.lock()
            self.eventTap = tap
            self.tapRunLoopSource = source
            self.tapRunLoop = rl
            self.stateLock.unlock()

            createdOK = true
            readySem.signal()
            CFRunLoopRun()
        }
        thread.name = "FocusLock.EventTap"
        thread.qualityOfService = .userInteractive
        self.tapThread = thread
        thread.start()

        _ = readySem.wait(timeout: .now() + 2.0)
        return createdOK
    }

    private func stopEventTap() {
        stateLock.lock()
        let tap = eventTap
        let source = tapRunLoopSource
        let rl = tapRunLoop
        eventTap = nil
        tapRunLoopSource = nil
        tapRunLoop = nil
        tapThread = nil
        stateLock.unlock()

        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let rl, let source {
            CFRunLoopRemoveSource(rl, source, .commonModes)
            CFRunLoopStop(rl)
        }
    }

    // MARK: - Event Tap Core Dispatch (Microsecond-fast, Zero Focus Switch)

    private func handleTapEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // Auto-recover if macOS disables tap due to transient timeout
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            stateLock.lock()
            let tap = eventTap
            let locked = isLocked
            stateLock.unlock()
            if locked, let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        // Never intercept our own re-posted events
        if event.getIntegerValueField(.eventSourceUserData) == FocusLockMarker.injectedMagic {
            return Unmanaged.passUnretained(event)
        }

        stateLock.lock()
        guard isLocked, let locked = lockedApp else {
            stateLock.unlock()
            return Unmanaged.passUnretained(event)
        }
        let currentPolicy = policy
        let currentHUD = hudGeometry
        let screens = cachedScreens
        let primaryHeight = cachedPrimaryHeight
        stateLock.unlock()

        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown,
             .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
             .leftMouseUp, .rightMouseUp, .otherMouseUp:
            return handleMouseEvent(
                type: type,
                event: event,
                lockedApp: locked,
                policy: currentPolicy,
                hud: currentHUD,
                screens: screens,
                primaryHeight: primaryHeight
            )

        case .keyDown, .keyUp:
            return handleKeyEvent(type: type, event: event, policy: currentPolicy)

        case .flagsChanged:
            return handleFlagsChanged(event: event, policy: currentPolicy)

        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func handleMouseEvent(
        type: CGEventType,
        event: CGEvent,
        lockedApp: RunningAppInfo,
        policy: LockPolicy,
        hud: HUDGeometrySnapshot,
        screens: [ScreenMetrics],
        primaryHeight: CGFloat
    ) -> Unmanaged<CGEvent>? {
        let loc = event.location

        // 1. Ongoing HUD drag (handled completely inside tap -> ZERO activation)
        stateLock.lock()
        let draggingHUD = isDraggingHUD
        let lastDragPt = lastHUDDragQuartz
        stateLock.unlock()

        if draggingHUD {
            if type == .leftMouseDragged {
                let dx = loc.x - lastDragPt.x
                let dy = loc.y - lastDragPt.y
                stateLock.lock()
                lastHUDDragQuartz = loc
                stateLock.unlock()
                DispatchQueue.main.async { [weak self] in
                    self?.onHUDDragDelta?(dx, dy)
                }
                return nil
            } else if type == .leftMouseUp {
                stateLock.lock()
                isDraggingHUD = false
                stateLock.unlock()
                return nil
            }
        }

        // 2. Ongoing drag forwarded to a background PID
        stateLock.lock()
        let forwardingPID = activeMouseForwardPID
        stateLock.unlock()

        if let pidB = forwardingPID,
           (type == .leftMouseDragged || type == .rightMouseDragged || type == .otherMouseDragged ||
            type == .leftMouseUp || type == .rightMouseUp || type == .otherMouseUp) {
            if type == .leftMouseUp || type == .rightMouseUp || type == .otherMouseUp {
                stateLock.lock()
                activeMouseForwardPID = nil
                stateLock.unlock()
            }
            forwardEventToPID(event, pid: pidB)
            return nil
        }

        // Only evaluate hit-test targets on mouseDown
        guard type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown else {
            return Unmanaged.passUnretained(event)
        }

        // 3. Click inside FocusLock's own Floating Capsule HUD / Drawer / Pinyin Bar
        if hud.contains(loc) {
            if type == .leftMouseDown {
                if let action = hud.hitAction(at: loc) {
                    DispatchQueue.main.async { [weak self] in
                        self?.dispatchHUDAction(action)
                    }
                } else if !hud.dragHandleQuartz.isEmpty && hud.dragHandleQuartz.contains(loc) {
                    stateLock.lock()
                    isDraggingHUD = true
                    lastHUDDragQuartz = loc
                    stateLock.unlock()
                }
            }
            return nil // Swallow so FocusLock NEVER activates!
        }

        // 4. Block Menu Bar clicks so macOS never enters menu tracking or steals focus
        if policy.blockMenuBarClicks && FocusGeometry.isPointInMenuBar(quartzPoint: loc, screens: screens, primaryScreenHeight: primaryHeight) {
            recordBlockedAction("已拦截菜单栏点击防切焦")
            return nil
        }

        // 5. Window z-order hit test
        let hit = WindowCatalog.hitTest(quartzPoint: loc, excludingPID: myPID)
        switch hit {
        case .dock:
            if policy.blockDockClicks {
                recordBlockedAction("已拦截 Dock 图标点击防切焦")
                return nil
            }
            return Unmanaged.passUnretained(event)

        case .systemOverlay(let owner):
            if policy.blockSystemOverlays {
                recordBlockedAction("已拦截系统浮层（\(owner)）点击防切焦")
                return nil
            }
            return Unmanaged.passUnretained(event)

        case .desktop:
            // Clicking empty desktop would activate Finder and steal focus from locked app!
            recordBlockedAction("已拦截桌面空白点击防切焦")
            return nil

        case .window(let winInfo):
            if winInfo.ownerPID == lockedApp.pid {
                // Click on Locked App T -> switch virtual keyboard back to T, pass event natively!
                stateLock.lock()
                let changed = (virtualTarget != .lockedApp)
                virtualTarget = .lockedApp
                if changed {
                    clearPinyinCompositionLocked()
                }
                let snap = changed ? buildSnapshotLocked() : nil
                stateLock.unlock()
                if let snap { emitState(snap) }
                return Unmanaged.passUnretained(event)
            } else {
                // Click on Background App B -> SWALLOW system click & forward straight to B's PID!
                stateLock.lock()
                let newTarget = VirtualKeyboardTarget.backgroundApp(
                    pid: winInfo.ownerPID,
                    name: winInfo.ownerName,
                    windowID: winInfo.windowID
                )
                let changed = (virtualTarget != newTarget)
                virtualTarget = newTarget
                lastBackgroundClickQuartz = loc
                if changed {
                    clearPinyinCompositionLocked()
                }
                activeMouseForwardPID = winInfo.ownerPID
                stats.interceptedMouseEvents += 1
                let snap = buildSnapshotLocked()
                stateLock.unlock()

                forwardEventToPID(event, pid: winInfo.ownerPID)
                emitState(snap)
                return nil
            }
        }
    }

    private func handleKeyEvent(type: CGEventType, event: CGEvent, policy: LockPolicy) -> Unmanaged<CGEvent>? {
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags

        // For keyUp of a previously swallowed shortcut/bridge key, swallow symmetrically
        if type == .keyUp {
            stateLock.lock()
            let wasSwallowed = swallowedKeyDownCodes.remove(keyCode) != nil
            let currentTarget = virtualTarget
            stateLock.unlock()
            if wasSwallowed {
                return nil
            }
            if case .backgroundApp(let pidB, _, _) = currentTarget {
                forwardEventToPID(event, pid: pidB)
                return nil
            }
            return Unmanaged.passUnretained(event)
        }

        // keyDown handling
        stateLock.lock()
        if shiftDownTimestamp != nil {
            shiftDirtiedByKey = true
        }
        let currentTarget = virtualTarget
        stateLock.unlock()

        let decision = ShortcutClassifier.classify(
            keyCode: keyCode,
            flags: flags,
            target: currentTarget,
            policy: policy
        )

        switch decision {
        case .emergencyUnlock:
            markSwallowedKeyDown(keyCode)
            DispatchQueue.main.async { [weak self] in
                self?.disengageLock(reason: "全局快捷键 ⌃⌥⌘L 解锁")
            }
            return nil

        case .cycleBackgroundWindow:
            markSwallowedKeyDown(keyCode)
            DispatchQueue.main.async { [weak self] in
                self?.cycleNextBackgroundWindow()
            }
            return nil

        case .toggleChineseBridge:
            markSwallowedKeyDown(keyCode)
            DispatchQueue.main.async { [weak self] in
                self?.toggleChineseBridge()
            }
            return nil

        case .blockFocusSteal(let reason):
            markSwallowedKeyDown(keyCode)
            recordBlockedAction(reason)
            return nil

        case .passOrRoute:
            break
        }

        // Route based on virtual keyboard target
        switch currentTarget {
        case .lockedApp:
            return Unmanaged.passUnretained(event)

        case .backgroundApp(let pidB, _, _):
            stateLock.lock()
            let bridgeOn = policy.enableChineseBridge && pinyinState.isEnabled
            stateLock.unlock()

            let hasShortcutModifier = flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate)

            if bridgeOn && !hasShortcutModifier {
                if handleChineseBridgeKeyDown(keyCode: keyCode, flags: flags, pidB: pidB) {
                    markSwallowedKeyDown(keyCode)
                    return nil
                }
            }

            // Standard direct key / shortcut forwarding to background PID
            stateLock.lock()
            stats.forwardedKeyEvents += 1
            let snap = buildSnapshotLocked()
            stateLock.unlock()
            forwardEventToPID(event, pid: pidB)
            emitState(snap)
            return nil
        }
    }

    private func handleFlagsChanged(event: CGEvent, policy: LockPolicy) -> Unmanaged<CGEvent>? {
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))

        // Track Triple-press Right Option (keyCode 61) emergency unlock
        if policy.tripleRightOptionUnlock {
            if keyCode == UInt16(kVK_RightOption) {
                let isDown = event.flags.contains(.maskAlternate)
                stateLock.lock()
                let wasDown = rightOptionWasDown
                rightOptionWasDown = isDown
                var shouldUnlock = false
                if isDown && !wasDown {
                    let now = CFAbsoluteTimeGetCurrent()
                    rightOptionTapTimes = rightOptionTapTimes.filter { now - $0 < 0.9 }
                    rightOptionTapTimes.append(now)
                    if rightOptionTapTimes.count >= 3 {
                        rightOptionTapTimes.removeAll()
                        shouldUnlock = true
                    }
                }
                stateLock.unlock()

                if shouldUnlock {
                    DispatchQueue.main.async { [weak self] in
                        self?.disengageLock(reason: "连按三次右 Option 紧急解锁")
                    }
                    return nil
                }
            }
        }

        // Single-tap Shift toggles Chinese Bridge <-> English when targeting a background app
        if policy.enableChineseBridge && (keyCode == UInt16(kVK_Shift) || keyCode == UInt16(kVK_RightShift)) {
            let isShiftDown = event.flags.contains(.maskShift)
            let otherMods = event.flags.contains(.maskCommand) || event.flags.contains(.maskControl) || event.flags.contains(.maskAlternate)
            stateLock.lock()
            let currentTarget = virtualTarget
            if case .backgroundApp(let pidB, _, _) = currentTarget {
                if isShiftDown && !otherMods {
                    shiftDownTimestamp = CFAbsoluteTimeGetCurrent()
                    shiftDirtiedByKey = false
                } else if !isShiftDown, let start = shiftDownTimestamp {
                    let elapsed = CFAbsoluteTimeGetCurrent() - start
                    let cleanTap = !shiftDirtiedByKey && !otherMods && elapsed < 0.32
                    shiftDownTimestamp = nil
                    shiftDirtiedByKey = false
                    if cleanTap {
                        let pendingRaw = pinyinState.rawInput
                        let mode = policy.textDeliveryMode
                        clearPinyinCompositionLocked()
                        pinyinState.isEnabled.toggle()
                        let nowOn = pinyinState.isEnabled
                        let snap = buildSnapshotLocked()
                        stateLock.unlock()
                        if !pendingRaw.isEmpty {
                            _ = TextInjector.inject(text: pendingRaw, to: pidB, mode: mode)
                        }
                        emitState(snap)
                        emitAudit(.info, nowOn ? "Shift 单击：后台中文拼音桥已开启" : "Shift 单击：后台输入已切换为英文")
                        return nil
                    }
                }
            } else {
                shiftDownTimestamp = nil
                shiftDirtiedByKey = false
            }
            stateLock.unlock()
        }

        stateLock.lock()
        let currentTarget = virtualTarget
        stateLock.unlock()

        if case .backgroundApp(let pidB, _, _) = currentTarget {
            forwardEventToPID(event, pid: pidB)
        }
        return Unmanaged.passUnretained(event)
    }

    /// Handles a keyDown while Chinese Input Bridge is active and aimed at background app B.
    /// Returns true if consumed by the Pinyin composer; false to fall back to direct key forwarding.
    private func handleChineseBridgeKeyDown(keyCode: UInt16, flags: CGEventFlags, pidB: pid_t) -> Bool {
        let shift = flags.contains(.maskShift)

        stateLock.lock()
        let composing = pinyinState.isComposing
        let deliveryMode = policy.textDeliveryMode
        stateLock.unlock()

        // 1. Letter a-z (unshifted) -> append to pinyin composition buffer
        if !shift, let ch = ShortcutClassifier.asciiCharacter(for: keyCode, shift: false), ch >= "a" && ch <= "z" {
            stateLock.lock()
            let nextRaw = pinyinState.rawInput + String(ch)
            updatePinyinQueryLocked(raw: nextRaw)
            let snap = buildSnapshotLocked()
            stateLock.unlock()
            emitState(snap)
            return true
        }

        // 2. While composing: Space, 1-5, Backspace, Return, Escape, Page keys
        if composing {
            switch keyCode {
            case UInt16(kVK_Space):
                stateLock.lock()
                let idx = pinyinState.selectedIndex
                stateLock.unlock()
                commitPinyinCandidate(indexInPage: idx)
                return true

            case UInt16(kVK_ANSI_1): commitPinyinCandidate(indexInPage: 0); return true
            case UInt16(kVK_ANSI_2): commitPinyinCandidate(indexInPage: 1); return true
            case UInt16(kVK_ANSI_3): commitPinyinCandidate(indexInPage: 2); return true
            case UInt16(kVK_ANSI_4): commitPinyinCandidate(indexInPage: 3); return true
            case UInt16(kVK_ANSI_5): commitPinyinCandidate(indexInPage: 4); return true

            case UInt16(kVK_Delete): // Backspace
                stateLock.lock()
                if !pinyinState.rawInput.isEmpty {
                    let next = String(pinyinState.rawInput.dropLast())
                    updatePinyinQueryLocked(raw: next)
                }
                let snap = buildSnapshotLocked()
                stateLock.unlock()
                emitState(snap)
                return true

            case UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter):
                // Commit raw Latin letters like native macOS Pinyin
                stateLock.lock()
                let raw = pinyinState.rawInput
                clearPinyinCompositionLocked()
                stats.committedChineseSegments += 1
                let snap = buildSnapshotLocked()
                stateLock.unlock()
                _ = TextInjector.inject(text: raw, to: pidB, mode: deliveryMode)
                emitState(snap)
                return true

            case UInt16(kVK_Escape):
                stateLock.lock()
                clearPinyinCompositionLocked()
                let snap = buildSnapshotLocked()
                stateLock.unlock()
                emitState(snap)
                return true

            case UInt16(kVK_ANSI_Minus), UInt16(kVK_ANSI_LeftBracket), UInt16(kVK_UpArrow):
                stepPinyinPage(delta: -1)
                return true

            case UInt16(kVK_ANSI_Equal), UInt16(kVK_ANSI_RightBracket), UInt16(kVK_DownArrow):
                stepPinyinPage(delta: 1)
                return true

            case UInt16(kVK_LeftArrow):
                stateLock.lock()
                if pinyinState.selectedIndex > 0 {
                    pinyinState.selectedIndex -= 1
                } else if pinyinState.pageIndex > 0 {
                    pinyinState.pageIndex -= 1
                    pinyinState.selectedIndex = max(0, pinyinState.currentPageCandidates.count - 1)
                }
                let snap = buildSnapshotLocked()
                stateLock.unlock()
                emitState(snap)
                return true

            case UInt16(kVK_RightArrow):
                stateLock.lock()
                let countOnPage = pinyinState.currentPageCandidates.count
                if pinyinState.selectedIndex + 1 < countOnPage {
                    pinyinState.selectedIndex += 1
                } else if pinyinState.pageIndex + 1 < pinyinState.totalPages {
                    pinyinState.pageIndex += 1
                    pinyinState.selectedIndex = 0
                }
                let snap = buildSnapshotLocked()
                stateLock.unlock()
                emitState(snap)
                return true

            default:
                return true
            }
        }

        // 3. Not composing: map Chinese punctuation directly into background app B
        if let ascii = ShortcutClassifier.asciiCharacter(for: keyCode, shift: shift),
           let zhPunct = PinyinEngine.chinesePunctuation(for: ascii) {
            stateLock.lock()
            stats.committedChineseSegments += 1
            let snap = buildSnapshotLocked()
            stateLock.unlock()
            _ = TextInjector.inject(text: zhPunct, to: pidB, mode: deliveryMode)
            emitState(snap)
            return true
        }

        return false
    }

    // MARK: - Helpers

    private func forwardEventToPID(_ event: CGEvent, pid: pid_t) {
        guard let copy = event.copy() else { return }
        copy.setIntegerValueField(.eventSourceUserData, value: FocusLockMarker.injectedMagic)
        copy.postToPid(pid)
    }

    private func markSwallowedKeyDown(_ keyCode: UInt16) {
        stateLock.lock()
        swallowedKeyDownCodes.insert(keyCode)
        stateLock.unlock()
    }

    private func recordBlockedAction(_ notice: String) {
        stateLock.lock()
        stats.blockedFocusStealActions += 1
        lastGuardNotice = notice
        let snap = buildSnapshotLocked()
        stateLock.unlock()
        emitState(snap)
        emitAudit(.shield, notice)
    }

    private func dispatchHUDAction(_ action: HUDAction) {
        switch action {
        case .toggleKeyboardToLocked:
            setVirtualKeyboardToLockedApp()
        case .toggleChineseBridge:
            toggleChineseBridge()
        case .cycleDeliveryMode:
            cycleDeliveryMode()
        case .unlock:
            disengageLock(reason: "悬浮胶囊一键解锁")
        case .raiseBackgroundWindow(let windowID, let pid, let ownerName):
            raiseBackgroundWindow(windowID: windowID, pid: pid, ownerName: ownerName)
        case .selectPinyinCandidate(let idx):
            commitPinyinCandidate(indexInPage: idx)
        case .prevPinyinPage:
            stepPinyinPage(delta: -1)
        case .nextPinyinPage:
            stepPinyinPage(delta: 1)
        case .toggleDrawer:
            break
        }
        onHUDAction?(action)
    }

    private func resolvedPinyinSchemeLocked() -> PinyinScheme {
        if policy.pinyinScheme == .auto {
            return systemInputSource.resolvedAutoScheme
        }
        return policy.pinyinScheme
    }

    private func updatePinyinQueryLocked(raw: String) {
        pinyinState.rawInput = raw
        if raw.isEmpty {
            pinyinState.segmentedDisplay = ""
            pinyinState.candidates = []
            pinyinState.selectedIndex = 0
            pinyinState.pageIndex = 0
            return
        }
        let scheme = resolvedPinyinSchemeLocked()
        let (display, candidates) = pinyinEngine.query(raw, scheme: scheme)
        pinyinState.segmentedDisplay = display
        pinyinState.candidates = candidates
        pinyinState.selectedIndex = 0
        pinyinState.pageIndex = 0
    }

    private func clearPinyinCompositionLocked() {
        pinyinState.rawInput = ""
        pinyinState.segmentedDisplay = ""
        pinyinState.candidates = []
        pinyinState.selectedIndex = 0
        pinyinState.pageIndex = 0
    }

    private func buildSnapshotLocked() -> LockStateSnapshot {
        LockStateSnapshot(
            isLocked: isLocked,
            lockedApp: lockedApp,
            virtualKeyboardTarget: virtualTarget,
            pinyinState: pinyinState,
            activePinyinScheme: resolvedPinyinSchemeLocked(),
            lastBackgroundClickQuartz: lastBackgroundClickQuartz,
            statistics: stats,
            lastGuardNotice: lastGuardNotice
        )
    }

    private func emitState(_ snapshot: LockStateSnapshot) {
        DispatchQueue.main.async { [weak self] in
            self?.onStateChanged?(snapshot)
        }
    }

    private func emitAudit(_ level: AuditLevel, _ message: String) {
        let entry = AuditEntry(level: level, message: message)
        DispatchQueue.main.async { [weak self] in
            self?.onAuditEntry?(entry)
        }
    }
}
