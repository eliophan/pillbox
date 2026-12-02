import Foundation

struct SourceSessionIdentity: Hashable {
    let source: String
    let id: String

    init(source: String, id: String) {
        self.source = source
        self.id = id
    }

    init(_ session: AgentSession) {
        let source = session.provider?.rawValue ?? session.product.rawValue
        let id = session.sourceSessionID ?? session.id
        self.init(source: source, id: id)
    }
}

struct PermissionRequestKey: Hashable {
    let session: SourceSessionIdentity
    let agentID: String?
}

struct HookObservation {
    let event: HookEvent
    let received: Date

    var identity: SourceSessionIdentity { SourceSessionIdentity(source: event.source, id: event.sessionId) }
    var rowID: String { event.source + ":hook:" + event.sessionId }
    var permissionKey: PermissionRequestKey { PermissionRequestKey(session: identity, agentID: event.agentID) }

    func followingResume(in row: AgentSession) -> Date? {
        guard let agentID = event.agentID, event.state?.isNeedsYou == true, row.state != .done else {
            return row.turnEventAt
        }
        return row.subagentProgress[agentID]?.resumedAt
    }

    func openTool(in row: AgentSession) -> Date? {
        if let agentID = event.agentID { return row.subagentProgress[agentID]?.openToolAt }
        return row.openToolAt
    }

    func matches(_ session: AgentSession) -> Bool {
        let key = SourceSessionIdentity(session)
        guard key.source == event.source else { return false }
        if key == identity { return true }
        return session.sourceSessionID == nil && (
            session.id.hasSuffix("/\(event.sessionId).jsonl") || session.id.hasSuffix("-\(event.sessionId).jsonl")
        )
    }

    func row(started: Date) -> AgentSession {
        AgentSession(
            id: rowID, product: Product(rawValue: event.source) ?? .other(event.source), host: .terminal,
            project: event.cwd.isEmpty ? nil : URL(fileURLWithPath: event.cwd).lastPathComponent, title: event.title,
            state: event.state ?? .working, started: started, changed: received,
            sourceSessionID: event.sessionId, sourceCwd: event.cwd
        )
    }
}

struct SessionRecord {
    enum Phase: Equatable {
        case active, done, ended(at: Date)

        var endedAt: Date? {
            if case .ended(let at) = self { return at }
            return nil
        }
    }

    let observation: AgentSession
    let phase: Phase
    let lastBoundProcess: RunningProcess?
    let lastActivity: Date
    let hook: HookObservation?
    let reopenedByHook: Bool

    var boundProcess: RunningProcess? { phase.endedAt == nil ? lastBoundProcess : nil }
    var boundPid: Int32? { boundProcess?.pid }

    var session: AgentSession {
        var row = observation
        if let at = phase.endedAt {
            row.state = .ended
            row.changed = at
        }
        row.terminalPID = phase.endedAt == nil ? (boundPid ?? observation.terminalPID) : nil
        return row
    }
}

struct SessionReconciliation {
    var records: [String: SessionRecord] = [:]
    var evictedFiles: [SourceSessionIdentity: Date] = [:]
    var recentPermissions: [PermissionRequestKey: Date] = [:]
    fileprivate var observations: [String: ReconcileObservation] = [:]

    func admitsFile(_ identity: SourceSessionIdentity, modified: Date) -> Bool {
        evictedFiles[identity].map { modified > $0 } ?? true
    }
}

struct DoneAcknowledgements {
    private var changes: [String: Date] = [:]

    mutating func acknowledge(_ record: SessionRecord) {
        guard record.phase == .done else { return }
        let row = record.observation
        changes[row.id] = max(row.changed, changes[row.id] ?? row.changed)
    }

    mutating func visibleSessions(in records: [String: SessionRecord]) -> [AgentSession] {
        changes = changes.filter { id, changed in
            records[id].map { $0.observation.changed <= changed } ?? true
        }
        return records.values.compactMap { record in
            if record.phase == .done, changes[record.observation.id] != nil { return nil }
            return record.session
        }
    }
}

/// An out-of-window file. Reading its cwd is cheaper than parsing the session.
struct OlderSessionFile {
    let id: String
    let product: Product
    let sourceID: String
    let modified: Date
    let location: () -> (cwd: String, marker: String)?
    let load: () -> AgentSession?

