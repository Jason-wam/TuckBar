import AppKit
import Foundation

/// Floating file shelf: drop files / images / text here, drag them out together, or pack a ZIP.
final class FileShelfController: NSObject, NSWindowDelegate {
    static let shared = FileShelfController()
    private let store = AppStore.shared
    private let W: CGFloat = 460
    private let headerH: CGFloat = 52
    private let footerH: CGFloat = 30
    private let maxBodyH: CGFloat = 420
    private let cellH: CGFloat = 100
    private let cols = 4

    private var panel: KeyPanel!
    private var root: ShelfDropView!
    private var scrollView: NSScrollView!
    private var grid: ShelfGridView!
    private var titleLabel: NSTextField!
    private var countLabel: NSTextField!
    private var zipButton: LBButton!
    private var clearButton: LBButton!
    private var emptyTitle: NSTextField!
    private var emptyHint: NSTextField!
    private var footer: BottomHintBar!
    private var observer: NSObjectProtocol?
    private var outsideMonitor: Any?
    private var keyMonitor: Any?
    private var panelHeight: CGFloat = 220

    var isVisible: Bool { panel?.isVisible == true }

    // MARK: - Build

    private func buildIfNeeded() {
        guard panel == nil else { return }
        panel = WindowFactory.panel(size: NSSize(width: W, height: 220))
        panel.delegate = self
        root = ShelfDropView(frame: NSRect(x: 0, y: 0, width: W, height: 220))
        panel.contentView = root

        root.onDropFiles = { [weak self] urls in
            let n = self?.store.addShelfFiles(urls) ?? 0
            if n > 0 {
                HUD.shared.show("已收进暂存架 · \(n) 项")
            } else {
                HUD.shared.show("这些已经在暂存架里啦")
            }
        }
        root.onDropImage = { [weak self] data in
            if self?.store.addShelfImage(data) != nil {
                HUD.shared.show("已收进暂存架 · 图片")
            }
        }
        root.onDropText = { [weak self] text in
            if self?.store.addShelfText(text) != nil {
                HUD.shared.show("已收进暂存架 · 文本")
            } else {
                HUD.shared.show("这条文本已经在暂存架里了")
            }
        }

        // Header
        titleLabel = lbLabel("文件暂存架", size: 15, weight: .bold)
        titleLabel.frame = NSRect(x: 18, y: 15, width: 100, height: 22)
        root.addSubview(titleLabel)

        countLabel = lbLabel("0 项", size: 11.5, weight: .medium, color: .tertiaryLabelColor)
        countLabel.frame = NSRect(x: 116, y: 19, width: 90, height: 16)
        root.addSubview(countLabel)

        let closeBtn = LBButton(symbol: "xmark", style: .ghost, symbolSize: 12,
                                width: 28, height: 28, target: self, action: #selector(closeAction))
        closeBtn.toolTip = "关闭暂存架"
        closeBtn.frame = NSRect(x: W - 14 - 28, y: 12, width: 28, height: 28)
        root.addSubview(closeBtn)

        clearButton = LBButton("清空", style: .ghost, fontSize: 11.5,
                               width: 46, height: 26, target: self, action: #selector(clearAction))
        clearButton.frame = NSRect(x: W - 14 - 28 - 6 - 46, y: 13, width: 46, height: 26)
        root.addSubview(clearButton)

        zipButton = LBButton("打包 ZIP", symbol: "shippingbox", style: .primary, fontSize: 11.5, symbolSize: 11,
                             width: 86, height: 26, target: self, action: #selector(zipAction))
        zipButton.frame = NSRect(x: W - 14 - 28 - 6 - 46 - 8 - 86, y: 13, width: 86, height: 26)
        root.addSubview(zipButton)

        let hairlineTop = HairlineView(frame: NSRect(x: 0, y: headerH, width: W, height: 1))
        root.addSubview(hairlineTop)

        // Grid inside scroll view
        scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        grid = ShelfGridView(frame: NSRect(x: 0, y: 0, width: W, height: 100))
        grid.onOpen = { [weak self] item in self?.openItem(item) }
        grid.onRemove = { [weak self] item in self?.store.removeShelfItem(id: item.id) }
        grid.onReveal = { item in
            let url = URL(fileURLWithPath: item.path)
            if FileManager.default.fileExists(atPath: url.path) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
        scrollView.documentView = grid
        root.addSubview(scrollView)

        // Empty state
        emptyTitle = lbLabel("把文件、图片或文字拖进来", size: 14, weight: .semibold, color: .secondaryLabelColor)
        emptyTitle.alignment = .center
        root.addSubview(emptyTitle)
        emptyHint = lbLabel("拖着文件轻晃鼠标，暂存架就会出现；也可以分几次收齐", size: 11.5, color: .tertiaryLabelColor)
        emptyHint.alignment = .center
        root.addSubview(emptyHint)

        footer = BottomHintBar(frame: NSRect(x: 0, y: 0, width: W, height: footerH))
        footer.text = "拖到任意窗口发送 · 右键移除 · ⌘ 点击可多选"
        root.addSubview(footer)

        observer = NotificationCenter.default.addObserver(forName: .shelfDidChange, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.panel.isVisible else { return }
            self.reloadData()
        }
    }

    // MARK: - Show / hide

    func show() {
        buildIfNeeded()
        reloadData()
        positionPanel()
        panel.orderFrontRegardless()
        installOutsideMonitor()
    }

    func hide() {
        removeMonitors()
        panel?.orderOut(nil)
    }

    @objc private func closeAction() { hide() }

    private func positionPanel() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let vf = screen.visibleFrame
        var origin: NSPoint
        if let x = store.defaults.object(forKey: "shelfOriginX") as? Double,
           let y = store.defaults.object(forKey: "shelfOriginY") as? Double {
            origin = NSPoint(x: x, y: y)
        } else {
            origin = NSPoint(x: round(vf.midX - W / 2), y: round(vf.minY + 80))
        }
        origin.x = max(vf.minX + 8, min(origin.x, vf.maxX - W - 8))
        origin.y = max(vf.minY + 8, min(origin.y, vf.maxY - panelHeight - 8))
        panel.setFrameOrigin(origin)
    }

    // MARK: - Layout

    private func reloadData() {
        let items = store.shelfItems
        let rows = max(1, Int(ceil(Double(max(items.count, 1)) / Double(cols))))
        let contentH = CGFloat(rows) * cellH
        let bodyH = min(maxBodyH, max(120, contentH + 8))
        let H = headerH + bodyH + footerH
        let oldTop = panel.frame.maxY
        panelHeight = H
        panel.setFrame(NSRect(x: panel.frame.minX, y: oldTop - H, width: W, height: H), display: true)
        root.frame = NSRect(x: 0, y: 0, width: W, height: H)
        scrollView.frame = NSRect(x: 0, y: headerH, width: W, height: bodyH)
        grid.setItems(items)
        grid.frame = NSRect(x: 0, y: 0, width: W, height: max(grid.preferredHeight, bodyH))
        footer.frame = NSRect(x: 0, y: H - footerH, width: W, height: footerH)

        countLabel.stringValue = "\(items.count) 项"
        zipButton.isEnabled = !items.isEmpty
        clearButton.isEnabled = !items.isEmpty
        let empty = items.isEmpty
        emptyTitle.isHidden = !empty
        emptyHint.isHidden = !empty
        let cy = headerH + bodyH / 2
        emptyTitle.frame = NSRect(x: 20, y: cy - 34, width: W - 40, height: 22)
        emptyHint.frame = NSRect(x: 20, y: cy - 6, width: W - 40, height: 18)
        root.needsDisplay = true
        if panel.isVisible { positionPanelClampedOnly() }
    }

    /// Keep the panel on screen after content-driven resizing.
    private func positionPanelClampedOnly() {
        panel.clampToScreen()
    }

    // MARK: - Monitors

    private func installOutsideMonitor() {
        guard outsideMonitor == nil else { return }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self else { return }
            // Delay: if the button is still pressed, the user is probably dragging files toward us.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.panel.isVisible else { return }
                let loc = NSEvent.mouseLocation
                if self.panel.frame.contains(loc) { return }
                if NSEvent.pressedMouseButtons != 0 { return }
                self.hide()
            }
        }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            return self.handleKey(event) ? nil : event
        }
    }

