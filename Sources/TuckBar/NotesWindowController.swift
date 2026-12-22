import AppKit
import Foundation

// MARK: - Markdown styling

enum MarkdownStyler {
    static let bodyFont = NSFont.systemFont(ofSize: 14.5, weight: .regular)

    static func paragraphStyle(spacing: CGFloat = 5, before: CGFloat = 0, after: CGFloat = 6) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = spacing
        p.paragraphSpacing = after
        p.paragraphSpacingBefore = before
        p.lineBreakMode = .byWordWrapping
        return p
    }

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: bodyFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraphStyle()]
    }

    static func style(_ text: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        guard !text.isEmpty else { return result }
        let lines = text.components(separatedBy: "\n")
        for (idx, line) in lines.enumerated() {
            let para = paragraphStyle()
            var font: NSFont = bodyFont
            var color: NSColor = .labelColor
            var checked = false
            var checkboxPrefix = 0
            var headingPrefix = 0

            if line.hasPrefix("### ") {
                font = .systemFont(ofSize: 16.5, weight: .semibold)
                para.paragraphSpacingBefore = 6
                headingPrefix = 4
            } else if line.hasPrefix("## ") {
                font = .systemFont(ofSize: 19, weight: .bold)
                para.paragraphSpacingBefore = 10
                headingPrefix = 3
            } else if line.hasPrefix("# ") {
                font = .systemFont(ofSize: 23, weight: .bold)
                para.paragraphSpacingBefore = 8
                para.paragraphSpacing = 8
                headingPrefix = 2
            } else if line.hasPrefix("- [ ]") {
                checkboxPrefix = 5
            } else if line.hasPrefix("- [x]") || line.hasPrefix("- [X]") {
                checkboxPrefix = 5
                checked = true
                color = .secondaryLabelColor
            } else if line.hasPrefix("> ") {
                color = .secondaryLabelColor
            }

            var attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: para
            ]
            if checked {
                attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                attrs[.strikethroughColor] = NSColor.tertiaryLabelColor
            }
            let chunk = NSMutableAttributedString(string: line, attributes: attrs)

            if checkboxPrefix > 0, line.count >= checkboxPrefix {
                chunk.addAttributes([
                    .font: NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .semibold),
                    .foregroundColor: Theme.accent,
                    .strikethroughStyle: 0
                ], range: NSRange(location: 0, length: checkboxPrefix))
            }
            if headingPrefix > 0, line.count >= headingPrefix {
                chunk.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor,
                                   range: NSRange(location: 0, length: headingPrefix))
            }
            applyInlineFormatting(to: chunk)
            result.append(chunk)

            if idx < lines.count - 1 {
                result.append(NSAttributedString(string: "\n", attributes: [
                    .font: bodyFont,
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: para
                ]))
            }
        }
        return result
    }

    static func applyInlineFormatting(to chunk: NSMutableAttributedString) {
        let s = chunk.string
        let ns = s as NSString
        let full = NSRange(location: 0, length: ns.length)
        guard full.length > 0 else { return }

        if let regex = try? NSRegularExpression(pattern: "\\*\\*([^*\\n]+)\\*\\*") {
            for m in regex.matches(in: s, range: full) {
                let inner = m.range(at: 1)
                guard inner.location < full.length else { continue }
                if let f = chunk.attribute(.font, at: inner.location, effectiveRange: nil) as? NSFont {
                    chunk.addAttribute(.font,
                                       value: NSFont.systemFont(ofSize: f.pointSize, weight: .bold),
                                       range: m.range)
                }
            }
        }
        if let regex = try? NSRegularExpression(pattern: "`([^`\\n]+)`") {
            for m in regex.matches(in: s, range: full) {
                let inner = m.range(at: 1)
                guard inner.location < full.length else { continue }
                if let f = chunk.attribute(.font, at: inner.location, effectiveRange: nil) as? NSFont {
                    chunk.addAttributes([
                        .font: NSFont.monospacedSystemFont(ofSize: max(f.pointSize - 1.5, 11), weight: .regular),
                        .foregroundColor: Theme.accent,
                        .backgroundColor: Theme.subtleFill
                    ], range: m.range)
                }
            }
        }
    }
}

