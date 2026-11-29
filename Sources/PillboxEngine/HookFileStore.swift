import Foundation
import Darwin
import CryptoKit

public struct HookFileStore {
    public struct Change {
        public let url: URL
        public let before: String
        public let after: String
        fileprivate let existed: Bool
        fileprivate let action: HookInstaller.Action
    }
    public enum StoreError: Error { case changedSincePreview, outsideRoot }

    private struct Origin: Codable { let sha256: String }
    private func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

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

    private func read(_ url: URL) throws -> Data? {
        try check(url)
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0 {
            if errno == ENOENT { return nil }
            throw StoreError.outsideRoot
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        var actual = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var base = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              fcntl(fd, F_GETPATH, &actual) == 0, realpath(root.path, &base) != nil else { throw StoreError.outsideRoot }
        let path = String(decoding: actual.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let rootPath = String(decoding: base.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        guard path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/") else { throw StoreError.outsideRoot }
        return try handle.readToEnd() ?? Data()
    }

    public func preview(_ action: HookInstaller.Action) throws -> [Change] {
        try [(HookInstaller.Source.claude, ".claude/settings.json"), (.codex, ".codex/hooks.json")].map { source, path in
            let url = root.appendingPathComponent(path)
            let contents = try read(url)
            _ = try read(url.appendingPathExtension("pillbox-origin"))
            let existed = contents != nil
            guard let before = String(data: contents ?? Data(), encoding: .utf8) else { throw HookInstaller.Error.invalidConfiguration }
            let after = try HookInstaller.transform(before, source: source, action: action, executable: executable)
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
            let contents = try read(change.url)
            _ = try read(change.url.appendingPathExtension("pillbox-origin"))
            guard (contents != nil) == change.existed, contents == (change.existed ? Data(change.before.utf8) : nil) else { throw StoreError.changedSincePreview }
        }
        for change in changes where change.before != change.after || (change.action == .install && change.existed) {
            try manager.createDirectory(at: change.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let parent = change.url.deletingLastPathComponent()
            try check(parent.appendingPathComponent("placeholder"))
            let directory = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard directory >= 0 else { throw StoreError.outsideRoot }
            defer { close(directory) }
            func verifyDirectory() throws {
                try check(parent.appendingPathComponent("placeholder"))
                var actual = [CChar](repeating: 0, count: Int(MAXPATHLEN))
                var rootPath = [CChar](repeating: 0, count: Int(MAXPATHLEN))
                guard fcntl(directory, F_GETPATH, &actual) == 0, realpath(root.path, &rootPath) != nil else { throw StoreError.outsideRoot }
                let path = String(decoding: actual.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                let base = String(decoding: rootPath.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                guard path == base || path.hasPrefix(base + "/") else { throw StoreError.outsideRoot }
            }
            try verifyDirectory()
            let name = change.url.lastPathComponent
            let input = openat(directory, name, O_RDONLY | O_NOFOLLOW)
            if change.existed {
                guard input >= 0 else { throw StoreError.changedSincePreview }
                let handle = FileHandle(fileDescriptor: input, closeOnDealloc: true)
                guard (try handle.readToEnd() ?? Data()) == Data(change.before.utf8) else { throw StoreError.changedSincePreview }
            } else if input >= 0 { close(input); throw StoreError.changedSincePreview }
            else if errno != ENOENT { throw StoreError.outsideRoot }
            func writeNew(_ name: String, _ data: Data) throws {
                try verifyDirectory()
                let fd = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
                guard fd >= 0 else { throw StoreError.outsideRoot }
                let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                try handle.write(contentsOf: data)
                try handle.close()
            }
            let markerName = name + ".pillbox-origin"
            let markerFD = openat(directory, markerName, O_RDONLY | O_NOFOLLOW)
            var origin: Origin?
            if markerFD >= 0 {
                let handle = FileHandle(fileDescriptor: markerFD, closeOnDealloc: true)
                if let data = try handle.readToEnd() { origin = try? JSONDecoder().decode(Origin.self, from: data) }
            } else if errno != ENOENT { throw StoreError.outsideRoot }
            if change.action == .install && change.existed && markerFD >= 0 &&
                (origin?.sha256 != digest(Data(change.before.utf8)) || change.before != change.after) {
                guard unlinkat(directory, markerName, 0) == 0 else { throw StoreError.outsideRoot }
                origin = nil
            }
            if change.action == .install && !change.existed {
                if markerFD >= 0 { guard unlinkat(directory, markerName, 0) == 0 else { throw StoreError.outsideRoot } }
                origin = Origin(sha256: digest(Data(change.after.utf8)))
                try writeNew(markerName, JSONEncoder().encode(origin))
            }
            if change.before == change.after { continue }
            if change.existed {
                try verifyDirectory()
                let timestamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
                try writeNew(name + ".\(timestamp).\(UUID().uuidString).bak", Data(change.before.utf8))
            }
            try verifyDirectory()
            if change.action == .uninstall && change.after.isEmpty && origin?.sha256 == digest(Data(change.before.utf8)) {
                guard unlinkat(directory, name, 0) == 0 else { throw StoreError.outsideRoot }
            } else {
                let temp = ".pillbox-\(UUID().uuidString).tmp"
                try writeNew(temp, Data(change.after.utf8))
                defer { _ = unlinkat(directory, temp, 0) }
                // Refuse a final-component symlink even if it appeared after preview.
                var info = stat()
                if fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 && (info.st_mode & S_IFMT) == S_IFLNK { throw StoreError.outsideRoot }
                guard renameat(directory, temp, directory, name) == 0 else { throw StoreError.outsideRoot }
            }
            if change.action == .uninstall && origin != nil { _ = unlinkat(directory, markerName, 0) }
        }
    }
}
