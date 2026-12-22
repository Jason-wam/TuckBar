import AppKit
import Foundation

/// Polls the pasteboard change counter on the main run loop.
final class ClipboardMonitor {
    static let shared = ClipboardMonitor()
    private var timer: Timer?

    func start() {
        // Record whatever is on the clipboard when TuckBar launches.
        AppStore.shared.capturePasteboardIfNeeded(force: true)
        timer?.invalidate()
        let t = Timer(timeInterval: 0.4, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    @objc private func tick() {
        AppStore.shared.capturePasteboardIfNeeded()
    }
}