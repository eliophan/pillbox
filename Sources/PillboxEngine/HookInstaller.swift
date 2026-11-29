import Foundation

public enum HookInstaller {
    public enum Source: String { case claude, codex }
    public enum Action { case install, uninstall }
    public enum Error: Swift.Error { case invalidConfiguration, invalidExecutable }

    public static func transform(_ contents: String, source: Source, action: Action, executable: String) throws -> String {
        guard executable.hasPrefix("/"), !executable.contains("\n"), !executable.contains("\r") else { throw Error.invalidExecutable }
        let input = contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}" : contents
        guard let parsed = try? OrderedJSON.parse(input), case .object = parsed else { throw Error.invalidConfiguration }
        let bytes = Array(input.utf8)
        var parser = JSONRanges(bytes: bytes)
        let root = try parser.value()
        guard let rootMembers = root.members else { throw Error.invalidConfiguration }
        let hooksMember = rootMembers.first { $0.key == "hooks" }
        if let hooksMember, hooksMember.value.members == nil { throw Error.invalidConfiguration }
        let hookMembers = hooksMember?.value.members ?? []
        let events = source == .claude ? ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Notification", "Stop", "SessionEnd"] : ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Stop"]
        let suffix = " \(source.rawValue) # pillbox-hook-v1"
        let quoted = "'" + executable.replacingOccurrences(of: "'", with: "'\\''") + "'"
        typealias Edit = (Range<Int>, String)
        var edits: [Edit] = []
        func raw(_ node: JSONNode) -> String { String(decoding: bytes[node.start..<node.end], as: UTF8.self) }
        func owned(_ node: JSONNode) -> String? {
            guard let value = try? OrderedJSON.parse(raw(node)), case .object(let entry, _) = value, entry.count == 1, entry[0].0 == "hooks",
                  case .array(let commands, _) = entry[0].1, commands.count == 1,
                  case .object(let fields, _) = commands[0], fields.count == 2,
                  fields.first(where: { $0.0 == "type" })?.1.stringValue == "command",
                  let command = fields.first(where: { $0.0 == "command" })?.1.stringValue, command.hasSuffix(suffix) else { return nil }
            return command
        }
        func encoded(_ text: String) -> String { OrderedJSON.string(text).render() }
        func entry(_ eventCreated: Bool) -> String {
            let flags = "pillbox-created-\(hooksMember == nil ? 1 : 0)\(eventCreated ? 1 : 0)\(contents.isEmpty ? 1 : 0)"
            let command = "\(quoted) \(source.rawValue) # \(flags)\(suffix)"
            return "{\"hooks\":[{\"type\":\"command\",\"command\":\(encoded(command))}]}"
        }
        func insertion(_ node: JSONNode, ends: [Int], text: String) {
            let point = ends.last ?? (node.start + 1)
            edits.append((point..<point, (ends.isEmpty ? "" : ",") + text))
        }
        func remove(_ nodes: [(Int, Int)], selected: Set<Int>) {
            var i = 0
            while i < nodes.count {
                guard selected.contains(i) else { i += 1; continue }
                let first = i
                while i + 1 < nodes.count && selected.contains(i + 1) { i += 1 }
                let last = i
                let start = first > 0 ? nodes[first - 1].1 : nodes[first].0
                let end = first > 0 ? nodes[last].1 : (last + 1 < nodes.count ? nodes[last + 1].0 : nodes[last].1)
                edits.append((start..<end, "")); i += 1
            }
        }
        var newEvents: [String] = []
        var removeEvents = Set<Int>()
        var createdHooks = false
        var createdFile = false
        for event in events {
            guard let index = hookMembers.firstIndex(where: { $0.key == event }) else {
                if action == .install { newEvents.append("\(encoded(event)):[\(entry(true))]") }
                continue
            }
            let array = hookMembers[index].value
            guard let elements = array.elements else { throw Error.invalidConfiguration }
            let commands = elements.map(owned)
            if action == .install {
                if commands.allSatisfy({ $0 == nil }) { insertion(array, ends: elements.map(\.end), text: entry(false)) }
            } else {
                let selected = Set(commands.indices.filter { commands[$0] != nil })
                if selected.isEmpty { continue }
                let ownedCommands = commands.compactMap { $0 }
                createdHooks = createdHooks || ownedCommands.contains { $0.contains("# pillbox-created-1") }
                createdFile = createdFile || ownedCommands.contains { $0.contains("# pillbox-created-111" + suffix) }
                let eventCreated = ownedCommands.contains { $0.contains("# pillbox-created-01") || $0.contains("# pillbox-created-11") }
                if selected.count == elements.count && eventCreated { removeEvents.insert(index) }
                else { remove(elements.map { ($0.start, $0.end) }, selected: selected) }
            }
        }
        if action == .install && !newEvents.isEmpty {
            if let hooks = hooksMember?.value { insertion(hooks, ends: hookMembers.map { $0.value.end }, text: newEvents.joined(separator: ",")) }
            else { insertion(root, ends: rootMembers.map { $0.value.end }, text: "\"hooks\":{\(newEvents.joined(separator: ","))}") }
        }
        if action == .uninstall && !removeEvents.isEmpty {
            if createdHooks && removeEvents.count == hookMembers.count, let index = rootMembers.firstIndex(where: { $0.key == "hooks" }) {
                remove(rootMembers.map { ($0.start, $0.value.end) }, selected: [index])
            } else { remove(hookMembers.map { ($0.start, $0.value.end) }, selected: removeEvents) }
        }
        guard !edits.isEmpty else { return contents }
        var output = bytes
        for (range, replacement) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) { output.replaceSubrange(range, with: replacement.utf8) }
        let result = String(decoding: output, as: UTF8.self)
        if action == .uninstall && createdFile && (try? OrderedJSON.parse(result)).map({ if case .object(let fields, _) = $0 { fields.isEmpty } else { false } }) == true { return "" }
        return result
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

