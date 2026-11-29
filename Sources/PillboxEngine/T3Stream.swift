import Foundation

protocol T3Socket: Sendable {
    func send(_ value: String) async throws
    func receive() async throws -> String
    func close() async
}
struct T3URLSocket: T3Socket {
    let task: URLSessionWebSocketTask
    init(url: URL) { task = T3LocalSession.shared.webSocketTask(with: url); task.resume() }
    func send(_ value: String) async throws { try await task.send(.string(value)) }
    func receive() async throws -> String {
        switch try await task.receive() {
        case .string(let value): return value
        case .data(let data):
            guard let value = String(data: data, encoding: .utf8) else { throw T3PairingError.invalidResponse }
            return value
        @unknown default: throw T3PairingError.invalidResponse
        }
    }
    func close() async { task.cancel(with: .goingAway, reason: nil) }
}
enum T3Stream {
    static func consume(socket: any T3Socket, shell: inout T3Shell, onDisconnect: () -> Void = {}, onUpdate: (T3Shell) -> Void = { _ in }) async throws {
        defer {
            if shell.phase != .reconnecting {
                shell.disconnect()
                onUpdate(shell)
            }
            onDisconnect()
        }
        var payload: [String: Any] = ["requestCompletionMarker": true]
        if let cursor = shell.sequence { payload["afterSequence"] = cursor }
        let request: [String: Any] = ["_tag": "Request", "id": 0, "tag": "orchestration.subscribeShell", "payload": payload, "headers": []]
        let data = try JSONSerialization.data(withJSONObject: request, options: [.sortedKeys])
        try await socket.send(String(decoding: data, as: UTF8.self))
        shell.sync()
        onUpdate(shell)
        while true {
            try Task.checkCancellation()
            try shell.apply(await socket.receive())
            onUpdate(shell)
            if shell.phase == .reconnecting {
                await socket.close()
                return
            }
        }
    }
    static func socketURL(base: URL, ticket: String) throws -> URL {
        guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw T3PairingError.invalidServer }
        parts.scheme = "ws"; parts.path = "/ws"
        parts.queryItems = [URLQueryItem(name: "orchestrationProtocol", value: "2"), URLQueryItem(name: "wsTicket", value: ticket)]
        guard let url = parts.url else { throw T3PairingError.invalidServer }
        return url
    }
    static func ticket(base: URL, grant: T3Grant, transport: any T3HTTPTransport) async throws -> String {
        guard grant.expiresAt > Date() else { throw T3PairingError.rejected }
        var request = URLRequest(url: base.appendingPathComponent("api/auth/websocket-ticket/rpc"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(grant.token)", forHTTPHeaderField: "Authorization")
        var (data, response) = try await transport.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 404 {
            request.url = base.appendingPathComponent("api/auth/websocket-ticket")
            (data, response) = try await transport.data(for: request)
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw T3PairingError.rejected }
        struct Ticket: Decodable { let ticket: String; let expiresAt: String }
        let ticket = try JSONDecoder().decode(Ticket.self, from: data)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard !ticket.ticket.isEmpty, let expires = formatter.date(from: ticket.expiresAt) ?? ISO8601DateFormatter().date(from: ticket.expiresAt), expires > Date() else { throw T3PairingError.invalidResponse }
        return ticket.ticket
    }
}
