import Foundation

/// Why the panel auto-expands for a session.
public enum EventKind: Sendable, Hashable {
    case needsYou(NeedKind)
    case done
}

/// One thing that happened to a session, shown on the event card.
public struct CardEvent: Sendable, Hashable {
    public var session: AgentSession
    public var kind: EventKind
    public var at: Date
}

/// The engine asks the presenter to show one compact card until `expiresAt`.
/// While no request is present, the presenter closes any panel it opened for a card.
public struct ExpandRequest: Sendable, Hashable {
    public var events: [CardEvent]
    public var expiresAt: Date
}

/// The presentation policy: a pure state machine over session changes and the clock.
/// It decides which cards open and how long the pill shows "Done"; it draws nothing.
struct PresentationPolicy {
    static let needsYouCardDuration: TimeInterval = 8
    static let doneCardDuration: TimeInterval = 4
    static let donePillDuration: TimeInterval = 4

    private var known: [String: SessionState]?
    private var card: ExpandRequest?
    private var doneUntil: [String: Date] = [:]
    private(set) var pinned = false

    mutating func setPinned(_ pinned: Bool) {
        self.pinned = pinned
        if pinned { card = nil }
    }

    /// Folds the newest sessions into the policy and returns what to present at `now`.
    mutating func update(
        sessions: [AgentSession], now: Date, suppressExpansion: Bool
    ) -> (sessions: [AgentSession], pill: PillState, expand: ExpandRequest?) {
        let events = detectEvents(in: sessions, now: now)
        known = Dictionary(sessions.map { ($0.id, $0.state) }, uniquingKeysWith: { _, last in last })

        for event in events where event.kind == .done {
            doneUntil[event.session.id] = now.addingTimeInterval(Self.donePillDuration)
        }
        doneUntil = doneUntil.filter { $0.value > now }

        if suppressExpansion { card = nil }
        if let current = card, current.expiresAt <= now { card = nil }
        if !events.isEmpty, !suppressExpansion, !pinned { card = merged(card, events, now: now) }

        // Like a Live Activity, a finished session shows only while its Done flash lasts.
        let live = sessions.filter { $0.state != .done || doneUntil[$0.id] != nil }
        return (live, pill(for: sessions), card)
    }

    private func detectEvents(in sessions: [AgentSession], now: Date) -> [CardEvent] {
        // The first refresh only records a baseline, so launching never pops a card.
        guard let known else { return [] }
        return sessions.compactMap { session in
            let before = known[session.id]
            switch session.state {
            case .needsYou(let kind) where before != session.state:
                return CardEvent(session: session, kind: .needsYou(kind), at: now)
            case .done where before == .working || before == .waiting || before?.isNeedsYou == true:
                return CardEvent(session: session, kind: .done, at: now)
            default:
                return nil
            }
        }
    }

    private func merged(_ open: ExpandRequest?, _ events: [CardEvent], now: Date) -> ExpandRequest {
        let newIDs = Set(events.map(\.session.id))
        let kept = open?.events.filter { !newIDs.contains($0.session.id) } ?? []
        let longest = events.map { $0.kind.cardDuration }.max() ?? 0
        let expiry = max(open?.expiresAt ?? .distantPast, now.addingTimeInterval(longest))
        return ExpandRequest(events: kept + events, expiresAt: expiry)
    }

    /// Needs-you stays until resolved, then a done flash, then the working count.
    private func pill(for sessions: [AgentSession]) -> PillState {
        let waiting = sessions.filter { $0.state.isNeedsYou }
        if let first = waiting.first { return .needsYou(first, more: waiting.count - 1) }
        let flashing = sessions.filter { $0.state == .done && doneUntil[$0.id] != nil }
        if let first = flashing.first { return .done(first, more: flashing.count - 1) }
        return Engine.workingPill(for: sessions)
    }

}

extension EventKind {
    fileprivate var cardDuration: TimeInterval {
        switch self {
        case .needsYou: PresentationPolicy.needsYouCardDuration
        case .done: PresentationPolicy.doneCardDuration
        }
    }
}
