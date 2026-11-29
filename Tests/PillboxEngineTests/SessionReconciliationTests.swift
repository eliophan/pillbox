import Foundation
import Testing
@testable import PillboxEngine

struct SessionReconciliationTests {
    @Test(arguments: [Product.codex, .claude])
    func coldStartBindsOnlyTheNewestOldFileInTheProcessDirectory(product: Product) {
        let h = Harness()
        let cwd = "/Users/dev/atlas"
        let newest = h.now.addingTimeInterval(-3 * 24 * 3600)
        let older = newest.addingTimeInterval(-60)
        let unrelated = newest.addingTimeInterval(60)
        let expected: URL
        let engine: Engine
        if product == .codex {
            h.writeRollout(id: "older", at: older, lines: [Rollout.taskStarted(at: older)])
            h.writeRollout(id: "unrelated", cwd: "/tmp/other", at: unrelated, lines: [Rollout.taskStarted(at: unrelated)])
            expected = h.writeRollout(id: "newest", at: newest, lines: [Rollout.taskStarted(at: newest)])
            engine = h.engine()
        } else {
            h.writeTranscript(id: "older", at: older, lines: [Transcript().prompt("Older", at: older)])
            h.writeTranscript(id: "unrelated", cwd: "/tmp/other", at: unrelated,
                              lines: [Transcript(cwd: "/tmp/other").prompt("Other", at: unrelated)])
            expected = h.writeTranscript(id: "newest", at: newest, lines: [Transcript().prompt("Newest", at: newest)])
            engine = h.claudeEngine()
        }
        h.processes = [RunningProcess(pid: 42, name: product.rawValue, cwd: cwd, startedAt: older)]

        let rows = engine.refresh().sessions
        #expect(rows.count == 1)
        #expect(rows.first?.id.hasSuffix("/" + expected.lastPathComponent) == true)
        #expect(rows.first?.state == .working && rows.first?.terminalPID == 42)
    }

    @Test(arguments: [false, true])
    func bindingsAreRecomputedWhenACloserSessionAppears(twoProcesses: Bool) throws {
        let h = Harness()
        let cwd = "/Users/dev/atlas"
        let oldStart = h.now
        let newStart = oldStart.addingTimeInterval(120)
        h.writeRollout(id: "old", lines: [Rollout.taskStarted(at: oldStart)])
        let closer = RunningProcess(pid: 11, name: "codex", cwd: cwd, startedAt: newStart)
        h.processes = [closer]
        h.now = newStart
        let engine = h.engine()
        let initiallyBound = try #require(engine.refresh().sessions.first)
        #expect(initiallyBound.terminalPID == 11)

        let fresh = h.writeRollout(id: "fresh", lines: [Rollout.taskStarted(at: newStart)])
        if twoProcesses {
            h.processes.append(RunningProcess(pid: 22, name: "codex", cwd: cwd, startedAt: oldStart))
        }
        let rows = engine.refresh().sessions
        #expect(rows.first { $0.id.hasSuffix("/" + fresh.lastPathComponent) }?.terminalPID == 11)
        let older = try #require(rows.first { $0.id == initiallyBound.id })
        #expect(older.state == (twoProcesses ? .working : .ended))
        #expect(older.terminalPID == (twoProcesses ? 22 : nil))

        if !twoProcesses {
            h.processes.append(RunningProcess(pid: 22, name: "codex", cwd: cwd, startedAt: oldStart))
            let rebound = engine.refresh().sessions.first { $0.id == initiallyBound.id }
            #expect(rebound?.state == .working && rebound?.terminalPID == 22)
        }
    }

    @Test(arguments: [false, true])
    func recoveredAndRecentBindingsStayStable(tied: Bool) {
        let h = Harness()
        let cwd = "/Users/dev/atlas"
        let oldStart = h.now.addingTimeInterval(-3 * 24 * 3600)
        let recentStart = oldStart.addingTimeInterval(tied ? 0 : 60)
        let recoveredID = "a0000000-0000-0000-0000-000000000000"
        let recentID = "b0000000-0000-0000-0000-000000000000"
        h.writeRollout(id: recoveredID, at: oldStart, lines: [Rollout.taskStarted(at: oldStart)])
        let recent = h.writeRollout(id: recentID, at: recentStart, lines: [Rollout.taskStarted(at: recentStart)])
        h.append([Rollout.taskStarted(at: h.now)], to: recent)
        h.processes = [
            RunningProcess(pid: 22, name: "codex", cwd: cwd, startedAt: recentStart.addingTimeInterval(tied ? 0 : 120)),
            RunningProcess(pid: 11, name: "codex", cwd: cwd, startedAt: oldStart),
        ]
        let engine = h.engine()

        for refresh in 1...5 {
            let rows = engine.refresh().sessions
            #expect(rows.count == 2, "Refresh \(refresh)")
            #expect(rows.first { $0.sourceSessionID == recoveredID }?.terminalPID == 11, "Refresh \(refresh)")
            #expect(rows.first { $0.sourceSessionID == recentID }?.terminalPID == 22, "Refresh \(refresh)")
        }
    }

