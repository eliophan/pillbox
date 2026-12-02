import AppKit
import PillboxEngine
import SwiftUI
import UserNotifications

@MainActor
final class Updates: ObservableObject {
    enum Result {
        case idle, checking, current, available(ReleaseVersion), failed
    }

    @Published private(set) var result: Result = .idle
    @Published private(set) var notificationsEnabled = UserDefaults.standard.bool(forKey: "updateNotifications")
    private var timer: Timer?
    private var notifying = false
    private let current: ReleaseVersion
    private let homebrew: Bool

    init?(bundle: Bundle = .main, environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard Settings.isRealInstall(environment: environment, bundleURL: bundle.bundleURL, bundleIdentifier: bundle.bundleIdentifier),
              let value = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let current = ReleaseVersion(value) else { return nil }
        self.current = current
        homebrew = bundle.bundleURL.resolvingSymlinksInPath().pathComponents.contains("Cellar")
    }

    func start() {
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    func check() {
        if case .checking = result { return }
        result = .checking
        Task {
            do {
                let url = URL(string: "https://api.github.com/repos/eliophan/pillbox/releases?per_page=30")!
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    result = .failed
                    return
                }
                if let update = try current.newestUpdate(in: data) {
                    result = .available(update)
                    await notify(about: update)
                } else {
                    result = .current
                }
            } catch {
                result = .failed
            }
        }
    }

    func setNotifications(_ enabled: Bool) {
        notificationsEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "updateNotifications")
        if enabled {
            Task {
                guard (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) == true else {
                    setNotifications(false)
                    return
                }
                if case .available(let version) = result { await notify(about: version) }
            }
        }
    }

    private func notify(about version: ReleaseVersion) async {
        let defaults = UserDefaults.standard
        let key = "lastNotifiedUpdate"
        guard notificationsEnabled, !notifying, defaults.string(forKey: key) != version.description else { return }
        notifying = true
        defer { notifying = false }
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .authorized, notificationsEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = headline(for: version)
        content.body = homebrew
            ? String(localized: "Run brew upgrade eliophan/tap/pillbox.", bundle: .pillboxResources)
            : String(localized: "Open Pillbox Settings to see the release and installation instructions.", bundle: .pillboxResources)
        let request = UNNotificationRequest(identifier: "Pillbox.update", content: content, trigger: nil)
        if (try? await center.add(request)) != nil {
            defaults.set(version.description, forKey: key)
        }
    }

    func headline(for version: ReleaseVersion) -> String {
        String(localized: "Pillbox \(version.description) is available.", bundle: .pillboxResources)
    }

    func releaseURL(for version: ReleaseVersion) -> URL {
        URL(string: "https://github.com/eliophan/pillbox/releases/tag/v\(version)")!
    }

    var installInstructions: String {
        homebrew
            ? String(localized: "Run brew upgrade eliophan/tap/pillbox.", bundle: .pillboxResources)
            : String(localized: "Run the source installer again, or download a new build from the release page.", bundle: .pillboxResources)
    }
}

struct UpdatesSection: View {
    @ObservedObject var updates: Updates

    var body: some View {
        Button(String(localized: "Check for Updates", bundle: .pillboxResources)) { updates.check() }
        Toggle(String(localized: "Notify me about updates", bundle: .pillboxResources), isOn: Binding(
            get: { updates.notificationsEnabled }, set: { updates.setNotifications($0) }
        ))
        switch updates.result {
        case .idle:
            EmptyView()
        case .checking:
            Text("Checking for updates…", bundle: .pillboxResources).foregroundStyle(.secondary)
        case .current:
            Text("Pillbox is up to date.", bundle: .pillboxResources).foregroundStyle(.secondary)
        case .available(let version):
            VStack(alignment: .leading, spacing: 4) {
                Text(updates.headline(for: version))
                Text(updates.installInstructions).foregroundStyle(.secondary).textSelection(.enabled)
                Link(String(localized: "View Release", bundle: .pillboxResources), destination: updates.releaseURL(for: version))
            }
        case .failed:
            Text("Could not check for updates. Try again later.", bundle: .pillboxResources).foregroundStyle(.secondary)
        }
    }
}
