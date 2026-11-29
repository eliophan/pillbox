import Foundation

/// Passive Claude Code source: reads transcripts under `<dataRoot>/.claude/projects/*/*.jsonl` read-only.
///
/// - The last conversational record decides the state. An assistant record with a stop reason other
///   than `tool_use` ends the turn (done). A user prompt, a tool result, or an assistant record that is
///   still mid-turn means working. Bookkeeping records, meta/local-command messages, and sidechain
///   (sub-agent) records are skipped, so late or trailing writes never flip a finished turn.
/// - Nothing infers "done" from silence, so a long tool call with no transcript writes stays working.
/// - Host comes from `entrypoint`: `claude-desktop` is the app, `t3-code` is excluded (T3 owns those
///   sessions), anything else is a terminal.
/// - A terminal session ends when no `claude` process runs in its cwd. A desktop-app session has no
///   process of its own, so it ends after 30 minutes without file activity.
public final class ClaudeSource: AgentSource, @unchecked Sendable {
    /// Transcripts untouched for longer than this are not read at all.
    static let lookback: TimeInterval = 24 * 3600
    static let appInactivityEnd: TimeInterval = 30 * 60

    private struct Parsed {
        var cwd: String
        var entrypoint: String
        var title: String?
        var startedAt: Date
        var turn: Turn?
    }

    private struct Turn {
        var working: Bool
        /// The latest conversational record.
        var at: Date
        /// The latest human prompt, when the turn is in flight.
        var promptAt: Date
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
        let found = transcriptFiles(under: environment.dataRoot, newerThan: now.addingTimeInterval(-Self.lookback))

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

    private static func session(from parsed: Parsed, turn: Turn, file: TranscriptFile, now: Date) -> AgentSession? {
        let host: Host
        switch parsed.entrypoint {
        case "claude-desktop": host = .app
        default: host = .terminal
        }
        let project = URL(fileURLWithPath: parsed.cwd).lastPathComponent
        return AgentSession(
            id: "claude:" + file.path,
            product: .claude,
            host: host,
            project: project.isEmpty ? parsed.cwd : project,
            title: parsed.title ?? "Claude session",
            state: turn.working ? .working : .done,
            started: turn.working ? turn.promptAt : parsed.startedAt,
            // A working turn is active as long as the file changes; a finished one changed when it finished.
            // Clamped so a clock behind the file mtime (fixtures) never yields negative elapsed time.
            changed: min(turn.working ? max(file.modified, turn.at) : turn.at, now),
            sourceMarker: parsed.entrypoint, sourceSessionID: URL(fileURLWithPath: file.path).deletingPathExtension().lastPathComponent, sourceCwd: parsed.cwd
        )
    }

    /// One live `claude` process in a cwd keeps the newest terminal session there alive.
    private static func aliveTerminalSessions(_ raw: [(session: AgentSession, cwd: String)], processes: [RunningProcess]) -> Set<String> {
        var processCount: [String: Int] = [:]
        for p in processes where p.name == "claude" {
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

    private struct TranscriptFile {
        var path: String
        var modified: Date
        var size: Int
    }

    private func transcriptFiles(under root: URL, newerThan cutoff: Date) -> [TranscriptFile] {
        let projects = root.appendingPathComponent(".claude/projects", isDirectory: true)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let directories = try? FileManager.default.contentsOfDirectory(
            at: projects, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        var files: [TranscriptFile] = []
        for directory in directories {
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
            ) else { continue }
            for url in entries where url.pathExtension == "jsonl" {
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                      let modified = values.contentModificationDate, modified >= cutoff
                else { continue }
                files.append(TranscriptFile(path: url.path, modified: modified, size: values.fileSize ?? 0))
            }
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
        let tail = readTail(handle, size: size, dates: dates)
        return Parsed(
            cwd: head.cwd, entrypoint: head.entrypoint, title: tail.customTitle ?? head.title,
            startedAt: head.startedAt, turn: tail.turn
        )
    }

    private struct Head {
        var cwd: String
        var entrypoint: String
        var startedAt: Date
        var title: String?
    }

    /// Reads from the start until the first record with a cwd and the first real user prompt are found.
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
                guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
                if head == nil, let cwd = object["cwd"] as? String {
                    head = Head(
                        cwd: cwd,
                        entrypoint: object["entrypoint"] as? String ?? "",
                        startedAt: dates.parse(object["timestamp"] as? String) ?? .distantPast,
                        title: nil
                    )
                }
                if head != nil, head?.title == nil, let prompt = humanPrompt(object) {
                    head?.title = String(prompt.prefix(140))
                    return head
                }
            }
        }
        return head
    }