    private func removeMonitors() {
        if let m = outsideMonitor {
            NSEvent.removeMonitor(m)
            outsideMonitor = nil
        }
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
        case 51, 117: // delete
            removeSelected()
            return true
        case 0: // "a" with cmd
            if event.modifierFlags.contains(.command) {
                grid.selectedIDs = Set(store.shelfItems.map(\.id))
                grid.needsDisplay = true
                return true
            }
            return false
        default:
            return false
        }
    }

    func windowDidBecomeKey(_ notification: Notification) { installKeyMonitor() }
    func windowDidResignKey(_ notification: Notification) {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }

    func windowDidMove(_ notification: Notification) {
        store.defaults.set(Double(panel.frame.origin.x), forKey: "shelfOriginX")
        store.defaults.set(Double(panel.frame.origin.y), forKey: "shelfOriginY")
        if let x = store.defaults.object(forKey: "shelfOriginX") as? Double,
           let y = store.defaults.object(forKey: "shelfOriginY") as? Double {
            _ = (x, y)
        }
    }

    // MARK: - Actions

    @objc private func zipAction() {
        do {
            let url = try store.zipShelf()
            HUD.shared.show("已打包：\(url.lastPathComponent)")
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            HUD.shared.show(error.localizedDescription)
        }
    }

    @objc private func clearAction() {
        guard !store.shelfItems.isEmpty else { return }
        grid.selectedIDs.removeAll()
        store.clearShelf()
        HUD.shared.show("已清空暂存架")
    }

    private func removeSelected() {
        let ids = grid.selectedIDs
        guard !ids.isEmpty else { return }
        for id in ids { store.removeShelfItem(id: id) }
        grid.selectedIDs.removeAll()
    }

    private func openItem(_ item: ShelfItem) {
        switch item.kind {
        case .file, .image:
            let url = URL(fileURLWithPath: item.path)
            if FileManager.default.fileExists(atPath: url.path) {
                NSWorkspace.shared.open(url)
            } else {
                HUD.shared.show("这个文件已经不在原来的位置了")
            }
        case .text:
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(item.text, forType: .string)
            store.acknowledgePasteboardWrite()
            HUD.shared.show("已复制文本")
        }
    }
}

