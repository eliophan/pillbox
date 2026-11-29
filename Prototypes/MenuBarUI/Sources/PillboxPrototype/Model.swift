// PROTOTYPE — throwaway mock data and in-memory state. No persistence.
import SwiftUI

enum Host: String, CaseIterable {
    case claude = "Claude", t3 = "T3 Code", codex = "Codex", claudeApp = "Claude App", codexApp = "Codex App"

    var group: String {
        switch self {
        case .t3: return "T3 Code"
        case .claude, .codex: return "Terminal"
        case .claudeApp, .codexApp: return "Apps"
        }
    }
    var symbol: String {
        switch self {
        case .t3: return "square.stack.3d.up.fill"
        case .claude, .codex: return "terminal.fill"
        case .claudeApp, .codexApp: return "macwindow"
        }
    }
}

enum Product: String, CaseIterable {
    case claude = "Claude", t3 = "T3 Code", codex = "Codex"
    var bundleID: String {
        switch self {
        case .claude: return "com.anthropic.claudefordesktop"
        case .codex: return "com.openai.codex"
        case .t3: return "com.t3tools.t3code"
        }
    }
}

extension Host {
    var product: Product {
        switch self {
        case .t3: return .t3
        case .claude, .claudeApp: return .claude
        case .codex, .codexApp: return .codex
        }
    }
    /// Where it runs, shown small on the row.
    var placeLabel: String {
        switch self {
        case .claude, .codex: return "Terminal"
        case .claudeApp, .codexApp: return "App"
        case .t3: return "T3 Code"
        }
    }
}

enum Provider: String {
    case claude = "Claude", codex = "Codex"
    var symbol: String { self == .claude ? "asterisk" : "chevron.left.forwardslash.chevron.right" }
    var tint: Color { self == .claude ? Color(red: 0.85, green: 0.47, blue: 0.34) : Color(red: 0.35, green: 0.55, blue: 0.95) }
}

/// Why an agent is waiting on you (T3 Code Bar vocabulary).
enum NeedKind { case approval, input }

enum SessionState {
    case working, needsYou, done
    var label: String {
        switch self {
        case .working: return "Working"
        case .needsYou: return "Needs approval"
        case .done: return "Done"
        }
    }
    var color: Color {
        switch self {
        case .working: return .green
        case .needsYou: return .orange
        case .done: return .secondary
        }
    }
    var symbol: String {
        switch self {
        case .working: return "circle.dotted"
        case .needsYou: return "hand.raised.fill"
        case .done: return "checkmark.circle.fill"
        }
    }
}

struct Session: Identifiable, Equatable {
    let id = UUID()
    var host: Host
    var provider: Provider
    var project: String
    var title: String
    var state: SessionState
    var need: NeedKind = .approval
    var started: Date
    var changed: Date = .now
}

struct FeedEvent: Identifiable {
    let id = UUID()
    let at: Date
    let text: String
    let state: SessionState
    let provider: Provider
}

enum PanelMode: Equatable { case closed, manual, auto(UUID) }

@MainActor
final class Store: ObservableObject {

    @Published var sessions: [Session] = []
    @Published var feed: [FeedEvent] = []
    @Published var panel: PanelMode = .closed
    @Published var flash: UUID?          // session briefly shown as "Done" on the pill
    @Published var focusMode = false     // simulates Focus / full screen: no auto-expand
    @Published var tick = 0              // drives the ticker variant
    @Published var lastAction = "Ready"

    private var autoCloseWork: DispatchWorkItem?
    private var flashWork: DispatchWorkItem?

    init() { reset() }

    /// Products with at least one active session, most urgent first.
    var activeProducts: [Product] {
        let act = active
        return Product.allCases
            .filter { p in act.contains { $0.host.product == p } }
            .sorted { a, b in
                let an = act.contains { $0.host.product == a && $0.state == .needsYou }
                let bn = act.contains { $0.host.product == b && $0.state == .needsYou }
                if an != bn { return an }
                return act.filter { $0.host.product == a }.count > act.filter { $0.host.product == b }.count
            }
    }

    func soloClaude() {
        let now = Date.now
        sessions = [
            Session(host: .claude, provider: .claude, project: "pillbox", title: "Build engine test harness", state: .working, started: now - 420),
            Session(host: .claude, provider: .claude, project: "dotfiles", title: "Refactor zsh prompt", state: .working, started: now - 95),
            Session(host: .claudeApp, provider: .claude, project: "notes", title: "Summarize meeting transcript", state: .working, started: now - 800),
        ]
        feed = []
        panel = .closed
        flash = nil
        lastAction = "Scenario: Claude only (3 working)"
    }

