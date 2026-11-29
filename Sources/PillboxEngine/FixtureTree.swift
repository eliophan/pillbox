import Foundation

/// A checked-in agent data tree for running the app and tests without real agent state.
///
/// The tree is a fake home directory (`.codex/sessions/...`). Beside it, `pillbox-fixture.json`
/// pins the clock and the process list, because fixture rollouts are older than any real run:
///
///     { "now": "2026-11-29T10:00:00Z",
///       "processes": [ { "pid": 101, "name": "codex", "cwd": "/Users/dev/atlas" } ] }
public struct FixtureTree: Sendable {
    public var root: URL
    public var now: Date
    public var processes: [RunningProcess]

    public static let manifestName = "pillbox-fixture.json"

    public static func load(from root: URL) throws -> FixtureTree {
        let data = try Data(contentsOf: root.appendingPathComponent(manifestName))
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        guard let now = ISO8601DateFormatter().date(from: manifest.now) else {
            throw CocoaError(.coderInvalidValue)
        }
        return FixtureTree(
            root: root, now: now,
            processes: manifest.processes.map { RunningProcess(pid: $0.pid, name: $0.name, cwd: $0.cwd) }
        )
    }

    /// The root has a fixture manifest.
    public static func isFixture(_ root: URL) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(manifestName).path)
    }

    public var environment: EngineEnvironment {
        let (now, processes) = (now, processes)
        return EngineEnvironment(dataRoot: root, processes: { processes }, now: { now })
    }

    private struct Manifest: Decodable {
        struct Process: Decodable { var pid: Int32; var name: String; var cwd: String? }
        var now: String
        var processes: [Process]
    }
}
