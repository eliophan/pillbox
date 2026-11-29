import Foundation
import Testing

@Test func appLocalizationLiteralsExistInCatalog() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).contains("Scripts"))
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = [root.appendingPathComponent("Scripts/check-localizations.py").path]
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
}
