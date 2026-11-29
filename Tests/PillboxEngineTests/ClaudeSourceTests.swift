import Foundation
import PillboxEngine
import Testing

@Suite("Claude source")
struct ClaudeSourceTests {
    private let atlas = RunningProcess(pid: 20, name: "claude", cwd: "/Users/dev/atlas")
    private let t = Transcript()

    @Test("a turn in flight is working and the pill counts it")
    func inFlightIsWorking() {
        let h = Harness()
        h.writeTranscript(lines: [t.prompt("Fix the flaky login test", at: h.now), t.assistant(stopReason: "tool_use", at: h.now)])
        h.processes = [atlas]

        let snapshot = h.claudeEngine().refresh()

        #expect(snapshot.sessions.count == 1)
        let s = snapshot.sessions[0]
        #expect(s.product == .claude)
        #expect(s.host == .terminal)
        #expect(s.state == .working)
        #expect(s.project == "atlas")
        #expect(s.title == "Fix the flaky login test")
        #expect(snapshot.pill == .working(count: 1, products: [.claude]))
    }

    @Test("an end_turn reply turns the session done and shows the done pill")
    func endTurnIsDone() {
        let h = Harness()
        let url = h.writeTranscript(lines: [t.prompt("Refactor", at: h.now), t.assistant(stopReason: "tool_use", at: h.now)])
        h.processes = [atlas]
        let engine = h.claudeEngine()
        #expect(engine.refresh().sessions.first?.state == .working)

        h.advance(60)
        h.append([t.toolResult(at: h.now), t.assistant(stopReason: "end_turn", at: h.now)], to: url)
        let snapshot = engine.refresh()

        #expect(snapshot.sessions.first?.state == .done)
        #expect(snapshot.pill == .done(snapshot.sessions[0], more: 0))
    }

    @Test("a new prompt after end_turn is working again")
    func newPromptIsWorkingAgain() {
        let h = Harness()
        let url = h.writeTranscript(lines: [t.prompt("One", at: h.now), t.assistant(stopReason: "end_turn", at: h.now)])
        h.processes = [atlas]
        let engine = h.claudeEngine()
        #expect(engine.refresh().sessions.first?.state == .done)

        h.advance(30)
        h.append([t.prompt("Two", at: h.now)], to: url)

        #expect(engine.refresh().sessions.first?.state == .working)
    }

    @Test("trailing bookkeeping records do not flip a finished turn back to working")
    func bookkeepingAfterEndTurnStaysDone() {
        let h = Harness()
        h.writeTranscript(lines: [
            t.prompt("Ship it", at: h.now), t.assistant(stopReason: "end_turn", at: h.now),
            t.stopHookSummary(at: h.now), t.prompt("<local-command-stdout>Login successful</local-command-stdout>", at: h.now),
            t.prompt("<local-command-caveat>ran directly</local-command-caveat>", at: h.now, meta: true), t.lastPrompt("Ship it"),
        ])
        h.processes = [atlas]

        #expect(h.claudeEngine().refresh().sessions.first?.state == .done)
    }

    @Test("a stale transcript mid-turn stays working until the turn ends, however long the tool runs")
    func laggingWritesDoNotFlap() {
        let h = Harness()
        h.writeTranscript(lines: [t.prompt("Run the suite", at: h.now), t.assistant(stopReason: "tool_use", at: h.now)])
        h.processes = [atlas]
        let engine = h.claudeEngine()

        for _ in 0..<5 {
            h.advance(120)
            #expect(engine.refresh().sessions.first?.state == .working)
        }
    }

    @Test("intermediate assistant blocks with no stop reason and sidechain replies stay working")
    func partialAndSidechainRecordsAreNotTurnEnds() {
        let h = Harness()
        h.writeTranscript(lines: [
            t.prompt("Investigate", at: h.now), t.assistant(stopReason: nil, at: h.now),
            t.assistant(stopReason: "end_turn", at: h.now, sidechain: true),
        ])
        h.processes = [atlas]

        #expect(h.claudeEngine().refresh().sessions.first?.state == .working)
    }

    @Test("the custom title wins over the first prompt")
    func customTitleWins() {
        let h = Harness()
        h.writeTranscript(lines: [
            t.prompt("<local-command-caveat>ignore</local-command-caveat>", at: h.now, meta: true),
            t.prompt("Add a retry to the uploader\nand log failures", at: h.now),
            t.assistant(stopReason: "end_turn", at: h.now),
        ])
        h.processes = [atlas]
        #expect(h.claudeEngine().refresh().sessions.first?.title == "Add a retry to the uploader")

        h.writeTranscript(lines: [
            t.prompt("Add a retry to the uploader", at: h.now), t.assistant(stopReason: "end_turn", at: h.now),
            t.customTitle("Uploader retries"),
        ])
        #expect(h.claudeEngine().refresh().sessions.first?.title == "Uploader retries")
    }

