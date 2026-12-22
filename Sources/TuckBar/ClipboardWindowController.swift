import AppKit
import Foundation

enum PasteHelper {
    /// The app that was frontmost before TuckBar stole focus, so we can hand focus back before pasting.
    private static weak var targetApp: NSRunningApplication?

    /// Call right before activating TuckBar so we remember where ⌘V should go.
    static func captureFrontmost() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier { return }
        if app.bundleIdentifier == Bundle.main.bundleIdentifier { return }
        targetApp = app
    }

    /// Reactivates the previous app, then posts ⌘V. Requires Accessibility permission.
    static func sendPaste() {
        guard AXPermission.isTrusted else { return }
        if let target = targetApp, !target.isTerminated {
            target.activate(options: [.activateIgnoringOtherApps])
        } else {
            NSApp.hide(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            let src = CGEventSource(stateID: .combinedSessionState)
            let down = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true)
            down?.flags = .maskCommand
            down?.post(tap: .cghidEventTap)
            usleep(30_000)
            let up = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false)
            up?.flags = .maskCommand
            up?.post(tap: .cghidEventTap)
        }
    }
}

/// Split clipboard window: searchable history on the left, preview on the right.
final class ClipboardWindowController: NSObject, NSWindowDelegate, NSSearchFieldDelegate {
    static let shared = ClipboardWindowController()
    private let store = AppStore.shared
    private let W: CGFloat = 820
    private let H: CGFloat = 560
    private let sidebarW: CGFloat = 320

    private var panel: KeyPanel!
    private var root: RoundedRootView!
    private var sidebar: SidebarBgView!
    private var titleLabel: NSTextField!
    private var countLabel: NSTextField!
    private var searchField: NSSearchField!
    private var listScroll: NSScrollView!
    private var listDoc: FlippedView!
    private var metaLabel: NSTextField!
    private var previewCard: CardView!
    private var previewScroll: NSScrollView!
    private var previewTextView: NSTextView!
    private var previewImageView: NSImageView!
    private var emptyLabel: NSTextField!
    private var pinButton: LBButton!
    private var copyButton: LBButton!
    private var noteButton: LBButton!
    private var hintBar: BottomHintBar!

    private var visible: [ClipItem] = []
    private var rows: [ClipboardRowView] = []
    private var selectedID: String?
    private var selectedIndex: Int?
    private var keyMonitor: Any?
    private var observer: NSObjectProtocol?
    private var ignoreResignUntil: Date = .distantPast

    private var selectedClip: ClipItem? {
        guard let i = selectedIndex, visible.indices.contains(i) else { return nil }
        return visible[i]
    }

    // MARK: - Build

