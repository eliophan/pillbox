import Foundation

public enum HookInstaller {
    public enum Source: String { case claude, codex }
    public enum Action { case install, uninstall }
    public enum Error: Swift.Error { case invalidConfiguration, invalidExecutable }

    public static func transform(_ contents: String, source: Source, action: Action, executable: String) throws -> String {
        guard executable.hasPrefix("/"), !executable.contains("\n") else { throw Error.invalidExecutable }
        let input = contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}" : contents
        guard var root = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any] else { throw Error.invalidConfiguration }
        guard root["hooks"] == nil || root["hooks"] is [String: Any] else { throw Error.invalidConfiguration }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        let events = source == .claude ? ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Notification", "Stop", "SessionEnd"] : ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Stop"]
        let quoted = "'" + executable.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let command = "\(quoted) \(source.rawValue) # pillbox-hook-v1"
        var changed = false
        for event in events {
            guard hooks[event] == nil || hooks[event] is [Any] else { throw Error.invalidConfiguration }
            var entries = hooks[event] as? [Any] ?? []
            func owned(_ value: Any) -> Bool {
                guard let entry = value as? [String: Any], entry.count == 1,
                      let commands = entry["hooks"] as? [[String: Any]], commands.count == 1,
                      commands[0].count == 2, commands[0]["type"] as? String == "command",
                      let value = commands[0]["command"] as? String else { return false }
                return value.hasSuffix(" \(source.rawValue) # pillbox-hook-v1")
            }
            switch action {
            case .install:
                if !entries.contains(where: owned) {
                    entries.append(["hooks": [["type": "command", "command": command]]])
                    changed = true
                }
            case .uninstall:
                let count = entries.count
                entries.removeAll(where: owned)
                if entries.count != count { changed = true }
            }
            if entries.isEmpty && hooks[event] == nil { continue }
            if entries.isEmpty && changed { hooks.removeValue(forKey: event) } else { hooks[event] = entries }
        }
        guard changed else { return contents }
        if hooks.isEmpty { root.removeValue(forKey: "hooks") } else { root["hooks"] = hooks }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self) + "\n"
    }
}