    @Test(arguments: [false, true])
    func anEqualClaimantPreservesOnlyTheCurrentProcess(pidReused: Bool) {
        let h = Harness()
        let cwd = "/Users/dev/atlas"
        let start = h.now
        let currentID = "b0000000-0000-0000-0000-000000000000"
        let newID = "a0000000-0000-0000-0000-000000000000"
        let current = h.writeRollout(id: currentID, lines: [Rollout.taskStarted(at: start)])
        h.processes = [RunningProcess(pid: 11, name: "codex", cwd: cwd, startedAt: start)]
        let engine = h.engine()
        #expect(engine.refresh().sessions.first?.terminalPID == 11)

        if pidReused {
            h.advance(1)
            h.processes[0].startedAt = h.now
            h.append([Rollout.taskStarted(at: h.now)], to: current)
        }
        h.writeRollout(id: newID, at: start, lines: [Rollout.taskStarted(at: h.now)])
        let rows = engine.refresh().sessions
        let bound = pidReused ? newID : currentID
        let ended = pidReused ? currentID : newID
        #expect(rows.first { $0.sourceSessionID == bound }?.terminalPID == 11)
        #expect(rows.first { $0.sourceSessionID == ended }?.state == .ended)
    }

    @Test func recoveryFillsTheNewlyAvailableSlotWhenAProcessChangesDirectory() {
        let h = Harness()
        let oldCwd = "/Users/dev/atlas"
        let newCwd = "/Users/dev/other"
        let oldStart = h.now.addingTimeInterval(-3 * 24 * 3600)
        let recentStart = oldStart.addingTimeInterval(120)
        let olderID = "a0000000-0000-0000-0000-000000000000"
        let newerID = "b0000000-0000-0000-0000-000000000000"
        let recentID = "c0000000-0000-0000-0000-000000000000"
        let recent = h.writeRollout(id: recentID, cwd: oldCwd, at: recentStart, lines: [Rollout.taskStarted(at: recentStart)])
        h.append([Rollout.taskStarted(at: h.now)], to: recent)
        h.writeRollout(id: olderID, cwd: newCwd, at: oldStart, lines: [Rollout.taskStarted(at: oldStart)])
        let newerStart = oldStart.addingTimeInterval(60)
        h.writeRollout(id: newerID, cwd: newCwd, at: newerStart, lines: [Rollout.taskStarted(at: newerStart)])
        h.processes = [RunningProcess(pid: 11, name: "codex", cwd: oldCwd, startedAt: oldStart)]
        let engine = h.engine()
        #expect(engine.refresh().sessions.first?.terminalPID == 11)

        h.processes[0].cwd = newCwd
        h.processes.append(contentsOf: [
            RunningProcess(pid: 22, name: "codex", cwd: newCwd, startedAt: oldStart.addingTimeInterval(300)),
            RunningProcess(pid: 33, name: "codex", cwd: oldCwd, startedAt: recentStart.addingTimeInterval(100)),
        ])
        for _ in 0..<2 {
            let rows = engine.refresh().sessions
            #expect(rows.first { $0.sourceSessionID == olderID }?.terminalPID == 11)
            #expect(rows.first { $0.sourceSessionID == newerID }?.terminalPID == 22)
            #expect(rows.first { $0.sourceSessionID == recentID }?.terminalPID == 33)
        }
    }

    @Test(arguments: [(nil, false, false), ("/tmp/changed", false, false), (nil, true, true)]
        as [(String?, Bool, Bool)])
    func boundSessionEndsAfterCutoff(cwd: String?, unreadableStart: Bool, reusedPID: Bool) throws {
        let h = Harness()
        let start = h.now
        h.writeRollout(lines: [Rollout.taskStarted(at: start)])
        h.processes = [RunningProcess(pid: 42, name: "codex", cwd: "/Users/dev/atlas", startedAt: start)]
        let engine = h.engine()
        #expect(try #require(engine.refresh().sessions.first).terminalPID == 42)

        h.advance(25 * 3600)
        h.processes[0].cwd = cwd
        if unreadableStart { h.processes[0].startedAt = nil }
        let live = try #require(engine.refresh().sessions.first)
        #expect(live.state == .working && live.terminalPID == 42)

        h.advance(1)
        h.processes = reusedPID
            ? [RunningProcess(pid: 42, name: "codex", cwd: "/Users/dev/atlas", startedAt: h.now)]
            : []
        let endedAt = h.now
        let ended = try #require(engine.refresh().sessions.first)
        #expect(ended.id == live.id)
        #expect(ended.state == .ended && ended.changed == endedAt)
        h.advance(599)
        #expect(engine.refresh().sessions.first?.changed == endedAt)
        h.advance(1)
        #expect(engine.refresh().sessions.isEmpty)
    }

