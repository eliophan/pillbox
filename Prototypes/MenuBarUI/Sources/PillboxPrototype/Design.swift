// PROTOTYPE v2 — one design: Live Activity capsule pill (from A) + grouped list panel (from B),
// grouped by product (Claude, Codex, T3 Code), real app icons, shadcn-style stacked avatars.
import AppKit
import SwiftUI

// MARK: - Product logos (real installed app icons; glyph fallback)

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
                Image(nsImage: img).resizable().interpolation(.high).scaledToFill()
                    .scaleEffect(1.22) // app icons carry transparent margins; crop into a circle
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

/// shadcn-style avatar group: overlapping circles with a ring in the background colour, "+N" overflow.
struct LogoStack: View {
    let products: [Product]
    var size: CGFloat = 16
    var ring: Color = .black
    var max = 3
    var body: some View {
        HStack(spacing: -size * 0.32) {
            ForEach(Array(products.prefix(max).enumerated()), id: \.element) { i, p in
                ProductLogo(product: p, size: size)
                    .overlay(Circle().strokeBorder(ring, lineWidth: 1.5))
                    .zIndex(Double(products.count - i))
            }
            if products.count > max {
                Text("+\(products.count - max)")
                    .font(.system(size: size * 0.45, weight: .bold)).foregroundStyle(.white.opacity(0.8))
                    .frame(width: size, height: size)
                    .background(Circle().fill(Color(white: 0.22)))
                    .overlay(Circle().strokeBorder(ring, lineWidth: 1.5))
            }
        }
    }
}

/// Now Playing style activity bars. Animate while agents work; orange while one waits.
struct ActivityBars: View {
    var color: Color
    var animating: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !animating)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 1.5) {
                ForEach(0..<4) { i in
                    let h = animating ? 3 + 7 * abs(sin(t * 3.2 + Double(i) * 0.9)) : 3
                    Capsule().fill(color).frame(width: 2, height: h)
                }
            }
            .frame(height: 11)
        }
    }
}

struct Glass: ViewModifier {
    var radius: CGFloat
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular.tint(.black.opacity(0.45)), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }
}

extension View { func glass(_ r: CGFloat) -> some View { modifier(Glass(radius: r)) } }

// MARK: - Pill

struct PillView: View {
    @ObservedObject var store: Store
    var body: some View {
        let products = store.activeProducts
        HStack(spacing: 6) {
            if let s = store.session(store.flash) {
                ProductLogo(product: s.host.product, size: 16)
                Image(systemName: "checkmark.circle.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.green)
                Text("Done").font(.system(size: 12, weight: .semibold))
            } else if let s = store.needsYou.first {
                ProductLogo(product: s.host.product, size: 16)
                Text("Needs you").font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
                if store.needsYou.count > 1 {
                    Text("\(store.needsYou.count)").font(.system(size: 10, weight: .bold)).foregroundStyle(.black)
                        .frame(minWidth: 14, minHeight: 14).background(Circle().fill(.orange))
                }
            } else if products.isEmpty {
                Image(systemName: "moon.zzz.fill").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            } else if products.count == 1 {
                ProductLogo(product: products[0], size: 16)
                Text("\(store.active.count) working").font(.system(size: 12, weight: .semibold)).monospacedDigit()
            } else {
                LogoStack(products: products, size: 16)
                Text("\(store.active.count)").font(.system(size: 12, weight: .semibold)).monospacedDigit()
            }
            if store.flash == nil && !store.active.isEmpty {
                ActivityBars(color: store.anyNeedsYou ? .orange : .white.opacity(0.7), animating: !store.anyNeedsYou)
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 4).padding(.trailing, 9)
        .frame(height: 22)
        .background(Capsule().fill(.black))
        .overlay(Capsule().strokeBorder(store.anyNeedsYou ? Color.orange.opacity(0.85) : .clear, lineWidth: 1.2))
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: store.flash)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: store.anyNeedsYou)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: products)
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

/// Auto-expand: a single Live Activity card for the event, like Now Playing.
struct EventCard: View {
    @ObservedObject var store: Store
    let s: Session
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ZStack(alignment: .bottomTrailing) {
                    ProductLogo(product: s.host.product, size: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    if s.host.product == .t3 { ProductLogo(product: s.provider == .claude ? .claude : .codex, size: 20).overlay(Circle().strokeBorder(.black, lineWidth: 2)).offset(x: 4, y: 4) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.state == .needsYou ? "Needs your approval" : s.state == .done ? "Finished" : "Working")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(s.state == .needsYou ? .orange : .white)
                    Text(s.title).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    Text("\(s.host.product.rawValue) · \(s.project)").font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing) {
                    if s.state == .done {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).foregroundStyle(.green)
                    } else {
                        ActivityBars(color: s.state == .needsYou ? .orange : .green, animating: s.state == .working)
                    }
                    Spacer()
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(elapsed(s.started)).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
                    }
                }
                .frame(height: 52)
            }
            HStack(spacing: 10) {
                Button { store.open(s) } label: {
                    Text(s.state == .needsYou ? "Review in \(s.host.product == .t3 ? "T3 Code" : s.host.placeLabel)" : "Open")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity).frame(height: 30)
                        .background(Capsule().fill(s.state == .needsYou ? Color.orange : Color.white.opacity(0.14)))
                        .foregroundStyle(s.state == .needsYou ? .black : .white)
                }.buttonStyle(.plain)
                Button { store.panel = .closed } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                        .frame(width: 30, height: 30).background(Circle().fill(Color.white.opacity(0.14)))
                }.buttonStyle(.plain)
            }
        }
        .padding(18)
        .frame(width: 360)
        .glass(28)
    }
}

