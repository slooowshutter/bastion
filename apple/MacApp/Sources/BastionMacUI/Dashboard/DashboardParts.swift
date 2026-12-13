import BastionKit
import SwiftUI

// Card A955. What the Dashboard's pages share: the agent's pixel mark (the
// web's affectUI `Avatar kind="agent"`), the badge of a state, the small icons
// of Mission Control (drawn from the web's SVG paths, on a 16-point grid), and
// the column every page keeps.

/// The web's icons of Mission Control, on a 16-point grid.
enum DashboardIcon {
    case sparkle, check, person, alert, clock, stop, warn, fail, spinner, done

    /// The shapes to stroke, at `size`.
    fileprivate func stroked(_ size: CGFloat) -> Path {
        var path = Path()
        switch self {
        case .check:
            path.addEllipse(in: CGRect(x: 2, y: 2, width: 12, height: 12))
            path.move(to: CGPoint(x: 5.6, y: 8.2))
            path.addLine(to: CGPoint(x: 7.3, y: 9.9))
            path.addLine(to: CGPoint(x: 10.5, y: 6.4))
        case .person:
            path.addEllipse(in: CGRect(x: 5.4, y: 2.9, width: 5.2, height: 5.2))
            path.move(to: CGPoint(x: 3, y: 13.5))
            path.addCurve(to: CGPoint(x: 8, y: 9.7), control1: CGPoint(x: 3.6, y: 11.1), control2: CGPoint(x: 5.6, y: 9.7))
            path.addCurve(to: CGPoint(x: 13, y: 13.5), control1: CGPoint(x: 10.4, y: 9.7), control2: CGPoint(x: 12.4, y: 11.1))
        case .alert:
            path.move(to: CGPoint(x: 7, y: 2.9))
            path.addQuadCurve(to: CGPoint(x: 9, y: 2.9), control: CGPoint(x: 8, y: 1.3))
            path.addLine(to: CGPoint(x: 14, y: 11.6))
            path.addQuadCurve(to: CGPoint(x: 13, y: 13.3), control: CGPoint(x: 14.9, y: 13.3))
            path.addLine(to: CGPoint(x: 3, y: 13.3))
            path.addQuadCurve(to: CGPoint(x: 2, y: 11.6), control: CGPoint(x: 1.1, y: 13.3))
            path.closeSubpath()
            path.move(to: CGPoint(x: 8, y: 6.4))
            path.addLine(to: CGPoint(x: 8, y: 9))
            path.move(to: CGPoint(x: 8, y: 11.1))
            path.addLine(to: CGPoint(x: 8, y: 11.2))
        case .clock:
            path.addEllipse(in: CGRect(x: 2, y: 2, width: 12, height: 12))
            path.move(to: CGPoint(x: 8, y: 5))
            path.addLine(to: CGPoint(x: 8, y: 8.2))
            path.addLine(to: CGPoint(x: 10, y: 9.5))
        case .stop:
            path.addEllipse(in: CGRect(x: 2, y: 2, width: 12, height: 12))
        case .spinner:
            path.addArc(center: CGPoint(x: 8, y: 8), radius: 5.5, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        case .done:
            path.move(to: CGPoint(x: 3.5, y: 8.5))
            path.addLine(to: CGPoint(x: 6.5, y: 11.5))
            path.addLine(to: CGPoint(x: 12.5, y: 4.5))
        case .sparkle, .warn, .fail:
            break
        }
        return path.applying(CGAffineTransform(scaleX: size / 16, y: size / 16))
    }

    /// The shapes to fill, at `size`.
    fileprivate func filled(_ size: CGFloat) -> Path {
        var path = Path()
        switch self {
        case .sparkle:
            path.move(to: CGPoint(x: 7, y: 2.5))
            path.addCurve(to: CGPoint(x: 11, y: 6.5), control1: CGPoint(x: 7.35, y: 5.1), control2: CGPoint(x: 8.4, y: 6.15))
            path.addCurve(to: CGPoint(x: 7, y: 10.5), control1: CGPoint(x: 8.4, y: 6.85), control2: CGPoint(x: 7.35, y: 7.9))
            path.addCurve(to: CGPoint(x: 3, y: 6.5), control1: CGPoint(x: 6.65, y: 7.9), control2: CGPoint(x: 5.6, y: 6.85))
            path.addCurve(to: CGPoint(x: 7, y: 2.5), control1: CGPoint(x: 5.6, y: 6.15), control2: CGPoint(x: 6.65, y: 5.1))
            path.closeSubpath()
        case .stop:
            path.addEllipse(in: CGRect(x: 4.6, y: 4.6, width: 6.8, height: 6.8))
        case .warn:
            path.move(to: CGPoint(x: 7.1, y: 2.6))
            path.addQuadCurve(to: CGPoint(x: 8.9, y: 2.6), control: CGPoint(x: 8, y: 1.2))
            path.addLine(to: CGPoint(x: 14.2, y: 12.2))
            path.addQuadCurve(to: CGPoint(x: 13.3, y: 13.7), control: CGPoint(x: 15, y: 13.7))
            path.addLine(to: CGPoint(x: 2.7, y: 13.7))
            path.addQuadCurve(to: CGPoint(x: 1.8, y: 12.2), control: CGPoint(x: 1, y: 13.7))
            path.closeSubpath()
        case .fail:
            path.addEllipse(in: CGRect(x: 1, y: 1, width: 14, height: 14))
        default:
            break
        }
        return path.applying(CGAffineTransform(scaleX: size / 16, y: size / 16))
    }
}

/// One icon of Mission Control in `color`, `size` points square.
struct DashboardGlyph: View {
    let icon: DashboardIcon
    var size: CGFloat = 14
    var color: Color
    /// The line of an icon that is stroked, on its 16-point grid.
    var line: CGFloat = 1.3
    /// The mark drawn on the fill of `.fail`: the theme's color for a mark on a status color (`onStatus`).
    var mark: Color = .clear

