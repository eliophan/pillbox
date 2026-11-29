import Foundation
import Testing

@Test func appLocalizationLiteralsExistInCatalog() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = [root.appendingPathComponent("scripts/check-localizations.py").path]
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
}
