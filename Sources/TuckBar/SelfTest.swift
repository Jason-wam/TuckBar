import AppKit
import Foundation

/// Headless smoke tests: `TuckBar --selftest`.
enum SelfTest {
    static func run() -> Bool {
        let fm = FileManager.default
        let tmp = NSTemporaryDirectory() + "tuckbar-selftest-" + UUID().uuidString
        setenv("TUCKBAR_DATA_DIR", tmp, 1)

        var failures: [String] = []
        func check(_ condition: Bool, _ name: String) {
            print((condition ? "PASS  " : "FAIL  ") + name)
            if !condition { failures.append(name) }
        }

        let store = AppStore.shared
        check(!fm.fileExists(atPath: tmp) || fm.fileExists(atPath: store.dataDir.path), "sandbox data dir ready")

        // --- Clipboard records ---
        let c1 = store.addClip(kind: .text, text: "Hello TuckBar")
        _ = store.addClip(kind: .url, text: "https://example.com/tuckbar")
        _ = store.addClip(kind: .text, text: "Hello TuckBar") // duplicate -> move to top
        check(store.clips.count == 2, "clip dedupe keeps 2 items")
        check(store.clips.first?.text == "Hello TuckBar", "dedupe moves existing clip to top")
        check(store.filteredClips(query: "tuckbar").count == 2, "clip search matches text + url")
        check(c1 != nil, "addClip returns item")

        // Pin + ordering
        store.toggleClipPin(id: c1!.id)
        check(store.clips.first(where: { $0.id == c1!.id })?.pinned == true, "clip pin toggles")
        check(store.filteredClips(query: "").first?.id == c1!.id, "pinned clip sorts first")

        // Image clip
        let imgData = makeTestPNG()
        let c3 = store.addClip(kind: .image, text: "", imageData: imgData)
        check(c3 != nil && store.imageData(for: c3!) == imgData, "image clip persisted to disk")

        // Retention limit (pinned items are protected)
        store.maxClips = 10
        for i in 0..<25 { _ = store.addClip(kind: .text, text: "bulk-\(i)") }
        let nonPinned = store.clips.filter { !$0.pinned }.count
        check(nonPinned == 10, "retention limit trims non-pinned clips (got \(nonPinned))")
        check(store.clips.contains(where: { $0.id == c1!.id && $0.pinned }), "pinned clip survives trimming")

        // Pasteboard ingestion using a private pasteboard
        let pb = NSPasteboard(name: NSPasteboard.Name("TuckBarSelfTestPasteboard"))
        pb.clearContents()
        pb.setString("私有剪贴板文本", forType: .string)
        store.ingest(pb)
        check(store.clips.first?.text == "私有剪贴板文本", "pasteboard ingest records text")

        // Concealed content is ignored
        pb.clearContents()
        pb.setString("secret", forType: .string)
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        store.ingest(pb)
        check(store.clips.first?.text != "secret", "concealed pasteboard content ignored")

        // --- Notes ---
        let note = store.createNote(title: "测试笔记", body: "# 标题\n- [x] 完成\n- [ ] 未完成", color: "blue")
        check(store.notes.count == 1, "note created")
        let progress = AppStore.checklistProgress(in: note.body)
        check(progress.done == 1 && progress.total == 2, "checklist progress counts (1/2)")
        var edited = note
        edited.body += "\n补充内容"
        store.updateNote(edited)
        check(store.note(id: note.id)?.body.hasSuffix("补充内容") == true, "note update persists")
        check(store.filteredNotes(query: "测试").count == 1, "note search")
        store.toggleNotePin(id: note.id)
        check(store.note(id: note.id)?.pinned == true, "note pin")
        let sampleClip = store.addClip(kind: .text, text: "摘录一段文字\n第二行")!
        let fromClip = store.noteFromClip(sampleClip)
        check(fromClip != nil && fromClip!.body.contains("摘录一段文字") && fromClip!.title == "摘录一段文字",
              "clipboard -> note")
        store.deleteNote(id: fromClip!.id)
        check(store.notes.count == 1, "note delete")

        // --- Custom commands ---
        do {
            let cmd = try store.addCommand(key: "g", name: "GitHub", kind: .url, payload: "https://github.com")
            check(cmd.key == "G", "command key normalized to uppercase")
            check(store.commands.count == 1, "command added")
            do {
                _ = try store.addCommand(key: "V", name: "冲突", kind: .url, payload: "https://x.com")
                check(false, "builtin key rejected")
            } catch { check(true, "builtin key rejected") }
            do {
                _ = try store.addCommand(key: "G", name: "重复", kind: .url, payload: "https://x.com")
                check(false, "duplicate key rejected")
            } catch { check(true, "duplicate key rejected") }
            store.removeCommand(id: cmd.id)
            check(store.commands.isEmpty, "command removed")
        } catch {
            check(false, "command add threw: \(error)")
        }

        // --- Pinyin ---
        let py = AppScanner.pinyin(of: "微信")
        check(py.initials == "wx" && py.full == "weixin", "pinyin initials for 微信 = \(py.initials), \(py.full)")
        let safari = AppScanner.pinyin(of: "Safari")
        check(safari.full == "safari", "latin app name pinyin passthrough")

        // --- App scanning ---
        AppScanner.shared.refreshDisk()
        check(AppScanner.shared.diskApps.count > 0, "disk apps scanned (\(AppScanner.shared.diskApps.count))")
        check(AppScanner.shared.search("safari").contains(where: { $0.name.localizedCaseInsensitiveContains("safari") })
              || AppScanner.shared.mergedEntries().count > 0, "app search returns entries")

        // --- File Shelf ---
        let shelfSrc = URL(fileURLWithPath: tmp).appendingPathComponent("shelf-src", isDirectory: true)
        try? fm.createDirectory(at: shelfSrc, withIntermediateDirectories: true)
        let fileA = shelfSrc.appendingPathComponent("alpha.txt")
        let fileB = shelfSrc.appendingPathComponent("beta.md")
        try? "alpha".write(to: fileA, atomically: true, encoding: .utf8)
        try? "# beta".write(to: fileB, atomically: true, encoding: .utf8)
        let addedFiles = store.addShelfFiles([fileA, fileB])
        check(addedFiles == 2 && store.shelfItems.count == 2, "shelf collects files")
        let addedAgain = store.addShelfFiles([fileA])
        check(addedAgain == 0 && store.shelfItems.count == 2, "shelf dedupes files")
        let shelfText = store.addShelfText("网页上摘下来的一段文字\n第二行")
        check(shelfText != nil && store.shelfItems.contains(where: { $0.kind == .text }),
              "shelf collects text")
        let shelfImage = store.addShelfImage(imgData)
        check(shelfImage != nil && fm.fileExists(atPath: shelfImage!.path), "shelf collects image")
        check(store.shelfItems.count == 4, "shelf item count")
        if let zip = try? store.zipShelf() {
            check(fm.fileExists(atPath: zip.path) && zip.pathExtension == "zip", "shelf zip created")
            let names = SelfTest.zipEntries(zip)
            check(names.contains("alpha.txt") && names.contains("beta.md"), "shelf zip contains files at root")
            check(names.contains(where: { $0.hasSuffix(".txt") && $0 != "alpha.txt" }), "shelf zip contains text item")
            check(names.contains(where: { $0.hasSuffix(".png") }), "shelf zip contains image item")
        } else {
            check(false, "shelf zip created")
        }
        if let first = store.shelfItems.first {
            store.removeShelfItem(id: first.id)
            check(store.shelfItems.count == 3, "shelf remove item")
        }
        store.clearShelf()
        check(store.shelfItems.isEmpty, "shelf clear")
        check(fm.fileExists(atPath: store.dataDir.appendingPathComponent("shelf.json").path), "shelf.json written")

        // --- Window background dragging (hit testing) ---
        do {
            let pnl = WindowFactory.panel(size: NSSize(width: 300, height: 200))
            let root = RoundedRootView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
            pnl.contentView = root
            let label = lbLabel("说明文字", size: 12)
            label.frame = NSRect(x: 10, y: 10, width: 120, height: 20)
            root.addSubview(label)
            let btn = LBButton("按钮", style: .secondary, width: 80, height: 28, target: nil, action: nil)
            btn.frame = NSRect(x: 10, y: 100, width: 80, height: 28)
            root.addSubview(btn)
            let plain = FlippedView(frame: NSRect(x: 150, y: 10, width: 100, height: 40))
            root.addSubview(plain)
            root.layoutSubtreeIfNeeded()
            pnl.layoutIfNeeded()

            // hitTest takes a point in the superview's (window's) bottom-left coordinates.
            // The root view is flipped, so y_test = 200 - y_root.
            let overLabel = pnl.contentView?.hitTest(NSPoint(x: 30, y: 200 - 16))
            check(overLabel === root, "background label hit routes to root (window drag)")
            let overEmpty = pnl.contentView?.hitTest(NSPoint(x: 250, y: 200 - 180))
            check(overEmpty === root, "empty background hit routes to root (window drag)")
            let overButton = pnl.contentView?.hitTest(NSPoint(x: 40, y: 200 - 112))
            check(overButton === btn, "button hit stays clickable")
            let overPlain = pnl.contentView?.hitTest(NSPoint(x: 180, y: 200 - 30))
            check(overPlain === root, "plain container passes drag to root")
            check(pnl.isMovableByWindowBackground, "panels are movable by background")
            check(!WindowFactory.panel(size: NSSize(width: 400, height: 300), movable: false).isMovableByWindowBackground,
                  "anchored menu bar panel stays fixed")
        }

        // --- Right-click context menu on the icon grid ---
        do {
            let grid = AppGridView()
            grid.configure(cellWidth: 72, cellHeight: 88, iconSize: 44, nameFontSize: 10.5, maxColumns: 5)
            grid.frame = NSRect(x: 0, y: 0, width: 360, height: 88)
            let entry = AppEntry(bundleID: "com.example.demo", name: "演示", url: URL(fileURLWithPath: "/Applications/Demo.app"),
                                 isRunning: false, pid: nil, hasStatusItem: true)
            grid.setEntries([entry])
            var provided: String?
            grid.menuProvider = { e in
                provided = e.bundleID
                let m = NSMenu()
                m.addItem(NSMenuItem(title: "置顶到「常用」", action: nil, keyEquivalent: ""))
                return m
            }
            let inside = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 60, y: 40),
                                            modifierFlags: [], timestamp: 0, windowNumber: 0,
                                            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            let menu = grid.menu(for: inside)
            check(menu != nil && menu!.items.first?.title == "置顶到「常用」", "right-click on icon builds context menu")
            check(provided == "com.example.demo", "context menu belongs to the clicked entry")
            let outside = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: -50, y: -50),
                                             modifierFlags: [], timestamp: 0, windowNumber: 0,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            check(grid.menu(for: outside) == nil, "right-click on empty area has no context menu")
        }

        // --- 顶栏收纳 per-app rules ---
        do {
            check(!store.staysInBarWhenTucked("com.example.notfav"), "tuck rule: non-favorite hidden by default")
            store.toggleFavorite("com.example.fav")
            check(store.staysInBarWhenTucked("com.example.fav"), "tuck rule: favorite stays in bar")

            // 常用 app can be explicitly tucked
            store.toggleStaysInBarWhenTucked("com.example.fav")
            check(!store.staysInBarWhenTucked("com.example.fav"), "tuck rule: favorite can be tucked explicitly")
            check(!store.tuckKeepList().contains("com.example.fav"), "tuck keep list drops explicitly tucked favorite")

            // non-favorite can be explicitly kept
            store.toggleStaysInBarWhenTucked("com.example.notfav")
            check(store.staysInBarWhenTucked("com.example.notfav"), "tuck rule: non-favorite can stay explicitly")
            check(store.tuckKeepList().contains("com.example.notfav"), "tuck keep list includes explicitly kept app")
            check(store.tuckKeepList().contains("com.example.fav") == false, "tuck keep list excludes tucked favorite")

            // toggling back restores defaults
            store.toggleStaysInBarWhenTucked("com.example.fav")
            check(store.staysInBarWhenTucked("com.example.fav"), "tuck rule: un-tucking favorite restores visibility")
            store.toggleStaysInBarWhenTucked("com.example.notfav")
            check(!store.staysInBarWhenTucked("com.example.notfav"), "tuck rule: un-keeping non-favorite hides it again")
            check(store.tuckKeepList() == ["com.example.fav"], "tuck keep list = favorites minus tucked plus kept")

            // Panel grouping follows the tuck rules, so right-click actions move icons between 常用 / 收纳.
            check(store.stayingDisplayIDs() == ["com.example.fav"], "panel 常用 = staying apps")
            store.toggleStaysInBarWhenTucked("com.example.fav")      // 收纳到顶栏
            check(!store.stayingDisplayIDs().contains("com.example.fav"), "tucked favourite leaves panel 常用")
            store.toggleStaysInBarWhenTucked("com.example.notfav")   // 放回顶栏
            check(store.stayingDisplayIDs().contains("com.example.notfav"), "kept app enters panel 常用")
            store.toggleStaysInBarWhenTucked("com.example.fav")      // 放回顶栏
            check(store.stayingDisplayIDs().contains("com.example.fav"), "un-tucked favourite returns to panel 常用")
        }

        // --- 顶栏收纳: system widgets rules (clock / control center / now playing / protection) ---
        do {
            let clock = SystemBarKind.clock, cc = SystemBarKind.controlCenter
            let np = SystemBarKind.nowPlaying, prot = SystemBarKind.protection
            check(clock.allowedIndex == 2 && cc.allowedIndex == 8,
                  "system widget index mapping (clock=2, controlCenter=8)")
            check(!np.controllable && !prot.controllable, "now playing / protection are not controllable")
            check(store.staysInBarWhenTucked(system: clock) && store.staysInBarWhenTucked(system: cc),
                  "clock and control center stay by default")
            check(!store.staysInBarWhenTucked(system: np) && !store.staysInBarWhenTucked(system: prot),
                  "now playing / protection always hidden while tucked")
            let defaultIdx = store.tuckKeepSystemIndexes()
            check(defaultIdx.contains(2) && defaultIdx.contains(8),
                  "default allowedSystemItems keeps clock & control center")
            store.toggleStaysInBarWhenTucked(system: clock)
            check(!store.staysInBarWhenTucked(system: clock) && !store.tuckKeepSystemIndexes().contains(2),
                  "tucking clock removes allowed index 2")
            store.toggleStaysInBarWhenTucked(system: clock)
            check(store.staysInBarWhenTucked(system: clock) && store.tuckKeepSystemIndexes().contains(2),
                  "keeping clock restores allowed index 2")
            store.toggleStaysInBarWhenTucked(system: cc)
            check(!store.tuckKeepSystemIndexes().contains(8), "tucking control center removes allowed index 8")
            store.toggleStaysInBarWhenTucked(system: cc)
            store.setStaysInBarWhenTucked(system: np, stays: true)
            check(!store.staysInBarWhenTucked(system: np), "uncontrollable system widget cannot be kept")

            // Unified entry helpers used by the panel & the 「选择收纳…」 window
            let sysEntry = AppEntry(bundleID: prot.syntheticBundleID, name: prot.displayName,
                                    url: URL(fileURLWithPath: "/System/Library/CoreServices"),
                                    isRunning: true, pid: nil, hasStatusItem: true,
                                    systemKind: prot, customIcon: nil, controllable: false)
            check(sysEntry.isSystemItem && !store.staysInBarWhenTucked(sysEntry),
                  "system entry rule: protection always tucked")
            let clockEntry = AppEntry(bundleID: clock.syntheticBundleID, name: clock.displayName,
                                      url: URL(fileURLWithPath: "/System/Library/CoreServices"),
                                      isRunning: true, pid: nil, hasStatusItem: true,
                                      systemKind: clock, customIcon: nil, controllable: true)
            store.toggleStaysInBarWhenTucked(clockEntry)
            check(!store.staysInBarWhenTucked(clockEntry), "entry helper tucks clock")
            store.toggleStaysInBarWhenTucked(clockEntry)
            check(store.staysInBarWhenTucked(clockEntry), "entry helper keeps clock")
            let appEntry = AppEntry(bundleID: "com.example.rule", name: "规则测试",
                                    url: URL(fileURLWithPath: "/Applications/Demo.app"),
                                    isRunning: true, pid: nil, hasStatusItem: true)
            store.setStaysInBarWhenTucked(appEntry, stays: true)
            check(store.staysInBarWhenTucked(appEntry), "entry helper keeps a non-favorite app")
            store.setStaysInBarWhenTucked(appEntry, stays: false)
            check(!store.staysInBarWhenTucked(appEntry), "entry helper tucks the app again")
        }

        // --- Tuck engine (macOS 27 native hiding) ---
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 {
            check(TuckEngine.shared.isAvailable, "macOS 27 native tuck engine resolves")
            if TuckEngine.shared.isAvailable {
                TuckEngine.shared.apply(enabled: true, keeping: [])
                check(TuckEngine.shared.hasActiveRestriction, "tuck restriction active after apply")
                TuckEngine.shared.apply(enabled: true, keeping: ["com.apple.Terminal"])
                check(TuckEngine.shared.hasActiveRestriction, "tuck restriction survives re-apply (favorites change)")
                TuckEngine.shared.apply(enabled: false, keeping: [])
                check(!TuckEngine.shared.hasActiveRestriction, "tuck restriction released after disable")
            }
        }

        // --- Persistence files ---
        check(fm.fileExists(atPath: store.dataDir.appendingPathComponent("clips.json").path), "clips.json written")
        check(fm.fileExists(atPath: store.dataDir.appendingPathComponent("notes.json").path), "notes.json written")

        try? fm.removeItem(atPath: tmp)

        if failures.isEmpty {
            print("SELFTEST OK")
            return true
        } else {
            print("SELFTEST FAILED: \(failures.count) check(s) -> \(failures)")
            return false
        }
    }

    private static func zipEntries(_ url: URL) -> [String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-Z1", url.path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return [] }
        p.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    private static func makeTestPNG() -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 8, height: 8).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }
}