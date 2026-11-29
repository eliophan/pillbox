import Foundation

/// Verification path for fixture trees: sessions and flags read from `<root>/pillbox-debug.json`,
/// rewritten at runtime to trigger needs-you and done events.
///
///     { "suppressExpansion": false,
///       "sessions": [ { "id": "x", "product": "claude", "host": "terminal", "project": "atlas",
///                       "title": "Fix login", "state": "approval" } ] }
///
/// `state` is one of `working`, `approval`, `input`, `done`.
public struct DebugSource: AgentSource {
    public static let fileName = "pillbox-debug.json"

    public init() {}

    public func sessions(in environment: EngineEnvironment) -> [AgentSession] {
        guard let file = Self.load(environment.dataRoot) else { return [] }
        let now = environment.now()
        return file.sessions.compactMap { entry in
            guard let product = Product(rawValue: entry.product), let state = entry.sessionState else { return nil }
            let host: Host = switch entry.host { case "app": .app; case "t3": .t3; default: .terminal }
            return AgentSession(
                id: entry.id, product: product, host: host, project: entry.project, title: entry.title,
                state: state, started: now.addingTimeInterval(-120), changed: now
            )
        }
    }

    static func flag(in root: URL) -> Bool { load(root)?.suppress ?? false }

    private static func load(_ root: URL) -> File? {
        (try? Data(contentsOf: root.appendingPathComponent(fileName))).flatMap { try? JSONDecoder().decode(File.self, from: $0) }
    }

    private struct File: Decodable {
        var suppressExpansion: Bool?
        var sessions: [Entry]
        var suppress: Bool { suppressExpansion ?? false }
    }

    private struct Entry: Decodable {
        var id: String, product: String, host: String, project: String, title: String, state: String
        var sessionState: SessionState? {
            switch state {
            case "working": .working
            case "approval": .needsYou(.approval)
            case "input": .needsYou(.input)
            case "done": .done
            default: nil
            }
        }
    }
}
