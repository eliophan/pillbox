import Foundation

/// A process seen by the process scan. `cwd` is nil when it cannot be read.
public struct RunningProcess: Sendable, Hashable {
    public var pid: Int32
    public var name: String
    public var cwd: String?

    public init(pid: Int32, name: String, cwd: String?) {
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
    /// The first session that needs the user, and how many more wait.
    case needsYou(AgentSession, more: Int)
    /// A session just finished. Shown for about 4 seconds.
    case done(AgentSession, more: Int)
}

/// Everything a `Presenter` needs to draw one frame.
public struct Snapshot: Sendable, Hashable {
    public var sessions: [AgentSession]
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
    private var policy = PresentationPolicy()
    private var endedAt: [String: Date] = [:]
    private var acknowledged: [String: Date] = [:]
    private var currentDone: [String: Date] = [:]
    private var hooks: [String: (HookEvent, Date)] = [:]

    public init(sources: [any AgentSource], environment: EngineEnvironment) {
        self.sources = sources
        self.environment = environment
    }

    public func refresh() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        let now = environment.now()
        var pairing: [Product] = []
        var sessions = sources
            .flatMap { source in
                let sessions = source.sessions(in: environment)
                if case .pairingRequired(let product) = source.health() { pairing.append(product) }
                return sessions
            }
        for (key, (event, received)) in hooks {
            guard let state = event.state else { continue }
            if let index = sessions.firstIndex(where: { session in
                session.product.rawValue == event.source && (session.id == event.sessionId || session.id.hasSuffix("/\(event.sessionId).jsonl") || session.id.hasSuffix("-\(event.sessionId).jsonl"))
            }) {
                // A newer passive observation supersedes a hook; retain metadata from the source.
                if sessions[index].state == .ended || sessions[index].changed > received { hooks.removeValue(forKey: key); continue }
                sessions[index].state = state
                sessions[index].changed = received
            } else if let product = Product(rawValue: event.source) {
                sessions.append(AgentSession(id: event.source + ":hook:" + event.sessionId, product: product, host: .terminal, project: URL(fileURLWithPath: event.cwd).lastPathComponent, title: event.title ?? product.displayName + " session", state: state, started: received, changed: received))
            }
        }
        let visible = sessions
            .compactMap { session -> AgentSession? in
                var session = session
                if session.host == .app, let activity = session.lastFileActivity,
                   now.timeIntervalSince(activity) >= Self.appInactivityEnd {
                    session.state = .ended
                    session.changed = activity.addingTimeInterval(Self.appInactivityEnd)
                }
                if session.state == .done, acknowledged[session.id] == session.changed { return nil }
                if session.state != .done { acknowledged.removeValue(forKey: session.id) }
                if session.state == .ended {
                    if session.host == .terminal {
                        let end = endedAt[session.id] ?? now
                        endedAt[session.id] = end
                        session.changed = end
                    }
                    guard now.timeIntervalSince(session.changed) < Self.hideEndedAfter else { return nil }
                } else {
                    endedAt.removeValue(forKey: session.id)
                }
                return session

            }
            .sorted(by: Self.order)
        currentDone = Dictionary(visible.filter { $0.state == .done }.map { ($0.id, $0.changed) }, uniquingKeysWith: { _, last in last })
        let presentation = policy.update(sessions: visible, now: now, suppressExpansion: environment.suppressExpansion())
        return Snapshot(sessions: visible, pill: presentation.pill, expand: presentation.expand, generatedAt: now, pairingRequired: pairing)
    }

    public func acknowledgeDone(_ id: String) {
        lock.lock()
        defer { lock.unlock() }
        if let changed = currentDone[id] { acknowledged[id] = changed }
    }

    public func ingest(_ event: HookEvent) {
        guard event.version == 1, event.state != nil, ["claude", "codex"].contains(event.source), !event.sessionId.isEmpty else { return }
        lock.withLock { hooks[event.source + ":" + event.sessionId] = (event, environment.now()) }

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
        let working = sessions.filter { $0.state == .working }
        guard !working.isEmpty else { return .idle }
        let products = Product.allCases.filter { p in working.contains { $0.product == p } }
        return .working(count: working.count, products: products)
    }
}

extension SessionState {
    fileprivate var rank: Int {
        switch self {
        case .needsYou: 0
        case .working: 1
        case .done: 2
        case .ended: 3
        }
    }
}
