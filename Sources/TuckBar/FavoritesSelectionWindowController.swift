import AppKit

/// 「选择常用应用」: lists every installed application (disk + running) with a search box and
/// one switch per app, so the user can pick what appears in the panel's 「常用」 section —
/// no longer limited to apps that happen to have a menu bar icon.
final class FavoritesSelectionWindowController: NSObject {
    static let shared = FavoritesSelectionWindowController()
    private let store = AppStore.shared
    private let W: CGFloat = 440
    private let H: CGFloat = 560

    private var panel: KeyPanel!
    private var root: RoundedRootView!
    private var searchField: NSSearchField!
    private var scroll: NSScrollView!
    private var content: FlippedView!
    private var countLabel: NSTextField!
    private var emptyLabel: NSTextField!
    private var keyMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var ownChange = false
    /// Full, alphabetically sorted app list captured when the window opens (stable row order).
    private var allApps: [AppEntry] = []

    // MARK: - Build

    private func buildIfNeeded() {
        guard panel == nil else { return }
        panel = WindowFactory.panel(size: NSSize(width: W, height: H))
        root = RoundedRootView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        panel.contentView = root

        let titleLabel = lbLabel("选择常用应用", size: 18, weight: .bold)
        titleLabel.frame = NSRect(x: 24, y: 18, width: 220, height: 26)
        root.addSubview(titleLabel)

        let subtitle = lbLabel("从应用程序列表里选择要固定在面板「常用」的应用；点图标即可打开，顶栏收纳开启时它们也会保留在顶栏。",
                               size: 11.5, color: .secondaryLabelColor, lines: 2)
        subtitle.frame = NSRect(x: 24, y: 48, width: W - 48, height: 34)
        root.addSubview(subtitle)

        let hairTop = HairlineView(frame: NSRect(x: 0, y: 88, width: W, height: 1))
        root.addSubview(hairTop)

        searchField = NSSearchField()
        searchField.placeholderString = "搜索应用（名称或拼音首字母）…"
        searchField.controlSize = .small
        searchField.font = .systemFont(ofSize: 12.5)
        searchField.focusRingType = .none
        searchField.delegate = self
        searchField.sendsWholeSearchString = false
        searchField.sendsSearchStringImmediately = true
        searchField.frame = NSRect(x: 20, y: 97, width: W - 40, height: 28)
        root.addSubview(searchField)

        let hairSearch = HairlineView(frame: NSRect(x: 0, y: 132, width: W, height: 1))
        root.addSubview(hairSearch)

        let footerH: CGFloat = 56
        scroll = NSScrollView(frame: NSRect(x: 0, y: 133, width: W, height: H - 133 - footerH))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        content = FlippedView(frame: NSRect(x: 0, y: 0, width: W, height: scroll.frame.height))
        scroll.documentView = content
        root.addSubview(scroll)

        emptyLabel = lbLabel("没有匹配的应用，换个关键词或拼音首字母试试。", size: 12, color: .tertiaryLabelColor)
        emptyLabel.alignment = .center
        emptyLabel.frame = NSRect(x: 24, y: 40, width: W - 48, height: 20)
        emptyLabel.isHidden = true
        root.addSubview(emptyLabel)

        let footer = FavFooterView(frame: NSRect(x: 0, y: H - footerH, width: W, height: footerH))
        root.addSubview(footer)

        countLabel = lbLabel("", size: 11, color: .tertiaryLabelColor)
        countLabel.frame = NSRect(x: 18, y: 20, width: 200, height: 16)
        footer.addSubview(countLabel)

        let done = LBButton("完成", style: .primary, fontSize: 12.5, width: 68, height: 28,
                            target: self, action: #selector(closeAction))
        done.frame = NSRect(x: W - 16 - 68, y: 14, width: 68, height: 28)
        footer.addSubview(done)

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .favoritesDidChange, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.panel?.isVisible == true, !self.ownChange else { return }
            self.updateCount()
        })
    }

    // MARK: - Show / close

    func show() {
        buildIfNeeded()
        AppScanner.shared.refreshDiskIfNeeded()
        AppScanner.shared.refreshRunning()
        allApps = AppScanner.shared.mergedEntries().sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        searchField.stringValue = ""
        rebuildList(resetScroll: true)
        panel.centerOnScreen(offsetY: 0)
        panel.clampToScreen()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installMonitor()
    }

    private func installMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel?.isVisible == true else { return event }
            if event.keyCode == 53 { // esc
                self.closeAction()
                return nil
            }
            return event
        }
    }

    private func removeMonitor() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }

    @objc private func closeAction() {
        removeMonitor()
        panel?.orderOut(nil)
    }

    private func filteredApps() -> [AppEntry] {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return allApps }
        let compact = q.filter { $0.isLetter || $0.isNumber }
        return allApps.filter { e in
            if e.lowerName.contains(q) { return true }
            guard !compact.isEmpty else { return false }
            let py = AppScanner.pinyin(of: e.name)
            return py.initials.hasPrefix(compact) || py.full.contains(compact)
        }
    }

    // MARK: - Content

    private func rebuildList(resetScroll: Bool = false) {
        guard content != nil else { return }
        let clip = scroll.contentView as? NSClipView
        let savedOrigin = resetScroll ? .zero : (clip?.bounds.origin ?? .zero)
        content.subviews.forEach { $0.removeFromSuperview() }

        let apps = filteredApps()
        emptyLabel.isHidden = !apps.isEmpty
        scroll.isHidden = apps.isEmpty

        var y: CGFloat = 8
        let rowH: CGFloat = 52
        let padX: CGFloat = 12
        let cardW = W - padX * 2

        for app in apps {
            let row = FavoriteRowView(frame: NSRect(x: padX, y: y, width: cardW, height: rowH - 4),
                                      entry: app, icon: AppScanner.shared.icon(for: app),
                                      isFavorite: store.isFavorite(app.bundleID)) { [weak self] nowFav in
                self?.setFavorite(app, nowFav)
            }
            content.addSubview(row)
            y += rowH
        }
        y += 6

        let contentH = max(y, scroll.contentSize.height)
        content.frame = NSRect(x: 0, y: 0, width: W, height: contentH)
        if let clip {
            let maxY = max(0, contentH - clip.bounds.height)
            clip.scroll(to: NSPoint(x: 0, y: min(max(0, savedOrigin.y), maxY)))
            scroll.reflectScrolledClipView(clip)
        }
        updateCount(total: apps.isEmpty ? allApps.count : nil)
    }

    private func updateCount(total: Int? = nil) {
        let favorited = allApps.filter { store.isFavorite($0.bundleID) }.count
        let totalCount = total ?? allApps.count
        countLabel.stringValue = "常用 \(favorited) / 共 \(totalCount) 个应用"
    }

    private func setFavorite(_ entry: AppEntry, _ favorite: Bool) {
        ownChange = true
        store.setFavorite(entry.bundleID, favorite)
        ownChange = false
        updateCount()
    }
}

extension FavoritesSelectionWindowController: NSSearchFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        rebuildList(resetScroll: true)
    }
}

// MARK: - Row

private final class FavoriteRowView: CardView {
    private let toggle = NSSwitch()
    private let onToggle: (Bool) -> Void

    init(frame: NSRect, entry: AppEntry, icon: NSImage, isFavorite: Bool, onToggle: @escaping (Bool) -> Void) {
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

        let parentPath = entry.url.deletingLastPathComponent().path
        let folder: String
        if parentPath == "/Applications" { folder = "应用程序" }
        else if parentPath.hasPrefix("/System/Applications") { folder = "系统应用程序" }
        else { folder = entry.url.deletingLastPathComponent().lastPathComponent }
        let subText = entry.isRunning ? "\(folder) · 正在运行" : folder
        let sub = lbLabel(subText, size: 10.5, color: .tertiaryLabelColor)
        sub.frame = NSRect(x: 50, y: 25, width: frame.width - 50 - 62, height: 15)
        addSubview(sub)

        toggle.controlSize = .small
        toggle.state = isFavorite ? .on : .off
        toggle.toolTip = isFavorite ? "已固定在面板「常用」" : "未固定在「常用」"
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

private final class FavFooterView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        Theme.hairline.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }
}