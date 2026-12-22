import AppKit
import ApplicationServices

// MARK: - System bar items

/// Menu bar widgets that belong to the system rather than to a third-party bundle.
///
/// macOS 27's visibility restriction exposes the controllable ones through
/// `allowedSystemItems` indexes (verified on macOS 27.3: 2 = 时钟, 8 = 控制中心).
/// 「系统与 App 保护覆盖」and「正在播放」are MenuBarAgent children that the restriction
/// always hides and cannot be kept alive through any index or bundle ID.
enum SystemBarKind: String, CaseIterable {
    case protection
    case nowPlaying
    case controlCenter
    case clock

    var displayName: String {
        switch self {
        case .protection: return "系统保护覆盖"
        case .nowPlaying: return "正在播放"
        case .controlCenter: return "控制中心"
        case .clock: return "时钟"
        }
    }

    var symbolName: String {
        switch self {
        case .protection: return "checkmark.shield.fill"
        case .nowPlaying: return "play.circle.fill"
        case .controlCenter: return "switch.2"
        case .clock: return "clock.fill"
        }
    }

    /// Index inside `MBAssessmentModeConfiguration.allowedSystemItems`.
    var allowedIndex: Int? {
        switch self {
        case .clock: return 2
        case .controlCenter: return 8
        default: return nil
        }
    }

    var controllable: Bool { allowedIndex != nil }

    /// What the user sees by default when 顶栏收纳 is on: 时钟 and 控制中心 stay visible.
    var defaultStays: Bool { controllable }

    var syntheticBundleID: String { "tuckbar.system." + rawValue }
}

// MARK: - Accessibility helpers for menu bar items

extension AXPermission {
    /// All status items owned by `pid` (in menu bar order). Retries once with a longer
    /// timeout so a busy app doesn't silently drop out of the list.
    static func extrasMenuBarItems(pid: pid_t, timeout: Float = 0.25) -> [AXUIElement] {
        guard isTrusted, pid > 0 else { return [] }
        if let items = readExtrasMenuBarItems(pid: pid, timeout: timeout) { return items }
        guard let retry = readExtrasMenuBarItems(pid: pid, timeout: max(timeout, 0.7)) else { return [] }
        return retry
    }

    private static func readExtrasMenuBarItems(pid: pid_t, timeout: Float) -> [AXUIElement]? {
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax, timeout)
        var extras: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, "AXExtrasMenuBar" as CFString, &extras) == .success,
              let barValue = extras else { return nil }
        let bar = barValue as! AXUIElement
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar, kAXChildrenAttribute as CFString, &children) == .success,
              let arr = children as? [AXUIElement] else { return nil }
        return arr
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        var pv: CFTypeRef?
        var sv: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &pv) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sv) == .success,
              let pv, let sv else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(pv as! AXValue, .cgPoint, &point),
              AXValueGetValue(sv as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    static func stringValue(of element: AXUIElement, _ attribute: String) -> String {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &v) == .success,
              let v else { return "" }
        if let s = v as? String { return s }
        return "\(v)"
    }

    static func actionNames(of element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success,
              let list = names as? [String] else { return [] }
        return list
    }

    /// Hit-tests the centre of `frame` in the real menu bar. Hidden status items keep
    /// reporting a phantom frame in Accessibility, but the point then belongs to the
    /// system menu bar / a neighbour instead of this app's own item.
    static func isStatusItemVisible(pid: pid_t, frame: CGRect) -> Bool {
        guard isTrusted, pid > 0, frame.width > 1, frame.height > 1 else { return false }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.4)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(frame.midX), Float(frame.midY), &hit) == .success,
              let hit else { return false }
        var hitPid: pid_t = 0
        AXUIElementGetPid(hit, &hitPid)
        guard hitPid == pid else { return false }
        let role = stringValue(of: hit, kAXRoleAttribute)
        return role == "AXMenuBarItem" || role == "AXWindow" || role == "AXMenuBar"
    }

    /// A real left click at a screen point (Quartz top-left coordinates), like a user
    /// clicking the icon with the mouse. This opens every kind of status item — plain
    /// `NSMenu`s, `NSPopover`s and SwiftUI menus — unlike `AXPress`, which many apps ignore.
    @discardableResult
    static func clickStatusItem(at frame: CGRect, holdMilliseconds: UInt32 = 50) -> Bool {
        guard isTrusted, frame.width > 1, frame.height > 1 else { return false }
        let point = CGPoint(x: frame.midX, y: frame.midY)
        // Default event source + a short hover delay before pressing — the combination
        // status items (SwiftUI popovers / AppKit menus) reliably treat as a real click.
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        usleep(120_000)
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        usleep(max(holdMilliseconds, 60) * 1000)
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        return true
    }
}

