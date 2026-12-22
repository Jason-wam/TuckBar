import AppKit
import Foundation

final class AppEntry {
    let bundleID: String
    let name: String
    let url: URL
    let isRunning: Bool
    let pid: pid_t?
    let hasStatusItem: Bool
    /// Non-nil for synthetic system widgets (时钟 / 控制中心 / 正在播放 / 系统保护覆盖).
    let systemKind: SystemBarKind?
    /// Icon override for synthetic entries.
    let customIcon: NSImage?
    /// False for system widgets that 顶栏收纳 always hides and cannot be kept alive.
    let controllable: Bool
    let lowerName: String
    let pinyinFull: String
    let pinyinInitials: String

    init(bundleID: String, name: String, url: URL, isRunning: Bool, pid: pid_t?, hasStatusItem: Bool,
         systemKind: SystemBarKind? = nil, customIcon: NSImage? = nil, controllable: Bool = true) {
        self.bundleID = bundleID
        self.name = name
        self.url = url
        self.isRunning = isRunning
        self.pid = pid
        self.hasStatusItem = hasStatusItem
        self.systemKind = systemKind
        self.customIcon = customIcon
        self.controllable = controllable
        self.lowerName = name.lowercased()
        let py = AppScanner.pinyin(of: name)
        self.pinyinFull = py.full
        self.pinyinInitials = py.initials
    }

    var isSystemItem: Bool { systemKind != nil }
}

/// Scans installed apps and running apps, and provides fuzzy (name / pinyin / initials) search.
final class AppScanner {
    static let shared = AppScanner()
    static let ourBundleID = Bundle.main.bundleIdentifier ?? "com.tuckbar.app"

    private(set) var diskApps: [AppEntry] = []
    private var runningByID: [String: AppEntry] = [:]
    private let iconCache = NSCache<NSString, NSImage>()
    private var scannedDisk = false
    private static var pinyinCache: [String: (full: String, initials: String)] = [:]

    // MARK: Pinyin