    /// The first line of a real human prompt, or nil for tool results, meta, local-command, and sidechain records.
    private static func humanPrompt(_ object: [String: Any]) -> String? {
        guard object["type"] as? String == "user", object["isSidechain"] as? Bool != true,
              object["isMeta"] as? Bool != true,
              let message = object["message"] as? [String: Any], let content = message["content"] as? String
        else { return nil }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        // Slash commands and their output are stored as tagged user messages.
        if trimmed.isEmpty || trimmed.hasPrefix("<") { return nil }
        return trimmed.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? trimmed
    }

    private struct Tail {
        var turn: Turn?
        var customTitle: String?
    }

    /// Walks backwards in growing windows until the last turn state and its prompt are found.
    private static func readTail(_ handle: FileHandle, size: Int, dates: DateParser) -> Tail {
        var window = 256 * 1024
        while true {
            let length = min(window, size)
            let offset = size - length
            try? handle.seek(toOffset: UInt64(offset))
            guard let data = try? handle.read(upToCount: length) else { return Tail() }
            var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
            if offset > 0, !lines.isEmpty { lines.removeFirst() } // partial first line

            var tail = Tail()
            var last: (working: Bool, at: Date)?
            var promptAt: Date?
            for line in lines.reversed() {
                guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
                if tail.customTitle == nil, object["type"] as? String == "custom-title",
                   let title = object["customTitle"] as? String, !title.isEmpty {
                    tail.customTitle = title
                }
                if last == nil, let end = turnRecord(object, dates: dates) { last = end }
                if promptAt == nil, humanPrompt(object) != nil || isInterrupt(object) {
                    promptAt = dates.parse(object["timestamp"] as? String)
                }
                if last != nil, promptAt != nil, tail.customTitle != nil { break }
            }
            // A finished turn needs no prompt time; a working turn that starts before the window grows it.
            if let last, promptAt != nil || !last.working || offset == 0 || window >= tailLimit {
                tail.turn = Turn(working: last.working, at: last.at, promptAt: promptAt ?? last.at)
                return tail
            }
            if offset == 0 || window >= tailLimit { return tail }
            window *= 4
        }
    }

    /// A conversational record, as (is the turn still in flight, when). Nil for everything else.
    private static func turnRecord(_ object: [String: Any], dates: DateParser) -> (working: Bool, at: Date)? {
        guard let type = object["type"] as? String, type == "user" || type == "assistant",
              object["isSidechain"] as? Bool != true, object["isMeta"] as? Bool != true,
              let message = object["message"] as? [String: Any],
              let at = dates.parse(object["timestamp"] as? String)
        else { return nil }
        if type == "assistant" {
            let stop = message["stop_reason"] as? String
            return (working: stop == nil || stop == "tool_use", at: at)
        }
        if isInterrupt(object) { return (working: false, at: at) }
        if let text = message["content"] as? String, text.hasPrefix("<") { return nil } // local command output
        return (working: true, at: at)
    }

    private static func isInterrupt(_ object: [String: Any]) -> Bool {
        guard object["type"] as? String == "user", let message = object["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]]
        else { return false }
        return content.contains { ($0["text"] as? String)?.hasPrefix("[Request interrupted by user") == true }
    }
}
