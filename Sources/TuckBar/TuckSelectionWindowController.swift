import AppKit

/// 「选择收纳的应用」: lists every item currently in the menu bar (third-party apps,
/// Apple menu bar agents and system widgets) and lets the user decide, one switch per
/// item, whether it should be tucked (hidden) while 顶栏收纳 is on.
final class TuckSelectionWindowController: NSObject, NSWindowDelegate {
    static let shared = TuckSelectionWindowController()
    private let store = AppStore.shared
    private let W: CGFloat = 440
    private let H: CGFloat = 560

    private var panel: KeyPanel!
    private var root: RoundedRootView!
    private var scroll: NSScrollView!
    private var content: FlippedView!
    private var titleLabel: NSTextField!
    private var statusLabel: NSTextField!
    private var emptyLabel: NSTextField!
    private var countLabel: NSTextField!
    private var keyMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var ownChange = false
    /// Row order captured when the window opens, so toggles that show/hide menu bar icons
    /// don't reshuffle rows under the pointer.
    private var stableOrder: [String] = []
    private var renderedSignature = ""

    // MARK: - Build

    private func buildIfNeeded() {
        guard panel == nil else { return }
        panel = WindowFactory.panel(size: NSSize(width: W, height: H))
        panel.delegate = self
        root = RoundedRootView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        panel.contentView = root

        titleLabel = lbLabel("选择收纳的应用", size: 18, weight: .bold)
        titleLabel.frame = NSRect(x: 24, y: 18, width: 220, height: 26)
        root.addSubview(titleLabel)

        statusLabel = lbLabel("", size: 11, weight: .medium, color: .tertiaryLabelColor)
        statusLabel.alignment = .right
        statusLabel.frame = NSRect(x: W - 24 - 150, y: 23, width: 150, height: 16)
        root.addSubview(statusLabel)

        let subtitle = lbLabel("开启「顶栏收纳」后，设为收纳的图标会从顶栏收起，仍然可以在面板里点开；未收纳的保留在顶栏。",
                               size: 11.5, color: .secondaryLabelColor, lines: 2)
        subtitle.frame = NSRect(x: 24, y: 48, width: W - 48, height: 34)
        root.addSubview(subtitle)

        let hairTop = HairlineView(frame: NSRect(x: 0, y: 88, width: W, height: 1))
        root.addSubview(hairTop)

        let footerH: CGFloat = 56
        scroll = NSScrollView(frame: NSRect(x: 0, y: 89, width: W, height: H - 89 - footerH))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        content = FlippedView(frame: NSRect(x: 0, y: 0, width: W, height: scroll.frame.height))
        scroll.documentView = content
        root.addSubview(scroll)

        emptyLabel = lbLabel("暂时没有检测到顶栏图标。\n如果还没授权辅助功能，请先在设置里开启。",
                             size: 12, color: .tertiaryLabelColor, lines: 2)
        emptyLabel.alignment = .center
        emptyLabel.frame = NSRect(x: 24, y: 40, width: W - 48, height: 40)
        emptyLabel.isHidden = true
        root.addSubview(emptyLabel)

        let footer = FooterView(frame: NSRect(x: 0, y: H - footerH, width: W, height: footerH))
        root.addSubview(footer)

        let keepAll = LBButton("全部保留", style: .ghost, fontSize: 11.5, width: 74, height: 28,
                               target: self, action: #selector(keepAllAction))
        keepAll.frame = NSRect(x: 16, y: 14, width: 74, height: 28)
        keepAll.toolTip = "所有可控制的图标都保留在顶栏"
        footer.addSubview(keepAll)

        let tuckAll = LBButton("全部收纳", style: .ghost, fontSize: 11.5, width: 74, height: 28,
                               target: self, action: #selector(tuckAllAction))
        tuckAll.frame = NSRect(x: 94, y: 14, width: 74, height: 28)
        tuckAll.toolTip = "所有可控制的图标都收起（时钟与控制中心也会收起）"
        footer.addSubview(tuckAll)

        countLabel = lbLabel("", size: 11, color: .tertiaryLabelColor)
        countLabel.frame = NSRect(x: 178, y: 20, width: 130, height: 16)
        footer.addSubview(countLabel)

        let done = LBButton("完成", style: .primary, fontSize: 12.5, width: 68, height: 28,
                            target: self, action: #selector(closeAction))
        done.frame = NSRect(x: W - 16 - 68, y: 14, width: 68, height: 28)
        footer.addSubview(done)

        let nc = NotificationCenter.default
        let names: [Notification.Name] = [.favoritesDidChange, .tuckRulesDidChange, .tuckDidChange]
        for name in names {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.panel?.isVisible == true, !self.ownChange else { return }
                self.rebuildList()
                // Re-probe actual visibility once the system has re-laid out the menu bar.
                self.scheduleRebuild()
            })
        }
    }

    // MARK: - Show / close

    func show() {
        buildIfNeeded()
        AppScanner.shared.refreshRunning()
        stableOrder = MenuBarCatalog.scan().map(\.bundleID)
        rebuildList(resetScroll: true)
        panel.centerOnScreen(offsetY: 0)
        panel.clampToScreen()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installMonitor()
    }

    /// Called by MenuBarController when menu bar apps launch / quit.
    func refreshIfVisible() {
        guard panel?.isVisible == true else { return }
        rebuildList()
    }

    private func installMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            if event.keyCode == 53 {
                self.closeAction()
                return nil
            }
            return event
        }
    }

    private func removeMonitor() {
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
    }

    @objc private func closeAction() {
        removeMonitor()
        panel.orderOut(nil)
    }

    private func scheduleRebuild() {
        pollVisibility(remaining: 6)
    }

    /// Signature of everything a row shows, so the list is only rebuilt when something
    /// actually changed while the menu bar settles after a restriction change.
    private func rowSignature() -> String {
        let restricted = store.tuckEnabled && TuckEngine.shared.isAvailable && TuckEngine.shared.hasActiveRestriction
        return stableOrderItems().map { entry in
            let stays = store.staysInBarWhenTucked(entry)
            let hidden = restricted && stays && !MenuBarCatalog.isVisible(entry)
            return "\(entry.bundleID):\(stays):\(hidden)"
        }.joined(separator: "|")
    }

    private func pollVisibility(remaining: Int) {
        guard remaining > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.panel?.isVisible == true else { return }
            if self.rowSignature() != self.renderedSignature {
                self.rebuildList()
            }
            self.pollVisibility(remaining: remaining - 1)
        }
    }

    /// Current catalog in the stable order captured when the window opened.
    private func stableOrderItems() -> [AppEntry] {
        let scanned = MenuBarCatalog.scan()
        for e in scanned where !stableOrder.contains(e.bundleID) { stableOrder.append(e.bundleID) }
        return scanned.sorted {
            (stableOrder.firstIndex(of: $0.bundleID) ?? Int.max) <
            (stableOrder.firstIndex(of: $1.bundleID) ?? Int.max)
        }
    }

    // MARK: - Content

    private func rebuildList(resetScroll: Bool = false) {
        guard content != nil else { return }
        let savedOrigin = (scroll.contentView as? NSClipView)?.bounds.origin ?? .zero
        content.subviews.forEach { $0.removeFromSuperview() }

        let items = stableOrderItems()
        let restricted = store.tuckEnabled && TuckEngine.shared.isAvailable && TuckEngine.shared.hasActiveRestriction
        renderedSignature = items.map { entry in
            let stays = store.staysInBarWhenTucked(entry)
            let hidden = restricted && stays && !MenuBarCatalog.isVisible(entry)
            return "\(entry.bundleID):\(stays):\(hidden)"
        }.joined(separator: "|")
        let trusted = AXPermission.isTrusted

        emptyLabel.isHidden = !items.isEmpty
        scroll.isHidden = items.isEmpty

        var y: CGFloat = 8
        let rowH: CGFloat = 52
        let padX: CGFloat = 12
        let cardW = W - padX * 2

        for entry in items {
            let stays = store.staysInBarWhenTucked(entry)
            var subtitle: String
            if entry.isSystemItem {
                subtitle = entry.controllable
                    ? "系统项 · 开启收纳后可选择收起或保留"
                    : "系统项 · 开启收纳时由系统自动隐藏，无法保留"
            } else if restricted && stays && !MenuBarCatalog.isVisible(entry) {
                subtitle = "菜单栏应用 · 系统限制：开启收纳后仍会被隐藏"
            } else {
                subtitle = "菜单栏应用"
            }

            let row = TuckRuleRowView(frame: NSRect(x: padX, y: y, width: cardW, height: rowH - 4),
                                      entry: entry, icon: AppScanner.shared.icon(for: entry),
                                      subtitle: subtitle, isTucked: !stays,
                                      enabled: entry.controllable) { [weak self] nowTucked in
                self?.setTucked(entry, tucked: nowTucked)
            }
            content.addSubview(row)
            y += rowH
        }
        y += 6

        let contentH = max(y, scroll.contentSize.height)
        content.frame = NSRect(x: 0, y: 0, width: W, height: contentH)
        if let clip = scroll.contentView as NSClipView? {
            let maxY = max(0, contentH - clip.bounds.height)
            let targetY = resetScroll ? 0 : min(max(0, savedOrigin.y), maxY)
            clip.scroll(to: NSPoint(x: 0, y: targetY))
            scroll.reflectScrolledClipView(clip)
        }

        let controllable = items.filter { $0.controllable }
        let tuckedCount = controllable.filter { !store.staysInBarWhenTucked($0) }.count
        countLabel.stringValue = trusted ? "收纳 \(tuckedCount) / \(controllable.count)" : ""
        statusLabel.stringValue = store.tuckEnabled ? "顶栏收纳 · 已开启" : "顶栏收纳 · 未开启"
        statusLabel.textColor = store.tuckEnabled ? Theme.accent : .tertiaryLabelColor
    }

    private func setTucked(_ entry: AppEntry, tucked: Bool) {
        ownChange = true
        store.setStaysInBarWhenTucked(entry, stays: !tucked)
        ownChange = false
        // Refresh derived labels without rebuilding (keeps the switch animation smooth).
        let items = MenuBarCatalog.scan()
        let controllable = items.filter { $0.controllable }
        let tuckedCount = controllable.filter { !store.staysInBarWhenTucked($0) }.count
        countLabel.stringValue = AXPermission.isTrusted ? "收纳 \(tuckedCount) / \(controllable.count)" : ""
        scheduleRebuild()
    }

    @objc private func keepAllAction() {
        ownChange = true
        for entry in MenuBarCatalog.scan() where entry.controllable {
            store.setStaysInBarWhenTucked(entry, stays: true)
        }
        ownChange = false
        rebuildList()
        scheduleRebuild()
    }

    @objc private func tuckAllAction() {
        ownChange = true
        for entry in MenuBarCatalog.scan() where entry.controllable {
            store.setStaysInBarWhenTucked(entry, stays: false)
        }
        ownChange = false
        rebuildList()
        scheduleRebuild()
    }
}