private struct JSONNode {
    struct Member { let key: String; let start: Int; let value: JSONNode }
    let start: Int
    let end: Int
    let members: [Member]?
    let elements: [JSONNode]?
}

private struct JSONRanges {
    let bytes: [UInt8]
    var index = 0
    mutating func space() { while index < bytes.count && [9, 10, 13, 32].contains(bytes[index]) { index += 1 } }
    mutating func string() throws -> String {
        let start = index
        guard index < bytes.count, bytes[index] == 34 else { throw JSONParseError.invalid }
        index += 1
        var escape = false
        while index < bytes.count {
            let c = bytes[index]; index += 1
            if escape { escape = false; continue }
            if c == 92 { escape = true; continue }
            if c == 34 {
                guard let value = try? JSONSerialization.jsonObject(with: Data(bytes[start..<index]), options: .fragmentsAllowed) as? String else { throw JSONParseError.invalid }
                return value
            }
        }
        throw JSONParseError.invalid
    }
    mutating func value() throws -> JSONNode {
        space(); let start = index
        guard index < bytes.count else { throw JSONParseError.invalid }
        if bytes[index] == 123 {
            index += 1; space(); var members: [JSONNode.Member] = []
            while index < bytes.count && bytes[index] != 125 {
                space(); let memberStart = index; let key = try string(); space()
                guard index < bytes.count, bytes[index] == 58 else { throw JSONParseError.invalid }
                index += 1; let child = try value()
                members.append(.init(key: key, start: memberStart, value: child)); space()
                if index < bytes.count && bytes[index] == 44 { index += 1 } else { break }
            }
            guard index < bytes.count, bytes[index] == 125 else { throw JSONParseError.invalid }
            index += 1; return JSONNode(start: start, end: index, members: members, elements: nil)
        }
        if bytes[index] == 91 {
            index += 1; space(); var elements: [JSONNode] = []
            while index < bytes.count && bytes[index] != 93 {
                elements.append(try value()); space()
                if index < bytes.count && bytes[index] == 44 { index += 1 } else { break }
            }
            guard index < bytes.count, bytes[index] == 93 else { throw JSONParseError.invalid }
            index += 1; return JSONNode(start: start, end: index, members: nil, elements: elements)
        }
        if bytes[index] == 34 { _ = try string() }
        else { while index < bytes.count && ![9, 10, 13, 32, 44, 93, 125].contains(bytes[index]) { index += 1 } }
        return JSONNode(start: start, end: index, members: nil, elements: nil)
    }
}
