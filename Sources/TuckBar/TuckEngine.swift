import AppKit
import ObjectiveC

/// Hides third-party menu bar items on macOS 27+.
///
/// macOS 27 dropped the old "inflate a spacer status item" trick: an over-wide item is
/// now ejected from the layout instead of pushing its neighbours off screen. What still
/// works is the system's own menu bar visibility restriction (`MenuBarClientCore`, the
/// menu-bar half of assessment mode): activate an allow list of bundle IDs and the
/// system conceals every other app's status item until the restriction is invalidated.
///
/// The API is private and may vanish in a later macOS, so every step fails soft: if the
/// classes cannot be resolved `isAvailable` is false and the caller keeps the legacy path.
final class TuckEngine {
    static let shared = TuckEngine()

    // MARK: Private API signatures (derived by runtime introspection)

    private typealias AllocFn = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>
    private typealias InitConfigFn = @convention(c) (AnyObject, Selector, NSArray, NSArray) -> Unmanaged<AnyObject>?
    private typealias ActivateFn = @convention(c) (AnyObject, Selector, AnyObject, @convention(block) (NSError?) -> Void) -> Void
    private typealias InvalidateFn = @convention(c) (AnyObject, Selector) -> Void

    private static let frameworkPath = "/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore"

    /// Apple's own menu bar owners: always allowed so the clock and Control Center stay drawn.
    private static let systemBundleIDs = [
        "com.apple.MenuBarAgent",     // the clock (and Notification Centre with it)
        "com.apple.controlcenter",
        "com.apple.systemuiserver"
    ]

    // MARK: State

    private lazy var frameworkLoaded: Bool = dlopen(TuckEngine.frameworkPath, RTLD_LAZY) != nil

    private lazy var configurationClass: AnyClass? = {
        guard frameworkLoaded else { return nil }
        return NSClassFromString("MBAssessmentModeConfiguration") as? AnyClass
    }()

    private lazy var assertionClass: AnyClass? = {
        guard frameworkLoaded else { return nil }
        return NSClassFromString("MBAssessmentModeAssertion") as? AnyClass
    }()

    private lazy var msgSend: UnsafeMutableRawPointer? = {
        guard let h = dlopen("/usr/lib/libobjc.A.dylib", RTLD_NOW) else { return nil }
        return dlsym(h, "objc_msgSend")
    }()

    private var assertion: AnyObject?
    private var config: AnyObject?

    private init() {}

    /// True while a restriction is being held (the old one is replaced atomically).
    var hasActiveRestriction: Bool { assertion != nil }

    /// Whether native hiding is usable on this Mac (macOS 27+ and the private classes resolve).
    var isAvailable: Bool {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 else { return false }
        return configurationClass != nil && assertionClass != nil && msgSend != nil
    }

    // MARK: Public API

    /// Applies or releases the restriction.
    /// - Parameters:
    ///   - enabled: true to tuck (hide everything not allowed), false to show everything again.
    ///   - keep: bundle IDs whose menu bar items stay visible (e.g. the user's favourites).
    ///   - systemItems: allowed system widget indexes (2 = 时钟, 8 = 控制中心; see AppStore).
    func apply(enabled: Bool, keeping keep: [String], systemItems: [Int] = Array(0...8)) {
        guard isAvailable else { return }
        if enabled {
            activate(keeping: keep, systemItems: systemItems)
        } else {
            deactivate()
        }
    }

    /// Drops the restriction without touching anything else (used on quit).
    func deactivate() {
        guard isAvailable else { return }
        if let old = assertion, let send = msgSend {
            unsafeBitCast(send, to: InvalidateFn.self)(old, NSSelectorFromString("invalidate"))
        }
        assertion = nil
        config = nil
    }

    // MARK: Activate / invalidate

    private func activate(keeping keep: [String], systemItems: [Int]) {
        guard let msgSend, let cfgClass = configurationClass, let assertionClass = assertionClass else { return }

        var bundles = Set(keep)
        bundles.formUnion(TuckEngine.systemBundleIDs)
        // Our own icon must stay visible, otherwise there is no way back.
        if let own = Bundle.main.bundleIdentifier, !own.isEmpty { bundles.insert(own) }

        let systems: [NSNumber] = systemItems.map { NSNumber(value: $0) }

        let allocFn = unsafeBitCast(msgSend, to: AllocFn.self)
        let alloced = allocFn(cfgClass as AnyObject, NSSelectorFromString("alloc")).takeRetainedValue()
        let initFn = unsafeBitCast(msgSend, to: InitConfigFn.self)
        // `init` consumes the ownership returned by `alloc` and hands back the same +1,
        // so the result is taken unretained: `alloced` keeps that reference alive.
        guard let initResult = initFn(alloced,
                                      NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:"),
                                      systems as NSArray,
                                      Array(bundles) as NSArray) else { return }
        let cfg: AnyObject = initResult.takeUnretainedValue()

        // alloc is consumed by init, so let Swift's own `init()` do both in one step.
        let newAssertion: AnyObject = (assertionClass as! NSObject.Type).init()

        let activate = unsafeBitCast(msgSend, to: ActivateFn.self)
        let previous = assertion
        // Hold the new assertion before releasing the old one, so nothing flickers back.
        assertion = newAssertion
        config = cfg
        activate(newAssertion, NSSelectorFromString("activateWithConfiguration:completionHandler:"), cfg) { error in
            if let error {
                NSLog("TuckBar: 顶栏收纳 activation failed: %@", error.localizedDescription)
            }
        }
        if let previous {
            unsafeBitCast(msgSend, to: InvalidateFn.self)(previous, NSSelectorFromString("invalidate"))
        }
    }
}