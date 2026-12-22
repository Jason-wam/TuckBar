import AppKit
import Carbon.HIToolbox

extension Notification.Name {
    static let leaderHotKeyDidChange = Notification.Name("TuckBar.leaderHotKeyDidChange")
}

/// Registers the global leader hotkey (⌥⌘ Space by default) using Carbon.
/// The combination is configurable in Settings because ⌥ Space is commonly taken
/// by other apps (desktop assistants / launchers).
final class HotKeyManager {
    static let shared = HotKeyManager()

    struct Shortcut {
        let id: String
        let keyCode: Int
        let modifiers: Int
        let label: String
    }

    static let shortcuts: [Shortcut] = [
        Shortcut(id: "optCmdSpace", keyCode: kVK_Space, modifiers: optionKey | cmdKey, label: "⌥⌘ Space"),
        Shortcut(id: "optShiftSpace", keyCode: kVK_Space, modifiers: optionKey | shiftKey, label: "⌥⇧ Space"),
        Shortcut(id: "cmdShiftSpace", keyCode: kVK_Space, modifiers: cmdKey | shiftKey, label: "⇧⌘ Space"),
        Shortcut(id: "optSpace", keyCode: kVK_Space, modifiers: optionKey, label: "⌥ Space")
    ]

    static var currentShortcut: Shortcut {
        let id = UserDefaults.standard.string(forKey: "leaderShortcut") ?? "optCmdSpace"
        return shortcuts.first { $0.id == id } ?? shortcuts[0]
    }

    /// Human readable label of the leader shortcut.
    static var leaderLabel: String { currentShortcut.label }

    var onLeader: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private(set) var registrationFailed = false

    func registerLeaderHotKey() {
        unregister()

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { (_, event, _) -> OSStatus in
            guard let event else { return noErr }
            var hkID = EventHotKeyID()
            let err = GetEventParameter(event,
                                        EventParamName(kEventParamDirectObject),
                                        EventParamType(typeEventHotKeyID),
                                        nil,
                                        MemoryLayout<EventHotKeyID>.size,
                                        nil,
                                        &hkID)
            if err == noErr && hkID.id == 1 {
                DispatchQueue.main.async {
                    HotKeyManager.shared.onLeader?()
                }
            }
            return noErr
        }, 1, &eventType, nil, &handlerRef)

        let hotKeyID = EventHotKeyID(signature: OSType(0x4C425231), id: 1) // 'LBR1'
        let sc = Self.currentShortcut
        let status = RegisterEventHotKey(UInt32(sc.keyCode), UInt32(sc.modifiers), hotKeyID,
                                         GetApplicationEventTarget(), 0, &hotKeyRef)
        registrationFailed = status != noErr
        if status != noErr {
            NSLog("TuckBar: failed to register leader hotkey \(sc.label) (status \(status))")
        }
        NotificationCenter.default.post(name: .leaderHotKeyDidChange, object: nil)
    }

    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let h = handlerRef {
            RemoveEventHandler(h)
            handlerRef = nil
        }
    }

    /// Switches to another preset; reverts to the previous one when the new combo is taken.
    @discardableResult
    func setShortcut(id: String) -> Bool {
        guard Self.shortcuts.contains(where: { $0.id == id }) else { return false }
        let old = UserDefaults.standard.string(forKey: "leaderShortcut")
        UserDefaults.standard.set(id, forKey: "leaderShortcut")
        registerLeaderHotKey()
        if registrationFailed {
            if let old {
                UserDefaults.standard.set(old, forKey: "leaderShortcut")
            } else {
                UserDefaults.standard.removeObject(forKey: "leaderShortcut")
            }
            registerLeaderHotKey()
            return false
        }
        return true
    }
}

/// Accessibility permission helpers.
enum AXPermission {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    @discardableResult
    static func prompt() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Does the given process expose a menu bar extras element with at least one item?
    static func hasExtrasMenuBar(pid: pid_t) -> Bool {
        guard isTrusted, pid > 0 else { return false }
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax, 0.25)
        var extras: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(ax, "AXExtrasMenuBar" as CFString, &extras)
        guard err == .success, let barValue = extras else { return false }
        let bar = barValue as! AXUIElement
        var children: CFTypeRef?
        let e2 = AXUIElementCopyAttributeValue(bar, kAXChildrenAttribute as CFString, &children)
        guard e2 == .success, let arr = children as? [AXUIElement] else { return false }
        return !arr.isEmpty
    }

    /// Press the first status item of an app to open its original menu.
    @discardableResult
    static func pressStatusItem(pid: pid_t) -> Bool {
        guard isTrusted, pid > 0 else { return false }
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax, 0.25)
        var extras: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, "AXExtrasMenuBar" as CFString, &extras) == .success,
              let barValue = extras else { return false }
        let bar = barValue as! AXUIElement
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar, kAXChildrenAttribute as CFString, &children) == .success,
              let arr = children as? [AXUIElement], let first = arr.first else { return false }
        let err = AXUIElementPerformAction(first, kAXPressAction as CFString)
        return err == .success
    }
}