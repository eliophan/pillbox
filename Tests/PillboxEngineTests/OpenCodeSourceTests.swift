import Foundation
import SQLite3
import Testing
@testable import PillboxEngine

private struct OpenCodeFixture {
    let target: URL

    init(_ root: URL) throws {
        let directory = root.appendingPathComponent(".local/share/opencode")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        target = directory.appendingPathComponent("opencode.db")
        try write("""
            CREATE TABLE session_v2 (
              id TEXT, directory TEXT, title TEXT, parent_id TEXT, time_archived INTEGER,
              time_suspended INTEGER, time_busy INTEGER, time_idle INTEGER, idle_outcome TEXT
            );
            """)
    }

    func write(_ sql: String) throws {
        var db: OpaquePointer?
        let result = sqlite3_open(target.path, &db)
        defer { sqlite3_close(db) }
        try #require(result == SQLITE_OK)
        try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    }
}

@Suite struct OpenCodeSourceTests {
    @Test func cliStartsCompletesAndClears() throws {
        let h = Harness()
        let fixture = try OpenCodeFixture(h.root)
        let engine = Engine(sources: [OpenCodeSource()], environment: h.environment)
        let cwd = "/tmp/project"
        h.processes = [RunningProcess(pid: 42, name: "opencode", cwd: cwd,
                                     arguments: ["opencode", "--standalone", "run", "Say OK"], startedAt: h.now)]
        #expect(engine.refresh().pill == .idle)

        h.advance(1)
        let busy = Int64(h.now.timeIntervalSince1970 * 1_000)
        try fixture.write("INSERT INTO session_v2 VALUES ('ses_cli', '/tmp/project', 'Fix tests', NULL, NULL, \(busy), \(busy), NULL, NULL)")
        let row = try #require(engine.refresh().activities.first)
        #expect(row.product == .openCode)
        #expect(row.host == .terminal)
        #expect(row.terminalPID == 42)
        #expect(row.state == .working)

        h.advance(1)
        try fixture.write("UPDATE session_v2 SET time_idle = \(busy + 1000), idle_outcome = 'succeeded'")
        h.processes = []
        #expect(engine.refresh().activities.first?.state == .done)
        h.advance(5)
        #expect(engine.refresh().pill == .idle)
    }

    @Test func desktopSkipsHistoryChildrenAndArchivedSessions() throws {
        let h = Harness()
        let fixture = try OpenCodeFixture(h.root)
        let engine = Engine(sources: [OpenCodeSource()], environment: h.environment)
        h.processes = [
            RunningProcess(pid: 25, name: "OpenCode", cwd: nil, startedAt: h.now),
            RunningProcess(pid: 26, name: "opencode-cli", cwd: "/tmp/project", ppid: 25,
                           arguments: ["opencode-cli", "serve", "--service"], startedAt: h.now),
        ]
        h.advance(1)
        let busy = Int64(h.now.timeIntervalSince1970 * 1_000)
        try fixture.write("""
            INSERT INTO session_v2 VALUES
              ('ses_old', '/tmp/project', 'Old run', NULL, NULL, NULL, \(busy - 2000), NULL, NULL),
              ('ses_done', '/tmp/project', 'Finished before monitoring', NULL, NULL, NULL, \(busy - 500), \(busy), 'succeeded'),
              ('ses_archived', '/tmp/project', 'Archived', NULL, 1, NULL, \(busy), NULL, NULL),
              ('ses_child', '/tmp/project', 'Child', 'ses_live', NULL, NULL, \(busy), NULL, NULL),
              ('ses_live', '/tmp/project', 'Desktop run', NULL, NULL, NULL, \(busy), NULL, NULL);
            """)
        let activities = engine.refresh().activities
        #expect(activities.map(\.id) == ["opencode:ses_live"])
        #expect(activities.first?.host == .app)
        h.processes.removeFirst()
        #expect(engine.refresh().pill == .idle)
    }

    @Test func explicitCLISessionTakesPrecedenceOverDesktop() throws {
        let h = Harness()
        let fixture = try OpenCodeFixture(h.root)
        let engine = Engine(sources: [OpenCodeSource()], environment: h.environment)
        h.processes = [
            RunningProcess(pid: 25, name: "OpenCode", cwd: nil, startedAt: h.now),
            RunningProcess(pid: 42, name: "opencode", cwd: "/tmp/elsewhere",
                           arguments: ["opencode", "run", "--model", "test/model", "--session=ses_cli", "Say OK"],
                           startedAt: h.now),
        ]
        h.advance(1)
        let busy = Int64(h.now.timeIntervalSince1970 * 1_000)
        try fixture.write("INSERT INTO session_v2 VALUES ('ses_cli', '/tmp/project', 'CLI run', NULL, NULL, NULL, \(busy), NULL, NULL)")
        #expect(engine.refresh().activities.first?.terminalPID == 42)
        h.processes.removeLast()
        #expect(engine.refresh().pill == .idle)
    }

    @Test func localServiceRegistrationRejectsNonLoopbackAndURLCredentials() throws {
        for (url, expected) in [
            ("http://127.0.0.1:4275/", true), ("http://[::1]:4275", true),
            ("https://example.com:4275", false), ("http://127.0.0.1:4275/elsewhere", false),
            ("http://name@127.0.0.1:4275/", false), ("http://127.0.0.1.example.com:4275/", false),
        ] {
            let json = try JSONSerialization.data(withJSONObject: ["url": url, "pid": 42])
            let registration = try JSONDecoder().decode(OpenCodeRequests.Registration.self, from: json)
            #expect(registration.isLocal == expected)
        }
    }
}
