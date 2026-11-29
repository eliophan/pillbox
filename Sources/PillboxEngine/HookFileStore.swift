import Foundation

public struct HookFileStore {
    public struct Change {
        public let url: URL
        public let before: String
        public let after: String
        fileprivate let existed: Bool
        fileprivate let action: HookInstaller.Action
    }
    public enum StoreError: Error { case changedSincePreview, outsideRoot }

    private struct Origin: Codable { let contents: String? }

    private let root: URL
    private let executable: String
    public init(root: URL, executable: String) {
        self.root = root
        self.executable = executable
    }

    private func check(_ url: URL) throws {
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path
        let absoluteRoot = root.standardizedFileURL.path
        let absolutePath = url.standardizedFileURL.path
        guard absolutePath.hasPrefix(absoluteRoot.hasSuffix("/") ? absoluteRoot : absoluteRoot + "/") else { throw StoreError.outsideRoot }
        let relative = String(absolutePath.dropFirst(absoluteRoot.count))
        var resolved = URL(fileURLWithPath: base)
        for component in relative.split(separator: "/") {
            resolved.appendPathComponent(String(component))
            resolved = resolved.resolvingSymlinksInPath()
        }
        let path = resolved.path
        guard path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/") else {
            throw StoreError.outsideRoot
        }
    }

    public func preview(_ action: HookInstaller.Action) throws -> [Change] {
        try [(HookInstaller.Source.claude, ".claude/settings.json"), (.codex, ".codex/hooks.json")].map { source, path in
            let url = root.appendingPathComponent(path)
            try check(url)
            let existed = FileManager.default.fileExists(atPath: url.path)
            let before = existed ? try String(contentsOf: url, encoding: .utf8) : ""
            var after = try HookInstaller.transform(before, source: source, action: action, executable: executable)
            let marker = url.appendingPathExtension("pillbox-origin")
            if action == .uninstall, before != after, after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || after == "{}" {
                if let data = try? Data(contentsOf: marker), let origin = try? JSONDecoder().decode(Origin.self, from: data) {
                    after = origin.contents ?? ""
                } else if after.isEmpty { after = "{}" }
            }
            return Change(url: url, before: before, after: after, existed: existed, action: action)
        }
    }

    public func isEnabled() throws -> Bool {
        try preview(.uninstall).contains { $0.before != $0.after }
    }

    public func apply(_ changes: [Change]) throws {
        let manager = FileManager.default
        // Validate both files before changing either one.
        for change in changes {
            try check(change.url)
            let exists = manager.fileExists(atPath: change.url.path)
            guard exists == change.existed else { throw StoreError.changedSincePreview }
            if exists, try String(contentsOf: change.url, encoding: .utf8) != change.before { throw StoreError.changedSincePreview }
        }
        for change in changes where change.before != change.after {
            try check(change.url)
            try manager.createDirectory(at: change.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let marker = change.url.appendingPathExtension("pillbox-origin")
            if change.action == .install && (!change.existed || change.before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) && !manager.fileExists(atPath: marker.path) {
                try JSONEncoder().encode(Origin(contents: change.existed ? change.before : nil)).write(to: marker, options: .atomic)
            }
            if change.existed {
                let timestamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
                let backup = change.url.appendingPathExtension("\(timestamp).\(UUID().uuidString).bak")
                try check(backup)
                try manager.copyItem(at: change.url, to: backup)
            }
            let origin = (try? Data(contentsOf: marker)).flatMap { try? JSONDecoder().decode(Origin.self, from: $0) }
            if change.action == .uninstall && change.after.isEmpty && origin?.contents == nil && origin != nil {
                try manager.removeItem(at: change.url)
            } else { try Data(change.after.utf8).write(to: change.url, options: .atomic) }
            if change.action == .uninstall && origin != nil { try manager.removeItem(at: marker) }
        }
    }
}
