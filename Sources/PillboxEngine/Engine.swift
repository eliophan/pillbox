import Foundation

/// A process seen by the process scan. `cwd` is nil when it cannot be read.
public struct RunningProcess: Sendable, Hashable {
    public var pid: Int32
    public var name: String
    public var cwd: String?
    public var ppid: Int32?
    public var arguments: [String]
    public var startedAt: Date?

    public init(pid: Int32, name: String, cwd: String?, ppid: Int32? = nil, arguments: [String] = [], startedAt: Date? = nil) {
        self.startedAt = startedAt
        self.ppid = ppid
        self.arguments = arguments
        self.pid = pid
        self.name = name
        self.cwd = cwd
    }
}

/// Everything the engine touches outside itself, injected so tests are hermetic.
public struct EngineEnvironment: Sendable {
    /// Replaces the home directory: sources read `<dataRoot>/.codex`, `<dataRoot>/.claude`, and so on.
    public var dataRoot: URL
    public var processes: @Sendable () -> [RunningProcess]
    var boundLiveSessionIDs: Set<String> = []
    public var now: @Sendable () -> Date
    /// True under Focus / Do Not Disturb or when a full screen app is frontmost. Only the pill changes then.
    public var suppressExpansion: @Sendable () -> Bool

    public init(
        dataRoot: URL,
        processes: @escaping @Sendable () -> [RunningProcess],
        now: @escaping @Sendable () -> Date = { Date() },
        suppressExpansion: @escaping @Sendable () -> Bool = { false }
    ) {
        self.dataRoot = dataRoot
        self.processes = processes
        self.now = now
        self.suppressExpansion = suppressExpansion
    }
}

/// An adapter for one agent product. Sources are read-only and emit raw sessions.
/// They may report `.ended`; the engine applies the hide rule.
public protocol AgentSource: Sendable {
    func sessions(in environment: EngineEnvironment) -> [AgentSession]
    /// Whether the last `sessions(in:)` call could read the source. Sources that cannot go wrong return `.ok`.
    func health() -> SourceHealth
}

/// A source whose app hides some sessions that other sources also read from disk.
protocol HidingSessionSource {
    /// Provider sessions the last read found behind hidden entries.
    func hiddenSessions() -> Set<SourceSessionIdentity>
}

public enum SourceHealth: Sendable, Hashable {
    case ok
    /// The source's data format is not one this build understands, so it reports nothing rather than guess.
    /// The panel shows a pairing row for the product.
    case pairingRequired(Product)
}

extension AgentSource {
    public func health() -> SourceHealth { .ok }
}

/// What the pill shows.
public enum PillState: Sendable, Hashable {
    case idle
    case working(count: Int, products: [Product])
    /// Every active session is waiting on its own delegates or subagents.
    case waiting(count: Int, products: [Product])
    /// The first session that needs the user, and how many more wait.
    case needsYou(AgentSession, more: Int)
    /// A session just finished. Shown for about 4 seconds.
    case done(AgentSession, more: Int)
}

/// Everything a `Presenter` needs to draw one frame.
public struct Snapshot: Sendable, Hashable {
    /// Every session the engine tracks, including done and ended ones.
    public var sessions: [AgentSession]
    /// What the pill and panel show, like Live Activities: working, waiting and needs-you sessions, and a
    /// done one only while its Done flash lasts. Ended sessions and those whose app has quit are gone.
    public var activities: [AgentSession] = []
    public var pill: PillState
    /// Present while the engine wants the panel open on its own with an event card.
    public var expand: ExpandRequest?
    public var generatedAt: Date
    /// Products whose source could not be read safely and wait for pairing.
    public var pairingRequired: [Product] = []

    public static let empty = Snapshot(sessions: [], pill: .idle, expand: nil, generatedAt: .distantPast)
}

/// Draws snapshots. The AppKit implementation lives in the app target; keeping it behind this
/// seam lets a Live Activity presenter replace it without touching the engine.
@MainActor
public protocol Presenter: AnyObject {
    func present(_ snapshot: Snapshot)
}

public final class Engine: @unchecked Sendable {
    /// Ended sessions disappear this long after their end is observed.
    public static let hideEndedAfter: TimeInterval = 10 * 60
    public static let appInactivityEnd: TimeInterval = 30 * 60

    private let sources: [any AgentSource]
    private let environment: EngineEnvironment
    private let lock = NSLock()
    private let refreshLock = NSLock()
    private var policy = PresentationPolicy()
    private var reconciliation = SessionReconciliation()
    private var acknowledged = DoneAcknowledgements()
    private var pendingHooks: [SourceSessionIdentity: HookObservation] = [:]

