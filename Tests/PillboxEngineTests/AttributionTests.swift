import Foundation
import PillboxEngine
import Testing

@Suite("Host attribution")
struct AttributionTests {
    @Test("a T3-originated Codex rollout is shown as T3 with a provider")
    func codexMarker() throws {
        let h = Harness()
        h.writeRollout(originator: "T3 Code", lines: [Rollout.taskStarted(at: h.now)])
        h.processes = [RunningProcess(pid: 1, name: "codex", cwd: "/Users/dev/atlas")]
        let s = try #require(h.engine().refresh().sessions.first)
        #expect(s.product == .t3)
        #expect(s.host == .t3)
        #expect(s.provider == .codex)
    }
    @Test("the provider's native ID dedupes its T3 thread and preserves the T3 deep link", arguments: [Provider.claude, .codex])
    func dedupe(provider: Provider) throws {
        let t = T3Harness()
        let id = "01a226ef-0c48-7c13-b969-6cdb74e5c4b3"
        let driver = provider == .claude ? "claudeAgent" : "codex"
        t.thread("thread", provider: driver)
        t.run("thread", status: "running", provider: driver)
        t.bind("thread", driver: driver, nativeID: id)
        if provider == .claude {
            let transcript = Transcript(entrypoint: "sdk-ts", sessionId: id)
            t.harness.writeTranscript(id: id, lines: [transcript.prompt("Provider copy", at: t.harness.now)])
        } else {
            t.harness.writeRollout(id: id, originator: "T3 Code", lines: [Rollout.taskStarted(at: t.harness.now)])
        }
        let engine = Engine(sources: [T3Source(), ClaudeSource(), CodexSource()], environment: t.harness.environment)
        let rows = engine.refresh().sessions
        #expect(rows.map(\.id) == ["t3:thread"])
        let row = try #require(rows.first)
        #expect(row.host == .t3 && row.provider == provider)
        #expect(row.jumpTarget?.absoluteString == "t3code://threads/env-0001/thread")
    }
    @Test("a Claude session launched by T3 is attributed using its session id")
    func processSessionID() throws {
        let h = Harness()
        let id = "6a1d0c1e-2b4f-4c55-9a51-0e3b7f6d9c01"
        let transcript = Transcript(sessionId: id)
        h.writeTranscript(id: id, lines: [transcript.prompt("Go", at: h.now)])
        h.processes = [RunningProcess(pid: 1, name: "T3 Code", cwd: nil),
                       RunningProcess(pid: 2, name: "claude", cwd: "/Users/dev/atlas", ppid: 1, arguments: ["claude", "--session-id=\(id)"])]
        let s = try #require(h.claudeEngine().refresh().sessions.first)
        #expect(s.product == .t3 && s.provider == .claude)
    }

    @Test("a terminal session sharing a T3 working directory keeps its host and its own liveness")
    func sharedWorkingDirectory() throws {
        let h = Harness()
        let hosted = Transcript(sessionId: "6a1d0c1e-2b4f-4c55-9a51-0e3b7f6d9c01")
        let terminal = Transcript(sessionId: "6a1d0c1e-2b4f-4c55-9a51-0e3b7f6d9c02")
        h.writeTranscript(id: hosted.sessionId, lines: [hosted.prompt("Hosted work", at: h.now)])
        h.writeTranscript(id: terminal.sessionId, lines: [terminal.prompt("Terminal work", at: h.now)])
        let hostedTree = [
            RunningProcess(pid: 100, name: "T3 Code (Nightly)", cwd: nil),
            RunningProcess(pid: 101, name: "node", cwd: nil, ppid: 100),
            RunningProcess(pid: 102, name: "claude", cwd: hosted.cwd, ppid: 101, arguments: ["claude", "--resume", hosted.sessionId]),
        ]
        h.processes = hostedTree + [RunningProcess(pid: 103, name: "claude", cwd: terminal.cwd)]
        let engine = h.claudeEngine()
        let sessions = engine.refresh().sessions
        #expect(sessions.count == 2)
        #expect(sessions.first { $0.title == "Hosted work" }?.host == .t3)
        #expect(sessions.first { $0.title == "Hosted work" }?.state == .working)
        #expect(sessions.first { $0.title == "Terminal work" }?.host == .terminal)
        #expect(sessions.first { $0.title == "Terminal work" }?.state == .working)

        h.processes = hostedTree
        #expect(engine.refresh().sessions.first { $0.title == "Terminal work" }?.state == .ended)
    }

