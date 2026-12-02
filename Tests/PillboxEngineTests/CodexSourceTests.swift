import Foundation
import PillboxEngine
import Testing

@Suite("Codex source")
struct CodexSourceTests {
    private let atlas = RunningProcess(pid: 10, name: "codex", cwd: "/Users/dev/atlas")

    @Test("a rollout with task_started is working and the pill counts it")
    func startedIsWorking() {
        let h = Harness()
        h.writeRollout(cwd: "/Users/dev/atlas", lines: [
            Rollout.userMessage("Fix the flaky login test", at: h.now),
            Rollout.taskStarted(at: h.now),
        ])
        h.processes = [atlas]

        let snapshot = h.engine().refresh()

        #expect(snapshot.sessions.count == 1)
        let s = snapshot.sessions[0]
        #expect(s.product == .codex)
        #expect(s.state == .working)
        #expect(s.project == "atlas")
        #expect(s.title == "Fix the flaky login test")
        #expect(snapshot.pill == .working(count: 1, products: [.codex]))
    }

    @Test("adding task_complete turns the session done and idles the pill")
    func completeIsDone() {
        let h = Harness()
        let url = h.writeRollout(lines: [Rollout.userMessage("Refactor", at: h.now), Rollout.taskStarted(at: h.now)])
        h.processes = [atlas]
        let engine = h.engine()
        #expect(engine.refresh().sessions.first?.state == .working)

        h.advance(90)
        h.append([Rollout.tokenCount(at: h.now), Rollout.taskComplete(at: h.now)], to: url)
        let snapshot = engine.refresh()

        #expect(snapshot.sessions.first?.state == .done)
        guard case .done = snapshot.pill else {
            Issue.record("expected the done pill right after completion")
            return
        }
        h.advance(5)
        #expect(engine.refresh().pill == .idle)
    }

    @Test("a second turn after task_complete is working again")
    func newTurnIsWorkingAgain() {
        let h = Harness()
        let url = h.writeRollout(lines: [Rollout.taskStarted(at: h.now), Rollout.taskComplete(at: h.now)])
        h.processes = [atlas]
        let engine = h.engine()
        #expect(engine.refresh().sessions.first?.state == .done)

        h.advance(30)
        h.append([Rollout.taskStarted(at: h.now)], to: url)

        let s = engine.refresh().sessions.first
        #expect(s?.state == .working)
        #expect(s?.started == h.now.roundedToMillis)
    }

    @Test("an aborted turn is done")
    func abortedIsDone() {
        let h = Harness()
        h.writeRollout(lines: [Rollout.taskStarted(at: h.now), Rollout.turnAborted(at: h.now)])
        h.processes = [atlas]
        #expect(h.engine().refresh().sessions.first?.state == .done)
    }

    @Test("originator maps to host: terminal Codex, Codex Desktop app, T3 attributed")
    func originatorMapsToHost() {
        let h = Harness()
        let turn = [Rollout.taskStarted(at: h.now)]
        h.writeRollout(id: "aaaa", cwd: "/Users/dev/atlas", originator: "codex_cli_rs", lines: turn)
        h.writeRollout(id: "bbbb", cwd: "/Users/dev/notes", originator: "Codex Desktop", lines: turn)
        h.writeRollout(id: "cccc", cwd: "/Users/dev/other", originator: "T3 Code", lines: turn)
        h.writeRollout(id: "dddd", cwd: "/Users/dev/exec", originator: "some_future_tool", lines: turn)
        h.processes = [
            atlas,
            RunningProcess(pid: 11, name: "codex", cwd: "/Users/dev/exec"),
        ]

        let sessions = h.engine().refresh().sessions
        let hosts = Dictionary(uniqueKeysWithValues: sessions.map { ($0.project, $0.host) })

        #expect(hosts == ["atlas": .terminal, "notes": .app, "exec": .terminal, "other": .t3])
    }

    @Test("the title skips injected AGENTS.md and environment messages")
    func titleSkipsInjectedContext() {
        let h = Harness()
        h.writeRollout(lines: [
            Rollout.userMessage("# AGENTS.md instructions for /Users/dev/atlas\n\n<INSTRUCTIONS>be brief</INSTRUCTIONS>", at: h.now),
            Rollout.userMessage("<environment_context>cwd</environment_context>", at: h.now),
            Rollout.userMessage("Add a retry to the uploader\nand log failures", at: h.now),
            Rollout.taskStarted(at: h.now),
        ])
        h.processes = [atlas]

        #expect(h.engine().refresh().sessions.first?.title == "Add a retry to the uploader")
    }