    var identity: SourceSessionIdentity { SourceSessionIdentity(source: product.rawValue, id: sourceID) }
}

protocol FileSessionSource: AgentSource {
    func observations(in environment: EngineEnvironment, terminalProducts: Set<String>)
        -> (rows: [AgentSession], olderFiles: [OlderSessionFile])
}

func reconcile(
    _ previous: SessionReconciliation,
    sourceObservations: [AgentSession],
    hooks pendingHooks: [SourceSessionIdentity: HookObservation],
    processSnapshot processes: SessionProcesses,
    now: Date
) -> SessionReconciliation {
    var next = previous
    let records = previous.records.filter { _, record in
        guard let endedAt = record.phase.endedAt, now.timeIntervalSince(endedAt) >= Engine.hideEndedAfter else {
            return true
        }
        if let modified = record.observation.lastFileActivity {
            let identity = SourceSessionIdentity(record.observation)
            next.evictedFiles[identity] = max(modified, next.evictedFiles[identity] ?? modified)
        }
        return false
    }
    var rows = sourceObservations.filter { row in
        guard let modified = row.lastFileActivity else { return true }
        return next.admitsFile(SourceSessionIdentity(row), modified: modified)
    }
    let observedIDs = Set(rows.map(\.id))
    var hooks = pendingHooks
    // Claude documents a delay of about six seconds for permission notifications.
    // Keep a short overlap for duplicate delivery while preserving standalone notifications.
    next.recentPermissions = previous.recentPermissions.filter { now.timeIntervalSince($0.value) <= 12 }
    for hook in pendingHooks.values where hook.event.source == "claude" && hook.event.event == "approval" {
        next.recentPermissions[hook.permissionKey] = hook.received
    }
    for record in records.values {
        if let hook = record.hook, hooks[hook.identity] == nil { hooks[hook.identity] = hook }
        let row = record.observation
        guard !observedIDs.contains(row.id), record.hook?.rowID != row.id,
              record.boundPid != nil || record.phase.endedAt != nil else { continue }
        rows.append(row)
    }
    rows = processes.attribute(rows)

    var observations: [String: ReconcileObservation] = [:]
    for row in rows {
        let identity = SourceSessionIdentity(row)
        let hook = hooks[identity] ?? hooks.values.first { $0.matches(row) }
        if let hook { hooks.removeValue(forKey: hook.identity) }
        // Only a newer turn in the file supersedes a hook; transcripts are written after the hook fires.
        let applied = hook.flatMap { hook -> HookObservation? in
            let resume = hook.followingResume(in: row)
            var superseded = resume.map { $0 > hook.received } ?? false
            if hook.event.event == "permissionNotification", let requested = next.recentPermissions[hook.permissionKey],
               let resume, resume > requested, hook.openTool(in: row).map({ $0 <= resume }) ?? true {
                superseded = true
                next.recentPermissions.removeValue(forKey: hook.permissionKey)
            }
            // A transcript that shows the agent waiting on subagents outranks a Stop or prompt hook,
            // which cannot see them; only a question for the user or the session ending overrides it.
            let waitingOutranks = row.state == .waiting && !(hook.event.state.map { $0.isNeedsYou || $0 == .ended } ?? false)
            return row.state == .ended || row.host == .t3 && row.jumpTarget != nil || superseded || waitingOutranks ? nil : hook
        }
        let previous = records[row.id] ?? hook.flatMap { records[$0.rowID] }
        observations[row.id] = ReconcileObservation(row, hook: applied, previous: previous, pending: pendingHooks, now: now)
    }
    for hook in hooks.values {
        let previous = records[hook.rowID]
        let tombstoned = next.evictedFiles[hook.identity] != nil
        if tombstoned, previous == nil {
            guard pendingHooks[hook.identity] != nil, hook.event.state != .ended else { continue }
        }
        let row = hook.row(started: previous?.observation.started ?? hook.received)
        for attributed in processes.attribute([row]) {
            observations[row.id] = ReconcileObservation(attributed, hook: hook, previous: previous, pending: pendingHooks,
                now: now, reopenedByHook: tombstoned && previous == nil)
        }
    }

    next.observations = observations
    return next
}

