import AppKit
import SwiftUI
import PillboxEngine

@MainActor
final class T3SettingsWindow {
    private let window: NSWindow
    init(connection: T3Connection) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 220), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = String(localized: "T3 Connection", bundle: .pillboxResources)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: T3SettingsView(connection: connection))
        window.center()
    }
    func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct T3SettingsView: View {
    let connection: T3Connection
    @State private var paired: Bool
    @State private var code = ""
    @State private var busy = false
    @State private var message = ""
    init(connection: T3Connection) {
        self.connection = connection
        _paired = State(initialValue: connection.usesPairing)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker(String(localized: "Connection", bundle: .pillboxResources), selection: $paired) {
                Text("SQLite (default)", bundle: .pillboxResources).tag(false)
                Text("Paired connection", bundle: .pillboxResources).tag(true)
            }
            .onChange(of: paired) { _, value in connection.setUsesPairing(value) }
            Text("Create a one-time pairing code in T3 Code.", bundle: .pillboxResources).font(.callout).foregroundStyle(.secondary)
            HStack {
                SecureField(String(localized: "Pairing code", bundle: .pillboxResources), text: $code).accessibilityIdentifier("pillbox.t3.code")
                Button(String(localized: "Pair with T3", bundle: .pillboxResources)) {
                    busy = true; message = ""
                    Task {
                        do {
                            try await connection.pair(code: code)
                            code = ""; paired = true; message = String(localized: "Paired. Connecting…", bundle: .pillboxResources)
                        } catch { message = String(localized: "Could not pair. Check the code and local T3 server.", bundle: .pillboxResources) }
                        busy = false
                    }
                }.disabled(code.isEmpty || busy)
            }
            Text(message).font(.callout).foregroundStyle(.secondary)
            Spacer()
        }.padding(20).frame(width: 400, height: 220)
    }
}