// MARK: - Drop target root view

final class ShelfDropView: RoundedRootView {
    var onDropFiles: (([URL]) -> Void)?
    var onDropImage: ((Data) -> Void)?
    var onDropText: ((String) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, .string, .png, .tiff])
    }
    required init?(coder: NSCoder) { fatalError() }

    private func acceptable(_ info: NSDraggingInfo) -> Bool {
        let pb = info.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return true
        }
        if pb.data(forType: .png) != nil || pb.data(forType: .tiff) != nil { return true }
        if let s = pb.string(forType: .string),
           !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        return false
    }

    private func setDropHighlight(_ on: Bool) {
        layer?.borderWidth = on ? 2 : 1
        layer?.borderColor = (on ? Theme.accent : Theme.hairline).cgColor
        needsDisplay = true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard acceptable(sender) else { return [] }
        setDropHighlight(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        return acceptable(sender) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setDropHighlight(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        setDropHighlight(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        setDropHighlight(false)
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            onDropFiles?(urls)
            return true
        }
        if let png = pb.data(forType: .png) {
            onDropImage?(png)
            return true
        }
        if let tiff = pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            onDropImage?(png)
            return true
        }
        if let s = pb.string(forType: .string),
           !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            onDropText?(s)
            return true
        }
        return false
    }
}

// MARK: - Shelf grid (selection, drag source, context menu)

final class ShelfGridView: NSView, NSDraggingSource {
    var items: [ShelfItem] = []
    var selectedIDs: Set<String> = []
    var onOpen: ((ShelfItem) -> Void)?
    var onRemove: ((ShelfItem) -> Void)?
    var onReveal: ((ShelfItem) -> Void)?

