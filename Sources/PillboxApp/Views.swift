import AppKit
import PillboxEngine
import SwiftUI

@MainActor
final class SnapshotModel: ObservableObject {
    @Published var snapshot = Snapshot.empty
    /// The event card to show instead of the list, while the engine's expand request is open.
    @Published var card: ExpandRequest?
    @Published var alertsEnabled = false
    var onAlerts: () -> Void = {}
    var onDisableAlerts: () -> Void = {}
    var onSettings: () -> Void = {}
    var onReview: () -> Void = {}
    var onLater: () -> Void = {}
    var onPair: () -> Void = {}
    var onSelect: (AgentSession) -> Void = { _ in }
}

// MARK: - Pill

/// 24pt capsule matching the system Live Activity capsule.
struct PillView: View {
    @ObservedObject var model: SnapshotModel

    var body: some View {
        HStack(spacing: 6) {
            switch model.snapshot.pill {
            case .idle:
                Image(systemName: "moon.zzz").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            case .working(let count, let products):
                ActiveContent(status: .working, count: count, products: products)
            case .waiting(let count, let products):
                ActiveContent(status: .waiting, count: count, products: products)
            case .needsYou(let session, let more):
                let status = Status(session.state) ?? .approval
                ProductLogo(product: session.product, size: 16)
                StatusIcon(status: status, size: 11)
                if more > 0 { Text("+\(more)", bundle: .module).foregroundStyle(.white.opacity(0.6)) }
            case .done(let session, let more):
                ProductLogo(product: session.product, size: 16)
                StatusIcon(status: .done, size: 11)
                if more > 0 { Text("+\(more)", bundle: .module).foregroundStyle(.white.opacity(0.6)) }
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(Capsule().fill(Color.black.opacity(0.7)))
        // The system capsule's hairline. It keeps the pill visible on a black full-screen menu bar, and on an
        // inactive display, where macOS redraws the item without its dark fill.
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
        .fixedSize()
    }
}

/// Logo (or overlapping logos for several products), status icon and count.
private struct ActiveContent: View {
    let status: Status
    let count: Int
    let products: [Product]

    var body: some View {
        if products.count == 1 {
            ProductLogo(product: products[0], size: 16)
        } else {
            LogoStack(products: products, size: 16)
        }
        StatusIcon(status: status, size: 11)
        Text("\(count)", bundle: .module).monospacedDigit()
    }
}

// MARK: - Panel

struct ListPanel: View {
    @ObservedObject var model: SnapshotModel

    var body: some View {
        if let card = model.card {
            EventCardPanel(card: card, now: model.snapshot.generatedAt, onReview: model.onReview, onLater: model.onLater)
        } else {
            list
        }
    }

    @ViewBuilder private var list: some View {
        let snapshot = model.snapshot
        let groups = Product.ordered(snapshot.sessions.map(\.product) + snapshot.pairingRequired)
        VStack(alignment: .leading, spacing: 0) {
            if groups.isEmpty {
                Text("No agents running", bundle: .module)
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 24)
            }
            ForEach(Array(groups.enumerated()), id: \.element) { index, product in
                if index > 0 { Divider().overlay(.white.opacity(0.08)).padding(.horizontal, 12).padding(.top, 6) }
                let items = snapshot.sessions.filter { $0.product == product }
                GroupHeader(product: product, items: items)
                if snapshot.pairingRequired.contains(product) { PairingRow(product: product, action: model.onPair) }
                ForEach(items) { SessionRow(session: $0, now: snapshot.generatedAt, onSelect: model.onSelect) }
            }
            Divider().overlay(.white.opacity(0.06)).padding(.top, 6)
            HStack {
                if model.alertsEnabled {
                    Text("Alerts on", bundle: .module).font(.system(size: 11)).foregroundStyle(.secondary)
                    Button(String(localized: "Turn off alerts", bundle: .module)) { model.onDisableAlerts() }.buttonStyle(.plain).font(.system(size: 11))
                } else {
                    Button(String(localized: "Get alerts when agents need you", bundle: .module)) { model.onAlerts() }.buttonStyle(.plain).font(.system(size: 11))
                }
                Spacer()
                Button { model.onSettings() } label: {
                    Image(systemName: "gearshape").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Settings", bundle: .module))
                .accessibilityIdentifier("pillbox.settings")
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
        }
        .padding(.top, 4)
        .frame(width: 340)
        .glass(16)
        .environment(\.colorScheme, .dark)
        .padding(10) // room for the window shadow
    }
}

private struct GroupHeader: View {
    let product: Product
    let items: [AgentSession]

    var body: some View {
        let active = items.filter { $0.state == .working || $0.state == .waiting || $0.state.isNeedsYou }.count
        HStack(spacing: 6) {
            ProductLogo(product: product, size: 14)
            Text(product.displayName.uppercased())
                .font(.system(size: 10, weight: .semibold)).tracking(0.4).foregroundStyle(.secondary)
            Spacer()
            Text("\(active) active", bundle: .module).font(.system(size: 10)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
    }
}

/// Shown instead of guessed states when a source's data format is not understood.
private struct PairingRow: View {
    let product: Product
    let action: () -> Void

    var body: some View {
        Button(action: action) { HStack(spacing: 6) {
            Image(systemName: "link").font(.system(size: 11)).foregroundStyle(.secondary)
            Text("Pair with \(product.pairingName)", bundle: .module).font(.system(size: 13)).foregroundStyle(.secondary)
            Spacer()
        } }
        .buttonStyle(.plain)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .accessibilityIdentifier("pillbox.pair.\(product.rawValue)")
    }
}

private extension Product {
    var pairingName: String { self == .t3 ? String(localized: "T3", bundle: .module) : displayName }
}

private struct SessionRow: View {
    let session: AgentSession
    let now: Date
    let onSelect: (AgentSession) -> Void
    @State private var hover = false

    private var isActive: Bool { session.state == .working || session.state == .waiting }

    var body: some View {
        let status = Status(session.state)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(session.displayProject).font(.system(size: 12)).foregroundStyle(.secondary)
                if let tag = session.host.label { Text(tag).font(.system(size: 10)).foregroundStyle(.tertiary) }
                Spacer()
                if let status { StatusIcon(status: status, size: 11) }
                Text(statusText(status))
                    .font(.system(size: 11, weight: .medium)).monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Text(session.displayTitle)
                    .font(.system(size: 13, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? .primary : .secondary)
                    .lineLimit(1)
                if let provider = session.provider {
                    Spacer(minLength: 0)
                    ProductLogo(product: provider == .claude ? .claude : .codex, size: 12)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hover ? Color.white.opacity(0.07) : .clear)
                .padding(.horizontal, 4)
        )
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture {
            onSelect(session)
        }
    }



    private func statusText(_ status: Status?) -> String {
        switch status {
        case .working?: String(localized: "Working \(Elapsed.text(from: session.started, to: now))", bundle: .module)
        case .waiting?: String(localized: "Waiting \(Elapsed.text(from: session.started, to: now))", bundle: .module)
        case .done?: String(localized: "Done · \(Elapsed.text(from: session.changed, to: now))", bundle: .module)
        case .approval?: String(localized: "Approval · \(Elapsed.text(from: session.changed, to: now))", bundle: .module)
        case .input?: String(localized: "Input · \(Elapsed.text(from: session.changed, to: now))", bundle: .module)
        case nil: String(localized: "Ended · \(Elapsed.text(from: session.changed, to: now))", bundle: .module)
        }
    }
}

private extension SessionState {
    var isNeedsYou: Bool { if case .needsYou = self { true } else { false } }
}
