// PROTOTYPE — throwaway. Real NSStatusItem pill + non-activating panel + a floating control bar.
// Run: swift run --package-path Prototypes/MenuBarUI
import AppKit
import Combine
import SwiftUI

/// Hosting view that lets clicks fall through to the status bar button.
final class PassthroughHostingView<V: View>: NSHostingView<V> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    var item: NSStatusItem!
    var pillHost: PassthroughHostingView<PillView>!
    var panel: FloatingPanel!
    var controls: NSPanel!
    var bag = Set<AnyCancellable>()
    var clickMonitor: Any?

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.accessory)

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let button = item.button!
        button.target = self
        button.action = #selector(pillClicked)
        pillHost = PassthroughHostingView(rootView: PillView(store: store))
        button.addSubview(pillHost)

        panel = FloatingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let panelHost = NSHostingView(rootView: PanelView(store: store))
        panelHost.sizingOptions = [.intrinsicContentSize]
        panel.contentView = panelHost

        buildControls()

        store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                // objectWillChange fires before the change; measure after SwiftUI re-renders.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self?.sync() }
            }
            .store(in: &bag)
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.store.tick += 1 }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            if e.keyCode == 123 { self.cycle(-1); return nil }
            if e.keyCode == 124 { self.cycle(1); return nil }
            return e
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { if self?.store.panel == .manual { self?.store.panel = .closed } }
        }
        sync()
        // Screenshot hooks for verification: --variant N --needs-you
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--variant"), i + 1 < args.count, let v = Int(args[i + 1]) { store.variant = v }
        if args.contains("--needs-you") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.store.simulateNeedsYou() } }
        if args.contains("--open") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.store.panel = .manual } }
    }

    @objc func pillClicked() { store.togglePanel() }

    func cycle(_ d: Int) {
        store.variant = (store.variant + d + Store.variants.count) % Store.variants.count
    }

    func sync() {
        // Pill size follows its SwiftUI content.
        let size = pillHost.fittingSize
        item.length = size.width + 4
        pillHost.frame = NSRect(x: 2, y: (item.button!.bounds.height - size.height) / 2, width: size.width, height: size.height)

        // Panel position: centred under the pill, top anchored.
        if store.panel == .closed {
            if panel.isVisible { fade(out: true) }
            return
        }
        guard let bw = item.button?.window else { return }
        let fit = panel.contentView!.fittingSize
        let x = bw.frame.midX - fit.width / 2
        let y = bw.frame.minY - fit.height - 2
        var frame = NSRect(x: x, y: y, width: fit.width, height: fit.height)
        if let screen = bw.screen { frame.origin.x = min(max(frame.minX, screen.frame.minX + 8), screen.frame.maxX - fit.width - 8) }
        panel.setFrame(frame, display: true)
        if !panel.isVisible { fade(out: false) }
    }

    func fade(out: Bool) {
        if !out { panel.alphaValue = 0; panel.orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = out ? 0 : 1
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { if out, self?.store.panel == .closed { self?.panel.orderOut(nil) } }
        }
    }

    func buildControls() {
        controls = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 900, height: 96),
                           styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel, .hudWindow],
                           backing: .buffered, defer: false)
        controls.title = "Pillbox prototype — not part of the design"
        controls.level = .floating
        controls.isFloatingPanel = true
        controls.becomesKeyOnlyIfNeeded = false
        controls.contentView = NSHostingView(rootView: ControlBar(store: store, cycle: { [weak self] in self?.cycle($0) }))
        if let s = NSScreen.main?.visibleFrame {
            controls.setFrameOrigin(NSPoint(x: s.midX - 450, y: s.minY + 40))
        }
        controls.orderFrontRegardless()
    }
}

/// The floating switcher + event simulator. Deliberately looks like a dev tool, not the design.
struct ControlBar: View {
    @ObservedObject var store: Store
    let cycle: (Int) -> Void
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button { cycle(-1) } label: { Image(systemName: "chevron.left") }
                Text("Variant \(Store.variants[store.variant])").font(.system(size: 13, weight: .semibold, design: .monospaced)).frame(minWidth: 200)
                Button { cycle(1) } label: { Image(systemName: "chevron.right") }
                Divider().frame(height: 18)
                Button("Needs you") { store.simulateNeedsYou() }
                Button("Done") { store.simulateDone() }
                Button("Approve") { store.resolveNeedsYou() }
                Button("+ Session") { store.addSession() }
                Toggle("Focus", isOn: $store.focusMode).toggleStyle(.checkbox)
                Button("Reset") { store.reset() }
            }
            Text("State: \(store.active.count) active · \(store.needsYou.count) need you · panel \(panelText) — \(store.lastAction)")
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
            Text("← → switch variant (click this bar first) · click the pill in the menu bar to open the panel")
                .font(.system(size: 10)).foregroundStyle(.tertiary)
        }
        .padding(10)
    }
    var panelText: String {
        switch store.panel {
        case .closed: return "closed"
        case .manual: return "open (clicked)"
        case .auto: return "auto-expanded"
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
