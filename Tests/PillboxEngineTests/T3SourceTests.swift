import Foundation
import PillboxEngine
import Testing

@Suite("T3 source")
struct T3SourceTests {
    @Test("a thread whose latest run is running is working, with project, title, provider and deep link")
    func runningIsWorking() throws {
        let t3 = T3Harness()
        t3.thread("t-1", title: "Fix login")
        t3.run("t-1", status: "running", requested: -600)

        let snapshot = t3.engine().refresh()

        let s = try #require(snapshot.sessions.first)
        #expect(snapshot.sessions.count == 1)
        #expect(s.product == .t3)
        #expect(s.host == .t3)
        #expect(s.state == .working)
        #expect(s.project == "atlas")
        #expect(s.title == "Fix login")
        #expect(s.provider == .claude)
        #expect(s.jumpTarget == URL(string: "t3code://threads/env-0001/t-1"))
        #expect(s.started == t3.harness.now.addingTimeInterval(-600).roundedToMillis)
        #expect(snapshot.pill == .working(count: 1, products: [.t3]))
    }

    @Test("starting, preparing and waiting runs are working too")
    func activeStatusesAreWorking() {
        let t3 = T3Harness()
        for (i, status) in ["starting", "preparing", "waiting"].enumerated() {
            t3.thread("t-\(i)")
            t3.run("t-\(i)", status: status)
        }
        #expect(t3.engine().refresh().sessions.map(\.state) == [.working, .working, .working])
    }

    /// T3 keeps delegate and subagent threads out of its list. The parent stays busy while one runs,
    /// and a question one of them asks is a question for the user.
    @Test(arguments: [
        ("running", nil, SessionState.waiting),
        ("completed", "user_input", .needsYou(.input)),
        ("completed", "approval", .needsYou(.approval)),
        ("completed", nil, .done),
    ])
    func hiddenChildDrivesItsParent(childRun: String, childRequest: String?, expected: SessionState) throws {
        let t3 = T3Harness()
        t3.thread("parent", title: "Worker Activity")
        t3.run("parent", status: "completed", requested: -900, completed: -300)
        let lineage = #"{"lineage":{"parentThreadId":"parent","relationshipToParent":"subagent","rootThreadId":"parent"}}"#
        t3.thread("thread:delegated-task:child", title: "Settings prototype", payload: lineage)
        t3.run("thread:delegated-task:child", status: childRun, requested: -200,
               completed: childRun == "running" ? nil : -100)
        if let childRequest { t3.request("thread:delegated-task:child", kind: childRequest) }

        let rows = t3.engine().refresh().sessions
        #expect(rows.map(\.id) == ["t3:parent"])
        #expect(rows.first?.state == expected)
    }

    @Test("the pill shows waiting only while no active session is working")
    func waitingPill() {
        let t3 = T3Harness()
        t3.thread("parent")
        t3.run("parent", status: "completed", requested: -900, completed: -300)
        let lineage = #"{"lineage":{"parentThreadId":"parent","relationshipToParent":"subagent","rootThreadId":"parent"}}"#
        t3.thread("thread:delegated-task:child", payload: lineage)
        t3.run("thread:delegated-task:child", status: "running", requested: -200)
        let engine = t3.engine()
        #expect(engine.refresh().pill == .waiting(count: 1, products: [.t3]))

        t3.thread("other")
        t3.run("other", status: "running")
        #expect(engine.refresh().pill == .working(count: 2, products: [.t3]))
    }

    @Test("a completed latest run is done")
    func completedIsDone() throws {
        let t3 = T3Harness()
        t3.thread("t-1")
        t3.run("t-1", ordinal: 1, status: "completed", requested: -900, completed: -800)
        t3.run("t-1", ordinal: 2, status: "completed", requested: -600, completed: -300)

        let s = try #require(t3.engine().refresh().sessions.first)

        #expect(s.state == .done)
        #expect(s.changed == t3.harness.now.addingTimeInterval(-300).roundedToMillis)
        #expect(t3.engine().refresh().pill == .idle)
    }