    static func pinyin(of name: String) -> (full: String, initials: String) {
        if let cached = pinyinCache[name] { return cached }
        let mutable = NSMutableString(string: name) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripCombiningMarks, false)
        let latin = (mutable as String).lowercased()
        let tokens = latin.split { $0 == " " || $0 == "-" || $0 == "'" || $0 == "_" || $0 == "." }
        let full = latin.filter { $0.isLetter || $0.isNumber }
        let initials = tokens.compactMap { $0.first.map(String.init) }.joined()
        let result = (full, initials)
        pinyinCache[name] = result
        return result
    }

    // MARK: Disk scan

    func refreshDiskIfNeeded() {
        if !scannedDisk { refreshDisk() }
    }

    func refreshDisk() {
        scannedDisk = true
        let fm = FileManager.default
        var roots = ["/Applications", "/System/Applications", "/System/Applications/Utilities"]
        let homeApps = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications")
        if fm.fileExists(atPath: homeApps.path) { roots.append(homeApps.path) }

        var found: [String: URL] = [:]
        for root in roots {
            let rootURL = URL(fileURLWithPath: root, isDirectory: true)
            guard let enumerator = fm.enumerator(at: rootURL,
                                                includingPropertiesForKeys: [.isDirectoryKey],
                                                options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            var guardCount = 0
            for case let url as URL in enumerator {
                guardCount += 1
                if guardCount > 5000 { break }
                if url.pathExtension.lowercased() == "app" {
                    enumerator.skipDescendants()
                    let bid = AppScanner.bundleID(forAppAt: url)
                    if bid != AppScanner.ourBundleID { found[bid] = url }
                }
            }
        }

        diskApps = found.map { (bid, url) in
            AppEntry(bundleID: bid, name: AppScanner.displayName(forAppAt: url), url: url,
                     isRunning: false, pid: nil, hasStatusItem: false)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func bundleID(forAppAt url: URL) -> String {
        if let bid = Bundle(url: url)?.bundleIdentifier, !bid.isEmpty { return bid }
        return url.path
    }

    private static func displayName(forAppAt url: URL) -> String {
        if let b = Bundle(url: url) {
            if let n = b.localizedInfoDictionary?["CFBundleDisplayName"] as? String, !n.isEmpty { return n }
            if let n = b.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, !n.isEmpty { return n }
            if let n = b.object(forInfoDictionaryKey: "CFBundleName") as? String, !n.isEmpty { return n }
        }
        return url.deletingPathExtension().lastPathComponent
    }

    // MARK: Running apps

    func refreshRunning() {
        let trusted = AXPermission.isTrusted
        var map: [String: AppEntry] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy != .prohibited else { continue }
            guard let bid = app.bundleIdentifier, !bid.isEmpty, bid != AppScanner.ourBundleID else { continue }
            // Skip system agents unless they are regular apps (Finder, Safari…).
            if bid.hasPrefix("com.apple.") && app.activationPolicy != .regular { continue }
            guard let url = app.bundleURL else { continue }
            // Skip helpers / XPC services nested inside another app bundle (e.g. "哔哩哔哩 Helper").
            if url.path.contains(".app/Contents/") { continue }
            let name = app.localizedName ?? url.deletingPathExtension().lastPathComponent
            let hasStatus = trusted && AXPermission.hasExtrasMenuBar(pid: app.processIdentifier)
            map[bid] = AppEntry(bundleID: bid, name: name, url: url, isRunning: true,
                                pid: app.processIdentifier, hasStatusItem: hasStatus)
        }
        runningByID = map
    }

    /// Running apps for the menu bar panel. When AX is trusted and `menuBarOnly` is true,
    /// only apps that actually expose a status item are returned.
    func runningEntries(menuBarOnly: Bool) -> [AppEntry] {
        let list = runningByID.values.filter { entry in
            if !menuBarOnly { return true }
            if AXPermission.isTrusted { return entry.hasStatusItem }
            return true
        }
        return list.sorted { a, b in
            let fa = AppStore.shared.isFavorite(a.bundleID), fb = AppStore.shared.isFavorite(b.bundleID)
            if fa != fb { return fa }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    func mergedEntries() -> [AppEntry] {
        refreshDiskIfNeeded()
        var merged = diskApps
        for (bid, entry) in runningByID {
            if let i = merged.firstIndex(where: { $0.bundleID == bid }) {
                merged[i] = entry
            } else {
                merged.append(entry)
            }
        }
        return merged
    }

    func entry(forBundleID bid: String) -> AppEntry? {
        refreshDiskIfNeeded()
        if let running = runningByID[bid] { return running }
        return diskApps.first { $0.bundleID == bid }
    }

    func entry(forURL url: URL) -> AppEntry? {
        let bid = AppScanner.bundleID(forAppAt: url)
        if let e = entry(forBundleID: bid) { return e }
        return AppEntry(bundleID: bid, name: AppScanner.displayName(forAppAt: url), url: url,
                        isRunning: false, pid: nil, hasStatusItem: false)
    }

    /// Fuzzy search over app name, full pinyin and pinyin initials.
    func search(_ query: String) -> [AppEntry] {
        let all = mergedEntries()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return all }
        let qCompact = q.filter { $0.isLetter || $0.isNumber }
        let recents = AppStore.shared.recentBundleIDs

        var scored: [(AppEntry, Int)] = []
        for e in all {
            var score = Int.max
            if e.lowerName == q { score = 0 }
            else if e.lowerName.hasPrefix(q) { score = 1 }
            else if !qCompact.isEmpty && e.pinyinInitials == qCompact { score = 2 }
            else if !qCompact.isEmpty && e.pinyinInitials.hasPrefix(qCompact) { score = 3 }
            else if !qCompact.isEmpty && e.pinyinFull.hasPrefix(qCompact) { score = 4 }
            else if e.lowerName.contains(q) { score = 5 }
            else if !qCompact.isEmpty && e.pinyinFull.contains(qCompact) { score = 6 }
            if score != Int.max {
                let recentBonus = recents.firstIndex(of: e.bundleID) ?? 50
                scored.append((e, score * 60 + recentBonus))
            }
        }
        return scored.sorted { $0.1 < $1.1 }.map(\.0)
    }

    // MARK: Icons

    func icon(for entry: AppEntry) -> NSImage {
        if let custom = entry.customIcon { return custom }
        let key = entry.bundleID as NSString
        if let cached = iconCache.object(forKey: key) { return cached }
        let img = NSWorkspace.shared.icon(forFile: entry.url.path)
        iconCache.setObject(img, forKey: key)
        return img
    }

    // MARK: Open / reveal

    func open(_ entry: AppEntry) {
        AppStore.shared.recordRecent(entry.bundleID)
        if let pid = entry.pid,
           let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
            app.activate(options: [.activateAllWindows])
        } else {
            NSWorkspace.shared.openApplication(at: entry.url,
                                               configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
        }
    }

    func reveal(_ entry: AppEntry) {
        NSWorkspace.shared.activateFileViewerSelecting([entry.url])
    }
}