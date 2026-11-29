import Foundation
import Testing
@testable import PillboxEngine

@Test func settingsPersistAndRegistrationRunsOnce() throws {
    let suite = "pillbox.settings.tests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var registrations = 0
    var unregistrations = 0
    let settings = Settings(defaults: defaults, register: { registrations += 1 }, unregister: { unregistrations += 1 }, canRegister: { true })
    settings.suppressExpansion = true
    #expect(Settings(defaults: defaults, register: {}, unregister: {}).suppressExpansion)
    try settings.registerOnFirstRun()
    try settings.registerOnFirstRun()
    #expect(registrations == 1)
    try settings.setLaunchAtLogin(false)
    #expect(unregistrations == 1)
}

@Test func failedFirstRegistrationIsRetried() throws {
    enum Failure: Error { case registration }
    let suite = "pillbox.settings.tests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var attempts = 0
    let settings = Settings(defaults: defaults, register: { attempts += 1; if attempts == 1 { throw Failure.registration } }, unregister: {}, canRegister: { true })
    #expect(throws: Failure.self) { try settings.registerOnFirstRun() }
    try settings.registerOnFirstRun()
    #expect(attempts == 2)
}

@Test func registrationRequiresRealInstall() throws {
    let suite = "pillbox.settings.tests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var registrations = 0
    var allowed = false
    let settings = Settings(defaults: defaults, register: { registrations += 1 }, unregister: {}, canRegister: { allowed })
    try settings.registerOnFirstRun()
    try settings.setLaunchAtLogin(true)
    #expect(registrations == 0)
    allowed = true
    try settings.registerOnFirstRun()
    #expect(registrations == 1)
    #expect(!Settings.isRealInstall(environment: ["PILLBOX_DATA_ROOT": "/tmp"], bundleURL: URL(fileURLWithPath: "/Applications/Pillbox.app")))
    #expect(!Settings.isRealInstall(environment: [:], bundleURL: URL(fileURLWithPath: "/tmp/pillbox")))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("app")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    #expect(!Settings.isRealInstall(environment: [:], bundleURL: root, bundleIdentifier: "com.eliophan.pillbox"))
    try Data().write(to: root.appendingPathComponent("Contents/Info.plist"))
    #expect(!Settings.isRealInstall(environment: [:], bundleURL: root, bundleIdentifier: nil))
    #expect(!Settings.isRealInstall(environment: [:], bundleURL: root, bundleIdentifier: "other"))
    #expect(Settings.isRealInstall(environment: [:], bundleURL: root, bundleIdentifier: "com.eliophan.pillbox"))
}