    @Test func doneAcknowledgementSurvivesAMissingRefresh() throws {
        let t3 = T3Harness()
        t3.thread("t-1")
        t3.run("t-1", status: "completed", completed: -300)
        let source = T3Source()
        let engine = Engine(sources: [source], environment: t3.harness.environment)
        let first = try #require(engine.refresh().sessions.first)
        #expect(first.state == .done)
        engine.acknowledgeDone(first.id)
        #expect(engine.refresh().sessions.isEmpty)

        t3.exec("UPDATE orchestration_v2_projection_threads SET archived_at = '\(t3.iso(0))' WHERE thread_id = 't-1'")
        #expect(source.sessions(in: t3.harness.environment).isEmpty)
        #expect(engine.refresh().sessions.isEmpty)

        t3.exec("UPDATE orchestration_v2_projection_threads SET archived_at = NULL WHERE thread_id = 't-1'")
        #expect(source.sessions(in: t3.harness.environment).first?.changed == first.changed)
        #expect(engine.refresh().sessions.isEmpty)

        t3.run("t-1", ordinal: 2, status: "completed", requested: -200, completed: -100)
        let latest = try #require(engine.refresh().sessions.first)
        #expect(latest.id == first.id && latest.state == .done && latest.changed > first.changed)
    }

    @Test("a pending approval request is needs-you approval, even while a run is working")
    func pendingApproval() {
        let t3 = T3Harness()
        t3.thread("t-1")
        t3.run("t-1", status: "running")
        t3.request("t-1", kind: "command")

        let snapshot = t3.engine().refresh()

        #expect(snapshot.sessions.first?.state == .needsYou(.approval))
        guard case .needsYou(let s, let more) = snapshot.pill else { Issue.record("pill \(snapshot.pill)"); return }
        #expect(s.id == "t3:t-1" && more == 0)
    }

    @Test("a pending user_input request is needs-you input")
    func pendingInput() {
        let t3 = T3Harness()
        t3.thread("t-1")
        t3.run("t-1", status: "running")
        t3.request("t-1", kind: "user_input")
        #expect(t3.engine().refresh().sessions.first?.state == .needsYou(.input))
    }

    @Test("an approval outranks input when both are pending")
    func approvalOutranksInput() {
        let t3 = T3Harness()
        t3.thread("t-1")
        t3.run("t-1", status: "running")
        t3.request("t-1", kind: "user_input")
        t3.request("t-1", kind: "file-read")
        #expect(t3.engine().refresh().sessions.first?.state == .needsYou(.approval))
    }

    @Test("a resolved request does not make a thread needs-you")
    func resolvedRequestIgnored() {
        let t3 = T3Harness()
        t3.thread("t-1")
        t3.run("t-1", status: "running")
        t3.request("t-1", kind: "command", status: "resolved")
        #expect(t3.engine().refresh().sessions.first?.state == .working)
    }