/// NSTextView that toggles Markdown checkboxes when you click them.
final class MarkdownTextView: NSTextView {
    override func mouseDown(with event: NSEvent) {
        if toggleCheckboxIfNeeded(with: event) { return }
        super.mouseDown(with: event)
    }

    private func toggleCheckboxIfNeeded(with event: NSEvent) -> Bool {
        guard let lm = layoutManager, let tc = textContainer else { return false }
        let p = convert(event.locationInWindow, from: nil)
        let origin = textContainerOrigin
        let pt = NSPoint(x: p.x - origin.x, y: p.y - origin.y)
        let glyphIndex = lm.glyphIndex(for: pt, in: tc)
        let charIndex = lm.characterIndexForGlyph(at: glyphIndex)
        let ns = string as NSString
        guard ns.length > 0 else { return false }
        let ci = min(max(charIndex, 0), ns.length - 1)
        let lineRange = ns.lineRange(for: NSRange(location: ci, length: 0))
        guard let lineRangeObj = Range(lineRange, in: string) else { return false }
        let line = String(string[lineRangeObj])
        var tokenRange: NSRange?
        for token in ["- [ ]", "- [x]", "- [X]"] {
            if let r = line.range(of: token) {
                let offset = line.utf16.distance(from: line.startIndex, to: r.lowerBound)
                tokenRange = NSRange(location: lineRange.location + offset, length: 5)
                break
            }
        }
        guard let tr = tokenRange else { return false }
        // Click on the checkbox token itself toggles it.
        guard ci >= tr.location - 1 && ci <= tr.location + tr.length else { return false }
        let old = ns.substring(with: tr)
        let new = old == "- [ ]" ? "- [x]" : "- [ ]"
        if shouldChangeText(in: tr, replacementString: new) {
            replaceCharacters(in: tr, with: new)
            didChangeText()
        }
        return true
    }
}

// MARK: - Notes window

final class NotesWindowController: NSObject, NSWindowDelegate, NSSearchFieldDelegate, NSTextFieldDelegate, NSTextViewDelegate {
    static let shared = NotesWindowController()
    private let store = AppStore.shared
    private let W: CGFloat = 960
    private let H: CGFloat = 640
    private let sidebarW: CGFloat = 288

    private var panel: KeyPanel!
    private var root: RoundedRootView!
    private var sidebar: SidebarBgView!
    private var sidebarDoc: FlippedView!
    private var sidebarScroll: NSScrollView!
    private var searchField: NSSearchField!
    private var countLabel: NSTextField!
    private var newButton: LBButton!

    private var titleField: NSTextField!
    private var bodyTextView: MarkdownTextView!
    private var bodyScroll: NSScrollView!
    private var dateLabel: NSTextField!
    private var progressLabel: NSTextField!
    private var statusLabel: NSTextField!
    private var pinButton: LBButton!
    private var deleteButton: LBButton!
    private var copyButton: LBButton!
    private var closeButton: LBButton!
    private var colorDots: [NoteColorDot] = []
    private var keyMonitor: Any?
    private var hairlineTop: HairlineView!
    private var hairlineBottom: HairlineView!
    private var emptyView: EmptyNotesView!

    private var noteID: String?
    private var rows: [NoteRowView] = []
    private var observer: NSObjectProtocol?
    private var saveTimer: Timer?
    private var isStyling = false
    private var pendingFocusID: String?
    private var editorViews: [NSView] = []

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()

    // MARK: - Build

