import Foundation

/// Passive Codex source: reads rollouts under `<dataRoot>/.codex/sessions` read-only.
///
/// - `task_started` means working; `task_complete` or `turn_aborted` means done.
/// - Host comes from the rollout `originator`: "Codex Desktop" is the app, "T3 Code" is
///   excluded (T3 owns those sessions), anything else is a terminal.
/// - A terminal session ends when no `codex` process runs in its cwd. A desktop-app session has
///   no process of its own, so it ends after 30 minutes without file activity.
public final class CodexSource: AgentSource, @unchecked Sendable {
    /// Rollouts untouched for longer than this are not read at all.
    static let lookback: TimeInterval = 24 * 3600
    static let appInactivityEnd: TimeInterval = 30 * 60

    private struct Parsed {
        var cwd: String
        var originator: String
        var title: String?
        var startedAt: Date
        var turn: Turn?
    }

    private struct Turn {
        var working: Bool
        var at: Date
    }

    private struct CacheEntry {
        var modified: Date
        var size: Int
        var parsed: Parsed?
    }

    private let lock = NSLock()
    private var cache: [String: CacheEntry] = [:]

    public init() {}

    public func sessions(in environment: EngineEnvironment) -> [AgentSession] {
        let now = environment.now()
        let found = rolloutFiles(under: environment.dataRoot, newerThan: now.addingTimeInterval(-Self.lookback))

        lock.lock()
        defer { lock.unlock() }
        var live: Set<String> = []
        var raw: [(session: AgentSession, cwd: String)] = []
        for file in found {
            live.insert(file.path)
            let parsed: Parsed?
            if let hit = cache[file.path], hit.modified == file.modified, hit.size == file.size {
                parsed = hit.parsed
            } else {
                parsed = Self.parse(url: URL(fileURLWithPath: file.path))
                cache[file.path] = CacheEntry(modified: file.modified, size: file.size, parsed: parsed)
            }
            guard let parsed, let turn = parsed.turn, let session = Self.session(from: parsed, turn: turn, file: file, now: now) else { continue }
            raw.append((session, parsed.cwd))
        }
        cache = cache.filter { live.contains($0.key) }

        let alive = Self.aliveTerminalSessions(raw, processes: environment.processes())
        return raw.map { entry in
            var s = entry.session
            switch s.host {
            case .terminal where !alive.contains(s.id): s.state = .ended
            case .app where now.timeIntervalSince(s.changed) > Self.appInactivityEnd:
                // It ended when the inactivity window closed, so the hide clock starts there.
                s.state = .ended
                s.changed = s.changed.addingTimeInterval(Self.appInactivityEnd)
            default: break
            }
            return s
        }
    }

    // MARK: Session mapping

    private static func session(from parsed: Parsed, turn: Turn, file: RolloutFile, now: Date) -> AgentSession? {
        let host: Host
        switch parsed.originator {
        case "Codex Desktop": host = .app
        default: host = .terminal
        }
        let project = URL(fileURLWithPath: parsed.cwd).lastPathComponent
        return AgentSession(
            id: "codex:" + file.path,
            product: .codex,
            host: host,
            project: project.isEmpty ? parsed.cwd : project,
            title: parsed.title ?? "Codex session",
            state: turn.working ? .working : .done,
            started: turn.working ? turn.at : parsed.startedAt,
            // A working turn is active as long as the file changes; a finished one changed when it finished.
            // Clamped so a clock behind the file mtime (fixtures) never yields negative elapsed time.
            changed: min(turn.working ? max(file.modified, turn.at) : turn.at, now),
            sourceMarker: parsed.originator, sourceSessionID: String(URL(fileURLWithPath: file.path).deletingPathExtension().lastPathComponent.suffix(36)), sourceCwd: parsed.cwd
        )
    }

    /// One live `codex` process in a cwd keeps the newest terminal session there alive.
    private static func aliveTerminalSessions(_ raw: [(session: AgentSession, cwd: String)], processes: [RunningProcess]) -> Set<String> {
        var processCount: [String: Int] = [:]
        for p in processes where p.name == "codex" {
            if let cwd = p.cwd { processCount[cwd, default: 0] += 1 }
        }
        var alive: Set<String> = []
        let terminal = raw.filter { $0.session.host == .terminal }
        for (cwd, count) in processCount {
            let newest = terminal.filter { $0.cwd == cwd }
                .sorted { $0.session.changed > $1.session.changed }
                .prefix(count)
            alive.formUnion(newest.map(\.session.id))
        }
        return alive
    }

