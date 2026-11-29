import AppKit
import PillboxEngine
import ServiceManagement
import SwiftUI

@MainActor
final class SettingsWindow {
    private let settings = PillboxEngine.Settings(register: { try SMAppService.mainApp.register() }, unregister: { try SMAppService.mainApp.unregister() })
    private var window: NSWindow?

    func registerOnFirstRun() {
        try? settings.registerOnFirstRun()
    }

    func show() {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 200), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = String(localized: "Settings", bundle: .module)
            window.contentView = NSHostingView(rootView: SettingsView(settings: settings))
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
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var suppressExpansion: Bool
    @State private var error: String?

    init(settings: PillboxEngine.Settings) {
        self.settings = settings
        _suppressExpansion = State(initialValue: settings.suppressExpansion)
    }

    var body: some View {
        Form {
            Toggle(String(localized: "Launch at login", bundle: .module), isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, enabled in
                    do { try settings.setLaunchAtLogin(enabled) }
                    catch {
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                        self.error = error.localizedDescription
                    }
                }
            Toggle(String(localized: "Don't auto-expand", bundle: .module), isOn: $suppressExpansion)
                .onChange(of: suppressExpansion) { _, value in settings.suppressExpansion = value }
            if let error { Text(error).foregroundStyle(.secondary) }
            Button(String(localized: "Quit Pillbox", bundle: .module)) { NSApp.terminate(nil) }
        }
        .padding(20)
        .frame(width: 320)
    }
}
