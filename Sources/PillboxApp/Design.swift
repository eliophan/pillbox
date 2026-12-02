import AppKit
import PillboxEngine
import SwiftUI

// MARK: - Status vocabulary shared by the pill and the list

/// Colour lives on icons only, never on backgrounds, buttons or rows. Icons are static.
enum Status {
    case working, waiting, approval, input, done

    init?(_ state: SessionState) {
        switch state {
        case .working: self = .working
        case .waiting: self = .waiting
        case .needsYou(.approval): self = .approval
        case .needsYou(.input): self = .input
        case .done: self = .done
        case .ended: return nil
        }
    }

    var label: String {
        switch self {
        case .working: String(localized: "Working", bundle: .pillboxResources)
        case .waiting: String(localized: "Waiting", bundle: .pillboxResources)
        case .approval: String(localized: "Approval", bundle: .pillboxResources)
        case .input: String(localized: "Input", bundle: .pillboxResources)
        case .done: String(localized: "Done", bundle: .pillboxResources)
        }
    }

    var icon: LucideIcon {
        switch self {
        case .working: .circleDashed
        case .waiting: .circleDotDashed
        case .approval: .shieldCheck
        case .input: .messageCircleQuestionMark
        case .done: .circleCheck
        }
    }

    var color: Color {
        switch self {
        case .working: Color(red: 0.42, green: 0.68, blue: 0.98)
        case .waiting: Color(white: 0.72)
        case .approval: Color(red: 0.96, green: 0.76, blue: 0.30)
        case .input: Color(red: 0.70, green: 0.60, blue: 0.98)
        case .done: Color(red: 0.45, green: 0.85, blue: 0.62)
        }
    }
}

struct StatusIcon: View {
    let status: Status
    var size: CGFloat = 13

    var body: some View {
        LucideGlyph(icon: status.icon, color: status.color).frame(width: size * 1.2, height: size * 1.2)
    }
}

// MARK: - Logos

@MainActor
private enum LogoCache {
    static var images: [Product: NSImage?] = [:]

    static func image(for product: Product) -> NSImage? {
        if let cached = images[product] { return cached }
        let image = NSWorkspace.shared.urlForApplication(withBundleIdentifier: product.bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        images[product] = .some(image)
        return image
    }
}

/// The installed app's icon, clipped to a circle. A glyph stands in when the app is not installed.
struct ProductLogo: View {
    let product: Product
    var size: CGFloat

    var body: some View {
        Group {
            if let image = LogoCache.image(for: product) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill().scaleEffect(1.22)
            } else {
                ZStack {
                    Circle().fill(fallbackFill)
                    Image(systemName: fallbackSymbol)
                        .font(.system(size: size * 0.5, weight: .bold))
                        .foregroundStyle(product == .codex ? .black : .white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var fallbackFill: Color {
        switch product {
        case .claude: Color(red: 0.85, green: 0.47, blue: 0.34)
        case .codex: .white
        case .t3, .openCode: .black
        case .other: .gray
        }
    }

    private var fallbackSymbol: String {
        switch product {
        case .claude: "asterisk"
        case .codex: "circle.hexagongrid"
        case .t3: "square.stack.3d.up.fill"
        case .openCode, .other: "terminal"
        }
    }
}

/// Overlapping logos, shadcn avatar-group style: same size as a single logo, no ring.
struct LogoStack: View {
    let products: [Product]
    var size: CGFloat = 16
    var limit = 3

    var body: some View {
        HStack(spacing: -size * 0.3) {
            ForEach(Array(products.prefix(limit).enumerated()), id: \.element) { index, product in
                ProductLogo(product: product, size: size).zIndex(Double(products.count - index))
            }
            if products.count > limit {
                Text("+\(products.count - limit)", bundle: .pillboxResources)
                    .font(.system(size: size * 0.45, weight: .bold))
                    .frame(width: size, height: size)
                    .background(Circle().fill(Color(white: 0.25)))
            }
        }
    }
}

// MARK: - Glass card

private struct Glass: ViewModifier {
    var radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular.tint(.black.opacity(0.6)), in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        } else {
            content
                .background(Color(white: 0.07).opacity(0.85), in: shape)
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        }
    }
}

extension View {
    func glass(_ radius: CGFloat) -> some View { modifier(Glass(radius: radius)) }
}

// MARK: - Elapsed time

enum Elapsed {
    static func text(from start: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        switch seconds {
        case ..<60: return String(localized: "\(seconds)s", bundle: .pillboxResources)
        case ..<3600: return String(localized: "\(seconds / 60)m", bundle: .pillboxResources)
        case ..<86_400: return String(localized: "\(seconds / 3600)h \(seconds % 3600 / 60)m", bundle: .pillboxResources)
        default: return String(localized: "\(seconds / 86_400)d", bundle: .pillboxResources)
        }
    }
}

extension PillboxEngine.Host {
    var label: String? {
        switch self {
        case .terminal: String(localized: "Terminal", bundle: .pillboxResources)
        case .app: String(localized: "App", bundle: .pillboxResources)
        case .t3: nil
        }
    }
}


extension Product {
    var displayName: String {
        switch self {
        case .claude: String(localized: "Claude", bundle: .pillboxResources)
        case .t3: String(localized: "T3 Code", bundle: .pillboxResources)
        case .codex: String(localized: "Codex", bundle: .pillboxResources)
        case .openCode: String(localized: "OpenCode", bundle: .pillboxResources)
        case .other(let name): name
        }
    }
}

extension AgentSession {
    var displayTitle: String { title ?? String(localized: "\(product.displayName) session", bundle: .pillboxResources) }
    var displayProject: String { project ?? String(localized: "No Project", bundle: .pillboxResources) }
}