    private func buildIfNeeded() {
        guard panel == nil else { return }
        panel = WindowFactory.panel(size: NSSize(width: W, height: H))
        panel.delegate = self
        root = RoundedRootView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        panel.contentView = root

        sidebar = SidebarBgView(frame: NSRect(x: 0, y: 0, width: sidebarW, height: H - 32))
        root.addSubview(sidebar)

        titleLabel = lbLabel("剪贴板", size: 17, weight: .bold)
        titleLabel.frame = NSRect(x: 16, y: 14, width: 160, height: 24)
        sidebar.addSubview(titleLabel)

        countLabel = lbLabel("0 条", size: 11.5, weight: .medium, color: .tertiaryLabelColor)
        countLabel.alignment = .right
        countLabel.frame = NSRect(x: sidebarW - 16 - 90, y: 19, width: 90, height: 16)
        sidebar.addSubview(countLabel)

        searchField = NSSearchField()
        searchField.placeholderString = "搜索剪贴板…"
        searchField.controlSize = .small
        searchField.font = .systemFont(ofSize: 12.5)
        searchField.focusRingType = .none
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.frame = NSRect(x: 14, y: 48, width: sidebarW - 28, height: 28)
        sidebar.addSubview(searchField)

        listScroll = NSScrollView()
        listScroll.frame = NSRect(x: 0, y: 86, width: sidebarW, height: H - 32 - 86)
        listScroll.drawsBackground = false
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.scrollerStyle = .overlay
        listScroll.borderType = .noBorder
        listDoc = FlippedView(frame: NSRect(x: 0, y: 0, width: sidebarW, height: listScroll.frame.height))
        listScroll.documentView = listDoc
        sidebar.addSubview(listScroll)

        // Preview meta header
        metaLabel = lbLabel("", size: 12, weight: .medium, color: .secondaryLabelColor)
        metaLabel.frame = NSRect(x: 336, y: 19, width: 380, height: 18)
        root.addSubview(metaLabel)

        pinButton = LBButton(symbol: "pin", style: .ghost, symbolSize: 13,
                             width: 28, height: 28, target: self, action: #selector(togglePinAction))
        pinButton.toolTip = "置顶 / 取消置顶 (⌘P)"
        pinButton.frame = NSRect(x: W - 16 - 28 - 34, y: 12, width: 28, height: 28)
        root.addSubview(pinButton)

        let closeBtn = LBButton(symbol: "xmark", style: .ghost, symbolSize: 12,
                                width: 28, height: 28, target: self, action: #selector(closeAction))
        closeBtn.toolTip = "关闭 (esc)"
        closeBtn.frame = NSRect(x: W - 16 - 28, y: 12, width: 28, height: 28)
        root.addSubview(closeBtn)

        // Preview card
        previewCard = CardView(frame: NSRect(x: 336, y: 48, width: 468, height: 414))
        previewCard.cornerRadius = 12
        root.addSubview(previewCard)

        previewTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 468, height: 414))
        previewTextView.isEditable = false
        previewTextView.isSelectable = true
        previewTextView.drawsBackground = false
        previewTextView.textContainerInset = NSSize(width: 14, height: 14)
        previewTextView.isVerticallyResizable = true
        previewTextView.isHorizontallyResizable = false
        previewTextView.autoresizingMask = [.width]
        previewTextView.textContainer?.widthTracksTextView = true
        previewTextView.textContainer?.containerSize = NSSize(width: CGFloat(440), height: CGFloat.greatestFiniteMagnitude)

        previewScroll = NSScrollView(frame: previewCard.bounds)
        previewScroll.drawsBackground = false
        previewScroll.hasVerticalScroller = true
        previewScroll.autohidesScrollers = true
        previewScroll.scrollerStyle = .overlay
        previewScroll.borderType = .noBorder
        previewScroll.documentView = previewTextView
        previewCard.addSubview(previewScroll)

        previewImageView = NSImageView(frame: previewCard.bounds.insetBy(dx: 14, dy: 14))
        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewImageView.imageAlignment = .alignCenter
        previewImageView.imageFrameStyle = .none
        previewImageView.isEditable = false
        previewImageView.isHidden = true
        previewCard.addSubview(previewImageView)

        emptyLabel = lbLabel("还没有剪贴板记录", size: 14, weight: .medium, color: .secondaryLabelColor, lines: 3)
        emptyLabel.alignment = .center
        emptyLabel.frame = NSRect(x: 336, y: 200, width: 468, height: 76)
        root.addSubview(emptyLabel)

        // Action row
        copyButton = LBButton("复制并粘贴  ↩", style: .primary, fontSize: 12.5,
                              width: 132, height: 30, target: self, action: #selector(copyAndPasteAction))
        copyButton.frame = NSRect(x: W - 16 - 132, y: 470, width: 132, height: 30)
        root.addSubview(copyButton)

        noteButton = LBButton("存为笔记  ⌘S", symbol: "note.text", style: .secondary, fontSize: 12, symbolSize: 11,
                              width: 116, height: 30, target: self, action: #selector(noteFromClipAction))
        noteButton.frame = NSRect(x: W - 16 - 132 - 8 - 116, y: 470, width: 116, height: 30)
        root.addSubview(noteButton)

        hintBar = BottomHintBar(frame: NSRect(x: 0, y: H - 32, width: W, height: 32))
        hintBar.text = "↑↓ 选择    ↩ 复制并粘贴    ⌘S 存为笔记    ⌘P 置顶    ⌘⌫ 删除    esc 关闭"
        root.addSubview(hintBar)

        observer = NotificationCenter.default.addObserver(forName: .clipsDidChange, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.panel.isVisible else { return }
            self.reloadData(preserveScroll: true)
        }
    }

    // MARK: - Show / hide

    func show() {
        buildIfNeeded()
        store.capturePasteboardIfNeeded()
        searchField.stringValue = ""
        if selectedID == nil { selectedID = store.filteredClips(query: "").first?.id }
        reloadData(preserveScroll: false)
        panel.centerOnScreen(offsetY: 0)
        panel.clampToScreen()
        ignoreResignUntil = Date().addingTimeInterval(0.45)
        hintBar.text = AXPermission.isTrusted
            ? "↑↓ 选择    ↩ 复制并粘贴    ⌘S 存为笔记    ⌘P 置顶    ⌘⌫ 删除    esc 关闭"
            : "↑↓ 选择    ↩ 复制（自动粘贴需开启系统设置 → 隐私与安全性 → 辅助功能）    esc 关闭"
        PasteHelper.captureFrontmost()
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

    private var searchIsEditing: Bool {
        guard let fr = panel.firstResponder as? NSView else { return false }
        return fr === searchField.currentEditor()
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = flags.contains(.command)
        switch event.keyCode {
        case 53: // esc
            hide()
            return true
        case 125: // down
            if let i = selectedIndex { select(index: min(i + 1, visible.count - 1)) }
            return true
        case 126: // up
            if let i = selectedIndex { select(index: max(i - 1, 0)) }
            return true
        case 36, 76: // return / enter
            copyAndPaste()
            return true
        case 51, 117: // delete / forward delete
            if cmd && !searchIsEditing {
                deleteSelected()
                return true
            }
            return false
        default:
            break
        }
        if cmd {
            switch event.charactersIgnoringModifiers?.lowercased() ?? "" {
            case "s":
                noteFromClipAction()
                return true
            case "p":
                togglePinAction()
                return true
            case "w":
                hide()
                return true
            default:
                break
            }
        }
        return false
    }

    // MARK: - Delegate

    func windowDidBecomeKey(_ notification: Notification) { installMonitor() }
    func windowDidResignKey(_ notification: Notification) {
        if Date() < ignoreResignUntil { return }
        hide()
    }
    func controlTextDidChange(_ obj: Notification) {
        reloadData(preserveScroll: false, keepSelectionIndex: true)
    }

    // MARK: - Data

    private func reloadData(preserveScroll: Bool, keepSelectionIndex: Bool = false) {
        visible = store.filteredClips(query: searchField.stringValue)
        let oldScrollY = listScroll.contentView.bounds.origin.y
        let oldSelectedIndex = selectedIndex

        if let sid = selectedID, let idx = visible.firstIndex(where: { $0.id == sid }) {
            selectedIndex = idx
        } else if keepSelectionIndex, let oi = oldSelectedIndex, !visible.isEmpty {
            selectedIndex = min(oi, visible.count - 1)
            selectedID = visible[selectedIndex!].id
        } else {
            selectedIndex = visible.isEmpty ? nil : 0
            selectedID = visible.first?.id
        }

        listDoc.subviews.forEach { $0.removeFromSuperview() }
        rows.removeAll()

        let rowH: CGFloat = 64
        for (i, item) in visible.enumerated() {
            let row = ClipboardRowView(frame: NSRect(x: 0, y: CGFloat(i) * rowH, width: sidebarW, height: rowH))
            let image: NSImage? = item.kind == .image ? store.imageData(for: item).flatMap { NSImage(data: $0) } : nil
            row.configure(item: item, image: image)
            row.isSelected = (i == selectedIndex)
            row.onClick = { [weak self] in self?.select(index: i) }
            listDoc.addSubview(row)
            rows.append(row)
        }
        listDoc.frame = NSRect(x: 0, y: 0, width: sidebarW,
                               height: max(CGFloat(visible.count) * rowH, listScroll.contentSize.height))
        if preserveScroll {
            listScroll.contentView.scroll(to: NSPoint(x: 0, y: min(oldScrollY, max(0, listDoc.frame.height - listScroll.contentSize.height))))
            listScroll.reflectScrolledClipView(listScroll.contentView)
        }

        countLabel.stringValue = "\(store.clips.count) 条"
        updatePreview()
    }

    private func select(index: Int) {
        guard visible.indices.contains(index) else { return }
        selectedIndex = index
        selectedID = visible[index].id
        for (i, r) in rows.enumerated() { r.isSelected = (i == index) }
        updatePreview()
        if rows.indices.contains(index) {
            listDoc.scrollToVisible(rows[index].frame)
        }
    }

    private func updatePreview() {
        guard let clip = selectedClip else {
            metaLabel.stringValue = ""
            previewCard.isHidden = true
            previewImageView.isHidden = true
            previewScroll.isHidden = true
            emptyLabel.isHidden = false
            if store.clips.isEmpty {
                emptyLabel.stringValue = "还没有剪贴板记录\n\n复制任意文字、图片或文件，\n它们就会出现在这里。"
            } else {
                emptyLabel.stringValue = "没有匹配的内容\n\n换个关键词试试。"
            }
            copyButton.isEnabled = false
            noteButton.isEnabled = false
            pinButton.isEnabled = false
            return
        }

        copyButton.isEnabled = true
        noteButton.isEnabled = true
        pinButton.isEnabled = true
        emptyLabel.isHidden = true
        previewCard.isHidden = false
        metaLabel.stringValue = metaText(for: clip)
        pinButton.image = lbSymbolImage(clip.pinned ? "pin.fill" : "pin", size: 13, weight: .medium,
                                        color: clip.pinned ? Theme.accent : NSColor.secondaryLabelColor)

        switch clip.kind {
        case .image:
            previewScroll.isHidden = true
            previewImageView.isHidden = false
            previewImageView.image = store.imageData(for: clip).flatMap { NSImage(data: $0) }
        default:
            previewImageView.isHidden = true
            previewScroll.isHidden = false
            previewTextView.textStorage?.setAttributedString(previewText(for: clip))
            previewTextView.scrollToBeginningOfDocument(nil)
        }
    }

    private func previewText(for clip: ClipItem) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 4
        para.lineBreakMode = .byWordWrapping
        let font = NSFont.systemFont(ofSize: clip.kind == .url ? 15 : 14, weight: .regular)
        var content = clip.text
        if clip.kind == .file {
            content = clip.text.split(separator: "\n").map { "▸  \($0)" }.joined(separator: "\n\n")
        }
        let color: NSColor = clip.kind == .url ? NSColor.linkColor : NSColor.labelColor
        return NSAttributedString(string: content, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: para])
    }

    private func metaText(for clip: ClipItem) -> String {
        var parts: [String] = [clip.kindTitle]
        switch clip.kind {
        case .text:
            parts.append("\(clip.text.count) 字符")
        case .url:
            if let host = URL(string: clip.text.trimmingCharacters(in: .whitespacesAndNewlines))?.host { parts.append(host) }
        case .file:
            parts.append("\(clip.text.split(separator: "\n").count) 个文件")
            parts.append("\(clip.text.count) 字符")
        case .image:
            if let data = store.imageData(for: clip), let img = NSImage(data: data), let rep = img.representations.first {
                parts.append("\(rep.pixelsWide) × \(rep.pixelsHigh)")
            }
            if let data = store.imageData(for: clip) {
                parts.append(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))
            }
        }
        parts.append(TimeFormat.relative(clip.createdAt))
        if clip.pinned { parts.append("已置顶") }
        return parts.joined(separator: "  ·  ")
    }

