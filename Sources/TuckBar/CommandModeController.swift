import AppKit
import Foundation

/// Command Mode overlay: press the leader key (⌥⌘ Space by default), then one letter.
final class CommandModeController: NSObject, NSWindowDelegate {
    static let shared = CommandModeController()
    private let store = AppStore.shared
    private let W: CGFloat = 860
    private let headerH: CGFloat = 62
    private let footerH: CGFloat = 44

    var onShowPanel: (() -> Void)?
    var onShowLauncher: (() -> Void)?
    var onShowClipboard: (() -> Void)?
    var onShowNotes: (() -> Void)?
    var onShowSettings: (() -> Void)?
    var onToggleTuck: (() -> Void)?

    private var panel: KeyPanel!
    private var root: RoundedRootView!
    private var contentView: FlippedView!
    private var footerView: FlippedView!
    private var keyMonitor: Any?
    private var observer: NSObjectProtocol?
    private var ignoreResignUntil: Date = .distantPast

    var isVisible: Bool { panel?.isVisible == true }

    private var builtinCards: [CommandCardView] = []
    private var customCards: [CommandCardView] = []

    // MARK: - Build

    private func buildIfNeeded() {
        guard panel == nil else { return }
        panel = WindowFactory.panel(size: NSSize(width: W, height: 640))
        panel.delegate = self
        root = RoundedRootView(frame: NSRect(x: 0, y: 0, width: W, height: 640))
        panel.contentView = root

        let logo = NSImageView(image: Brand.brandIcon(size: 22))
        logo.frame = NSRect(x: 30, y: 19, width: 22, height: 22)
        root.addSubview(logo)

        let title = lbLabel("TuckBar 指令模式", size: 19, weight: .bold)
        title.frame = NSRect(x: 60, y: 16, width: 300, height: 28)
        root.addSubview(title)

        let close = LBButton("关闭", symbol: "xmark", style: .secondary, fontSize: 12, symbolSize: 11,
                             width: 78, height: 30, target: self, action: #selector(closeAction))
        close.frame = NSRect(x: W - 30 - 78, y: 15, width: 78, height: 30)
        root.addSubview(close)

        let hairTop = HairlineView(frame: NSRect(x: 0, y: headerH, width: W, height: 1))
        root.addSubview(hairTop)

        contentView = FlippedView(frame: NSRect(x: 0, y: headerH, width: W, height: 640 - headerH - footerH))
        root.addSubview(contentView)

        footerView = FlippedView(frame: NSRect(x: 0, y: 640 - footerH, width: W, height: footerH))
        root.addSubview(footerView)

        let hairBottom = HairlineView(frame: NSRect(x: 0, y: 0, width: W, height: 1))
        footerView.addSubview(hairBottom)

        let brand = lbLabel("TuckBar", size: 11, weight: .medium, color: .tertiaryLabelColor)
        brand.frame = NSRect(x: 30, y: 15, width: 100, height: 16)
        footerView.addSubview(brand)

        observer = NotificationCenter.default.addObserver(forName: .commandsDidChange, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.panel.isVisible else { return }
            self.rebuild(animatedSize: true)
        }
    }

    // MARK: - Show / hide

    func show() {
        buildIfNeeded()
        rebuild(animatedSize: false)
        ignoreResignUntil = Date().addingTimeInterval(0.45)
        PasteHelper.captureFrontmost()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            let sz = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: round(vf.midX - sz.width / 2), y: round(vf.midY - sz.height / 2)))
        }
    }

    func hide() {
        removeMonitor()
        panel?.orderOut(nil)
    }

    @objc private func closeAction() { hide() }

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
        if event.keyCode == 53 { hide(); return true }
        // Ignore arrow keys and other non-character keys except space.
        let keyName = BuiltinCommands.keyName(characters: event.charactersIgnoringModifiers ?? "", keyCode: event.keyCode)
        if event.keyCode == 49 {
            runBuiltin(id: "openLauncher")
            return true
        }
        guard !keyName.isEmpty else { return false }

        if let builtin = BuiltinCommands.all.first(where: { $0.key.uppercased() == keyName }) {
            runBuiltin(id: builtin.id)
            return true
        }
        if let custom = store.commands.first(where: { $0.key.uppercased() == keyName }) {
            runCustom(custom)
            return true
        }
        return false
    }

    // MARK: - Delegate

    func windowDidBecomeKey(_ notification: Notification) { installMonitor() }
    func windowDidResignKey(_ notification: Notification) {
        if Date() < ignoreResignUntil { return }
        hide()
    }

    // MARK: - Layout

    private func rebuild(animatedSize: Bool) {
        contentView.subviews.forEach { $0.removeFromSuperview() }
        builtinCards.removeAll()
        customCards.removeAll()

        let padX: CGFloat = 30
        let gap: CGFloat = 14
        let cardW: CGFloat = floor((W - padX * 2 - gap * 3) / 4)
        let cardH: CGFloat = 122
        let cols = 4

        var y: CGFloat = 16

        // Built-in cards (4 x 2)
        for (i, b) in BuiltinCommands.all.enumerated() {
            let col = i % cols
            let row = i / cols
            let card = CommandCardView(frame: NSRect(x: padX + CGFloat(col) * (cardW + gap),
                                                     y: y + CGFloat(row) * (cardH + gap),
                                                     width: cardW, height: cardH))
            card.keycap = b.key == "Space" ? "Space" : b.key
            card.title = b.title
            card.subtitle = b.id == "toggleTuck" ? (store.tuckEnabled ? "已收起 · 清爽" : "清爽") : b.subtitle
            card.symbol = b.symbol
            card.onClick = { [weak self] in self?.runBuiltin(id: b.id) }
            contentView.addSubview(card)
            builtinCards.append(card)
        }
        y += 2 * cardH + gap + 20

        // Custom header
        let sectionTitle = lbLabel("自定义指令", size: 13, weight: .semibold)
        sectionTitle.frame = NSRect(x: padX, y: y + 3, width: 200, height: 18)
        contentView.addSubview(sectionTitle)

        let hint = lbLabel(store.commands.isEmpty ? "还没有自定义指令" : "右键卡片可删除", size: 11, color: .tertiaryLabelColor)
        hint.alignment = .right
        hint.frame = NSRect(x: W - padX - 200 - 100, y: y + 4, width: 200, height: 16)
        contentView.addSubview(hint)

        let addBtn = LBButton("添加指令", symbol: "plus", style: .secondary, fontSize: 12, symbolSize: 11,
                              width: 90, height: 28, target: self, action: #selector(addCommandAction))
        addBtn.frame = NSRect(x: W - padX - 90, y: y, width: 90, height: 28)
        contentView.addSubview(addBtn)
        y += 40

        // Custom cards
        if store.commands.isEmpty {
            let empty = lbLabel("点右上角「添加指令」，把常用应用、网址或一段文本绑到一个键上。", size: 12, color: .secondaryLabelColor)
            empty.frame = NSRect(x: padX, y: y + 6, width: W - padX * 2, height: 18)
            contentView.addSubview(empty)
            y += 40
        } else {
            for (i, cmd) in store.commands.enumerated() {
                let col = i % cols
                let row = i / cols
                let card = CommandCardView(frame: NSRect(x: padX + CGFloat(col) * (cardW + gap),
                                                         y: y + CGFloat(row) * (cardH + gap),
                                                         width: cardW, height: cardH))
                card.keycap = cmd.key
                card.title = cmd.name
                card.subtitle = cmd.kind == .app ? "打开应用" : (cmd.kind == .url ? "打开网址" : cmd.kind.title)
                card.symbol = cmd.symbol
                card.onClick = { [weak self] in self?.runCustom(cmd) }
                card.onRightClick = { [weak self] in self?.showCustomMenu(for: cmd, from: card) }
                contentView.addSubview(card)
                customCards.append(card)
            }
            let rows = Int(ceil(Double(store.commands.count) / Double(cols)))
            y += CGFloat(rows) * (cardH + gap) + 4
        }

        let contentH = headerH + y + 10 + footerH
        let newSize = NSSize(width: W, height: max(contentH, 560))
        if abs(panel.frame.height - newSize.height) > 0.5 || abs(panel.frame.width - W) > 0.5 {
            panel.setFrame(NSRect(origin: panel.frame.origin, size: newSize), display: false)
            root.frame = NSRect(x: 0, y: 0, width: W, height: newSize.height)
            contentView.frame = NSRect(x: 0, y: headerH, width: W, height: newSize.height - headerH - footerH)
            footerView.frame = NSRect(x: 0, y: newSize.height - footerH, width: W, height: footerH)
            layoutFooter()
            if panel.isVisible { panel.centerOnScreen(offsetY: 0) }
            root.needsLayout = true
        }
        contentView.frame = NSRect(x: 0, y: headerH, width: W, height: newSize.height - headerH - footerH)
        layoutFooter()
    }

    private func layoutFooter() {
        // Re-position the shortcut keycap chip on the right.
        footerView.subviews.filter { $0 is KeycapView }.forEach { $0.removeFromSuperview() }
        let text = HotKeyManager.leaderLabel
        let fontWidth = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold)]).width
        let kw = ceil(fontWidth) + 18
        let chip = KeycapView(text: text, fontSize: 11.5)
        chip.frame = NSRect(x: W - 30 - kw, y: 10, width: kw, height: 24)
        footerView.addSubview(chip)
    }

    // MARK: - Running

    private func runBuiltin(id: String) {
        switch id {
        case "openPanel":
            hide(); onShowPanel?()
        case "openLauncher":
            hide(); onShowLauncher?()
        case "openClipboard":
            hide(); onShowClipboard?()
        case "openNotes":
            hide(); onShowNotes?()
        case "openSettings":
            hide(); onShowSettings?()
        case "toggleTuck":
            hide()
            if let onToggleTuck { onToggleTuck() } else { store.tuckEnabled.toggle() }
            if store.tuckEnabled {
                HUD.shared.show(TuckEngine.shared.isAvailable ? "顶栏收纳已开启 · 右键图标可单独收纳 / 放回" : "已放置顶栏分隔符 · ⌘ 拖动图标收起")
            } else {
                HUD.shared.show("顶栏收纳已关闭")
            }
        case "snipCapture":
            hide(); runSnip()
        case "snipPin":
            hide(); runPin()
        default:
            break
        }
    }

    private func runCustom(_ cmd: CustomCommand) {
        hide()
        switch cmd.kind {
        case .builtin:
            runBuiltin(id: cmd.payload)
        case .app:
            resolveAndOpenApp(payload: cmd.payload)
        case .url:
            if let url = URL(string: cmd.payload), !cmd.payload.isEmpty {
                NSWorkspace.shared.open(url)
            } else {
                HUD.shared.show("网址无效：\(cmd.payload)")
            }
        case .snippet:
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(cmd.payload, forType: .string)
            store.acknowledgePasteboardWrite()
            if AXPermission.isTrusted {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { PasteHelper.sendPaste() }
            } else {
                AXPermission.prompt()
                HUD.shared.show("已复制文本；自动粘贴需要开启「辅助功能」权限")
            }
        case .shell:
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-lc", cmd.payload]
            do {
                try p.run()
                HUD.shared.show("已运行：\(cmd.name)")
            } catch {
                HUD.shared.show("命令启动失败")
            }
        }
    }

    private func resolveAndOpenApp(payload: String) {
        AppScanner.shared.refreshDiskIfNeeded()
        let merged = AppScanner.shared.mergedEntries()
        let lower = payload.lowercased()
        let entry = merged.first { $0.bundleID.lowercased() == lower || $0.url.path.lowercased() == lower }
            ?? merged.first { $0.name.lowercased() == lower }
            ?? merged.first { $0.name.lowercased().contains(lower) }
        if let entry {
            AppScanner.shared.open(entry)
        } else {
            let url = URL(fileURLWithPath: payload)
            if FileManager.default.fileExists(atPath: url.path) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            } else {
                HUD.shared.show("没有找到应用：\(payload)")
            }
        }
    }

    @objc private func addCommandAction() {
        promptAddCustomCommand()
    }

    /// Prompts the user to add a custom command. Shared with Settings.
    func promptAddCustomCommand() {
        let alert = NSAlert()
        alert.messageText = "添加指令"
        alert.informativeText = "设置按键、名称和动作。按下引导键后按该键即可执行。"
        let form = AddCommandFormView(frame: NSRect(x: 0, y: 0, width: 372, height: 160))
        alert.accessoryView = form
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        let resp = alert.runModal()
        guard resp == .alertFirstButtonReturn else { return }
        do {
            let cmd = try store.addCommand(key: form.keyField.stringValue,
                                           name: form.nameField.stringValue,
                                           kind: form.selectedKind,
                                           payload: form.payloadField.stringValue)
            HUD.shared.show("已添加指令 \(cmd.key) · \(cmd.name)")
        } catch {
            let err = NSAlert()
            err.messageText = "没能添加这条指令"
            err.informativeText = error.localizedDescription
            err.addButton(withTitle: "好的")
            err.runModal()
        }
    }

    private func showCustomMenu(for cmd: CustomCommand, from card: NSView) {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: "删除指令「\(cmd.name)」") { [weak self] in
            self?.store.removeCommand(id: cmd.id)
        })
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: card.bounds.height + 4), in: card)
    }

    // MARK: - Snip & Pin

    private func runSnip() {
        let dir = store.dataDir.appendingPathComponent("snips", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        let out = dir.appendingPathComponent("snip-\(df.string(from: Date())).png")

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-i", "-x", "-t", "png", out.path]
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self else { return }
                guard proc.terminationStatus == 0,
                      let data = try? Data(contentsOf: out),
                      !data.isEmpty else {
                    HUD.shared.show("截屏已取消")
                    return
                }
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setData(data, forType: .png)
                self.store.acknowledgePasteboardWrite()
                self.store.addClip(kind: .image, text: "", imageData: data)
                HUD.shared.show("已截屏并复制到剪贴板")
            }
        }
        do {
            try p.run()
        } catch {
            HUD.shared.show("无法启动截屏")
        }
    }

    private func runPin() {
        // Prefer an image on the clipboard; otherwise use the newest image clip.
        var image: NSImage?
        let pb = NSPasteboard.general
        if let png = pb.data(forType: .png), let img = NSImage(data: png) {
            image = img
        } else if let tiff = pb.data(forType: .tiff), let img = NSImage(data: tiff) {
            image = img
        } else if let clip = store.clips.first(where: { $0.kind == .image }),
                  let data = store.imageData(for: clip) {
            image = NSImage(data: data)
        }
        guard let image else {
            HUD.shared.show("剪贴板里没有图片，先复制或截一张图吧")
            return
        }
        PinController.shared.show(image: image)
        HUD.shared.show("已生成贴图 · 右键可关闭")
    }
}

