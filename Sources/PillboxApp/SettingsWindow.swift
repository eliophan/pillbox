import AppKit
import PillboxEngine
import ServiceManagement
import SwiftUI

@MainActor
final class SettingsWindow {
    private let settings = PillboxEngine.Settings(register: { try SMAppService.mainApp.register() }, unregister: { try SMAppService.mainApp.unregister() })
    private var window: NSWindow?
    var onT3: () -> Void = {}
    var alerts: AlertsWindow?

    func registerOnFirstRun() {
        try? settings.registerOnFirstRun()
    }

    func show() {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 200), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = String(localized: "Settings", bundle: .pillboxResources)
            window.contentView = NSHostingView(rootView: SettingsView(settings: settings, alerts: alerts, onT3: onT3))
            window.center()
            window.isReleasedWhenClosed = false
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsView: View {
    let settings: PillboxEngine.Settings
    let alerts: AlertsWindow?
    let onT3: () -> Void
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var suppressExpansion: Bool
    @State private var error: String?

    init(settings: PillboxEngine.Settings, alerts: AlertsWindow?, onT3: @escaping () -> Void) {
        self.settings = settings
        self.alerts = alerts
        self.onT3 = onT3
        _suppressExpansion = State(initialValue: settings.suppressExpansion)
    }

    var body: some View {
        Form {
            Toggle(String(localized: "Launch at login", bundle: .pillboxResources), isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, enabled in
                    do { try settings.setLaunchAtLogin(enabled) }
                    catch {
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                        self.error = error.localizedDescription
                    }
                }
            Toggle(String(localized: "Don't auto-expand", bundle: .pillboxResources), isOn: $suppressExpansion)
                .onChange(of: suppressExpansion) { _, value in settings.suppressExpansion = value }
            if let error { Text(error).foregroundStyle(.secondary) }
            if let alerts { AlertsRow(alerts: alerts) }
            Button(String(localized: "T3 Connection…", bundle: .pillboxResources), action: onT3)
            Button(String(localized: "Quit Pillbox", bundle: .pillboxResources)) { NSApp.terminate(nil) }
        }
        .padding(20)
        .frame(width: 320)
    }
}

/// Hooks let Pillbox see Claude Code and Codex asking for approval or input. T3 Code needs none.
private struct AlertsRow: View {
    @ObservedObject var alerts: AlertsWindow

    var body: some View {
        LabeledContent(String(localized: "Agent alerts", bundle: .pillboxResources)) {
            if alerts.isEnabled {
                Button(String(localized: "Turn off alerts", bundle: .pillboxResources)) { alerts.disable() }
            } else {
                Button(String(localized: "Set Up…", bundle: .pillboxResources)) { alerts.show() }
            }
        }
    }
}
