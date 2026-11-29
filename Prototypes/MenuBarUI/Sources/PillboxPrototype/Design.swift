// PROTOTYPE v3: one design for coding agents, with no music metaphors.
// - Pill: system-sized translucent capsule. A spinning dashed ring marks working.
//   Shield/bubble badges mark approval/input. A check marks done.
// - Panel: flat, dense list in the style of T3 Code Bar, grouped by product (Claude, Codex, T3 Code).
import AppKit
import SwiftUI

// MARK: - Status vocabulary (shared by pill, card and list)

enum Status {
    case working, approval, input, done

    init(_ s: Session) {
        switch s.state {
        case .working: self = .working
        case .done: self = .done
        case .needsYou: self = s.need == .approval ? .approval : .input
        }
    }

    var label: String {
        switch self {
        case .working: return "Working"
        case .approval: return "Approval"
        case .input: return "Input"
        case .done: return "Done"
        }
    }

    var color: Color {
        switch self {
        case .working: return Color(red: 0.42, green: 0.68, blue: 0.98)
        case .approval: return Color(red: 0.96, green: 0.76, blue: 0.30)
        case .input: return Color(red: 0.70, green: 0.60, blue: 0.98)
        case .done: return Color(red: 0.45, green: 0.85, blue: 0.62)
        }
    }

    var symbol: String {
        switch self {
        case .working: return "circle.dashed"
        case .approval: return "checkmark.shield"
        case .input: return "questionmark.bubble"
        case .done: return "checkmark.circle"
        }
    }
}

/// The status glyph: static and coloured. Colour lives on icons only, never on backgrounds.
struct StatusIcon: View {
    let status: Status
    var size: CGFloat = 13
    var body: some View {
        Image(systemName: status.symbol)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(status.color)
    }
}

// MARK: - Product logos (real installed app icons, with a glyph fallback)

@MainActor
enum Logos {
    private static var cache: [Product: NSImage] = [:]
    static func image(_ p: Product) -> NSImage? {
        if let c = cache[p] { return c }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: p.bundleID) else { return nil }
        let img = NSWorkspace.shared.icon(forFile: url.path)
        cache[p] = img
        return img
    }
}

struct ProductLogo: View {
    let product: Product
    var size: CGFloat
    var body: some View {
        Group {
            if let img = Logos.image(product) {
                Image(nsImage: img).resizable().interpolation(.high).scaledToFill().scaleEffect(1.22)
            } else {
                ZStack {
                    Circle().fill(product == .claude ? Color(red: 0.85, green: 0.47, blue: 0.34) : product == .codex ? .white : .black)
                    Image(systemName: product == .claude ? "asterisk" : product == .codex ? "circle.hexagongrid" : "square.stack.3d.up.fill")
                        .font(.system(size: size * 0.5, weight: .bold))
                        .foregroundStyle(product == .codex ? .black : .white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

/// Avatar group in the shadcn style: overlapping logos with a ring and a "+N" overflow.
struct LogoStack: View {
    let products: [Product]
    var size: CGFloat = 14
    var ring: Color
    var max = 3
    var body: some View {
        HStack(spacing: -size * 0.3) {
            ForEach(Array(products.prefix(max).enumerated()), id: \.element) { i, p in
                ProductLogo(product: p, size: size)
                    .overlay(Circle().strokeBorder(ring, lineWidth: 1.25))
                    .zIndex(Double(products.count - i))
            }
            if products.count > max {
                Text("+\(products.count - max)").font(.system(size: size * 0.45, weight: .bold))
                    .frame(width: size, height: size).background(Circle().fill(Color(white: 0.25)))
                    .overlay(Circle().strokeBorder(ring, lineWidth: 1.25))
            }
        }
    }
}

struct Glass: ViewModifier {
    var radius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular.tint(.black.opacity(0.6)), in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        } else {
            content
                .background(Color(white: 0.07).opacity(0.85), in: shape)
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        }
    }
}

extension View { func glass(_ r: CGFloat) -> some View { modifier(Glass(radius: r)) } }

// MARK: - Pill (same size as the system Live Activity capsule: 24pt tall, translucent dark)

struct PillView: View {
    @ObservedObject var store: Store
    static let fill = Color(red: 0.06, green: 0.06, blue: 0.09).opacity(0.62)

    var body: some View {
        let products = store.activeProducts
        HStack(spacing: 6) {
            if let s = store.session(store.flash) {
                ProductLogo(product: s.host.product, size: 16)
                StatusIcon(status: .done, size: 11)
                Text("Done")
            } else if let s = store.needsYou.first {
                let st = Status(s)
                ProductLogo(product: s.host.product, size: 16)
                StatusIcon(status: st, size: 11)
                Text(st.label)
                if store.needsYou.count > 1 { Text("+\(store.needsYou.count - 1)").foregroundStyle(.white.opacity(0.6)) }
            } else if products.isEmpty {
                Image(systemName: "moon.zzz").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            } else if products.count == 1 {
                ProductLogo(product: products[0], size: 16)
                StatusIcon(status: .working, size: 11)
                Text("\(store.active.count) working").monospacedDigit()
            } else {
                LogoStack(products: products, size: 16, ring: Color(red: 0.1, green: 0.1, blue: 0.13))
                StatusIcon(status: .working, size: 11)
                Text("\(store.active.count)").monospacedDigit()
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.leading, 5).padding(.trailing, 10)
        .frame(height: 24)
        .background(Capsule().fill(Self.fill))
        .animation(.snappy(duration: 0.3), value: store.flash)
        .animation(.snappy(duration: 0.3), value: store.anyNeedsYou)
        .animation(.snappy(duration: 0.3), value: products)
        .fixedSize()
    }
}

// MARK: - Panel

struct PanelView: View {
    @ObservedObject var store: Store
    var body: some View {
        Group {
            if case .auto(let id) = store.panel, let s = store.session(id) {
                EventCard(store: store, s: s)
            } else {
                ListPanel(store: store)
            }
        }
        .environment(\.colorScheme, .dark)
        .padding(10) // room for shadow
    }
}

/// Auto-expand: one compact card for the event, in the same language as a list row.
struct EventCard: View {
    @ObservedObject var store: Store
    let s: Session
    var body: some View {
        let st = Status(s)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                ProductLogo(product: s.host.product, size: 30)
                    .overlay(alignment: .bottomTrailing) {
                        if s.host.product == .t3 {
                            ProductLogo(product: s.provider == .claude ? .claude : .codex, size: 14)
                                .overlay(Circle().strokeBorder(.black, lineWidth: 1.5)).offset(x: 3, y: 3)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        StatusIcon(status: st, size: 12)
                        Text(st == .approval ? "Approval needed" : st == .input ? "Waiting for your input" : st == .done ? "Finished" : "Working")
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(st.color)
                        Spacer()
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text(elapsed(s.started)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.tertiary)
                        }
                    }
                    Text(s.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text("\(s.project) · \(s.host.product == .t3 ? "T3 Code" : s.host.placeLabel)")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                Button { store.open(s) } label: {
                    HStack(spacing: 5) {
                        StatusIcon(status: st, size: 11)
                        Text(st == .done ? "Open" : "Review")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.12)))
                }.buttonStyle(.plain)
                Button { store.panel = .closed } label: {
                    Text("Later").font(.system(size: 12, weight: .medium))
                        .frame(width: 64, height: 26)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.08)))
                }.buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 320)
        .glass(16)
    }
}