    @Test("a terminal session with no codex process in its cwd has ended")
    func terminalWithoutProcessEnded() {
        let h = Harness()
        h.writeRollout(lines: [Rollout.taskStarted(at: h.now)])
        h.processes = [RunningProcess(pid: 9, name: "codex", cwd: "/somewhere/else")]
        let engine = h.engine()

        #expect(engine.refresh().sessions.first?.state == .ended)
        #expect(engine.refresh().pill == .idle)
    }

    @Test("an ended session hides ten minutes after its process exits")
    func endedSessionHides() {
        let h = Harness()
        h.writeRollout(lines: [Rollout.taskStarted(at: h.now)])
        h.processes = [atlas]
        let engine = h.engine()
        _ = engine.refresh()
        h.advance(3600)
        h.processes = []
        #expect(engine.refresh().sessions.first?.state == .ended)
        h.advance(9 * 60)
        #expect(engine.refresh().sessions.count == 1)
        h.advance(60)
        #expect(engine.refresh().sessions.isEmpty)
    }

    @Test("a Codex Desktop session ends after 30 minutes without file activity")
    func appSessionEndsOnInactivity() {
        let h = Harness()
        h.writeRollout(originator: "Codex Desktop", lines: [Rollout.taskStarted(at: h.now)])
        let engine = h.engine()

        h.advance(29 * 60)
        #expect(engine.refresh().sessions.first?.state == .working)
        h.advance(2 * 60)
        #expect(engine.refresh().sessions.first?.state == .ended)
        h.advance(8 * 60) // 39 minutes in, ended 9 minutes ago
        #expect(engine.refresh().sessions.count == 1)
        h.advance(2 * 60) // 41 minutes in, ended 11 minutes ago
        #expect(engine.refresh().sessions.isEmpty)
    }

    @Test("two sessions in one cwd with one process keep only the newest alive")
    func processCountLimitsAliveSessions() {
        let h = Harness()
        h.writeRollout(id: "old", lines: [Rollout.taskStarted(at: h.now)])
        h.advance(60)
        h.writeRollout(id: "new", lines: [Rollout.taskStarted(at: h.now)])
        h.processes = [atlas]

        let states = h.engine().refresh().sessions.map(\.state)

        #expect(states == [.working, .ended])
    }

    @Test("a rollout bigger than the read window still reports its last turn event")
    func largeRolloutTail() {
        let h = Harness()
        let filler = (0..<300).map { _ in Rollout.userMessage(String(repeating: "x", count: 4000), at: h.now) }
        h.writeRollout(lines: [Rollout.userMessage("Big job", at: h.now), Rollout.taskStarted(at: h.now)] + filler)
        h.processes = [atlas]

        let s = h.engine().refresh().sessions.first
        #expect(s?.state == .working)
        #expect(s?.title == "Big job")
    }

    @Test("rollouts older than a day are ignored")
    func staleRolloutsIgnored() {
        let h = Harness()
        h.writeRollout(at: h.now.addingTimeInterval(-26 * 3600), lines: [Rollout.taskStarted(at: h.now)])
        #expect(h.engine().refresh().sessions.isEmpty)
    }

    @Test("the checked-in fixture tree has a working and a done Codex session")
    func fixtureTree() throws {
        let fixture = try FixtureTree.load()
        let engine = Engine(sources: [CodexSource()], environment: fixture.environment)

        let snapshot = engine.refresh()
        let byProject = Dictionary(uniqueKeysWithValues: snapshot.sessions.filter { $0.product == .codex }.map { ($0.project, $0) })

        #expect(byProject["atlas"]?.state == .working)
        #expect(byProject["atlas"]?.host == .terminal)
        #expect(byProject["ledger"]?.state == .done)
        #expect(byProject["notes"]?.host == .app)
        #expect(snapshot.pill == .working(count: 3, products: [.t3, .codex]))
    }
}

