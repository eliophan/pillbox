import Foundation

/// Reduces T3 shell RPC frames without exposing the transport to the engine.
struct T3Shell {
    private(set) var sequence: Int?
    private(set) var lastFrameWasSnapshot = false
    private var projects: [String: Project] = [:]
    private var threads: [String: Thread] = [:]

    mutating func apply(_ frame: String) throws {
        lastFrameWasSnapshot = false
        let envelope = try JSONDecoder().decode(Envelope.self, from: Data(frame.utf8))
        guard envelope.tag == "Chunk", envelope.requestId == 0, let values = envelope.values else { return }
        for item in values {
            if item.kind == "snapshot", let snapshot = item.snapshot, snapshot.schemaVersion == 1 {
                lastFrameWasSnapshot = true
                projects = Dictionary(snapshot.projects.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
                threads = Dictionary(snapshot.threads.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
                sequence = snapshot.snapshotSequence
                continue
            }
            guard let cursor = sequence, let next = item.sequence, next > cursor else { continue }
            switch item.kind {
            case "project.updated": if let project = item.project { projects[project.id] = project }
            case "project.removed": if let id = item.projectId { projects.removeValue(forKey: id) }
            case "thread.updated":
                if let thread = item.thread {
                    if item.location == "active" { threads[thread.id] = thread } else { threads.removeValue(forKey: thread.id) }
                }
            case "thread.removed": if let id = item.threadId { threads.removeValue(forKey: id) }
            default: continue
            }
            sequence = next
        }
    }

    func sessions(environmentID: String, now: Date) -> [AgentSession] {
        threads.values.compactMap { thread in
            guard thread.archivedAt == nil, thread.deletedAt == nil, thread.settledAt == nil,
                  thread.settledOverride != "settled", thread.delegatedFrom == nil,
                  thread.lineage?.relationshipToParent != "subagent", thread.lineage?.sideChat != true,
                  !thread.id.hasPrefix("thread:"), let updated = Self.date(thread.updatedAt),
                  now.timeIntervalSince(updated) <= T3Source.lookback else { return nil }
            let state: SessionState
            if let request = thread.pendingRuntimeRequest {
                state = .needsYou(request.kind == "user_input" ? .input : .approval)
            } else if thread.activityRunStatus != nil || ["preparing", "starting", "running", "waiting"].contains(thread.status) {
                state = .working
            } else if thread.status == "completed" {
                guard let completed = thread.latestRunCompletedAt.flatMap(Self.date),
                      thread.lastVisitedAt.flatMap(Self.date).map({ completed > $0 }) ?? true else { return nil }
                state = .done
            } else { return nil }
            let completedWhileSnoozed = thread.snoozedAt.flatMap(Self.date).flatMap { snoozed in
                thread.latestRunCompletedAt.flatMap(Self.date).map { $0 > snoozed }
            } ?? false
            if let until = thread.snoozedUntil.flatMap(Self.date), until > now,
               thread.pendingRuntimeRequest == nil, !(thread.status == "completed" && completedWhileSnoozed) { return nil }
            let started = thread.activityRunStartedAt.flatMap(Self.date) ?? thread.latestRunStartedAt.flatMap(Self.date) ?? updated
            let changed = state == .done ? (thread.latestRunCompletedAt.flatMap(Self.date) ?? updated) : updated
            let provider: Provider? = thread.providerInstanceId == "claudeAgent" ? .claude : (thread.providerInstanceId.hasPrefix("codex") ? .codex : nil)
            return AgentSession(id: "t3:" + thread.id, product: .t3, host: .t3,
                project: projects[thread.projectId]?.title, title: thread.title,
                state: state, started: min(started, now), changed: min(changed, now), provider: provider,
                jumpTarget: T3Source.deepLink(environmentID: environmentID, threadID: thread.id))
        }
    }

    private static func date(_ value: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
    private struct Envelope: Decodable { let tag: String; let requestId: Int?; let values: [Item]?; enum CodingKeys: String, CodingKey { case tag = "_tag", requestId, values } }
    private struct Item: Decodable { let kind: String; let snapshot: Snapshot?; let sequence: Int?; let project: Project?; let projectId: String?; let thread: Thread?; let threadId: String?; let location: String? }
    private struct Snapshot: Decodable { let schemaVersion: Int; let snapshotSequence: Int; let projects: [Project]; let threads: [Thread] }
    private struct Project: Decodable { let id: String; let title: String }
    private struct Request: Decodable { let kind: String }
    private struct Lineage: Decodable { let relationshipToParent: String?; let sideChat: Bool? }
    private struct Thread: Decodable {
        let id: String; let projectId: String; let title: String; let providerInstanceId: String; let status: String; let updatedAt: String
        let pendingRuntimeRequest: Request?; let activityRunStatus: String?; let activityRunStartedAt: String?; let latestRunStartedAt: String?
        let latestRunCompletedAt: String?; let lastVisitedAt: String?; let archivedAt: String?; let deletedAt: String?; let settledAt: String?
        let snoozedUntil: String?; let snoozedAt: String?
        let settledOverride: String?; let lineage: Lineage?; let delegatedFrom: JSONValue?
    }
    private struct JSONValue: Decodable {}
}
