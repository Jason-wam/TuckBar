import AppKit

/// The main menu bar panel: favorite & collected menu bar apps, search, tuck toggle.
final class MenuBarController: NSObject, NSWindowDelegate, NSSearchFieldDelegate {
    static let shared = MenuBarController()
    private let store = AppStore.shared
    private let W: CGFloat = 400
    private let H: CGFloat = 540
    private var renderedGroupingKey = ""

    var onShowClipboard: (() -> Void)?
    var onShowNotes: (() -> Void)?
    var onShowLauncher: (() -> Void)?
    var onShowCommandMode: (() -> Void)?
    var onShowSettings: (() -> Void)?
    var onShowShelf: (() -> Void)?

    private var statusItem: NSStatusItem?
    private var spacerItem: NSStatusItem?
    private var panel: KeyPanel!
    private var root: RoundedRootView!
    private var searchField: NSSearchField!
    private var scrollView: NSScrollView!
    private var docView: FlippedView!
    private var tuckSwitch: NSSwitch!
    private var headerLabel: NSTextField!
    private var subtitleLabel: NSTextField!
    private var footer: FooterView!
    private var commandButton: LBButton!
    private var tuckSelectButton: LBButton!

    private var editMode = false
    private var suppressHide = false
    private var trustPollTimer: Timer?
    private var lastTrustState = false
    private var lastResignTime: Date = .distantPast
    private var ignoreResignUntil: Date = .distantPast
    private var observers: [NSObjectProtocol] = []

    // MARK: - Setup