private struct ReconcileObservation {
    var row: AgentSession
    let hook: HookObservation?
    let previous: SessionRecord?
    let fileActivity: Date?
    let lastActivity: Date
    let hasNewActivity: Bool
    let reopenedByHook: Bool

    init(_ row: AgentSession, hook: HookObservation?, previous: SessionRecord?,
         pending: [SourceSessionIdentity: HookObservation], now: Date, reopenedByHook: Bool = false) {
        self.row = row
        self.hook = hook
        self.previous = previous
        self.reopenedByHook = reopenedByHook || previous?.reopenedByHook == true
        if let hook, let state = hook.event.state {
            self.row.state = state
            self.row.changed = hook.received
        }
        fileActivity = row.lastFileActivity.map { min($0, now) }
        let activity = max(fileActivity ?? row.changed, self.row.changed)
        lastActivity = activity
        hasNewActivity = (previous.map { activity > $0.lastActivity } ?? true)
            || hook.map { pending[$0.identity] != nil } == true
    }

    var tracksProcess: Bool {
        guard row.host == .terminal else { return false }
        if hook?.rowID == row.id, row.sourceCwd == "" { return false }
        if hook?.event.pid != nil || previous?.lastBoundProcess != nil { return true }
        guard row.sourceCwd != nil else { return false }
        return row.lastFileActivity != nil || (hook?.rowID == row.id && Provider(rawValue: row.product.rawValue) != nil)
    }

    var usesInactivity: Bool {
        row.host == .app && row.product != .openCode || row.host == .t3 && row.lastFileActivity != nil
            || hook?.rowID == row.id && !tracksProcess
    }

    func record(binding: RunningProcess?, processes: SessionProcesses, now: Date) -> SessionRecord? {
        let awaitsResumedProcess = reopenedByHook && previous?.lastBoundProcess == nil
        let endedAt: Date?
        if row.state == .ended || tracksProcess && binding == nil && !awaitsResumedProcess {
            if let ended = previous?.phase.endedAt, !hasNewActivity {
                endedAt = ended
            } else {
                // For an unbound historical row, its activity anchors the hide window on rediscovery.
                endedAt = previous?.lastBoundProcess == nil && previous?.phase.endedAt == nil
                    ? min(lastActivity, now) : now
            }
        } else if (usesInactivity || awaitsResumedProcess && binding == nil) && !processes.hasT3Process(row) {
            let activity = awaitsResumedProcess ? lastActivity : (fileActivity ?? lastActivity)
            let timeout = activity.addingTimeInterval(Engine.appInactivityEnd)
            endedAt = now >= timeout ? timeout : nil
        } else {
            endedAt = nil
        }

        if let endedAt {
            guard now.timeIntervalSince(endedAt) < Engine.hideEndedAfter else { return nil }
            return SessionRecord(observation: row, phase: .ended(at: endedAt), lastBoundProcess: previous?.lastBoundProcess,
                                 lastActivity: lastActivity, hook: hook, reopenedByHook: reopenedByHook)
        }
        return SessionRecord(observation: row, phase: row.state == .done ? .done : .active, lastBoundProcess: binding,
                             lastActivity: lastActivity, hook: hook, reopenedByHook: reopenedByHook)
    }
}

struct SessionProcesses {
    private struct Location: Hashable {
        let source: String
        let cwd: String
    }

    private struct Pair {
        let session: String
        let sessionID: String
        let process: RunningProcess
        let explicit: Bool
        let distance: TimeInterval
        let incumbent: Bool
    }

    private let byPID: [Int32: RunningProcess]
    private var byLocation: [Location: [RunningProcess]] = [:]
    private var t3PIDs: Set<Int32> = []
    private var t3Sessions: Set<SourceSessionIdentity> = []
    /// Provider sessions behind threads T3 keeps out of its own list. They never show as rows.
    var hidden: Set<SourceSessionIdentity> = []

    var terminalProducts: Set<String> { Set(byLocation.keys.map(\.source)) }

