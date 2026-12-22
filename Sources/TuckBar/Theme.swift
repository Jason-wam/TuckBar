import AppKit
import ObjectiveC

// MARK: - Colors

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                  green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                  blue: CGFloat(hex & 0xFF) / 255.0,
                  alpha: alpha)
    }

    /// A color that resolves differently in light and dark appearance.
    static func adaptive(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark ? dark : light
        }
    }
}

enum Theme {
    static let accent = NSColor.adaptive(light: NSColor(hex: 0x2F7CF6), dark: NSColor(hex: 0x5B9CFF))
    static let accentText = NSColor.white
    static let accentSoft = NSColor.adaptive(light: NSColor(hex: 0x2F7CF6, alpha: 0.10), dark: NSColor(hex: 0x5B9CFF, alpha: 0.18))
    static let accentBorder = NSColor.adaptive(light: NSColor(hex: 0x2F7CF6, alpha: 0.50), dark: NSColor(hex: 0x5B9CFF, alpha: 0.55))
    static let card = NSColor.adaptive(light: NSColor(hex: 0xFFFFFF, alpha: 0.80), dark: NSColor(hex: 0xFFFFFF, alpha: 0.07))
    static let cardHover = NSColor.adaptive(light: NSColor(hex: 0xF2F7FF), dark: NSColor(hex: 0xFFFFFF, alpha: 0.12))
    static let sidebar = NSColor.adaptive(light: NSColor(hex: 0xF1F2F5, alpha: 0.72), dark: NSColor(hex: 0x1A1B1F, alpha: 0.55))
    static let hairline = NSColor.adaptive(light: NSColor(hex: 0x000000, alpha: 0.08), dark: NSColor(hex: 0xFFFFFF, alpha: 0.10))
    static let subtleFill = NSColor.adaptive(light: NSColor(hex: 0x000000, alpha: 0.05), dark: NSColor(hex: 0xFFFFFF, alpha: 0.08))
    static let keycap = NSColor.adaptive(light: NSColor(hex: 0xF0F1F3), dark: NSColor(hex: 0x3A3C42))
    static let keycapBorder = NSColor.adaptive(light: NSColor(hex: 0x000000, alpha: 0.09), dark: NSColor(hex: 0xFFFFFF, alpha: 0.12))
    static let selectionText = NSColor.adaptive(light: NSColor(hex: 0x1D1D1F), dark: NSColor(hex: 0xF5F5F7))
}

// MARK: - Label / Text helpers

func lbLabel(_ text: String = "", size: CGFloat = 13, weight: NSFont.Weight = .regular,
             color: NSColor = .labelColor, lines: Int = 1) -> NSTextField {
    let l = NSTextField(labelWithString: text)
    l.font = .systemFont(ofSize: size, weight: weight)
    l.textColor = color
    l.maximumNumberOfLines = lines
    l.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
    l.cell?.wraps = lines != 1
    l.isSelectable = false
    l.isEditable = false
    l.drawsBackground = false
    l.isBordered = false
    return l
}

