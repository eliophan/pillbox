import Foundation

/// Selects the default SQLite source or the local paired shell stream.
public final class T3Connection: AgentSource, HidingSessionSource, @unchecked Sendable {
    private let sqlite = T3Source()
    private let lock = NSLock()
    private let root: URL
    private let store: any CredentialStore
    private let transport: any T3HTTPTransport
    private var paired: Bool
    private var task: Task<Void, Never>?
    private var shell = T3Shell()
    private var environmentID: String?
    private var generation = 0

    public init(dataRoot: URL) {
        root = dataRoot; store = KeychainCredentialStore(); transport = T3URLSessionHTTP()
        paired = UserDefaults.standard.bool(forKey: "t3.paired")
        if paired { start() }
    }
    public var usesPairing: Bool { lock.withLock { paired } }
    public func setUsesPairing(_ value: Bool) {
        lock.withLock {
            generation += 1
            paired = value
            shell = T3Shell()
            environmentID = nil
            task?.cancel()
            task = nil
        }
        UserDefaults.standard.set(value, forKey: "t3.paired")
        if value { start() }
    }
    public func pair(code: String) async throws {
        let base = try T3Pairing.localURL(dataRoot: root)
        let id = try await descriptor(base)
        var grant = try await T3Pairing(baseURL: base, transport: transport).exchange(code: code)
        grant.environmentID = id
        try store.saveGrant(grant)
        setUsesPairing(true)
    }
    public func health() -> SourceHealth {
        lock.withLock {
            guard paired else { return sqlite.health() }
            return shell.phase == .live ? .ok : .pairingRequired(.t3)
        }
    }

    public func sessions(in environment: EngineEnvironment) -> [AgentSession] {
        let pairedRows: [AgentSession]? = lock.withLock {
            guard paired else { return nil }
            guard let environmentID else { return [] }
            return shell.sessions(environmentID: environmentID, now: environment.now())
        }
        return pairedRows ?? sqlite.sessions(in: environment)
    }

    /// The paired stream carries only listed threads, so it hides nothing it can name.
    func hiddenSessions() -> Set<SourceSessionIdentity> {
        lock.withLock { paired } ? [] : sqlite.hiddenSessions()
    }

    private func start() {
        lock.withLock {
            guard paired, task == nil else { return }
            let current = generation
            task = Task { [weak self] in await self?.run(generation: current) }
        }
    }

    private func publish(_ shell: T3Shell, environmentID: String?, generation: Int) {
        lock.withLock {
            guard self.generation == generation else { return }
            self.shell = shell
            self.environmentID = environmentID
        }
    }

    private func run(generation: Int) async {
        var reducer = T3Shell()
        while !Task.isCancelled {
            reducer.connect()
            publish(reducer, environmentID: nil, generation: generation)
            do {
                let base = try T3Pairing.localURL(dataRoot: root)
                let id = try await descriptor(base)
                guard let grant = try store.loadGrant(), grant.environmentID == id else { throw T3PairingError.rejected }
                let ticket = try await T3Stream.ticket(base: base, grant: grant, transport: transport)
                try Task.checkCancellation()
                let socket = T3URLSocket(url: try T3Stream.socketURL(base: base, ticket: ticket))
                do {
                    try await T3Stream.consume(socket: socket, shell: &reducer, onUpdate: { [weak self] shell in
                        self?.publish(shell, environmentID: id, generation: generation)
                    })
                } catch {
                    await socket.close()
                    throw error
                }
            } catch {
                reducer.disconnect()
                publish(reducer, environmentID: nil, generation: generation)
            }
            if !Task.isCancelled { try? await Task.sleep(for: .seconds(2)) }
        }
    }

    private func descriptor(_ base: URL) async throws -> String {
        struct Descriptor: Decodable { let environmentId: String; let orchestrationProtocolVersion: Int }
        let (data, response) = try await transport.data(for: URLRequest(url: base.appendingPathComponent(".well-known/t3/environment")))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw T3PairingError.invalidServer }
        let descriptor = try JSONDecoder().decode(Descriptor.self, from: data)
        let expected = try String(contentsOf: root.appendingPathComponent(".t3/userdata/environment-id"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expected.isEmpty, descriptor.environmentId == expected, descriptor.orchestrationProtocolVersion == 2 else { throw T3PairingError.invalidServer }
        return expected
    }
}