    private func buildIfNeeded() {
        guard panel == nil else { return }
        panel = WindowFactory.panel(size: NSSize(width: W, height: H))
        panel.delegate = self
        root = RoundedRootView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        panel.contentView = root

        // ---- Sidebar ----
        sidebar = SidebarBgView(frame: NSRect(x: 0, y: 0, width: sidebarW, height: H))
        root.addSubview(sidebar)

        let titleLabel = lbLabel("笔记", size: 17, weight: .bold)
        titleLabel.frame = NSRect(x: 16, y: 14, width: 100, height: 24)
        sidebar.addSubview(titleLabel)

        countLabel = lbLabel("0 篇", size: 11.5, weight: .medium, color: .tertiaryLabelColor)
        countLabel.alignment = .right
        countLabel.frame = NSRect(x: sidebarW - 16 - 90, y: 19, width: 90, height: 16)
        sidebar.addSubview(countLabel)

        newButton = LBButton("新建", symbol: "plus", style: .primary, fontSize: 12, symbolSize: 11,
                             width: 72, height: 28, target: self, action: #selector(newNoteAction))
        newButton.frame = NSRect(x: sidebarW - 16 - 72, y: 46, width: 72, height: 28)
        sidebar.addSubview(newButton)

        searchField = NSSearchField()
        searchField.placeholderString = "搜索笔记…"
        searchField.controlSize = .small
        searchField.font = .systemFont(ofSize: 12.5)
        searchField.focusRingType = .none
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.frame = NSRect(x: 14, y: 80, width: sidebarW - 28, height: 28)
        sidebar.addSubview(searchField)

        sidebarScroll = NSScrollView()
        sidebarScroll.frame = NSRect(x: 0, y: 114, width: sidebarW, height: H - 114)
        sidebarScroll.drawsBackground = false
        sidebarScroll.hasVerticalScroller = true
        sidebarScroll.autohidesScrollers = true
        sidebarScroll.scrollerStyle = .overlay
        sidebarScroll.borderType = .noBorder
        sidebarDoc = FlippedView(frame: NSRect(x: 0, y: 0, width: sidebarW, height: sidebarScroll.frame.height))
        sidebarScroll.documentView = sidebarDoc
        sidebar.addSubview(sidebarScroll)

        // ---- Main area ----
        let mainW = W - sidebarW
        let contentX = sidebarW + 24
        let contentW = mainW - 48

        dateLabel = lbLabel("", size: 11.5, weight: .medium, color: .tertiaryLabelColor)
        dateLabel.frame = NSRect(x: contentX, y: 20, width: 300, height: 18)
        root.addSubview(dateLabel)

        deleteButton = LBButton(symbol: "trash", style: .ghost, symbolSize: 13,
                                width: 28, height: 28, target: self, action: #selector(deleteAction))
        deleteButton.toolTip = "删除笔记"
        deleteButton.frame = NSRect(x: W - 24 - 28 - 34, y: 14, width: 28, height: 28)
        root.addSubview(deleteButton)

        pinButton = LBButton(symbol: "pin", style: .ghost, symbolSize: 13,
                             width: 28, height: 28, target: self, action: #selector(pinAction))
        pinButton.toolTip = "置顶 / 取消置顶"
        pinButton.frame = NSRect(x: W - 24 - 28 - 68, y: 14, width: 28, height: 28)
        root.addSubview(pinButton)

        copyButton = LBButton(symbol: "doc.on.doc", style: .ghost, symbolSize: 13,
                              width: 28, height: 28, target: self, action: #selector(copyAction))
        copyButton.toolTip = "复制笔记内容"
        copyButton.frame = NSRect(x: W - 24 - 28 - 102, y: 14, width: 28, height: 28)
        root.addSubview(copyButton)

        // Color dots
        let dotSize: CGFloat = 18
        let dotSpacing: CGFloat = 4
        let dotsTotal = CGFloat(NoteColor.allCases.count) * dotSize + CGFloat(NoteColor.allCases.count - 1) * dotSpacing
        var dx = W - 24 - 28 - 102 - 16 - dotsTotal
        for c in NoteColor.allCases {
            let dot = NoteColorDot(frame: NSRect(x: dx, y: 19, width: dotSize, height: dotSize))
            dot.color = c.nsColor
            dot.rawName = c.rawValue
            dot.toolTip = c.title
            dot.onClick = { [weak self] raw in self?.colorPicked(raw) }
            root.addSubview(dot)
            colorDots.append(dot)
            dx += dotSize + dotSpacing
        }

        titleField = NSTextField()
        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.focusRingType = .none
        titleField.font = .systemFont(ofSize: 26, weight: .bold)
        titleField.textColor = .labelColor
        titleField.placeholderString = "标题"
        titleField.delegate = self
        titleField.cell?.isScrollable = true
        titleField.cell?.wraps = false
        titleField.cell?.usesSingleLineMode = true
        titleField.frame = NSRect(x: contentX, y: 56, width: contentW, height: 40)
        root.addSubview(titleField)

        hairlineTop = HairlineView(frame: NSRect(x: sidebarW, y: 106, width: mainW, height: 1))
        root.addSubview(hairlineTop)

        bodyTextView = MarkdownTextView(frame: NSRect(x: 0, y: 0, width: mainW, height: H - 106 - 40))
        bodyTextView.isEditable = true
        bodyTextView.isSelectable = true
        bodyTextView.isRichText = false
        bodyTextView.allowsUndo = true
        bodyTextView.drawsBackground = false
        bodyTextView.textContainerInset = NSSize(width: 24, height: 14)
        bodyTextView.isVerticallyResizable = true
        bodyTextView.isHorizontallyResizable = false
        bodyTextView.autoresizingMask = [.width]
        bodyTextView.minSize = NSSize(width: mainW, height: 0)
        bodyTextView.maxSize = NSSize(width: mainW, height: CGFloat.greatestFiniteMagnitude)
        bodyTextView.textContainer?.widthTracksTextView = true
        bodyTextView.textContainer?.containerSize = NSSize(width: mainW - 48, height: CGFloat.greatestFiniteMagnitude)
        bodyTextView.isAutomaticQuoteSubstitutionEnabled = false
        bodyTextView.isAutomaticDashSubstitutionEnabled = false
        bodyTextView.isAutomaticTextReplacementEnabled = false
        bodyTextView.isAutomaticSpellingCorrectionEnabled = false
        bodyTextView.isContinuousSpellCheckingEnabled = false
        bodyTextView.isGrammarCheckingEnabled = false
        bodyTextView.typingAttributes = MarkdownStyler.baseAttributes
        bodyTextView.delegate = self

        bodyScroll = NSScrollView(frame: NSRect(x: sidebarW, y: 106, width: mainW, height: H - 106 - 40))
        bodyScroll.drawsBackground = false
        bodyScroll.hasVerticalScroller = true
        bodyScroll.autohidesScrollers = true
        bodyScroll.scrollerStyle = .overlay
        bodyScroll.borderType = .noBorder
        bodyScroll.documentView = bodyTextView
        root.addSubview(bodyScroll)

        hairlineBottom = HairlineView(frame: NSRect(x: sidebarW, y: H - 40, width: mainW, height: 1))
        root.addSubview(hairlineBottom)

        statusLabel = lbLabel("支持 Markdown · 点击待办方框可勾选", size: 11, weight: .medium, color: .tertiaryLabelColor)
        statusLabel.frame = NSRect(x: contentX, y: H - 28, width: 400, height: 18)
        root.addSubview(statusLabel)

        progressLabel = lbLabel("", size: 11.5, weight: .medium, color: .secondaryLabelColor)
        progressLabel.alignment = .right
        progressLabel.frame = NSRect(x: W - 24 - 200, y: H - 28, width: 200, height: 18)
        root.addSubview(progressLabel)

        emptyView = EmptyNotesView(frame: NSRect(x: sidebarW, y: 0, width: mainW, height: H))
        emptyView.onCreate = { [weak self] in self?.newNoteAction() }
        root.addSubview(emptyView)

        // Close button lives above every state (including the empty state).
        closeButton = LBButton(symbol: "xmark", style: .ghost, symbolSize: 12,
                               width: 28, height: 28, target: self, action: #selector(closeAction))
        closeButton.toolTip = "关闭 (esc)"
        closeButton.frame = NSRect(x: W - 24 - 28, y: 14, width: 28, height: 28)
        root.addSubview(closeButton)

        editorViews = [dateLabel, deleteButton, pinButton, copyButton, titleField, hairlineTop,
                       bodyScroll, statusLabel, progressLabel] + colorDots

        observer = NotificationCenter.default.addObserver(forName: .notesDidChange, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.panel.isVisible else { return }
            if let id = self.noteID {
                if let n = self.store.note(id: id) {
                    self.updateChrome(n)
                } else {
                    // Current note vanished
                    self.noteID = nil
                    self.saveTimer?.invalidate()
                    self.saveTimer = nil
                    self.showFirstOrEmpty()
                }
            }
            self.reloadSidebar()
        }

        setEditorVisible(false)
        root.layout()
    }

    // MARK: - Show

    func show() {
        buildIfNeeded()
        searchField.stringValue = ""
        panel.centerOnScreen(offsetY: 0)
        panel.clampToScreen()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installMonitor()
        if noteID == nil {
            showFirstOrEmpty()
        }
        reloadSidebar()
    }

    func hide() {
        saveCurrentNow()
        removeMonitor()
        panel?.orderOut(nil)
    }

    @objc private func closeAction() { hide() }

    private func installMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            if event.keyCode == 53 { // esc
                // Don't steal Esc while the input method is composing (Pinyin, etc.)
                if let tv = self.panel.firstResponder as? NSTextView, tv.hasMarkedText() { return event }
                self.hide()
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

    func showNote(id: String) {
        buildIfNeeded()
        searchField.stringValue = ""
        pendingFocusID = id
        panel.centerOnScreen(offsetY: 0)
        panel.clampToScreen()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installMonitor()
        selectNote(id: id, force: true)
        reloadSidebar()
    }

    private func showFirstOrEmpty() {
        if let first = store.filteredNotes(query: "").first {
            loadNote(id: first.id)
        } else {
            noteID = nil
            setEditorVisible(false)
        }
    }

    private func showEmptyState() {
        setEditorVisible(false)
    }

    private func setEditorVisible(_ visible: Bool) {
        editorViews.forEach { $0.isHidden = !visible }
        emptyView.isHidden = visible
    }

    // MARK: - Load / save

    private func loadNote(id: String) {
        guard let n = store.note(id: id) else { return }
        noteID = id
        saveTimer?.invalidate()
        saveTimer = nil
        isStyling = true
        titleField.stringValue = n.title
        bodyTextView.textStorage?.setAttributedString(MarkdownStyler.style(n.body))
        bodyTextView.typingAttributes = MarkdownStyler.baseAttributes
        bodyTextView.undoManager?.removeAllActions()
        isStyling = false
        setEditorVisible(true)
        updateChrome(n)
        bodyTextView.scrollToBeginningOfDocument(nil)
    }

    private func selectNote(id: String, force: Bool = false) {
        if !force && id == noteID { return }
        saveCurrentNow()
        loadNote(id: id)
        reloadSidebar()
        if let r = rows.first(where: { $0.noteID == id }) {
            sidebarDoc.scrollToVisible(r.frame)
        }
    }

    private func scheduleSave() {
        guard noteID != nil else { return }
        saveTimer?.invalidate()
        let t = Timer(timeInterval: 0.4, repeats: false) { [weak self] _ in
            self?.saveCurrentNow()
        }
        RunLoop.main.add(t, forMode: .common)
        saveTimer = t
        statusLabel.stringValue = "正在输入…"
    }

    private func saveCurrentNow() {
        saveTimer?.invalidate()
        saveTimer = nil
        guard let id = noteID, var n = store.note(id: id) else { return }
        let t = titleField.stringValue
        let b = bodyTextView.string
        if n.title == t && n.body == b { return }
        n.title = t
        n.body = b
        store.updateNote(n) // notifies -> sidebar refresh, chrome update
        statusLabel.stringValue = "支持 Markdown · 点击待办方框可勾选 · 已自动保存"
    }

    func flushSaveNow() {
        saveCurrentNow()
    }

    private func updateChrome(_ n: NoteItem) {
        dateLabel.stringValue = "创建于 \(NotesWindowController.dateFormatter.string(from: n.createdAt))"
        pinButton.image = lbSymbolImage(n.pinned ? "pin.fill" : "pin", size: 13, weight: .medium,
                                        color: n.pinned ? Theme.accent : NSColor.secondaryLabelColor)
        let chosen = NoteColor.color(named: n.color)
        for dot in colorDots { dot.isChosen = (dot.rawName == chosen.rawValue) }
        let progress = AppStore.checklistProgress(in: n.body)
        progressLabel.stringValue = progress.total > 0 ? "待办  \(progress.done) / \(progress.total)" : ""
    }

    private func restyleBody() {
        guard !isStyling else { return }
        isStyling = true
        let text = bodyTextView.string
        let sel = bodyTextView.selectedRanges
        let um = bodyTextView.undoManager
        um?.disableUndoRegistration()
        bodyTextView.textStorage?.beginEditing()
        bodyTextView.textStorage?.setAttributedString(MarkdownStyler.style(text))
        bodyTextView.textStorage?.endEditing()
        um?.enableUndoRegistration()
        if let ranges = sel as [NSValue]? {
            bodyTextView.setSelectedRanges(ranges, affinity: .downstream, stillSelecting: false)
        }
        bodyTextView.typingAttributes = MarkdownStyler.baseAttributes
        isStyling = false
    }

    // MARK: - Sidebar

    private func reloadSidebar() {
        let notes = store.filteredNotes(query: searchField.stringValue)
        sidebarDoc.subviews.forEach { $0.removeFromSuperview() }
        rows.removeAll()
        let rowH: CGFloat = 74
        for (i, n) in notes.enumerated() {
            let row = NoteRowView(frame: NSRect(x: 0, y: CGFloat(i) * rowH, width: sidebarW, height: rowH))
            row.configure(note: n)
            row.isSelected = (n.id == noteID)
            row.onClick = { [weak self] in self?.selectNote(id: n.id) }
            sidebarDoc.addSubview(row)
            rows.append(row)
        }
        sidebarDoc.frame = NSRect(x: 0, y: 0, width: sidebarW,
                                  height: max(CGFloat(notes.count) * rowH, sidebarScroll.contentSize.height))
        countLabel.stringValue = "\(store.notes.count) 篇"
    }

    // MARK: - Delegates

    func windowDidResignKey(_ notification: Notification) {
        saveCurrentNow()
    }

    func controlTextDidChange(_ obj: Notification) {
        if let field = obj.object as? NSTextField, field === titleField {
            guard !isStyling, noteID != nil else { return }
            scheduleSave()
            return
        }
        if let field = obj.object as? NSSearchField, field === searchField {
            reloadSidebar()
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if let field = obj.object as? NSTextField, field === titleField {
            saveCurrentNow()
        }
    }

    func textViewDidChange(_ notification: Notification) {
        guard !isStyling, noteID != nil else { return }
        restyleBody()
        scheduleSave()
        if let id = noteID, let n = store.note(id: id) {
            let progress = AppStore.checklistProgress(in: bodyTextView.string)
            progressLabel.stringValue = progress.total > 0 ? "待办  \(progress.done) / \(progress.total)" : ""
            _ = n
        }
    }

    // MARK: - Actions

    @objc private func newNoteAction() {
        saveCurrentNow()
        let n = store.createNote()
        searchField.stringValue = ""
        selectNote(id: n.id, force: true)
        reloadSidebar()
        panel.makeFirstResponder(titleField)
    }

    @objc private func pinAction() {
        guard let id = noteID else { return }
        saveCurrentNow()
        store.toggleNotePin(id: id)
    }

    @objc private func deleteAction() {
        guard let id = noteID else { return }
        saveTimer?.invalidate()
        saveTimer = nil
        let alert = NSAlert()
        alert.messageText = "删除这条笔记？"
        alert.informativeText = "删除后无法恢复。"
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        alert.alertStyle = .warning
        if alert.runModal() == .alertFirstButtonReturn {
            noteID = nil
            store.deleteNote(id: id)
            showFirstOrEmpty()
            reloadSidebar()
        }
    }

    @objc private func copyAction() {
        guard let id = noteID, let n = store.note(id: id) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        let title = n.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let content = title.isEmpty ? n.body : "# \(title)\n\n\(n.body)"
        pb.setString(content, forType: .string)
        store.acknowledgePasteboardWrite()
        HUD.shared.show("已复制笔记内容")
    }

    private func colorPicked(_ raw: String) {
        guard let id = noteID else { return }
        saveCurrentNow()
        store.setNoteColor(id: id, color: raw)
        if let n = store.note(id: id) { updateChrome(n) }
    }
}

// MARK: - Small helper views

final class HairlineView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        Theme.hairline.setFill()
        bounds.fill()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

final class NoteColorDot: NSView {
    var color: NSColor = .gray { didSet { needsDisplay = true } }
    var rawName: String = "none"
    var isChosen = false { didSet { if isChosen != oldValue { needsDisplay = true } } }
    var onClick: ((String) -> Void)?

    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let dotRect = bounds.insetBy(dx: 4, dy: 4)
        if isChosen {
            Theme.accentBorder.setStroke()
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
            ring.lineWidth = 1.5
            ring.stroke()
        }
        color.setFill()
        NSBezierPath(ovalIn: dotRect).fill()
    }
    override func mouseDown(with event: NSEvent) { onClick?(rawName) }
}

final class NoteRowView: NSView {
    private(set) var noteID: String = ""
    private var note: NoteItem?
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    var onClick: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    override var isFlipped: Bool { true }

    func configure(note: NoteItem) {
        self.note = note
        self.noteID = note.id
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
        guard let note else { return }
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

        // Color bar on the left
        let noteColor = NoteColor.color(named: note.color)
        if noteColor != .none {
            noteColor.nsColor.setFill()
            let bar = NSRect(x: 14, y: 16, width: 3, height: bounds.height - 34)
            NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
        }

        let textX: CGFloat = 26
        let textW = bounds.width - textX - 16

        let titlePara = NSMutableParagraphStyle()
        titlePara.lineBreakMode = .byTruncatingTail
        (note.displayTitle as NSString).draw(in: NSRect(x: textX, y: 10, width: textW - 16, height: 20),
                                             withAttributes: [
                                                .font: NSFont.systemFont(ofSize: 13.5, weight: .semibold),
                                                .foregroundColor: NSColor.labelColor,
                                                .paragraphStyle: titlePara
                                             ])

        let excerptPara = NSMutableParagraphStyle()
        excerptPara.lineBreakMode = .byTruncatingTail
        (note.excerpt as NSString).draw(in: NSRect(x: textX, y: 32, width: textW, height: 16),
                                        withAttributes: [
                                            .font: NSFont.systemFont(ofSize: 11.5),
                                            .foregroundColor: NSColor.secondaryLabelColor,
                                            .paragraphStyle: excerptPara
                                        ])

        let progress = AppStore.checklistProgress(in: note.body)
        var meta = TimeFormat.relative(note.updatedAt)
        if progress.total > 0 { meta += "  ·  ✓ \(progress.done)/\(progress.total)" }
        let metaPara = NSMutableParagraphStyle()
        metaPara.lineBreakMode = .byTruncatingTail
        (meta as NSString).draw(in: NSRect(x: textX, y: 51, width: textW - 16, height: 14),
                                withAttributes: [
                                    .font: NSFont.systemFont(ofSize: 10.5),
                                    .foregroundColor: NSColor.tertiaryLabelColor,
                                    .paragraphStyle: metaPara
                                ])

        if note.pinned {
            let pin = lbSymbolImage("pin.fill", size: 10, weight: .semibold, color: Theme.accent)
            pin.draw(in: NSRect(x: bounds.width - 26, y: 13, width: 12, height: 12))
        }
    }
}

final class EmptyNotesView: NSView {
    var onCreate: (() -> Void)?
    private let titleLabel = lbLabel("还没有笔记", size: 18, weight: .semibold)
    private let subLabel = lbLabel("把灵感、摘录和待办都记在这里。", size: 13, color: .secondaryLabelColor)
    private let button = LBButton("新建第一条笔记", symbol: "plus", style: .primary, fontSize: 13,
                                  width: 148, height: 32, target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleLabel.alignment = .center
        subLabel.alignment = .center
        let cx = frameRect.width / 2
        let cy = frameRect.height / 2
        titleLabel.frame = NSRect(x: 20, y: cy - 64, width: frameRect.width - 40, height: 26)
        subLabel.frame = NSRect(x: 20, y: cy - 32, width: frameRect.width - 40, height: 20)
        button.frame = NSRect(x: cx - 74, y: cy + 6, width: 148, height: 32)
        button.target = self
        button.action = #selector(create)
        addSubview(titleLabel)
        addSubview(subLabel)
        addSubview(button)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    @objc private func create() { onCreate?() }
}