// MARK: - Complete menu bar catalog

/// Enumerates everything that currently sits in the menu bar: third-party apps, Apple's
/// menu bar agents (天气 / 输入法) and system widgets (时钟 / 控制中心 / 正在播放 / 保护覆盖).
enum MenuBarCatalog {
    /// App bundle IDs that own a menu bar item but aren't listed as normal apps.
    private static let systemAgentNames: [String: String] = [
        "com.apple.weather.menu": "天气",
        "com.apple.TextInputMenuAgent": "输入法",
        "com.apple.MenuBarAgent": "系统菜单栏"
    ]

    private static let menuBarAgentBundleID = "com.apple.MenuBarAgent"

    /// System widgets seen at least once while the bar was unrestricted. While 顶栏收纳 is
    /// on, hidden widgets drop out of Accessibility, so we remember them for the list.
    private static var knownSystemKinds: Set<SystemBarKind> = []

    /// Records the system widgets present before any restriction is applied at launch.
    static func prime() {
        guard AXPermission.isTrusted else { return }
        _ = scan()
    }

    /// Classifies one MenuBarAgent child. Returns nil for children that are not ours to map.
    static func classifySystemItem(_ element: AXUIElement) -> SystemBarKind? {
        let desc = AXPermission.stringValue(of: element, kAXDescriptionAttribute)
        if desc.localizedCaseInsensitiveContains("now playing") || desc.contains("正在播放") {
            return .nowPlaying
        }
        if desc.contains("保护") || desc.localizedCaseInsensitiveContains("protection")
            || desc.localizedCaseInsensitiveContains("app protection") {
            return .protection
        }
        let actions = AXPermission.actionNames(of: element)
        guard !actions.contains(kAXPressAction as String) else { return nil }
        // Unlabelled system widgets: the wide one is the clock, the compact one is Control Center.
        if let frame = AXPermission.frame(of: element) {
            if frame.width >= 80 { return .clock }
            if frame.width >= 10 { return .controlCenter }
        }
        return nil
    }

    private static func systemIcon(for kind: SystemBarKind, size: CGFloat = 44) -> NSImage {
        let color: NSColor
        switch kind {
        case .clock: color = NSColor.adaptive(light: NSColor(hex: 0x3A3A3C), dark: NSColor(hex: 0xE8E8ED))
        case .controlCenter: color = NSColor.adaptive(light: NSColor(hex: 0x3A3A3C), dark: NSColor(hex: 0xE8E8ED))
        case .nowPlaying: color = NSColor.adaptive(light: NSColor(hex: 0x2F7CF6), dark: NSColor(hex: 0x5B9CFF))
        case .protection: color = NSColor.adaptive(light: NSColor(hex: 0x1F9D55), dark: NSColor(hex: 0x4CD97B))
        }
        let cfg = NSImage.SymbolConfiguration(pointSize: size * 0.72, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let img = NSImage(systemSymbolName: kind.symbolName, accessibilityDescription: kind.displayName)?
            .withSymbolConfiguration(cfg) ?? NSImage(size: NSSize(width: size, height: size))
        img.size = NSSize(width: size, height: size)
        return img
    }

    private static func syntheticEntry(for kind: SystemBarKind, iconSize: CGFloat = 44) -> AppEntry {
        AppEntry(bundleID: kind.syntheticBundleID,
                 name: kind.displayName,
                 url: URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true),
                 isRunning: true,
                 pid: nil,
                 hasStatusItem: true,
                 systemKind: kind,
                 customIcon: systemIcon(for: kind, size: iconSize),
                 controllable: kind.controllable)
    }

