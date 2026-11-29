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
