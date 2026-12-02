import Foundation
import XCTest
@testable import PillboxEngine

final class HookFileStoreTests: XCTestCase {
    func testPreviewRejectsSymlinkedOriginMarker() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: outside) }
        let store = HookFileStore(root: root, executable: "/tmp/pillbox-hook")
        try store.apply(store.preview(.install))
        let marker = root.appendingPathComponent(".claude/settings.json.pillbox-origin")
        try FileManager.default.removeItem(at: marker)
        try "{}".write(to: outside, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: marker, withDestinationURL: outside)
        XCTAssertThrowsError(try store.preview(.uninstall))
    }
    func testHandCreatedEmptyFileSurvivesReinstallWithStaleMarker() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HookFileStore(root: root, executable: "/tmp/pillbox-hook")
        try store.apply(store.preview(.install))
        let file = root.appendingPathComponent(".claude/settings.json")
        let marker = file.appendingPathExtension("pillbox-origin")
        let stale = try Data(contentsOf: marker)
        try store.apply(store.preview(.uninstall))
        try Data().write(to: file)
        try stale.write(to: marker)
        try store.apply(store.preview(.install))
        try store.apply(store.preview(.uninstall))
        XCTAssertEqual(try Data(contentsOf: file), Data())
    }

    func testModifiedCreatedFileIsNotDeleted() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HookFileStore(root: root, executable: "/tmp/pillbox-hook")
        try store.apply(store.preview(.install))
        let file = root.appendingPathComponent(".claude/settings.json")
        let contents = try String(contentsOf: file, encoding: .utf8)
        try (contents + "\n").write(to: file, atomically: true, encoding: .utf8)
        try store.apply(store.preview(.uninstall))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "\n")
    }
    func testMigratesLegacyCommandsAndRestoresOriginalWhitespace() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent(".claude/settings.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = " \n\t"
        let legacy = try HookInstaller.transform(original, source: .claude, action: .install, executable: "/tmp/pillbox-hook")
        XCTAssertTrue(legacy.contains("pillbox-created-"))
        try legacy.write(to: file, atomically: true, encoding: .utf8)
        let store = HookFileStore(root: root, executable: "/tmp/pillbox-hook")
        try store.apply(store.preview(.install))
        let installed = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(installed.contains("'/tmp/pillbox-hook' claude # pillbox-hook-v1"))
        XCTAssertFalse(installed.contains("pillbox-created-"))
        XCTAssertFalse(installed.contains("pillbox-whitespace-"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.appendingPathExtension("pillbox-origin").path))
        try store.apply(store.preview(.uninstall))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), original)
    }

    func testRootSlashPreviewAndApply() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("settings.json")
        try "{}".write(to: file, atomically: true, encoding: .utf8)
        let store = HookFileStore(root: URL(fileURLWithPath: "/"), executable: "/tmp/pillbox-hook",
                                  locations: [(.claude, String(file.path.dropFirst()))])
        let install = try store.preview(.install)
        XCTAssertEqual(install.map(\.url.path), [file.path])
        XCTAssertTrue(try XCTUnwrap(install.first).after.contains("pillbox-hook-v1"))
        try store.apply(install)
        XCTAssertTrue(try store.isEnabled())
        try store.apply(store.preview(.uninstall))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "{}")
    }

    func testReinstallPreservesCreatedFileOrigin() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HookFileStore(root: root, executable: "/tmp/pillbox-hook")
        try store.apply(store.preview(.install))
        try store.apply(store.preview(.install))
        try store.apply(store.preview(.uninstall))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".claude/settings.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".codex/hooks.json").path))
    }

    func testMissingFilesInstallAndUninstall() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HookFileStore(root: root, executable: "/tmp/pillbox-hook")
        XCTAssertFalse(try store.isEnabled())
        try store.apply(store.preview(.install))
        XCTAssertTrue(try store.isEnabled())
        try store.apply(store.preview(.uninstall))
        XCTAssertFalse(try store.isEnabled())
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".claude/settings.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".codex/hooks.json").path))
    }

    func testEmptyAndWhitespaceFilesRoundTrip() throws {
        for original in ["", "  \n\t", "{\"custom\":true}"] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let file = root.appendingPathComponent(".claude/settings.json")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try original.write(to: file, atomically: true, encoding: .utf8)
            let store = HookFileStore(root: root, executable: "/tmp/pillbox-hook")
            try store.apply(store.preview(.install))
            try store.apply(store.preview(.uninstall))
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), original)
        }
    }

    func testRejectsSymlinkOutsideDataRoot() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent(".claude"), withDestinationURL: outside)
        let store = HookFileStore(root: root, executable: "/tmp/pillbox-hook")
        XCTAssertThrowsError(try store.preview(.install))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), [])
    }

    func testRejectsSymlinkedFinalComponent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = root.appendingPathComponent("target")
        try "{}".write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("settings.json"), withDestinationURL: target)
        let store = HookFileStore(root: root, executable: "/tmp/pillbox-hook")
        XCTAssertThrowsError(try store.preview(.install))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "{}")
    }

    func testRejectsFinalSymlinkIntroducedAfterPreview() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("settings.json")
        let target = root.appendingPathComponent("target")
        try "{}".write(to: file, atomically: true, encoding: .utf8)
        try "safe".write(to: target, atomically: true, encoding: .utf8)
        let store = HookFileStore(root: root, executable: "/tmp/pillbox-hook")
        let changes = try store.preview(.install)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        XCTAssertThrowsError(try store.apply(changes))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "safe")
    }

    func testBackupRoundTripAndStalePreview() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("settings.json")
        let original = "{\n  \"custom\": true\n}\n"
        try original.write(to: file, atomically: true, encoding: .utf8)
        let store = HookFileStore(root: root, executable: "/tmp/pillbox-hook")
        let preview = try store.preview(.install)
        try store.apply(preview)
        let backup = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first { $0.pathExtension == "bak" })
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), original)
        XCTAssertThrowsError(try store.apply(preview))
        try store.apply(store.preview(.uninstall))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), original)
    }
}