    // MARK: Files

    private struct RolloutFile {
        var path: String
        var modified: Date
        var size: Int
    }

    private func rolloutFiles(under root: URL, newerThan cutoff: Date) -> [RolloutFile] {
        let sessions = root.appendingPathComponent(".codex/sessions", isDirectory: true)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: sessions, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return []
        }
        var files: [RolloutFile] = []
        for case let url as URL in walker {
            guard url.lastPathComponent.hasPrefix("rollout-"), url.pathExtension == "jsonl",
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let modified = values.contentModificationDate, modified >= cutoff
            else { continue }
            files.append(RolloutFile(path: url.path, modified: modified, size: values.fileSize ?? 0))
        }
        return files
    }

    // MARK: Parsing

    private static let headLimit = 4 * 1024 * 1024
    private static let tailLimit = 64 * 1024 * 1024

    private static func parse(url: URL) -> Parsed? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let dates = DateParser()

        guard let head = readHead(handle, dates: dates) else { return nil }
        let size = (try? handle.seekToEnd()).map(Int.init) ?? 0
        return Parsed(
            cwd: head.cwd, originator: head.originator, title: head.title, startedAt: head.startedAt,
            turn: lastTurn(handle, size: size, dates: dates)
        )
    }

    private struct Head {
        var cwd: String
        var originator: String
        var startedAt: Date
        var title: String?
    }

    /// Reads from the start until the meta line and the first real user prompt are found.
    private static func readHead(_ handle: FileHandle, dates: DateParser) -> Head? {
        var head: Head?
        var buffer = Data()
        var consumed = 0
        try? handle.seek(toOffset: 0)
        while consumed < headLimit, let chunk = try? handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
            consumed += chunk.count
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<newline]
                buffer = Data(buffer[buffer.index(after: newline)...])
                guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                      let payload = object["payload"] as? [String: Any] else { continue }
                if head == nil {
                    guard object["type"] as? String == "session_meta", let cwd = payload["cwd"] as? String else { return nil }
                    head = Head(
                        cwd: cwd,
                        originator: payload["originator"] as? String ?? "",
                        startedAt: dates.parse(payload["timestamp"] as? String) ?? .distantPast,
                        title: nil
                    )
                } else if head?.title == nil, let title = userPrompt(object, payload) {
                    head?.title = title
                    return head
                }
            }
        }
        return head
    }

    private static func userPrompt(_ object: [String: Any], _ payload: [String: Any]) -> String? {
        guard object["type"] as? String == "response_item", payload["type"] as? String == "message",
              payload["role"] as? String == "user", let content = payload["content"] as? [[String: Any]]
        else { return nil }
        for part in content {
            guard let text = part["text"] as? String else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Codex injects AGENTS.md and environment context as user messages before the real prompt.
            if trimmed.isEmpty || trimmed.hasPrefix("# AGENTS.md") || trimmed.hasPrefix("<") { continue }
            let firstLine = trimmed.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? trimmed
            return String(firstLine.prefix(140))
        }
        return nil
    }

    /// Finds the last turn event by reading backwards in growing windows.
    private static func lastTurn(_ handle: FileHandle, size: Int, dates: DateParser) -> Turn? {
        var window = 256 * 1024
        while true {
            let length = min(window, size)
            let offset = size - length
            try? handle.seek(toOffset: UInt64(offset))
            guard let data = try? handle.read(upToCount: length) else { return nil }
            var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
            if offset > 0, !lines.isEmpty { lines.removeFirst() } // partial first line
            for line in lines.reversed() {
                guard let turn = turnEvent(line, dates: dates) else { continue }
                return turn
            }
            if offset == 0 || window >= tailLimit { return nil }
            window *= 4
        }
    }

    private static let markers = ["\"task_started\"", "\"task_complete\"", "\"turn_aborted\""].map { Data($0.utf8) }

    private static func turnEvent(_ line: Data, dates: DateParser) -> Turn? {
        guard markers.contains(where: { line.range(of: $0) != nil }),
              let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              object["type"] as? String == "event_msg",
              let payload = object["payload"] as? [String: Any],
              let kind = payload["type"] as? String,
              let at = dates.parse(object["timestamp"] as? String)
        else { return nil }
        switch kind {
        case "task_started": return Turn(working: true, at: at)
        case "task_complete", "turn_aborted": return Turn(working: false, at: at)
        default: return nil
        }
    }
}

final class DateParser {
    private let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    func parse(_ string: String?) -> Date? {
        string.flatMap(formatter.date(from:))
    }
}
