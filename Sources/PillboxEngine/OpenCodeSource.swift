import Foundation

/// Reads OpenCode 2's execution projection. A saved session alone is not evidence of activity.
public final class OpenCodeSource: AgentSource, @unchecked Sendable {
    private struct Client {
        let process: RunningProcess
        let host: Host
        let sessionID: String?
        let usesManagedService: Bool
    }

    private struct Activity {
        let busy: Int64
        let client: Client
        let state: SessionState
        let changed: Date
    }

    private let lock = NSLock()
    private var tracked: [String: Activity] = [:]
    private let dataDirectory: URL?
    private let stateDirectory: URL?
    private let requests = OpenCodeRequests()

    public init(dataDirectory: URL? = nil, stateDirectory: URL? = nil) {
        self.dataDirectory = dataDirectory
        self.stateDirectory = stateDirectory
    }

    public func sessions(in environment: EngineEnvironment) -> [AgentSession] {
        lock.withLock {
            let directory = dataDirectory ?? environment.dataRoot.appendingPathComponent(".local/share/opencode")
            let database = directory.appendingPathComponent("opencode.db")
            guard FileManager.default.fileExists(atPath: database.path),
                  let db = try? SQLiteReader(path: database.path) else {
                tracked.removeAll()
                return []
            }

            let now = environment.now()
            let processes = environment.processes()
            let clients = Self.clients(from: processes)
            let status = clients.contains(where: \.usesManagedService) ? requests.update(
                stateDirectory: stateDirectory ?? environment.dataRoot.appendingPathComponent(".local/state/opencode"),
                processes: processes
            ) : nil
            let currentTime = Int64(now.timeIntervalSince1970 * 1_000)
            let doneCutoff = currentTime - 15_000
            // OpenCode sets time_suspended as a recovery marker during ordinary live runs.
            guard let rows = try? db.rows("""
                SELECT id, directory, title, time_busy, time_idle, idle_outcome
                FROM session_v2
                WHERE parent_id IS NULL AND time_archived IS NULL
                  AND time_busy IS NOT NULL AND time_busy <= ?
                  AND (time_idle IS NULL OR time_idle <= time_busy OR time_idle >= ?)
                """, [.integer(currentTime), .integer(doneCutoff)]) else {
                tracked.removeAll()
                return []
            }

            var active: [String: Activity] = [:]
            let sessions = rows.compactMap { row -> AgentSession? in
                guard let id = row[0].text, let path = row[1].text, let busy = row[3].integer else { return nil }
                let started = Self.date(busy)
                let previous = tracked[id].flatMap { $0.busy == busy ? $0 : nil }

                let state: SessionState
                let changed: Date
                let client: Client
                if let idle = row[4].integer, idle > busy {
                    guard let previous, idle <= currentTime else { return nil }
                    state = row[5].text == "succeeded" ? .done : .ended
                    changed = Self.date(idle)
                    client = previous.client
                } else {
                    let match: Client?
                    if let previous {
                        let oldProcess = previous.client.process
                        match = clients.first { $0.process.pid == oldProcess.pid && $0.process.startedAt == oldProcess.startedAt }
                    } else {
                        match = Self.client(for: id, directory: path, since: started, in: clients)
                    }
                    guard let match else { return nil }
                    if match.usesManagedService, let status, status.observedAt >= started {
                        guard status.active.contains(id) else {
                            if let previous { active[id] = previous }
                            return nil
                        }
                        state = status.needs[id].map(SessionState.needsYou) ?? .working
                    } else {
                        state = .working
                    }
                    if let previous {
                        changed = state == previous.state ? previous.changed : now
                    } else {
                        changed = state == .working ? started : now
                    }
                    client = match
                }

                if state != .ended { active[id] = Activity(busy: busy, client: client, state: state, changed: changed) }
                return AgentSession(
                    id: "opencode:" + id, product: .openCode, host: client.host,
                    project: URL(fileURLWithPath: path).lastPathComponent, title: row[2].text,
                    state: state, started: started, changed: changed,
                    terminalPID: client.host == .terminal ? client.process.pid : nil
                )
            }
            tracked = active
            return sessions
        }
    }

    private static func date(_ milliseconds: Int64) -> Date {
        Date(timeIntervalSince1970: Double(milliseconds) / 1_000)
    }

    private static let nonSessionCommands: Set<String> = [
        "acp", "api", "auth", "completion", "debug", "generate", "github", "import", "export",
        "machine", "mcp", "models", "pair", "plugin", "reload", "serve", "service", "session",
        "stats", "uninstall", "update", "upgrade", "web",
    ]
    private static let valueOptions: Set<String> = [
        "--agent", "--file", "--format", "--log-level", "--model", "--prompt", "--server", "--session", "--title", "-f", "-m", "-s",
    ]

    private static func clients(from processes: [RunningProcess]) -> [Client] {
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        return processes.compactMap { process in
            if process.name == "OpenCode" { return Client(process: process, host: .app, sessionID: nil, usesManagedService: true) }
            guard process.name == "opencode" || process.name == "opencode-cli",
                  !process.arguments.isEmpty else { return nil }

            var parent = process.ppid
            var visited: Set<Int32> = []
            while let pid = parent, visited.insert(pid).inserted, let ancestor = byPID[pid] {
                if ancestor.name == "OpenCode" { return nil }
                parent = ancestor.ppid
            }

            var args = process.arguments.dropFirst()
            var sessionID: String?
            var foundCommand = false
            var usesManagedService = true
            while let argument = args.popFirst() {
                if argument == "--" { break }
                if argument == "--help" || argument == "-h" || argument == "--version" || argument == "-v" { return nil }
                if argument == "--standalone" || argument == "--server" || argument.hasPrefix("--server=") {
                    usesManagedService = false
                }
                if valueOptions.contains(argument) {
                    let value = args.popFirst()
                    if argument == "--session" || argument == "-s" { sessionID = value }
                } else if argument.hasPrefix("--session=") {
                    sessionID = String(argument.dropFirst("--session=".count))
                } else if !argument.hasPrefix("-"), !foundCommand {
                    if nonSessionCommands.contains(argument) { return nil }
                    foundCommand = true
                    if argument != "run" && argument != "mini" { break }
                } else if foundCommand, !argument.hasPrefix("-") {
                    break // remaining text is the run prompt
                }
            }
            return Client(process: process, host: .terminal, sessionID: sessionID, usesManagedService: usesManagedService)
        }
    }

    private static func client(for id: String, directory: String, since started: Date, in clients: [Client]) -> Client? {
        // A session from before the current client started may be the remains of a crashed run.
        let eligible = clients.filter { $0.process.startedAt.map { $0 <= started } == true }
        let cli = eligible.filter { $0.host == .terminal }
        if let exact = cli.first(where: { $0.sessionID == id }) { return exact }
        let normalized = URL(fileURLWithPath: directory).resolvingSymlinksInPath().path
        let matching = cli.filter {
            $0.sessionID == nil && $0.process.cwd.map {
                URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == normalized
            } == true
        }
        if matching.count == 1 { return matching.first }
        return eligible.first { $0.host == .app }
    }
}
