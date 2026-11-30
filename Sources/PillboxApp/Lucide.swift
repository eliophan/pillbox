import SwiftUI

/// The Lucide icons T3 Code uses for thread status, drawn from Lucide's own path data (ISC, see
/// THIRD_PARTY_NOTICES.md) on its 24-unit grid with its default 2-unit round stroke.
enum LucideIcon {
    case circleDashed, circleDotDashed, shieldCheck, messageCircleQuestionMark, circleCheck

    fileprivate var elements: [Element] {
        switch self {
        case .circleDashed: [
            .path("M10.1 2.182a10 10 0 0 1 3.8 0"), .path("M13.9 21.818a10 10 0 0 1-3.8 0"),
            .path("M17.609 3.721a10 10 0 0 1 2.69 2.7"), .path("M2.182 13.9a10 10 0 0 1 0-3.8"),
            .path("M20.279 17.609a10 10 0 0 1-2.7 2.69"), .path("M21.818 10.1a10 10 0 0 1 0 3.8"),
            .path("M3.721 6.391a10 10 0 0 1 2.7-2.69"), .path("M6.391 20.279a10 10 0 0 1-2.69-2.7"),
        ]
        case .circleDotDashed: [
            .path("M10.1 2.18a9.93 9.93 0 0 1 3.8 0"), .path("M17.6 3.71a9.95 9.95 0 0 1 2.69 2.7"),
            .path("M21.82 10.1a9.93 9.93 0 0 1 0 3.8"), .path("M20.29 17.6a9.95 9.95 0 0 1-2.7 2.69"),
            .path("M13.9 21.82a9.94 9.94 0 0 1-3.8 0"), .path("M6.4 20.29a9.95 9.95 0 0 1-2.69-2.7"),
            .path("M2.18 13.9a9.93 9.93 0 0 1 0-3.8"), .path("M3.71 6.4a9.95 9.95 0 0 1 2.7-2.69"),
            .circle(cx: 12, cy: 12, r: 1),
        ]
        case .shieldCheck: [
            .path("M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z"),
            .path("m9 12 2 2 4-4"),
        ]
        case .messageCircleQuestionMark: [
            .path("M2.992 16.342a2 2 0 0 1 .094 1.167l-1.065 3.29a1 1 0 0 0 1.236 1.168l3.413-.998a2 2 0 0 1 1.099.092 10 10 0 1 0-4.777-4.719"),
            .path("M9.09 9a3 3 0 0 1 5.83 1c0 2-3 3-3 3"), .path("M12 17h.01"),
        ]
        case .circleCheck: [.circle(cx: 12, cy: 12, r: 10), .path("m9 12 2 2 4-4")]
        }
    }
}

struct LucideGlyph: View {
    let icon: LucideIcon
    let color: Color

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 24
            let transform = CGAffineTransform(scaleX: scale, y: scale)
            let style = StrokeStyle(lineWidth: 2 * scale, lineCap: .round, lineJoin: .round)
            for element in icon.elements {
                context.stroke(element.path.applying(transform), with: .color(color), style: style)
            }
        }
    }
}

private enum Element {
    case path(String)
    case circle(cx: CGFloat, cy: CGFloat, r: CGFloat)

    var path: Path {
        switch self {
        case .path(let data): SVGPath.parse(data)
        case .circle(let cx, let cy, let r): Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
        }
    }
}

/// The subset of SVG path syntax Lucide uses: M L H V C A Z, absolute and relative, with implicit repeats.
enum SVGPath {
    static func parse(_ data: String) -> Path {
        var scanner = Tokens(data)
        var path = Path()
        var current = CGPoint.zero
        var start = CGPoint.zero
        var command: Character = "M"
        while let next = scanner.command() ?? scanner.repeated(command) {
            command = next
            let relative = command.isLowercase
            let base = relative ? current : .zero
            switch command.uppercased() {
            case "M":
                current = scanner.point(offset: base)
                path.move(to: current)
                start = current
                command = relative ? "l" : "L" // later pairs are line-tos
            case "L":
                current = scanner.point(offset: base)
                path.addLine(to: current)
            case "H":
                current.x = scanner.number() + (relative ? current.x : 0)
                path.addLine(to: current)
            case "V":
                current.y = scanner.number() + (relative ? current.y : 0)
                path.addLine(to: current)
            case "C":
                let c1 = scanner.point(offset: base), c2 = scanner.point(offset: base)
                current = scanner.point(offset: base)
                path.addCurve(to: current, control1: c1, control2: c2)
            case "A":
                let rx = scanner.number(), ry = scanner.number(), rotation = scanner.number()
                let large = scanner.flag(), sweep = scanner.flag()
                let end = scanner.point(offset: base)
                addArc(to: &path, from: current, to: end, rx: rx, ry: ry, rotation: rotation, large: large, sweep: sweep)
                current = end
            case "Z":
                path.closeSubpath()
                current = start
            default:
                return path
            }
        }
        return path
    }

