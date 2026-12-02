import Foundation
import Testing
@testable import PillboxEngine

private actor FakeSocket: T3Socket {
    var sent: [String] = []
    var closed = false
    var frames: [String]
    init(_ frames: [String]) { self.frames = frames }
    func send(_ value: String) async throws { sent.append(value) }
    func receive() async throws -> String {
        guard !frames.isEmpty else { throw URLError(.networkConnectionLost) }
        return frames.removeFirst()
    }
    func close() async { closed = true }
}

@Test func reconnectSubscriptionUsesCursor() async throws {
    let socket = FakeSocket([#"{"_tag":"Chunk","requestId":0,"values":[{"kind":"snapshot","snapshot":{"schemaVersion":1,"snapshotSequence":7,"projects":[],"threads":[]}}]}"#])
    var reducer = T3Shell()
    do { try await T3Stream.consume(socket: socket, shell: &reducer) } catch {}
    let next = FakeSocket([])
    do { try await T3Stream.consume(socket: next, shell: &reducer) } catch {}
    let sent = await next.sent
    #expect(sent.first?.contains(#""afterSequence":7"#) == true)
}

@Test func exitFrameClosesStreamAndRetainsCursor() async throws {
    let socket = FakeSocket([#"{"_tag":"Chunk","requestId":0,"values":[{"kind":"snapshot","snapshot":{"schemaVersion":1,"snapshotSequence":7,"projects":[],"threads":[]}}]}"#, #"{"_tag":"Exit","requestId":0,"exit":{"_tag":"Success"}}"#])
    var shell = T3Shell()
    try await T3Stream.consume(socket: socket, shell: &shell)
    #expect(await socket.closed)
    let next = FakeSocket([])
    do { try await T3Stream.consume(socket: next, shell: &shell) } catch {}
    #expect(await next.sent.first?.contains(#""afterSequence":7"#) == true)
}

@Test func exitFrameReportsDisconnectAfterSnapshot() async throws {
    let socket = FakeSocket([#"{"_tag":"Chunk","requestId":0,"values":[{"kind":"snapshot","snapshot":{"schemaVersion":1,"snapshotSequence":7,"projects":[],"threads":[]}}]}"#, #"{"_tag":"Exit","requestId":0,"exit":{"_tag":"Success"}}"#])
    var shell = T3Shell()
    var connected = false
    try await T3Stream.consume(socket: socket, shell: &shell, onDisconnect: { connected = false }, onUpdate: { _ in connected = true })
    #expect(!connected)
}

@Test(arguments: [(false, true), (true, true), (true, false)])
func reconnectReplaysWithoutReplacingRows(metadataFirst: Bool, hasDelta: Bool) async throws {
    let now = Harness.t0
    let updated = Rollout.iso(now)
    let snapshot = #"{"_tag":"Chunk","requestId":0,"values":[{"kind":"snapshot","snapshot":{"schemaVersion":1,"snapshotSequence":7,"projects":[{"id":"p","title":"Before"}],"threads":[{"id":"t","projectId":"p","title":"Task","providerInstanceId":"codex","status":"running","updatedAt":"\#(updated)"},{"id":"unchanged","projectId":"p","title":"Unchanged","providerInstanceId":"codex","status":"running","updatedAt":"\#(updated)"}]}}]}"#
    let exit = #"{"_tag":"Exit","requestId":0,"exit":{"_tag":"Success"}}"#
    let metadata = #"{"_tag":"Chunk","requestId":0,"values":[{"kind":"snapshot","resolvedRepositoryIdentityRoots":["/tmp/p"],"snapshot":{"schemaVersion":1,"snapshotSequence":9,"projects":[{"id":"p","title":"Enriched"}],"threads":[],"archivedThreads":[]}}]}"#
    let delta = #"{"_tag":"Chunk","requestId":0,"values":[{"kind":"thread.updated","sequence":8,"location":"active","thread":{"id":"t","projectId":"p","title":"Task","providerInstanceId":"codex","status":"waiting","updatedAt":"\#(updated)","pendingRuntimeRequest":{"kind":"user_input"}}}]}"#
    let synchronized = #"{"_tag":"Chunk","requestId":0,"values":[{"kind":"synchronized"}]}"#
    var shell = T3Shell()
    #expect(shell.phase == .connecting)
    #expect(shell.sessions(environmentID: "env", now: now).isEmpty)
    var phases: [T3Shell.Phase] = []
    var resumed: [AgentSession] = []
    func observe(_ shell: T3Shell) {
        phases.append(shell.phase)
        let rows = shell.sessions(environmentID: "env", now: now)
        if shell.phase == .live {
            resumed = rows
        } else {
            #expect(rows.isEmpty)
        }
    }

    try await T3Stream.consume(socket: FakeSocket([snapshot, exit]), shell: &shell, onUpdate: observe)
    #expect(phases == [.syncing, .live, .reconnecting])
    #expect(resumed.count == 2)
    #expect(resumed.allSatisfy { $0.state == .working })
    #expect(shell.phase == .reconnecting)

    phases.removeAll()
    let socket = FakeSocket((metadataFirst ? [metadata] : []) + (hasDelta ? [delta] : []) + [synchronized, exit])
    try await T3Stream.consume(socket: socket, shell: &shell, onUpdate: observe)
    #expect(await socket.sent.first?.contains(#""afterSequence":7"#) == true)
    #expect(await socket.sent.first?.contains(#""requestCompletionMarker":true"#) == true)
    #expect(phases == [.syncing] + (metadataFirst ? [.syncing] : []) + (hasDelta ? [.live] : []) + [.live, .reconnecting])
    #expect(resumed.first { $0.id == "t3:t" }?.state == (hasDelta ? .needsYou(.input) : .working))
    #expect(resumed.first { $0.id == "t3:unchanged" }?.project == (metadataFirst ? "Enriched" : "Before"))
    #expect(shell.sessions(environmentID: "env", now: now).isEmpty)
}