// MARK: - Row

private final class TuckRuleRowView: CardView {
    private let entry: AppEntry
    private let onToggle: (Bool) -> Void
    private let toggle = NSSwitch()

    init(frame: NSRect, entry: AppEntry, icon: NSImage, subtitle: String,
         isTucked: Bool, enabled: Bool, onToggle: @escaping (Bool) -> Void) {
        self.entry = entry
        self.onToggle = onToggle
        super.init(frame: frame)
        cornerRadius = 10
        fillColor = Theme.card
        lineColor = Theme.hairline

        let iconView = NSImageView(image: icon)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.frame = NSRect(x: 12, y: (frame.height - 28) / 2, width: 28, height: 28)
        addSubview(iconView)

        let title = lbLabel(entry.name, size: 13, weight: .medium)
        title.frame = NSRect(x: 50, y: 7, width: frame.width - 50 - 62, height: 18)
        addSubview(title)

        let sub = lbLabel(subtitle, size: 10.5, color: entry.controllable ? .tertiaryLabelColor : .secondaryLabelColor)
        sub.frame = NSRect(x: 50, y: 25, width: frame.width - 50 - 62, height: 15)
        addSubview(sub)

        toggle.controlSize = .small
        toggle.state = isTucked ? .on : .off
        toggle.isEnabled = enabled
        toggle.toolTip = isTucked ? "已选择收纳（开启顶栏收纳时隐藏）" : "保留在顶栏"
        toggle.target = self
        toggle.action = #selector(toggled)
        toggle.frame = NSRect(x: frame.width - 12 - 36, y: (frame.height - 20) / 2, width: 36, height: 20)
        addSubview(toggle)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func toggled() {
        onToggle(toggle.state == .on)
    }
}

/// Footer with a top hairline (shared shape with the panel footer).
private final class FooterView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        Theme.hairline.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }
}