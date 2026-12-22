import AppKit
import Foundation

/// Detects a quick left-right "shake" of the pointer while the mouse button is held (i.e. while dragging).
/// When detected, calls `onShake` so the file shelf can appear under the pointer.
final class ShakeMonitor {
    static let shared = ShakeMonitor()
    var onShake: (() -> Void)?

    private var monitor: Any?
    private var samples: [(t: TimeInterval, x: CGFloat)] = []
    private var cooldownUntil: TimeInterval = 0

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            self?.handle(event)
        }
    }

    func stop() {
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            samples.removeAll()
        case .leftMouseUp:
            samples.removeAll()
        case .leftMouseDragged:
            let now = ProcessInfo.processInfo.systemUptime
            let x = NSEvent.mouseLocation.x
            samples.append((now, x))
            samples.removeAll { now - $0.t > 0.9 }
            guard now >= cooldownUntil, samples.count >= 6 else { return }

            var direction = 0
            var reversals = 0
            var lastX: CGFloat?
            for s in samples {
                guard let lx = lastX else { lastX = s.x; continue }
                let dx = s.x - lx
                if abs(dx) < 1.5 { continue }
                let d = dx > 0 ? 1 : -1
                if direction == 0 {
                    direction = d
                } else if d != direction {
                    reversals += 1
                    direction = d
                }
                lastX = s.x
            }
            if reversals >= 3 {
                cooldownUntil = now + 1.6
                samples.removeAll()
                DispatchQueue.main.async { [weak self] in
                    self?.onShake?()
                }
            }
        default:
            break
        }
    }
}