func lbSymbol(_ name: String, size: CGFloat = 13, weight: NSFont.Weight = .medium,
              color: NSColor = .secondaryLabelColor, fallback: String = "bolt.fill") -> NSImageView {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
    let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        ?? NSImage(systemSymbolName: fallback, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        ?? NSImage()
    let iv = NSImageView(image: img)
    iv.contentTintColor = color
    iv.imageScaling = .scaleNone
    iv.translatesAutoresizingMaskIntoConstraints = false
    return iv
}

// MARK: - Buttons

final class LBButton: NSButton {
    enum Style { case primary, secondary, ghost }

    private let style: Style
    private var trackingAreaRef: NSTrackingArea?
    private var hovered = false
    private let titleFont: NSFont
    private let baseTitle: String
    private let symbolName: String?
    private let symbolPointSize: CGFloat
    private let fixedWidth: CGFloat?
    private let fixedHeight: CGFloat?

    init(_ title: String = "", symbol: String? = nil, style: Style = .secondary,
         fontSize: CGFloat = 12.5, symbolSize: CGFloat = 12.5,
         width: CGFloat? = nil, height: CGFloat? = nil,
         target: AnyObject? = nil, action: Selector? = nil) {
        self.style = style
        self.baseTitle = title
        self.titleFont = .systemFont(ofSize: fontSize, weight: style == .primary ? .semibold : .medium)
        self.symbolName = symbol
        self.symbolPointSize = symbolSize
        self.fixedWidth = width
        self.fixedHeight = height
        super.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        imageHugsTitle = true
        if let symbol {
            let cfg = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .medium)
            let sym = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
                ?? NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            if let sym {
                if title.isEmpty {
                    // Center each SF Symbol in an identical square canvas so icon-only buttons
                    // line up vertically regardless of the symbol's own bounding box.
                    let box = ceil(max(sym.size.width, sym.size.height)) + 4
                    let canvas = NSImage(size: NSSize(width: box, height: box), flipped: false) { rect in
                        let s = sym.size
                        sym.draw(in: NSRect(x: (rect.width - s.width) / 2, y: (rect.height - s.height) / 2,
                                            width: s.width, height: s.height),
                                 from: .zero, operation: .sourceOver, fraction: 1)
                        return true
                    }
                    canvas.isTemplate = true
                    image = canvas
                } else {
                    image = sym
                }
            }
            imageScaling = .scaleProportionallyDown
        }
        cell?.wraps = false
        cell?.lineBreakMode = .byTruncatingTail
        cell?.isScrollable = false
        translatesAutoresizingMaskIntoConstraints = false
        refresh()
        if let w = fixedWidth { widthAnchor.constraint(equalToConstant: w).isActive = true }
        if let h = fixedHeight { heightAnchor.constraint(equalToConstant: h).isActive = true }
        if fixedWidth == nil && fixedHeight == nil {
            widthAnchor.constraint(equalToConstant: 28).isActive = true
            heightAnchor.constraint(equalToConstant: 28).isActive = true
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingAreaRef { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingAreaRef = t
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; refresh() }
    override func mouseExited(with event: NSEvent) { hovered = false; refresh() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    private func refresh() {
        guard let layer else { return }
        layer.cornerRadius = (fixedHeight ?? 28) / 2 >= 13 ? 8 : (fixedHeight ?? 28) / 2
        if fixedWidth != nil && fixedHeight != nil && fixedWidth == fixedHeight {
            layer.cornerRadius = (fixedWidth ?? 28) / 2
        }
        let title = baseTitle
        switch style {
        case .primary:
            layer.backgroundColor = (hovered ? Theme.accent.blended(withFraction: 0.12, of: .white) ?? Theme.accent : Theme.accent).cgColor
            layer.borderWidth = 0
            contentTintColor = .white
            attributedTitle = NSAttributedString(string: title, attributes: [.font: titleFont, .foregroundColor: NSColor.white])
        case .secondary:
            layer.backgroundColor = (hovered ? Theme.cardHover : Theme.card).cgColor
            layer.borderWidth = 1
            layer.borderColor = (hovered ? Theme.accentBorder : Theme.hairline).cgColor
            contentTintColor = .labelColor
            attributedTitle = NSAttributedString(string: title, attributes: [.font: titleFont, .foregroundColor: NSColor.labelColor])
        case .ghost:
            layer.backgroundColor = (hovered ? Theme.subtleFill : NSColor.clear).cgColor
            layer.borderWidth = 0
            contentTintColor = hovered ? NSColor.labelColor : NSColor.secondaryLabelColor
            attributedTitle = NSAttributedString(string: title, attributes: [.font: titleFont, .foregroundColor: hovered ? NSColor.labelColor : NSColor.secondaryLabelColor])
        }
    }

    override func mouseDown(with event: NSEvent) {
        // Keep the title/image colors intact while pressing.
        super.mouseDown(with: event)
        refresh()
    }
}

// MARK: - Keycap

final class KeycapView: NSView {
    var text: String { didSet { needsDisplay = true } }
    var fontSize: CGFloat

    init(text: String, fontSize: CGFloat = 12) {
        self.text = text
        self.fontSize = fontSize
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        Theme.keycap.setFill()
        path.fill()
        Theme.keycapBorder.setStroke()
        path.lineWidth = 1
        path.stroke()
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: para
        ]
        let str = text as NSString
        let sz = str.size(withAttributes: attrs)
        str.draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2), withAttributes: attrs)
    }
}

// MARK: - Menu item with closure

final class ClosureMenuItem: NSMenuItem {
    private var handler: (() -> Void)?

