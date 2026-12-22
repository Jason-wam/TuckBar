import AppKit
import Foundation

extension Notification.Name {
    static let clipsDidChange = Notification.Name("TuckBar.clipsDidChange")
    static let notesDidChange = Notification.Name("TuckBar.notesDidChange")
    static let commandsDidChange = Notification.Name("TuckBar.commandsDidChange")
    static let favoritesDidChange = Notification.Name("TuckBar.favoritesDidChange")
    static let tuckDidChange = Notification.Name("TuckBar.tuckDidChange")
    static let tuckRulesDidChange = Notification.Name("TuckBar.tuckRulesDidChange")
    static let shelfDidChange = Notification.Name("TuckBar.shelfDidChange")
}

enum ShelfError: LocalizedError {
    case empty
    case zipFailed

    var errorDescription: String? {
        switch self {
        case .empty: return "暂存架是空的，先收几个文件吧"
        case .zipFailed: return "打包 ZIP 失败"
        }
    }
}

enum CommandStoreError: LocalizedError {
    case emptyKey
    case invalidKey
    case reservedKey(String)
    case duplicateKey(String)
    case emptyName
    case emptyPayload

    var errorDescription: String? {
        switch self {
        case .emptyKey: return "请填写一个按键"
        case .invalidKey: return "按键只能是一个字母、数字或 , . / 这类符号"
        case .reservedKey(let k): return "按键 \(k) 已被内置指令占用，换一个吧"
        case .duplicateKey(let k): return "按键 \(k) 已经分配给其他自定义指令了"
        case .emptyName: return "请填写指令名称"
        case .emptyPayload: return "请填写指令内容"
        }
    }
}

/// Local persistence + business logic for the clone.
final class AppStore {
    static let shared = AppStore()
    static let version = "1.7.2"

    private let fm = FileManager.default
    let dataDir: URL
    let imagesDir: URL
    private let clipsURL: URL
    private let notesURL: URL
    private let commandsURL: URL
    private let shelfURL: URL
    let shelfAssetsDir: URL
    private let sandboxMode: Bool
    let defaults: UserDefaults

    private(set) var clips: [ClipItem] = []
    private(set) var notes: [NoteItem] = []
    private(set) var commands: [CustomCommand] = []
    private(set) var shelfItems: [ShelfItem] = []

    private var lastClipboardChangeCount: Int = -1
    private var didLoad = false

    private init() {
        let env = ProcessInfo.processInfo.environment
        let sandbox = env["TUCKBAR_DATA_DIR"] != nil
        sandboxMode = sandbox
        if sandbox, let custom = env["TUCKBAR_DATA_DIR"], !custom.isEmpty {
            dataDir = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            let current = base.appendingPathComponent("TuckBar", isDirectory: true)
            // One-time migration of data from the previous app identity.
            let legacy = base.appendingPathComponent("LiteBarClone", isDirectory: true)
            if !FileManager.default.fileExists(atPath: current.path),
               FileManager.default.fileExists(atPath: legacy.path) {
                try? FileManager.default.copyItem(at: legacy, to: current)
            }
            dataDir = current
        }
        imagesDir = dataDir.appendingPathComponent("images", isDirectory: true)
        clipsURL = dataDir.appendingPathComponent("clips.json")
        notesURL = dataDir.appendingPathComponent("notes.json")
        commandsURL = dataDir.appendingPathComponent("commands.json")
        shelfURL = dataDir.appendingPathComponent("shelf.json")
        shelfAssetsDir = dataDir.appendingPathComponent("shelf-assets", isDirectory: true)

        if sandbox, let d = UserDefaults(suiteName: "TuckBarSandbox") {
            d.removePersistentDomain(forName: "TuckBarSandbox")
            defaults = d
        } else {
            defaults = .standard
            AppStore.migrateLegacyDefaults()
        }
        load()
    }

    /// One-time copy of preferences (favorites, tuck rules…) from the old bundle identifier.
    private static func migrateLegacyDefaults() {
        let legacyDomain = "com.loomy.litebar.replica"
        guard let currentID = Bundle.main.bundleIdentifier, currentID != legacyDomain else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "didMigrateLegacyDefaults") else { return }
        if let legacy = defaults.persistentDomain(forName: legacyDomain), !legacy.isEmpty {
            for (key, value) in legacy where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
        defaults.set(true, forKey: "didMigrateLegacyDefaults")
    }