    func setup() {
        createStatusItem()
        buildPanel()
        // Remember which system widgets exist before any restriction hides them.
        MenuBarCatalog.prime()
        TuckSession.shared.onRestoreRequested = { [weak self] in self?.applyTuck() }
        applyTuck()

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .tuckDidChange, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.applyTuck()
            self.tuckSwitch.state = self.store.tuckEnabled ? .on : .off
            self.refreshPanelAfterLayout()
        })
        observers.append(nc.addObserver(forName: .favoritesDidChange, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            // 常用 changes which icons stay in the bar while 顶栏收纳 is on.
            if self.store.tuckEnabled { self.applyTuck() }
            self.refreshPanelAfterLayout()
        })
        observers.append(nc.addObserver(forName: .tuckRulesDidChange, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.store.tuckEnabled { self.applyTuck() }
            self.refreshPanelAfterLayout()
        })
        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.panel?.clampToScreen()
        })

        // Keep the catalog in sync when menu bar apps come and go.
        let wc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(wc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.menuBarAppsChanged()
            })
        }
    }

    /// Reloads the visible panel now and keeps watching while the system finishes re-laying
    /// out the menu bar (hiding / restoring several items takes a while), so the
    /// "actually visible" grouping catches up with a fresh restriction.
    private func refreshPanelAfterLayout() {
        guard panel?.isVisible == true else { return }
        reloadData(rescan: false)
        pollPanelLayout(remaining: 6)
    }

    private func pollPanelLayout(remaining: Int) {
        guard remaining > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.panel?.isVisible == true else { return }
            if self.groupingKey() != self.renderedGroupingKey {
                self.reloadData(rescan: false)
            }
            self.pollPanelLayout(remaining: remaining - 1)
        }
    }

    /// Signature of which catalog items currently sit in 常用 vs 收纳.
    private func groupingKey() -> String {
        let items = MenuBarCatalog.scan()
        let restricted = store.tuckEnabled && TuckEngine.shared.isAvailable && TuckEngine.shared.hasActiveRestriction
        var staying: [String] = []
        var tucked: [String] = []
        for item in items {
            let stays = store.staysInBarWhenTucked(item) && (!restricted || MenuBarCatalog.isVisible(item))
            if stays { staying.append(item.bundleID) } else { tucked.append(item.bundleID) }
        }
        return staying.joined(separator: ",") + "|" + tucked.joined(separator: ",")
    }

    private func menuBarAppsChanged() {
        AppScanner.shared.refreshRunning()
        if store.tuckEnabled, !TuckSession.shared.isSuspended { applyTuck() }
        refreshPanelAfterLayout()
        TuckSelectionWindowController.shared.refreshIfVisible()
    }

    private func createStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = item.button {
            let icon = Brand.statusIcon(size: 18)
            icon.isTemplate = true
            btn.image = icon
            btn.imagePosition = .imageOnly
            btn.toolTip = "TuckBar · 顶栏收纳"
            btn.target = self
            btn.action = #selector(statusItemClicked(_:))
            btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    // MARK: - Tuck

    func applyTuck() {
        // macOS 27+: a wide spacer item is ejected from the bar, so hide natively through
        // the system's menu bar visibility restriction (see TuckEngine).
        if TuckEngine.shared.isAvailable {
            if store.tuckEnabled {
                // While a tucked app's menu is open the restriction stays lifted; TuckSession
                // calls us back through onRestoreRequested once the user is done.
                if !TuckSession.shared.isSuspended {
                    TuckEngine.shared.apply(enabled: true,
                                            keeping: store.tuckKeepList(),
                                            systemItems: store.tuckKeepSystemIndexes())
                    ensureOwnStatusItemVisible(attemptsLeft: 2)
                }
            } else {
                TuckSession.shared.cancel()
                TuckEngine.shared.deactivate()
            }
            return
        }

        // macOS 14–26: inflate the separator item so items to its left slide off screen.
        if store.tuckEnabled {
            if spacerItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: 10000)
                item.button?.image = nil
                item.button?.title = ""
                item.button?.isEnabled = false
                item.button?.toolTip = "TuckBar 顶栏收纳分隔符"
                spacerItem = item
            } else {
                spacerItem?.length = 10000
            }
        } else {
            spacerItem?.length = 0
        }
    }

    /// When the restriction is applied at launch before LaunchServices has registered this
    /// process, the system can hide TuckBar's own icon too. Re-apply once our bundle ID is
    /// known so there is always a way back into the panel.
    private func ensureOwnStatusItemVisible(attemptsLeft: Int) {
        guard attemptsLeft > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            guard let self, self.store.tuckEnabled, TuckEngine.shared.isAvailable,
                  TuckEngine.shared.hasActiveRestriction, !TuckSession.shared.isSuspended else { return }
            let me = getpid()
            let frame = AXPermission.extrasMenuBarItems(pid: me).first.flatMap { AXPermission.frame(of: $0) }
            if frame == nil || !AXPermission.isStatusItemVisible(pid: me, frame: frame!) {
                TuckEngine.shared.apply(enabled: true,
                                        keeping: self.store.tuckKeepList(),
                                        systemItems: self.store.tuckKeepSystemIndexes())
                self.ensureOwnStatusItemVisible(attemptsLeft: attemptsLeft - 1)
            }
        }
    }

    // MARK: - Panel construction

    private func buildPanel() {
        panel = WindowFactory.panel(size: NSSize(width: W, height: H), movable: false)
        panel.delegate = self
        root = RoundedRootView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        panel.contentView = root

        // Header
        let icon = NSImageView(image: Brand.brandIcon(size: 22))
        icon.frame = NSRect(x: 14, y: 12, width: 22, height: 22)
        root.addSubview(icon)

        headerLabel = lbLabel("TuckBar", size: 14, weight: .semibold)
        headerLabel.frame = NSRect(x: 42, y: 12, width: 64, height: 20)
        root.addSubview(headerLabel)

        subtitleLabel = lbLabel("顶栏收纳", size: 11, weight: .medium, color: .tertiaryLabelColor)
        subtitleLabel.frame = NSRect(x: 106, y: 15, width: 64, height: 16)
        root.addSubview(subtitleLabel)

        let iconButtons: [(String, String, Selector)] = [
            ("doc.on.clipboard", "剪贴板", #selector(openClipboardAction)),
            ("note.text", "快速笔记", #selector(openNotesAction)),
            ("square.grid.2x2", "启动台", #selector(openLauncherAction)),
            ("tray.and.arrow.down", "文件暂存架", #selector(openShelfAction)),
            ("command", "指令模式", #selector(openCommandModeAction)),
            ("gearshape", "设置", #selector(openSettingsAction))
        ]
        let btnSize: CGFloat = 28
        let spacing: CGFloat = 2
        let totalW = CGFloat(iconButtons.count) * btnSize + CGFloat(iconButtons.count - 1) * spacing
        var bx = W - 12 - totalW
        for (symbol, tip, sel) in iconButtons {
            let b = LBButton(symbol: symbol, style: .ghost, symbolSize: 13,
                             width: btnSize, height: btnSize, target: self, action: sel)
            b.toolTip = tip
            b.frame = NSRect(x: bx, y: 9, width: btnSize, height: btnSize)
            root.addSubview(b)
            bx += btnSize + spacing
        }

        // Search
        searchField = NSSearchField()
        searchField.placeholderString = "搜索应用…"
        searchField.controlSize = .small
        searchField.font = .systemFont(ofSize: 12.5)
        searchField.focusRingType = .none
        searchField.delegate = self
        searchField.sendsWholeSearchString = false
        searchField.sendsSearchStringImmediately = true
        searchField.frame = NSRect(x: 14, y: 46, width: W - 28, height: 28)
        root.addSubview(searchField)

        // Scroll
        scrollView = NSScrollView()
        scrollView.frame = NSRect(x: 0, y: 82, width: W, height: H - 82 - 46)
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        docView = FlippedView(frame: NSRect(x: 0, y: 0, width: W, height: scrollView.frame.height))
        docView.autoresizingMask = []
        scrollView.documentView = docView
        root.addSubview(scrollView)

        // Footer
        footer = FooterView(frame: NSRect(x: 0, y: H - 46, width: W, height: 46))
        root.addSubview(footer)

        let tuckLabel = lbLabel("顶栏收纳", size: 12.5, weight: .medium)
        tuckLabel.frame = NSRect(x: 14, y: 15, width: 56, height: 18)
        footer.addSubview(tuckLabel)

        tuckSwitch = NSSwitch()
        tuckSwitch.controlSize = .small
        tuckSwitch.target = self
        tuckSwitch.action = #selector(tuckSwitchChanged)
        tuckSwitch.frame = NSRect(x: 86, y: 12, width: 36, height: 20)
        tuckSwitch.state = store.tuckEnabled ? .on : .off
        footer.addSubview(tuckSwitch)

        tuckSelectButton = LBButton("选择收纳…", style: .ghost, fontSize: 11.5,
                                    width: 88, height: 26, target: self, action: #selector(openTuckSelectAction))
        tuckSelectButton.frame = NSRect(x: 130, y: 10, width: 88, height: 26)
        tuckSelectButton.toolTip = "选择哪些菜单栏图标会被收纳 / 保留在顶栏"
        footer.addSubview(tuckSelectButton)

        commandButton = LBButton("\(HotKeyManager.leaderLabel) 指令", style: .ghost, fontSize: 11.5,
                                 width: 118, height: 26, target: self, action: #selector(openCommandModeAction))
        commandButton.frame = NSRect(x: W - 14 - 118, y: 10, width: 118, height: 26)
        footer.addSubview(commandButton)
        NotificationCenter.default.addObserver(forName: .leaderHotKeyDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.commandButton?.title = "\(HotKeyManager.leaderLabel) 指令"
        }
    }

    // MARK: - Show / close

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let ev = NSApp.currentEvent
        if ev?.type == .rightMouseUp || ev?.modifierFlags.contains(.control) == true {
            showContextMenu(from: sender)
        } else {
            togglePanel()
        }
    }

    func togglePanel() {
        if panel.isVisible {
            closePanel()
        } else if Date().timeIntervalSince(lastResignTime) < 0.35 {
            // The click on the status item itself just closed the panel; don't reopen it.
            lastResignTime = .distantPast
        } else {
            showPanel()
        }
    }

    func showPanel() {
        // Opening the panel always ends a temporary lift left over from opening a tucked app's menu.
        if TuckSession.shared.isSuspended { TuckSession.shared.restoreNow() }
        AppScanner.shared.refreshDiskIfNeeded()
        AppScanner.shared.refreshRunning()
        lastTrustState = AXPermission.isTrusted
        reloadData(rescan: false)
        tuckSwitch.state = store.tuckEnabled ? .on : .off
        positionPanel()
        ignoreResignUntil = Date().addingTimeInterval(0.5)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        startTrustPoll()
    }

    func closePanel() {
        stopTrustPoll()
        panel.orderOut(nil)
        editMode = false
    }

    // MARK: - Accessibility permission watch

    /// While the panel is open, re-check the permission so that granting it in System Settings
    /// takes effect immediately (no need to close and reopen the panel).
    private func startTrustPoll() {
        trustPollTimer?.invalidate()
        let t = Timer(timeInterval: 0.8, repeats: true) { [weak self] _ in self?.checkTrustState() }
        RunLoop.main.add(t, forMode: .common)
        trustPollTimer = t
    }

    private func stopTrustPoll() {
        trustPollTimer?.invalidate()
        trustPollTimer = nil
    }

    private func checkTrustState() {
        guard panel?.isVisible == true else { stopTrustPoll(); return }
        let now = AXPermission.isTrusted
        guard now != lastTrustState else { return }
        lastTrustState = now
        AppScanner.shared.refreshRunning()
        reloadData(rescan: false)
        HUD.shared.show(now ? "辅助功能已授权 ✓" : "辅助功能授权已关闭")
    }

    private func positionPanel() {
        var origin = NSPoint(x: 0, y: 0)
        let screen = NSScreen.main ?? NSScreen.screens.first
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        if let btn = statusItem?.button, let win = btn.window {
            let rectInWindow = btn.convert(btn.bounds, to: nil)
            let rectOnScreen = win.convertToScreen(rectInWindow)
            origin.x = rectOnScreen.midX - W / 2
            origin.y = rectOnScreen.minY - H - 6
        } else {
            origin = NSPoint(x: vf.maxX - W - 12, y: vf.maxY - H - 12)
        }
        // Keep inside the screen
        origin.x = max(vf.minX + 8, min(origin.x, vf.maxX - W - 8))
        if origin.y < vf.minY + 8 { origin.y = vf.minY + 8 }
        panel.setFrameOrigin(origin)
    }

    func windowDidResignKey(_ notification: Notification) {
        if suppressHide || Date() < ignoreResignUntil { return }
        lastResignTime = Date()
        panel.orderOut(nil)
        editMode = false
    }

    private func showContextMenu(from sender: NSStatusBarButton) {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: "打开面板  B") { [weak self] in self?.showPanel() })
        menu.addItem(ClosureMenuItem(title: "剪贴板  V") { [weak self] in self?.onShowClipboard?() })
        menu.addItem(ClosureMenuItem(title: "快速笔记  N") { [weak self] in self?.onShowNotes?() })
        menu.addItem(ClosureMenuItem(title: "启动台  Space") { [weak self] in self?.onShowLauncher?() })
        menu.addItem(ClosureMenuItem(title: "文件暂存架") { [weak self] in
            self?.closePanel()
            self?.onShowShelf?()
        })
        menu.addItem(ClosureMenuItem(title: "指令模式") { [weak self] in self?.onShowCommandMode?() })
        menu.addItem(.separator())
        let tuck = ClosureMenuItem(title: self.store.tuckEnabled ? "关闭顶栏收纳" : "开启顶栏收纳") { [weak self] in
            self?.store.tuckEnabled.toggle()
        }
        menu.addItem(tuck)
        menu.addItem(ClosureMenuItem(title: "选择收纳的应用…") { [weak self] in self?.openTuckSelection() })
        menu.addItem(ClosureMenuItem(title: "选择常用应用…") { [weak self] in self?.openFavoritesSelection() })
        menu.addItem(ClosureMenuItem(title: "设置") { [weak self] in self?.onShowSettings?() })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "退出 TuckBar") { NSApp.terminate(nil) })
        suppressHide = true
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
        suppressHide = false
    }

    // MARK: - Search

    func controlTextDidChange(_ obj: Notification) {
        reloadData(rescan: false)
    }

    // MARK: - Data

    private func reloadData(rescan: Bool) {
        if rescan {
            AppScanner.shared.refreshDiskIfNeeded()
            AppScanner.shared.refreshRunning()
        }
        let trusted = AXPermission.isTrusted
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        docView.subviews.forEach { $0.removeFromSuperview() }

        var y: CGFloat = 8
        let pad: CGFloat = 14
        let docW = W

        func addSectionHeader(_ title: String, hint: String, showEdit: Bool = false, showPick: Bool = false) {
            let t = lbLabel(title, size: 13, weight: .semibold)
            t.frame = NSRect(x: pad, y: y, width: 120, height: 20)
            docView.addSubview(t)
            var right = docW - pad
            if showEdit {
                let btn = LBButton(editMode ? "完成" : "编辑", style: editMode ? .primary : .ghost,
                                   fontSize: 11.5, width: 46, height: 22, target: self, action: #selector(toggleEditMode))
                btn.frame = NSRect(x: right - 46, y: y - 2, width: 46, height: 22)
                docView.addSubview(btn)
                right -= 46 + 6
            }
            if showPick {
                let btn = LBButton("选择常用…", style: .ghost, fontSize: 11, width: 74, height: 22,
                                   target: self, action: #selector(openFavSelectAction))
                btn.toolTip = "从应用程序列表选择固定在「常用」的应用"
                btn.frame = NSRect(x: right - 74, y: y - 2, width: 74, height: 22)
                docView.addSubview(btn)
                right -= 74 + 6
            }
            let h = lbLabel(hint, size: 11, color: .tertiaryLabelColor)
            h.alignment = .right
            h.frame = NSRect(x: 100, y: y + 2, width: max(40, right - 100), height: 16)
            docView.addSubview(h)
            y += 26
        }

        func addGrid(_ entries: [AppEntry]) {
            let grid = AppGridView()
            grid.configure(cellWidth: 72, cellHeight: 88, iconSize: 44, nameFontSize: 10.5, maxColumns: 5)
            grid.showBadges = editMode
            grid.canEdit = { entry in
                // System widgets and menu bar apps can be toggled; plain favorite apps
                // (no status item) have nothing to tuck — manage them in 「选择常用…」.
                entry.isSystemItem ? entry.controllable : (entry.hasStatusItem && entry.controllable)
            }
            grid.frame = NSRect(x: 10, y: y, width: docW - 20, height: 0)
            grid.onOpen = { [weak self] entry in self?.openEntry(entry) }
            grid.onBadgeClick = { [weak self] entry in
                // Edit mode directly toggles 收纳 / 保留; the rules notification refreshes the grid.
                self?.store.toggleStaysInBarWhenTucked(entry)
            }
            grid.menuProvider = { [weak self] entry in self?.contextMenu(for: entry) }
            // Badge shows "−" when the icon stays in the bar and "+" when it is tucked.
            grid.setEntries(entries, isFavorite: { [weak self] entry in
                self?.store.staysInBarWhenTucked(entry) ?? false
            })
            docView.addSubview(grid)
            y = grid.frame.maxY + 4
        }

        func addHintRow(_ text: String) {
            let l = lbLabel(text, size: 12, color: .tertiaryLabelColor, lines: 2)
            l.frame = NSRect(x: pad, y: y, width: docW - pad * 2, height: 32)
            docView.addSubview(l)
            y += 36
        }

        if !query.isEmpty {
            let results = AppScanner.shared.search(query)
            addSectionHeader("搜索结果", hint: "\(results.count) 个应用")
            if results.isEmpty {
                addHintRow("没有匹配的应用，换个关键词或拼音首字母试试。")
            } else {
                addGrid(results)
            }
        } else {
            // The catalog covers everything in the menu bar: third-party apps, Apple menu bar
            // agents (天气 / 输入法) and system widgets (时钟 / 控制中心 / 正在播放 / 保护覆盖).
            let items = MenuBarCatalog.scan()
            // 常用 = apps pinned from the application list (favorites), plus menu bar items
            // explicitly kept in the bar, plus system widgets that stay by default. Favorites
            // without a menu bar icon are shown too (clicking opens the app).
            var staying: [AppEntry] = []
            var tucked: [AppEntry] = []
            var stayingIDs = Set<String>()
            let catalogByID = Dictionary(items.filter { !$0.isSystemItem }.map { ($0.bundleID, $0) },
                                         uniquingKeysWith: { first, _ in first })
            let restricted = store.tuckEnabled && TuckEngine.shared.isAvailable && TuckEngine.shared.hasActiveRestriction
            let catalogHidden = { (entry: AppEntry) -> Bool in
                restricted && MenuBarCatalog.isVisible(entry) == false
            }

            for bid in store.favoriteBundleIDs where store.staysInBarWhenTucked(bid) {
                if let item = catalogByID[bid], item.hasStatusItem {
                    guard !catalogHidden(item) else { continue }
                    if stayingIDs.insert(bid).inserted { staying.append(item) }
                } else if let app = AppScanner.shared.entry(forBundleID: bid) {
                    if stayingIDs.insert(bid).inserted { staying.append(app) }
                }
            }
            // Kept overrides (non-favorites forced back into the bar) and default system items.
            for item in items where !stayingIDs.contains(item.bundleID) {
                let wantsStay = store.staysInBarWhenTucked(item)
                let visible = !restricted || MenuBarCatalog.isVisible(item)
                if wantsStay && visible {
                    stayingIDs.insert(item.bundleID)
                    staying.append(item)
                }
            }
            for item in items where !stayingIDs.contains(item.bundleID) {
                tucked.append(item)
            }

            renderedGroupingKey = staying.map(\.bundleID).joined(separator: ",") + "|" + tucked.map(\.bundleID).joined(separator: ",")
            addSectionHeader("常用", hint: staying.isEmpty ? "" : "\(staying.count) 个",
                             showEdit: !staying.isEmpty || !tucked.isEmpty, showPick: true)
            if staying.isEmpty {
                addHintRow("点「选择常用…」从应用程序列表挑几个常用应用；右键菜单栏图标也可置顶 / 收纳。")
            } else {
                addGrid(staying)
            }

            let title = trusted ? "收纳 · \(tucked.count)" : "运行中的应用 · \(tucked.count)"
            addSectionHeader(title, hint: trusted ? "顶栏收纳时收起 · 右键切换" : "授权辅助功能后可识别顶栏图标")
            if tucked.isEmpty {
                addHintRow(trusted ? "所有顶栏图标都保留着，点底部「选择收纳…」可勾选要收起的图标。" : "暂时没有其他运行中的应用。")
            } else {
                addGrid(tucked)
            }
        }

        if !trusted {
            let banner = PermissionBannerView(frame: NSRect(x: pad, y: y + 6, width: docW - pad * 2, height: 64))
            banner.onOpenSettings = {
                AXPermission.prompt()
                AXPermission.openSettings()
            }
            docView.addSubview(banner)
            y = banner.frame.maxY + 8
        }

        let contentH = max(y + 10, scrollView.contentSize.height)
        docView.frame = NSRect(x: 0, y: 0, width: docW, height: contentH)
        if let clip = scrollView.contentView as NSClipView? {
            clip.scroll(to: NSPoint(x: 0, y: 0))
            scrollView.reflectScrolledClipView(clip)
        }
    }

    /// Right-click menu for an icon in the panel.
    private func contextMenu(for entry: AppEntry) -> NSMenu {
        let menu = NSMenu()

        if let kind = entry.systemKind {
            if kind.controllable {
                let stays = store.staysInBarWhenTucked(system: kind)
                menu.addItem(ClosureMenuItem(title: stays ? "收纳到顶栏（隐藏图标）" : "放回顶栏（显示图标）") { [weak self] in
                    self?.store.toggleStaysInBarWhenTucked(system: kind)
                })
            } else {
                let info = ClosureMenuItem(title: "系统项 · 开启顶栏收纳时自动隐藏") {}
                info.isEnabled = false
                menu.addItem(info)
            }
            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem(title: "选择收纳的应用…") { [weak self] in self?.openTuckSelection() })
            return menu
        }

        let favorite = store.isFavorite(entry.bundleID)
        let stays = store.staysInBarWhenTucked(entry.bundleID)
        let isBar = entry.hasStatusItem

        menu.addItem(ClosureMenuItem(title: favorite ? "取消置顶（移出「常用」）" : "置顶到「常用」") { [weak self] in
            self?.store.toggleFavorite(entry.bundleID)
        })
        if isBar {
            menu.addItem(ClosureMenuItem(title: stays ? "收纳到顶栏（隐藏图标）" : "放回顶栏（显示图标）") { [weak self] in
                self?.store.toggleStaysInBarWhenTucked(entry.bundleID)
            })
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "打开「\(entry.name)」") { [weak self] in
            self?.closePanel()
            AppScanner.shared.open(entry)
        })
        menu.addItem(ClosureMenuItem(title: "在访达中显示") {
            NSWorkspace.shared.activateFileViewerSelecting([entry.url])
        })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "选择常用应用…") { [weak self] in self?.openFavoritesSelection() })
        if isBar {
            menu.addItem(ClosureMenuItem(title: "选择收纳的应用…") { [weak self] in self?.openTuckSelection() })
        }
        return menu
    }

    @objc private func toggleEditMode() {
        editMode.toggle()
        reloadData(rescan: false)
    }

    @objc private func openTuckSelectAction() {
        openTuckSelection()
    }

    @objc private func openFavSelectAction() {
        openFavoritesSelection()
    }

    private func openTuckSelection() {
        if TuckSession.shared.isSuspended { TuckSession.shared.restoreNow() }
        closePanel()
        TuckSelectionWindowController.shared.show()
    }

    private func openFavoritesSelection() {
        if TuckSession.shared.isSuspended { TuckSession.shared.restoreNow() }
        closePanel()
        FavoritesSelectionWindowController.shared.show()
    }

    /// Clicking an icon in the panel opens the app's own menu / popover.
    ///
    /// `AXPress` is ignored by many apps (popovers, Electron, SwiftUI…), so we send a real
    /// mouse click at the icon's menu bar frame. When the icon is currently tucked (hidden),
    /// the restriction is lifted for a moment so the icon reappears, then restored after the
    /// user finishes with the opened menu.
    private func openEntry(_ entry: AppEntry) {
        closePanel()
        store.recordRecent(entry.bundleID)
        guard AXPermission.isTrusted else {
            AppScanner.shared.open(entry)
            return
        }
        let isBarItem = entry.isSystemItem || (entry.hasStatusItem && entry.pid != nil)
        guard isBarItem else {
            AppScanner.shared.open(entry)
            return
        }

        let restrictionActive = store.tuckEnabled && TuckEngine.shared.isAvailable && TuckEngine.shared.hasActiveRestriction
        if !restrictionActive || MenuBarCatalog.isVisible(entry) {
            if let frame = MenuBarCatalog.frame(for: entry), AXPermission.clickStatusItem(at: frame) {
                return
            }
            AppScanner.shared.open(entry)
            return
        }

        // Hidden by 顶栏收纳 right now.
        if let kind = entry.systemKind, !kind.controllable {
            HUD.shared.show("「\(entry.name)」由系统自动隐藏，开启顶栏收纳时无法点开")
            return
        }

        TuckSession.shared.liftForMenu(resolve: {
            guard let frame = MenuBarCatalog.frame(for: entry),
                  frame.width > 4, frame.height > 4,
                  MenuBarCatalog.isVisible(entry) else { return nil }
            return frame
        }, fallback: {
            AppScanner.shared.open(entry)
        })
    }

    // MARK: - Actions

    @objc private func openClipboardAction() { closePanel(); onShowClipboard?() }
    @objc private func openNotesAction() { closePanel(); onShowNotes?() }
    @objc private func openLauncherAction() { closePanel(); onShowLauncher?() }
    @objc private func openShelfAction() { closePanel(); onShowShelf?() }
    @objc private func openCommandModeAction() { closePanel(); onShowCommandMode?() }
    @objc private func openSettingsAction() { closePanel(); onShowSettings?() }

    @objc private func tuckSwitchChanged() {
        store.tuckEnabled = (tuckSwitch.state == .on)
        if store.tuckEnabled {
            if TuckEngine.shared.isAvailable {
                HUD.shared.show("顶栏收纳已开启 · 点「选择收纳…」勾选要收起 / 保留的图标")
            } else {
                HUD.shared.show("已放置顶栏分隔符 · 按住 ⌘ 拖动图标到左侧收起")
            }
        }
    }
}

/// Footer with a top hairline.
private final class FooterView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        Theme.hairline.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }
}

/// Banner shown when Accessibility permission is missing.
private final class PermissionBannerView: NSView {
    var onOpenSettings: (() -> Void)?
    private let label = lbLabel("开启辅助功能，可直接打开图标原菜单", size: 11.5, weight: .medium)
    private let hint = lbLabel("已开启仍提示未授权？在系统设置里把 TuckBar 的开关关掉再打开，再退出重开 TuckBar。",
                               size: 10.5, color: .secondaryLabelColor, lines: 2)
    private let button = LBButton("去开启", style: .primary, fontSize: 11, width: 56, height: 24, target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.backgroundColor = Theme.accentSoft.cgColor
        label.frame = NSRect(x: 12, y: 8, width: frameRect.width - 84, height: 16)
        addSubview(label)
        hint.frame = NSRect(x: 12, y: 26, width: frameRect.width - 84, height: 30)
        addSubview(hint)
        button.target = self
        button.action = #selector(fire)
        button.frame = NSRect(x: frameRect.width - 68, y: 18, width: 56, height: 24)
        addSubview(button)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    @objc private func fire() { onOpenSettings?() }
}