    var body: some View {
        ZStack {
            icon.filled(size).fill(color)
            icon.stroked(size).stroke(color, style: StrokeStyle(lineWidth: line * size / 16, lineCap: .round, lineJoin: .round))
            switch icon {
            case .sparkle:
                Circle().fill(color.opacity(0.6)).frame(width: 2.2 * size / 16, height: 2.2 * size / 16)
                    .position(x: 12.25 * size / 16, y: 12.25 * size / 16)
            case .spinner:
                Circle().stroke(color.opacity(0.3), lineWidth: line * size / 16).frame(width: 11 * size / 16, height: 11 * size / 16)
            case .fail:
                // The web's white mark, in the theme's color for a mark on a status color.
                Path { path in
                    path.move(to: CGPoint(x: 8 * size / 16, y: 4.6 * size / 16))
                    path.addLine(to: CGPoint(x: 8 * size / 16, y: 8.6 * size / 16))
                    path.move(to: CGPoint(x: 8 * size / 16, y: 10.9 * size / 16))
                    path.addLine(to: CGPoint(x: 8 * size / 16, y: 11.2 * size / 16))
                }
                .stroke(mark, style: StrokeStyle(lineWidth: 1.8 * size / 16, lineCap: .round))
            default:
                EmptyView()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The agent's face: its own 3 by 3 pixel mark, made from its id, on a tile (affectUI's `Avatar kind="agent"`).
struct DashboardAgentMark: View {
    static let large: CGFloat = 32
    let id: String
    let look: DashboardLook
    var size: CGFloat = DashboardMetrics.tile

    /// The web's `pattern`: a 3 by 3 mark mirrored left to right, never fewer than five squares. The arithmetic is
    /// JavaScript's (doubles, then `>>> 0`), so a seed gives the web's mark.
    static func pattern(_ id: String) -> [Bool] {
        func uint32(_ value: Double) -> UInt32 { UInt32(truncatingIfNeeded: Int64(value.truncatingRemainder(dividingBy: 4_294_967_296))) }
        var h: UInt32 = 0
        for unit in id.utf16 { h = uint32(Double(h) * 31 + Double(unit)) }
        for k in 0..<64 {
            let bits = (h >> UInt32(k % 26)) & 63
            var cells: [Bool] = []
            for row in 0..<3 {
                let a = (bits >> UInt32(row * 2)) & 1 == 1
                let b = (bits >> UInt32(row * 2 + 1)) & 1 == 1
                cells += [a, b, a]
            }
            if cells.filter({ $0 }).count >= 5 { return cells }
            h = uint32(Double(h) * 1_103_515_245 + 12345)
        }
        return [true, false, true, false, true, false, true, false, true]
    }

    var body: some View {
        let cells = Self.pattern(id)
        let square: CGFloat = size >= 26 ? 3 : 2.5
        let gap: CGFloat = 1.5
        let radius = size * 0.27
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: [Color(look.tokens.raised), DashboardLook.mix(look.tokens.raised, 0.52, look.tokens.sheet)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(look.hairline, lineWidth: 1))
            VStack(spacing: gap) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(0..<3, id: \.self) { column in
                            RoundedRectangle(cornerRadius: square / 4)
                                .fill(cells[row * 3 + column] ? look.mark : Color.clear)
                                .frame(width: square, height: square)
                        }
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The badge of a state: its icon and its word on its wash (the web's `Badge`).
struct DashboardBadge: View {
    let status: DashboardAgent.Status
    let look: DashboardLook

    var body: some View {
        let tone = look.tone(status)
        HStack(spacing: 5) {
            switch status {
            case .running: DashboardGlyph(icon: .spinner, size: 12, color: tone.text, line: 1.5)
            case .done: DashboardGlyph(icon: .done, size: 12, color: tone.text, line: 1.5)
            case .needsYou: DashboardGlyph(icon: .clock, size: 12, color: tone.text, line: 1.5)
            case .failed: DashboardGlyph(icon: .alert, size: 12, color: tone.text, line: 1.5)
            case .idle: EmptyView()
            }
            Text(status.word).font(look.ui(DashboardMetrics.badgeFont)).foregroundStyle(tone.text).lineLimit(1)
        }
        .padding(.leading, status == .idle ? 7 : 6)
        .padding(.trailing, 7)
        .frame(height: DashboardMetrics.badgeHeight)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tone.wash))
        .fixedSize()
    }
}

/// A small button of a card (the web's `ui-mscc__btn`): its word on the card's fill with a hairline.
struct DashboardSmallButton: View {
    let title: String
    let look: DashboardLook
    var primary = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(look.ui(DashboardMetrics.bodyFont, .medium))
                .foregroundStyle(primary ? DashboardLook.mix(look.tokens.raised, 0.16, look.tokens.sheet) : look.strong)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(primary ? look.ink : look.card))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(primary ? Color.clear : look.hairline, lineWidth: 0.5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// The column every page and the page list share (kit.tsx `column`): centered, 1,180 at most, 20 at each side.
    func dashboardColumn() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DashboardMetrics.columnInset)
            .frame(maxWidth: DashboardMetrics.column)
            .frame(maxWidth: .infinity)
    }
}

/// Its views in a row, each at its own width, going on to the next line where the row is full (the web's
/// `flex-wrap`): the counts of a narrow block.
struct DashboardFlow: Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var line: CGFloat = 0
        var widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += line + lineSpacing
                x = 0
                line = 0
            }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += line + lineSpacing
                x = bounds.minX
                line = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

/// Card A974. A page of the app's data drawn before the app is there (a Dashboard restored at launch), outside the
/// fixture: it says so, and shows nothing else, never the fixture's made-up numbers.
struct DashboardNotConnected: View {
    let look: DashboardLook

    static let words = "Not connected yet"

    var body: some View {
        Text(Self.words)
            .font(look.ui(DashboardMetrics.bodyFont))
            .foregroundStyle(look.soft)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier(DashboardNotConnected.id)
    }

    static let id = "dashboard.notConnected"
}