    private let cols = 4
    private let cellW: CGFloat = 106
    private let cellH: CGFloat = 100
    private let iconSize: CGFloat = 50
    private let iconCache = NSCache<NSString, NSImage>()
    private var hoverIndex: Int?
    private var pressedIndex: Int?
    private var pressPoint: NSPoint = .zero
    private var trackingAreaRef: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    var preferredHeight: CGFloat {
        let rows = Int(ceil(Double(items.count) / Double(cols)))
        return CGFloat(rows) * cellH
    }

    func setItems(_ list: [ShelfItem]) {
        items = list
        let valid = Set(list.map(\.id))
        selectedIDs = selectedIDs.intersection(valid)
        if let h = hoverIndex, h >= list.count { hoverIndex = nil }
        needsDisplay = true
    }

    private func cellRect(_ i: Int) -> NSRect {
        let col = i % cols
        let row = i / cols
        let total = CGFloat(cols) * cellW
        let left = max((bounds.width - total) / 2, 0)
        return NSRect(x: left + CGFloat(col) * cellW + 3,
                      y: CGFloat(row) * cellH + 3,
                      width: cellW - 6,
                      height: cellH - 6)
    }

    private func index(at point: NSPoint) -> Int? {
        for i in items.indices where cellRect(i).contains(point) { return i }
        return nil
    }

    // MARK: Icons

    private func icon(for item: ShelfItem) -> NSImage {
        let key = (item.kind.rawValue + "|" + item.path + "|" + item.text.prefix(40)) as NSString
        if let cached = iconCache.object(forKey: key) { return cached }
        var img: NSImage
        switch item.kind {
        case .file:
            img = NSWorkspace.shared.icon(forFile: item.path)
        case .image:
            img = NSImage(contentsOfFile: item.path)
                ?? lbSymbolImage("photo", size: 26, weight: .medium, color: Theme.accent)
        case .text:
            img = lbSymbolImage("text.quote", size: 24, weight: .medium, color: Theme.accent)
        }
        iconCache.setObject(img, forKey: key)
        return img
    }

