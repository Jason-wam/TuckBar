import AppKit

/// Small floating toast used for short confirmations.
final class HUD {
    static let shared = HUD()
    private var panel: NSPanel?
    private var workItem: DispatchWorkItem?

    func show(_ text: String) {
        workItem?.cancel()
        panel?.orderOut(nil)

        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let textWidth = (text as NSString).size(withAttributes: [.font: font]).width
        let size = NSSize(width: max(140, ceil(textWidth) + 48), height: 40)

        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false

        let view = HUDView(frame: NSRect(origin: .zero, size: size))
        view.text = text
        p.contentView = view

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: round(vf.midX - size.width / 2), y: round(vf.maxY - 130)))
        }
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            p.animator().alphaValue = 1
        }
        panel = p

        let item = DispatchWorkItem { [weak p] in
            guard let p else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                p.animator().alphaValue = 0
            }, completionHandler: {
                p.orderOut(nil)
            })
        }
        workItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: item)
    }
}

private final class HUDView: NSView {
    var text = ""
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        NSColor.adaptive(light: NSColor(hex: 0x1D1D1F, alpha: 0.92),
                         dark: NSColor(hex: 0xF2F2F4, alpha: 0.95)).setFill()
        path.fill()
        let color = NSColor.adaptive(light: NSColor.white, dark: NSColor(hex: 0x1D1D1F))
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: color,
            .paragraphStyle: para
        ]
        let str = text as NSString
        let sz = str.size(withAttributes: attrs)
        str.draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2), withAttributes: attrs)
    }
}