    @Test(arguments: [0, 3 * 24 * 3600])
    func evictedFileCannotBindToAReplacementProcessUntilModified(age: Int) throws {
        let h = Harness()
        let cwd = "/Users/dev/atlas"
        let start = h.now.addingTimeInterval(-Double(age))
        let rollout = h.writeRollout(at: start, lines: [Rollout.taskStarted(at: start)])
        h.processes = [RunningProcess(pid: 42, name: "codex", cwd: cwd, startedAt: start)]
        let engine = h.engine()
        let first = try #require(engine.refresh().sessions.first)
        #expect(first.state == .working && first.terminalPID == 42)

        h.advance(1)
        h.processes = []
        let ended = try #require(engine.refresh().sessions.first)
        #expect(ended.id == first.id && ended.state == .ended)
        h.advance(Engine.hideEndedAfter)
        #expect(engine.refresh().sessions.isEmpty)

        h.processes = [RunningProcess(pid: 43, name: "codex", cwd: cwd, startedAt: h.now)]
        #expect(engine.refresh().sessions.isEmpty)
        h.advance(1)
        h.append([Rollout.taskStarted(at: h.now)], to: rollout)
        let resumed = try #require(engine.refresh().sessions.first)
        #expect(resumed.id == first.id && resumed.state == .working && resumed.terminalPID == 43)
    }

    @Test(arguments: [false, true])
    func approvalReopensEvictedClaudeSessionWithoutAFileChange(processVisible: Bool) throws {
        let h = Harness()
        let transcript = Transcript()
        h.writeTranscript(lines: [transcript.prompt("Start", at: h.now)])
        h.processes = [RunningProcess(pid: 42, name: "claude", cwd: transcript.cwd, startedAt: h.now)]
        let engine = h.claudeEngine()
        #expect(engine.refresh().sessions.first?.state == .working)

        h.advance(1)
        h.processes = []
        #expect(engine.refresh().sessions.first?.state == .ended)
        h.advance(Engine.hideEndedAfter)
        #expect(engine.refresh().sessions.isEmpty)

        if processVisible {
            h.processes = [RunningProcess(pid: 43, name: "claude", cwd: transcript.cwd, startedAt: h.now)]
        }
        #expect(engine.refresh().sessions.isEmpty)
        let payload = try JSONSerialization.data(withJSONObject: [
            "session_id": transcript.sessionId, "cwd": transcript.cwd, "hook_event_name": "PermissionRequest",
        ])
        engine.ingest(try #require(HookEvent.from(payload: payload, source: "claude")))
        for _ in 0..<2 {
            let rows = engine.refresh().sessions
            #expect(rows.count == 1)
            let resumed = try #require(rows.first)
            #expect(resumed.sourceSessionID == transcript.sessionId)
            #expect(resumed.state == .needsYou(.approval))
            #expect(resumed.terminalPID == (processVisible ? 43 : nil))
        }
    }

    @Test func reopenedApprovalWaitsForAnUnclaimedProcess() throws {
        let h = Harness()
        let resumed = Transcript()
        h.writeTranscript(lines: [resumed.prompt("Start", at: h.now)])
        h.processes = [RunningProcess(pid: 41, name: "claude", cwd: resumed.cwd, startedAt: h.now)]
        let engine = h.claudeEngine()
        #expect(engine.refresh().sessions.first?.terminalPID == 41)

        h.advance(1)
        h.processes = []
        #expect(engine.refresh().sessions.first?.state == .ended)
        h.advance(Engine.hideEndedAfter)
        #expect(engine.refresh().sessions.isEmpty)

        let live = Transcript(sessionId: "1a1d0c1e-2b4f-4c55-9a51-0e3b7f6d9c01")
        let liveStart = h.now.addingTimeInterval(-120)
        h.writeTranscript(id: live.sessionId, at: liveStart, lines: [live.prompt("Keep working", at: liveStart)])
        h.processes = [RunningProcess(pid: 42, name: "claude", cwd: live.cwd, startedAt: h.now)]
        let initial = try #require(engine.refresh().sessions.first)
        #expect(initial.sourceSessionID == live.sessionId)
        #expect(initial.state == .working && initial.terminalPID == 42)

        let payload = try JSONSerialization.data(withJSONObject: [
            "session_id": resumed.sessionId, "cwd": resumed.cwd, "hook_event_name": "PermissionRequest",
        ])
        engine.ingest(try #require(HookEvent.from(payload: payload, source: "claude")))

        for refresh in 0...5 {
            let rows = engine.refresh().sessions
            #expect(rows.count == 2, "Refresh \(refresh)")
            let working = try #require(rows.first { $0.sourceSessionID == live.sessionId })
            let approval = try #require(rows.first { $0.sourceSessionID == resumed.sessionId })
            #expect(working.state == .working && working.terminalPID == 42, "Refresh \(refresh)")
            #expect(approval.state == .needsYou(.approval) && approval.terminalPID == nil, "Refresh \(refresh)")
        }

        h.advance(1)
        h.processes.append(RunningProcess(pid: 43, name: "claude", cwd: resumed.cwd, startedAt: h.now))
        let rows = engine.refresh().sessions
        let working = try #require(rows.first { $0.sourceSessionID == live.sessionId })
        let approval = try #require(rows.first { $0.sourceSessionID == resumed.sessionId })
        #expect(working.state == .working && working.terminalPID == 42)
        #expect(approval.state == .needsYou(.approval) && approval.terminalPID == 43)
    }
}