    /// Full list of menu bar items in menu bar order (left → right).
    static func scan() -> [AppEntry] {
        guard AXPermission.isTrusted else {
            // Without Accessibility we cannot see status items; fall back to running apps.
            return AppScanner.shared.runningEntries(menuBarOnly: false)
        }
        var ranked: [(CGFloat, AppEntry)] = []
        var foundKinds: Set<SystemBarKind> = []
        let me = AppScanner.ourBundleID

        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy != .prohibited else { continue }
            guard let bid = app.bundleIdentifier, !bid.isEmpty, bid != me else { continue }
            let pid = app.processIdentifier
            let items = AXPermission.extrasMenuBarItems(pid: pid)
            guard !items.isEmpty else { continue }

            if bid == menuBarAgentBundleID {
                for item in items {
                    guard let kind = classifySystemItem(item) else { continue }
                    foundKinds.insert(kind)
                    let x = AXPermission.frame(of: item)?.minX ?? .greatestFiniteMagnitude
                    ranked.append((x, syntheticEntry(for: kind)))
                }
                continue
            }

            let url = app.bundleURL ?? app.executableURL
                ?? URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true)
            var name = app.localizedName ?? url.deletingPathExtension().lastPathComponent
            if let special = systemAgentNames[bid] { name = special }
            else if name == "WeatherMenu" { name = "天气" }
            let firstFrame = items.first.flatMap { AXPermission.frame(of: $0) }
            let x = firstFrame?.minX ?? .greatestFiniteMagnitude
            let entry = AppEntry(bundleID: bid, name: name, url: url, isRunning: true,
                                 pid: pid, hasStatusItem: true)
            ranked.append((x, entry))
        }

        if foundKinds.isEmpty {
            // 顶栏收纳 already active at launch and MenuBarAgent's hidden widgets don't show in AX:
            // fall back to whatever we remembered (or the standard macOS 27 set).
            let remembered = knownSystemKinds.isEmpty ? Set(SystemBarKind.allCases) : knownSystemKinds
            for kind in remembered {
                ranked.append((.greatestFiniteMagnitude, syntheticEntry(for: kind)))
            }
        } else {
            knownSystemKinds.formUnion(foundKinds)
            // Hidden system widgets drop out of Accessibility while restricted; keep them listed.
            for kind in knownSystemKinds where !foundKinds.contains(kind) {
                ranked.append((.greatestFiniteMagnitude, syntheticEntry(for: kind)))
            }
        }

        // De-duplicate (an app may own several status items; we list it once).
        var seen = Set<String>()
        var unique: [(CGFloat, AppEntry)] = []
        for pair in ranked.sorted(by: { $0.0 < $1.0 }) {
            if seen.insert(pair.1.bundleID).inserted { unique.append(pair) }
        }
        return unique.map(\.1)
    }

    // MARK: Locating items

    static func menuBarAgentPid() -> pid_t? {
        NSWorkspace.shared.runningApplications
            .first { $0.bundleIdentifier == menuBarAgentBundleID }?
            .processIdentifier
    }

    /// Live frame of a catalog entry's status item (valid when the item is visible).
    static func frame(for entry: AppEntry) -> CGRect? {
        if let kind = entry.systemKind { return frame(forSystem: kind) }
        guard let pid = livePid(for: entry) else { return nil }
        return AXPermission.extrasMenuBarItems(pid: pid).first.flatMap { AXPermission.frame(of: $0) }
    }

    /// Resolves the app's current pid (the entry's pid may be stale after a relaunch).
    static func livePid(for entry: AppEntry) -> pid_t? {
        if let pid = entry.pid, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
            return pid
        }
        return NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == entry.bundleID }?.processIdentifier
    }

    static func frame(forSystem kind: SystemBarKind) -> CGRect? {
        guard let pid = menuBarAgentPid() else { return nil }
        for item in AXPermission.extrasMenuBarItems(pid: pid) {
            if classifySystemItem(item) == kind { return AXPermission.frame(of: item) }
        }
        return nil
    }

    /// Whether the item is actually drawn in the menu bar right now.
    static func isVisible(_ entry: AppEntry) -> Bool {
        guard AXPermission.isTrusted else { return true }
        if entry.isSystemItem {
            guard let pid = menuBarAgentPid(), let frame = frame(forSystem: entry.systemKind!) else { return false }
            return AXPermission.isStatusItemVisible(pid: pid, frame: frame)
        }
        guard let pid = livePid(for: entry), let frame = frame(for: entry) else { return false }
        return AXPermission.isStatusItemVisible(pid: pid, frame: frame)
    }
}

