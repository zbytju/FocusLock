import Foundation
import AppKit
import Combine
import FocusLockCore

@MainActor
final class FocusLockViewModel: ObservableObject {
    @Published var permissions: PermissionStatus = PermissionChecker.check()
    @Published var runningApps: [RunningAppInfo] = []
    @Published var selectedAppPID: pid_t? = nil
    @Published var searchQuery: String = ""
    @Published var policy: LockPolicy = FocusLockViewModel.loadPolicy()
    @Published var lockState: LockStateSnapshot = LockStateSnapshot()
    @Published var backgroundWindows: [BackgroundWindowInfo] = []
    @Published var auditLogs: [AuditEntry] = []
    @Published var errorMessage: String? = nil
    @Published var isDrawerExpanded: Bool = false
    @Published var hideToMenuBarOnClose: Bool = true
    @Published var activeTab: ConsoleTab = .policy

    enum ConsoleTab: String, CaseIterable, Identifiable {
        case policy = "拦截与输入策略"
        case monitor = "实时监控与日志"
        var id: String { rawValue }
    }

    let engine: FocusLockEngine
    var onRequestHideMainWindow: (() -> Void)?
    var onRequestShowMainWindow: (() -> Void)?
    var onSyncHUD: (() -> Void)?

    private var refreshTimer: Timer?
    private static let policyKey = "FocusLock.LockPolicy.v1"

    init() {
        self.engine = FocusLockEngine()
        bindEngine()
        refreshPermissionsAndApps()
        startPollingTimer()
        appendAudit(.info, "FocusLock 已就绪，离线拼音词库已加载 \(engine.pinyinEngine.loadedEntryCount) 条词条")
    }

    var filteredApps: [RunningAppInfo] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return runningApps }
        return runningApps.filter {
            $0.name.lowercased().contains(q) || $0.bundleIdentifier.lowercased().contains(q)
        }
    }

    var selectedApp: RunningAppInfo? {
        if let pid = selectedAppPID, let match = runningApps.first(where: { $0.pid == pid }) {
            return match
        }
        return runningApps.first
    }

    var lexiconCount: Int {
        engine.pinyinEngine.loadedEntryCount
    }

    private func bindEngine() {
        engine.onStateChanged = { [weak self] snap in
            Task { @MainActor in
                guard let self else { return }
                self.lockState = snap
                if snap.isLocked {
                    self.refreshBackgroundWindows()
                } else {
                    self.isDrawerExpanded = false
                }
                self.onSyncHUD?()
            }
        }

        engine.onAuditEntry = { [weak self] entry in
            Task { @MainActor in
                self?.appendAuditEntry(entry)
            }
        }

        engine.onHUDAction = { [weak self] action in
            Task { @MainActor in
                guard let self else { return }
                switch action {
                case .toggleDrawer:
                    self.isDrawerExpanded.toggle()
                    if self.isDrawerExpanded {
                        self.refreshBackgroundWindows()
                    }
                    self.onSyncHUD?()
                case .raiseBackgroundWindow:
                    self.isDrawerExpanded = false
                    self.refreshBackgroundWindows()
                    self.onSyncHUD?()
                case .cycleDeliveryMode:
                    self.policy.textDeliveryMode = self.nextDeliveryMode(after: self.policy.textDeliveryMode)
                    self.savePolicy()
                    self.onSyncHUD?()
                default:
                    self.onSyncHUD?()
                }
            }
        }

        engine.onUnlocked = { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isDrawerExpanded = false
                self.refreshPermissionsAndApps()
                self.onSyncHUD?()
                self.onRequestShowMainWindow?()
            }
        }
    }

    private func nextDeliveryMode(after mode: TextDeliveryMode) -> TextDeliveryMode {
        let all = TextDeliveryMode.allCases
        let idx = all.firstIndex(of: mode) ?? 0
        return all[(idx + 1) % all.count]
    }

    private func startPollingTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.lockState.isLocked {
                    if self.isDrawerExpanded {
                        self.refreshBackgroundWindows()
                        self.onSyncHUD?()
                    }
                } else {
                    self.refreshPermissionsAndApps()
                }
            }
        }
    }

    func refreshPermissionsAndApps() {
        permissions = PermissionChecker.check()
        runningApps = WindowCatalog.runningApps()
        if let pid = selectedAppPID, !runningApps.contains(where: { $0.pid == pid }) {
            selectedAppPID = runningApps.first?.pid
        } else if selectedAppPID == nil {
            selectedAppPID = runningApps.first?.pid
        }
    }

    func refreshBackgroundWindows() {
        guard let lockedPID = lockState.lockedApp?.pid else {
            backgroundWindows = []
            return
        }
        backgroundWindows = WindowCatalog.onScreenAppWindows(excludingAdditionalPID: lockedPID)
    }

    func updatePolicy(_ mutate: (inout LockPolicy) -> Void) {
        mutate(&policy)
        savePolicy()
        engine.updatePolicy(policy)
        onSyncHUD?()
    }

    func requestAccessibility() {
        PermissionChecker.requestAccessibilityPrompt()
        PermissionChecker.openAccessibilitySettings()
        refreshPermissionsAndApps()
    }

    func requestInputMonitoring() {
        PermissionChecker.requestInputMonitoringPrompt()
        PermissionChecker.openInputMonitoringSettings()
        refreshPermissionsAndApps()
    }

    func relaunchApp() {
        let bundleURL = Bundle.main.bundleURL
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { _, _ in
            Task { @MainActor in
                NSApp.terminate(nil)
            }
        }
    }

    func lockSelectedApp() {
        guard let target = selectedApp else {
            errorMessage = "请先选择一个正在运行的应用程序。"
            return
        }
        lock(app: target)
    }

    func lock(app: RunningAppInfo) {
        errorMessage = nil
        permissions = PermissionChecker.check()
        guard permissions.accessibilityGranted else {
            errorMessage = "请先授予 FocusLock「辅助功能」权限，再开启焦点锁定。"
            return
        }
        // Hide FocusLock's main window BEFORE activating the target app so zero focus bounces back
        onRequestHideMainWindow?()
        engine.engageLock(targetApp: app, policy: policy) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success:
                    self.refreshBackgroundWindows()
                    self.onSyncHUD?()
                case .failure(let err):
                    self.errorMessage = err.localizedDescription
                    self.onRequestShowMainWindow?()
                }
            }
        }
    }

    func unlock(reason: String = "用户手动解锁") {
        engine.disengageLock(reason: reason)
    }

    func clearLogs() {
        auditLogs.removeAll()
    }

    func shutdown() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        if lockState.isLocked {
            engine.disengageLock(reason: "应用退出自动解锁")
        }
    }

    private func appendAudit(_ level: AuditLevel, _ message: String) {
        appendAuditEntry(AuditEntry(level: level, message: message))
    }

    private func appendAuditEntry(_ entry: AuditEntry) {
        auditLogs.insert(entry, at: 0)
        if auditLogs.count > 200 {
            auditLogs.removeLast(auditLogs.count - 200)
        }
    }

    private func savePolicy() {
        if let data = try? JSONEncoder().encode(policy) {
            UserDefaults.standard.set(data, forKey: Self.policyKey)
        }
    }

    private static func loadPolicy() -> LockPolicy {
        if let data = UserDefaults.standard.data(forKey: policyKey),
           let decoded = try? JSONDecoder().decode(LockPolicy.self, from: data) {
            return decoded
        }
        return LockPolicy()
    }
}