    public init(sources: [any AgentSource], environment: EngineEnvironment) {
        self.sources = sources
        self.environment = environment
    }

    public func refresh() -> Snapshot {
        refreshLock.lock()
        defer { refreshLock.unlock() }
        let now = environment.now()
        var pairing: [Product] = []
        let processes = environment.processes()
        var processSnapshot = SessionProcesses(processes)
        let previous = lock.withLock { reconciliation }
        var refreshEnvironment = environment
        refreshEnvironment.now = { now }
        refreshEnvironment.processes = { processes }
        refreshEnvironment.boundLiveSessionIDs = Set(previous.records.values.compactMap { record in
            guard let process = record.boundProcess, processSnapshot.liveBinding(for: process) != nil else { return nil }
            return record.observation.id
        })
        var olderFiles: [OlderSessionFile] = []
        let terminalProducts = processSnapshot.terminalProducts
        let raw = sources.flatMap { source in
            let sessions: [AgentSession]
            if let source = source as? any FileSessionSource {
                let observations = source.observations(in: refreshEnvironment, terminalProducts: terminalProducts)
                sessions = observations.rows
                olderFiles.append(contentsOf: observations.olderFiles)
            } else {
                sessions = source.sessions(in: refreshEnvironment)
            }
            if case .pairingRequired(let product) = source.health() { pairing.append(product) }
            return sessions
        }
        for case let source as any HidingSessionSource in sources {
            processSnapshot.hidden.formUnion(source.hiddenSessions())
        }
        let suppressed = environment.suppressExpansion()
        let hooks = lock.withLock {
            let hooks = pendingHooks
            pendingHooks.removeAll()
            return hooks
        }
        var next = reconcile(previous, sourceObservations: raw, hooks: hooks, processSnapshot: processSnapshot, now: now)
        processSnapshot.recoverUnboundSessions(in: &next, from: olderFiles, now: now)

        lock.lock()
        defer { lock.unlock() }
        reconciliation = next
        let visible = acknowledged.visibleSessions(in: next.records).sorted(by: Self.order)
        // An ended session, or one whose app has quit, is gone at once, like a Live Activity.
        let current = visible.filter { $0.state != .ended && processSnapshot.hostIsRunning(for: $0) }
        let presentation = policy.update(sessions: current, now: now, suppressExpansion: suppressed)
        return Snapshot(sessions: visible, activities: presentation.sessions, pill: presentation.pill, expand: presentation.expand, generatedAt: now, pairingRequired: pairing)
    }

    public func acknowledgeDone(_ id: String) {
        lock.lock()
        defer { lock.unlock() }
        if let record = reconciliation.records[id] { acknowledged.acknowledge(record) }
    }

    public func ingest(_ event: HookEvent) {
        guard event.version == 1, event.state != nil, !event.source.isEmpty, !event.sessionId.isEmpty else { return }
        lock.withLock {
            let observation = HookObservation(event: event, received: environment.now())
            if event.event == "permissionNotification",
               let pending = pendingHooks[observation.identity], pending.event.event == "approval",
               pending.permissionKey == observation.permissionKey { return }
            pendingHooks[observation.identity] = observation
        }
    }

    /// The user opened the panel by clicking the pill or closed it.
    public func setPanelPinned(_ pinned: Bool) {
        lock.lock()
        defer { lock.unlock() }
        policy.setPinned(pinned)
    }

    /// Needs-you first, then working, done, ended; newest activity first within each.
    static func order(_ a: AgentSession, _ b: AgentSession) -> Bool {
        if a.state.rank != b.state.rank { return a.state.rank < b.state.rank }
        if a.changed != b.changed { return a.changed > b.changed }
        return a.id < b.id
    }

    static func workingPill(for sessions: [AgentSession]) -> PillState {
        let active = sessions.filter { $0.state == .working || $0.state == .waiting }
        guard !active.isEmpty else { return .idle }
        let products = Product.ordered(active.map(\.product))
        if active.allSatisfy({ $0.state == .waiting }) { return .waiting(count: active.count, products: products) }
        return .working(count: active.count, products: products)
    }
}

extension SessionState {
    fileprivate var rank: Int {
        switch self {
        case .needsYou: 0
        case .working: 1
        case .waiting: 2
        case .done: 3
        case .ended: 4
        }
    }
}