/// Manual open: sessions grouped by product, Live Activity material, macOS list behaviour.
struct ListPanel: View {
    @ObservedObject var store: Store
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if store.sessions.isEmpty {
                Text("No agents running").font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 20)
            }
            ForEach(Product.allCases, id: \.self) { p in
                let items = store.sorted.filter { $0.host.product == p }
                if !items.isEmpty { ProductSection(store: store, product: p, items: items) }
            }
            HStack(spacing: 10) {
                Image(systemName: "bell.badge.fill").font(.system(size: 13)).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Know when an agent needs you").font(.system(size: 12, weight: .semibold))
                    Text("Adds lightweight hooks to Claude and Codex").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Enable") {}.buttonStyle(.borderedProminent).tint(.orange).controlSize(.small)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.06)))
        }
        .padding(14)
        .frame(width: 380)
        .glass(28)
    }
}

struct ProductSection: View {
    @ObservedObject var store: Store
    let product: Product
    let items: [Session]
    var body: some View {
        let working = items.filter { $0.state == .working }.count
        let waiting = items.filter { $0.state == .needsYou }.count
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ProductLogo(product: product, size: 20)
                Text(product.rawValue).font(.system(size: 13, weight: .bold))
                Spacer()
                if waiting > 0 { Text("\(waiting) needs you").font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange) }
                if working > 0 { Text("\(working) working").font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 4)
            VStack(spacing: 2) {
                ForEach(items) { s in SessionRow(store: store, s: s) }
            }
        }
    }
}

struct SessionRow: View {
    @ObservedObject var store: Store
    let s: Session
    @State private var hover = false
    var body: some View {
        Button { store.open(s) } label: {
            HStack(spacing: 10) {
                StateDot(state: s.state)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(s.project).font(.system(size: 13, weight: .semibold))
                        if s.host.product == .t3 {
                            ProductLogo(product: s.provider == .claude ? .claude : .codex, size: 13)
                        } else {
                            Text(s.host.placeLabel).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                                .padding(.horizontal, 5).frame(height: 15)
                                .background(Capsule().fill(.white.opacity(0.08)))
                        }
                    }
                    Text(s.title).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if s.state == .needsYou {
                    Text("Review").font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                        .padding(.horizontal, 10).frame(height: 22).background(Capsule().fill(.orange))
                } else {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(s.state == .done ? "Done" : "Working").font(.system(size: 11, weight: .medium))
                            .foregroundStyle(s.state == .done ? Color.secondary : Color.green)
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text(elapsed(s.state == .done ? s.changed : s.started) + (s.state == .done ? " ago" : ""))
                                .font(.system(size: 10)).monospacedDigit().foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(s.state == .needsYou ? Color.orange.opacity(0.14) : hover ? Color.white.opacity(0.08) : Color.white.opacity(0.03))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct StateDot: View {
    let state: SessionState
    @State private var pulse = false
    var body: some View {
        ZStack {
            if state == .working {
                Circle().fill(Color.green.opacity(0.35)).frame(width: 14, height: 14).scaleEffect(pulse ? 1 : 0.5).opacity(pulse ? 0 : 1)
                    .animation(.easeOut(duration: 1.4).repeatForever(autoreverses: false), value: pulse)
            }
            if state == .done {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                Circle().fill(state == .needsYou ? Color.orange : Color.green).frame(width: 8, height: 8)
            }
        }
        .frame(width: 14, height: 14)
        .onAppear { pulse = true }
    }
}