    // MARK: - Actions

    @objc private func closeAction() { hide() }

    @objc private func copyAndPasteAction() { copyAndPaste() }

    private func copyAndPaste() {
        guard let clip = selectedClip else { return }
        let ok = store.copyClipToPasteboard(clip)
        guard ok else {
            HUD.shared.show("内容已不可用")
            return
        }
        let canPaste = AXPermission.isTrusted
        hide()
        if canPaste {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                PasteHelper.sendPaste()
            }
        } else {
            AXPermission.prompt()
            HUD.shared.show("已复制；自动粘贴需要开启「辅助功能」权限")
        }
    }

    @objc private func togglePinAction() {
        guard let clip = selectedClip else { return }
        store.toggleClipPin(id: clip.id)
        HUD.shared.show(clip.pinned ? "已取消置顶" : "已置顶")
        reloadData(preserveScroll: true)
    }

    @objc private func noteFromClipAction() {
        guard let clip = selectedClip else { return }
        guard let note = store.noteFromClip(clip) else {
            HUD.shared.show("这一步没能存成笔记")
            return
        }
        hide()
        NotesWindowController.shared.showNote(id: note.id)
        HUD.shared.show("已存为笔记")
    }

    private func deleteSelected() {
        guard let clip = selectedClip else { return }
        store.deleteClip(id: clip.id)
        selectedID = nil
        reloadData(preserveScroll: false)
        HUD.shared.show("已删除")
    }
}