// MARK: - Command card

final class CommandCardView: NSView {
    var keycap = ""
    var title = ""
    var subtitle = ""
    var symbol = "bolt.fill"
    var onClick: (() -> Void)?
    var onRightClick: (() -> Void)?
    private var hovered = false
    private var trackingAreaRef: NSTrackingArea?

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingAreaRef { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingAreaRef = t
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func rightMouseDown(with event: NSEvent) { onRightClick?() }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14)
        (hovered ? Theme.cardHover : Theme.card).setFill()
        path.fill()
        (hovered ? Theme.accentBorder : Theme.hairline).setStroke()
        path.lineWidth = hovered ? 1.5 : 1
        path.stroke()

        // Keycap in the top-right corner
        let kFont = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        let kWidth = max(24, ceil((keycap as NSString).size(withAttributes: [.font: kFont]).width) + 12)
        let kRect = NSRect(x: bounds.width - 10 - kWidth, y: 10, width: kWidth, height: 20)
        let kPath = NSBezierPath(roundedRect: kRect, xRadius: 6, yRadius: 6)
        Theme.keycap.setFill()
        kPath.fill()
        Theme.keycapBorder.setStroke()
        kPath.lineWidth = 1
        kPath.stroke()
        let kPara = NSMutableParagraphStyle()
        kPara.alignment = .center
        let kStr = keycap as NSString
        let kSize = kStr.size(withAttributes: [.font: kFont, .paragraphStyle: kPara])
        kStr.draw(at: NSPoint(x: kRect.midX - kSize.width / 2, y: kRect.midY - kSize.height / 2),
                  withAttributes: [.font: kFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: kPara])