    // MARK: - Setup

    private func ensureDirs() {
        try? fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: shelfAssetsDir, withIntermediateDirectories: true)
    }

    private func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    private func write<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }

    func load() {
        guard !didLoad else { return }
        didLoad = true
        ensureDirs()
        clips = read([ClipItem].self, from: clipsURL) ?? []
        notes = read([NoteItem].self, from: notesURL) ?? []
        commands = read([CustomCommand].self, from: commandsURL) ?? []
        shelfItems = read([ShelfItem].self, from: shelfURL) ?? []
    }

    private func notify(_ name: Notification.Name) {
        NotificationCenter.default.post(name: name, object: self)
    }

    // MARK: - Settings

    var maxClips: Int {
        get {
            let v = defaults.integer(forKey: "maxClips")
            return v > 0 ? v : 200
        }
        set {
            defaults.set(max(10, min(newValue, 2000)), forKey: "maxClips")
            trimClips()
            saveClips()
            notify(.clipsDidChange)
        }
    }

    var favoriteBundleIDs: [String] {
        get { defaults.stringArray(forKey: "favoriteBundleIDs") ?? [] }
        set {
            defaults.set(newValue, forKey: "favoriteBundleIDs")
            notify(.favoritesDidChange)
        }
    }

    var tuckEnabled: Bool {
        get { defaults.bool(forKey: "tuckEnabled") }
        set {
            defaults.set(newValue, forKey: "tuckEnabled")
            notify(.tuckDidChange)
        }
    }

    var recentBundleIDs: [String] {
        get { defaults.stringArray(forKey: "recentBundleIDs") ?? [] }
        set { defaults.set(Array(newValue.prefix(24)), forKey: "recentBundleIDs") }
    }

    func isFavorite(_ bundleID: String) -> Bool {
        favoriteBundleIDs.contains(bundleID)
    }

    func toggleFavorite(_ bundleID: String) {
        setFavorite(bundleID, !isFavorite(bundleID))
    }

    /// Pins / unpins an app in 「常用」. Unpinning also clears per-app tuck overrides so the
    /// app doesn't stay pinned through `keptBundleIDs`.
    func setFavorite(_ bundleID: String, _ favorite: Bool) {
        var list = favoriteBundleIDs
        let had = list.contains(bundleID)
        if favorite {
            guard !had else { return }
            list.insert(bundleID, at: 0)
        } else {
            guard had else { return }
            list.removeAll { $0 == bundleID }
            var kept = keptBundleIDs
            kept.removeAll { $0 == bundleID }
            defaults.set(kept, forKey: "keptBundleIDs")
            var tucked = tuckedBundleIDs
            tucked.removeAll { $0 == bundleID }
            defaults.set(tucked, forKey: "tuckedBundleIDs")
        }
        favoriteBundleIDs = list
        notify(.tuckRulesDidChange)
    }

    // MARK: 顶栏收纳 rules (per-app overrides)

    /// Bundle IDs explicitly kept out of the bar while 顶栏收纳 is on.
    var tuckedBundleIDs: [String] {
        get { defaults.stringArray(forKey: "tuckedBundleIDs") ?? [] }
        set { defaults.set(newValue, forKey: "tuckedBundleIDs"); notify(.tuckRulesDidChange) }
    }

    /// Bundle IDs explicitly forced to stay in the bar while 顶栏收纳 is on (even if not 常用).
    var keptBundleIDs: [String] {
        get { defaults.stringArray(forKey: "keptBundleIDs") ?? [] }
        set { defaults.set(newValue, forKey: "keptBundleIDs"); notify(.tuckRulesDidChange) }
    }

    /// Whether the app's icon stays in the bar while 顶栏收纳 is on.
    /// Default: only 常用 apps stay; per-app overrides win.
    func staysInBarWhenTucked(_ bundleID: String) -> Bool {
        if tuckedBundleIDs.contains(bundleID) { return false }
        if keptBundleIDs.contains(bundleID) { return true }
        return isFavorite(bundleID)
    }

    /// Toggles the per-app override so the icon is tucked (hidden) or stays visible while 顶栏收纳 is on.
    func toggleStaysInBarWhenTucked(_ bundleID: String) {
        var tucked = tuckedBundleIDs
        var kept = keptBundleIDs
        if staysInBarWhenTucked(bundleID) {
            tucked.removeAll { $0 == bundleID }
            tucked.append(bundleID)
            kept.removeAll { $0 == bundleID }
        } else {
            tucked.removeAll { $0 == bundleID }
            kept.removeAll { $0 == bundleID }
            kept.append(bundleID)
        }
        defaults.set(tucked, forKey: "tuckedBundleIDs")
        defaults.set(kept, forKey: "keptBundleIDs")
        notify(.tuckRulesDidChange)
    }

    /// Bundle IDs shown in the panel's 「常用」 section: favourites that are not
    /// explicitly tucked, plus apps the user forced back into the bar.
    func stayingDisplayIDs() -> [String] {
        var ids = favoriteBundleIDs.filter { staysInBarWhenTucked($0) }
        for id in keptBundleIDs where !ids.contains(id) { ids.append(id) }
        return ids
    }

    /// Bundle IDs whose menu bar items stay visible while 顶栏收纳 is on.
    func tuckKeepList() -> [String] {
        var keep = Set(keptBundleIDs)
        keep.formUnion(favoriteBundleIDs.filter { !tuckedBundleIDs.contains($0) })
        return Array(keep)
    }

    /// Sets the per-app override without no-op notifications.
    func setStaysInBarWhenTucked(_ bundleID: String, stays: Bool) {
        guard staysInBarWhenTucked(bundleID) != stays else { return }
        toggleStaysInBarWhenTucked(bundleID)
    }

    // MARK: 顶栏收纳 rules (system widgets)

    /// System widgets (raw values of `SystemBarKind`) explicitly tucked / kept.
    var tuckedSystemItems: [String] {
        get { defaults.stringArray(forKey: "tuckedSystemItems") ?? [] }
        set { defaults.set(newValue, forKey: "tuckedSystemItems"); notify(.tuckRulesDidChange) }
    }

    var keptSystemItems: [String] {
        get { defaults.stringArray(forKey: "keptSystemItems") ?? [] }
        set { defaults.set(newValue, forKey: "keptSystemItems"); notify(.tuckRulesDidChange) }
    }

    /// Whether a system widget stays in the bar while 顶栏收纳 is on.
    /// 时钟 / 控制中心 stay by default; 正在播放 / 系统保护覆盖 can't be kept (always hidden).
    func staysInBarWhenTucked(system kind: SystemBarKind) -> Bool {
        guard kind.controllable else { return false }
        if tuckedSystemItems.contains(kind.rawValue) { return false }
        if keptSystemItems.contains(kind.rawValue) { return true }
        return kind.defaultStays
    }

    func toggleStaysInBarWhenTucked(system kind: SystemBarKind) {
        setStaysInBarWhenTucked(system: kind, stays: !staysInBarWhenTucked(system: kind))
    }

    func setStaysInBarWhenTucked(system kind: SystemBarKind, stays: Bool) {
        guard kind.controllable, staysInBarWhenTucked(system: kind) != stays else { return }
        var tucked = tuckedSystemItems
        var kept = keptSystemItems
        tucked.removeAll { $0 == kind.rawValue }
        kept.removeAll { $0 == kind.rawValue }
        if stays { kept.append(kind.rawValue) } else { tucked.append(kind.rawValue) }
        defaults.set(tucked, forKey: "tuckedSystemItems")
        defaults.set(kept, forKey: "keptSystemItems")
        notify(.tuckRulesDidChange)
    }

    /// Unified rule for an entry from the menu bar catalog (app or system widget).
    func staysInBarWhenTucked(_ entry: AppEntry) -> Bool {
        if let kind = entry.systemKind { return staysInBarWhenTucked(system: kind) }
        return staysInBarWhenTucked(entry.bundleID)
    }

    func toggleStaysInBarWhenTucked(_ entry: AppEntry) {
        if let kind = entry.systemKind {
            toggleStaysInBarWhenTucked(system: kind)
        } else {
            toggleStaysInBarWhenTucked(entry.bundleID)
        }
    }

    func setStaysInBarWhenTucked(_ entry: AppEntry, stays: Bool) {
        if let kind = entry.systemKind {
            setStaysInBarWhenTucked(system: kind, stays: stays)
        } else {
            setStaysInBarWhenTucked(entry.bundleID, stays: stays)
        }
    }

    /// Indexes handed to `MBAssessmentModeConfiguration.allowedSystemItems` while tuck is on.
    /// 2 = 时钟, 8 = 控制中心; 0/1/3–7 are widgets TuckBar doesn't manage — keeping them
    /// allowed is harmless and protects whatever the system draws there.
    func tuckKeepSystemIndexes() -> [Int] {
        var idx: [Int] = [0, 1, 3, 4, 5, 6, 7]
        if staysInBarWhenTucked(system: .clock) { idx.append(2) }
        if staysInBarWhenTucked(system: .controlCenter) { idx.append(8) }
        return idx.sorted()
    }

    func recordRecent(_ bundleID: String) {
        var list = recentBundleIDs.filter { $0 != bundleID }
        list.insert(bundleID, at: 0)
        recentBundleIDs = list
    }

    // MARK: - Clipboard

    /// Polls the general pasteboard and records new content if the change counter moved.
    func capturePasteboardIfNeeded(force: Bool = false) {
        let pb = NSPasteboard.general
        let cc = pb.changeCount
        if !force && cc == lastClipboardChangeCount { return }
        lastClipboardChangeCount = cc
        ingest(pb)
    }

    /// Called after we write to the pasteboard ourselves so we don't re-record it.
    func acknowledgePasteboardWrite() {
        lastClipboardChangeCount = NSPasteboard.general.changeCount
    }

    func ingest(_ pb: NSPasteboard) {
        let types = pb.types?.map(\.rawValue) ?? []
        // Respect privacy markers used by password managers etc.
        let blocked = types.contains {
            $0.contains("org.nspasteboard.ConcealedType") ||
            $0.contains("org.nspasteboard.TransientType") ||
            $0.contains("org.nspasteboard.AutoGeneratedType")
        }
        if blocked { return }

        // 1. File URLs
        if let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            addClip(kind: .file, text: urls.map(\.path).joined(separator: "\n"))
            return
        }

        // 2. Images (prefer PNG, fall back to TIFF)
        if types.contains("public.png") || types.contains("public.tiff") {
            var png: Data?
            if let d = pb.data(forType: .png) {
                png = d
            } else if let tiff = pb.data(forType: .tiff) {
                png = AppStore.pngData(fromTIFF: tiff)
            }
            if let png {
                addClip(kind: .image, text: "", imageData: png)
                return
            }
        }

        // 3. Text / URL
        if let str = pb.string(forType: .string) {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return }
            var kind: ClipItem.Kind = .text
            if let u = URL(string: trimmed),
               ["http", "https"].contains(u.scheme?.lowercased() ?? ""),
               trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil {
                kind = .url
            }
            let stored = str.count > 100_000 ? String(str.prefix(100_000)) : str
            addClip(kind: kind, text: stored)
        }
    }

    private static func pngData(fromTIFF tiff: Data) -> Data? {
        guard let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    @discardableResult
    func addClip(kind: ClipItem.Kind, text: String, imageData: Data? = nil) -> ClipItem? {
        // De-duplicate: same text further up the list moves back to the top.
        if kind != .image {
            var dedupText = text
            if kind == .file { dedupText = text.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let idx = clips.firstIndex(where: { $0.kind == kind && $0.text == dedupText }) {
                var existing = clips.remove(at: idx)
                existing.createdAt = Date()
                clips.insert(existing, at: 0)
                saveClips()
                notify(.clipsDidChange)
                return existing
            }
        } else if let first = clips.first, first.kind == .image, let img = imageData,
                  let fn = first.imageFile,
                  let existing = try? Data(contentsOf: imagesDir.appendingPathComponent(fn)),
                  existing == img {
            return first
        }

        var item = ClipItem(kind: kind, text: text)
        if let imageData {
            let fn = item.id + ".png"
            ensureDirs()
            do {
                try imageData.write(to: imagesDir.appendingPathComponent(fn), options: .atomic)
                item.imageFile = fn
            } catch {
                return nil
            }
        }
        clips.insert(item, at: 0)
        trimClips()
        saveClips()
        notify(.clipsDidChange)
        return item
    }

    private func trimClips() {
        let limit = maxClips
        var nonPinnedIndexes: [Int] = []
        for (i, c) in clips.enumerated() where !c.pinned { nonPinnedIndexes.append(i) }
        guard nonPinnedIndexes.count > limit else { return }
        let overflow = nonPinnedIndexes.count - limit
        // Remove the oldest non-pinned items (they are at the end of the array).
        var removed = 0
        for i in nonPinnedIndexes.reversed() where removed < overflow {
            if let fn = clips[i].imageFile {
                try? fm.removeItem(at: imagesDir.appendingPathComponent(fn))
            }
            clips.remove(at: i)
            removed += 1
        }
    }

    func filteredClips(query: String) -> [ClipItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var list = clips
        if !q.isEmpty {
            list = clips.filter { c in
                if c.kind == .image {
                    return q == "图片" || q == "图" || "image".contains(q)
                }
                return c.text.lowercased().contains(q)
            }
        }
        return list.filter { $0.pinned } + list.filter { !$0.pinned }
    }

    func toggleClipPin(id: String) {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return }
        clips[i].pinned.toggle()
        saveClips()
        notify(.clipsDidChange)
    }

    func deleteClip(id: String) {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return }
        if let fn = clips[i].imageFile {
            try? fm.removeItem(at: imagesDir.appendingPathComponent(fn))
        }
        clips.remove(at: i)
        saveClips()
        notify(.clipsDidChange)
    }

    func clearClips() {
        for c in clips where !c.pinned {
            if let fn = c.imageFile { try? fm.removeItem(at: imagesDir.appendingPathComponent(fn)) }
        }
        clips.removeAll { !$0.pinned }
        saveClips()
        notify(.clipsDidChange)
    }

    func imageData(for clip: ClipItem) -> Data? {
        guard let fn = clip.imageFile else { return nil }
        return try? Data(contentsOf: imagesDir.appendingPathComponent(fn))
    }

    /// Writes a clip to the pasteboard. Returns false if the content is gone.
    @discardableResult
    func copyClipToPasteboard(_ clip: ClipItem) -> Bool {
        let pb = NSPasteboard.general
        pb.clearContents()
        var ok = false
        switch clip.kind {
        case .text, .url:
            ok = pb.setString(clip.text, forType: .string)
        case .file:
            let urls = clip.text.split(separator: "\n").map { URL(fileURLWithPath: String($0)) as NSURL }
            ok = pb.writeObjects(urls)
        case .image:
            if let data = imageData(for: clip) {
                ok = pb.setData(data, forType: .png)
            }
        }
        acknowledgePasteboardWrite()
        return ok
    }

    private func saveClips() { write(clips, to: clipsURL) }

    // MARK: - Notes

    private func saveNotes() { write(notes, to: notesURL) }

    func createNote(title: String = "", body: String = "", color: String = "none", pinned: Bool = false) -> NoteItem {
        var n = NoteItem(title: title, body: body, color: color, pinned: pinned)
        n.createdAt = Date()
        n.updatedAt = Date()
        notes.insert(n, at: 0)
        saveNotes()
        notify(.notesDidChange)
        return n
    }

    func updateNote(_ note: NoteItem) {
        guard let i = notes.firstIndex(where: { $0.id == note.id }) else { return }
        var updated = note
        updated.updatedAt = Date()
        notes[i] = updated
        saveNotes()
        notify(.notesDidChange)
    }

    func deleteNote(id: String) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        notes.remove(at: i)
        saveNotes()
        notify(.notesDidChange)
    }

    func toggleNotePin(id: String) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[i].pinned.toggle()
        notes[i].updatedAt = Date()
        saveNotes()
        notify(.notesDidChange)
    }

    func setNoteColor(id: String, color: String) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[i].color = color
        notes[i].updatedAt = Date()
        saveNotes()
        notify(.notesDidChange)
    }

    func note(id: String) -> NoteItem? {
        notes.first { $0.id == id }
    }

    func filteredNotes(query: String) -> [NoteItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = notes.filter { n in
            q.isEmpty || n.title.lowercased().contains(q) || n.body.lowercased().contains(q)
        }
        return base.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            return a.updatedAt > b.updatedAt
        }
    }

    /// Creates a note from a clipboard item (⌘S from the clipboard window).
    func noteFromClip(_ clip: ClipItem) -> NoteItem? {
        switch clip.kind {
        case .text, .url:
            let firstLine = clip.text.split(separator: "\n").first.map(String.init) ?? ""
            let title = firstLine.count > 28 ? String(firstLine.prefix(28)) : firstLine
            return createNote(title: title.trimmingCharacters(in: .whitespaces), body: clip.text, color: "blue")
        case .file:
            let paths = clip.text.split(separator: "\n").map(String.init)
            let title = paths.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "文件"
            let body = paths.map { "- \($0)" }.joined(separator: "\n")
            return createNote(title: title, body: body, color: "amber")
        case .image:
            guard let fn = clip.imageFile else { return nil }
            // Copy image into notes assets so notes stay self-contained.
            let assets = dataDir.appendingPathComponent("note-assets", isDirectory: true)
            try? fm.createDirectory(at: assets, withIntermediateDirectories: true)
            let dst = assets.appendingPathComponent(clip.id + ".png")
            if let data = imageData(for: clip) {
                try? data.write(to: dst, options: .atomic)
            }
            let body = "![剪贴板图片](\(dst.path))"
            return createNote(title: "图片摘录", body: body, color: "blue")
        }
    }

    static func checklistProgress(in body: String) -> (done: Int, total: Int) {
        var done = 0
        var total = 0
        body.enumerateLines { line, _ in
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("- [ ]") {
                total += 1
            } else if t.hasPrefix("- [x]") || t.hasPrefix("- [X]") {
                total += 1
                done += 1
            }
        }
        return (done, total)
    }

    // MARK: - Commands

    private func saveCommands() { write(commands, to: commandsURL) }

    func sanitizedKey(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased() == "space" { return "Space" }
        return trimmed.uppercased()
    }

    func addCommand(key rawKey: String, name: String, kind: CommandKind, payload: String,
                    symbol: String = "bolt.fill") throws -> CustomCommand {
        let key = sanitizedKey(rawKey)
        if key.isEmpty { throw CommandStoreError.emptyKey }
        if key.count > 1 || key == " " { throw CommandStoreError.invalidKey }
        if BuiltinCommands.reservedKeys.contains(key) { throw CommandStoreError.reservedKey(key) }
        if commands.contains(where: { $0.key == key }) { throw CommandStoreError.duplicateKey(key) }
        let nameTrimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if nameTrimmed.isEmpty { throw CommandStoreError.emptyName }
        let payloadTrimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind != .builtin && payloadTrimmed.isEmpty { throw CommandStoreError.emptyPayload }
        let cmd = CustomCommand(key: key, name: nameTrimmed, kind: kind, payload: payloadTrimmed,
                                symbol: symbol.isEmpty ? "bolt.fill" : symbol)
        commands.append(cmd)
        saveCommands()
        notify(.commandsDidChange)
        return cmd
    }

    func removeCommand(id: String) {
        commands.removeAll { $0.id == id }
        saveCommands()
        notify(.commandsDidChange)
    }

    /// Called by the self-test only: seeds a couple of commands without validation noise.
    func restoreCommands(_ list: [CustomCommand]) {
        commands = list
        saveCommands()
        notify(.commandsDidChange)
    }

    // MARK: - File Shelf

    private func saveShelf() { write(shelfItems, to: shelfURL) }

    /// Adds dropped files/folders to the shelf. Returns the number of newly added items.
    @discardableResult
    func addShelfFiles(_ urls: [URL]) -> Int {
        var added = 0
        ensureDirs()
        for url in urls {
            let path = url.path
            if shelfItems.contains(where: { $0.kind == .file && $0.path == path }) { continue }
            guard fm.fileExists(atPath: path) else { continue }
            shelfItems.append(ShelfItem(kind: .file, path: path, name: url.lastPathComponent))
            added += 1
        }
        if added > 0 {
            saveShelf()
            notify(.shelfDidChange)
        }
        return added
    }

    @discardableResult
    func addShelfText(_ text: String) -> ShelfItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if shelfItems.contains(where: { $0.kind == .text && $0.text == trimmed }) { return nil }
        let item = ShelfItem(kind: .text, name: "文本", text: trimmed)
        shelfItems.append(item)
        saveShelf()
        notify(.shelfDidChange)
        return item
    }

    @discardableResult
    func addShelfImage(_ pngData: Data) -> ShelfItem? {
        ensureDirs()
        let id = UUID().uuidString
        let url = shelfAssetsDir.appendingPathComponent(id + ".png")
        do {
            try pngData.write(to: url, options: .atomic)
        } catch {
            return nil
        }
        let existingImages = shelfItems.filter { $0.kind == .image }.count
        let name = "图片" + (existingImages > 0 ? "-\(existingImages + 1)" : "") + ".png"
        let item = ShelfItem(kind: .image, path: url.path, name: name)
        shelfItems.append(item)
        saveShelf()
        notify(.shelfDidChange)
        return item
    }

    func removeShelfItem(id: String) {
        guard let i = shelfItems.firstIndex(where: { $0.id == id }) else { return }
        if shelfItems[i].kind == .image {
            try? fm.removeItem(atPath: shelfItems[i].path)
        }
        shelfItems.remove(at: i)
        saveShelf()
        notify(.shelfDidChange)
    }

    func clearShelf() {
        for item in shelfItems where item.kind == .image {
            try? fm.removeItem(atPath: item.path)
        }
        shelfItems.removeAll()
        saveShelf()
        notify(.shelfDidChange)
    }

    /// Packs the shelf contents into a ZIP archive (files / folders + images + text items).
    func zipShelf() throws -> URL {
        guard !shelfItems.isEmpty else { throw ShelfError.empty }
        var entries: [(name: String, data: Data)] = []
        var usedNames = Set<String>()

        func uniqueName(_ base: String) -> String {
            let ns = base as NSString
            let ext = ns.pathExtension
            let stem = ns.deletingPathExtension
            var name = base
            var i = 2
            while usedNames.contains(name.lowercased()) {
                name = ext.isEmpty ? "\(stem)-\(i)" : "\(stem)-\(i).\(ext)"
                i += 1
            }
            usedNames.insert(name.lowercased())
            return name
        }

        func appendDirectory(_ dir: URL, prefix: String) throws {
            let files = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                   options: [.skipsHiddenFiles])
            for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let rel = prefix.isEmpty ? f.lastPathComponent : prefix + "/" + f.lastPathComponent
                let isDir = (try? f.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    try appendDirectory(f, prefix: rel)
                } else if let data = try? Data(contentsOf: f) {
                    entries.append((rel, data))
                }
            }
        }

        var textIndex = 0
        for item in shelfItems {
            switch item.kind {
            case .file:
                let src = URL(fileURLWithPath: item.path)
                guard fm.fileExists(atPath: src.path) else { continue }
                let isDir = (try? src.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    let rootName = uniqueName(src.lastPathComponent)
                    try appendDirectory(src, prefix: rootName)
                } else if let data = try? Data(contentsOf: src) {
                    entries.append((uniqueName(src.lastPathComponent), data))
                }
            case .image:
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: item.path)) else { continue }
                entries.append((uniqueName(item.name.isEmpty ? "image.png" : item.name), data))
            case .text:
                textIndex += 1
                if let data = item.text.data(using: .utf8) {
                    entries.append((uniqueName("文本-\(textIndex).txt"), data))
                }
            }
        }
        guard !entries.isEmpty else { throw ShelfError.empty }

        let destDir: URL
        if sandboxMode {
            destDir = dataDir.appendingPathComponent("zips", isDirectory: true)
        } else if let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            destDir = downloads
        } else {
            destDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop", isDirectory: true)
        }
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        let out = destDir.appendingPathComponent("暂存架-\(df.string(from: Date())).zip")
        try? fm.removeItem(at: out)
        try ZipWriter.write(files: entries, to: out)
        return out
    }
}
