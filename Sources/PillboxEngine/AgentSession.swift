import Foundation

/// Which product a session belongs to. Declaration order is the panel's group order.
public enum Product: Sendable, Hashable {
    case claude, t3, codex, openCode, other(String)

    public static let allCases: [Product] = [.claude, .t3, .codex, .openCode]
    public init?(rawValue: String) {
        switch rawValue {
        case "claude": self = .claude
        case "t3": self = .t3
        case "codex": self = .codex
        case "opencode": self = .openCode
        default: return nil
        }
    }
    public var rawValue: String {
        switch self {
        case .claude: "claude"
        case .t3: "t3"
        case .codex: "codex"
        case .openCode: "opencode"
        case .other(let name): name
        }
    }
    public static func ordered(_ products: [Product]) -> [Product] {
        let unique = Set(products)
        return allCases.filter { unique.contains($0) } + unique.filter { if case .other = $0 { true } else { false } }.sorted { $0.rawValue < $1.rawValue }
    }

    public var bundleID: String {
        switch self {
        case .claude: "com.anthropic.claudefordesktop"
        case .t3: "com.t3tools.t3code"
        case .codex: "com.openai.codex"
        case .openCode: "ai.opencode.desktop"
        case .other: ""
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

/// The model provider behind a T3 Code thread.
public enum Provider: String, Sendable, Hashable {
    case claude, codex
}

public enum SessionState: Sendable, Hashable {
    case working
    /// Its own turn is over, but delegates or subagents it started are still running (T3 "Waiting").
    case waiting
    case needsYou(NeedKind)
    case done
    case ended
}

extension SessionState {
    public var isNeedsYou: Bool { if case .needsYou = self { true } else { false } }
}

public struct AgentSession: Identifiable, Sendable, Hashable {
    public let id: String
    public var product: Product
    public var host: Host
    public var project: String?
    public var title: String?
    public var state: SessionState
    /// When the current turn started (working), or the session began.
    public var started: Date
    /// Last file activity or state change.
    public var changed: Date
    /// The provider badge shown on T3 Code rows. Nil for other products and unknown providers.
    public var provider: Provider?
    /// Where a click on the row goes, when the product has a deep link.
    public var jumpTarget: URL?
    public var terminalPID: Int32?
    public var lastFileActivity: Date?
    public var sourceMarker: String?
    public var sourceSessionID: String?
    public var sourceCwd: String?
    var sourceStartedAt: Date?
    /// The latest turn boundary the source file records: the prompt of a working turn, or the end of a finished one.
    var turnEventAt: Date?
    var openToolAt: Date?
    var subagentProgress: [String: ClaudeToolProgress] = [:]

    public init(
        id: String, product: Product, host: Host, project: String?, title: String?,
        state: SessionState, started: Date, changed: Date,
        provider: Provider? = nil, jumpTarget: URL? = nil,
        terminalPID: Int32? = nil, lastFileActivity: Date? = nil,
        sourceMarker: String? = nil, sourceSessionID: String? = nil, sourceCwd: String? = nil
    ) {
        self.terminalPID = terminalPID
        self.lastFileActivity = lastFileActivity
        self.sourceMarker = sourceMarker
        self.sourceSessionID = sourceSessionID
        self.sourceCwd = sourceCwd
        self.provider = provider
        self.jumpTarget = jumpTarget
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


struct ClaudeToolProgress: Hashable, Sendable {
    var resumedAt: Date?
    var openToolAt: Date?
}
