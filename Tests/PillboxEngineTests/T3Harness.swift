import Foundation
import PillboxEngine
import SQLite3

/// A fake `<root>/.t3/userdata` with a small `statev2.sqlite` built from `Fixtures/t3/schema.sql`.
/// Row shapes mirror a real T3 Code database; nothing is copied from one.
final class T3Harness: @unchecked Sendable {
    let harness: Harness
    let environmentID = "env-0001"
    private var db: OpaquePointer?

    static let schemaURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/t3/schema.sql")

    var userdata: URL { harness.root.appendingPathComponent(".t3/userdata", isDirectory: true) }
    var databaseURL: URL { userdata.appendingPathComponent("statev2.sqlite") }

    init(harness: Harness = Harness(), installed: Bool = true, schema: String? = nil) {
        self.harness = harness
        guard installed else { return }
        try! FileManager.default.createDirectory(at: userdata, withIntermediateDirectories: true)
        try! (environmentID + "\n").write(to: userdata.appendingPathComponent("environment-id"), atomically: true, encoding: .utf8)
        precondition(sqlite3_open(databaseURL.path, &db) == SQLITE_OK)
        exec(schema ?? (try! String(contentsOf: Self.schemaURL, encoding: .utf8)))
        exec("INSERT INTO projection_projects VALUES ('p1','atlas','/Users/dev/atlas','[]','\(iso(-86400))','\(iso(-86400))',NULL)")
    }

    deinit { sqlite3_close(db) }

    func exec(_ sql: String) {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &error) == SQLITE_OK else {
            fatalError("sqlite: \(error.map { String(cString: $0) } ?? "?") in \(sql)")
        }
    }

    func iso(_ offset: TimeInterval) -> String { Rollout.iso(harness.now.addingTimeInterval(offset)) }

    func thread(
        _ id: String, title: String = "Fix login", provider: String = "claudeAgent", updated: TimeInterval = -60,
        archived: Bool = false, payload: String = "{}"
    ) {
        exec("""
        INSERT INTO orchestration_v2_projection_threads VALUES
        ('\(id)','p1','\(title)','\(provider)','full-access','default',NULL,'\(iso(-3600))','\(iso(updated))',
         \(archived ? "'\(iso(-30))'" : "NULL"),NULL,'\(payload)','\(provider)')
        """)
    }

    func run(_ thread: String, ordinal: Int = 1, status: String, provider: String = "claudeAgent",
             requested: TimeInterval = -600, completed: TimeInterval? = nil, payload: String = "{}") {
        exec("""
        INSERT INTO orchestration_v2_projection_runs VALUES
        ('run-\(thread)-\(ordinal)','\(thread)',\(ordinal),'\(provider)',NULL,'\(status)','\(iso(requested))',
         \(completed.map { "'\(iso($0))'" } ?? "NULL"),'\(payload)','\(provider)')
        """)
    }

    func bind(_ thread: String, driver: String, nativeID: String) {
        let key = "provider-thread:provider:\(driver):native-thread:pending%3A\(thread)"
        exec("""
        UPDATE orchestration_v2_projection_threads SET active_provider_thread_id = '\(key)' WHERE thread_id = '\(thread)';
        INSERT INTO orchestration_v2_projection_provider_threads
          (provider_thread_id, thread_id, provider, status, updated_at, payload_json)
        VALUES ('\(key)','\(thread)','\(driver)','active','\(iso(-60))',
          '{"nativeThreadRef":{"driver":"\(driver)","nativeId":"\(nativeID)","strength":"strong"}}');
        """)
    }

    func request(_ thread: String, kind: String, status: String = "pending") {
        exec("""
        INSERT INTO orchestration_v2_projection_runtime_requests VALUES
        ('req-\(thread)-\(kind)-\(status)','\(thread)','n1',NULL,'\(kind)','\(status)','\(iso(-120))',NULL,'{}')
        """)
    }

    func engine() -> Engine {
        Engine(sources: [T3Source()], environment: harness.environment)
    }
}