    @Test("an exact session argument and a T3 app ancestor are required for process attribution")
    func processCrossCheck() {
        let h = Harness()
        let transcript = Transcript()
        h.writeTranscript(lines: [transcript.prompt("Terminal work", at: h.now)])
        let engine = h.claudeEngine()
        let cases = [
            ("T3 Code", "--session-id=\(transcript.sessionId)-extra"),
            ("T3 Code Helper", "--session-id=\(transcript.sessionId)"),
            ("Terminal", "--session-id=\(transcript.sessionId)"),
        ]
        for (parent, argument) in cases {
            h.processes = [RunningProcess(pid: 100, name: parent, cwd: nil),
                           RunningProcess(pid: 101, name: "claude", cwd: transcript.cwd, ppid: 100, arguments: ["claude", argument])]
            #expect(engine.refresh().sessions.first?.host == .terminal)
        }
    }

    @Test("a desktop file marker takes precedence over process ancestry")
    func desktopMarkerPrecedence() {
        let h = Harness()
        let transcript = Transcript(entrypoint: "claude-desktop")
        h.writeTranscript(lines: [transcript.prompt("Desktop work", at: h.now)])
        h.processes = [RunningProcess(pid: 100, name: "T3 Code", cwd: nil),
                       RunningProcess(pid: 101, name: "claude", cwd: transcript.cwd, ppid: 100,
                                      arguments: ["claude", "--session-id=\(transcript.sessionId)"])]
        #expect(h.claudeEngine().refresh().sessions.first?.host == .app)
    }

    @Test("the checked-in home shows one row per T3 session and keeps the same-directory terminal")
    func fixtureHome() throws {
        let fixture = try FixtureTree.load()
        let engine = Engine(sources: [ClaudeSource(), CodexSource(), T3Source()], environment: fixture.environment)
        let rows = engine.refresh().sessions
        #expect(rows.count == 9)

        let harbor = rows.filter { $0.project == "harbor" }
        #expect(harbor.count == 2)
        #expect(harbor.contains { $0.product == .claude && $0.host == .terminal && $0.state == .working })
        let hostedClaude = try #require(harbor.first { $0.id == "t3:fx-working" })
        #expect(hostedClaude.host == .t3 && hostedClaude.provider == .claude)

        let hostedCodex = try #require(rows.first { $0.id == "t3:fx-approval" })
        #expect(hostedCodex.host == .t3 && hostedCodex.provider == .codex)
        #expect(hostedCodex.state == .needsYou(.approval))
        #expect(!rows.contains { $0.title?.hasPrefix("Provider copy:") == true })
    }

