import AppKit
import PillboxEngine

/// Environment variables and flags that make the app launchable against fixtures.
enum LaunchConfig {
    /// Replaces the home directory as the root for agent data.
    static let dataRootVariable = "PILLBOX_DATA_ROOT"
    /// Opens the list panel at launch, for screenshots.
    static let openPanelFlag = "--open-panel"
    /// `--snapshot-dir=<dir>` renders the pill and panel to PNGs after launch, for headless checks.
    static let snapshotDirPrefix = "--snapshot-dir="
    /// `--snapshot-delay=<seconds>` waits before rendering, so a runtime event can land first.
    static let snapshotDelayPrefix = "--snapshot-delay="
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var presenter: StatusItemPresenter!
    private let settingsWindow = SettingsWindow()
    private let updates = Updates()
    private var alertsWindow: AlertsWindow!
    private var engine: Engine!
    private var timer: Timer?
    private var settings: T3SettingsWindow?
    private var hookListener: DispatchSourceRead?
    private let queue = DispatchQueue(label: "pillbox.engine")

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        settingsWindow.registerOnFirstRun()
        settingsWindow.updates = updates
        updates?.start()
        let environment = Self.environment()
        let t3 = T3Connection(dataRoot: environment.dataRoot)
        let variables = ProcessInfo.processInfo.environment
        func openCodeDirectory(_ key: String) -> URL? {
            guard variables[LaunchConfig.dataRootVariable] == nil,
                  let path = variables[key], path.hasPrefix("/") else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("opencode")
        }
        let openCode = OpenCodeSource(dataDirectory: openCodeDirectory("XDG_DATA_HOME"),
                                      stateDirectory: openCodeDirectory("XDG_STATE_HOME"))
        var sources: [any AgentSource] = [ClaudeSource(), CodexSource(), t3, openCode]
        if FixtureTree.isFixture(environment.dataRoot) { sources.append(DebugSource()) }
        engine = Engine(sources: sources, environment: environment)
        presenter = StatusItemPresenter()
        settings = T3SettingsWindow(connection: t3)
        presenter.onPair = { [weak self] in self?.settings?.show() }
        settingsWindow.onT3 = { [weak self] in self?.settings?.show() }
        alertsWindow = AlertsWindow(root: environment.dataRoot)
        settingsWindow.alerts = alertsWindow
        presenter.onSettings = { [weak self] in self?.settingsWindow.show() }
        hookListener = HookSocket.listen { [weak self, engine] event in
            engine?.ingest(event)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
        }
        presenter.onPin = { [engine] pinned in engine?.setPanelPinned(pinned) }

        presenter.onSelect = { [weak self] session in
            guard let self else { return }
            self.engine.acknowledgeDone(session.id)
            let target: JumpTarget?
            switch session.host {
            case .t3: target = session.jumpTarget.map { .url($0) }
            case .app: target = .app(bundleID: session.product.bundleID)
            case .terminal: target = session.terminalPID.map { .terminal(pid: $0) }
            }
            let resolver = JumpResolver(parent: SystemProcesses.parent, application: { NSRunningApplication(processIdentifier: $0) != nil })
            if let target, let action = resolver.resolve(target) {
                switch action {
                case .url(let url): NSWorkspace.shared.open(url)
                case .process(let pid): NSRunningApplication(processIdentifier: pid)?.activate()
                case .application(let id): NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.activate()
                }
            }
            self.refresh()
        }

        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        if let flag = CommandLine.arguments.first(where: { $0.hasPrefix(LaunchConfig.snapshotDirPrefix) }) {
            let directory = URL(fileURLWithPath: String(flag.dropFirst(LaunchConfig.snapshotDirPrefix.count)))
            let delay = CommandLine.arguments.first { $0.hasPrefix(LaunchConfig.snapshotDelayPrefix) }
                .flatMap { Double($0.dropFirst(LaunchConfig.snapshotDelayPrefix.count)) } ?? 2
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [presenter] in
                MainActor.assumeIsolated { try? presenter?.writeSnapshots(to: directory) }
            }
        }
        if CommandLine.arguments.contains(LaunchConfig.openPanelFlag) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [presenter] in presenter?.pinOpen() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        settingsWindow.show()
        return false
    }

    private func refresh() {
        let engine = engine!
        ExpansionGate.update()
        queue.async { [weak self] in
            let snapshot = engine.refresh()
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.presenter.present(snapshot) } }
        }
    }

    private static func environment() -> EngineEnvironment {
        guard let path = ProcessInfo.processInfo.environment[LaunchConfig.dataRootVariable], !path.isEmpty else {
            return EngineEnvironment(
                dataRoot: FileManager.default.homeDirectoryForCurrentUser,
                processes: { SystemProcesses.list() },
                suppressExpansion: { ExpansionGate.isSuppressed() }
            )
        }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        // A fixture tree pins the clock and process list; any other root reads live processes.
        if FixtureTree.isFixture(root), let fixture = try? FixtureTree.load(from: root) {
            var environment = fixture.environment
            let fileFlag = environment.suppressExpansion
            environment.suppressExpansion = { fileFlag() || ExpansionGate.isSuppressed() }
            return environment
        }
        return EngineEnvironment(dataRoot: root, processes: { SystemProcesses.list() }, suppressExpansion: { ExpansionGate.isSuppressed() })
    }
}

MainActor.assumeIsolated {
    if CommandLine.arguments.dropFirst().elementsEqual(["--version"]) {
        print(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development")
        exit(0)
    }
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
