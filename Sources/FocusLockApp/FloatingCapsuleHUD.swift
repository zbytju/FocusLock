import AppKit
import FocusLockCore

/// Borderless floating panel that can NEVER become key or main and ignores WindowServer mouse hits.
/// All clicks and drags on the HUD are intercepted inside FocusLockEngine's CGEventTap,
/// guaranteeing 100% ZERO focus switching while interacting with the HUD.
final class NonKeyFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(frame: NSRect) {
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        self.becomesKeyOnlyIfNeeded = false
        self.hidesOnDeactivate = false
        self.level = .statusBar
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = true
        self.ignoresMouseEvents = true
        self.isReleasedWhenClosed = false
    }
}

/// Manages the Locked-Mode Floating Capsule HUD, Background Window Switcher Drawer,
/// and Zero-Focus Chinese Pinyin Candidate Bar using pure deterministic AppKit frames.
@MainActor
final class FloatingCapsuleHUDController {
    private let capsulePanel: NonKeyFloatingPanel
    private let drawerPanel: NonKeyFloatingPanel
    private let pinyinPanel: NonKeyFloatingPanel

    private var capsuleOriginAppKit: CGPoint
    private var lastHitZones: [HUDHitZone] = []
    private var lastCapsuleDragRectQuartz: CGRect = .zero
    private var noticeHideWorkItem: DispatchWorkItem?
    private var visibleNoticeText: String? = nil

    private let engine: FocusLockEngine

    init(engine: FocusLockEngine) {
        self.engine = engine

        let screenVisible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let defaultW: CGFloat = 540
        let defaultH: CGFloat = 46
        self.capsuleOriginAppKit = CGPoint(
            x: screenVisible.midX - defaultW / 2,
            y: screenVisible.maxY - defaultH - 18
        )

        self.capsulePanel = NonKeyFloatingPanel(frame: NSRect(origin: capsuleOriginAppKit, size: NSSize(width: defaultW, height: defaultH)))
        self.drawerPanel = NonKeyFloatingPanel(frame: NSRect(x: 0, y: 0, width: 320, height: 220))
        self.pinyinPanel = NonKeyFloatingPanel(frame: NSRect(x: 0, y: 0, width: 440, height: 64))

        engine.onHUDDragDelta = { [weak self] dxQuartz, dyQuartz in
            Task { @MainActor in
                self?.applyDragDelta(dxQuartz: dxQuartz, dyQuartz: dyQuartz)
            }
        }
    }

    func hideAll() {
        capsulePanel.orderOut(nil)
        drawerPanel.orderOut(nil)
        pinyinPanel.orderOut(nil)
        engine.updateHUDGeometry(HUDGeometrySnapshot())
    }