    @Test("a provider hook without a transcript preserves the single canonical T3 row")
    func hookDedupe() throws {
        let t = T3Harness()
        let id = "6a1d0c1e-2b4f-4c55-9a51-0e3b7f6d9c01"
        t.thread("thread")
        t.run("thread", status: "running")
        t.bind("thread", driver: "claudeAgent", nativeID: id)
        t.request("thread", kind: "user_input")
        let engine = Engine(sources: [T3Source(), ClaudeSource()], environment: t.harness.environment)
        let payload = Data(#"{"session_id":"\#(id)","cwd":"/Users/dev/atlas","hook_event_name":"Stop"}"#.utf8)
        engine.ingest(try #require(HookEvent.from(payload: payload, source: "claude")))

        let rows = engine.refresh().sessions
        #expect(rows.map(\.id) == ["t3:thread"])
        #expect(rows.first?.state == .needsYou(.input))
    }
}

@Test func sameDirectoryMatchesClosestProcessStart() {
    let h = Harness()
    let source = TimedSessionsSource(now: h.now)
    h.processes = [RunningProcess(pid: 10, name: "claude", cwd: "/tmp/p", startedAt: h.now.addingTimeInterval(-10)),
                   RunningProcess(pid: 20, name: "claude", cwd: "/tmp/p", startedAt: h.now.addingTimeInterval(-100))]
    let rows = Engine(sources: [source], environment: h.environment).refresh().sessions
    #expect(rows.first { $0.id == "old" }?.terminalPID == 20)
    #expect(rows.first { $0.id == "new" }?.terminalPID == 10)
}
@Test func staleSessionDoesNotTakeFreshSessionsProcess() {
    let h = Harness()
    h.processes = [RunningProcess(pid: 10, name: "claude", cwd: "/tmp/p", startedAt: h.now.addingTimeInterval(-10))]
    let rows = Engine(sources: [TimedSessionsSource(now: h.now)], environment: h.environment).refresh().sessions
    #expect(rows.first { $0.id == "new" }?.terminalPID == 10)
    #expect(rows.first { $0.id == "old" }?.state == .ended)
}
@Test func liveBoundSessionSurvivesCutoffWhenCwdBecomesUnreadable() throws {
    let h = Harness()
    h.writeRollout(lines: [Rollout.taskStarted(at: h.now)])
    h.processes = [RunningProcess(pid: 42, name: "codex", cwd: "/Users/dev/atlas", startedAt: h.now)]
    let engine = h.engine()
    #expect(try #require(engine.refresh().sessions.first).terminalPID == 42)
    h.advance(25 * 3600)
    h.processes = [RunningProcess(pid: 42, name: "codex", cwd: nil, startedAt: Harness.t0)]
    let row = try #require(engine.refresh().sessions.first)
    #expect(row.state == .working && row.terminalPID == 42)
}
@Test func boundProcessChangingDirectoryIsNotAssignedTwice() throws {
    let h = Harness()
    h.writeRollout(id: "old", lines: [Rollout.taskStarted(at: h.now)])
    h.processes = [RunningProcess(pid: 42, name: "codex", cwd: "/Users/dev/atlas", startedAt: h.now)]
    let engine = h.engine()
    #expect(try #require(engine.refresh().sessions.first).terminalPID == 42)
    h.writeRollout(id: "new", cwd: "/tmp/other", lines: [Rollout.taskStarted(at: h.now)])
    h.processes = [RunningProcess(pid: 42, name: "codex", cwd: "/tmp/other", startedAt: h.now)]
    let rows = engine.refresh().sessions
    #expect(rows.filter { $0.state == .working }.count == 1)
}
private struct TimedSessionsSource: AgentSource {
    let now: Date
    func sessions(in environment: EngineEnvironment) -> [AgentSession] {
        [("old", -100.0), ("new", -10.0)].map { id, offset in
            AgentSession(id: id, product: .claude, host: .terminal, project: "p", title: id, state: .working,
                         started: now.addingTimeInterval(offset), changed: now, lastFileActivity: now, sourceCwd: "/tmp/p")
        }
    }
}

@Test func hookPIDOverridesStartTimeMatch() throws {
    let h = Harness()
    h.processes = [RunningProcess(pid: 10, name: "claude", cwd: "/tmp/p", startedAt: h.now.addingTimeInterval(-10)),
                   RunningProcess(pid: 20, name: "claude", cwd: "/tmp/p", startedAt: h.now.addingTimeInterval(-100))]
    let engine = Engine(sources: [TimedSessionsSource(now: h.now)], environment: h.environment)
    let event = try #require(HookEvent.from(payload: Data(#"{"session_id":"old","cwd":"/tmp/p","pid":10,"hook_event_name":"PermissionRequest"}"#.utf8), source: "claude"))
    engine.ingest(event)
    let rows = engine.refresh().sessions
    #expect(rows.first { $0.id == "old" }?.terminalPID == 10)
    #expect(rows.first { $0.id == "new" }?.terminalPID == 20)
}

/// T3 hides delegate, subagent, side-chat, settled and archived threads from its sidebar. The provider
/// transcripts behind those threads must not reappear in the panel as T3 rows of their own.
@Test(arguments: [
    ("thread:delegated-task:abc", #"{"delegatedFrom":"parent"}"#, false),
    ("child", #"{"lineage":{"relationshipToParent":"subagent"}}"#, false),
    ("side", #"{"lineage":{"sideChat":1}}"#, false),
    ("settled", #"{"settledAt":"2026-11-29T09:00:00Z"}"#, false),
    ("archived", "{}", true),
])
func transcriptOfAThreadT3HidesIsHidden(thread: String, payload: String, archived: Bool) throws {
    let t = T3Harness()
    let native = "01a229bb-a565-7812-b015-ee53a1ca5efc"
    t.thread(thread, provider: "codex", archived: archived, payload: payload)
    t.run(thread, status: "running", provider: "codex")
    t.bind(thread, driver: "codex", nativeID: native)
    t.harness.writeRollout(id: native, cwd: "/tmp/worktrees/t3-0a82d706", originator: "T3 Code",
                           lines: [Rollout.taskStarted(at: t.harness.now)])
    t.harness.writeRollout(id: "01a229bb-0000-7000-8000-00000000beef", cwd: "/Users/dev/atlas", lines: [Rollout.taskStarted(at: t.harness.now)])
    let t3 = T3Connection(dataRoot: t.harness.root)
    try #require(!t3.usesPairing)
    let rows = Engine(sources: [t3, CodexSource()], environment: t.harness.environment).refresh().sessions
    #expect(!rows.contains { $0.sourceSessionID == native })
    #expect(rows.contains { $0.sourceSessionID == "01a229bb-0000-7000-8000-00000000beef" })
}