@Suite("Engine pill")
struct PillTests {
    private struct FakeSource: AgentSource {
        var list: [AgentSession]
        func sessions(in environment: EngineEnvironment) -> [AgentSession] { list }
    }

    private func session(_ id: String, _ product: Product, _ state: SessionState, at: TimeInterval = 0) -> AgentSession {
        AgentSession(
            id: id, product: product, host: .terminal, project: id, title: id, state: state,
            started: Harness.t0, changed: Harness.t0.addingTimeInterval(at)
        )
    }

    @Test("needs-you outranks working in the pill and sorts first in the list")
    func needsYouWins() {
        let h = Harness()
        let waiting = session("w", .claude, .needsYou(.approval))
        let source = FakeSource(list: [
            session("a", .codex, .working), waiting, session("b", .claude, .needsYou(.input), at: -10), session("c", .codex, .done),
        ])
        let snapshot = Engine(sources: [source], environment: h.environment).refresh()

        #expect(snapshot.pill == .needsYou(waiting, more: 1))
        #expect(snapshot.sessions.map(\.id) == ["w", "b", "a", "c"])
    }

    @Test("the pill counts only working sessions and lists products in group order")
    func workingCountsOnlyWorking() {
        let h = Harness()
        let source = FakeSource(list: [
            session("a", .codex, .working), session("b", .claude, .working), session("c", .claude, .done), session("d", .t3, .ended),
        ])
        let snapshot = Engine(sources: [source], environment: h.environment).refresh()

        #expect(snapshot.pill == .working(count: 2, products: [.claude, .codex]))
    }
}

extension Date {
    /// Rollout timestamps carry millisecond precision.
    var roundedToMillis: Date { Date(timeIntervalSince1970: (timeIntervalSince1970 * 1000).rounded() / 1000) }
}

@Test func oldRolloutWithLiveProcessRemainsVisible() {
    let h = Harness()
    h.writeRollout(lines: [Rollout.taskStarted(at: h.now)])
    h.processes = [RunningProcess(pid: 9, name: "codex", cwd: "/Users/dev/atlas")]
    let engine = h.engine()
    #expect(engine.refresh().sessions.first?.terminalPID == 9)
    h.advance(25 * 3600)
    #expect(engine.refresh().sessions.first?.state == .working)
}

@Test func liveDirectoryDoesNotAdmitUnrelatedOldRollout() {
    let h = Harness()
    let old = h.now.addingTimeInterval(-90000)
    h.writeRollout(id: "old", at: old, lines: [Rollout.taskStarted(at: old)])
    h.writeRollout(id: "new", lines: [Rollout.taskStarted(at: h.now)])
    h.processes = [RunningProcess(pid: 9, name: "codex", cwd: "/Users/dev/atlas", startedAt: h.now)]
    let rows = h.engine().refresh().sessions
    #expect(rows.count == 1)
    #expect(rows.first?.id.contains("new") == true)
}

@Test func liveCwdOnlyAdmitsTheBoundOldRollout() throws {
    let h = Harness()
    let start = h.now
    let bound = h.writeRollout(lines: [Rollout.taskStarted(at: start)])
    h.processes = [RunningProcess(pid: 42, name: "codex", cwd: "/Users/dev/atlas", startedAt: start)]
    let source = CodexSource()
    let engine = Engine(sources: [source], environment: h.environment)
    let initiallyBound = try #require(engine.refresh().sessions.first)
    #expect(initiallyBound.terminalPID == 42)

    h.advance(25 * 3600)
    func writeHistory(title: String) {
        for index in 0..<50 {
            h.writeRollout(id: "old-\(index)", at: start, lines: [
                Rollout.userMessage(title, at: start), Rollout.taskStarted(at: start),
            ])
        }
    }
    writeHistory(title: "before")
    let completed = start.addingTimeInterval(1)
    h.append([Rollout.taskComplete(at: completed)], to: bound, touch: completed)
    let rows = engine.refresh().sessions
    #expect(rows.map(\.id) == [initiallyBound.id])
    #expect(rows.first?.state == .done)

    // Same size and mtime: any history parsed above would still have its original title cached.
    writeHistory(title: "edited")
    h.now = completed
    let history = source.sessions(in: h.environment).compactMap(\.title)
    #expect(history.count == 50)
    #expect(Set(history) == ["edited"])
}
