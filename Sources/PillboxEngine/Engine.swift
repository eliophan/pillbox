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
    private let refreshLock = NSLock()
    private var policy = PresentationPolicy()
    private var endedAt: [String: Date] = [:]
    private var acknowledged: [String: Date] = [:]
    private var currentDone: [String: Date] = [:]
    private var hooks: [String: (HookEvent, Date)] = [:]
    private var bindings: [String: (AgentSession, RunningProcess)] = [:]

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
        var refreshEnvironment = environment
        refreshEnvironment.processes = { processes }
        let raw = sources
            .flatMap { source in
                let sessions = source.sessions(in: refreshEnvironment)
                if case .pairingRequired(let product) = source.health() { pairing.append(product) }
                return sessions
            }
        let suppressed = environment.suppressExpansion()
        lock.lock()
        defer { lock.unlock() }
        var attributedProcesses = processes
        var candidates = raw
        let rawIDs = Set(raw.map(\.id))
        for (id, (session, previous)) in bindings {
            guard let process = processes.first(where: { $0.pid == previous.pid && $0.name == previous.name && $0.startedAt == previous.startedAt }),
                  let cwd = session.sourceCwd else { continue }
            if !rawIDs.contains(id) { candidates.append(session) }
            if process.cwd != cwd {
                attributedProcesses.removeAll { $0.pid == process.pid }
                var remembered = process
                remembered.cwd = cwd
                attributedProcesses.append(remembered)
            }
        }
        let bound = candidates.map { session in
            var session = session
            if let event = hooks.values.map(\.0).first(where: { event in
                event.source == (session.provider?.rawValue ?? session.product.rawValue)
                    && (session.sourceSessionID == event.sessionId || session.id == event.sessionId)
            }) { session.terminalPID = event.pid }
            else if let binding = bindings[session.id], attributedProcesses.contains(where: { $0.pid == binding.1.pid && $0.name == binding.1.name && $0.startedAt == binding.1.startedAt }) {
                session.terminalPID = binding.1.pid
            }
            return session
        }
        var sessions = Self.attribute(bound, processes: attributedProcesses, now: now)
        sessions.removeAll { session in
            guard let activity = session.lastFileActivity, now.timeIntervalSince(activity) > 24 * 3600 else { return false }
            return session.host == .terminal && (session.terminalPID == nil || session.state == .ended)
        }
        bindings = Dictionary(sessions.compactMap { session in
            guard session.host == .terminal, session.state != .ended, let pid = session.terminalPID,
                  let process = processes.first(where: { $0.pid == pid }) else { return nil }
            return (session.id, (session, process))
        }, uniquingKeysWith: { _, last in last })
        for (key, (event, received)) in hooks {
            guard let state = event.state else { continue }
            if let index = sessions.firstIndex(where: { session in
                let provider = session.provider?.rawValue ?? session.product.rawValue
                guard provider == event.source else { return false }
                if let id = session.sourceSessionID { return id == event.sessionId }
                return session.id == event.sessionId || session.id.hasSuffix("/\(event.sessionId).jsonl")
                    || session.id.hasSuffix("-\(event.sessionId).jsonl")
            }) {
                // A newer passive observation supersedes a hook; retain metadata from the source.
                if sessions[index].jumpTarget != nil && sessions[index].host == .t3
                    || sessions[index].state == .ended || sessions[index].changed > received {
                    hooks.removeValue(forKey: key)
                    continue
                }
                sessions[index].state = state
                sessions[index].changed = received
            } else {
                let product = Product(rawValue: event.source) ?? .other(event.source)
                var row = AgentSession(
                    id: event.source + ":hook:" + event.sessionId, product: product, host: .terminal,
                    project: URL(fileURLWithPath: event.cwd).lastPathComponent,
                    title: event.title, state: state, started: received, changed: received,
                    sourceSessionID: event.sessionId, sourceCwd: event.cwd
                )
                let live = processes.contains { process in
                    guard process.name == event.source else { return false }
                    return event.pid.map { process.pid == $0 } ?? (process.cwd == event.cwd)
                }
                if Provider(rawValue: event.source) == nil && event.pid == nil {
                    if now.timeIntervalSince(received) >= Self.appInactivityEnd { row.state = .ended }
                } else if !live { row.state = .ended }
                row.terminalPID = event.pid
                sessions += Self.attribute([row], processes: processes, now: now)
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
        let presentation = policy.update(sessions: visible, now: now, suppressExpansion: suppressed)
        return Snapshot(sessions: visible, pill: presentation.pill, expand: presentation.expand, generatedAt: now, pairingRequired: pairing)
    }

    public func acknowledgeDone(_ id: String) {
        lock.lock()
        defer { lock.unlock() }
        if let changed = currentDone[id] { acknowledged[id] = changed }
    }

    public func ingest(_ event: HookEvent) {
        guard event.version == 1, event.state != nil, !event.source.isEmpty, !event.sessionId.isEmpty else { return }
        lock.withLock { hooks[event.source + ":" + event.sessionId] = (event, environment.now()) }

    }

    private static func attribute(_ sessions: [AgentSession], processes: [RunningProcess], now: Date) -> [AgentSession] {
        struct Identity: Hashable {
            let provider: Provider
            let id: String
        }
        struct TerminalLocation: Hashable {
            let provider: Provider
            let cwd: String
        }

        let t3AppNames: Set<String> = ["T3 Code", "T3 Code (Nightly)", "T3 Code (Dev)"]
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        func descendsFromT3(_ process: RunningProcess) -> Bool {
            var parent = process.ppid
            var seen: Set<Int32> = []
            while let pid = parent, seen.insert(pid).inserted, let p = byPID[pid] {
                if t3AppNames.contains(p.name) { return true }
                parent = p.ppid
            }
            return false
        }

        var t3Processes: Set<Identity> = []
        var terminalPIDs: [TerminalLocation: [RunningProcess]] = [:]
        for process in processes {
            guard let provider = Provider(rawValue: process.name) else { continue }
            if descendsFromT3(process) {
                let args = process.arguments.dropFirst().prefix { $0 != "--" }
                for index in args.indices {
                    let flag = args[index].split(separator: "=", maxSplits: 1)
                    guard flag.first == "--session-id" || flag.first == "--resume" else { continue }
                    let next = args.index(after: index)
                    if flag.count == 2 {
                        t3Processes.insert(Identity(provider: provider, id: String(flag[1])))
                    } else if next < args.endIndex {
                        t3Processes.insert(Identity(provider: provider, id: args[next]))
                    }
                }
            } else if let cwd = process.cwd {
                terminalPIDs[TerminalLocation(provider: provider, cwd: cwd), default: []].append(process)
            }
        }

        let owned = Set(sessions.compactMap { session -> Identity? in
            guard session.product == .t3, let provider = session.provider, let id = session.sourceSessionID else { return nil }
            return Identity(provider: provider, id: id)
        })
        var rows: [AgentSession] = []
        var terminals: [TerminalLocation: [Int]] = [:]
        for var session in sessions {
            guard let provider = Provider(rawValue: session.product.rawValue), let cwd = session.sourceCwd else {
                rows.append(session)
                continue
            }

            let identity = session.sourceSessionID.map { Identity(provider: provider, id: $0) }
            let hasT3Process = identity.map(t3Processes.contains) ?? false
            switch (provider, session.sourceMarker) {
            case (.claude, "claude-desktop"), (.codex, "Codex Desktop"):
                session.host = .app
            case (.claude, "t3-code"), (.codex, "T3 Code"):
                session.host = .t3
            default:
                session.host = hasT3Process ? .t3 : .terminal
            }
            if session.host != .app, identity.map(owned.contains) == true { continue }

            switch session.host {
            case .terminal:
                if session.lastFileActivity != nil {
                    terminals[TerminalLocation(provider: provider, cwd: cwd), default: []].append(rows.count)
                }
            case .t3:
                session.product = .t3
                session.provider = provider
                if !hasT3Process, let activity = session.lastFileActivity,
                   now.timeIntervalSince(activity) >= Self.appInactivityEnd {
                    session.state = .ended
                    session.changed = activity.addingTimeInterval(Self.appInactivityEnd)
                }
            case .app:
                break
            }
            rows.append(session)
        }

        // A cwd supplies a liveness estimate for terminal rows after their hosts are settled.
        for (location, indices) in terminals {
            var available = terminalPIDs[location, default: []]
            for index in indices where rows[index].terminalPID != nil {
                if let pid = rows[index].terminalPID {
                    if let match = available.firstIndex(where: { $0.pid == pid }) { available.remove(at: match) }
                    else { rows[index].state = .ended }
                }
            }
            var remaining = indices.filter { rows[$0].terminalPID == nil }
            while !remaining.isEmpty && !available.isEmpty {
                let pairs = remaining.flatMap { index in available.indices.map { (index, $0) } }
                let best = pairs.min { a, b in
                    let da = available[a.1].startedAt.map { abs($0.timeIntervalSince(rows[a.0].started)) } ?? .greatestFiniteMagnitude
                    let db = available[b.1].startedAt.map { abs($0.timeIntervalSince(rows[b.0].started)) } ?? .greatestFiniteMagnitude
                    if da != db { return da < db }
                    if rows[a.0].id != rows[b.0].id { return rows[a.0].id < rows[b.0].id }
                    return available[a.1].pid < available[b.1].pid
                }!
                rows[best.0].terminalPID = available.remove(at: best.1).pid
                remaining.removeAll { $0 == best.0 }
            }
            for index in remaining { rows[index].state = .ended }
        }
        return rows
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
        let products = Product.ordered(working.map(\.product))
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
