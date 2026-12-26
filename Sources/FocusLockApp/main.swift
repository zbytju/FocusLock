import AppKit
import SwiftUI
import FocusLockCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var viewModel: FocusLockViewModel!
    private var hudController: FloatingCapsuleHUDController!
    private var mainWindow: NSWindow?
    private var statusItem: NSStatusItem!
    private var contextMenu: NSMenu!
    private var isQuitting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        viewModel = FocusLockViewModel()
        hudController = FloatingCapsuleHUDController(engine: viewModel.engine)

        viewModel.onRequestHideMainWindow = { [weak self] in
            self?.mainWindow?.orderOut(nil)
            // Switch to accessory policy while locked so FocusLock doesn't appear in Cmd+Tab/Dock switcher
            NSApp.setActivationPolicy(.accessory)
            self?.updateStatusIcon(locked: true)
        }

        viewModel.onRequestShowMainWindow = { [weak self] in
            self?.updateStatusIcon(locked: false)
            self?.showMainWindow()
        }

        viewModel.onSyncHUD = { [weak self] in
            guard let self else { return }
            self.updateStatusIcon(locked: self.viewModel.lockState.isLocked)
            self.hudController.sync(
                state: self.viewModel.lockState,
                policy: self.viewModel.policy,
                backgroundWindows: self.viewModel.backgroundWindows,
                isDrawerExpanded: self.viewModel.isDrawerExpanded
            )
        }

        setupStatusBar()
        setupMainWindow()
        showMainWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if viewModel.lockState.isLocked {
            return false
        }
        showMainWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        hudController.hideAll()
        viewModel.shutdown()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if !isQuitting && viewModel.hideToMenuBarOnClose {
            sender.orderOut(nil)
            return false
        }
        return true
    }

    private func setupMainWindow() {
        let rootView = DashboardView(vm: viewModel)
        let hosting = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: hosting)
        window.title = "FocusLock — 焦点锁控制台"
        window.setContentSize(NSSize(width: 960, height: 660))
        window.minSize = NSSize(width: 880, height: 600)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.center()
        window.delegate = self
        window.isReleasedWhenClosed = false
        self.mainWindow = window
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.toolTip = "FocusLock 焦点锁（左键打开控制台 / 右键快捷菜单）"
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateStatusIcon(locked: false)

        contextMenu = NSMenu()
        contextMenu.delegate = self
        contextMenu.addItem(NSMenuItem(title: "打开 FocusLock 控制台", action: #selector(openMainWindowAction), keyEquivalent: "o"))
        contextMenu.addItem(NSMenuItem(title: "锁定当前选中应用", action: #selector(quickLockAction), keyEquivalent: "l"))
        contextMenu.addItem(NSMenuItem(title: "刷新运行中应用", action: #selector(refreshAction), keyEquivalent: "r"))
        contextMenu.addItem(.separator())
        contextMenu.addItem(NSMenuItem(title: "退出 FocusLock", action: #selector(quitAction), keyEquivalent: "q"))
    }

    private func updateStatusIcon(locked: Bool) {
        guard let button = statusItem?.button else { return }
        let symbolName = locked ? "lock.shield.fill" : "scope"
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "FocusLock")
            ?? NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "FocusLock")
        img?.isTemplate = true
        button.image = img
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        // While locked, never open a focus-stealing menu or window; unlock safely instead.
        if viewModel.lockState.isLocked {
            viewModel.unlock(reason: "菜单栏图标点击解锁")
            return
        }
        guard let event = NSApp.currentEvent else {
            showMainWindow()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            statusItem.menu = contextMenu
            sender.performClick(nil)
        } else {
            showMainWindow()
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem.menu = nil
    }

    func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        if mainWindow == nil {
            setupMainWindow()
        }
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openMainWindowAction() { showMainWindow() }
    @objc private func quickLockAction() { viewModel.lockSelectedApp() }
    @objc private func refreshAction() { viewModel.refreshPermissionsAndApps() }
    @objc private func quitAction() {
        isQuitting = true
        NSApp.terminate(nil)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}
