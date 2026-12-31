import BastionKit
import SwiftUI

// Part 22, card A2201 (CONTRACTS-22.md section 4). The Notion parts that take a click or move: the
// button, the fold triangle and the fold, and the segmented choices (`notion.tsx`). The button and each
// choice are SwiftUI buttons: their words are their accessibility label, and the keyboard reaches them
// (Full Keyboard Access). The fold and the triangle move as the Motion setting says (`Motion`). Corners
// are circular, as CSS draws them.

/// How a `NotionButton` looks: the one main action in the accent, a secondary one with a hairline, a
/// quiet one with no edge.
enum NotionButtonKind: String, CaseIterable, Sendable {
    /// The accent, with its words in white, or in the window's color on a light accent.
    case primary
    /// The text color, a hairline edge.
    case secondary
    /// The quiet text color, no edge: an action beside the main one ("Set aside", "Cancel").
    case ghost
}

/// A button of a page: its words (and an icon before them), 32 high, or 28 when `small`; a wash under
/// the pointer. Its corner is the theme's button corner. `.disabled(true)` fades it to 45% and it takes
/// no click.
struct NotionButton<Icon: View>: View {
    let title: String
    let kind: NotionButtonKind
    let small: Bool
    let icon: Icon
    let action: () -> Void
    @Environment(\.notionTokens) private var tokens
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    /// A button with an icon of 15 points before its words: an SF Symbol or a drawn glyph. The icon
    /// takes the words' color.
    init(_ title: String, kind: NotionButtonKind = .secondary, small: Bool = false, @ViewBuilder icon: () -> Icon, action: @escaping () -> Void) {
        self.title = title
        self.kind = kind
        self.small = small
        self.icon = icon()
        self.action = action
    }

    /// The color of words on `accent`: white on a deep accent (Notion's blue), the window's color on a
    /// light one (Graphite's sand). The web's `useOnAccent`: the relative luminance over 0.32.
    static func onAccent(_ tokens: StyleTokens) -> RGB {
        func linear(_ channel: UInt8) -> Double {
            let value = Double(channel) / 255
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let accent = tokens.accent
        let luminance = 0.2126 * linear(accent.red) + 0.7152 * linear(accent.green) + 0.0722 * linear(accent.blue)
        return luminance > NotionMetrics.lightAccent ? tokens.window : NotionMetrics.white
    }

    var body: some View {
        let height = small ? NotionMetrics.smallButtonHeight : NotionMetrics.buttonHeight
        let shape = RoundedRectangle(cornerRadius: tokens.corner(tokens.spec.buttonRadius, height: height))
        let hover = hovered && enabled
        Button(action: action) {
            HStack(spacing: NotionMetrics.buttonGap) {
                if Icon.self != EmptyView.self {
                    icon
                        .frame(width: NotionMetrics.buttonIcon, height: NotionMetrics.buttonIcon)
                        .accessibilityHidden(true)
                }
                Text(title).lineLimit(1)
            }
            .font(tokens.ui(small ? NotionMetrics.smallFont : NotionMetrics.rowFont, kind == .primary ? .medium : .regular))
            .foregroundStyle(foreground)
            .padding(.horizontal, small ? NotionMetrics.smallButtonInset : NotionMetrics.buttonInset)
            .frame(height: height)
            .background(shape.fill(fill(hover: hover)))
            .overlay {
                if kind == .secondary { shape.strokeBorder(tokens.lineShade, lineWidth: 1) }
            }
            .contentShape(shape)
        }
        .buttonStyle(NotionAsDrawn())
        .opacity(enabled ? 1 : NotionMetrics.disabledAlpha)
        .fixedSize()
        .onHover { hovered = $0 }
        .animation(Motion.moves ? notionCurve(NotionMetrics.hoverCurve, NotionMetrics.hoverTime) : nil, value: hover)
        .accessibilityLabel(title)
    }

    private var foreground: Color {
        switch kind {
        // The quiet design's main button is light, with the words in the window's color.
        case .primary: Quiet.on ? Color(tokens.window) : Color(Self.onAccent(tokens))
        case .secondary: Color(tokens.text)
        case .ghost: Color(tokens.soft)
        }
    }

    private func fill(hover: Bool) -> Color {
        switch kind {
        case .primary:
            if Quiet.on { return Color(tokens.text).opacity(hover ? 0.86 : 1) }
            guard hover else { return Color(tokens.accent) }
            // `brightness(1.1)`: each channel a tenth brighter.
            func lit(_ channel: UInt8) -> UInt8 { UInt8(min(255, (Double(channel) * NotionMetrics.hoverBrightness).rounded())) }
            return Color(RGB(red: lit(tokens.accent.red), green: lit(tokens.accent.green), blue: lit(tokens.accent.blue)))
        case .secondary, .ghost:
            return hover ? tokens.tintShade : .clear
        }
    }
}

extension NotionButton where Icon == EmptyView {
    /// A button of words only: "Allow", "Try again", "Set aside".
    init(_ title: String, kind: NotionButtonKind = .secondary, small: Bool = false, action: @escaping () -> Void) {
        self.init(title, kind: kind, small: small, icon: { EmptyView() }, action: action)
    }
}

/// A button drawn as its label says: no fade of the system when pressed or when it cannot be clicked,
/// as the web's buttons. The part fades itself when disabled.
private struct NotionAsDrawn: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

/// An animation on one of the web's cubic curves.
private func notionCurve(_ curve: (Double, Double, Double, Double), _ duration: Double) -> Animation {
    .timingCurve(curve.0, curve.1, curve.2, curve.3, duration: duration)
}

// MARK: - The fold

/// Notion's fold: a small filled triangle in the quiet text color, pointing right, that turns down when
/// `open`. It sits in a square of 20 at the left of what folds; the row or the heading around it takes
/// the click and says whether it is open, so the triangle itself is hidden from assistive apps.
struct NotionCaret: View {
    let open: Bool
    let size: CGFloat
    @Environment(\.notionTokens) private var tokens

