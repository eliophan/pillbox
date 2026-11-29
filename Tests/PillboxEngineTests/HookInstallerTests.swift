import Foundation
import XCTest
@testable import PillboxEngine

final class HookInstallerTests: XCTestCase {
    func testInstallAndUninstallPreserveThirdPartyHooks() throws {
        let original = #"{"other":true,"hooks":{"Stop":[{"matcher":"*","hooks":[{"type":"command","command":"supermemory save"}]}]}}"#
        for source in [HookInstaller.Source.claude, .codex] {
            let installed = try HookInstaller.transform(original, source: source, action: .install, executable: "/Applications/Pillbox App/pillbox-hook")
            XCTAssertTrue(installed.contains("supermemory save"))
            XCTAssertEqual(try HookInstaller.transform(installed, source: source, action: .install, executable: "/Applications/Pillbox App/pillbox-hook"), installed)
            let removed = try HookInstaller.transform(installed, source: source, action: .uninstall, executable: "/Applications/Pillbox App/pillbox-hook")
            let lhs = try JSONSerialization.jsonObject(with: Data(original.utf8)) as? NSDictionary
            let rhs = try JSONSerialization.jsonObject(with: Data(removed.utf8)) as? NSDictionary
            XCTAssertEqual(lhs, rhs)
        }
    }

    func testInstallPreservesThirdPartyBlockBytes() throws {
        let block = #"{ "matcher" : "*", "hooks" : [{ "type" : "command", "command" : "supermemory save" }] }"#
        let original = "{\"hooks\":{\"Stop\":[\(block)]}}"
        let installed = try HookInstaller.transform(original, source: .codex, action: .install, executable: "/tmp/pillbox-hook")
        XCTAssertTrue(installed.contains(block))
    }

    func testInvalidInputThrowsAndEmptyInputWorks() throws {
        XCTAssertThrowsError(try HookInstaller.transform("{broken", source: .codex, action: .install, executable: "/tmp/pillbox-hook"))
        let result = try HookInstaller.transform("", source: .codex, action: .install, executable: "/tmp/pillbox-hook")
        XCTAssertTrue(result.contains("PermissionRequest"))
    }
}