    init(_ processes: [RunningProcess]) {
        byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        for process in byPID.values where Provider(rawValue: process.name) != nil {
            if descendsFromT3(process) {
                t3PIDs.insert(process.pid)
                let args = process.arguments.dropFirst().prefix { $0 != "--" }
                for index in args.indices {
                    let flag = args[index].split(separator: "=", maxSplits: 1)
                    guard flag.first == "--session-id" || flag.first == "--resume" else { continue }
                    let next = args.index(after: index)
                    if flag.count == 2 {
                        t3Sessions.insert(SourceSessionIdentity(source: process.name, id: String(flag[1])))
                    } else if next < args.endIndex {
                        t3Sessions.insert(SourceSessionIdentity(source: process.name, id: args[next]))
                    }
                }
            } else if let cwd = process.cwd {
                byLocation[Location(source: process.name, cwd: cwd), default: []].append(process)
            }
        }
    }

    static let t3AppNames: Set<String> = ["T3 Code", "T3 Code (Nightly)", "T3 Code (Dev)"]

    private func descendsFromT3(_ process: RunningProcess) -> Bool {
        let names = Self.t3AppNames
        var parent = process.ppid
        var seen: Set<Int32> = []
        while let pid = parent, seen.insert(pid).inserted, let process = byPID[pid] {
            if names.contains(process.name) { return true }
            parent = process.ppid
        }
        return false
    }

    /// Whether the app that hosts the session is still open. Terminal sessions end with their own process.
    /// An empty scan (the scan failed) hides nothing.
    func hostIsRunning(for row: AgentSession) -> Bool {
        guard !byPID.isEmpty else { return true }
        let names: Set<String>
        switch row.host {
        case .terminal: return true
        case .t3: names = Self.t3AppNames
        case .app: names = row.product == .claude ? ["Claude"] : row.product == .codex ? ["Codex"] : []
        }
        return names.isEmpty || byPID.values.contains { names.contains($0.name) }
    }

    func hasT3Process(_ row: AgentSession) -> Bool {
        t3Sessions.contains(SourceSessionIdentity(row))
    }

    private func host(for identity: SourceSessionIdentity, marker: String?) -> Host {
        switch (identity.source, marker) {
        case ("claude", "claude-desktop"), ("codex", "Codex Desktop"): .app
        case ("claude", "t3-code"), ("codex", "T3 Code"): .t3
        default: t3Sessions.contains(identity) ? .t3 : .terminal
        }
    }

    func attribute(_ sessions: [AgentSession]) -> [AgentSession] {
        let owned = Set(sessions.compactMap { row -> SourceSessionIdentity? in
            guard row.product == .t3, row.provider != nil, row.sourceSessionID != nil else { return nil }
            return SourceSessionIdentity(row)
        })
        return sessions.compactMap { row in
            guard let provider = Provider(rawValue: row.product.rawValue), row.sourceCwd != nil else { return row }
            var row = row
            let identity = SourceSessionIdentity(row)
            if hidden.contains(identity) { return nil }
            row.host = host(for: identity, marker: row.sourceMarker)
            if row.host != .app, owned.contains(identity) { return nil }
            if row.host == .t3 {
                row.product = .t3
                row.provider = provider
            }
            return row
        }
    }

    func liveBinding(for previous: RunningProcess) -> RunningProcess? {
        guard var process = byPID[previous.pid], process.name == previous.name, !t3PIDs.contains(process.pid),
              process.startedAt == nil || previous.startedAt == nil || process.startedAt == previous.startedAt
        else { return nil }
        // A partial scan must not erase the known birth time used to detect PID reuse.
        process.startedAt = process.startedAt ?? previous.startedAt
        return process
    }

