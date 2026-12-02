import Foundation
import Testing

@testable import PillboxEngine

/// A source whose sessions the test edits between refreshes.
final class LiveSource: AgentSource, @unchecked Sendable {
    private let lock = NSLock()
    private var list: [AgentSession] = []

    func sessions(in environment: EngineEnvironment) -> [AgentSession] { lock.withLock { list } }

    func set(_ id: String, _ state: SessionState, at: Date) { set(id, .claude, state, at: at) }

    func set(_ id: String, _ product: Product, _ state: SessionState, at: Date) {
        lock.withLock {
            list.removeAll { $0.id == id }
            list.append(AgentSession(
                id: id, product: product, host: .terminal, project: id, title: "title \(id)",
                state: state, started: Harness.t0, changed: at
            ))
        }
    }
}

@Suite("Presentation policy")
struct PresentationTests {
    let h = Harness()
    let source = LiveSource()
    let engine: Engine

    init() {
        engine = Engine(sources: [source], environment: h.environment)
    }

    private func kinds(_ snapshot: Snapshot) -> [EventKind]? { snapshot.expand?.events.map(\.kind) }

    @Test("a session that starts needing approval opens a card for about 8 seconds")
    func needsYouOpensCard() {
        source.set("a", .working, at: h.now)
        _ = engine.refresh()

        h.advance(5)
        source.set("a", .needsYou(.approval), at: h.now)
        let opened = engine.refresh()
        #expect(kinds(opened) == [.needsYou(.approval)])
        #expect(opened.expand?.expiresAt == h.now.addingTimeInterval(8))

        h.advance(7)
        #expect(kinds(engine.refresh()) == [.needsYou(.approval)])
        h.advance(1.5)
        #expect(engine.refresh().expand == nil)
    }

    @Test("a session already waiting when the app starts does not pop a card")
    func baselineIsQuiet() {
        source.set("a", .needsYou(.input), at: h.now)
        #expect(engine.refresh().expand == nil)
    }

    @Test("finishing opens a card for about 4 seconds")
    func doneOpensShortCard() {
        source.set("a", .working, at: h.now)
        _ = engine.refresh()

        h.advance(30)
        source.set("a", .done, at: h.now)
        let snapshot = engine.refresh()
        #expect(kinds(snapshot) == [.done])
        #expect(snapshot.expand?.expiresAt == h.now.addingTimeInterval(4))

        h.advance(4.5)
        #expect(engine.refresh().expand == nil)
    }

    @Test("events in the same refresh merge into one card, as long as the longest")
    func simultaneousEventsMerge() {
        source.set("a", .working, at: h.now)
        source.set("b", .codex, .working, at: h.now)
        _ = engine.refresh()

        h.advance(10)
        source.set("a", .done, at: h.now)
        source.set("b", .codex, .needsYou(.input), at: h.now)
        let snapshot = engine.refresh()
        #expect(snapshot.expand?.events.count == 2)
        #expect(Set(kinds(snapshot) ?? []) == [.done, .needsYou(.input)])
        #expect(snapshot.expand?.expiresAt == h.now.addingTimeInterval(8))
    }

    @Test("an event while a card is open joins it and restarts the timer")
    func laterEventJoinsOpenCard() {
        source.set("a", .working, at: h.now)
        source.set("b", .working, at: h.now)
        _ = engine.refresh()

        h.advance(1)
        source.set("a", .done, at: h.now)
        _ = engine.refresh()
        h.advance(2)
        source.set("b", .done, at: h.now)
        let snapshot = engine.refresh()
        #expect(snapshot.expand?.events.count == 2)
        #expect(snapshot.expand?.expiresAt == h.now.addingTimeInterval(4))
    }

    @Test("Focus or a full screen app suppresses the card but the pill still changes")
    func suppressedKeepsPill() {
        source.set("a", .working, at: h.now)
        _ = engine.refresh()

        h.suppressExpansion = true
        h.advance(5)
        source.set("a", .needsYou(.approval), at: h.now)
        let snapshot = engine.refresh()
        #expect(snapshot.expand == nil)
        guard case .needsYou(let session, more: 0) = snapshot.pill else {
            Issue.record("expected needs-you pill, got \(snapshot.pill)")
            return
        }
        #expect(session.id == "a")
    }

    @Test("a manual click pins the panel: cards stop and an open card is dropped")
    func pinnedPanelHasNoCards() {
        source.set("a", .working, at: h.now)
        source.set("b", .working, at: h.now)
        _ = engine.refresh()

        h.advance(1)
        source.set("a", .done, at: h.now)
        #expect(engine.refresh().expand != nil)

        engine.setPanelPinned(true)
        #expect(engine.refresh().expand == nil)

        h.advance(1)
        source.set("b", .needsYou(.approval), at: h.now)
        #expect(engine.refresh().expand == nil)

        engine.setPanelPinned(false)
        h.advance(1)
        source.set("b", .done, at: h.now)
        #expect(kinds(engine.refresh()) == [.done])
    }

    @Test("needs-you pill stays until resolved; done shows for about 4 seconds then the count returns")
    func pillStates() {
        source.set("a", .working, at: h.now)
        source.set("b", .codex, .working, at: h.now)
        #expect(engine.refresh().pill == .working(count: 2, products: [.claude, .codex]))

        h.advance(10)
        source.set("a", .needsYou(.approval), at: h.now)
        h.advance(60)
        guard case .needsYou(let waiting, more: 0) = engine.refresh().pill else {
            Issue.record("needs-you pill must persist past the card")
            return
        }
        #expect(waiting.id == "a")

        source.set("a", .done, at: h.now)
        guard case .done(let finished, more: 0) = engine.refresh().pill else {
            Issue.record("expected done pill")
            return
        }
        #expect(finished.id == "a")

        h.advance(3.5)
        guard case .done = engine.refresh().pill else {
            Issue.record("done pill should still show")
            return
        }
        h.advance(1)
        #expect(engine.refresh().pill == .working(count: 1, products: [.codex]))
    }

    @Test("two waiting sessions show +1 on the pill")
    func needsYouCounts() {
        source.set("a", .working, at: h.now)
        source.set("b", .working, at: h.now)
        _ = engine.refresh()
        h.advance(1)
        source.set("a", .needsYou(.approval), at: h.now)
        source.set("b", .needsYou(.input), at: h.now)
        guard case .needsYou(_, more: 1) = engine.refresh().pill else {
            Issue.record("expected +1")
            return
        }
    }
}