        // Symbol
        let sym = lbSymbolImage(symbol, size: 25, weight: .medium, color: NSColor.labelColor)
        let symSize = sym.size
        let symY: CGFloat = subtitle.isEmpty ? 40 : 36
        sym.draw(in: NSRect(x: bounds.midX - symSize.width / 2, y: symY, width: symSize.width, height: symSize.height))

        // Title
        let tFont = NSFont.systemFont(ofSize: 14.5, weight: .semibold)
        let tPara = NSMutableParagraphStyle()
        tPara.alignment = .center
        tPara.lineBreakMode = .byTruncatingTail
        let titleY: CGFloat = bounds.height - 50
        (title as NSString).draw(in: NSRect(x: 8, y: titleY, width: bounds.width - 16, height: 20),
                                 withAttributes: [.font: tFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: tPara])

        if !subtitle.isEmpty {
            let sFont = NSFont.systemFont(ofSize: 10.5, weight: .medium)
            (subtitle as NSString).draw(in: NSRect(x: 8, y: titleY + 21, width: bounds.width - 16, height: 14),
                                        withAttributes: [.font: sFont, .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: tPara])
        }
    }
}

// MARK: - Add command form

final class AddCommandFormView: NSView {
    let keyField = NSTextField()
    let nameField = NSTextField()
    let kindPopup = NSPopUpButton()
    let payloadField = NSTextField()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let labelW: CGFloat = 64
        let fieldX: CGFloat = 78
        let fieldW: CGFloat = frameRect.width - fieldX - 8
        let rowH: CGFloat = 32

