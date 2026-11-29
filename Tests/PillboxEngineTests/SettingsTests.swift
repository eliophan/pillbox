import Foundation
import Testing
@testable import PillboxEngine

@Test func settingsPersistAndRegistrationRunsOnce() throws {
    let suite = "pillbox.settings.tests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var registrations = 0
    var unregistrations = 0
    let settings = Settings(defaults: defaults, register: { registrations += 1 }, unregister: { unregistrations += 1 })
    settings.suppressExpansion = true
    #expect(Settings(defaults: defaults, register: {}, unregister: {}).suppressExpansion)
    try settings.registerOnFirstRun()
    try settings.registerOnFirstRun()
    #expect(registrations == 1)
    try settings.setLaunchAtLogin(false)
    #expect(unregistrations == 1)
}

@Test func failedFirstRegistrationIsNotRepeated() throws {
    enum Failure: Error { case registration }
    let suite = "pillbox.settings.tests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var attempts = 0
    let settings = Settings(defaults: defaults, register: { attempts += 1; throw Failure.registration }, unregister: {})
    #expect(throws: Failure.self) { try settings.registerOnFirstRun() }
    try settings.registerOnFirstRun()
    #expect(attempts == 1)
}
