import Foundation
import PillboxEngine

extension FixtureTree {
    /// `Fixtures/home` at the repository root.
    static func load() throws -> FixtureTree {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try load(from: repo.appendingPathComponent("Fixtures/home", isDirectory: true))
    }
}