// MARK: - Temporary lift while opening a tucked app's menu

/// When the user clicks a tucked icon in the panel we briefly drop the visibility
/// restriction so the icon reappears, click it like a mouse would, and re-apply the
/// restriction once the user finishes with the opened menu / popover.
///
/// Re-applying the restriction while an `NSMenu` is tracking closes that menu (verified on
/// macOS 27.3), so we watch for the next user input (menu pick, outside click, Esc) and
/// only restore after it has been handled. Popover-style items survive the restore.
final class TuckSession {
    static let shared = TuckSession()

    /// Set by MenuBarController: re-applies the user's tuck configuration.
    var onRestoreRequested: (() -> Void)?

    private(set) var isSuspended = false
    private var eventMonitor: Any?
    private var restoreWork: DispatchWorkItem?
    private var ignoreInputUntil: Date = .distantFuture
    private let liftDelay: TimeInterval = 0.22

    private init() {}

    /// Releases the restriction, waits until the target item is really visible and its frame
    /// has stopped moving (the bar re-lays out progressively after the restriction drops),
    /// then clicks it like a mouse would. `resolve` returns the item's frame only when it is
    /// visible right now, or nil while it is still hidden / mid-layout.
    func liftForMenu(resolve: @escaping () -> CGRect?, fallback: (() -> Void)? = nil) {
        cancelPendingRestore()
        removeMonitor()
        isSuspended = true
        TuckEngine.shared.deactivate()
        pollForTarget(resolve: resolve, fallback: fallback, attemptsLeft: 30,
                      lastFrame: nil, stablePolls: 0)
    }

    private func pollForTarget(resolve: @escaping () -> CGRect?, fallback: (() -> Void)?,
                               attemptsLeft: Int, lastFrame: CGRect?, stablePolls: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, self.isSuspended else { return }
            if let frame = resolve(), frame.width > 4, frame.height > 4 {
                if let lastFrame, lastFrame.equalTo(frame) {
                    if stablePolls + 1 >= 3 {
                        if AXPermission.clickStatusItem(at: frame) {
                            self.startWatchingMenuDismissal()
                        } else {
                            self.restoreNow()
                            fallback?()
                        }
                        return
                    }
                    self.pollForTarget(resolve: resolve, fallback: fallback, attemptsLeft: attemptsLeft,
                                       lastFrame: frame, stablePolls: stablePolls + 1)
                } else {
                    self.pollForTarget(resolve: resolve, fallback: fallback, attemptsLeft: attemptsLeft,
                                       lastFrame: frame, stablePolls: 0)
                }
                return
            }
            guard attemptsLeft > 0 else {
                self.restoreNow()
                fallback?()
                return
            }
            self.pollForTarget(resolve: resolve, fallback: fallback, attemptsLeft: attemptsLeft - 1,
                               lastFrame: nil, stablePolls: 0)
        }
    }

    private func startWatchingMenuDismissal() {
        // Ignore the synthetic click we just posted.
        ignoreInputUntil = Date().addingTimeInterval(0.4)
        removeMonitor()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            self?.userDidInteract()
        }
    }

    private func userDidInteract() {
        guard isSuspended, Date() >= ignoreInputUntil else { return }
        scheduleRestore(after: 0.35)
    }

    private func scheduleRestore(after delay: TimeInterval) {
        restoreWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.restoreNow() }
        restoreWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Puts the restriction back immediately (no-op when nothing was lifted).
    func restoreNow() {
        cancelPendingRestore()
        removeMonitor()
        let wasSuspended = isSuspended
        isSuspended = false
        if wasSuspended, let onRestoreRequested { onRestoreRequested() }
    }

    /// Drops any pending restore/monitor without touching the engine (used when tuck is turned off).
    func cancel() {
        cancelPendingRestore()
        removeMonitor()
        isSuspended = false
    }

    private func cancelPendingRestore() {
        restoreWork?.cancel()
        restoreWork = nil
    }

    private func removeMonitor() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }
}