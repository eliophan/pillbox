import Foundation

/// Polls the registered OpenCode 2 service without starting or changing it.
final class OpenCodeRequests: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    struct Registration: Decodable, Equatable, Sendable {
        let url: URL
        let pid: Int32
        let password: String?

        var isLocal: Bool {
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            return parts?.scheme == "http" && ["127.0.0.1", "::1", "[::1]"].contains(parts?.host ?? "")
                && parts?.port.map { (1...65535).contains($0) } == true
                && parts?.user == nil && parts?.password == nil
                && parts?.query == nil && parts?.fragment == nil
                && (parts?.path == "" || parts?.path == "/")
        }
    }

    struct Snapshot: Sendable {
        let observedAt: Date
        let active: Set<String>
        let needs: [String: NeedKind]
    }

    private struct Cache {
        let registration: Registration
        let received: Date
        let snapshot: Snapshot
    }

    private let lock = NSLock()
    private var inFlight = false
    private var cache: Cache?

    func update(stateDirectory: URL, processes: [RunningProcess]) -> Snapshot? {
        let file = stateDirectory.appendingPathComponent("service.json")
        let attributes = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard attributes?.isRegularFile == true, attributes?.isSymbolicLink == false,
              let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let bytes = try? handle.read(upToCount: 8193), bytes.count <= 8192,
              let registration = try? JSONDecoder().decode(Registration.self, from: bytes), registration.isLocal,
              processes.contains(where: {
                  $0.pid == registration.pid && ["opencode", "opencode-cli"].contains($0.name)
                      && $0.arguments.dropFirst().contains("serve") && $0.arguments.contains("--service")
              }) else { return nil }

        return lock.withLock {
            if !inFlight {
                inFlight = true
                Task.detached(priority: .utility) { [self] in
                    let snapshot = await load(registration)
                    lock.withLock {
                        cache = snapshot.map { Cache(registration: registration, received: Date(), snapshot: $0) }
                        inFlight = false
                    }
                }
            }
            guard let cache, cache.registration == registration, Date().timeIntervalSince(cache.received) < 5 else { return nil }
            return cache.snapshot
        }
    }

    private func load(_ registration: Registration) async -> Snapshot? {
        struct Info: Decodable, Sendable { let pid: Int32 }
        struct Envelope<Value: Decodable & Sendable>: Decodable, Sendable { let data: Value }
        struct Active: Decodable, Sendable { let type: String }
        struct Permission: Decodable, Sendable { let id: String }
        struct Form: Decodable, Sendable { let id: String }

        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 1.5
        config.timeoutIntervalForResource = 2
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        @Sendable func get<Value: Decodable & Sendable>(_ path: String, type: Value.Type) async -> Value? {
            guard let url = URL(string: path, relativeTo: registration.url) else { return nil }
            var request = URLRequest(url: url)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            if let password = registration.password {
                let credentials = Data(("opencode:" + password).utf8).base64EncodedString()
                request.setValue("Basic " + credentials, forHTTPHeaderField: "Authorization")
            }
            guard let (data, response) = try? await session.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try? JSONDecoder().decode(Value.self, from: data)
        }

        guard await get("/api/info", type: Info.self)?.pid == registration.pid else { return nil }
        let observedAt = Date()
        guard let response = await get("/api/session/active", type: Envelope<[String: Active]>.self) else { return nil }

        let active = Set(response.data.compactMap { $0.value.type == "running" ? $0.key : nil })
        let needs = await withTaskGroup(of: (String, NeedKind?).self) { group in
            for id in active.sorted().prefix(12) where id.hasPrefix("ses_") && id.utf8.allSatisfy({
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95
            }) {
                group.addTask {
                    async let permissions = get("/api/session/\(id)/permission", type: Envelope<[Permission]>.self)
                    async let forms = get("/api/session/\(id)/form", type: Envelope<[Form]>.self)
                    let (pending, questions) = await (permissions, forms)
                    if pending?.data.isEmpty == false { return (id, .approval) }
                    if questions?.data.isEmpty == false { return (id, .input) }
                    return (id, nil)
                }
            }
            var result: [String: NeedKind] = [:]
            for await (id, need) in group { result[id] = need }
            return result
        }
        return Snapshot(observedAt: observedAt, active: active, needs: needs)
    }

    // Never forward the local service credential across a redirect.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
