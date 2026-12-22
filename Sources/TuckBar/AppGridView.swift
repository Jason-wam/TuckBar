import AppKit

/// A custom icon grid used both in the menu bar panel and in the launcher.
final class AppGridView: NSView {
    var cellWidth: CGFloat = 72
    var cellHeight: CGFloat = 88
    var iconSize: CGFloat = 46
    var nameFontSize: CGFloat = 10.5
    var maxColumns: Int = 6
    var showBadges: Bool = false
    var selectedIndex: Int? { didSet { if selectedIndex != oldValue { needsDisplay = true } } }

    var onOpen: ((AppEntry) -> Void)?
    var onBadgeClick: ((AppEntry) -> Void)?
    /// Builds the context menu for the icon under the pointer (right-click).
    var menuProvider: ((AppEntry) -> NSMenu?)?
    /// Entries that can be moved between 常用 / 收纳 in edit mode. Defaults to all.
    var canEdit: ((AppEntry) -> Bool)?

    private(set) var entries: [AppEntry] = []
    private var hoverIndex: Int?
    private var trackingAreaRef: NSTrackingArea?
    private var isFav: ((AppEntry) -> Bool)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }

    func configure(cellWidth: CGFloat, cellHeight: CGFloat, iconSize: CGFloat,
                   nameFontSize: CGFloat, maxColumns: Int) {
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
        self.iconSize = iconSize
        self.nameFontSize = nameFontSize
        self.maxColumns = maxColumns
    }

    func setEntries(_ list: [AppEntry], isFavorite: ((AppEntry) -> Bool)? = nil) {
        entries = list
        isFav = isFavorite
        updateHeight()
        needsDisplay = true
    }

    var columns: Int {
        let usable = max(bounds.width - 8, cellWidth)
        return max(1, min(maxColumns, Int(usable / cellWidth)))
    }

    var preferredHeight: CGFloat {
        let cols = columns
        let rows = Int(ceil(Double(entries.count) / Double(cols)))
        return CGFloat(rows) * cellHeight
    }

    func updateHeight() {
        let h = preferredHeight
        if abs(frame.height - h) > 0.5 {
            setFrameSize(NSSize(width: frame.width, height: h))
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateHeight()
    }

    func cellRect(_ i: Int) -> NSRect {
        let cols = columns
        let col = i % cols
        let row = i / cols
        let totalW = CGFloat(cols) * cellWidth
        let left = max((bounds.width - totalW) / 2, 0)
        return NSRect(x: left + CGFloat(col) * cellWidth + 3,
                      y: CGFloat(row) * cellHeight + 3,
                      width: cellWidth - 6,
                      height: cellHeight - 6)
    }

    private func badgeRect(for cell: NSRect) -> NSRect {
        NSRect(x: cell.midX + iconSize / 2 - 13, y: cell.minY + 3, width: 22, height: 22)
    }

    private func index(at point: NSPoint) -> Int? {
        for i in 0..<entries.count {
            if cellRect(i).contains(point) { return i }
        }
        return nil
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !entries.isEmpty else { return }
        for (i, entry) in entries.enumerated() {
            let cell = cellRect(i)
            guard cell.intersects(dirtyRect) else { continue }
            let hovered = hoverIndex == i
            let selected = selectedIndex == i
            if selected {
                Theme.accentSoft.setFill()
                let p = NSBezierPath(roundedRect: cell, xRadius: 12, yRadius: 12)
                p.fill()
                Theme.accentBorder.setStroke()
                p.lineWidth = 1.5
                p.stroke()
            } else if hovered {
                Theme.subtleFill.setFill()
                NSBezierPath(roundedRect: cell, xRadius: 12, yRadius: 12).fill()
            }

            let icon = AppScanner.shared.icon(for: entry)
            let iconRect = NSRect(x: cell.midX - iconSize / 2,
                                  y: cell.minY + 8,
                                  width: iconSize,
                                  height: iconSize)
            icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0,
                      respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])

            let para = NSMutableParagraphStyle()
            para.alignment = .center
            para.lineBreakMode = .byTruncatingTail
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: nameFontSize, weight: .medium),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: para
            ]
            let nameRect = NSRect(x: cell.minX + 2,
                                  y: iconRect.maxY + 6,
                                  width: cell.width - 4,
                                  height: ceil(nameFontSize * 1.5) + 2)
            (entry.name as NSString).draw(in: nameRect, withAttributes: attrs)

            if showBadges && (canEdit?(entry) ?? true) {
                let badge = badgeRect(for: cell)
                let stays = isFav?(entry) ?? false
                (stays ? Theme.accent : NSColor.adaptive(light: NSColor(hex: 0x8E8E93), dark: NSColor(hex: 0xA0A0A6))).setFill()
                NSBezierPath(ovalIn: badge).fill()
                let sign = stays ? "−" : "+"
                let bpara = NSMutableParagraphStyle()
                bpara.alignment = .center
                let battrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 15, weight: .bold),
                    .foregroundColor: NSColor.white,
                    .paragraphStyle: bpara
                ]
                let str = sign as NSString
                let sz = str.size(withAttributes: battrs)
                str.draw(at: NSPoint(x: badge.midX - sz.width / 2, y: badge.midY - sz.height / 2), withAttributes: battrs)
            }
        }
    }

    // MARK: Hover & clicks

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

    /// Right-click on an icon asks the owner for its context menu.
    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        guard let idx = index(at: p) else { return nil }
        return menuProvider?(entries[idx])
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let idx = index(at: p) else { return }
        let entry = entries[idx]
        if showBadges && (canEdit?(entry) ?? true) && badgeRect(for: cellRect(idx)).contains(p) {
            onBadgeClick?(entry)
            return
        }
        onOpen?(entry)
    }
}