        func makeLabel(_ text: String, y: CGFloat) -> NSTextField {
            let l = lbLabel(text, size: 12.5, weight: .medium, color: .secondaryLabelColor)
            l.alignment = .right
            l.frame = NSRect(x: 0, y: y + 4, width: labelW, height: 18)
            return l
        }

        let top = frameRect.height
        // In non-flipped coordinates, row 1 is at the top.
        addSubview(makeLabel("按键", y: top - rowH - 2))
        keyField.frame = NSRect(x: fieldX, y: top - rowH + 2, width: 50, height: 24)
        keyField.placeholderString = "如 G"
        addSubview(keyField)

        addSubview(makeLabel("名称", y: top - rowH * 2 - 2))
        nameField.frame = NSRect(x: fieldX, y: top - rowH * 2 + 2, width: fieldW - 50, height: 24)
        nameField.placeholderString = "如 GitHub"
        addSubview(nameField)

        addSubview(makeLabel("类型", y: top - rowH * 3 - 2))
        kindPopup.frame = NSRect(x: fieldX - 2, y: top - rowH * 3 - 2, width: 180, height: 26)
        for kind in [CommandKind.app, .url, .snippet, .shell] {
            kindPopup.addItem(withTitle: kind.title)
        }
        addSubview(kindPopup)

