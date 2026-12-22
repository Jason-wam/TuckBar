import AppKit

let cliArgs = CommandLine.arguments

if cliArgs.contains("--version") {
    print("TuckBar \(AppStore.version)")
    exit(0)
}

if cliArgs.contains("--selftest") {
    // MenuBarAgent only accepts visibility restrictions from a GUI app session.
    _ = NSApplication.shared
    exit(SelfTest.run() ? 0 : 1)
}

if cliArgs.contains("--diag") {
    _ = NSApplication.shared
    let store = AppStore.shared
    store.load()
    AppScanner.shared.refreshDiskIfNeeded()
    AppScanner.shared.refreshRunning()
    print("trusted:", AXPermission.isTrusted)
    print("tuckEnabled:", store.tuckEnabled)
    print("favorites:", store.favoriteBundleIDs)
    for f in store.favoriteBundleIDs {
        let e = AppScanner.shared.entry(forBundleID: f)
        print("   fav", f, "->", e?.name ?? "nil", "| icon:", e.map { String(describing: AppScanner.shared.icon(for: $0).size) } ?? "nil")
    }
    print("tucked:", store.tuckedBundleIDs, "kept:", store.keptBundleIDs)
    print("keepList:", store.tuckKeepList())
    let running = AppScanner.shared.runningEntries(menuBarOnly: true)
    print("runningEntries(menuBarOnly:true):", running.count)
    for e in running { print("   run", e.bundleID, e.name, "hasStatus:", e.hasStatusItem, "pid:", e.pid ?? -1) }
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    AppDelegate.shared = delegate
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}