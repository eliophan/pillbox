import Foundation

/// T3 Code source: reads `<dataRoot>/.t3/userdata/statev2.sqlite` strictly read-only.
public final class T3Source: AgentSource, HidingSessionSource, @unchecked Sendable {
    /// Threads untouched for longer than this are not read.
    static let lookback: TimeInterval = 24 * 3600

    /// What `sessions(in:)` needs from T3's schema. Anything else in a table is ignored.
    static let requiredColumns: [String: [String]] = [
        "orchestration_v2_projection_threads": [
            "thread_id", "project_id", "title", "default_provider", "active_provider_thread_id", "updated_at", "archived_at", "deleted_at", "payload_json",
        ],
        "orchestration_v2_projection_provider_threads": ["provider_thread_id", "thread_id", "payload_json"],
        "orchestration_v2_projection_runs": ["run_id", "thread_id", "ordinal", "status", "requested_at", "completed_at", "payload_json"],
        "orchestration_v2_projection_runtime_requests": ["thread_id", "kind", "status"],
        "projection_projects": ["project_id", "title"],
    ]

    private let lock = NSLock()
    private var lastHealth = SourceHealth.ok
    private var lastHidden: Set<SourceSessionIdentity> = []

    public init() {}

    public func health() -> SourceHealth {
        lock.withLock { lastHealth }
    }

    public func sessions(in environment: EngineEnvironment) -> [AgentSession] {
        let (sessions, hidden, health) = read(environment)
        lock.withLock { (lastHealth, lastHidden) = (health, hidden) }
        return sessions
    }

    /// Delegate, subagent, side-chat, settled, archived, snoozed and already-seen threads. Their
    /// provider transcripts are on disk too, and must not come back as rows of their own.
    func hiddenSessions() -> Set<SourceSessionIdentity> {
        lock.withLock { lastHidden }
    }

