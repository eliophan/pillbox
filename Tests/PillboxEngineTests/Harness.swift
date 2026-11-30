import Foundation
import PillboxEngine

/// A fake agent data root in a temp directory, plus a fake process list and clock.
/// Rollout lines mirror the shapes of real `~/.codex/sessions` files.
final class Harness: @unchecked Sendable {
    let root: URL
    private let lock = NSLock()
    private var _now: Date
    private var _processes: [RunningProcess] = []

    static let t0 = Date(timeIntervalSince1970: 1_795_949_530) // 2026-11-29T10:52:10Z

    init(now: Date = Harness.t0) {
        _now = now
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pillbox-tests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var now: Date {
        get { lock.withLock { _now } }
        set { lock.withLock { _now = newValue } }
    }

    var processes: [RunningProcess] {
        get { lock.withLock { _processes } }
        set { lock.withLock { _processes = newValue } }
    }

    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }

    /// Focus / Do Not Disturb or a full screen app in front.
    var suppressExpansion: Bool {
        get { lock.withLock { _suppress } }
        set { lock.withLock { _suppress = newValue } }
    }
    private var _suppress = false

    var environment: EngineEnvironment {
        EngineEnvironment(
            dataRoot: root, processes: { [self] in processes }, now: { [self] in now },
            suppressExpansion: { [self] in suppressExpansion }
        )
    }

    func engine() -> Engine {
        Engine(sources: [CodexSource()], environment: environment)
    }

    // MARK: Rollout files

    @discardableResult
    func writeRollout(
        id: String = "01a226ef-0c48-7c13-b969-6cdb74e5c4b3",
        cwd: String = "/Users/dev/atlas",
        originator: String = "codex_cli_rs",
        at start: Date? = nil,
        threadSource: String? = nil,
        lines: [String] = []
    ) -> URL {
        let start = start ?? now
        let url = rolloutURL(id: id)
        try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let body = ([Rollout.sessionMeta(id: id, cwd: cwd, originator: originator, at: start, threadSource: threadSource)] + lines).joined(separator: "\n") + "\n"
        try! body.write(to: url, atomically: true, encoding: .utf8)
        try! FileManager.default.setAttributes([.modificationDate: start], ofItemAtPath: url.path)
        return url
    }

    func append(_ lines: [String], to url: URL, touch: Date? = nil) {
        let handle = try! FileHandle(forWritingTo: url)
        try! handle.seekToEnd()
        try! handle.write(contentsOf: Data((lines.joined(separator: "\n") + "\n").utf8))
        try! handle.close()
        try! FileManager.default.setAttributes([.modificationDate: touch ?? now], ofItemAtPath: url.path)
    }

    func rolloutURL(id: String) -> URL {
        root.appendingPathComponent(".codex/sessions/2026/11/29/rollout-2026-11-29T10-52-10-\(id).jsonl")
    }
}

/// Real-shaped rollout lines.
enum Rollout {
    static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    private static func json(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    /// The first line of every rollout. `base_instructions` is large in real files.
    static func sessionMeta(id: String, cwd: String, originator: String, at: Date, threadSource: String? = nil) -> String {
        var payload: [String: Any] = [
            "id": id, "session_id": id, "timestamp": iso(at), "cwd": cwd,
            "originator": originator, "cli_version": "0.170.0", "source": "cli",
            "model_provider": "openai",
            "base_instructions": ["text": String(repeating: "You are Codex. ", count: 4000)],
        ]
        if let threadSource { payload["thread_source"] = threadSource }
        return json(["timestamp": iso(at), "ordinal": 0, "type": "session_meta", "payload": payload])
    }

    /// A multi-agent `wait_agent` call, as Codex records it while it blocks on spawned subagents.
    static func waitAgent(id: String, at: Date) -> String {
        json([
            "timestamp": iso(at), "type": "response_item",
            "payload": ["type": "function_call", "name": "wait_agent", "namespace": "collaboration", "call_id": id,
                        "arguments": "{\"timeout_ms\":10000}", "status": "completed"],
        ])
    }

    static func taskStarted(at: Date, turn: String = "01a226ef-0cd1-7d02-b818-0005d66bcde0") -> String {
        json([
            "timestamp": iso(at), "type": "event_msg",
            "payload": [
                "type": "task_started", "turn_id": turn, "started_at": Int(at.timeIntervalSince1970),
                "model_context_window": 258_400, "collaboration_mode_kind": "default",
            ] as [String: Any],
        ])
    }

    static func taskComplete(at: Date, turn: String = "01a226ef-0cd1-7d02-b818-0005d66bcde0") -> String {
        json([
            "timestamp": iso(at), "type": "event_msg",
            "payload": [
                "type": "task_complete", "turn_id": turn, "last_agent_message": NSNull(),
                "completed_at": Int(at.timeIntervalSince1970),
            ] as [String: Any],
        ])
    }

    static func turnAborted(at: Date) -> String {
        json(["timestamp": iso(at), "type": "event_msg", "payload": ["type": "turn_aborted", "reason": "interrupted"]])
    }

    static func tokenCount(at: Date) -> String {
        json(["timestamp": iso(at), "type": "event_msg", "payload": ["type": "token_count", "info": NSNull()] as [String: Any]])
    }

    /// `custom` selects the custom tool variant.
    static func functionCall(id: String = "call_01", at: Date, custom: Bool = false) -> String {
        json([
            "timestamp": iso(at), "type": "response_item",
            "payload": custom
                ? ["type": "custom_tool_call", "name": "apply_patch", "call_id": id, "input": "*** Begin Patch", "status": "completed"]
                : ["type": "function_call", "name": "exec_command", "call_id": id,
                   "arguments": "{\"cmd\":\"ls\"}", "status": "completed"] as [String: Any],
        ])
    }

    /// The output record Codex writes once a call has run; `custom` selects the custom tool variant.
    static func toolOutput(id: String = "call_01", at: Date, custom: Bool = false) -> String {
        json([
            "timestamp": iso(at), "type": "response_item",
            "payload": [
                "type": custom ? "custom_tool_call_output" : "function_call_output", "call_id": id,
                "output": [["type": "input_text", "text": "ok"]],
            ] as [String: Any],
        ])
    }

    static func userMessage(_ text: String, at: Date) -> String {
        json([
            "timestamp": iso(at), "type": "response_item",
            "payload": [
                "type": "message", "role": "user",
                "content": [["type": "input_text", "text": text]],
            ] as [String: Any],
        ])
    }
}
