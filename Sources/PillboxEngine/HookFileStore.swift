import Foundation
import Darwin
import CryptoKit

public struct HookFileStore {
    public struct Change {
        public let url: URL
        public let before: String
        public let after: String
        let existed: Bool
        let action: HookInstaller.Action
        let markerBefore: Data?
        let markerAfter: Data?
    }
    public enum StoreError: Error { case changedSincePreview, outsideRoot }

    private struct Origin: Codable {
        let sha256: String?
        let structure: HookInstaller.Origin?
    }
    private func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    private let root: URL
    private let executable: String
    private let locations: [(HookInstaller.Source, String)]

    public init(root: URL, executable: String) {
        self.init(root: root, executable: executable, locations: [(.claude, ".claude/settings.json"), (.codex, ".codex/hooks.json")])
    }

    init(root: URL, executable: String, locations: [(HookInstaller.Source, String)]) {
        self.root = root
        self.executable = executable
        self.locations = locations
    }

    private func contains(_ path: String, in base: String) -> Bool {
        path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }

    private func verifyDescriptor(_ fd: Int32) throws {
        var actual = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var base = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &actual) == 0, realpath(root.path, &base) != nil else { throw StoreError.outsideRoot }
        let path = String(decoding: actual.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let rootPath = String(decoding: base.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        guard contains(path, in: rootPath) else { throw StoreError.outsideRoot }
    }

    private func check(_ url: URL) throws {
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path
        let absoluteRoot = root.standardizedFileURL.path
        let absolutePath = url.standardizedFileURL.path
        guard contains(absolutePath, in: absoluteRoot) else { throw StoreError.outsideRoot }
        let relative = String(absolutePath.dropFirst(absoluteRoot.count))
        var resolved = URL(fileURLWithPath: base)
        for component in relative.split(separator: "/") {
            resolved.appendPathComponent(String(component))
            resolved = resolved.resolvingSymlinksInPath()
        }
        let path = resolved.path
        guard contains(path, in: base) else {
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
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { throw StoreError.outsideRoot }
        try verifyDescriptor(fd)
        return try handle.readToEnd() ?? Data()
    }

    public func preview(_ action: HookInstaller.Action) throws -> [Change] {
        try locations.map { source, path in
            let url = root.appendingPathComponent(path)
            let contents = try read(url)
            let marker = try read(url.appendingPathExtension("pillbox-origin"))
            let origin = marker.flatMap { try? JSONDecoder().decode(Origin.self, from: $0) }
            let existed = contents != nil
            guard let before = String(data: contents ?? Data(), encoding: .utf8) else { throw HookInstaller.Error.invalidConfiguration }
            var structure = origin?.structure
            let after = try HookInstaller.transform(before, source: source, action: action, executable: executable, origin: &structure)
            let nextMarker: Data?
            if action == .install {
                let wasCreated = contents.map { origin?.sha256 == digest($0) } ?? true
                let nextOrigin = Origin(sha256: wasCreated ? digest(Data(after.utf8)) : nil, structure: structure)
                // Sets may encode in a different order, so reuse the stored bytes for a no-op install.
                if before == after, origin?.structure != nil, origin?.sha256 == nextOrigin.sha256 { nextMarker = marker }
                else { nextMarker = try JSONEncoder().encode(nextOrigin) }
            } else {
                nextMarker = origin == nil ? marker : nil
            }
            return Change(url: url, before: before, after: after, existed: existed, action: action,
                          markerBefore: marker, markerAfter: nextMarker)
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
            let marker = try read(change.url.appendingPathExtension("pillbox-origin"))
            guard marker == change.markerBefore, (contents != nil) == change.existed, contents == (change.existed ? Data(change.before.utf8) : nil) else { throw StoreError.changedSincePreview }
        }
        for change in changes where change.before != change.after || change.markerBefore != change.markerAfter {
            try manager.createDirectory(at: change.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let parent = change.url.deletingLastPathComponent()
            try check(parent.appendingPathComponent("placeholder"))
            let directory = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard directory >= 0 else { throw StoreError.outsideRoot }
            defer { close(directory) }
            func verifyDirectory() throws {
                try check(parent.appendingPathComponent("placeholder"))
                try verifyDescriptor(directory)
            }
            try verifyDirectory()
            let name = change.url.lastPathComponent
            let input = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            if change.existed {
                guard input >= 0 else { throw StoreError.changedSincePreview }
                let handle = FileHandle(fileDescriptor: input, closeOnDealloc: true)
                var info = stat()
                guard fstat(input, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
                      (try handle.readToEnd() ?? Data()) == Data(change.before.utf8) else { throw StoreError.changedSincePreview }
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
            guard try read(parent.appendingPathComponent(markerName)) == change.markerBefore else {
                throw StoreError.changedSincePreview
            }
            let origin = change.markerBefore.flatMap { try? JSONDecoder().decode(Origin.self, from: $0) }
            if change.markerBefore != change.markerAfter, let marker = change.markerAfter {
                let temporaryMarker = ".pillbox-origin-\(UUID().uuidString).tmp"
                try writeNew(temporaryMarker, marker)
                defer { _ = unlinkat(directory, temporaryMarker, 0) }
                try verifyDirectory()
                var info = stat()
                if fstatat(directory, markerName, &info, AT_SYMLINK_NOFOLLOW) == 0 && (info.st_mode & S_IFMT) == S_IFLNK {
                    throw StoreError.outsideRoot
                }
                guard renameat(directory, temporaryMarker, directory, markerName) == 0 else { throw StoreError.outsideRoot }
            }
            if change.before == change.after {
                if change.markerBefore != nil, change.markerAfter == nil { _ = unlinkat(directory, markerName, 0) }
                continue
            }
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
            if change.markerBefore != nil, change.markerAfter == nil { _ = unlinkat(directory, markerName, 0) }
        }
    }
}