// MARK: - Row view

final class ClipboardRowView: NSView {
    private var item: ClipItem?
    private var thumb: NSImage?
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    var onClick: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    override var isFlipped: Bool { true }

    func configure(item: ClipItem, image: NSImage?) {
        self.item = item
        self.thumb = image
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingAreaRef { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingAreaRef = t
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { onClick?() }

    override func draw(_ dirtyRect: NSRect) {
        guard let item else { return }
        let card = bounds.insetBy(dx: 7, dy: 3)
        if isSelected {
            let p = NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10)
            Theme.accentSoft.setFill()
            p.fill()
            Theme.accentBorder.setStroke()
            p.lineWidth = 1
            p.stroke()
        } else if isHovered {
            Theme.subtleFill.setFill()
            NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10).fill()
        }

        let tileRect = NSRect(x: 14, y: bounds.midY - 17, width: 34, height: 34)
        if item.kind == .image, let thumb {
            let imgRect = tileRect.insetBy(dx: -2, dy: -2)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: imgRect, xRadius: 8, yRadius: 8).addClip()
            thumb.draw(in: imgRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        } else {
            Theme.subtleFill.setFill()
            NSBezierPath(roundedRect: tileRect, xRadius: 9, yRadius: 9).fill()
            let img = lbSymbolImage(item.kindSymbol, size: 15, weight: .medium,
                                    color: item.pinned ? Theme.accent : NSColor.secondaryLabelColor)
            let sz = img.size
            img.draw(in: NSRect(x: tileRect.midX - sz.width / 2, y: tileRect.midY - sz.height / 2,
                                width: sz.width, height: sz.height))
        }

        let textX = tileRect.maxX + 12
        let textW = bounds.width - textX - 28
        let titlePara = NSMutableParagraphStyle()
        titlePara.lineBreakMode = .byTruncatingTail
        let title = item.previewTitle.replacingOccurrences(of: "\n", with: " ")
        (title as NSString).draw(in: NSRect(x: textX, y: 12, width: textW, height: 19),
                                 withAttributes: [
                                    .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                                    .foregroundColor: NSColor.labelColor,
                                    .paragraphStyle: titlePara
                                 ])
        let sub = "\(item.kindTitle)  ·  \(TimeFormat.relative(item.createdAt))"
        let subPara = NSMutableParagraphStyle()
        subPara.lineBreakMode = .byTruncatingTail
        (sub as NSString).draw(in: NSRect(x: textX, y: 34, width: textW, height: 16),
                               withAttributes: [
                                .font: NSFont.systemFont(ofSize: 11),
                                .foregroundColor: NSColor.tertiaryLabelColor,
                                .paragraphStyle: subPara
                               ])

        if item.pinned {
            let pin = lbSymbolImage("pin.fill", size: 10, weight: .semibold, color: Theme.accent)
            pin.draw(in: NSRect(x: bounds.width - 26, y: 13, width: 12, height: 12))
        }
    }
}

// MARK: - Shared small views

final class SidebarBgView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        Theme.sidebar.setFill()
        bounds.fill()
        Theme.hairline.setFill()
        NSRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height).fill()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

final class BottomHintBar: NSView {
    var text = "" { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        Theme.hairline.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.tertiaryLabelColor,
            .paragraphStyle: para
        ]
        let str = text as NSString
        let sz = str.size(withAttributes: attrs)
        str.draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2), withAttributes: attrs)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}