    func recoverUnboundSessions(
        in next: inout SessionReconciliation, from files: [OlderSessionFile], now: Date
    ) {
        var observations = next.observations
        next.observations = [:]
        let liveBoundPIDs = Set(next.records.values.compactMap { $0.boundProcess.flatMap(liveBinding(for:))?.pid })
        var bindings = bind(observations.values, liveBoundPIDs: liveBoundPIDs)
        var recovered: Set<String> = []
        var owned = Set(observations.values.map { SourceSessionIdentity($0.row) })
        let newestFirst = files.sorted { ($0.modified, $0.id) > ($1.modified, $1.id) }
        while !newestFirst.isEmpty {
            let assigned = Set(bindings.values.map(\.pid))
            var available = byLocation.mapValues { processes in
                processes.count { !assigned.contains($0.pid) }
            }.filter { $0.value > 0 }
            let alreadyRecovered = recovered.count
            // A rematch can free a slot in a different directory when a process has moved.
            for file in newestFirst {
                guard !available.isEmpty else { break }
                guard available.keys.contains(where: { $0.source == file.product.rawValue }),
                      !owned.contains(file.identity), !hidden.contains(file.identity), next.admitsFile(file.identity, modified: file.modified),
                      let (cwd, marker) = file.location(), host(for: file.identity, marker: marker) == .terminal else { continue }
                let location = Location(source: file.product.rawValue, cwd: cwd)
                guard let slots = available[location], let raw = file.load(), raw.sourceCwd == cwd,
                      host(for: file.identity, marker: raw.sourceMarker) == .terminal, raw.state != .ended else { continue }

                observations[raw.id] = ReconcileObservation(raw, hook: nil, previous: nil, pending: [:], now: now)
                recovered.insert(raw.id)
                owned.insert(file.identity)
                available[location] = slots > 1 ? slots - 1 : nil
            }
            guard recovered.count > alreadyRecovered else { break }
            bindings = bind(observations.values, liveBoundPIDs: liveBoundPIDs)
        }
        next.records = observations.compactMapValues { observation in
            let binding = bindings[observation.row.id]
            guard binding != nil || !recovered.contains(observation.row.id) else { return nil }
            return observation.record(binding: binding, processes: self, now: now)
        }
    }

    private static func distance(_ process: RunningProcess, from start: Date) -> TimeInterval {
        process.startedAt.map { abs($0.timeIntervalSince(start)) } ?? .infinity
    }

    private func bind(
        _ observations: Dictionary<String, ReconcileObservation>.Values, liveBoundPIDs: Set<Int32>
    ) -> [String: RunningProcess] {
        var pairs: [Pair] = []
        for observation in observations where observation.tracksProcess && observation.row.state != .ended {
            let row = observation.row
            let hook = observation.hook

            let previous = observation.previous?.lastBoundProcess
            let remembered = previous.flatMap(liveBinding(for:))
            let hinted = hook?.event.pid.flatMap { pid in remembered?.pid == pid ? remembered : byPID[pid] }
            let candidates: [RunningProcess]
            let explicit: Bool
            if let hook, let hinted, hinted.name == row.product.rawValue, !t3PIDs.contains(hinted.pid),
               hinted.startedAt.map({ $0 <= hook.received }) ?? true,
               hinted.pid == remembered?.pid || (remembered == nil && hinted.cwd == row.sourceCwd) {
                candidates = [hinted]
                explicit = true
            } else if previous != nil && remembered == nil && !observation.hasNewActivity {
                continue
            } else {
                var matching = row.sourceCwd.map { byLocation[Location(source: row.product.rawValue, cwd: $0), default: []] } ?? []
                if let remembered {
                    matching.removeAll { $0.pid == remembered.pid }
                    matching.append(remembered)
                }
                candidates = matching
                explicit = false
            }

            for process in candidates {
                if observation.reopenedByHook, liveBoundPIDs.contains(process.pid),
                   observation.previous?.boundPid != process.pid { continue }
                let start = row.sourceStartedAt ?? row.started
                let distance = Self.distance(process, from: start)
                pairs.append(Pair(session: row.id, sessionID: row.sourceSessionID ?? row.id, process: process,
                    explicit: explicit, distance: distance,
                    incumbent: remembered?.pid == process.pid && observation.previous?.boundPid == process.pid))
            }
        }

        pairs.sort { a, b in
            if a.explicit != b.explicit { return a.explicit }
            if a.distance != b.distance { return a.distance < b.distance }
            return (a.sessionID, a.process.pid, a.session) < (b.sessionID, b.process.pid, b.session)
        }
        var assigned: Set<Int32> = []
        var bindings: [String: RunningProcess] = [:]
        var bestByPID: [Int32: Pair] = [:]
        for pair in pairs {
            let pid = pair.process.pid
            let best = bestByPID[pid, default: pair]
            bestByPID[pid] = best
            if pair.incumbent, pair.explicit == best.explicit, pair.distance == best.distance, assigned.insert(pid).inserted {
                bindings[pair.session] = pair.process
            }
        }
        for pair in pairs where bindings[pair.session] == nil && assigned.insert(pair.process.pid).inserted {
            bindings[pair.session] = pair.process
        }
        return bindings
    }
}
