import Foundation

/// Passive Claude Code source: reads transcripts under `<dataRoot>/.claude/projects/*/*.jsonl` read-only.
///
/// - The last conversational record decides the state. An assistant record with a stop reason other
///   than `tool_use` ends the turn (done). A user prompt, a tool result, or an assistant record that is
///   still mid-turn means working. Bookkeeping records, meta/local-command messages, and sidechain
///   (sub-agent) records are skipped, so late or trailing writes never flip a finished turn.
/// - Nothing infers "done" from silence, so a long tool call with no transcript writes stays working.
/// - The engine uses the entrypoint and process snapshot to assign hosts and track liveness.
public final class ClaudeSource: FileSessionSource, @unchecked Sendable {
    private struct Parsed {
        var cwd: String
        var entrypoint: String
        var title: String?
        var startedAt: Date
        var turn: Turn?
    }

    private struct Turn {
        var working: Bool
        /// Blocked on `Agent` subagents: the turn waits only on foreground ones, or it ended while
        /// background ones it launched have not reported back.
        var waiting = false
        /// The latest conversational record.
        var at: Date
        /// The latest human prompt, when the turn is in flight.
        var promptAt: Date
        /// The latest tool result after the prompt: the agent resumed after a permission or tool wait.
        var progress: ClaudeToolProgress
    }

    private let lock = NSLock()
    private var cache = FileCache<Parsed>()
    private var subagentCache = FileCache<ClaudeToolProgress>()
    private var usedSubagents: Set<String> = []

    public init() {}

    public func sessions(in environment: EngineEnvironment) -> [AgentSession] {
        observations(in: environment, terminalProducts: []).rows
    }

    func observations(in environment: EngineEnvironment, terminalProducts: Set<String>)
        -> (rows: [AgentSession], olderFiles: [OlderSessionFile]) {
        let files = transcriptFiles(under: environment.dataRoot)
        return lock.withLock {
            usedSubagents.removeAll(keepingCapacity: true)
            let observations = scanSessionFiles(
                files, product: .claude, environment: environment, terminalProducts: terminalProducts,
                readLocation: Self.readLocation,
                load: session,
                loadDeferred: { file, now in self.lock.withLock { self.session(file, now: now) } },
                retain: { cache.retain($0) }
            )
            subagentCache.retain(usedSubagents)
            return observations
        }
    }

    private func session(_ file: TranscriptFile, now: Date) -> AgentSession? {
        let parsed = cache.value(path: file.path, modified: file.modified, size: file.size) {
            Self.parse(url: URL(fileURLWithPath: file.path))
        }
        guard let parsed, let turn = parsed.turn else { return nil }
        var row = Self.session(from: parsed, turn: turn, file: file, now: now)
        if turn.working || turn.waiting { row.subagentProgress = subagentProgress(for: file) }
        return row
    }

