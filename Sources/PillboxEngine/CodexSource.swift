import Foundation

/// Passive Codex source: reads rollouts under `<dataRoot>/.codex/sessions` read-only.
///
/// - `task_started` means working; `task_complete` or `turn_aborted` means done.
/// - The engine uses the originator and process snapshot to assign hosts and track liveness.
public final class CodexSource: FileSessionSource, @unchecked Sendable {
    /// Older files are loaded only for a live process.
    static let lookback: TimeInterval = 24 * 3600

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
        /// The latest tool output after the turn event: the agent resumed after a permission or tool wait.
        var resumedAt: Date?
    }

    private let lock = NSLock()
    private var cache = FileCache<Parsed>()

    public init() {}

    public func sessions(in environment: EngineEnvironment) -> [AgentSession] {
        observations(in: environment, terminalProducts: []).rows
    }

    func observations(in environment: EngineEnvironment, terminalProducts: Set<String>)
        -> (rows: [AgentSession], olderFiles: [OlderSessionFile]) {
        let now = environment.now()
        let cutoff = now.addingTimeInterval(-Self.lookback)
        let found = rolloutFiles(under: environment.dataRoot)

        lock.lock()
        defer { lock.unlock() }
        var live: Set<String> = []
        var raw: [AgentSession] = []
        var olderFiles: [OlderSessionFile] = []
        for file in found {
            guard file.modified >= cutoff || environment.boundLiveSessionIDs.contains(file.sessionID) else {
                if terminalProducts.contains("codex") {
                    olderFiles.append(OlderSessionFile(
                        id: file.sessionID, product: .codex, sourceID: file.sourceID, modified: file.modified,
                        location: { Self.readLocation(file.path) },
                        load: { self.lock.withLock { self.session(file, now: now) } }
                    ))
                }
                continue
            }
            live.insert(file.path)
            if let row = session(file, now: now) { raw.append(row) }
        }
        cache.retain(live)
        return (raw, olderFiles)
    }

    private func session(_ file: RolloutFile, now: Date) -> AgentSession? {
        let parsed = cache.value(path: file.path, modified: file.modified, size: file.size) {
            Self.parse(url: URL(fileURLWithPath: file.path))
        }
        guard let parsed, let turn = parsed.turn else { return nil }
        return Self.session(from: parsed, turn: turn, file: file, now: now)
    }

    // MARK: Session mapping

    private static func session(from parsed: Parsed, turn: Turn, file: RolloutFile, now: Date) -> AgentSession {
        let project = URL(fileURLWithPath: parsed.cwd).lastPathComponent
        var session = AgentSession(
            id: file.sessionID,
            product: .codex,
            host: .terminal,
            project: project.isEmpty ? parsed.cwd : project,
            title: parsed.title,
            state: turn.working ? .working : .done,
            started: turn.working ? turn.at : parsed.startedAt,
            // A working turn is active as long as the file changes; a finished one changed when it finished.
            // Clamped so a clock behind the file mtime (fixtures) never yields negative elapsed time.
            changed: min(turn.working ? max(file.modified, turn.at) : turn.at, now),
            lastFileActivity: file.modified,
            sourceMarker: parsed.originator, sourceSessionID: file.sourceID, sourceCwd: parsed.cwd
        )
        session.sourceStartedAt = parsed.startedAt
        session.turnEventAt = turn.working ? max(turn.at, turn.resumedAt ?? turn.at) : turn.at
        return session
    }

    // MARK: Files

    private struct RolloutFile {
        var path: String
        var modified: Date
        var size: Int
        var sessionID: String { "codex:" + path }
        var sourceID: String { String(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent.suffix(36)) }
    }

    private func rolloutFiles(under root: URL) -> [RolloutFile] {
        let sessions = root.appendingPathComponent(".codex/sessions", isDirectory: true)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: sessions, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return []
        }
        var files: [RolloutFile] = []
        for case let url as URL in walker {
            guard url.lastPathComponent.hasPrefix("rollout-"), url.pathExtension == "jsonl",
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let modified = values.contentModificationDate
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
    private static func readLocation(_ path: String) -> (cwd: String, marker: String)? {
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { return nil }
        defer { try? handle.close() }
        guard let head = readHead(handle, dates: DateParser(), includeTitle: false) else { return nil }
        return (head.cwd, head.originator)
    }

    private static func readHead(_ handle: FileHandle, dates: DateParser, includeTitle: Bool = true) -> Head? {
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
                    if !includeTitle { return head }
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
        var resumedAt: Date?
        while true {
            let length = min(window, size)
            let offset = size - length
            try? handle.seek(toOffset: UInt64(offset))
            guard let data = try? handle.read(upToCount: length) else { return nil }
            resumedAt = nil
            var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
            if offset > 0, !lines.isEmpty { lines.removeFirst() } // partial first line
            for line in lines.reversed() {
                if resumedAt == nil, let output = toolOutputAt(line, dates: dates) { resumedAt = output }
                guard var turn = turnEvent(line, dates: dates) else { continue }
                turn.resumedAt = resumedAt
                return turn
            }
            if offset == 0 || window >= tailLimit { return nil }
            window *= 4
        }
    }

    private static let markers = ["\"task_started\"", "\"task_complete\"", "\"turn_aborted\""].map { Data($0.utf8) }

    private static let outputMarkers = ["\"function_call_output\"", "\"custom_tool_call_output\""].map { Data($0.utf8) }

    /// When a tool output was recorded, which Codex only does once the call has run (after any approval).
    private static func toolOutputAt(_ line: Data, dates: DateParser) -> Date? {
        guard outputMarkers.contains(where: { line.range(of: $0) != nil }),
              let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              object["type"] as? String == "response_item",
              let payload = object["payload"] as? [String: Any],
              let kind = payload["type"] as? String, kind == "function_call_output" || kind == "custom_tool_call_output"
        else { return nil }
        return dates.parse(object["timestamp"] as? String)
    }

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