    var active: [Session] { sessions.filter { $0.state != .done } }
    var needsYou: [Session] { sessions.filter { $0.state == .needsYou } }
    var anyNeedsYou: Bool { !needsYou.isEmpty }

    /// Needs-you first, then working, then done; newest change first within a group.
    var sorted: [Session] {
        func rank(_ s: SessionState) -> Int { s == .needsYou ? 0 : s == .working ? 1 : 2 }
        return sessions.sorted { rank($0.state) != rank($1.state) ? rank($0.state) < rank($1.state) : $0.changed > $1.changed }
    }

    func session(_ id: UUID?) -> Session? { sessions.first { $0.id == id } }

    func reset() {
        let now = Date.now
        sessions = [
            Session(host: .t3, provider: .claude, project: "pillbox", title: "Build engine test harness", state: .working, started: now - 420),
            Session(host: .t3, provider: .codex, project: "t3code", title: "Fix websocket reconnect", state: .working, started: now - 1260),
            Session(host: .claude, provider: .claude, project: "dotfiles", title: "Refactor zsh prompt", state: .working, started: now - 95),
            Session(host: .codexApp, provider: .codex, project: "landing-page", title: "Add pricing section", state: .done, started: now - 2400, changed: now - 300),
        ]
        feed = [FeedEvent(at: now - 300, text: "Codex App finished “Add pricing section”", state: .done, provider: .codex)]
        panel = .closed
        flash = nil
        lastAction = "Reset to 3 working, 1 done"
    }

    // MARK: simulated agent events

    func simulateNeedsYou(_ kind: NeedKind = .approval) {
        guard let i = sessions.firstIndex(where: { $0.state == .working }) else { lastAction = "No working session to block"; return }
        sessions[i].state = .needsYou
        sessions[i].need = kind
        sessions[i].changed = .now
        log(sessions[i], "\(sessions[i].host.rawValue) needs \(kind == .approval ? "approval" : "input") in \(sessions[i].project)")
        autoExpand(sessions[i].id, seconds: 8)
    }

    func simulateDone() {
        guard let i = sessions.lastIndex(where: { $0.state == .working }) else { lastAction = "No working session to finish"; return }
        sessions[i].state = .done
        sessions[i].changed = .now
        let id = sessions[i].id
        log(sessions[i], "\(sessions[i].host.rawValue) finished “\(sessions[i].title)”")
        flash = id
        flashWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flash = nil }
        flashWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w)
        autoExpand(id, seconds: 4)
    }

    func resolveNeedsYou() {
        guard let i = sessions.firstIndex(where: { $0.state == .needsYou }) else { lastAction = "Nothing needs you"; return }
        sessions[i].state = .working
        sessions[i].changed = .now
        lastAction = "Approved: \(sessions[i].project) is working again"
    }

    func addSession() {
        let samples: [(Host, Provider, String, String)] = [
            (.codex, .codex, "api-server", "Migrate to async handlers"),
            (.claudeApp, .claude, "notes", "Summarize meeting transcript"),
            (.t3, .codex, "pillbox", "Write HookInstaller tests"),
            (.claude, .claude, "blog", "Draft release post"),
        ]
        let s = samples[sessions.count % samples.count]
        sessions.append(Session(host: s.0, provider: s.1, project: s.2, title: s.3, state: .working, started: .now))
        lastAction = "New \(s.0.rawValue) session in \(s.2)"
    }

    func open(_ s: Session) {
        if let i = sessions.firstIndex(of: s), sessions[i].state == .done { sessions.remove(at: i) }
        lastAction = "Jump → would open \(s.host == .t3 ? "t3code://threads/…" : s.host.rawValue) for \(s.project)"
        panel = .closed
    }

    func togglePanel() {
        autoCloseWork?.cancel()
        switch panel {
        case .closed: panel = .manual
        case .auto: panel = .manual   // clicking during auto-expand pins it open
        case .manual: panel = .closed
        }
    }

    private func autoExpand(_ id: UUID, seconds: Double) {
        if focusMode { lastAction += " — Focus on: pill only, no expand"; return }
        if panel == .manual { return }          // user already looking at it
        panel = .auto(id)                       // a newer event replaces (merges into) the current expansion
        autoCloseWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, case .auto = self.panel else { return }
            self.panel = .closed
        }
        autoCloseWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    private func log(_ s: Session, _ text: String) {
        feed.insert(FeedEvent(at: .now, text: text, state: s.state, provider: s.provider), at: 0)
        lastAction = text
    }
}

func elapsed(_ from: Date, now: Date = .now) -> String {
    let s = Int(now.timeIntervalSince(from))
    if s < 60 { return "\(s)s" }
    if s < 3600 { return "\(s / 60)m" }
    return "\(s / 3600)h \(s % 3600 / 60)m"
}
