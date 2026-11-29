import PillboxEngine
import SwiftUI

/// One compact card for the events the engine asked to show. Several events merge into one card
/// with one line each. Colour stays on the status icon; the buttons are neutral.
struct EventCardPanel: View {
    let card: ExpandRequest
    let now: Date
    let onReview: () -> Void
    let onLater: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(card.events, id: \.session.id) { event in
                EventLine(event: event, now: now)
            }
            HStack(spacing: 8) {
                Spacer()
                CardButton(title: String(localized: "Later", bundle: .module), action: onLater)
                CardButton(title: primaryTitle, action: onReview)
            }
        }
        .padding(12)
        .frame(width: 340)
        .glass(16)
        .environment(\.colorScheme, .dark)
        .padding(10)
        .accessibilityIdentifier("pillbox.card")
    }

    private var primaryTitle: String {
        card.events.contains { if case .needsYou = $0.kind { true } else { false } } ? String(localized: "Review", bundle: .module) : String(localized: "Open", bundle: .module)
    }
}

private struct EventLine: View {
    let event: CardEvent
    let now: Date

    var body: some View {
        let session = event.session
        HStack(alignment: .top, spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                ProductLogo(product: session.product, size: 28)
                if let provider = session.provider {
                    ProductLogo(product: provider == .claude ? .claude : .codex, size: 12)
                        .offset(x: 3, y: 3)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    StatusIcon(status: status, size: 12)
                    Text(phrase).font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(Elapsed.text(from: event.at, to: now)).font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                Text(session.title).font(.system(size: 13)).lineLimit(1)
                Text([session.project, hostTag].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    private var status: Status {
        switch event.kind {
        case .needsYou(.approval): .approval
        case .needsYou(.input): .input
        case .done: .done
        }
    }

    private var phrase: String {
        switch event.kind {
        case .needsYou(.approval): String(localized: "Approval needed", bundle: .module)
        case .needsYou(.input): String(localized: "Waiting for your input", bundle: .module)
        case .done: String(localized: "Finished", bundle: .module)
        }
    }

    private var hostTag: String? {
        switch event.session.host {
        case .terminal: String(localized: "Terminal", bundle: .module)
        case .app: String(localized: "App", bundle: .module)
        case .t3: nil
        }
    }
}

private struct CardButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12).padding(.vertical, 4)
                .background(Capsule().fill(.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }
}