    private func subagentProgress(for parent: TranscriptFile) -> [String: ClaudeToolProgress] {
        let directory = URL(fileURLWithPath: parent.path).deletingPathExtension().appendingPathComponent("subagents")
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              let files = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
              ) else { return [:] }
        var progress: [String: ClaudeToolProgress] = [:]
        for file in files where file.pathExtension == "jsonl" && file.lastPathComponent.hasPrefix("agent-") {
            guard let values = try? file.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink == false,
                  let modified = values.contentModificationDate, let size = values.fileSize else { continue }
            usedSubagents.insert(file.path)
            let id = String(file.deletingPathExtension().lastPathComponent.dropFirst("agent-".count))
            progress[id] = subagentCache.value(path: file.path, modified: modified, size: size) {
                guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
                defer { try? handle.close() }
                return Self.readTail(handle, size: size, dates: DateParser(), subagent: true).turn?.progress
            }
        }
        return progress
    }

    // MARK: Session mapping

    private static func session(from parsed: Parsed, turn: Turn, file: TranscriptFile, now: Date) -> AgentSession {
        let project = URL(fileURLWithPath: parsed.cwd).lastPathComponent
        var session = AgentSession(
            id: file.sessionID,
            product: .claude,
            host: .terminal,
            project: project.isEmpty ? parsed.cwd : project,
            title: parsed.title,
            state: turn.waiting ? .waiting : turn.working ? .working : .done,
            started: turn.working || turn.waiting ? turn.promptAt : parsed.startedAt,
            // A working turn is active as long as the file changes; a finished one changed when it finished.
            // Clamped so a clock behind the file mtime (fixtures) never yields negative elapsed time.
            changed: min(turn.working || turn.waiting ? max(file.modified, turn.at) : turn.at, now),
            lastFileActivity: file.modified,
            sourceMarker: parsed.entrypoint, sourceSessionID: file.sourceID, sourceCwd: parsed.cwd
        )
        session.sourceStartedAt = parsed.startedAt
        session.turnEventAt = turn.working ? max(turn.promptAt, turn.progress.resumedAt ?? turn.promptAt) : turn.at
        session.openToolAt = turn.progress.openToolAt
        return session
    }

    // MARK: Files

    private struct TranscriptFile: SessionFile {
        var path: String
        var modified: Date
        var size: Int
        var sessionID: String { "claude:" + path }
        var sourceID: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }
    }

    private func transcriptFiles(under root: URL) -> [TranscriptFile] {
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
                      let modified = values.contentModificationDate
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
    private static func readLocation(_ path: String) -> (cwd: String, marker: String)? {
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { return nil }
        defer { try? handle.close() }
        guard let head = readHead(handle, dates: DateParser(), includeTitle: false) else { return nil }
        return (head.cwd, head.entrypoint)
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
                guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
                if head == nil, let cwd = object["cwd"] as? String {
                    head = Head(
                        cwd: cwd,
                        entrypoint: object["entrypoint"] as? String ?? "",
                        startedAt: dates.parse(object["timestamp"] as? String) ?? .distantPast,
                        title: nil
                    )
                    if !includeTitle { return head }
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
    private static func readTail(_ handle: FileHandle, size: Int, dates: DateParser, subagent: Bool = false) -> Tail {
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
            var batch = ToolBatch(subagent: subagent)
            var agents = AgentWaits()
            for line in lines.reversed() {
                guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
                if tail.customTitle == nil, object["type"] as? String == "custom-title",
                   let title = object["customTitle"] as? String, !title.isEmpty {
                    tail.customTitle = title
                }
                if last == nil, let end = turnRecord(object, dates: dates, subagent: subagent) { last = end }
                if promptAt == nil { batch.visit(object, dates: dates) }
                agents.visit(object, inTurn: promptAt == nil, dates: dates)
                if promptAt == nil, humanPrompt(object) != nil || isInterrupt(object) {
                    promptAt = dates.parse(object["timestamp"] as? String)
                }
            }
            // A finished turn needs no prompt time; a working turn that starts before the window grows it.
            if let last, promptAt != nil || !last.working || offset == 0 || window >= tailLimit {
                tail.turn = Turn(
                    working: last.working,
                    waiting: last.working ? agents.onlyForegroundAgentsOpen : agents.backgroundRunning(since: last.at),
                    at: last.at, promptAt: promptAt ?? last.at,
                    progress: batch.progress(startReached: offset == 0)
                )
                return tail
            }
            if offset == 0 || window >= tailLimit { return tail }
            window *= 4
        }
    }

    /// A conversational record, as (is the turn still in flight, when). Nil for everything else.
    private static func turnRecord(_ object: [String: Any], dates: DateParser, subagent: Bool) -> (working: Bool, at: Date)? {
        guard let type = object["type"] as? String, type == "user" || type == "assistant",
              (subagent || object["isSidechain"] as? Bool != true), object["isMeta"] as? Bool != true,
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

    /// Main-thread `tool_use` ids grouped into assistant batches, and the results that came back.
    /// Claude Code runs some tools in parallel, so one result does not mean the agent resumed; a batch
    /// is answered only once every call in it has its result. The agent has resumed once any batch in
    /// the turn is answered, so a newer batch that is still open never cancels an earlier resume.
    /// Fed records newest first; a user record ends the batch above it.
    private struct ToolBatch {
        let subagent: Bool
        private var calls: Set<String> = []
        private var results: [String: Date] = [:]
        private var answeredAt: Date?
        private var batchStartedAt: Date?
        private var newestOpenAt: Date?
        private var closed = false

        init(subagent: Bool) {
            self.subagent = subagent
        }

        mutating func visit(_ object: [String: Any], dates: DateParser) {
            guard !closed, let type = object["type"] as? String, type == "user" || type == "assistant",
                  (subagent || object["isSidechain"] as? Bool != true), object["isMeta"] as? Bool != true,
                  let message = object["message"] as? [String: Any]
            else { return }
            let blocks = message["content"] as? [[String: Any]] ?? []
            if type == "assistant" {
                for block in blocks where block["type"] as? String == "tool_use" {
                    if let id = block["id"] as? String {
                        calls.insert(id)
                        if let at = dates.parse(object["timestamp"] as? String) {
                            batchStartedAt = max(at, batchStartedAt ?? at)
                        }
                    }
                }
                return
            }
            if let text = message["content"] as? String, text.hasPrefix("<") { return } // local command output
            closeOpenBatch()
            let toolResults = blocks.filter { $0["type"] as? String == "tool_result" }
            if toolResults.isEmpty {
                closed = true
                return
            }
            let at = dates.parse(object["timestamp"] as? String)
            for block in toolResults {
                if let id = block["tool_use_id"] as? String, let at { results[id] = max(at, results[id] ?? at) }
            }
        }

        private mutating func closeOpenBatch() {
            if !calls.isEmpty, calls.allSatisfy({ results[$0] != nil }) {
                let landed = calls.compactMap { results[$0] }.max()
                answeredAt = [answeredAt, landed].compactMap { $0 }.max()
            } else if !calls.isEmpty, let started = batchStartedAt {
                newestOpenAt = max(started, newestOpenAt ?? started)
            }
            calls = []
            batchStartedAt = nil
        }

        /// When the latest answered batch's last result landed. The oldest batch counts only once the
        /// whole of it was seen: the prompt closed it, or the walk reached the start of the file.
        func progress(startReached: Bool) -> ClaudeToolProgress {
            var copy = self
            if closed || startReached { copy.closeOpenBatch() }
            return ClaudeToolProgress(resumedAt: copy.answeredAt, openToolAt: copy.newestOpenAt)
        }
    }

    /// `Agent` (formerly `Task`) subagent calls on the main thread. Fed records newest first.
    /// A foreground call stays open until its result arrives. A background call (`run_in_background`) is
    /// answered at once, and reports back later in a user record holding a `<task-notification>` with
    /// its `<tool-use-id>`.
    private struct AgentWaits {
        private var answered: Set<String> = []
        private var notified: Set<String> = []
        private var openForeground = 0
        private var openOther = 0
        private var background: [Date] = []

        /// The turn is in flight and every call it is still waiting on is a foreground subagent.
        var onlyForegroundAgentsOpen: Bool { openForeground > 0 && openOther == 0 }

        /// A background subagent launched in the two hours before the turn ended has not reported back.
        /// The bound keeps a lost notification from holding a session in Waiting forever.
        func backgroundRunning(since end: Date) -> Bool {
            background.contains { end.timeIntervalSince($0) < 2 * 3600 }
        }

        mutating func visit(_ object: [String: Any], inTurn: Bool, dates: DateParser) {
            guard let type = object["type"] as? String, type == "user" || type == "assistant",
                  object["isSidechain"] as? Bool != true,
                  let message = object["message"] as? [String: Any]
            else { return }
            let blocks = message["content"] as? [[String: Any]] ?? []
            if type == "user" {
                let texts = [message["content"] as? String] + blocks.map { $0["text"] as? String }
                for text in texts.compactMap({ $0 }) where text.contains("<task-notification>") {
                    notified.formUnion(Self.toolUseIDs(in: text))
                }
                for block in blocks where block["type"] as? String == "tool_result" {
                    if let id = block["tool_use_id"] as? String { answered.insert(id) }
                }
                return
            }
            for block in blocks where block["type"] as? String == "tool_use" {
                guard let id = block["id"] as? String else { continue }
                let name = block["name"] as? String
                let isAgent = name == "Agent" || name == "Task"
                let input = block["input"] as? [String: Any]
                if isAgent, input?["run_in_background"] as? Bool == true {
                    if !notified.contains(id), let at = dates.parse(object["timestamp"] as? String) { background.append(at) }
                } else if inTurn, !answered.contains(id) {
                    if isAgent { openForeground += 1 } else { openOther += 1 }
                }
            }
        }

        private static func toolUseIDs(in text: String) -> [String] {
            text.components(separatedBy: "<tool-use-id>").dropFirst().compactMap {
                $0.components(separatedBy: "</tool-use-id>").first
            }
        }
    }

    private static func isInterrupt(_ object: [String: Any]) -> Bool {
        guard object["type"] as? String == "user", let message = object["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]]
        else { return false }
        return content.contains { ($0["text"] as? String)?.hasPrefix("[Request interrupted by user") == true }
    }
}