    @Test("a done thread the user already visited is settled and hidden")
    func visitedDoneIsHidden() {
        let t3 = T3Harness()
        t3.thread("seen", payload: #"{"lastVisitedAt":"\#(t3.iso(-100))"}"#)
        t3.run("seen", status: "completed", requested: -600, completed: -300)
        t3.thread("fresh", payload: #"{"lastVisitedAt":"\#(t3.iso(-400))"}"#)
        t3.run("fresh", status: "completed", requested: -600, completed: -300)
        #expect(t3.engine().refresh().sessions.map(\.id) == ["t3:fresh"])
    }

    @Test("archived, settled, delegated, side-chat, subagent, internal and day-old threads are excluded")
    func exclusions() {
        let t3 = T3Harness()
        t3.thread("keep")
        t3.thread("archived", archived: true)
        t3.thread("settled", payload: #"{"settledAt":"2026-11-29T10:00:00.000Z"}"#)
        t3.thread("settled-override", payload: #"{"settledOverride":"settled"}"#)
        t3.thread("delegated", payload: #"{"delegatedFrom":{"threadId":"keep"}}"#)
        t3.thread("sidechat", payload: #"{"lineage":{"sideChat":1}}"#)
        t3.thread("subagent", payload: #"{"lineage":{"relationshipToParent":"subagent"}}"#)
        t3.thread("thread:delegated-task:abc")
        t3.thread("stale", updated: -2 * 86400)
        for id in ["keep", "archived", "settled", "settled-override", "delegated", "sidechat", "subagent", "thread:delegated-task:abc", "stale"] {
            t3.run(id, status: "running")
        }
        #expect(t3.engine().refresh().sessions.map(\.id) == ["t3:keep"])
    }

    @Test("a snoozed thread is hidden until the snooze ends, unless it needs you")
    func snoozed() {
        let t3 = T3Harness()
        let snoozed = #"{"snoozedUntil":"\#(t3.iso(3600))","snoozedAt":"\#(t3.iso(-500))"}"#
        t3.thread("quiet", payload: snoozed)
        t3.run("quiet", status: "running")
        t3.thread("asking", payload: snoozed)
        t3.run("asking", status: "running")
        t3.request("asking", kind: "command")
        t3.thread("over", payload: #"{"snoozedUntil":"\#(t3.iso(-10))","snoozedAt":"\#(t3.iso(-500))"}"#)
        t3.run("over", status: "running")

        let ids = Set(t3.engine().refresh().sessions.map(\.id))

        #expect(ids == ["t3:asking", "t3:over"])
    }

    @Test("the provider comes from the thread: Claude, Codex (including custom instances), other providers have none")
    func providers() {
        let t3 = T3Harness()
        for (id, provider) in [("c", "claudeAgent"), ("x", "codex"), ("x2", "codex_6a18363d"), ("o", "opencode")] {
            t3.thread(id, provider: provider)
            t3.run(id, status: "running", provider: provider)
        }
        let byID = Dictionary(uniqueKeysWithValues: t3.engine().refresh().sessions.map { ($0.id, $0.provider) })
        #expect(byID == ["t3:c": .claude, "t3:x": .codex, "t3:x2": .codex, "t3:o": nil])
    }

    @Test("the deep link percent-encodes ids like t3code-bar")
    func deepLinkEncoding() {
        let t3 = T3Harness()
        t3.thread("a/b c")
        t3.run("a/b c", status: "running")
        #expect(t3.engine().refresh().sessions.first?.jumpTarget?.absoluteString == "t3code://threads/env-0001/a%2Fb%20c")
    }

    @Test("when T3 Code is not installed the source is silently inactive")
    func notInstalled() {
        let t3 = T3Harness(installed: false)
        let snapshot = t3.engine().refresh()
        #expect(snapshot.sessions.isEmpty)
        #expect(snapshot.pairingRequired.isEmpty)
    }

    @Test("an unknown schema reports pairing required and lists no sessions")
    func schemaMismatch() {
        // A T3 whose runs table lost its status column.
        let schema = (try! String(contentsOf: T3Harness.schemaURL, encoding: .utf8))
            .replacingOccurrences(of: "  status TEXT NOT NULL,\n  requested_at", with: "  state TEXT NOT NULL,\n  requested_at")
        let t3 = T3Harness(schema: schema)
        #expect(schema != (try! String(contentsOf: T3Harness.schemaURL, encoding: .utf8)))

        let snapshot = t3.engine().refresh()

        #expect(snapshot.sessions.isEmpty)
        #expect(snapshot.pairingRequired == [.t3])
        #expect(snapshot.pill == .idle)
    }

    @Test("a compatible schema does not ask for pairing")
    func compatibleSchema() {
        let t3 = T3Harness()
        #expect(t3.engine().refresh().pairingRequired.isEmpty)
    }

    @Test("the source never writes: the database file is unchanged after a refresh")
    func readOnly() throws {
        let t3 = T3Harness()
        t3.thread("t-1")
        t3.run("t-1", status: "running")
        let before = try Data(contentsOf: t3.databaseURL)
        _ = t3.engine().refresh()
        #expect(try Data(contentsOf: t3.databaseURL) == before)
    }

    @Test("the checked-in fixture home has one thread in each state and hides the excluded ones")
    func fixtureHome() throws {
        let fixture = try FixtureTree.load()
        let sessions = Engine(sources: [T3Source()], environment: fixture.environment).refresh().sessions
        let states = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0.state) })
        #expect(states == [
            "t3:fx-working": .working, "t3:fx-approval": .needsYou(.approval),
            "t3:fx-input": .needsYou(.input), "t3:fx-done": .done,
        ])
        #expect(sessions.first { $0.id == "t3:fx-done" }?.provider == .codex)
        #expect(sessions.first { $0.id == "t3:fx-working" }?.jumpTarget?.absoluteString == "t3code://threads/fixture-env/fx-working")
    }
}
