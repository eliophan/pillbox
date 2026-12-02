import AppKit
import PillboxEngine
import SwiftUI

@MainActor
final class AlertsWindow: ObservableObject {
    @Published var changes: [HookFileStore.Change] = []
    @Published var message: String?
    /// Whether Pillbox's hooks are installed. Settings shows it and offers to turn them on or off.
    @Published private(set) var isEnabled = false
    private var window: NSWindow?
    private let store: HookFileStore
    private let executable: URL

    init(root: URL) {
        // A Homebrew launcher can keep installed hook paths stable across formula upgrades.
        executable = ProcessInfo.processInfo.environment["PILLBOX_HOOK_EXECUTABLE"].map { URL(fileURLWithPath: $0) }
            ?? Bundle.main.url(forAuxiliaryExecutable: "pillbox-hook")
            ?? Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("pillbox-hook")
        store = HookFileStore(root: root, executable: executable.path)
        isEnabled = (try? store.isEnabled()) ?? false
    }

    func show() {
        do {
            guard FileManager.default.isExecutableFile(atPath: executable.path) else {
                throw CocoaError(.fileNoSuchFile)
            }
            changes = try store.preview(.install)
            message = nil
        } catch { message = String(localized: "Unable to prepare alerts: \(error.localizedDescription)", bundle: .pillboxResources); changes = [] }
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 560), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = String(localized: "Agent alerts", bundle: .pillboxResources)
            window.contentView = NSHostingView(rootView: AlertsView(model: self))
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func enable() {
        do {
            try store.apply(changes)
            changes = []
            message = String(localized: "In Codex, run /hooks once to approve Pillbox's hooks.", bundle: .pillboxResources)
            isEnabled = (try? store.isEnabled()) ?? false
        } catch { message = String(localized: "Unable to enable alerts: \(error.localizedDescription)", bundle: .pillboxResources) }
    }

    func disable() {
        do { try store.apply(store.preview(.uninstall)); isEnabled = (try? store.isEnabled()) ?? false }
        catch { message = String(localized: "Unable to turn off alerts: \(error.localizedDescription)", bundle: .pillboxResources); showError() }
    }
    func close() { window?.orderOut(nil) }
    private func showError() {
        let alert = NSAlert()
        alert.messageText = message ?? String(localized: "Unable to turn off alerts", bundle: .pillboxResources)
        alert.runModal()
    }
}

private struct AlertsView: View {
    @ObservedObject var model: AlertsWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Get alerts when agents need you", bundle: .pillboxResources).font(.headline)
            if let message = model.message { Text(message).textSelection(.enabled) }
            if !model.changes.isEmpty {
                Text("Review the changes to your hook files:", bundle: .pillboxResources)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(model.changes, id: \.url) { change in
                            Text(change.url.path).font(.headline).textSelection(.enabled)
                            Text(diff(change.before, change.after)).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.border(.separator)
            }
            Spacer()
            HStack {
                Spacer()
                Button(model.changes.isEmpty ? String(localized: "Close", bundle: .pillboxResources) : String(localized: "Cancel", bundle: .pillboxResources)) { model.close() }
                if !model.changes.isEmpty { Button(String(localized: "Enable", bundle: .pillboxResources)) { model.enable() } }
            }
        }.padding(20).frame(minWidth: 500, minHeight: 400)
    }

    private func diff(_ before: String, _ after: String) -> String {
        let old = before.isEmpty ? [] : before.components(separatedBy: "\n")
        let new = after.isEmpty ? [] : after.components(separatedBy: "\n")
        let difference = new.difference(from: old)
        let removed = Set(difference.removals.compactMap { if case .remove(let offset, _, _) = $0 { offset } else { nil } })
        let inserted = Set(difference.insertions.compactMap { if case .insert(let offset, _, _) = $0 { offset } else { nil } })
        var result: [String] = []
        var oldIndex = 0
        var newIndex = 0
        while oldIndex < old.count || newIndex < new.count {
            if oldIndex < old.count && removed.contains(oldIndex) { result.append("- " + old[oldIndex]); oldIndex += 1 }
            else if newIndex < new.count && inserted.contains(newIndex) { result.append("+ " + new[newIndex]); newIndex += 1 }
            else if oldIndex < old.count && newIndex < new.count { result.append("  " + new[newIndex]); oldIndex += 1; newIndex += 1 }
            else { break }
        }
        return result.joined(separator: "\n")
    }
}
