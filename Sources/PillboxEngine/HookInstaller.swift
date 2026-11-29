import Foundation

public enum HookInstaller {
    public enum Source: String { case claude, codex }
    public enum Action { case install, uninstall }
    public enum Error: Swift.Error { case invalidConfiguration, invalidExecutable }

    public static func transform(_ contents: String, source: Source, action: Action, executable: String) throws -> String {
        guard executable.hasPrefix("/"), !executable.contains("\n"), !executable.contains("\r") else { throw Error.invalidExecutable }
        let input = contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}" : contents
        guard let parsed = try? OrderedJSON.parse(input), case .object(var root, _) = parsed else { throw Error.invalidConfiguration }
        let hooksIndex = root.firstIndex { $0.0 == "hooks" }
        var hooks: [(String, OrderedJSON)] = []
        if let hooksIndex {
            guard case .object(let existing, _) = root[hooksIndex].1 else { throw Error.invalidConfiguration }
            hooks = existing
        }
        let events = source == .claude ? ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Notification", "Stop", "SessionEnd"] : ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Stop"]
        let quoted = "'" + executable.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let suffix = " \(source.rawValue) # pillbox-hook-v1"
        var changed = false
        var removeCreatedHooks = false
        for event in events {
            let eventIndex = hooks.firstIndex { $0.0 == event }
            var entries: [OrderedJSON] = []
            if let eventIndex {
                guard case .array(let existing, _) = hooks[eventIndex].1 else { throw Error.invalidConfiguration }
                entries = existing
            }
            func owned(_ value: OrderedJSON) -> String? {
                guard case .object(let entry, _) = value, entry.count == 1, entry[0].0 == "hooks",
                      case .array(let commands, _) = entry[0].1, commands.count == 1,
                      case .object(let fields, _) = commands[0], fields.count == 2,
                      fields.first(where: { $0.0 == "type" })?.1.stringValue == "command",
                      let command = fields.first(where: { $0.0 == "command" })?.1.stringValue,
                      command.hasSuffix(suffix) else { return nil }
                return command
            }
            switch action {
            case .install:
                if !entries.contains(where: { owned($0) != nil }) {
                    // Flags preserve pre-existing empty containers on uninstall.
                    let flags = "pillbox-created-\(hooksIndex == nil ? 1 : 0)\(eventIndex == nil ? 1 : 0)"
                    let command = "\(quoted) \(source.rawValue) # \(flags)\(suffix)"
                    entries.append(.object([("hooks", .array([.object([("type", .string("command")), ("command", .string(command))], nil)], nil))], nil))
                    if let eventIndex { hooks[eventIndex].1 = .array(entries, nil) }
                    else { hooks.append((event, .array(entries, nil))) }
                    changed = true
                }
            case .uninstall:
                let ownedCommands = entries.compactMap(owned)
                guard !ownedCommands.isEmpty else { continue }
                entries.removeAll { owned($0) != nil }
                let createdEvent = ownedCommands.contains { $0.contains("# pillbox-created-01" + suffix) || $0.contains("# pillbox-created-11" + suffix) }
                removeCreatedHooks = removeCreatedHooks || ownedCommands.contains { $0.contains("# pillbox-created-1") }
                if let eventIndex {
                    if entries.isEmpty && createdEvent { hooks.remove(at: eventIndex) }
                    else { hooks[eventIndex].1 = .array(entries, nil) }
                }
                changed = true
            }
        }
        guard changed else { return contents }
        if let hooksIndex {
            if hooks.isEmpty && removeCreatedHooks { root.remove(at: hooksIndex) }
            else { root[hooksIndex].1 = .object(hooks, nil) }
        } else { root.append(("hooks", .object(hooks, nil))) }
        return OrderedJSON.object(root, nil).render() + "\n"
    }
}
import Foundation

// Raw fragments retain the spelling of values we do not modify.
private enum JSONParseError: Error { case invalid }

