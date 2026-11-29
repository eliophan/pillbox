import Foundation
import Testing
@testable import PillboxEngine

@Suite("Expansion suppression input")
struct ExpansionSuppressionTests {
    private func settings(_ suppress: Bool) throws -> Settings {
        let suite = "pillbox.suppression.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let settings = Settings(defaults: defaults, register: {}, unregister: {})
        settings.suppressExpansion = suppress
        return settings
    }

    @Test("Nothing set means the card may open")
    func openByDefault() throws {
        let s = try settings(false)
        #expect(!ExpansionSuppression.isSuppressed(settings: s, environmentFlag: false, menuBarVisible: true))
    }

    @Test("The Don't auto-expand setting suppresses")
    func settingSuppresses() throws {
        let s = try settings(true)
        #expect(ExpansionSuppression.isSuppressed(settings: s, environmentFlag: false, menuBarVisible: true))
    }

    @Test("The Focus override and a hidden menu bar each suppress")
    func otherInputsSuppress() throws {
        let s = try settings(false)
        #expect(ExpansionSuppression.isSuppressed(settings: s, environmentFlag: true, menuBarVisible: true))
        #expect(ExpansionSuppression.isSuppressed(settings: s, environmentFlag: false, menuBarVisible: false))
    }
}

@Test func suppressionClosesAnOpenCard() {
    let h = Harness()
    let source = LiveSource()
    let engine = Engine(sources: [source], environment: h.environment)
    source.set("test", .working, at: h.now)
    _ = engine.refresh()
    source.set("test", .needsYou(.approval), at: h.now)
    #expect(engine.refresh().expand != nil)
    h.suppressExpansion = true
    #expect(engine.refresh().expand == nil)
}