    convenience init(title: String, symbol: String? = nil, handler: @escaping () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.target = self
        self.handler = handler
        if let symbol { self.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    @objc private func fire() { handler?() }
}

// MARK: - Geometry helpers

extension NSView {
    var width: CGFloat { bounds.width }
    var height: CGFloat { bounds.height }
}

extension NSWindow {
    func centerOnScreen(offsetY: CGFloat = 0) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let vf = screen.visibleFrame
        let sz = frame.size
        let x = round(vf.midX - sz.width / 2)
        let y = round(vf.midY - sz.height / 2 + offsetY)
        setFrameOrigin(NSPoint(x: x, y: y))
    }

    func clampToScreen() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let vf = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        var f = frame
        if f.maxX > vf.maxX { f.origin.x = vf.maxX - f.width }
        if f.minX < vf.minX { f.origin.x = vf.minX }
        if f.maxY > vf.maxY { f.origin.y = vf.maxY - f.height }
        if f.minY < vf.minY { f.origin.y = vf.minY }
        setFrameOrigin(f.origin)
    }
}

// MARK: - Window factory

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

enum WindowFactory {
    static func panel(size: NSSize, level: NSWindow.Level = .floating, movable: Bool = true) -> KeyPanel {
        let p = KeyPanel(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        p.isMovableByWindowBackground = movable
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = level
        p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.becomesKeyOnlyIfNeeded = false
        return p
    }
}

/// Blur layer that never swallows mouse events, so background clicks reach the window for dragging.
final class PassthroughEffectView: NSVisualEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Rounded, translucent, flipped root view used by all TuckBar panels.
class RoundedRootView: NSView {
    let effect: NSVisualEffectView = PassthroughEffectView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.masksToBounds = true
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]
        addSubview(effect)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// Clicks on non-interactive background (blur layer, labels, plain containers) fall through
    /// to this view so the window can be dragged by its background, like a native title bar.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit === self || hit === effect { return self }
        // Scroll content (rows, switches, document view) must stay interactive so wheel /
        // trackpad scrolling and row controls receive events instead of the window drag.
        var ancestor: NSView? = hit
        while let cur = ancestor, cur !== self {
            if cur is NSScrollView { return hit }
            ancestor = cur.superview
        }
        if let tf = hit as? NSTextField, !tf.isEditable { return self }
        // Plain NSView containers (no custom mouseDown) should not swallow the drag.
        let imp = class_getMethodImplementation(type(of: hit), #selector(NSResponder.mouseDown(with:)))
        let base = class_getMethodImplementation(NSView.self, #selector(NSResponder.mouseDown(with:)))
        if imp == base { return self }
        return hit
    }

    override func mouseDown(with event: NSEvent) {
        if let w = window, w.isMovableByWindowBackground {
            w.performDrag(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func layout() {
        super.layout()
        effect.frame = bounds
        layer?.cornerRadius = 16
        layer?.borderWidth = 1
        layer?.borderColor = Theme.hairline.cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
        needsDisplay = true
    }
}

/// Simple flipped container for scroll documents.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Time formatting

enum TimeFormat {
    private static let hm: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    private static let md: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()

    static func relative(_ date: Date, now: Date = Date()) -> String {
        let diff = now.timeIntervalSince(date)
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(Int(diff / 60)) 分钟前" }
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) { return hm.string(from: date) }
        if cal.isDateInYesterday(date) { return "昨天 " + hm.string(from: date) }
        return md.string(from: date)
    }
}

func lbSymbolImage(_ name: String, size: CGFloat = 13, weight: NSFont.Weight = .medium,
                   color: NSColor = .secondaryLabelColor, fallback: String = "bolt.fill") -> NSImage {
    let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        ?? NSImage(systemSymbolName: fallback, accessibilityDescription: nil) ?? NSImage()
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
    return base.withSymbolConfiguration(cfg) ?? base
}

/// Rounded card background that redraws itself for light / dark appearance.
class CardView: NSView {
    var fillColor: NSColor = Theme.card { didSet { needsDisplay = true } }
    var cornerRadius: CGFloat = 12
    var lineColor: NSColor = Theme.hairline { didSet { needsDisplay = true } }
    var lineWidth: CGFloat = 1 { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
        fillColor.setFill()
        path.fill()
        if lineWidth > 0 {
            lineColor.setStroke()
            path.lineWidth = lineWidth
            path.stroke()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