    @Test("entrypoint maps to host: claude-desktop is the app, t3-code is attributed, the rest are terminals")
    func entrypointMapsToHost() {
        let h = Harness()
        func write(_ id: String, _ cwd: String, _ entrypoint: String) {
            let t = Transcript(cwd: cwd, entrypoint: entrypoint, sessionId: id)
            h.writeTranscript(id: id, cwd: cwd, lines: [t.prompt("Go", at: h.now), t.assistant(stopReason: "tool_use", at: h.now)])
        }
        write("aaaa", "/Users/dev/atlas", "cli")
        write("bbbb", "/Users/dev/notes", "claude-desktop")
        write("cccc", "/Users/dev/other", "t3-code")
        write("dddd", "/Users/dev/exec", "sdk-cli")
        h.processes = [atlas, RunningProcess(pid: 21, name: "claude", cwd: "/Users/dev/exec")]

        let sessions = h.claudeEngine().refresh().sessions
        let hosts = Dictionary(uniqueKeysWithValues: sessions.map { ($0.project, $0.host) })

        #expect(hosts == ["atlas": .terminal, "notes": .app, "exec": .terminal, "other": .t3])
    }

    @Test("a terminal session with no claude process in its cwd has ended")
    func terminalWithoutProcessEnded() {
        let h = Harness()
        h.writeTranscript(lines: [t.prompt("Go", at: h.now), t.assistant(stopReason: "tool_use", at: h.now)])
        h.processes = [RunningProcess(pid: 9, name: "claude", cwd: "/somewhere/else")]

        let snapshot = h.claudeEngine().refresh()

        #expect(snapshot.sessions.first?.state == .ended)
        #expect(snapshot.pill == .idle)
    }

    @Test("a Claude App session ends after 30 minutes without file activity, then hides after ten more")
    func appSessionEndsOnInactivity() {
        let h = Harness()
        let t = Transcript(entrypoint: "claude-desktop")
        h.writeTranscript(lines: [t.prompt("Go", at: h.now), t.assistant(stopReason: "tool_use", at: h.now)])
        let engine = h.claudeEngine()

        h.advance(29 * 60)
        #expect(engine.refresh().sessions.first?.state == .working)
        h.advance(2 * 60)
        #expect(engine.refresh().sessions.first?.state == .ended)
        h.advance(8 * 60)
        #expect(engine.refresh().sessions.count == 1)
        h.advance(2 * 60)
        #expect(engine.refresh().sessions.isEmpty)
    }

    @Test("transcripts untouched for over a day are ignored")
    func staleTranscriptsIgnored() {
        let h = Harness()
        h.writeTranscript(at: h.now.addingTimeInterval(-26 * 3600), lines: [t.prompt("Go", at: h.now), t.assistant(stopReason: "end_turn", at: h.now)])
        h.processes = [atlas]
        #expect(h.claudeEngine().refresh().sessions.isEmpty)
    }

    @Test("a transcript bigger than the read window still reports its last turn state and title")
    func largeTranscriptTail() {
        let h = Harness()
        let filler = (0..<300).map { _ in t.toolResult(at: h.now).replacingOccurrences(of: "\"ok\"", with: "\"\(String(repeating: "x", count: 4000))\"") }
        h.writeTranscript(lines: [t.prompt("Big job", at: h.now), t.assistant(stopReason: "tool_use", at: h.now)] + filler + [t.assistant(stopReason: "end_turn", at: h.now)])
        h.processes = [atlas]

        let s = h.claudeEngine().refresh().sessions.first
        #expect(s?.state == .done)
        #expect(s?.title == "Big job")
    }

    @Test("files that are not session transcripts are ignored")
    func junkIgnored() throws {
        let h = Harness()
        let dir = h.root.appendingPathComponent(".claude/projects/-Users-dev-atlas")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "not json\n".write(to: dir.appendingPathComponent("broken.jsonl"), atomically: true, encoding: .utf8)
        try "".write(to: dir.appendingPathComponent("empty.jsonl"), atomically: true, encoding: .utf8)
        try "{}".write(to: dir.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        #expect(h.claudeEngine().refresh().sessions.isEmpty)
    }

    @Test("the checked-in fixture tree has a working terminal and a done Claude App session")
    func fixtureTree() throws {
        let fixture = try FixtureTree.load()
        let engine = Engine(sources: [ClaudeSource()], environment: fixture.environment)

        let snapshot = engine.refresh()
        let byProject = Dictionary(uniqueKeysWithValues: snapshot.sessions.filter { $0.product == .claude }.map { ($0.project, $0) })

        #expect(byProject["harbor"]?.state == .working)
        #expect(byProject["harbor"]?.host == .terminal)
        #expect(byProject["studio"]?.state == .done)
        #expect(byProject["studio"]?.host == .app)
        #expect(snapshot.pill == .working(count: 2, products: [.claude, .t3]))
    }
}
