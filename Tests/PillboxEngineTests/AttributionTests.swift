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
    @Test("a provider session and its T3 thread appear once")
    func dedupe() {
        let t = T3Harness()
        let id = "01a226ef-0c48-7c13-b969-6cdb74e5c4b3"
        t.thread("thread", provider: "codex")
        t.run("thread", status: "running", provider: "codex")
        t.exec("UPDATE orchestration_v2_projection_threads SET active_provider_thread_id = '\(id)' WHERE thread_id = 'thread'")
        t.harness.writeRollout(id: id, originator: "T3 Code", lines: [Rollout.taskStarted(at: t.harness.now)])
        let engine = Engine(sources: [T3Source(), CodexSource()], environment: t.harness.environment)
        #expect(engine.refresh().sessions.map(\.id) == ["t3:thread"])
    }
    @Test("a Claude session launched by T3 is attributed using its session id")
    func processSessionID() throws {
        let h = Harness()
        let id = "6a1d0c1e-2b4f-4c55-9a51-0e3b7f6d9c01"
        let transcript = Transcript(sessionId: id)
        h.writeTranscript(id: id, lines: [transcript.prompt("Go", at: h.now)])
        h.processes = [RunningProcess(pid: 1, name: "T3 Code", cwd: nil),
                       RunningProcess(pid: 2, name: "claude", cwd: "/Users/dev/atlas", ppid: 1, arguments: "claude --session-id=\(id)")]
        let s = try #require(h.claudeEngine().refresh().sessions.first)
        #expect(s.product == .t3 && s.provider == .claude)
    }
}