    func sync(
        state: LockStateSnapshot,
        policy: LockPolicy,
        backgroundWindows: [BackgroundWindowInfo],
        isDrawerExpanded: Bool
    ) {
        guard state.isLocked, let lockedApp = state.lockedApp else {
            hideAll()
            return
        }

        // Show transient guard notice for 2.2s whenever a new shield message arrives
        if let notice = state.lastGuardNotice, notice != visibleNoticeText {
            visibleNoticeText = notice
            noticeHideWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.visibleNoticeText = nil
                self?.sync(state: state, policy: policy, backgroundWindows: backgroundWindows, isDrawerExpanded: isDrawerExpanded)
            }
            noticeHideWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: item)
        }

        let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
        var hitZones: [HUDHitZone] = []

        // 1. Render Main Capsule Pill
        let (capsuleSize, capsuleView, capsuleLocalZones, dragLocalRect) = buildCapsuleView(
            lockedApp: lockedApp,
            state: state,
            policy: policy,
            isDrawerExpanded: isDrawerExpanded,
            bgWindowCount: backgroundWindows.count,
            notice: visibleNoticeText
        )

        let screenBounds = currentScreenVisibleFrame(near: capsuleOriginAppKit)
        capsuleOriginAppKit = FocusGeometry.clampedOrigin(
            origin: capsuleOriginAppKit,
            size: capsuleSize,
            within: screenBounds,
            margin: 8
        )
        let capsuleFrameAppKit = NSRect(origin: capsuleOriginAppKit, size: capsuleSize)
        capsulePanel.setFrame(capsuleFrameAppKit, display: true)
        capsulePanel.alphaValue = CGFloat(max(0.55, min(1.0, policy.capsuleOpacity)))
        capsulePanel.contentView = capsuleView
        if !capsulePanel.isVisible {
            capsulePanel.orderFront(nil)
        }

        let capsuleQuartz = FocusGeometry.appKitToQuartz(rect: capsuleFrameAppKit, primaryScreenHeight: primaryHeight)
        let dragGlobalAppKit = NSRect(
            x: capsuleFrameAppKit.minX + dragLocalRect.minX,
            y: capsuleFrameAppKit.minY + dragLocalRect.minY,
            width: dragLocalRect.width,
            height: dragLocalRect.height
        )
        lastCapsuleDragRectQuartz = FocusGeometry.appKitToQuartz(rect: dragGlobalAppKit, primaryScreenHeight: primaryHeight)

        for (localRect, action) in capsuleLocalZones {
            let globalAppKit = NSRect(
                x: capsuleFrameAppKit.minX + localRect.minX,
                y: capsuleFrameAppKit.minY + localRect.minY,
                width: localRect.width,
                height: localRect.height
            )
            hitZones.append(HUDHitZone(
                rectQuartz: FocusGeometry.appKitToQuartz(rect: globalAppKit, primaryScreenHeight: primaryHeight),
                action: action
            ))
        }

        // 2. Render Background Window Switcher Drawer (when expanded)
        var drawerQuartz: CGRect = .zero
        if isDrawerExpanded {
            let (drawerSize, drawerView, drawerLocalZones) = buildDrawerView(
                windows: backgroundWindows,
                currentTarget: state.virtualKeyboardTarget
            )
            var drawerOrigin = CGPoint(
                x: capsuleFrameAppKit.midX - drawerSize.width / 2,
                y: capsuleFrameAppKit.minY - drawerSize.height - 8
            )
            if drawerOrigin.y < screenBounds.minY + 8 {
                drawerOrigin.y = capsuleFrameAppKit.maxY + 8
            }
            drawerOrigin = FocusGeometry.clampedOrigin(origin: drawerOrigin, size: drawerSize, within: screenBounds, margin: 8)
            let drawerFrameAppKit = NSRect(origin: drawerOrigin, size: drawerSize)
            drawerPanel.setFrame(drawerFrameAppKit, display: true)
            drawerPanel.alphaValue = CGFloat(max(0.70, min(1.0, policy.capsuleOpacity)))
            drawerPanel.contentView = drawerView
            if !drawerPanel.isVisible {
                drawerPanel.orderFront(nil)
            }
            drawerQuartz = FocusGeometry.appKitToQuartz(rect: drawerFrameAppKit, primaryScreenHeight: primaryHeight)

            for (localRect, action) in drawerLocalZones {
                let globalAppKit = NSRect(
                    x: drawerFrameAppKit.minX + localRect.minX,
                    y: drawerFrameAppKit.minY + localRect.minY,
                    width: localRect.width,
                    height: localRect.height
                )
                hitZones.append(HUDHitZone(
                    rectQuartz: FocusGeometry.appKitToQuartz(rect: globalAppKit, primaryScreenHeight: primaryHeight),
                    action: action
                ))
            }
        } else {
            drawerPanel.orderOut(nil)
        }

        // 3. Render Zero-Focus Chinese Pinyin Candidate Bar (when composing)
        var pinyinQuartz: CGRect = .zero
        if state.pinyinState.isEnabled && state.pinyinState.isComposing {
            let (pinyinSize, pinyinView, pinyinLocalZones) = buildPinyinBarView(
                pinyinState: state.pinyinState,
                scheme: state.activePinyinScheme,
                deliveryMode: policy.textDeliveryMode,
                targetName: state.virtualKeyboardTarget.displayName
            )
            var pinyinOrigin: CGPoint
            var anchorBounds = screenBounds
            if let clickQuartz = state.lastBackgroundClickQuartz {
                let clickAppKit = FocusGeometry.quartzPointToAppKit(point: clickQuartz, primaryScreenHeight: primaryHeight)
                anchorBounds = currentScreenVisibleFrame(near: clickAppKit)
                // Show right below the clicked input box, flipping above if near bottom edge
                pinyinOrigin = CGPoint(
                    x: clickAppKit.x - 16,
                    y: clickAppKit.y - pinyinSize.height - 26
                )
                if pinyinOrigin.y < anchorBounds.minY + 12 {
                    pinyinOrigin.y = clickAppKit.y + 22
                }
            } else {
                let anchorY = isDrawerExpanded
                    ? (drawerPanel.frame.minY - pinyinSize.height - 8)
                    : (capsuleFrameAppKit.minY - pinyinSize.height - 8)
                pinyinOrigin = CGPoint(
                    x: capsuleFrameAppKit.midX - pinyinSize.width / 2,
                    y: anchorY
                )
                if pinyinOrigin.y < screenBounds.minY + 8 {
                    pinyinOrigin.y = capsuleFrameAppKit.maxY + 8
                }
            }
            pinyinOrigin = FocusGeometry.clampedOrigin(origin: pinyinOrigin, size: pinyinSize, within: anchorBounds, margin: 8)
            let pinyinFrameAppKit = NSRect(origin: pinyinOrigin, size: pinyinSize)
            pinyinPanel.setFrame(pinyinFrameAppKit, display: true)
            pinyinPanel.alphaValue = 0.97
            pinyinPanel.contentView = pinyinView
            if !pinyinPanel.isVisible {
                pinyinPanel.orderFront(nil)
            }
            pinyinQuartz = FocusGeometry.appKitToQuartz(rect: pinyinFrameAppKit, primaryScreenHeight: primaryHeight)

            for (localRect, action) in pinyinLocalZones {
                let globalAppKit = NSRect(
                    x: pinyinFrameAppKit.minX + localRect.minX,
                    y: pinyinFrameAppKit.minY + localRect.minY,
                    width: localRect.width,
                    height: localRect.height
                )
                hitZones.append(HUDHitZone(
                    rectQuartz: FocusGeometry.appKitToQuartz(rect: globalAppKit, primaryScreenHeight: primaryHeight),
                    action: action
                ))
            }
        } else {
            pinyinPanel.orderOut(nil)
        }

        self.lastHitZones = hitZones
        let snapshot = HUDGeometrySnapshot(
            capsuleFrameQuartz: capsuleQuartz,
            dragHandleQuartz: lastCapsuleDragRectQuartz,
            drawerFrameQuartz: drawerQuartz,
            pinyinBarFrameQuartz: pinyinQuartz,
            hitZones: hitZones
        )
        engine.updateHUDGeometry(snapshot)
    }

    private func applyDragDelta(dxQuartz: CGFloat, dyQuartz: CGFloat) {
        let oldOrigin = capsuleOriginAppKit
        // Quartz Y grows downward, AppKit Y grows upward
        let next = CGPoint(x: oldOrigin.x + dxQuartz, y: oldOrigin.y - dyQuartz)
        let screenBounds = currentScreenVisibleFrame(near: next)
        capsuleOriginAppKit = FocusGeometry.clampedOrigin(
            origin: next,
            size: capsulePanel.frame.size,
            within: screenBounds,
            margin: 8
        )
        let appliedDxQuartz = capsuleOriginAppKit.x - oldOrigin.x
        let appliedDyQuartz = -(capsuleOriginAppKit.y - oldOrigin.y)
        guard abs(appliedDxQuartz) > 0.01 || abs(appliedDyQuartz) > 0.01 else { return }

        capsulePanel.setFrameOrigin(capsuleOriginAppKit)

        // Update Quartz hit geometry using exact clamped delta so hit zones never drift at screen edges
        let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
        var updated = HUDGeometrySnapshot()
        updated.capsuleFrameQuartz = FocusGeometry.appKitToQuartz(rect: capsulePanel.frame, primaryScreenHeight: primaryHeight)
        updated.dragHandleQuartz = lastCapsuleDragRectQuartz.offsetBy(dx: appliedDxQuartz, dy: appliedDyQuartz)
        lastCapsuleDragRectQuartz = updated.dragHandleQuartz
        if drawerPanel.isVisible {
            updated.drawerFrameQuartz = FocusGeometry.appKitToQuartz(rect: drawerPanel.frame, primaryScreenHeight: primaryHeight)
        }
        if pinyinPanel.isVisible {
            updated.pinyinBarFrameQuartz = FocusGeometry.appKitToQuartz(rect: pinyinPanel.frame, primaryScreenHeight: primaryHeight)
        }
        lastHitZones = lastHitZones.map { zone in
            let isInDrawerOrPinyin = updated.drawerFrameQuartz.contains(zone.rectQuartz.origin)
                || updated.pinyinBarFrameQuartz.contains(zone.rectQuartz.origin)
            return HUDHitZone(
                rectQuartz: isInDrawerOrPinyin ? zone.rectQuartz : zone.rectQuartz.offsetBy(dx: appliedDxQuartz, dy: appliedDyQuartz),
                action: zone.action
            )
        }
        updated.hitZones = lastHitZones
        engine.updateHUDGeometry(updated)
    }

    private func currentScreenVisibleFrame(near point: CGPoint) -> CGRect {
        for screen in NSScreen.screens {
            if screen.frame.contains(point) {
                return screen.visibleFrame
            }
        }
        return NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    // MARK: - Deterministic AppKit Capsule Builder

    private func buildCapsuleView(
        lockedApp: RunningAppInfo,
        state: LockStateSnapshot,
        policy: LockPolicy,
        isDrawerExpanded: Bool,
        bgWindowCount: Int,
        notice: String?
    ) -> (CGSize, NSView, [(NSRect, HUDAction)], NSRect) {
        let hasNotice = (notice != nil && !(notice ?? "").isEmpty)
        let barHeight: CGFloat = 44
        let noticeHeight: CGFloat = hasNotice ? 24 : 0
        let totalHeight = barHeight + (hasNotice ? noticeHeight + 4 : 0)

        let isTargetingBG: Bool
        if case .backgroundApp = state.virtualKeyboardTarget { isTargetingBG = true } else { isTargetingBG = false }

        let lockTitle = truncate(lockedApp.name, maxChars: 12)
        let kbLabel = isTargetingBG ? "⌨ \(truncate(state.virtualKeyboardTarget.displayName, maxChars: 10))" : "⌨ 锁定目标"
        let drawerLabel = "后台(\(bgWindowCount))"
        let cnLabel = state.pinyinState.isEnabled ? "拼" : "EN"
        let modeLabel = policy.textDeliveryMode.shortLabel
        let unlockLabel = "解锁"

        // Compute deterministic horizontal segments
        let pad: CGFloat = 10
        let gap: CGFloat = 6
        var x: CGFloat = pad

        let dragSectionW: CGFloat = max(136, min(195, CGFloat(lockTitle.count) * 11 + 88))
        let dragRect = NSRect(x: x, y: totalHeight - barHeight + 5, width: dragSectionW, height: 34)
        x += dragSectionW + gap

        let kbW: CGFloat = max(84, CGFloat(kbLabel.count) * 9.5 + 22)
        let kbRect = NSRect(x: x, y: totalHeight - barHeight + 7, width: kbW, height: 30)
        x += kbW + gap

        let drawerW: CGFloat = 68
        let drawerRect = NSRect(x: x, y: totalHeight - barHeight + 7, width: drawerW, height: 30)
        x += drawerW + gap

        var zones: [(NSRect, HUDAction)] = [
            (kbRect, .toggleKeyboardToLocked),
            (drawerRect, .toggleDrawer)
        ]

        var cnRect: NSRect? = nil
        if policy.enableChineseBridge {
            let cnW: CGFloat = 34
            let r = NSRect(x: x, y: totalHeight - barHeight + 7, width: cnW, height: 30)
            cnRect = r
            zones.append((r, .toggleChineseBridge))
            x += cnW + gap
        }

        var modeRect: NSRect? = nil
        if isTargetingBG {
            let mW: CGFloat = 58
            let r = NSRect(x: x, y: totalHeight - barHeight + 7, width: mW, height: 30)
            modeRect = r
            zones.append((r, .cycleDeliveryMode))
            x += mW + gap
        }

        let unlockW: CGFloat = 54
        let unlockRect = NSRect(x: x, y: totalHeight - barHeight + 7, width: unlockW, height: 30)
        zones.append((unlockRect, .unlock))
        x += unlockW + pad

        let totalWidth = x
        let container = NSView(frame: NSRect(x: 0, y: 0, width: totalWidth, height: totalHeight))

        // Main pill backdrop
        let pillFrame = NSRect(x: 0, y: totalHeight - barHeight, width: totalWidth, height: barHeight)
        let pill = makeGlassSurface(frame: pillFrame, cornerRadius: barHeight / 2)
        container.addSubview(pill)

        // Drag section: green status dot + app icon + name + zero-loss tag
        let dot = NSView(frame: NSRect(x: dragRect.minX + 4, y: dragRect.midY - 4, width: 8, height: 8))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.layer?.backgroundColor = (state.statistics.unexpectedFocusLossCount == 0
            ? NSColor(calibratedRed: 0.16, green: 0.80, blue: 0.52, alpha: 1.0)
            : NSColor.systemOrange).cgColor
        container.addSubview(dot)

        let iconView = NSImageView(frame: NSRect(x: dragRect.minX + 17, y: dragRect.midY - 9, width: 18, height: 18))
        iconView.image = FocusTheme.appIcon(for: lockedApp)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        container.addSubview(iconView)

        let nameLabel = makeLabel(
            text: lockTitle,
            font: .systemFont(ofSize: 12.5, weight: .semibold),
            color: .white,
            frame: NSRect(x: dragRect.minX + 39, y: dragRect.midY - 8, width: dragRect.width - 78, height: 17)
        )
        container.addSubview(nameLabel)

        let zeroTag = makePillBadge(
            text: "\(state.statistics.unexpectedFocusLossCount)失焦",
            frame: NSRect(x: dragRect.maxX - 38, y: dragRect.midY - 9, width: 38, height: 18),
            bg: state.statistics.unexpectedFocusLossCount == 0
                ? NSColor(calibratedRed: 0.14, green: 0.65, blue: 0.44, alpha: 0.35)
                : NSColor.systemOrange.withAlphaComponent(0.35),
            textColor: state.statistics.unexpectedFocusLossCount == 0
                ? NSColor(calibratedRed: 0.48, green: 0.96, blue: 0.74, alpha: 1.0)
                : .systemYellow,
            fontSize: 10
        )
        container.addSubview(zeroTag)

        // Keyboard route pill
        container.addSubview(makePillBadge(
            text: kbLabel,
            frame: kbRect,
            bg: isTargetingBG
                ? NSColor(calibratedRed: 0.24, green: 0.52, blue: 0.98, alpha: 0.32)
                : NSColor.white.withAlphaComponent(0.11),
            textColor: isTargetingBG ? NSColor(calibratedRed: 0.72, green: 0.87, blue: 1.0, alpha: 1.0) : NSColor.white.withAlphaComponent(0.88),
            fontSize: 11.5
        ))

        // Background drawer pill
        container.addSubview(makePillBadge(
            text: drawerLabel,
            frame: drawerRect,
            bg: isDrawerExpanded
                ? NSColor.white.withAlphaComponent(0.24)
                : NSColor.white.withAlphaComponent(0.10),
            textColor: .white,
            fontSize: 11.5
        ))

        // Chinese bridge pill
        if let r = cnRect {
            container.addSubview(makePillBadge(
                text: cnLabel,
                frame: r,
                bg: state.pinyinState.isEnabled
                    ? NSColor(calibratedRed: 0.42, green: 0.36, blue: 0.96, alpha: 0.85)
                    : NSColor.white.withAlphaComponent(0.10),
                textColor: .white,
                fontSize: 12,
                weight: .semibold
            ))
        }

        // Delivery mode mini pill
        if let r = modeRect {
            container.addSubview(makePillBadge(
                text: modeLabel,
                frame: r,
                bg: NSColor.white.withAlphaComponent(0.10),
                textColor: NSColor.white.withAlphaComponent(0.82),
                fontSize: 10.5
            ))
        }

        // Unlock pill
        container.addSubview(makePillBadge(
            text: unlockLabel,
            frame: unlockRect,
            bg: NSColor(calibratedRed: 0.88, green: 0.27, blue: 0.30, alpha: 0.85),
            textColor: .white,
            fontSize: 11.5,
            weight: .semibold
        ))

        // Optional shield notice strip below main pill
        if let noticeText = notice, !noticeText.isEmpty {
            let nW = min(totalWidth, max(180, CGFloat(noticeText.count) * 12 + 32))
            let nRect = NSRect(x: (totalWidth - nW) / 2, y: 0, width: nW, height: noticeHeight)
            let nPill = makePillBadge(
                text: "🛡 \(noticeText)",
                frame: nRect,
                bg: NSColor(calibratedRed: 0.09, green: 0.14, blue: 0.18, alpha: 0.92),
                textColor: NSColor(calibratedRed: 0.56, green: 0.94, blue: 0.76, alpha: 1.0),
                fontSize: 11
            )
            container.addSubview(nPill)
        }

        return (CGSize(width: totalWidth, height: totalHeight), container, zones, dragRect)
    }

    // MARK: - Background Window Switcher Drawer

    private func buildDrawerView(
        windows: [BackgroundWindowInfo],
        currentTarget: VirtualKeyboardTarget
    ) -> (CGSize, NSView, [(NSRect, HUDAction)]) {
        let visibleList = Array(windows.prefix(8))
        let rowHeight: CGFloat = 32
        let headerHeight: CGFloat = 28
        let pad: CGFloat = 8
        let width: CGFloat = 340
        let rowsCount = max(1, visibleList.count)
        let totalHeight = headerHeight + CGFloat(rowsCount) * rowHeight + pad * 2

        let container = makeGlassSurface(frame: NSRect(x: 0, y: 0, width: width, height: totalHeight), cornerRadius: 14)
        var zones: [(NSRect, HUDAction)] = []

        let header = makeLabel(
            text: "无切焦抬升后台窗口（保持在锁定应用下方）",
            font: .systemFont(ofSize: 11, weight: .medium),
            color: NSColor.white.withAlphaComponent(0.65),
            frame: NSRect(x: 12, y: totalHeight - headerHeight - 2, width: width - 24, height: 18)
        )
        container.addSubview(header)

        if visibleList.isEmpty {
            let empty = makeLabel(
                text: "当前没有其他可见后台窗口",
                font: .systemFont(ofSize: 12, weight: .regular),
                color: NSColor.white.withAlphaComponent(0.70),
                frame: NSRect(x: 12, y: pad + 6, width: width - 24, height: 20)
            )
            container.addSubview(empty)
        } else {
            for (idx, win) in visibleList.enumerated() {
                let y = totalHeight - headerHeight - pad - CGFloat(idx + 1) * rowHeight
                let rowRect = NSRect(x: pad, y: y + 2, width: width - pad * 2, height: rowHeight - 4)
                let isSelected: Bool
                if case .backgroundApp(let pid, _, _) = currentTarget, pid == win.ownerPID {
                    isSelected = true
                } else {
                    isSelected = false
                }

                let rowView = makePillBadge(
                    text: "  \(truncate(win.displayLabel, maxChars: 28))",
                    frame: rowRect,
                    bg: isSelected
                        ? NSColor(calibratedRed: 0.24, green: 0.52, blue: 0.98, alpha: 0.42)
                        : NSColor.white.withAlphaComponent(0.07),
                    textColor: .white,
                    fontSize: 12,
                    alignment: .left
                )
                container.addSubview(rowView)
                zones.append((rowRect, .raiseBackgroundWindow(windowID: win.windowID, pid: win.ownerPID, ownerName: win.ownerName)))
            }
        }

        return (CGSize(width: width, height: totalHeight), container, zones)
    }

    // MARK: - Zero-Focus Chinese Pinyin Candidate Bar

    private func buildPinyinBarView(
        pinyinState: PinyinBridgeState,
        scheme: PinyinScheme,
        deliveryMode: TextDeliveryMode,
        targetName: String
    ) -> (CGSize, NSView, [(NSRect, HUDAction)]) {
        let pageItems = pinyinState.currentPageCandidates
        let width: CGFloat = 472
        let height: CGFloat = 66
        let container = makeGlassSurface(frame: NSRect(x: 0, y: 0, width: width, height: height), cornerRadius: 14)
        var zones: [(NSRect, HUDAction)] = []

        // Top row: segmented pinyin + target + scheme + page indicator
        let topLeft = makeLabel(
            text: "\(pinyinState.segmentedDisplay)",
            font: .monospacedSystemFont(ofSize: 13.5, weight: .semibold),
            color: NSColor(calibratedRed: 0.66, green: 0.82, blue: 1.0, alpha: 1.0),
            frame: NSRect(x: 14, y: 38, width: 220, height: 20)
        )
        container.addSubview(topLeft)

        let metaText = "\(scheme.shortLabel) → \(truncate(targetName, maxChars: 7)) · \(deliveryMode.shortLabel) · \(pinyinState.pageIndex + 1)/\(max(1, pinyinState.totalPages))"
        let topRight = makeLabel(
            text: metaText,
            font: .systemFont(ofSize: 10.5, weight: .medium),
            color: NSColor.white.withAlphaComponent(0.62),
            frame: NSRect(x: 224, y: 40, width: width - 238, height: 16),
            alignment: .right
        )
        container.addSubview(topRight)

        // Bottom row: candidates 1..5 + page arrows
        var x: CGFloat = 10
        let candY: CGFloat = 8
        let candH: CGFloat = 26

        for (i, cand) in pageItems.enumerated() {
            let label = "\(i + 1) \(cand.text)"
            let w = max(54, min(110, CGFloat(cand.text.count) * 15 + 30))
            if x + w > width - 64 { break }
            let r = NSRect(x: x, y: candY, width: w, height: candH)
            let isSel = (i == pinyinState.selectedIndex)
            container.addSubview(makePillBadge(
                text: label,
                frame: r,
                bg: isSel
                    ? NSColor(calibratedRed: 0.36, green: 0.44, blue: 0.96, alpha: 0.92)
                    : NSColor.white.withAlphaComponent(0.08),
                textColor: .white,
                fontSize: 13,
                weight: isSel ? .semibold : .regular
            ))
            zones.append((r, .selectPinyinCandidate(indexInPage: i)))
            x += w + 6
        }

        // Prev / Next page controls
        let prevRect = NSRect(x: width - 58, y: candY, width: 22, height: candH)
        let nextRect = NSRect(x: width - 32, y: candY, width: 22, height: candH)
        container.addSubview(makePillBadge(text: "‹", frame: prevRect, bg: NSColor.white.withAlphaComponent(0.10), textColor: .white, fontSize: 14))
        container.addSubview(makePillBadge(text: "›", frame: nextRect, bg: NSColor.white.withAlphaComponent(0.10), textColor: .white, fontSize: 14))
        zones.append((prevRect, .prevPinyinPage))
        zones.append((nextRect, .nextPinyinPage))

        return (CGSize(width: width, height: height), container, zones)
    }

    // MARK: - Primitive View Helpers

    private func makeGlassSurface(frame: NSRect, cornerRadius: CGFloat) -> NSView {
        let view = NSView(frame: frame)
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.backgroundColor = NSColor(calibratedRed: 0.09, green: 0.11, blue: 0.15, alpha: 0.90).cgColor
        view.layer?.borderWidth = 1.0
        view.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        view.layer?.masksToBounds = true
        return view
    }

    private func makeLabel(
        text: String,
        font: NSFont,
        color: NSColor,
        frame: NSRect,
        alignment: NSTextAlignment = .left
    ) -> NSTextField {
        let tf = NSTextField(labelWithString: text)
        tf.frame = frame
        tf.font = font
        tf.textColor = color
        tf.alignment = alignment
        tf.lineBreakMode = .byTruncatingTail
        return tf
    }

    private func makePillBadge(
        text: String,
        frame: NSRect,
        bg: NSColor,
        textColor: NSColor,
        fontSize: CGFloat,
        weight: NSFont.Weight = .medium,
        alignment: NSTextAlignment = .center
    ) -> NSView {
        let box = NSView(frame: frame)
        box.wantsLayer = true
        box.layer?.cornerRadius = min(frame.height / 2, 10)
        box.layer?.backgroundColor = bg.cgColor
        let tf = makeLabel(
            text: text,
            font: .systemFont(ofSize: fontSize, weight: weight),
            color: textColor,
            frame: NSRect(x: 4, y: (frame.height - (fontSize + 4)) / 2, width: frame.width - 8, height: fontSize + 5),
            alignment: alignment
        )
        box.addSubview(tf)
        return box
    }

    private func truncate(_ s: String, maxChars: Int) -> String {
        if s.count <= maxChars { return s }
        return String(s.prefix(maxChars - 1)) + "…"
    }
}
