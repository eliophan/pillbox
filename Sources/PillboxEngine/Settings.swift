import Foundation

/// Persisted preferences and the one-time login registration policy.
public struct Settings {
    private let defaults: UserDefaults
    private let register: () throws -> Void
    private let unregister: () throws -> Void
    private let canRegister: () -> Bool

    public init(defaults: UserDefaults = .standard, register: @escaping () throws -> Void, unregister: @escaping () throws -> Void, canRegister: @escaping () -> Bool = { Settings.isRealInstall(environment: ProcessInfo.processInfo.environment, bundleURL: Bundle.main.bundleURL, bundleIdentifier: Bundle.main.bundleIdentifier) }) {
        self.defaults = defaults
        self.register = register
        self.unregister = unregister
        self.canRegister = canRegister
    }

    public static func isRealInstall(environment: [String: String], bundleURL: URL, bundleIdentifier: String? = nil) -> Bool {
        environment["PILLBOX_DATA_ROOT"] == nil && bundleURL.pathExtension == "app" &&
        FileManager.default.fileExists(atPath: bundleURL.appendingPathComponent("Contents/Info.plist").path) &&
        bundleIdentifier == "com.eliophan.pillbox"
    }

    public var suppressExpansion: Bool {
        get { defaults.bool(forKey: "suppressExpansion") }
        nonmutating set { defaults.set(newValue, forKey: "suppressExpansion") }
    }

    public func registerOnFirstRun() throws {
        guard canRegister(), !defaults.bool(forKey: "loginRegistrationAttempted") else { return }
        try register()
        defaults.set(true, forKey: "loginRegistrationAttempted")
    }

    public func setLaunchAtLogin(_ enabled: Bool) throws {
        if enabled { if canRegister() { try register() } } else { try unregister() }
    }
}

/// The engine's suppression input. Focus has no public API, so the user's "Don't auto-expand"
/// setting stands in for it, next to the explicit override and the full screen check.
public enum ExpansionSuppression {
    public static func isSuppressed(settings: Settings, environmentFlag: Bool, menuBarVisible: Bool) -> Bool {
        settings.suppressExpansion || environmentFlag || !menuBarVisible
    }
}