/// Manual open: a flat list grouped by product, dense but complete, in the style of T3 Code Bar.
struct ListPanel: View {
    @ObservedObject var store: Store
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.sessions.isEmpty {
                Text("No agents running").font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 24)
            }
            ForEach(Product.allCases, id: \.self) { p in
                let items = store.sorted.filter { $0.host.product == p }
                if !items.isEmpty {
                    SectionHeader(product: p, items: items)
                    ForEach(items) { s in SessionRow(store: store, s: s) }
                }
            }
            Divider().overlay(.white.opacity(0.06)).padding(.top, 6)
            HStack(spacing: 6) {
                Button {} label: {
                    Label("Get alerts when agents need you", systemImage: "bell.badge")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Status.approval.color)
                }.buttonStyle(.plain)
                Spacer()
                Image(systemName: "gearshape").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
        }
        .padding(.top, 4)
        .frame(width: 340)
        .glass(16)
    }
}

struct SectionHeader: View {
    let product: Product
    let items: [Session]
    var body: some View {
        let active = items.filter { $0.state != .done }.count
        HStack(spacing: 6) {
            ProductLogo(product: product, size: 14)
            Text(product.rawValue.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.4).foregroundStyle(.secondary)
            Spacer()
            if active > 0 { Text("\(active) active").font(.system(size: 10)).foregroundStyle(.tertiary) }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
    }
}

struct SessionRow: View {
    @ObservedObject var store: Store
    let s: Session
    @State private var hover = false
    var body: some View {
        let st = Status(s)
        Button { store.open(s) } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(s.project).font(.system(size: 12)).foregroundStyle(.secondary)
                    if s.host.product != .t3 {
                        Text(s.host.placeLabel).font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                    Spacer()
                    StatusIcon(status: st, size: 11)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(st == .working ? "\(st.label) \(elapsed(s.started))" : st == .done ? "\(st.label) · \(elapsed(s.changed))" : st.label)
                            .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(st.color)
                    }
                }
                HStack(spacing: 6) {
                    Text(s.title).font(.system(size: 13, weight: st == .done ? .regular : .semibold))
                        .foregroundStyle(st == .done ? .secondary : .primary).lineLimit(1)
                    Spacer()
                    if s.host.product == .t3 {
                        ProductLogo(product: s.provider == .claude ? .claude : .codex, size: 13).opacity(0.85)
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
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