    /// `size`: 9, or 8 in a row of a list (`NotionMetrics.caretRowSize`).
    init(open: Bool, size: CGFloat = NotionMetrics.caret) {
        self.open = open
        self.size = size
    }

    var body: some View {
        NotionTriangle()
            .fill(Color(tokens.soft))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(open ? 90 : 0))
            .animation(Motion.moves ? notionCurve(NotionMetrics.caretCurve, NotionMetrics.caretTime) : nil, value: open)
            .frame(width: NotionMetrics.caretBox, height: NotionMetrics.caretBox)
            .accessibilityHidden(true)
    }
}

/// The web's triangle: `22,12 86,50 22,88` on a square of 100.
private struct NotionTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * x / 100, y: rect.minY + rect.height * y / 100) }
        var path = Path()
        path.move(to: at(22, 12))
        path.addLine(to: at(86, 50))
        path.addLine(to: at(22, 88))
        path.closeSubpath()
        return path
    }
}

/// A block that opens in place, under what was clicked: while `open` its content is there, at the
/// width of the fold; closed, it is gone and takes no room. It opens and closes in 0.18 s, its height
/// and its opacity together, so what is under it moves with it; with less motion, at once. A fold
/// drawn open is open at once, as the web's (`initial={false}`).
struct NotionFold<Content: View>: View {
    let open: Bool
    let content: Content
    /// The content is open, or opening.
    @State private var shown: Bool
    /// The content is in the view: open, or folding away. A view taken out leaves the layout at once,
    /// so it stays until it has folded, and what is under it moves up with it.
    @State private var kept: Bool

