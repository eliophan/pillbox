import Foundation
import Testing
@testable import PillboxEngine

/// A session blocked on subagents it started is Waiting, as T3 Code's sidebar labels it.
@Suite("Subagent waiting")
struct SubagentWaitingTests {
    private func claudeState(_ lines: (Transcript, Date) -> [String], process: Bool = true) -> (Harness, Engine, URL, Transcript) {
        let h = Harness()
        let t = Transcript()
        let url = h.writeTranscript(lines: [t.prompt("Review the branch", at: h.now)] + lines(t, h.now))
        if process { h.processes = [RunningProcess(pid: 42, name: "claude", cwd: t.cwd)] }
        return (h, h.claudeEngine(), url, t)
    }

    private func state(_ engine: Engine, _ t: Transcript) -> SessionState? {
        engine.refresh().sessions.first { $0.sourceSessionID == t.sessionId }?.state
    }

    @Test("Claude waits on a foreground Agent call, then works again when its result lands")
    func claudeForegroundAgent() {
        let (h, engine, url, t) = claudeState { t, now in [t.agentCall(id: "toolu_A", at: now)] }
        #expect(state(engine, t) == .waiting)
        h.advance(30)
        h.append([t.toolResult(id: "toolu_A", at: h.now)], to: url)
        #expect(state(engine, t) == .working)
    }

    @Test("a foreground Agent call beside another open tool call is still working")
    func claudeAgentBesideOtherTool() {
        let (_, engine, _, t) = claudeState { t, now in
            [t.agentCall(id: "toolu_A", at: now), t.assistant(stopReason: "tool_use", toolID: "toolu_B", at: now)]
        }
        #expect(state(engine, t) == .working)
    }

    @Test("Claude whose turn ended with a background Agent still running is waiting, then done once it reports")
    func claudeBackgroundAgent() {
        let (h, engine, url, t) = claudeState { t, now in
            [t.agentCall(id: "toolu_A", background: true, at: now), t.toolResult(id: "toolu_A", at: now),
             t.assistant(stopReason: "end_turn", at: now)]
        }
        #expect(state(engine, t) == .waiting)

        // The Stop hook fires when the turn ends; it cannot see the background agent.
        engine.ingest(HookEvent(version: 1, event: "done", sessionId: t.sessionId, cwd: t.cwd,
                                source: "claude", title: nil, pid: nil))
        #expect(state(engine, t) == .waiting)

        h.advance(60)
        h.append([t.taskNotification(toolUseID: "toolu_A", at: h.now), t.assistant(stopReason: "end_turn", at: h.now)], to: url)
        #expect(state(engine, t) == .done)
    }

    @Test("an approval hook still wins over waiting")
    func approvalBeatsWaiting() {
        let (_, engine, _, t) = claudeState { t, now in [t.agentCall(id: "toolu_A", at: now)] }
        #expect(state(engine, t) == .waiting)
        engine.ingest(HookEvent(version: 1, event: "approval", sessionId: t.sessionId, cwd: t.cwd,
                                source: "claude", title: nil, pid: nil))
        #expect(state(engine, t) == .needsYou(.approval))
    }

    @Test("Codex blocked in wait_agent is waiting, and works again when the wait returns")
    func codexWaitAgent() throws {
        let h = Harness()
        let url = h.writeRollout(lines: [Rollout.taskStarted(at: h.now), Rollout.waitAgent(id: "call_W", at: h.now)])
        h.processes = [RunningProcess(pid: 42, name: "codex", cwd: "/Users/dev/atlas")]
        let engine = h.engine()
        #expect(try #require(engine.refresh().sessions.first).state == .waiting)
        h.advance(10)
        h.append([Rollout.toolOutput(id: "call_W", at: h.now)], to: url)
        #expect(try #require(engine.refresh().sessions.first).state == .working)
    }

    @Test("a Codex subagent's own rollout is not a row")
    func codexSubagentRolloutHidden() {
        let h = Harness()
        h.writeRollout(id: "01a229bb-0000-7000-8000-00000000beef", threadSource: "subagent",
                       lines: [Rollout.taskStarted(at: h.now)])
        h.writeRollout(lines: [Rollout.taskStarted(at: h.now)])
        h.processes = [RunningProcess(pid: 42, name: "codex", cwd: "/Users/dev/atlas")]
        let rows = h.engine().refresh().sessions
        #expect(rows.count == 1)
        #expect(rows.first?.sourceSessionID != "01a229bb-0000-7000-8000-00000000beef")
    }
}
