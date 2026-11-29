// PROTOTYPE — three structurally different pill + panel designs. Throwaway.
import SwiftUI

// MARK: - Shared bits

struct ProviderBadge: View {
    let provider: Provider
    var size: CGFloat = 14
    var body: some View {
        Image(systemName: provider.symbol)
            .font(.system(size: size * 0.6, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(provider.tint, in: Circle())
    }
}

struct HostIcon: View {
    let session: Session
    var size: CGFloat = 28
    var body: some View {
        Image(systemName: session.host.symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: size, height: size)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .overlay(alignment: .bottomTrailing) { ProviderBadge(provider: session.provider, size: size * 0.5).offset(x: 3, y: 3) }
    }
}

struct Glass: ViewModifier {
    var radius: CGFloat
    var dark = false
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(dark ? .regular.tint(.black.opacity(0.55)) : .regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            content.background(dark ? AnyShapeStyle(.black.opacity(0.75)) : AnyShapeStyle(.regularMaterial),
                               in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }
}

extension View {
    func glass(_ radius: CGFloat, dark: Bool = false) -> some View { modifier(Glass(radius: radius, dark: dark)) }
}

struct Pulse: View {
    var color: Color
    @State private var on = false
    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .opacity(on ? 0.35 : 1)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
    }
}

// MARK: - Pills (live in the real menu bar)

struct PillView: View {
    @ObservedObject var store: Store
    var body: some View {
        Group {
            switch store.variant {
            case 0: IslandPill(store: store)
            case 1: NativePill(store: store)
            default: TickerPill(store: store)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: store.flash)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: store.anyNeedsYou)
        .fixedSize()
    }
}

/// A: black Live-Activity capsule. Grows to show the event, then shrinks back.
struct IslandPill: View {
    @ObservedObject var store: Store
    var body: some View {
        HStack(spacing: 6) {
            if let s = store.session(store.flash) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("\(s.host.rawValue) · Done").font(.system(size: 12, weight: .semibold))
            } else if let s = store.needsYou.first {
                Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                Text("\(s.host.rawValue) · Needs you").font(.system(size: 12, weight: .semibold))
                if store.needsYou.count > 1 { Text("+\(store.needsYou.count - 1)").font(.system(size: 11, weight: .bold)).foregroundStyle(.orange) }
            } else {
                Image(systemName: "sparkles").foregroundStyle(store.active.isEmpty ? .gray : .green)
                Text("\(store.active.count)").font(.system(size: 12, weight: .semibold)).monospacedDigit()
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(Capsule().fill(.black))
        .overlay(Capsule().strokeBorder(store.anyNeedsYou ? Color.orange.opacity(0.9) : .clear, lineWidth: 1.5))
    }
}

/// B: blends in like a system menu extra. One dot per active session, coloured by state.
struct NativePill: View {
    @ObservedObject var store: Store
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: store.flash != nil ? "checkmark.circle.fill" : "square.stack.3d.up")
                .font(.system(size: 13, weight: .medium))
            HStack(spacing: 3) {
                ForEach(store.sorted.filter { $0.state != .done }.prefix(5)) { s in
                    Circle().fill(s.state == .needsYou ? Color.orange : Color.primary.opacity(0.55)).frame(width: 6, height: 6)
                }
            }
            if store.anyNeedsYou {
                Text("\(store.needsYou.count)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 5).frame(height: 15).background(Capsule().fill(.orange))
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 22)
    }
}

/// C: a text ticker that rotates through sessions, most urgent first.
struct TickerPill: View {
    @ObservedObject var store: Store
    var body: some View {
        let list = store.sorted.filter { $0.state != .done }
        let s: Session? = store.session(store.flash) ?? store.needsYou.first ?? (list.isEmpty ? nil : list[store.tick % list.count])
        HStack(spacing: 6) {
            if let s {
                ProviderBadge(provider: s.provider, size: 14)
                Text(s.project).font(.system(size: 12, weight: .semibold))
                Text(s.state == .working ? elapsed(s.started) : s.state.label)
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(s.state == .needsYou ? .white : .secondary)
                    .padding(.horizontal, 5).frame(height: 15)
                    .background(Capsule().fill(s.state == .needsYou ? Color.orange : .clear))
                if list.count > 1 { Text("\(list.count)").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary) }
            } else {
                Image(systemName: "moon.zzz").font(.system(size: 12))
                Text("Idle").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(Capsule().fill(.primary.opacity(0.08)))
        .id(s?.id)
        .transition(.push(from: .bottom))
    }
}

// MARK: - Panels (float under the pill, never take focus)

struct PanelView: View {
    @ObservedObject var store: Store
    var body: some View {
        Group {
            switch store.variant {
            case 0: IslandPanel(store: store)
            case 1: NativePanel(store: store)
            default: FeedPanel(store: store)
            }
        }
        .padding(8) // room for shadow
    }

    static func focusID(_ store: Store) -> UUID? { if case .auto(let id) = store.panel { return id } else { return nil } }
}

/// A: Live Activity card. Auto-expand shows only the event as a hero; manual shows hero + the rest.
struct IslandPanel: View {
    @ObservedObject var store: Store
    var body: some View {
        let autoID = PanelView.focusID(store)
        let hero = store.session(autoID) ?? store.sorted.first
        VStack(alignment: .leading, spacing: 12) {
            if let hero {
                HStack(alignment: .top, spacing: 12) {
                    HostIcon(session: hero, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(hero.state.label).font(.system(size: 15, weight: .semibold)).foregroundStyle(hero.state == .needsYou ? .orange : .white)
                            Spacer()
                            TimelineView(.periodic(from: .now, by: 1)) { _ in
                                Text(elapsed(hero.started)).font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.6))
                            }
                        }
                        Text(hero.title).font(.system(size: 13)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                        Text("\(hero.host.rawValue) · \(hero.project)").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                    }
                }
                if hero.state == .working { ProgressView().progressViewStyle(.linear).tint(.green) }
                if hero.state == .needsYou {
                    Button { store.open(hero) } label: { Text("Open \(hero.host.rawValue)").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(.orange).controlSize(.large)
                }
            }
            if autoID == nil {
                let rest = store.sorted.filter { $0.id != hero?.id }
                if !rest.isEmpty {
                    Divider().overlay(.white.opacity(0.15))
                    ForEach(rest) { s in
                        Button { store.open(s) } label: {
                            HStack(spacing: 8) {
                                ProviderBadge(provider: s.provider, size: 16)
                                Text(s.project).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                                Text(s.title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                                Spacer()
                                Image(systemName: s.state.symbol).foregroundStyle(s.state == .done ? .white.opacity(0.5) : s.state.color).font(.system(size: 11))
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 340)
        .glass(26, dark: true)
        .environment(\.colorScheme, .dark)
    }
}

/// B: native, Control-Center-like list grouped by host, with the alerts hint row.
struct NativePanel: View {
    @ObservedObject var store: Store
    var body: some View {
        let highlight = PanelView.focusID(store)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Agents").font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("\(store.active.count) active").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ForEach(["T3 Code", "Terminal", "Apps"], id: \.self) { group in
                let items = store.sorted.filter { $0.host.group == group }
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 6)
                        VStack(spacing: 0) {
                            ForEach(items) { s in Row(store: store, s: s, highlighted: s.id == highlight) }
                        }
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
            HStack(spacing: 8) {
                Image(systemName: "bell.badge").foregroundStyle(.orange)
                Text("Get alerted when Claude/Codex needs you").font(.system(size: 11))
                Spacer()
                Button("Enable") {}.controlSize(.small)
            }
            .padding(8)
            .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(12)
        .frame(width: 360)
        .glass(18)
    }

    struct Row: View {
        @ObservedObject var store: Store
        let s: Session
        let highlighted: Bool
        @State private var hover = false
        var body: some View {
            Button { store.open(s) } label: {
                HStack(spacing: 10) {
                    HostIcon(session: s, size: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.project).font(.system(size: 12, weight: .semibold))
                        Text(s.title).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        HStack(spacing: 4) {
                            if s.state == .working { Pulse(color: .green) } else { Image(systemName: s.state.symbol).font(.system(size: 10)).foregroundStyle(s.state.color) }
                            Text(s.state.label).font(.system(size: 11, weight: .medium)).foregroundStyle(s.state == .needsYou ? .orange : .secondary)
                        }
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text(elapsed(s.started)).font(.system(size: 10)).monospacedDigit().foregroundStyle(.tertiary)
                        }
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(highlighted ? Color.orange.opacity(0.18) : hover ? Color.primary.opacity(0.06) : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
        }
    }
}

/// C: sessions as a chip strip on top, chronological activity feed below.
struct FeedPanel: View {
    @ObservedObject var store: Store
    var body: some View {
        let autoID = PanelView.focusID(store)
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(store.sorted) { s in
                        Button { store.open(s) } label: {
                            HStack(spacing: 5) {
                                ProviderBadge(provider: s.provider, size: 14)
                                Text(s.project).font(.system(size: 11, weight: .semibold))
                                Image(systemName: s.state.symbol).font(.system(size: 9)).foregroundStyle(s.state.color)
                            }
                            .padding(.horizontal, 8).frame(height: 24)
                            .background(Capsule().fill(s.id == autoID ? Color.orange.opacity(0.25) : Color.primary.opacity(0.07)))
                        }.buttonStyle(.plain)
                    }
                }
            }
            Text("ACTIVITY").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(store.feed.prefix(autoID == nil ? 8 : 1)) { e in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: e.state.symbol).foregroundStyle(e.state.color).font(.system(size: 12)).frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.text).font(.system(size: 12)).lineLimit(2)
                            TimelineView(.periodic(from: .now, by: 1)) { _ in
                                Text("\(elapsed(e.at)) ago").font(.system(size: 10)).foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
                if store.feed.isEmpty { Text("No activity yet").font(.system(size: 12)).foregroundStyle(.secondary) }
            }
        }
        .padding(14)
        .frame(width: 320)
        .glass(20)
    }
}