    init(open: Bool, @ViewBuilder content: () -> Content) {
        self.open = open
        self.content = content()
        _shown = State(initialValue: open)
        _kept = State(initialValue: open)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if kept {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(NotionReveal(shown: shown ? 1 : 0))
                    .transition(.modifier(active: NotionReveal(shown: 0), identity: NotionReveal(shown: 1)))
                    .accessibilityHidden(!open)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: open) { _, now in
            guard Motion.moves else {
                shown = now
                kept = now
                return
            }
            let curve = notionCurve(NotionMetrics.foldCurve, NotionMetrics.foldTime)
            if now {
                withAnimation(curve) {
                    kept = true
                    shown = true
                }
            } else {
                withAnimation(curve) {
                    shown = false
                } completion: {
                    // Opened again while it folded: it stays.
                    if !shown { kept = false }
                }
            }
        }
    }
}

/// The fold's opening: `shown` of the content's height, clipped, at `shown` opacity. Animatable, so its
/// height follows the curve and the views under it move with it.
private struct NotionReveal: ViewModifier, Animatable {
    // A plain number, read by SwiftUI's interpolation off the main actor.
    nonisolated var shown: Double

    nonisolated var animatableData: Double {
        get { shown }
        set { shown = newValue }
    }

    func body(content: Content) -> some View {
        NotionRevealLayout(shown: shown) { content }
            .clipped()
            .opacity(shown)
    }
}

/// Its one view at the top, with `shown` of its height.
private struct NotionRevealLayout: Layout {
    let shown: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let size = view.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: size.height * shown)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

// MARK: - Choices

/// Two or three quiet choices side by side in a faint well, the one in front lifted: "By kind | By
/// file". A click on a choice reports it (`onChange`), even the one in front, as the web does.
/// Assistive apps read the group by `label` and each choice by its words, the one in front selected.
struct NotionSegmented<ID: Hashable>: View {
    /// One choice: what `onChange` reports, and its words.
    struct Option {
        let id: ID
        let label: String

        init(_ id: ID, _ label: String) {
            self.id = id
            self.label = label
        }
    }

    let label: String
    let options: [Option]
    let value: ID
    let keyboard: DashboardChoiceKeys<ID>?
    let onChange: (ID) -> Void
    @Environment(\.notionTokens) private var tokens
    @FocusState private var focused: ID?

    init(_ label: String, options: [Option], value: ID, keyboard: DashboardChoiceKeys<ID>? = nil, onChange: @escaping (ID) -> Void) {
        self.label = label
        self.options = options
        self.value = value
        self.keyboard = keyboard
        self.onChange = onChange
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                NotionSegment(label: option.label, on: option.id == value) { onChange(option.id) }
                    .modifier(DashboardChoiceButton(id: option.id, keys: keyboard, focus: $focused,
                                                    tint: Color(tokens.accent),
                                                    radius: tokens.corner(tokens.spec.buttonRadius, height: NotionMetrics.segmentHeight)))
            }
        }
        .padding(NotionMetrics.segmentedInset)
        .frame(height: NotionMetrics.segmentedHeight)
        .background(RoundedRectangle(cornerRadius: NotionMetrics.segmentedRadius).fill(tokens.tintShade))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// One choice of `NotionSegmented`: the press wash under the one in front; the others quiet, in the
/// text color under the pointer.
private struct NotionSegment: View {
    let label: String
    let on: Bool
    let action: () -> Void
    @Environment(\.notionTokens) private var tokens
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(
            cornerRadius: tokens.corner(tokens.spec.buttonRadius, height: NotionMetrics.segmentHeight))
        Button(action: action) {
            Text(label)
                .font(tokens.ui(NotionMetrics.smallFont))
                .foregroundStyle(Color(on || hovered ? tokens.text : tokens.soft))
                .lineLimit(1)
                .padding(.horizontal, NotionMetrics.segmentInset)
                .frame(height: NotionMetrics.segmentHeight)
                .background(shape.fill(on ? tokens.pressShade : .clear))
                .contentShape(shape)
        }
        .buttonStyle(NotionAsDrawn())
        .onHover { hovered = $0 }
        .animation(Motion.moves ? notionCurve(NotionMetrics.hoverCurve, NotionMetrics.hoverTime) : nil, value: hovered)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