indirect enum OrderedJSON {
    case object([(String, OrderedJSON)], String?)
    case array([OrderedJSON], String?)
    case scalar(String)

    static func parse(_ text: String) throws -> OrderedJSON {
        var parser = Parser(bytes: Array(text.utf8))
        let result = try parser.value()
        parser.space()
        guard parser.index == parser.bytes.count else { throw JSONParseError.invalid }
        return result
    }

    static func string(_ value: String) -> OrderedJSON {
        let data = try! JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return .scalar(String(decoding: data, as: UTF8.self))
    }

    var stringValue: String? {
        guard case .scalar(let raw) = self,
              let value = try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: .fragmentsAllowed) as? String else { return nil }
        return value
    }

    func render(_ depth: Int = 0) -> String {
        let indent = String(repeating: "  ", count: depth)
        let child = indent + "  "
        switch self {
        case .scalar(let raw): return raw
        case .object(_, let raw?) , .array(_, let raw?): return raw
        case .object(let pairs, nil):
            guard !pairs.isEmpty else { return "{}" }
            return "{\n" + pairs.map { child + OrderedJSON.string($0.0).render() + ": " + $0.1.render(depth + 1) }.joined(separator: ",\n") + "\n" + indent + "}"
        case .array(let values, nil):
            guard !values.isEmpty else { return "[]" }
            return "[\n" + values.map { child + $0.render(depth + 1) }.joined(separator: ",\n") + "\n" + indent + "]"
        }
    }

    private struct Parser {
        let bytes: [UInt8]
        var index = 0
        mutating func space() { while index < bytes.count && [9, 10, 13, 32].contains(bytes[index]) { index += 1 } }
        mutating func value() throws -> OrderedJSON {
            space()
            let start = index
            guard index < bytes.count else { throw JSONParseError.invalid }
            if bytes[index] == 123 {
                index += 1; space()
                var pairs: [(String, OrderedJSON)] = []
                if !take(125) {
                    repeat {
                        space(); let keyRaw = try tokenString()
                        guard let key = try? JSONSerialization.jsonObject(with: Data(keyRaw.utf8), options: .fragmentsAllowed) as? String,
                              !pairs.contains(where: { $0.0 == key }) else { throw JSONParseError.invalid }
                        space(); guard take(58) else { throw JSONParseError.invalid }
                        pairs.append((key, try value())); space()
                        if take(125) { break }
                        guard take(44) else { throw JSONParseError.invalid }
                    } while true
                }
                return .object(pairs, raw(start))
            }
            if bytes[index] == 91 {
                index += 1; space()
                var values: [OrderedJSON] = []
                if !take(93) {
                    repeat {
                        values.append(try value()); space()
                        if take(93) { break }
                        guard take(44) else { throw JSONParseError.invalid }
                    } while true
                }
                return .array(values, raw(start))
            }
            if bytes[index] == 34 { return .scalar(try tokenString()) }
            while index < bytes.count && ![9, 10, 13, 32, 44, 93, 125].contains(bytes[index]) { index += 1 }
            let token = raw(start)
            guard !token.isEmpty, (try? JSONSerialization.jsonObject(with: Data(token.utf8), options: .fragmentsAllowed)) != nil else { throw JSONParseError.invalid }
            return .scalar(token)
        }
        mutating func tokenString() throws -> String {
            let start = index
            guard take(34) else { throw JSONParseError.invalid }
            var escaped = false
            while index < bytes.count {
                let byte = bytes[index]; index += 1
                if escaped { escaped = false; continue }
                if byte == 92 { escaped = true; continue }
                if byte == 34 {
                    let token = raw(start)
                    guard (try? JSONSerialization.jsonObject(with: Data(token.utf8), options: .fragmentsAllowed)) is String else { throw JSONParseError.invalid }
                    return token
                }
            }
            throw JSONParseError.invalid
        }
        mutating func take(_ byte: UInt8) -> Bool {
            guard index < bytes.count, bytes[index] == byte else { return false }
            index += 1; return true
        }
        func raw(_ start: Int) -> String { String(decoding: bytes[start..<index], as: UTF8.self) }
    }
}