    /// SVG endpoint arc to cubic Béziers (SVG 1.1 implementation notes, F.6.5), at most 90° per segment.
    private static func addArc(
        to path: inout Path, from p0: CGPoint, to p1: CGPoint,
        rx: CGFloat, ry: CGFloat, rotation: CGFloat, large: Bool, sweep: Bool
    ) {
        guard rx != 0, ry != 0, p0 != p1 else { path.addLine(to: p1); return }
        var rx = abs(rx), ry = abs(ry)
        let phi = rotation * .pi / 180, cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy, y1 = -sinPhi * dx + cosPhi * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 { rx *= lambda.squareRoot(); ry *= lambda.squareRoot() }
        let numerator = max(0, rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1)
        var factor = (numerator / (rx * rx * y1 * y1 + ry * ry * x1 * x1)).squareRoot()
        if large == sweep { factor = -factor }
        let cxp = factor * rx * y1 / ry, cyp = -factor * ry * x1 / rx
        let cx = cosPhi * cxp - sinPhi * cyp + (p0.x + p1.x) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + (p0.y + p1.y) / 2
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let theta = angle(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
        var delta = angle((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }
        let segments = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / CGFloat(segments)
        let k = 4 / 3 * tan(step / 4)
        func point(_ t: CGFloat) -> CGPoint {
            let x = rx * cos(t), y = ry * sin(t)
            return CGPoint(x: cx + cosPhi * x - sinPhi * y, y: cy + sinPhi * x + cosPhi * y)
        }
        func derivative(_ t: CGFloat) -> CGPoint {
            let x = -rx * sin(t), y = ry * cos(t)
            return CGPoint(x: cosPhi * x - sinPhi * y, y: sinPhi * x + cosPhi * y)
        }
        for index in 0..<segments {
            let a = theta + step * CGFloat(index), b = a + step
            let pa = point(a), pb = index == segments - 1 ? p1 : point(b)
            let da = derivative(a), db = derivative(b)
            path.addCurve(to: pb, control1: CGPoint(x: pa.x + k * da.x, y: pa.y + k * da.y),
                          control2: CGPoint(x: pb.x - k * db.x, y: pb.y - k * db.y))
        }
    }

    private struct Tokens {
        private let chars: [Character]
        private var index = 0

        init(_ text: String) { chars = Array(text) }

        private mutating func skipSeparators() {
            while index < chars.count, chars[index] == " " || chars[index] == "," { index += 1 }
        }

        mutating func command() -> Character? {
            skipSeparators()
            guard index < chars.count, chars[index].isLetter else { return nil }
            defer { index += 1 }
            return chars[index]
        }

        /// The previous command again, when numbers follow without a new letter.
        mutating func repeated(_ command: Character) -> Character? {
            skipSeparators()
            guard index < chars.count, command.uppercased() != "Z" else { return nil }
            return command
        }

        mutating func number() -> CGFloat {
            skipSeparators()
            let begin = index
            if index < chars.count, chars[index] == "-" || chars[index] == "+" { index += 1 }
            var seenDot = false
            while index < chars.count {
                let c = chars[index]
                if c.isNumber { index += 1 } else if c == ".", !seenDot { seenDot = true; index += 1 } else { break }
            }
            return CGFloat(Double(String(chars[begin..<index])) ?? 0)
        }

        mutating func flag() -> Bool {
            skipSeparators()
            defer { index += 1 }
            return index < chars.count && chars[index] == "1"
        }

        mutating func point(offset: CGPoint) -> CGPoint {
            let x = number(), y = number()
            return CGPoint(x: x + offset.x, y: y + offset.y)
        }
    }
}
