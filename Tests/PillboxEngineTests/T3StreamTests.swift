import Foundation
import Testing
@testable import PillboxEngine

private actor FakeSocket: T3Socket {
    var sent: [String] = []
    var frames: [String]
    init(_ frames: [String]) { self.frames = frames }
    func send(_ value: String) async throws { sent.append(value) }
    func receive() async throws -> String {
        guard !frames.isEmpty else { throw URLError(.networkConnectionLost) }
        return frames.removeFirst()
    }
    func close() async {}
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