        addSubview(makeLabel("内容", y: top - rowH * 4 - 2))
        payloadField.frame = NSRect(x: fieldX, y: top - rowH * 4 + 2, width: fieldW, height: 24)
        payloadField.placeholderString = "应用名 / 网址 / 文本 / Shell 命令"
        addSubview(payloadField)

        let tip = lbLabel("应用名可填名称、Bundle ID 或 .app 路径。", size: 10.5, color: .tertiaryLabelColor)
        tip.frame = NSRect(x: fieldX, y: 2, width: fieldW, height: 14)
        addSubview(tip)

    }
    required init?(coder: NSCoder) { fatalError() }

    var selectedKind: CommandKind {
        switch kindPopup.indexOfSelectedItem {
        case 0: return .app
        case 1: return .url
        case 2: return .snippet
        default: return .shell
        }
    }
}

// MARK: - Pinned image ("贴图")

final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class PinController {
    static let shared = PinController()
    private var pins: [NSWindow] = []

    func show(image: NSImage) {
        var size = image.size
        if size.width < 1 || size.height < 1 {
            if let rep = image.representations.first {
                size = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
            } else {
                size = NSSize(width: 240, height: 160)
            }
        }
        // Pixels -> points for screenshots on Retina
        if let rep = image.representations.first, rep.pixelsWide > 0 {
            let scale = CGFloat(rep.pixelsWide) / max(image.size.width, 1)
            if scale > 1.01 { size = NSSize(width: image.size.width, height: image.size.height) }
        }
        let maxW: CGFloat = 560
        if size.width > maxW {
            let k = maxW / size.width
            size = NSSize(width: maxW, height: round(size.height * k))
        }
        size.width = max(size.width, 40)
        size.height = max(size.height, 40)

        let p = PinPanel(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false

        let view = PinImageView(frame: NSRect(origin: .zero, size: size))
        view.image = image
        view.onClose = { [weak p] in
            p?.orderOut(nil)
            self.pins.removeAll { $0 === p }
        }
        p.contentView = view

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.main ?? NSScreen.screens.first
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var origin = NSPoint(x: mouse.x - size.width / 2, y: mouse.y - size.height / 2)
        origin.x = max(vf.minX + 10, min(origin.x, vf.maxX - size.width - 10))
        origin.y = max(vf.minY + 10, min(origin.y, vf.maxY - size.height - 10))
        p.setFrameOrigin(origin)
        p.orderFrontRegardless()
        pins.append(p)
    }
}

final class PinImageView: NSView {
    var image: NSImage?
    var onClose: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        guard let image else { return }
        NSGraphicsContext.saveGraphicsState()
        let path = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
        path.addClip()
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        Theme.hairline.setStroke()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        border.lineWidth = 1
        border.stroke()
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: "关闭贴图") { [weak self] in self?.onClose?() })
        menu.popUp(positioning: nil, at: convert(event.locationInWindow, from: nil), in: self)
    }
}