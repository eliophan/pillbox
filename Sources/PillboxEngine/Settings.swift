import Foundation

/// Persisted preferences and the one-time login registration policy.
public struct Settings {
    private let defaults: UserDefaults
    private let register: () throws -> Void
    private let unregister: () throws -> Void

    public init(defaults: UserDefaults = .standard, register: @escaping () throws -> Void, unregister: @escaping () throws -> Void) {
        self.defaults = defaults
        self.register = register
        self.unregister = unregister
    }

    public var suppressExpansion: Bool {
        get { defaults.bool(forKey: "suppressExpansion") }
        nonmutating set { defaults.set(newValue, forKey: "suppressExpansion") }
    }

    public func registerOnFirstRun() throws {
        guard !defaults.bool(forKey: "loginRegistrationAttempted") else { return }
        // Record the attempt before calling the system, so failures do not cause repeated prompts.
        defaults.set(true, forKey: "loginRegistrationAttempted")
        try register()
    }

    public func setLaunchAtLogin(_ enabled: Bool) throws {
        if enabled { try register() } else { try unregister() }
    }
}

/// The engine's suppression input. Focus has no public API, so the user's "Don't auto-expand"
/// setting stands in for it, next to the explicit override and the full screen check.
public enum ExpansionSuppression {
    public static func isSuppressed(settings: Settings, environmentFlag: Bool, menuBarVisible: Bool) -> Bool {
        settings.suppressExpansion || environmentFlag || !menuBarVisible
    }
}
