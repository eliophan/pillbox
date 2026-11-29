import Foundation

/// Which product a session belongs to. Declaration order is the panel's group order.
public enum Product: String, CaseIterable, Sendable, Hashable {
    case claude, t3, codex

    public var displayName: String {
        switch self {
        case .claude: "Claude"
        case .t3: "T3 Code"
        case .codex: "Codex"
        }
    }

    public var bundleID: String {
        switch self {
        case .claude: "com.anthropic.claudefordesktop"
        case .t3: "com.t3tools.t3code"
        case .codex: "com.openai.codex"
        }
    }
}

/// Where a session runs.
public enum Host: Sendable, Hashable {
    case terminal, app, t3
}

/// Why an agent is waiting on the user.
public enum NeedKind: Sendable, Hashable {
    case approval, input
}

public enum SessionState: Sendable, Hashable {
    case working
    case needsYou(NeedKind)
    case done
    case ended
}

public struct AgentSession: Identifiable, Sendable, Hashable {
    public let id: String
    public var product: Product
    public var host: Host
    public var project: String
    public var title: String
    public var state: SessionState
    /// When the current turn started (working), or the session began.
    public var started: Date
    /// Last file activity or state change.
    public var changed: Date

    public init(
        id: String, product: Product, host: Host, project: String, title: String,
        state: SessionState, started: Date, changed: Date
    ) {
        self.id = id
        self.product = product
        self.host = host
        self.project = project
        self.title = title
        self.state = state
        self.started = started
        self.changed = changed
    }
}
