import Foundation
import XCTest
@testable import PillboxEngine

final class HookFileStoreTests: XCTestCase {
    func testMissingFilesInstallAndUninstall() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HookFileStore(root: root, executable: "/tmp/pillbox-hook")
        XCTAssertFalse(try store.isEnabled())
        try store.apply(store.preview(.install))
        XCTAssertTrue(try store.isEnabled())
        try store.apply(store.preview(.uninstall))
        XCTAssertFalse(try store.isEnabled())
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
        let backup = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("settings.json.") })
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), original)
        XCTAssertThrowsError(try store.apply(preview))
        try store.apply(store.preview(.uninstall))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), original)
    }
}
