import AppKit
import PillboxEngine
import SwiftUI

/// Lets clicks fall through to the status bar button underneath.
private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Accessibility identifiers that verification drives.
enum AccessibilityID {
    static let pill = "pillbox.pill"
    static let panel = "pillbox.panel"
}

/// Draws snapshots as an `NSStatusItem` capsule plus a non-activating `NSPanel` list.
@MainActor
final class StatusItemPresenter: Presenter {
    private let model = SnapshotModel()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel: FloatingPanel
    private let panelHost: NSHostingView<ListPanel>
    private var clickMonitor: Any?
    /// The panel is open because the engine asked for a card, not because the user clicked.
    private var autoOpened = false
    /// Expiry of a card the user dismissed with "Later", so the same card does not reopen.
    private var dismissedUntil = Date.distantPast
    /// Tells the engine the user pinned the panel open (true) or closed it (false).
    var onPin: (Bool) -> Void = { _ in }
    var onPair: () -> Void = {} {
        didSet { model.onPair = onPair }
    }
    var onSettings: () -> Void = {}

    var onSelect: (AgentSession) -> Void = { _ in }

    init() {
        item.isVisible = false
        panelHost = NSHostingView(rootView: ListPanel(model: model))
        panelHost.sizingOptions = [.intrinsicContentSize]

        panel = FloatingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = panelHost
        panel.setAccessibilityIdentifier(AccessibilityID.panel)
        panel.setAccessibilityLabel(String(localized: "Pillbox sessions", bundle: .pillboxResources))

        model.onSelect = { [weak self] session in self?.onSelect(session) }
        model.onReview = { [weak self] in self?.pinOpen() }
        model.onLater = { [weak self] in self?.dismissCard() }

        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(pillClicked)
        // Left click toggles the list; right click (or Control-click) opens the menu, like other menu bar items.
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageOnly
        button.setAccessibilityIdentifier(AccessibilityID.pill)
    }

    func present(_ snapshot: Snapshot) {
        model.snapshot = snapshot
        if snapshot.pill == .idle {
            if item.isVisible { hidePanel() }
            item.isVisible = false
            button?.image = nil
            return
        }

        button?.setAccessibilityLabel(Self.summary(snapshot.pill))
        layoutPill()
        item.isVisible = true
        applyExpand(snapshot.expand)
        // SwiftUI sizes itself on the next layout pass; measure after it.
        DispatchQueue.main.async { [weak self] in
            if self?.panel.isVisible == true { self?.positionPanel() }
        }
    }

    private func showPanel() {
        guard !panel.isVisible else { return }
        positionPanel()
        panel.orderFrontRegardless()
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.outsideClick() }
        }
    }

    func hidePanel() {
        if !autoOpened { onPin(false) }
        autoOpened = false
        model.card = nil
        panel.orderOut(nil)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    /// Renders the pill and panel views to PNGs and records window frames. Works without a visible
    /// screen (locked session, CI), so verification does not depend on `screencapture`.
    func writeSnapshots(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let pill = button?.image, let tiff = pill.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("pill.png"))
        }
        for (name, view) in [("panel", panelHost as NSView)] {
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(name).png"))
        }
        let frames = """
        pill visible: \(item.isVisible)
        pill button window: \(String(describing: button?.window?.frame))
        pill accessibility id: \(button?.accessibilityIdentifier() ?? "nil")
        panel frame: \(panel.frame) visible: \(panel.isVisible)
        panel accessibility id: \(panel.accessibilityIdentifier())
        """
        try frames.write(to: directory.appendingPathComponent("frames.txt"), atomically: true, encoding: .utf8)
    }

    // MARK: Private

    private var button: NSStatusBarButton? { item.button }

    @objc private func pillClicked() {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showMenu()
            return
        }
        if panel.isVisible, !autoOpened { hidePanel() } else { pinOpen() }
    }

    private func showMenu() {
        hidePanel()
        let menu = NSMenu()
        let settings = NSMenuItem(title: String(localized: "Settings…", bundle: .pillboxResources), action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: String(localized: "Quit Pillbox", bundle: .pillboxResources), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        button?.performClick(nil)
        item.menu = nil // so the next left click opens the list again
    }

    @objc private func openSettings() { onSettings() }

    /// A manual click pins the list open. The engine stops sending cards until it closes.
    func pinOpen() {
        guard item.isVisible else { return }
        autoOpened = false
        model.card = nil
        onPin(true)
        showPanel()
        DispatchQueue.main.async { [weak self] in self?.positionPanel() }
    }

    private func outsideClick() {
        if autoOpened { dismissCard() } else { hidePanel() }
    }

    private func dismissCard() {
        dismissedUntil = model.snapshot.expand?.expiresAt ?? dismissedUntil
        hidePanel()
    }

    private func applyExpand(_ request: ExpandRequest?) {
        guard let request else {
            if autoOpened { hidePanel() }
            return
        }
        guard request.expiresAt > dismissedUntil else { return }
        model.card = request
        if !panel.isVisible {
            autoOpened = true
            showPanel()
        }
        DispatchQueue.main.async { [weak self] in self?.positionPanel() }
    }

    /// The pill is the button's own image, not a subview. macOS redraws status items on an inactive display
    /// itself: it dims an image like every other item, but drops a subview's fill and clips its border.
    private func layoutPill() {
        guard let button else { return }
        let renderer = ImageRenderer(content: PillView(model: model))
        renderer.scale = max(button.window?.backingScaleFactor ?? 2, 2)
        guard let image = renderer.nsImage else { return }
        image.isTemplate = false
        image.accessibilityDescription = button.accessibilityLabel()
        button.image = image
        item.length = image.size.width + 4
    }

    private func positionPanel() {
        guard let window = button?.window else { return }
        let size = panelHost.fittingSize
        var frame = NSRect(x: window.frame.midX - size.width / 2, y: window.frame.minY - size.height - 2, width: size.width, height: size.height)
        if let screen = window.screen {
            frame.origin.x = min(max(frame.minX, screen.frame.minX + 8), screen.frame.maxX - size.width - 8)
        }
        panel.setFrame(frame, display: true)
    }

    private static func summary(_ pill: PillState) -> String {
        switch pill {
        case .idle: ""
        case .working(let count, _): String(localized: "\(count) working", bundle: .pillboxResources)
        case .waiting(let count, _): String(localized: "\(count) waiting", bundle: .pillboxResources)
        case .needsYou(let session, let more): String(localized: "\(session.product.displayName) needs you", bundle: .pillboxResources) + (more > 0 ? String(localized: ", plus \(more) more", bundle: .pillboxResources) : "")
        case .done(let session, let more): String(localized: "\(session.product.displayName) finished", bundle: .pillboxResources) + (more > 0 ? String(localized: ", plus \(more) more", bundle: .pillboxResources) : "")
        }
    }
}
