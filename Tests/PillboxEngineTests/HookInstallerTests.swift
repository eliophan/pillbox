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

    func testExactByteRoundTrips() throws {
        let inputs = [#"{"x": 1,"hooks":{"Stop":[{"hooks":[{"type":"command","command":"other"}]}]}}"#, "  {\n \"hooks\" : { \"Stop\" : [ ] }, \"x\": 1\n}  ", #"{"\u0068ooks":{"\u0053top":[ ]},"escaped\u002dkey":2}"#]
        for original in inputs {
            let installed = try HookInstaller.transform(original, source: .codex, action: .install, executable: "/tmp/pillbox-hook")
            XCTAssertEqual(try HookInstaller.transform(installed, source: .codex, action: .uninstall, executable: "/tmp/pillbox-hook"), original)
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
    func testFormattedRoundTripsAndPreservesEmptyContainers() throws {
        let originals = [
            "{\n  \"other\": true\n}\n",
            "{\n  \"hooks\": {}\n}\n",
            "{\n  \"hooks\": {\n    \"Stop\": []\n  }\n}\n",
            "{\n  \"hooks\": {\n    \"Stop\": [\n      {\n        \"matcher\": \"*\",\n        \"hooks\": [\n          {\n            \"type\": \"command\",\n            \"command\": \"supermemory save\"\n          }\n        ]\n      }\n    ]\n  }\n}\n"
        ]
        for source in [HookInstaller.Source.claude, .codex] {
            for original in originals {
                let installed = try HookInstaller.transform(original, source: source, action: .install, executable: "/tmp/pillbox-hook")
                XCTAssertEqual(try HookInstaller.transform(installed, source: source, action: .install, executable: "/tmp/pillbox-hook"), installed)
                XCTAssertEqual(try HookInstaller.transform(installed, source: source, action: .uninstall, executable: "/tmp/pillbox-hook"), original)
            }
        }
    }

    func testEventsAndMalformedInputs() throws {
        for (source, expected) in [(HookInstaller.Source.claude, ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Notification", "Stop", "SessionEnd"]), (.codex, ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Stop"])] {
            let result = try HookInstaller.transform("", source: source, action: .install, executable: "/tmp/pillbox-hook")
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])
            let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
            XCTAssertEqual(Set(hooks.keys), Set(expected))
            for event in expected { XCTAssertEqual((hooks[event] as? [Any])?.count, 1) }
        }
        for input in ["{broken", "{\"hooks\":[]}", "{\"hooks\":{\"Stop\":null}}", "{\"a\":1,}", "{\"x\":1,\"x\":2}"] {
            XCTAssertThrowsError(try HookInstaller.transform(input, source: .codex, action: .install, executable: "/tmp/pillbox-hook"))
        }
    }

}
