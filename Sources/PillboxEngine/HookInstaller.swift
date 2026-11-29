import Foundation

public enum HookInstaller {
    public enum Source: String { case claude, codex }
    public enum Action { case install, uninstall }
    public enum Error: Swift.Error { case invalidConfiguration, invalidExecutable }

    public static func transform(_ contents: String, source: Source, action: Action, executable: String) throws -> String {
        guard executable.hasPrefix("/"), !executable.contains("\n"), !executable.contains("\r") else { throw Error.invalidExecutable }
        let input = contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}" : contents
        guard (try? JSONSerialization.jsonObject(with: Data(input.utf8))) is [String: Any] else { throw Error.invalidConfiguration }
        let bytes = Array(input.utf8)
        var parser = JSONRanges(bytes: bytes)
        let root = try parser.value()
        parser.space()
        guard parser.index == bytes.count else { throw Error.invalidConfiguration }
        guard let rootMembers = root.members else { throw Error.invalidConfiguration }
        let hooksMember = rootMembers.first { $0.key == "hooks" }
        if let hooksMember, hooksMember.value.members == nil { throw Error.invalidConfiguration }
        let hookMembers = hooksMember?.value.members ?? []
        let events = source == .claude ? ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Notification", "Stop", "SessionEnd"] : ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Stop"]
        let suffix = " \(source.rawValue) # pillbox-hook-v1"
        let quoted = "'" + executable.replacingOccurrences(of: "'", with: "'\\''") + "'"
        typealias Edit = (Range<Int>, String)
        var edits: [Edit] = []
        func stringValue(_ node: JSONNode?) -> String? {
            guard let node else { return nil }
            return try? JSONSerialization.jsonObject(with: Data(bytes[node.start..<node.end]), options: .fragmentsAllowed) as? String
        }
        func owned(_ node: JSONNode) -> String? {
            guard let entry = node.members, entry.count == 1, entry[0].key == "hooks",
                  let commands = entry[0].value.elements, commands.count == 1,
                  let fields = commands[0].members, fields.count == 2,
                  stringValue(fields.first(where: { $0.key == "type" })?.value) == "command",
                  let command = stringValue(fields.first(where: { $0.key == "command" })?.value), command.hasSuffix(suffix) else { return nil }
            return command
        }
        func encoded(_ text: String) -> String {
            let data = try! JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])
            return String(decoding: data, as: UTF8.self)
        }
        func entry(_ eventCreated: Bool) -> String {
            let flags = "pillbox-created-\(hooksMember == nil ? 1 : 0)\(eventCreated ? 1 : 0)\(contents.isEmpty ? 1 : 0)"
            let whitespace = contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? " pillbox-whitespace-\(Data(contents.utf8).base64EncodedString()) " : " "
            let command = "\(quoted) \(source.rawValue) # \(flags)\(whitespace)\(suffix)"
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
        var originalWhitespace: String?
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
                if let command = ownedCommands.first, let range = command.range(of: "pillbox-whitespace-") {
                    let encoded = command[range.upperBound...].prefix { $0 != " " }
                    if let data = Data(base64Encoded: String(encoded)) { originalWhitespace = String(data: data, encoding: .utf8) }
                }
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
        if action == .uninstall && ((try? JSONSerialization.jsonObject(with: Data(result.utf8))) as? [String: Any])?.isEmpty == true {
            if let originalWhitespace, let open = result.firstIndex(of: "{"), let close = result.lastIndex(of: "}") {
                return originalWhitespace + result[..<open] + result[result.index(after: open)..<close] + result[result.index(after: close)...]
            }
            if createdFile { return "" }
        }
        return result
    }

}
private enum JSONParseError: Error { case invalid }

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
                guard !members.contains(where: { $0.key == key }) else { throw JSONParseError.invalid }
                members.append(.init(key: key, start: memberStart, value: child)); space()
                if index < bytes.count && bytes[index] == 44 {
                    index += 1; space()
                    guard index < bytes.count, bytes[index] != 125 else { throw JSONParseError.invalid }
                } else { break }
            }
            guard index < bytes.count, bytes[index] == 125 else { throw JSONParseError.invalid }
            index += 1; return JSONNode(start: start, end: index, members: members, elements: nil)
        }
        if bytes[index] == 91 {
            index += 1; space(); var elements: [JSONNode] = []
            while index < bytes.count && bytes[index] != 93 {
                elements.append(try value()); space()
                if index < bytes.count && bytes[index] == 44 {
                    index += 1; space()
                    guard index < bytes.count, bytes[index] != 93 else { throw JSONParseError.invalid }
                } else { break }
            }
            guard index < bytes.count, bytes[index] == 93 else { throw JSONParseError.invalid }
            index += 1; return JSONNode(start: start, end: index, members: nil, elements: elements)
        }
        if bytes[index] == 34 { _ = try string() }
        else { while index < bytes.count && ![9, 10, 13, 32, 44, 93, 125].contains(bytes[index]) { index += 1 } }
        return JSONNode(start: start, end: index, members: nil, elements: nil)
    }
}