    private func drawIcon(_ item: ShelfItem, in rect: NSRect) {
        let img = icon(for: item)
        NSGraphicsContext.saveGraphicsState()
        if item.isMissing { NSGraphicsContext.current?.cgContext.setAlpha(0.4) }
        switch item.kind {
        case .file:
            img.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                     respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        case .image:
            let clipPath = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
            clipPath.addClip()
            Theme.subtleFill.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
            let sz = img.size
            if sz.width > 0 && sz.height > 0 {
                let k = min(rect.width / sz.width, rect.height / sz.height)
                let dw = sz.width * k
                let dh = sz.height * k
                let drawRect = NSRect(x: rect.midX - dw / 2, y: rect.midY - dh / 2, width: dw, height: dh)
                img.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1,
                         respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            }
        case .text:
            let tile = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
            Theme.accentSoft.setFill()
            tile.fill()
            let sz = img.size
            img.draw(in: NSRect(x: rect.midX - sz.width / 2, y: rect.midY - sz.height / 2,
                                width: sz.width, height: sz.height))
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func previewImage(for item: ShelfItem) -> NSImage {
        let img = icon(for: item)
        if item.kind == .file { img.size = NSSize(width: 52, height: 52) }
        return img
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        for (i, item) in items.enumerated() {
            let cell = cellRect(i)
            guard cell.intersects(dirtyRect) else { continue }
            let selected = selectedIDs.contains(item.id)
            let hovered = hoverIndex == i
            if selected {
                let p = NSBezierPath(roundedRect: cell, xRadius: 12, yRadius: 12)
                Theme.accentSoft.setFill()
                p.fill()
                Theme.accentBorder.setStroke()
                p.lineWidth = 1.5
                p.stroke()
            } else if hovered {
                Theme.subtleFill.setFill()
                NSBezierPath(roundedRect: cell, xRadius: 12, yRadius: 12).fill()
            }

            let iconRect = NSRect(x: cell.midX - iconSize / 2, y: cell.minY + 9,
                                  width: iconSize, height: iconSize)
            drawIcon(item, in: iconRect)

            let para = NSMutableParagraphStyle()
            para.alignment = .center
            para.lineBreakMode = .byTruncatingMiddle
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: item.isMissing ? NSColor.tertiaryLabelColor : NSColor.labelColor,
                .paragraphStyle: para
            ]
            let nameRect = NSRect(x: cell.minX + 4, y: iconRect.maxY + 6, width: cell.width - 8, height: 16)
            (item.displayName as NSString).draw(in: nameRect, withAttributes: attrs)

            if item.isMissing {
                let p2 = NSMutableParagraphStyle()
                p2.alignment = .center
                ("已找不到文件" as NSString).draw(in: NSRect(x: cell.minX + 4, y: iconRect.maxY + 22,
                                                          width: cell.width - 8, height: 14),
                                                 withAttributes: [
                                                    .font: NSFont.systemFont(ofSize: 9.5, weight: .medium),
                                                    .foregroundColor: NSColor.systemOrange,
                                                    .paragraphStyle: p2
                                                 ])
            }
        }
    }

    // MARK: Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingAreaRef { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero,
                               options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingAreaRef = t
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let idx = index(at: p)
        if idx != hoverIndex {
            hoverIndex = idx
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoverIndex != nil {
            hoverIndex = nil
            needsDisplay = true
        }
    }

    // MARK: Clicks

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let idx = index(at: p) else {
            selectedIDs.removeAll()
            pressedIndex = nil
            needsDisplay = true
            return
        }
        let item = items[idx]
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift) {
            if selectedIDs.contains(item.id) {
                selectedIDs.remove(item.id)
            } else {
                selectedIDs.insert(item.id)
            }
            pressedIndex = nil
        } else {
            if !selectedIDs.contains(item.id) { selectedIDs = [item.id] }
            pressedIndex = idx
        }
        pressPoint = p
        needsDisplay = true
        if event.clickCount == 2 {
            pressedIndex = nil
            onOpen?(item)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let idx = pressedIndex, items.indices.contains(idx) else { return }
        let p = convert(event.locationInWindow, from: nil)
        if hypot(p.x - pressPoint.x, p.y - pressPoint.y) < 5 { return }
        let dragged = items[idx]
        var indexes = items.indices.filter { selectedIDs.contains(items[$0].id) }
        if !selectedIDs.contains(dragged.id) { indexes = [idx] }
        pressedIndex = nil
        beginDrag(indexes: indexes, event: event)
    }

    private func beginDrag(indexes: [Int], event: NSEvent) {
        var draggingItems: [NSDraggingItem] = []
        for i in indexes where items.indices.contains(i) {
            let item = items[i]
            let writer: NSPasteboardWriting
            switch item.kind {
            case .file, .image:
                guard FileManager.default.fileExists(atPath: item.path) else { continue }
                writer = URL(fileURLWithPath: item.path) as NSURL
            case .text:
                let pbItem = NSPasteboardItem()
                pbItem.setString(item.text, forType: .string)
                writer = pbItem
            }
            let di = NSDraggingItem(pasteboardWriter: writer)
            let cell = cellRect(i)
            let frame = NSRect(x: cell.midX - 26, y: cell.minY + 6, width: 52, height: 52)
            di.setDraggingFrame(frame, contents: previewImage(for: item))
            draggingItems.append(di)
        }
        guard !draggingItems.isEmpty else { return }
        let session = beginDraggingSession(with: draggingItems, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        pressedIndex = nil
    }

    // MARK: Context menu

    override func rightMouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let idx = index(at: p) else { return }
        let item = items[idx]
        if !selectedIDs.contains(item.id) {
            selectedIDs = [item.id]
            needsDisplay = true
        }
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: item.kind == .text ? "复制文本" : "打开") { [weak self] in
            self?.onOpen?(item)
        })
        if item.kind != .text {
            menu.addItem(ClosureMenuItem(title: "在访达中显示") { [weak self] in
                self?.onReveal?(item)
            })
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "从暂存架移除") { [weak self] in
            guard let self else { return }
            let ids = self.selectedIDs
            for it in self.items where ids.contains(it.id) {
                self.onRemove?(it)
            }
            self.selectedIDs.removeAll()
        })
        menu.popUp(positioning: nil, at: p, in: self)
    }
}