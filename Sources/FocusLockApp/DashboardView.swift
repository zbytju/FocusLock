import SwiftUI
import AppKit
import FocusLockCore

struct DashboardView: View {
    @ObservedObject var vm: FocusLockViewModel

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            if !vm.permissions.allReady {
                permissionBanner
                Divider()
            }
            if let err = vm.errorMessage {
                errorBanner(err)
                Divider()
            }
            HStack(spacing: 0) {
                appPickerColumn
                    .frame(width: 310)
                Divider()
                rightControlColumn
            }
        }
        .background(FocusTheme.windowBackground)
        .frame(minWidth: 880, minHeight: 600)
    }

    // MARK: - Top Hero Header

    private var headerBar: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: vm.lockState.isLocked
                                ? [FocusTheme.emerald, Color(red: 0.08, green: 0.56, blue: 0.42)]
                                : [FocusTheme.accent, FocusTheme.indigo],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 40, height: 40)
                Image(systemName: vm.lockState.isLocked ? "lock.shield.fill" : "scope")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("FocusLock 焦点锁")
                        .font(.system(size: 16, weight: .bold))
                    statusBadge
                }
                Text("锁定单一应用为系统唯一前台焦点，后台交互零切焦穿透 · 紧急解锁 ⌃⌥⌘L 或连按 3 次右 Option")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }

            Spacer()

            HStack(spacing: 8) {
                permissionChip(title: "辅助功能", granted: vm.permissions.accessibilityGranted) {
                    vm.requestAccessibility()
                }
                permissionChip(title: "输入监控", granted: vm.permissions.inputMonitoringGranted) {
                    vm.requestInputMonitoring()
                }
                Button(action: { vm.refreshPermissionsAndApps() }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .help("刷新运行中应用与权限状态")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
    }

    private var statusBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(vm.lockState.isLocked ? FocusTheme.emerald : Color.secondary.opacity(0.6))
                .frame(width: 7, height: 7)
            Text(vm.lockState.isLocked ? "焦点已锁定（\(vm.lockState.statistics.unexpectedFocusLossCount) 次失焦）" : "待机就绪")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(vm.lockState.isLocked ? FocusTheme.emerald : .secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(vm.lockState.isLocked ? FocusTheme.emerald.opacity(0.14) : Color.secondary.opacity(0.10))
        )
    }

    private func permissionChip(title: String, granted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundColor(granted ? FocusTheme.emerald : FocusTheme.amber)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill((granted ? FocusTheme.emerald : FocusTheme.amber).opacity(0.12))
            )
        }
        .buttonStyle(.plain)
    }

    private var permissionBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.raised.fill")
                .foregroundColor(FocusTheme.amber)
                .font(.system(size: 15))
            VStack(alignment: .leading, spacing: 2) {
                Text("开启零切焦事件拦截需要授权 macOS 系统权限")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("请在「系统设置 → 隐私与安全性」中勾选 FocusLock 的“辅助功能”与“输入监控”；开启输入监控后点击右侧「重启生效」即可。")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }
            Spacer()
            if !vm.permissions.accessibilityGranted {
                Button("授权辅助功能") { vm.requestAccessibility() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            if !vm.permissions.inputMonitoringGranted {
                Button("授权输入监控") { vm.requestInputMonitoring() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            Button("重启生效") { vm.relaunchApp() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(FocusTheme.amber.opacity(0.08))
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "xmark.octagon.fill")
                .foregroundColor(FocusTheme.coral)
            Text(message)
                .font(.system(size: 12))
                .foregroundColor(.primary)
            Spacer()
            Button("关闭") { vm.errorMessage = nil }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(FocusTheme.coral.opacity(0.10))
    }

    // MARK: - Left Column: Running App Picker

    private var appPickerColumn: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("选择锁定目标")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("\(vm.filteredApps.count) 个应用")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                        .font(.system(size: 12))
                    TextField("搜索运行中的应用…", text: $vm.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                    if !vm.searchQuery.isEmpty {
                        Button(action: { vm.searchQuery = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(FocusTheme.cardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(FocusTheme.subtleBorder, lineWidth: 1)
                        )
                )
            }
            .padding(14)

            Divider()

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(vm.filteredApps) { app in
                        appRow(app)
                    }
                }
                .padding(10)
            }

            Divider()

            VStack(spacing: 8) {
                if vm.lockState.isLocked {
                    Button(action: { vm.unlock(reason: "控制台按钮解锁") }) {
                        HStack(spacing: 6) {
                            Image(systemName: "lock.open.fill")
                            Text("立即解除焦点锁定")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(FocusTheme.coral)
                } else {
                    Button(action: { vm.lockSelectedApp() }) {
                        HStack(spacing: 6) {
                            Image(systemName: "lock.fill")
                            Text(vm.selectedApp.map { "锁定「\($0.name)」为唯一焦点" } ?? "锁定为唯一焦点")
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(FocusTheme.accent)
                    .disabled(vm.selectedApp == nil)
                }

                Text("锁定后控制台会自动隐藏，屏幕顶部出现不抢焦悬浮胶囊")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(14)
        }
    }

    private func appRow(_ app: RunningAppInfo) -> some View {
        let isSelected = (vm.selectedApp?.pid == app.pid)
        return Button(action: { vm.selectedAppPID = app.pid }) {
            HStack(spacing: 10) {
                Image(nsImage: FocusTheme.appIcon(for: app))
                    .resizable()
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(app.name)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        if app.isFrontmost {
                            Text("当前前台")
                                .font(.system(size: 9.5, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(FocusTheme.emerald.opacity(0.16)))
                                .foregroundColor(FocusTheme.emerald)
                        }
                    }
                    Text("PID \(app.pid) · \(app.windowCount) 个可见窗口")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(FocusTheme.accent)
                        .font(.system(size: 15))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? FocusTheme.accent.opacity(0.14) : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(isSelected ? FocusTheme.accent.opacity(0.45) : Color.clear, lineWidth: 1)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Right Column: Policy & Monitor

    private var rightControlColumn: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $vm.activeTab) {
                    ForEach(FocusLockViewModel.ConsoleTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 300)

                Spacer()

                HStack(spacing: 12) {
                    shortcutPill(keys: "⌃⌥⌘L", label: "紧急解锁")
                    shortcutPill(keys: "⌃⌥Space", label: "中文桥接")
                    shortcutPill(keys: "⌃⌥Tab", label: "切后台窗")
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            Divider()

            ScrollView {
                if vm.activeTab == .policy {
                    policyContent
                        .padding(18)
                } else {
                    monitorContent
                        .padding(18)
                }
            }
        }
    }

    private func shortcutPill(keys: String, label: String) -> some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.14)))
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
    }

    private var policyContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionCard(title: "零切焦屏障（主动拦截所有可能抢焦的操作）", icon: "shield.lefthalf.filled") {
                VStack(spacing: 10) {
                    policyToggle(
                        title: "拦截 Cmd+Tab 应用切换",
                        subtitle: "防止快捷键弹出系统应用切换器导致目标软件失焦",
                        value: vm.policy.blockCmdTab
                    ) { v in vm.updatePolicy { $0.blockCmdTab = v } }

                    Divider()

                    policyToggle(
                        title: "拦截 Dock 栏与桌面空白点击",
                        subtitle: "点击程序坞图标或桌面空白时直接吞掉，避免激活 Finder 或其他 App",
                        value: vm.policy.blockDockClicks
                    ) { v in vm.updatePolicy { $0.blockDockClicks = v } }

                    Divider()

                    policyToggle(
                        title: "拦截顶部菜单栏与系统浮层点击",
                        subtitle: "阻止误点通知中心、控制中心或菜单栏进入 MenuTracking 导致失焦",
                        value: vm.policy.blockMenuBarClicks && vm.policy.blockSystemOverlays
                    ) { v in
                        vm.updatePolicy {
                            $0.blockMenuBarClicks = v
                            $0.blockSystemOverlays = v
                        }
                    }

                    Divider()

                    policyToggle(
                        title: "拦截 Spotlight (Cmd+Space) 与空间/调度中心切换",
                        subtitle: "阻止聚焦搜索与 Control+方向键切走当前桌面空间",
                        value: vm.policy.blockSpotlight && vm.policy.blockSpacesSwitch
                    ) { v in
                        vm.updatePolicy {
                            $0.blockSpotlight = v
                            $0.blockSpacesSwitch = v
                        }
                    }

                    Divider()

                    policyToggle(
                        title: "保护锁定应用不被误隐藏 / 最小化 / 退出",
                        subtitle: "当虚拟键盘位于锁定应用时，拦截 Cmd+H / Cmd+M / Cmd+Q",
                        value: vm.policy.blockHideAndMinimizeLockedApp && vm.policy.blockQuitLockedApp
                    ) { v in
                        vm.updatePolicy {
                            $0.blockHideAndMinimizeLockedApp = v
                            $0.blockQuitLockedApp = v
                        }
                    }

                    Divider()

                    policyToggle(
                        title: "外部程序强行抢焦看门狗兜底",
                        subtitle: "若系统升级弹窗等绕过输入事件直接抢占焦点，立即记录并瞬时拉回锁定应用",
                        value: vm.policy.watchdogRestoreFocus
                    ) { v in vm.updatePolicy { $0.watchdogRestoreFocus = v } }
                }
            }

            sectionCard(title: "零切焦中文输入桥与后台投递引擎", icon: "character.bubble.fill") {
                VStack(alignment: .leading, spacing: 12) {
                    policyToggle(
                        title: "启用内置离线中文拼音桥接（已载入 \(vm.lexiconCount) 条词库）",
                        subtitle: "在悬浮不抢焦候选条中选词直投后台窗口，避免 macOS 系统输入法在非前台窗口无法空格/数字上屏的问题",
                        value: vm.policy.enableChineseBridge
                    ) { v in vm.updatePolicy { $0.enableChineseBridge = v } }

                    Divider()

                    policyToggle(
                        title: "自动跟随系统中文输入法（推荐）",
                        subtitle: "系统当前为中文输入法时自动接管后台中文打字；支持 CapsLock / 单击 Shift / ⌃⌥Space 随时切换中英",
                        value: vm.policy.autoFollowSystemChineseIME
                    ) { v in vm.updatePolicy { $0.autoFollowSystemChineseIME = v } }

                    Divider()

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("拼音 / 双拼方案")
                                .font(.system(size: 12.5, weight: .medium))
                            Text("默认自动识别系统当前全拼或双拼布局（支持小鹤、自然码、微软、搜狗、智能ABC、紫光）")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Picker("", selection: Binding(
                            get: { vm.policy.pinyinScheme },
                            set: { newScheme in vm.updatePolicy { $0.pinyinScheme = newScheme } }
                        )) {
                            ForEach(PinyinScheme.allCases) { scheme in
                                Text(scheme.displayName).tag(scheme)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 210)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("后台文本投递策略（可在锁定态悬浮胶囊一键切换）")
                            .font(.system(size: 12.5, weight: .semibold))

                        Picker("", selection: Binding(
                            get: { vm.policy.textDeliveryMode },
                            set: { newMode in vm.updatePolicy { $0.textDeliveryMode = newMode } }
                        )) {
                            ForEach(TextDeliveryMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.radioGroup)
                        .font(.system(size: 12))

                        Text(vm.policy.textDeliveryMode.detail)
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                            .padding(.top, 2)
                    }
                }
            }

            sectionCard(title: "悬浮胶囊与紧急逃生", icon: "capsule.portrait.fill") {
                VStack(spacing: 10) {
                    policyToggle(
                        title: "连按三次右 Option 键紧急解锁",
                        subtitle: "除 ⌃⌥⌘L 与胶囊按钮外，提供无需记忆字母的硬件级快速逃生通道",
                        value: vm.policy.tripleRightOptionUnlock
                    ) { v in vm.updatePolicy { $0.tripleRightOptionUnlock = v } }

                    Divider()

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("悬浮胶囊不透明度")
                                .font(.system(size: 12.5, weight: .medium))
                            Text("可随时拖拽胶囊左侧应用名称区域调整屏幕位置")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Slider(
                            value: Binding(
                                get: { vm.policy.capsuleOpacity },
                                set: { v in vm.updatePolicy { $0.capsuleOpacity = v } }
                            ),
                            in: 0.60...1.0,
                            step: 0.02
                        )
                        .frame(width: 150)
                        Text("\(Int(vm.policy.capsuleOpacity * 100))%")
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(width: 38, alignment: .trailing)
                    }
                }
            }
        }
    }

    private var monitorContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 12),
                GridItem(.flexible(), spacing: 12),
                GridItem(.flexible(), spacing: 12),
                GridItem(.flexible(), spacing: 12)
            ], spacing: 12) {
                metricCard(
                    title: "意外失焦次数",
                    value: "\(vm.lockState.statistics.unexpectedFocusLossCount)",
                    accent: vm.lockState.statistics.unexpectedFocusLossCount == 0 ? FocusTheme.emerald : FocusTheme.amber
                )
                metricCard(
                    title: "后台鼠标转发",
                    value: "\(vm.lockState.statistics.interceptedMouseEvents)",
                    accent: FocusTheme.accent
                )
                metricCard(
                    title: "后台键盘/中文",
                    value: "\(vm.lockState.statistics.forwardedKeyEvents + vm.lockState.statistics.committedChineseSegments)",
                    accent: FocusTheme.indigo
                )
                metricCard(
                    title: "拦截切焦动作",
                    value: "\(vm.lockState.statistics.blockedFocusStealActions)",
                    accent: FocusTheme.emerald
                )
            }

            sectionCard(title: "如何验证“真正零切焦”", icon: "checkmark.seal.fill") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. 将目标软件（如浏览器、文档或播放器）摆在主区，把另一个后台软件（如备忘录或终端）露出一侧。")
                    Text("2. 选中目标软件并点击左下角「锁定为唯一焦点」，此时屏幕顶部菜单栏始终属于目标软件。")
                    Text("3. 直接点击、滚动后台软件，甚至按 ⌃⌥Space 打开中文拼音桥打字——观察目标软件的标题栏/红黄绿灯始终保持高亮激活态，且胶囊上显示「0失焦」。")
                    Text("4. 若打开了多个后台软件，点击胶囊「后台(N)」或按 ⌃⌥Tab 即可无切焦把目标后台窗口抬到其他后台窗口前方，同时保持在锁定应用之下。")
                }
                .font(.system(size: 12))
                .foregroundColor(.secondary)
            }

            sectionCard(title: "事件审计日志（隐私保护：绝不记录任何输入文本）", icon: "list.bullet.rectangle") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("最近 \(vm.auditLogs.count) 条系统级事件")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                        Spacer()
                        Button("清空日志") { vm.clearLogs() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }

                    if vm.auditLogs.isEmpty {
                        Text("暂无日志记录")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .padding(.vertical, 16)
                            .frame(maxWidth: .infinity)
                    } else {
                        VStack(spacing: 5) {
                            ForEach(vm.auditLogs.prefix(40)) { entry in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(Self.timeFormatter.string(from: entry.timestamp))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundColor(.secondary)
                                    Circle()
                                        .fill(color(for: entry.level))
                                        .frame(width: 6, height: 6)
                                        .padding(.top, 5)
                                    Text(entry.message)
                                        .font(.system(size: 12))
                                        .foregroundColor(.primary)
                                    Spacer()
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
            }
        }
    }

    private func sectionCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(FocusTheme.accent)
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(FocusTheme.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(FocusTheme.subtleBorder, lineWidth: 1)
                )
        )
    }

    private func policyToggle(title: String, subtitle: String, value: Bool, onChange: @escaping (Bool) -> Void) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { value }, set: onChange))
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private func metricCard(title: String, value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundColor(accent)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(FocusTheme.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(FocusTheme.subtleBorder, lineWidth: 1)
                )
        )
    }

    private func color(for level: AuditLevel) -> Color {
        switch level {
        case .info: return FocusTheme.accent
        case .shield: return FocusTheme.emerald
        case .warning: return FocusTheme.amber
        case .error: return FocusTheme.coral
        }
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()
}