    /// Not installed (no database or environment id) is silent. A database whose schema is not the
    /// one these queries were written for, or whose query fails, is `pairingRequired`.
    private func read(_ environment: EngineEnvironment) -> ([AgentSession], Set<SourceSessionIdentity>, SourceHealth) {
        let userdata = environment.dataRoot.appendingPathComponent(".t3/userdata", isDirectory: true)
        guard let db = try? SQLiteReader(path: userdata.appendingPathComponent("statev2.sqlite").path),
              let environmentID = try? String(contentsOf: userdata.appendingPathComponent("environment-id"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !environmentID.isEmpty
        else { return ([], [], .ok) }
        guard Self.isCompatible(db) else { return ([], [], .pairingRequired(.t3)) }
        let now = environment.now()
        let cutoff = Self.iso(now.addingTimeInterval(-Self.lookback))
        guard let rows = try? db.rows(Self.threadQuery, [.text(cutoff)]),
              let unlisted = try? db.rows(Self.unlistedQuery, [.text(cutoff)])
        else { return ([], [], .pairingRequired(.t3)) }
        var hidden = Set(unlisted.compactMap { Self.identity(driver: $0[0].text, nativeID: $0[1].text) })
        var sessions: [AgentSession] = []
        for row in rows {
            if let session = Self.session(row, environmentID: environmentID, now: now) {
                sessions.append(session)
            } else if let identity = Self.identity(driver: row[16].text, nativeID: row[15].text) {
                hidden.insert(identity)
            }
        }
        return (sessions, hidden, .ok)
    }

    private static func isCompatible(_ db: SQLiteReader) -> Bool {
        requiredColumns.allSatisfy { table, columns in
            guard let info = try? db.rows("PRAGMA table_info(\(table))") else { return false }
            let present = Set(info.compactMap { $0[1].text })
            return columns.allSatisfy(present.contains)
        }
    }

    /// One bounded range scan on `updated_at` (partial index), then indexed per-thread lookups.
    /// Exclusions match t3code-bar's sidebar list; run and request subqueries use the same ordering.
    private static let threadQuery = """
        SELECT t.thread_id, t.title, p.title, t.default_provider, t.updated_at,
            (SELECT r.status FROM orchestration_v2_projection_runs r
             WHERE r.thread_id = t.thread_id AND r.status IN ('preparing', 'starting', 'running', 'waiting')
               AND COALESCE(json_extract(r.payload_json, '$.silent'), 0) != 1
             ORDER BY r.ordinal DESC LIMIT 1),
            (SELECT COALESCE(json_extract(r.payload_json, '$.workStartedAt'), json_extract(r.payload_json, '$.startedAt'), r.requested_at)
             FROM orchestration_v2_projection_runs r
             WHERE r.thread_id = t.thread_id AND r.status IN ('preparing', 'starting', 'running', 'waiting')
               AND COALESCE(json_extract(r.payload_json, '$.silent'), 0) != 1
             ORDER BY r.ordinal DESC LIMIT 1),
            (SELECT r.status FROM orchestration_v2_projection_runs r
             WHERE r.thread_id = t.thread_id AND r.status != 'queued'
               AND NOT (r.status = 'cancelled' AND json_extract(r.payload_json, '$.startedAt') IS NULL)
               AND COALESCE(json_extract(r.payload_json, '$.silent'), 0) != 1
             ORDER BY r.completed_at IS NULL DESC, r.completed_at DESC, r.ordinal DESC LIMIT 1),
            (SELECT COALESCE(json_extract(r.payload_json, '$.startedAt'), r.requested_at)
             FROM orchestration_v2_projection_runs r
             WHERE r.thread_id = t.thread_id AND r.status != 'queued'
               AND NOT (r.status = 'cancelled' AND json_extract(r.payload_json, '$.startedAt') IS NULL)
               AND COALESCE(json_extract(r.payload_json, '$.silent'), 0) != 1
             ORDER BY r.completed_at IS NULL DESC, r.completed_at DESC, r.ordinal DESC LIMIT 1),
            (SELECT r.completed_at FROM orchestration_v2_projection_runs r
             WHERE r.thread_id = t.thread_id AND r.status != 'queued'
               AND NOT (r.status = 'cancelled' AND json_extract(r.payload_json, '$.startedAt') IS NULL)
               AND COALESCE(json_extract(r.payload_json, '$.silent'), 0) != 1
             ORDER BY r.completed_at IS NULL DESC, r.completed_at DESC, r.ordinal DESC LIMIT 1),
            (SELECT COUNT(*) FROM orchestration_v2_projection_runtime_requests q
             WHERE q.thread_id = t.thread_id AND q.status = 'pending' AND q.kind = 'user_input'),
            (SELECT COUNT(*) FROM orchestration_v2_projection_runtime_requests q
             WHERE q.thread_id = t.thread_id AND q.status = 'pending' AND q.kind != 'user_input'),
            json_extract(t.payload_json, '$.snoozedUntil'),
            json_extract(t.payload_json, '$.snoozedAt'),
            json_extract(t.payload_json, '$.lastVisitedAt'),
            json_extract(pt.payload_json, '$.nativeThreadRef.nativeId'),
            json_extract(pt.payload_json, '$.nativeThreadRef.driver'),
            (SELECT COUNT(*) FROM orchestration_v2_projection_threads c
             JOIN orchestration_v2_projection_runs r ON r.thread_id = c.thread_id
             WHERE \(hiddenDescendant) AND r.status IN ('preparing', 'starting', 'running', 'waiting')
               AND COALESCE(json_extract(r.payload_json, '$.silent'), 0) != 1),
            (SELECT COUNT(*) FROM orchestration_v2_projection_threads c
             JOIN orchestration_v2_projection_runtime_requests q ON q.thread_id = c.thread_id
             WHERE \(hiddenDescendant) AND q.status = 'pending' AND q.kind = 'user_input'),
            (SELECT COUNT(*) FROM orchestration_v2_projection_threads c
             JOIN orchestration_v2_projection_runtime_requests q ON q.thread_id = c.thread_id
             WHERE \(hiddenDescendant) AND q.status = 'pending' AND q.kind != 'user_input')
        FROM orchestration_v2_projection_threads t
        LEFT JOIN projection_projects p ON p.project_id = t.project_id
        LEFT JOIN orchestration_v2_projection_provider_threads pt
          ON pt.provider_thread_id = t.active_provider_thread_id AND pt.thread_id = t.thread_id
        WHERE t.updated_at >= ?1 AND \(listed)
        """

    /// Threads T3's sidebar lists, as in t3code-bar.
    private static let listed = listed("t")

    private static func listed(_ t: String) -> String {
        """
        \(t).deleted_at IS NULL AND \(t).archived_at IS NULL
          AND \(t).thread_id NOT LIKE 'thread:%'
          AND json_extract(\(t).payload_json, '$.settledAt') IS NULL
          AND COALESCE(json_extract(\(t).payload_json, '$.settledOverride'), '') != 'settled'
          AND json_extract(\(t).payload_json, '$.delegatedFrom') IS NULL
          AND COALESCE(json_extract(\(t).payload_json, '$.lineage.sideChat'), 0) != 1
          AND COALESCE(json_extract(\(t).payload_json, '$.lineage.relationshipToParent'), '') != 'subagent'
        """
    }

    /// Unlisted live threads under `t` (delegates, subagents). The expression matches T3's root-thread index.
    private static let hiddenDescendant = """
        CASE WHEN json_valid(c.payload_json) THEN json_extract(c.payload_json, '$.lineage.rootThreadId') END = t.thread_id
          AND c.thread_id != t.thread_id AND c.updated_at >= ?1
          AND c.deleted_at IS NULL AND c.archived_at IS NULL AND NOT (\(listed("c")))
        """

    /// Every provider session behind a thread the sidebar does not list.
    private static let unlistedQuery = """
        SELECT json_extract(pt.payload_json, '$.nativeThreadRef.driver'),
            json_extract(pt.payload_json, '$.nativeThreadRef.nativeId')
        FROM orchestration_v2_projection_threads t
        JOIN orchestration_v2_projection_provider_threads pt ON pt.thread_id = t.thread_id
        WHERE t.updated_at >= ?1 AND NOT (\(listed))
        """

    private static func session(_ row: SQLiteReader.Row, environmentID: String, now: Date) -> AgentSession? {
        guard let id = row[0].text, let title = row[1].text,
              let updated = row[4].text.flatMap(parseDate)
        else { return nil }
        let activeStatus = row[5].text
        let activeStarted = row[6].text.flatMap(parseDate)
        let latestStatus = row[7].text
        let latestStarted = row[8].text.flatMap(parseDate)
        let latestCompleted = row[9].text.flatMap(parseDate)
        // A hidden delegate or subagent works, and asks, on its parent's behalf.
        let childWorking = (row[17].integer ?? 0) > 0
        let pendingInput = (row[10].integer ?? 0) + (row[18].integer ?? 0)
        let pendingApproval = (row[11].integer ?? 0) + (row[19].integer ?? 0)
        let snoozedUntil = row[12].text.flatMap(parseDate)
        let snoozedAt = row[13].text.flatMap(parseDate)
        let lastVisited = row[14].text.flatMap(parseDate)

        var completedWhileSnoozed = false
        if latestStatus == "completed", let snoozedAt, let latestCompleted { completedWhileSnoozed = latestCompleted > snoozedAt }
        let raised = pendingApproval > 0 || pendingInput > 0 || completedWhileSnoozed
        if let snoozedUntil, snoozedUntil > now, !raised { return nil }

        let state: SessionState
        if pendingApproval > 0 {
            state = .needsYou(.approval)
        } else if pendingInput > 0 {
            state = .needsYou(.input)
        } else if activeStatus != nil {
            state = .working
        } else if childWorking {
            state = .waiting
        } else if latestStatus == "completed", let completed = latestCompleted,
                  lastVisited.map({ completed > $0 }) ?? true {
            state = .done
        } else {
            return nil
        }
        let started = activeStarted ?? latestStarted ?? updated
        let changed = state == .done ? (latestCompleted ?? updated) : updated
        return AgentSession(
            id: "t3:" + id, product: .t3, host: .t3, project: row[2].text, title: title,
            state: state, started: min(started, now), changed: min(changed, now),
            provider: provider(row[16].text) ?? provider(row[3].text),
            jumpTarget: deepLink(environmentID: environmentID, threadID: id),
            sourceSessionID: row[15].text
        )
    }

    private static func identity(driver: String?, nativeID: String?) -> SourceSessionIdentity? {
        guard let provider = provider(driver), let nativeID, !nativeID.isEmpty else { return nil }
        return SourceSessionIdentity(source: provider.rawValue, id: nativeID)
    }

    private static func provider(_ raw: String?) -> Provider? {
        guard let raw else { return nil }
        if raw == "claudeAgent" { return .claude }
        if raw == "codex" || raw.hasPrefix("codex_") { return .codex }
        return nil
    }

    /// `t3code://threads/{environmentId}/{threadId}`, percent-encoded like t3code-bar.
    static func deepLink(environmentID: String, threadID: String) -> URL? {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let env = environmentID.addingPercentEncoding(withAllowedCharacters: allowed),
              let thread = threadID.addingPercentEncoding(withAllowedCharacters: allowed)
        else { return nil }
        return URL(string: "t3code://threads/\(env)/\(thread)")
    }

    private static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    private static func parseDate(_ string: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: string)
    }
}
