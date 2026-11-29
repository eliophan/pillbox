import Foundation
import Testing
@testable import PillboxEngine

struct T3ShellTests {
    @Test func snapshotMatchesSQLite() throws {
        let t3 = T3Harness()
        t3.thread("t", title: "Task", provider: "codex")
        t3.run("t", status: "running", requested: -600)
        t3.request("t", kind: "user_input")
        let frame = #"{"_tag":"Chunk","requestId":0,"values":[{"kind":"snapshot","snapshot":{"schemaVersion":1,"snapshotSequence":7,"projects":[{"id":"p1","title":"atlas"}],"threads":[{"id":"t","projectId":"p1","title":"Task","providerInstanceId":"codex","status":"running","updatedAt":"\#(t3.iso(-60))","activityRunStartedAt":"\#(t3.iso(-600))","pendingRuntimeRequest":{"kind":"user_input"}}]}}]}"#
        var shell = T3Shell()
        try shell.apply(frame)
        #expect(shell.sessions(environmentID: t3.environmentID, now: t3.harness.now) == t3.engine().refresh().sessions)
    }
    @Test func snapshotAndDeltaMapSessions() throws {
        var shell = T3Shell()
        try shell.apply(#"{"_tag":"Chunk","requestId":0,"values":[{"kind":"snapshot","snapshot":{"schemaVersion":1,"snapshotSequence":7,"projects":[{"id":"p","title":"Project"}],"threads":[{"id":"t","projectId":"p","title":"Task","providerInstanceId":"codex","status":"running","updatedAt":"2026-01-01T00:00:00Z","pendingRuntimeRequest":null}],"archivedThreads":[]}}]}"#)
        let now = ISO8601DateFormatter().date(from: "2026-01-01T00:01:00Z")!
        #expect(shell.sessions(environmentID: "env", now: now).first?.state == .working)
        try shell.apply(#"{"_tag":"Chunk","requestId":0,"values":[{"kind":"thread.updated","sequence":8,"location":"active","thread":{"id":"t","projectId":"p","title":"Task","providerInstanceId":"codex","status":"waiting","updatedAt":"2026-01-01T00:00:30Z","pendingRuntimeRequest":{"kind":"user_input"}}}]}"#)
        #expect(shell.sessions(environmentID: "env", now: now).first?.state == .needsYou(.input))
        #expect(shell.sequence == 8)
        try shell.apply(#"{"_tag":"Chunk","requestId":0,"values":[{"kind":"thread.removed","sequence":9,"location":"active","threadId":"t"}]}"#)
        #expect(shell.sessions(environmentID: "env", now: now).isEmpty)
    }
}
