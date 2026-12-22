import AppKit
import Foundation
import ServiceManagement

/// Settings window: toggles, clipboard limits, custom commands and about info.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private let store = AppStore.shared
    private let W: CGFloat = 620
    private let H: CGFloat = 660

    private var panel: KeyPanel!
    private var root: RoundedRootView!
    private var scroll: NSScrollView!
    private var content: FlippedView!
    private var tuckSwitch: NSSwitch?
    private var loginSwitch: NSSwitch?
    private var clipLimitPopup: NSPopUpButton?
    private var lastTrustState = false
    private var keyMonitor: Any?

    // MARK: - Build

    private func buildIfNeeded() {
        guard panel == nil else { return }
        panel = WindowFactory.panel(size: NSSize(width: W, height: H))
        panel.delegate = self
        root = RoundedRootView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        panel.contentView = root

        let title = lbLabel("设置", size: 19, weight: .bold)
        title.frame = NSRect(x: 28, y: 16, width: 200, height: 28)
        root.addSubview(title)

        let ver = lbLabel("TuckBar v\(AppStore.version)", size: 11.5, weight: .medium, color: .tertiaryLabelColor)
        ver.frame = NSRect(x: 88, y: 24, width: 220, height: 16)
        root.addSubview(ver)

        let close = LBButton(symbol: "xmark", style: .ghost, symbolSize: 12,
                             width: 28, height: 28, target: self, action: #selector(closeAction))
        close.frame = NSRect(x: W - 24 - 28, y: 16, width: 28, height: 28)
        root.addSubview(close)

        let hair = HairlineView(frame: NSRect(x: 0, y: 56, width: W, height: 1))
        root.addSubview(hair)

        scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: W, height: H - 56))
        // The scroll view lives in flipped coordinates: place it below the header explicitly.
        scroll.frame = NSRect(x: 0, y: 56, width: W, height: H - 56)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        content = FlippedView(frame: NSRect(x: 0, y: 0, width: W, height: scroll.frame.height))
        scroll.documentView = content
        root.addSubview(scroll)
    }

    // MARK: - Show

    func show() {
        buildIfNeeded()
        lastTrustState = AXPermission.isTrusted
        rebuildContent()
        panel.centerOnScreen(offsetY: 0)
        panel.clampToScreen()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installMonitor()
    }

    private func installMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            // esc closes settings unless a popup menu is open
            if event.keyCode == 53 {
                if let fr = self.panel.firstResponder as? NSTextView, fr.isFieldEditor { return event }
                self.closeAction()
                return nil
            }
            return event
        }
    }

    private func removeMonitor() {
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        let trusted = AXPermission.isTrusted
        if trusted != lastTrustState {
            lastTrustState = trusted
            rebuildContent()
        }
    }

    @objc private func closeAction() {
        removeMonitor()
        panel.orderOut(nil)
    }

    // MARK: - Content

    private func rebuildContent() {
        content.subviews.forEach { $0.removeFromSuperview() }
        tuckSwitch = nil
        loginSwitch = nil
        clipLimitPopup = nil

        let padX: CGFloat = 24
        let cardW = W - padX * 2
        var y: CGFloat = 12

        func addSectionTitle(_ text: String) {
            let l = lbLabel(text.uppercased(), size: 11.5, weight: .semibold, color: .secondaryLabelColor)
            l.frame = NSRect(x: padX + 4, y: y, width: 300, height: 16)
            content.addSubview(l)
            y += 22
        }

        func makeCard(height: CGFloat) -> CardView {
            let card = CardView(frame: NSRect(x: padX, y: y, width: cardW, height: height))
            card.cornerRadius = 12
            content.addSubview(card)
            y += height + 14
            return card
        }

        /// Adds a title+subtitle row to a card; returns the next row y.
        func addRowText(to card: NSView, rowY: CGFloat, title: String, subtitle: String?) -> CGFloat {
            let t = lbLabel(title, size: 13, weight: .medium)
            t.frame = NSRect(x: 16, y: rowY + 10, width: cardW - 120, height: 18)
            card.addSubview(t)
            if let subtitle, !subtitle.isEmpty {
                let s = lbLabel(subtitle, size: 11, color: .tertiaryLabelColor)
                s.frame = NSRect(x: 16, y: rowY + 29, width: cardW - 120, height: 15)
                card.addSubview(s)
                return rowY + 54
            }
            return rowY + 42
        }

        // ---- General ----
        addSectionTitle("通用")
        let generalCard = makeCard(height: 4 + 54 * 5 + 6)

        let tuck = NSSwitch()
        tuck.controlSize = .small
        tuck.state = store.tuckEnabled ? .on : .off
        tuck.target = self
        tuck.action = #selector(tuckSwitchChanged(_:))
        tuck.frame = NSRect(x: cardW - 16 - 36, y: 18, width: 36, height: 20)
        generalCard.addSubview(tuck)
        tuckSwitch = tuck
        let tuckSubtitle = TuckEngine.shared.isAvailable
            ? "收起设为「收纳」的菜单栏图标；在「选择收纳…」里逐项勾选，右键图标也可切换。"
            : "在顶栏放置分隔符，按住 ⌘ 把图标拖到它左侧即可收起。"
        let row1End = addRowText(to: generalCard, rowY: 4, title: "顶栏收纳", subtitle: tuckSubtitle)

        let tuckPick = LBButton("选择收纳…", style: .secondary, fontSize: 11.5,
                                width: 88, height: 26, target: self, action: #selector(openTuckSelectionAction))
        tuckPick.frame = NSRect(x: cardW - 16 - 88, y: row1End + 12, width: 88, height: 26)
        generalCard.addSubview(tuckPick)
        let rowPickEnd = addRowText(to: generalCard, rowY: row1End, title: "选择收纳的应用",
                                    subtitle: "逐个勾选哪些图标会被收起、哪些保留在顶栏。")

        let login = NSSwitch()
        login.controlSize = .small
        login.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        login.target = self
        login.action = #selector(loginSwitchChanged(_:))
        login.frame = NSRect(x: cardW - 16 - 36, y: rowPickEnd + 14, width: 36, height: 20)
        generalCard.addSubview(login)
        loginSwitch = login
        let row2End = addRowText(to: generalCard, rowY: rowPickEnd, title: "开机自动启动",
                                 subtitle: "登录时自动启动 TuckBar。")

        addRowText(to: generalCard, rowY: row2End, title: "引导键",
                   subtitle: "先按引导键，再按一个字母执行指令。")
        let leaderPopup = NSPopUpButton()
        leaderPopup.controlSize = .small
        leaderPopup.font = .systemFont(ofSize: 11.5)
        for sc in HotKeyManager.shortcuts { leaderPopup.addItem(withTitle: sc.label) }
        if let idx = HotKeyManager.shortcuts.firstIndex(where: { $0.id == HotKeyManager.currentShortcut.id }) {
            leaderPopup.selectItem(at: idx)
        }
        leaderPopup.target = self
        leaderPopup.action = #selector(leaderShortcutChanged(_:))
        leaderPopup.frame = NSRect(x: cardW - 16 - 136, y: row2End + 9, width: 136, height: 24)
        generalCard.addSubview(leaderPopup)

        let favPick = LBButton("选择常用…", style: .secondary, fontSize: 11.5,
                               width: 88, height: 26, target: self, action: #selector(openFavoritesSelectionAction))
        favPick.frame = NSRect(x: cardW - 16 - 88, y: row2End + 54 + 12, width: 88, height: 26)
        generalCard.addSubview(favPick)
        _ = addRowText(to: generalCard, rowY: row2End + 54, title: "常用应用",
                       subtitle: "从应用程序列表选择固定在面板「常用」里的应用。")

        // ---- Permissions ----
        addSectionTitle("权限")
        let trusted = AXPermission.isTrusted
        let permCard = makeCard(height: trusted ? 62 : 88)
        addRowText(to: permCard, rowY: 4, title: "辅助功能",
                   subtitle: trusted ? "已授权：可直接打开图标原菜单并自动粘贴。" : "未授权：授权后可打开图标原菜单、自动粘贴。")
        if !trusted {
            let stale = lbLabel("已开启仍显示未授权？在系统设置里把 TuckBar 的开关关掉再打开，然后退出重开 TuckBar。",
                                size: 10.5, color: .tertiaryLabelColor, lines: 2)
            stale.frame = NSRect(x: 16, y: 48, width: cardW - 32, height: 32)
            permCard.addSubview(stale)
        }
        let permBtn = LBButton(trusted ? "已授权" : "去开启", style: trusted ? .secondary : .primary,
                               fontSize: 11.5, width: 68, height: 26, target: self, action: #selector(openAXSettingsAction))
        permBtn.isEnabled = !trusted
        permBtn.frame = NSRect(x: cardW - 16 - 68, y: 18, width: 68, height: 26)
        permCard.addSubview(permBtn)

        // ---- Clipboard ----
        addSectionTitle("剪贴板")
        let clipCard = makeCard(height: 4 + 50 + 50 + 6)

        clipLimitPopup = NSPopUpButton()
        clipLimitPopup?.controlSize = .small
        clipLimitPopup?.font = .systemFont(ofSize: 12)
        let choices = [100, 200, 500, 1000]
        for c in choices { clipLimitPopup?.addItem(withTitle: "\(c) 条") }
        if let idx = choices.firstIndex(where: { $0 >= store.maxClips }) ?? choices.indices.last {
            clipLimitPopup?.selectItem(at: idx)
        }
        clipLimitPopup?.target = self
        clipLimitPopup?.action = #selector(clipLimitChanged(_:))
        clipLimitPopup?.frame = NSRect(x: cardW - 16 - 96, y: 12, width: 96, height: 24)
        clipCard.addSubview(clipLimitPopup!)
        let rowA = addRowText(to: clipCard, rowY: 4, title: "最多保留条数",
                              subtitle: "仅统计未置顶的记录，置顶内容会一直保留。")

        let clearBtn = LBButton("清空未置顶记录", style: .secondary, fontSize: 11.5,
                                width: 116, height: 26, target: self, action: #selector(clearClipsAction))
        clearBtn.frame = NSRect(x: cardW - 16 - 116, y: rowA + 12, width: 116, height: 26)
        clipCard.addSubview(clearBtn)
        addRowText(to: clipCard, rowY: rowA, title: "清空剪贴板历史",
                   subtitle: "置顶的记录不会被清掉。")

        // ---- Commands ----
        addSectionTitle("自定义指令")
        let cmdCount = store.commands.count
        let cmdRowsH: CGFloat = cmdCount == 0 ? 42 : CGFloat(cmdCount) * 44
        let cmdCard = makeCard(height: cmdRowsH + 50)
        var cy: CGFloat = 6
        if cmdCount == 0 {
            let empty = lbLabel("还没有自定义指令，把常用应用、网址或文本绑到一个键上。", size: 12, color: .tertiaryLabelColor)
            empty.frame = NSRect(x: 16, y: cy + 10, width: cardW - 32, height: 18)
            cmdCard.addSubview(empty)
            cy += 42
        } else {
            for (i, cmd) in store.commands.enumerated() {
                let row = CommandSettingRow(frame: NSRect(x: 12, y: cy, width: cardW - 24, height: 42))
                row.configure(cmd)
                row.onDelete = { [weak self] in
                    self?.store.removeCommand(id: cmd.id)
                    self?.rebuildContent()
                }
                cmdCard.addSubview(row)
                cy += 44
                _ = i
            }
        }
        let hair = HairlineView(frame: NSRect(x: 12, y: cy, width: cardW - 24, height: 1))
        cmdCard.addSubview(hair)
        let addBtn = LBButton("添加指令…", symbol: "plus", style: .primary, fontSize: 12, symbolSize: 11,
                              width: 108, height: 28, target: self, action: #selector(addCommandAction))
        addBtn.frame = NSRect(x: 14, y: cy + 12, width: 108, height: 28)
        cmdCard.addSubview(addBtn)
        let cmdsHint = lbLabel("B V N S P T , 与空格为内置指令键位，不可占用。", size: 11, color: .tertiaryLabelColor)
        cmdsHint.alignment = .right
        cmdsHint.frame = NSRect(x: cardW - 300, y: cy + 18, width: 284, height: 16)
        cmdCard.addSubview(cmdsHint)

        // ---- About ----
        addSectionTitle("关于")
        let aboutCard = makeCard(height: 126)
        let aboutTitle = lbLabel("TuckBar — 顶栏收纳 · 效率面板", size: 14, weight: .semibold)
        aboutTitle.frame = NSRect(x: 16, y: 14, width: cardW - 32, height: 20)
        aboutCard.addSubview(aboutTitle)
        let about1 = lbLabel("纯 Swift & AppKit 原生实现 · 菜单栏收纳 / 剪贴板 / 笔记 / 启动台 / 指令模式",
                             size: 11.5, color: .secondaryLabelColor, lines: 2)
        about1.frame = NSRect(x: 16, y: 38, width: cardW - 32, height: 34)
        aboutCard.addSubview(about1)
        let about2 = lbLabel("快捷键：\(HotKeyManager.leaderLabel) 指令模式  ·  B 面板  ·  V 剪贴板  ·  N 笔记  ·  S 截屏  ·  P 贴图  ·  T 顶栏收纳  ·  , 设置",
                             size: 11, color: .tertiaryLabelColor, lines: 2)
        about2.frame = NSRect(x: 16, y: 74, width: cardW - 32, height: 30)
        aboutCard.addSubview(about2)

        let contentH = max(y + 8, scroll.contentSize.height)
        content.frame = NSRect(x: 0, y: 0, width: W, height: contentH)
    }

    // MARK: - Actions

    @objc private func tuckSwitchChanged(_ sender: NSSwitch) {
        store.tuckEnabled = (sender.state == .on)
        if store.tuckEnabled {
            HUD.shared.show(TuckEngine.shared.isAvailable ? "顶栏收纳已开启 · 点「选择收纳…」逐项勾选" : "已放置顶栏分隔符 · ⌘ 拖动图标收起")
        } else {
            HUD.shared.show("顶栏收纳已关闭")
        }
    }

    @objc private func openTuckSelectionAction() {
        closeAction()
        TuckSelectionWindowController.shared.show()
    }

    @objc private func leaderShortcutChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard idx >= 0, idx < HotKeyManager.shortcuts.count else { return }
        let sc = HotKeyManager.shortcuts[idx]
        let ok = HotKeyManager.shared.setShortcut(id: sc.id)
        if ok {
            HUD.shared.show("引导键已改为 \(sc.label)")
        } else {
            if let cur = HotKeyManager.shortcuts.firstIndex(where: { $0.id == HotKeyManager.currentShortcut.id }) {
                sender.selectItem(at: cur)
            }
            HUD.shared.show("\(sc.label) 已被其他软件占用，请换一个")
        }
    }

    @objc private func openFavoritesSelectionAction() {
        closeAction()
        FavoritesSelectionWindowController.shared.show()
    }

    @objc private func loginSwitchChanged(_ sender: NSSwitch) {
        do {
            if sender.state == .on {
                try SMAppService.mainApp.register()
                HUD.shared.show("已设置开机启动")
            } else {
                try SMAppService.mainApp.unregister()
                HUD.shared.show("已取消开机启动")
            }
        } catch {
            // Revert UI state on failure.
            sender.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
            HUD.shared.show("开机启动设置失败：请将 TuckBar 拖入「应用程序」后再试")
        }
    }

    @objc private func clipLimitChanged(_ sender: NSPopUpButton) {
        let choices = [100, 200, 500, 1000]
        let idx = sender.indexOfSelectedItem
        guard choices.indices.contains(idx) else { return }
        store.maxClips = choices[idx]
        HUD.shared.show("剪贴板最多保留 \(choices[idx]) 条")
    }

    @objc private func clearClipsAction() {
        let alert = NSAlert()
        alert.messageText = "清空未置顶的剪贴板记录？"
        alert.informativeText = "置顶的记录会保留，其余将全部删除。"
        alert.addButton(withTitle: "清空")
        alert.addButton(withTitle: "取消")
        alert.alertStyle = .warning
        if alert.runModal() == .alertFirstButtonReturn {
            store.clearClips()
            HUD.shared.show("剪贴板历史已清空")
        }
    }

    @objc private func openAXSettingsAction() {
        AXPermission.prompt()
        AXPermission.openSettings()
    }

    @objc private func addCommandAction() {
        CommandModeController.shared.promptAddCustomCommand()
        rebuildContent()
    }
}

// MARK: - Command row

final class CommandSettingRow: NSView {
    var onDelete: (() -> Void)?
    private var cmd: CustomCommand?
    private let keycap = KeycapView(text: "A", fontSize: 11)
    private let nameLabel = lbLabel("", size: 12.5, weight: .medium)
    private let kindLabel = lbLabel("", size: 11, color: .tertiaryLabelColor)
    private let deleteBtn = LBButton(symbol: "trash", style: .ghost, symbolSize: 11,
                                     width: 26, height: 26, target: nil, action: nil)
    private let hair = HairlineView(frame: .zero)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(keycap)
        addSubview(nameLabel)
        addSubview(kindLabel)
        addSubview(deleteBtn)
        addSubview(hair)
        deleteBtn.target = self
        deleteBtn.action = #selector(deleteTapped)
        deleteBtn.toolTip = "删除指令"
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func configure(_ cmd: CustomCommand) {
        self.cmd = cmd
        keycap.text = cmd.key
        nameLabel.stringValue = cmd.name
        let detail: String
        switch cmd.kind {
        case .app: detail = "打开应用 · \(cmd.payload)"
        case .url: detail = "打开网址 · \(cmd.payload)"
        case .snippet: detail = "输入文本 · \(cmd.payload)"
        case .shell: detail = "运行命令 · \(cmd.payload)"
        case .builtin: detail = "内置动作 · \(cmd.payload)"
        }
        kindLabel.stringValue = detail
    }

    override func layout() {
        super.layout()
        let kWidth = max(24, ceil((keycap.text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]).width) + 12)
        keycap.frame = NSRect(x: 4, y: 10, width: kWidth, height: 22)
        let textX = kWidth + 16
        let textW = bounds.width - textX - 40
        nameLabel.frame = NSRect(x: textX, y: 5, width: textW, height: 16)
        kindLabel.frame = NSRect(x: textX, y: 22, width: textW, height: 14)
        deleteBtn.frame = NSRect(x: bounds.width - 30, y: 8, width: 26, height: 26)
        hair.frame = NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
    }

    @objc private func deleteTapped() { onDelete?() }
}