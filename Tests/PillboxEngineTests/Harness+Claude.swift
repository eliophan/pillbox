import Foundation
import PillboxEngine

extension Harness {
    func claudeEngine() -> Engine {
        Engine(sources: [ClaudeSource()], environment: environment)
    }

    /// Writes `<root>/.claude/projects/<escaped cwd>/<id>.jsonl` with its mtime set to `start`.
    @discardableResult
    func writeTranscript(
        id: String = "6a1d0c1e-2b4f-4c55-9a51-0e3b7f6d9c01",
        cwd: String = "/Users/dev/atlas",
        at start: Date? = nil,
        lines: [String] = []
    ) -> URL {
        let start = start ?? now
        let url = transcriptURL(id: id, cwd: cwd)
        try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        try! FileManager.default.setAttributes([.modificationDate: start], ofItemAtPath: url.path)
        return url
    }

    func transcriptURL(id: String, cwd: String) -> URL {
        let escaped = cwd.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ".", with: "-")
        return root.appendingPathComponent(".claude/projects/\(escaped)/\(id).jsonl")
    }
}

/// Real-shaped Claude Code transcript lines (shapes read from `~/.claude/projects`).
struct Transcript {
    var cwd = "/Users/dev/atlas"
    var entrypoint = "cli"
    var sessionId = "6a1d0c1e-2b4f-4c55-9a51-0e3b7f6d9c01"

    private func json(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    private func record(_ type: String, at: Date, _ fields: [String: Any]) -> String {
        var object: [String: Any] = [
            "type": type, "timestamp": Rollout.iso(at), "isSidechain": false, "userType": "external",
            "entrypoint": entrypoint, "cwd": cwd, "sessionId": sessionId, "version": "2.1.314",
        ]
        object.merge(fields) { $1 }
        return json(object)
    }

    func prompt(_ text: String, at: Date, meta: Bool = false) -> String {
        record("user", at: at, ["message": ["role": "user", "content": text], "isMeta": meta])
    }

    func toolResult(id: String = "toolu_01", at: Date) -> String {
        record("user", at: at, ["message": [
            "role": "user",
            "content": [["type": "tool_result", "tool_use_id": id, "content": "ok"]],
        ] as [String: Any]])
    }

    /// An assistant record. Real transcripts write one per content block; only the last has a stop reason.
    func assistant(stopReason: String?, toolID: String? = nil, at: Date, sidechain: Bool = false) -> String {
        let block: [String: Any] = stopReason == "tool_use" || toolID != nil
            ? ["type": "tool_use", "id": toolID ?? "toolu_01", "name": "Bash", "input": ["command": "ls"]]
            : ["type": "text", "text": "Working on it."]
        return record("assistant", at: at, [
            "isSidechain": sidechain,
            "message": [
                "role": "assistant", "model": "claude-opus-5-5", "content": [block],
                "stop_reason": stopReason ?? NSNull(),
            ] as [String: Any],
        ])
    }

    /// An `Agent` subagent call. A background one is answered at once and reports back later.
    func agentCall(id: String, background: Bool = false, at: Date) -> String {
        var input: [String: Any] = ["description": "Review the diff", "prompt": "Review it", "subagent_type": "general-purpose"]
        if background { input["run_in_background"] = true }
        return record("assistant", at: at, [
            "message": [
                "role": "assistant", "model": "claude-opus-5-5",
                "content": [["type": "tool_use", "id": id, "name": "Agent", "input": input]],
                "stop_reason": "tool_use",
            ] as [String: Any],
        ])
    }

    /// The user record Claude Code writes when a background task finishes.
    func taskNotification(toolUseID: String, at: Date) -> String {
        record("user", at: at, ["message": [
            "role": "user",
            "content": "<task-notification>\n<task-id>b1</task-id>\n<tool-use-id>\(toolUseID)</tool-use-id>\n<status>completed</status>\n</task-notification>",
        ]])
    }

    func customTitle(_ title: String) -> String {
        json(["type": "custom-title", "customTitle": title, "sessionId": sessionId])
    }

    func stopHookSummary(at: Date) -> String {
        record("system", at: at, ["subtype": "stop_hook_summary", "hookCount": 2])
    }

    func lastPrompt(_ text: String) -> String {
        json(["type": "last-prompt", "lastPrompt": text, "leafUuid": "x", "sessionId": sessionId])
    }
}
