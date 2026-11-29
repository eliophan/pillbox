import AppKit
import PillboxEngine

/// Whether auto-expansion must stay off. A full screen app in front hides the menu bar, which is
/// how it is detected here. Focus / Do Not Disturb is not readable without private API, so it is
/// reported by `PILLBOX_SUPPRESS_EXPANSION=1` only. The engine reads the cached value from its
/// own queue; the main thread refreshes it before each engine pass.
enum ExpansionGate {
    private static let cache = Cache()

    static func isSuppressed() -> Bool { cache.value }

    @MainActor static func update() {
        cache.value = ExpansionSuppression.isSuppressed(
            settings: Settings(register: {}, unregister: {}),
            environmentFlag: ProcessInfo.processInfo.environment["PILLBOX_SUPPRESS_EXPANSION"] == "1",
            menuBarVisible: NSMenu.menuBarVisible()
        )
    }

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var stored = false
        var value: Bool {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }
}
