import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate?

    let store = AppStore.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()

        let menuBar = MenuBarController.shared
        let clipboard = ClipboardWindowController.shared
        let notes = NotesWindowController.shared
        let launcher = LauncherWindowController.shared
        let command = CommandModeController.shared
        let settings = SettingsWindowController.shared
        let shelf = FileShelfController.shared

        // Menu bar panel actions
        menuBar.onShowClipboard = { clipboard.show() }
        menuBar.onShowNotes = { notes.show() }
        menuBar.onShowLauncher = { launcher.show() }
        menuBar.onShowCommandMode = { self.toggleCommandMode() }
        menuBar.onShowSettings = { settings.show() }
        menuBar.onShowShelf = { shelf.show() }

        // Command Mode actions
        command.onShowPanel = { menuBar.showPanel() }
        command.onShowLauncher = { launcher.show() }
        command.onShowClipboard = { clipboard.show() }
        command.onShowNotes = { notes.show() }
        command.onShowSettings = { settings.show() }
        command.onToggleTuck = { AppStore.shared.tuckEnabled.toggle() }

        // Launcher quick links
        launcher.onShowClipboard = { clipboard.show() }
        launcher.onShowNotes = { notes.show() }
        launcher.onShowPanel = { menuBar.showPanel() }
        launcher.onShowShelf = { shelf.show() }

        // Global leader hotkey (⌥⌘ Space by default, configurable in Settings)
        HotKeyManager.shared.onLeader = { [weak self] in self?.toggleCommandMode() }
        HotKeyManager.shared.registerLeaderHotKey()
        if HotKeyManager.shared.registrationFailed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                HUD.shared.show("引导键 \(HotKeyManager.leaderLabel) 被其他软件占用，请到设置里换一个")
            }
        }

        // Shake the pointer while dragging to summon the file shelf.
        ShakeMonitor.shared.onShake = {
            if !FileShelfController.shared.isVisible {
                FileShelfController.shared.show()
            }
        }
        ShakeMonitor.shared.start()

        menuBar.setup()
        ClipboardMonitor.shared.start()

        if CommandLine.arguments.contains("--tuck") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                AppStore.shared.tuckEnabled = true
            }
        }
        // Debug / screenshot helper: `--open panel|clipboard|notes|launcher|command|settings`
        if let idx = CommandLine.arguments.firstIndex(of: "--open"),
           CommandLine.arguments.count > idx + 1 {
            let target = CommandLine.arguments[idx + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                guard let self else { return }
                _ = self
                switch target {
                case "panel": menuBar.showPanel()
                case "clipboard": clipboard.show()
                case "notes": notes.show()
                case "launcher": launcher.show()
                case "command": command.show()
                case "settings": settings.show()
                case "shelf": shelf.show()
                default: break
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        NotesWindowController.shared.flushSaveNow()
        TuckSession.shared.cancel()
        TuckEngine.shared.deactivate()
    }

    func toggleCommandMode() {
        let command = CommandModeController.shared
        if command.isVisible {
            command.hide()
            return
        }
        MenuBarController.shared.closePanel()
        ClipboardWindowController.shared.hide()
        LauncherWindowController.shared.hide()
        command.show()
    }

    // MARK: - Main menu (enables ⌘C / ⌘V / ⌘A inside our text fields)

    private func setupMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 TuckBar", action: nil, keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 TuckBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: Selector(("cut:")), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: Selector(("copy:")), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: Selector(("paste:")), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: Selector(("selectAll:")), keyEquivalent: "a")
        editItem.submenu = editMenu

        NSApp.mainMenu = main
    }
}