import Testing
@testable import PillboxEngine

@Test func repeatedMissingSQLiteOpensFailCleanly() {
    let h = Harness()
    let path = h.root.appendingPathComponent("missing.sqlite").path
    for _ in 0..<128 {
        #expect(throws: SQLiteReader.Failure.self) {
            _ = try SQLiteReader(path: path)
        }
    }
}
