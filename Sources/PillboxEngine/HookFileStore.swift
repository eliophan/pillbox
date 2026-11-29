import Foundation

public struct HookFileStore {
    public struct Change {
        public let url: URL
        public let before: String
        public let after: String
        fileprivate let existed: Bool
    }
    public enum StoreError: Error { case changedSincePreview }

    private let root: URL
    private let executable: String
    public init(root: URL, executable: String) {
        self.root = root
        self.executable = executable
    }

    public func preview(_ action: HookInstaller.Action) throws -> [Change] {
        try [(HookInstaller.Source.claude, ".claude/settings.json"), (.codex, ".codex/hooks.json")].map { source, path in
            let url = root.appendingPathComponent(path)
            let existed = FileManager.default.fileExists(atPath: url.path)
            let before = existed ? try String(contentsOf: url, encoding: .utf8) : ""
            return Change(url: url, before: before, after: try HookInstaller.transform(before, source: source, action: action, executable: executable), existed: existed)
        }
    }

    public func isEnabled() throws -> Bool {
        try preview(.uninstall).contains { $0.before != $0.after }
    }

    public func apply(_ changes: [Change]) throws {
        let manager = FileManager.default
        // Validate both files before changing either one.
        for change in changes {
            let exists = manager.fileExists(atPath: change.url.path)
            guard exists == change.existed else { throw StoreError.changedSincePreview }
            if exists, try String(contentsOf: change.url, encoding: .utf8) != change.before { throw StoreError.changedSincePreview }
        }
        for change in changes where change.before != change.after {
            try manager.createDirectory(at: change.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if change.existed {
                let timestamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
                let backup = change.url.appendingPathExtension("\(timestamp).\(UUID().uuidString).bak")
                try manager.copyItem(at: change.url, to: backup)
            }
            try Data(change.after.utf8).write(to: change.url, options: .atomic)
        }
    }
}
