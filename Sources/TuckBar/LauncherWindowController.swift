import AppKit
import Foundation

/// Spotlight-like application launcher with pinyin search.
final class LauncherWindowController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    static let shared = LauncherWindowController()
    private let store = AppStore.shared
    private let W: CGFloat = 780
    private let H: CGFloat = 560

    var onShowClipboard: (() -> Void)?
    var onShowNotes: (() -> Void)?
    var onShowPanel: (() -> Void)?
    var onShowShelf: (() -> Void)?

    private var panel: KeyPanel!
    private var root: RoundedRootView!
    private var searchCard: CardView!
    private var searchField: NSTextField!
    private var scrollView: NSScrollView!
    private var docView: FlippedView!
    private var footerName: NSTextField!
    private var footerHint: NSTextField!

    private var selectable: [AppEntry] = []
    private var gridInfos: [(grid: AppGridView, start: Int)] = []
    private var selectedIndex: Int?
    private var keyMonitor: Any?
    private var lastQuery = ""
    private var ignoreResignUntil: Date = .distantPast

    func setCounts(clipboardCount: Int, noteCount: Int) {
        _ = clipboardCount
        _ = noteCount
    }

    // MARK: - Build

    private func buildIfNeeded() {
        guard panel == nil else { return }
        panel = WindowFactory.panel(size: NSSize(width: W, height: H))
        panel.delegate = self
        root = RoundedRootView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        panel.contentView = root

        searchCard = CardView(frame: NSRect(x: 18, y: 16, width: W - 36, height: 46))
        searchCard.cornerRadius = 12
        searchCard.lineColor = Theme.hairline
        root.addSubview(searchCard)

        let magnifier = NSImageView(image: lbSymbolImage("magnifyingglass", size: 17, weight: .medium,
                                                         color: NSColor.tertiaryLabelColor))
        magnifier.frame = NSRect(x: 16, y: 12, width: 22, height: 22)
        searchCard.addSubview(magnifier)

        searchField = NSTextField()
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 19, weight: .regular)
        searchField.textColor = .labelColor
        searchField.placeholderAttributedString = NSAttributedString(
            string: "搜索应用，或输入拼音首字母…",
            attributes: [.font: NSFont.systemFont(ofSize: 19),
                         .foregroundColor: NSColor.tertiaryLabelColor])
        searchField.delegate = self
        searchField.cell?.isScrollable = true
        searchField.cell?.wraps = false
        searchField.cell?.usesSingleLineMode = true
        searchField.frame = NSRect(x: 46, y: 9, width: W - 36 - 60, height: 28)
        searchCard.addSubview(searchField)

        // Quick chips
        let chipDefs: [(String, String, Selector)] = [
            ("剪贴板", "doc.on.clipboard", #selector(openClipboardAction)),
            ("笔记", "note.text", #selector(openNotesAction)),
            ("收纳面板", "rectangle.topthird.inset.filled", #selector(openPanelAction)),
            ("暂存架", "tray.and.arrow.down", #selector(openShelfAction))
        ]
        var cx: CGFloat = 18
        for (title, symbol, sel) in chipDefs {
            let chip = LBButton(title, symbol: symbol, style: .secondary, fontSize: 11.5, symbolSize: 11,
                                width: nil, height: 28, target: self, action: sel)
            chip.frame = NSRect(x: cx, y: 72, width: 100, height: 28)
            root.addSubview(chip)
            cx += 108
        }
        let hint = lbLabel("输入拼音首字母也能找到，例如 wx → 微信", size: 11, color: .tertiaryLabelColor)
        hint.alignment = .right
        hint.frame = NSRect(x: W - 18 - 300, y: 78, width: 300, height: 16)
        root.addSubview(hint)

        // Results scroll
        scrollView = NSScrollView()
        scrollView.frame = NSRect(x: 0, y: 110, width: W, height: H - 110 - 46)
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        docView = FlippedView(frame: NSRect(x: 0, y: 0, width: W, height: scrollView.frame.height))
        scrollView.documentView = docView
        root.addSubview(scrollView)

        // Footer
        let hair = HairlineView(frame: NSRect(x: 0, y: H - 46, width: W, height: 1))
        root.addSubview(hair)

        footerName = lbLabel("", size: 12.5, weight: .semibold)
        footerName.frame = NSRect(x: 20, y: H - 31, width: 420, height: 18)
        root.addSubview(footerName)

        footerHint = lbLabel("↑↓ 选择    ↩ 打开    esc 关闭", size: 11, weight: .medium, color: .tertiaryLabelColor)
        footerHint.alignment = .right
        footerHint.frame = NSRect(x: W - 20 - 260, y: H - 30, width: 260, height: 16)
        root.addSubview(footerHint)
    }

    // MARK: - Show / hide

    func show() {
        buildIfNeeded()
        AppScanner.shared.refreshDiskIfNeeded()
        AppScanner.shared.refreshRunning()
        searchField.stringValue = ""
        lastQuery = ""
        reloadResults()
        panel.centerOnScreen(offsetY: 80)
        panel.clampToScreen()
        ignoreResignUntil = Date().addingTimeInterval(0.45)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(searchField)
    }

    func hide() {
        removeMonitor()
        panel?.orderOut(nil)
    }

    private func installMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            return self.handleKey(event) ? nil : event
        }
    }

    private func removeMonitor() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53: // esc
            hide()
            return true
        case 125, 124: // down / right
            moveSelection(1)
            return true
        case 126, 123: // up / left
            moveSelection(-1)
            return true
        case 36, 76: // return
            openSelected()
            return true
        default:
            return false
        }
    }

    // MARK: - Delegate

    func windowDidBecomeKey(_ notification: Notification) { installMonitor() }
    func windowDidResignKey(_ notification: Notification) {
        if Date() < ignoreResignUntil { return }
        hide()
    }

    func controlTextDidChange(_ obj: Notification) {
        reloadResults()
    }

    // MARK: - Data

    private func reloadResults() {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        docView.subviews.forEach { $0.removeFromSuperview() }
        gridInfos = []
        selectable = []
        var y: CGFloat = 6

        func addHeader(_ title: String, count: Int) {
            let t = lbLabel(title, size: 13, weight: .semibold)
            t.frame = NSRect(x: 22, y: y, width: 300, height: 18)
            docView.addSubview(t)
            let c = lbLabel("\(count)", size: 11.5, weight: .medium, color: .tertiaryLabelColor)
            c.alignment = .right
            c.frame = NSRect(x: W - 22 - 100, y: y + 1, width: 100, height: 16)
            docView.addSubview(c)
            y += 24
        }

        func addHint(_ text: String) {
            let l = lbLabel(text, size: 12.5, color: .tertiaryLabelColor)
            l.frame = NSRect(x: 22, y: y + 4, width: W - 44, height: 20)
            docView.addSubview(l)
            y += 36
        }

        func addSection(_ entries: [AppEntry]) {
            let grid = AppGridView()
            grid.configure(cellWidth: 104, cellHeight: 106, iconSize: 54, nameFontSize: 12, maxColumns: 6)
            grid.frame = NSRect(x: 12, y: y, width: W - 24, height: 0)
            grid.onOpen = { [weak self] entry in self?.open(entry) }
            let start = selectable.count
            selectable.append(contentsOf: entries)
            grid.setEntries(entries)
            docView.addSubview(grid)
            gridInfos.append((grid, start))
            y = grid.frame.maxY + 4
        }

        if !query.isEmpty {
            let results = AppScanner.shared.search(query)
            addHeader("搜索结果", count: results.count)
            if results.isEmpty {
                addHint("没有找到匹配的应用，换一个名字或拼音首字母试试。")
            } else {
                addSection(results)
            }
        } else {
            let recents: [AppEntry] = store.recentBundleIDs.compactMap { AppScanner.shared.entry(forBundleID: $0) }
            if !recents.isEmpty {
                addHeader("最近使用", count: recents.count)
                addSection(recents)
            }
            let all = AppScanner.shared.mergedEntries()
            addHeader("全部应用", count: all.count)
            addSection(all)
        }

        docView.frame = NSRect(x: 0, y: 0, width: W, height: max(y + 10, scrollView.contentSize.height))
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 0))
        scrollView.reflectScrolledClipView(scrollView.contentView)

        selectedIndex = selectable.isEmpty ? nil : 0
        updateSelectionUI(scroll: false)
        lastQuery = query
    }

    private func moveSelection(_ delta: Int) {
        guard !selectable.isEmpty else { return }
        let current = selectedIndex ?? 0
        let next = max(0, min(selectable.count - 1, current + delta))
        selectedIndex = next
        updateSelectionUI(scroll: true)
    }

    private func updateSelectionUI(scroll: Bool) {
        for info in gridInfos {
            let end = info.start + info.grid.entries.count
            if let idx = selectedIndex, idx >= info.start, idx < end {
                info.grid.selectedIndex = idx - info.start
            } else {
                info.grid.selectedIndex = nil
            }
        }
        guard let idx = selectedIndex, selectable.indices.contains(idx) else {
            footerName.stringValue = ""
            return
        }
        let entry = selectable[idx]
        footerName.stringValue = entry.isRunning ? "\(entry.name)  ·  运行中" : entry.name
        if scroll {
            for info in gridInfos {
                let end = info.start + info.grid.entries.count
                if idx >= info.start, idx < end {
                    info.grid.scrollToVisible(info.grid.cellRect(idx - info.start))
                    break
                }
            }
        }
    }

    private func openSelected() {
        guard let idx = selectedIndex, selectable.indices.contains(idx) else { return }
        open(selectable[idx])
    }

    private func open(_ entry: AppEntry) {
        AppScanner.shared.open(entry)
        hide()
    }

    // MARK: - Actions

    @objc private func openClipboardAction() { hide(); onShowClipboard?() }
    @objc private func openNotesAction() { hide(); onShowNotes?() }
    @objc private func openPanelAction() { hide(); onShowPanel?() }
    @objc private func openShelfAction() { hide(); onShowShelf?() }
}