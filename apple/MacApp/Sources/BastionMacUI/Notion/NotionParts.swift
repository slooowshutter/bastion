import AppKit
import BastionKit
import SwiftUI

// Part 22, card A2201 (CONTRACTS-22.md section 4). The parts every page of the Notion layout is built
// from, after `testing-ui/app/notion-layout/notion.tsx`: Notion's style, our own pages. The page, its
// headings, tags and statuses, callout cards, facts and the spinner here; the parts that take a click
// or move (buttons, the fold, the segmented choices) in NotionControls.swift.
//
// Every color comes from the theme in front, read from the environment (`notionTokens`), so a change of
// theme draws them again; only the tones are Notion's own (`NotionTone`). A page sets the tokens once
// (`NotionPage(tokens:)`); a part drawn outside a page takes them with `.notionTokens(_:)`.

extension EnvironmentValues {
    /// The theme the Notion parts draw in. `NotionPage` and `.notionTokens(_:)` set it.
    @Entry var notionTokens: StyleTokens = Theme.defaultStyle
}

extension View {
    /// Draws the Notion parts in this view in `tokens`, the theme in front.
    func notionTokens(_ tokens: StyleTokens) -> some View {
        environment(\.notionTokens, tokens)
    }

    /// Lines `height` points apart, as CSS draws a `line-height` (`leading(_:font:)`), for text of the
    /// interface's face at `size`.
    fileprivate func notionLeading(_ tokens: StyleTokens, _ size: CGFloat, _ weight: NSFont.Weight = .regular, height: CGFloat) -> some View {
        leading(height, font: tokens.font(size, weight))
    }
}

// MARK: - The page

/// The page of a tab in the Notion layout: it scrolls, and holds its parts in a centered column up to
/// 1,120 wide, with 4% of the tab's width at each side (never under 20 nor over 56), `top` above the
/// first line and 96 under the last. It has no fill: the tab's own color shows through. Its parts sit
/// one under the other at the left of the column, with no space between them: the page that builds
/// on it spaces them (`NotionMetrics.partGap`, `headingGap`).
struct NotionPage<Content: View>: View {
    let tokens: StyleTokens
    let top: CGFloat
    private let tabWidth: CGFloat?
    let content: Content

    /// `top`: 28 above the first line, or 16 for a page that starts with a line of state (Home).
    init(tokens: StyleTokens, top: CGFloat = NotionMetrics.pageTop, tabWidth: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.tokens = tokens
        self.top = top
        self.tabWidth = tabWidth
        self.content = content()
    }

    /// The space at each side of the column in a tab `width` wide: 4% of it, between 20 and 56.
    nonisolated static func inset(width: CGFloat) -> CGFloat {
        min(NotionMetrics.pageInsetMax, max(NotionMetrics.pageInsetMin, width * NotionMetrics.pageInsetShare))
    }

    /// The width of the column in a tab `width` wide: what the sides leave, up to 1,120.
    nonisolated static func column(width: CGFloat) -> CGFloat {
        max(0, min(NotionMetrics.pageColumn, width - 2 * inset(width: width)))
    }

    var body: some View {
        ScrollView(.vertical) {
            NotionColumn(top: top, bottom: NotionMetrics.pageBottom, tabWidth: tabWidth) {
                VStack(alignment: .leading, spacing: 0) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .notionTokens(tokens)
    }
}

/// Lays its one view out in the page's column: centered in the width it is offered, `top` above it and
/// `bottom` under it.
private struct NotionColumn: Layout {
    let top: CGFloat
    let bottom: CGFloat
    let tabWidth: CGFloat?

    // A permanent scroll bar takes space from the trailing inset. Keep the
    // page aligned with the tab while leaving the scroll bar usable.
    private func column(in width: CGFloat) -> CGFloat {
        min(width, NotionPage<EmptyView>.column(width: tabWidth ?? width))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let width = proposal.width ?? view.sizeThatFits(.unspecified).width + 2 * NotionMetrics.pageInsetMin
        let size = view.sizeThatFits(ProposedViewSize(width: column(in: width), height: nil))
        return CGSize(width: width, height: top + size.height + bottom)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let view = subviews.first else { return }
        let column = column(in: bounds.width)
        let left = min(bounds.width - column, (((tabWidth ?? bounds.width) - column) / 2).rounded())
        view.place(
            at: CGPoint(x: bounds.minX + left, y: bounds.minY + top), anchor: .topLeading,
            proposal: ProposedViewSize(width: column, height: nil))
    }
}

// MARK: - Words

/// The heading of a part of a page, with its count beside it, faint: "Needs you 12". 18 points,
/// semibold; the count at 15. Its space above and under is the page's (`NotionMetrics.partGap`,
/// `headingGap`).
struct NotionHeading: View {
    let title: String
    let count: Int?
    @Environment(\.notionTokens) private var tokens

    init(_ title: String, count: Int? = nil) {
        self.title = title
        self.count = count
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NotionMetrics.headingCountGap) {
            Text(title)
                .font(tokens.ui(NotionMetrics.headingFont, Quiet.on ? .regular : .semibold))
                .tracking(Quiet.on ? 0 : NotionMetrics.headingTracking * NotionMetrics.headingFont)
                .foregroundStyle(Color(Quiet.on ? tokens.soft : tokens.text))
            if let count {
                Text("\(count)")
                    .font(tokens.ui(NotionMetrics.headingCountFont))
                    .tracking(NotionMetrics.headingTracking * NotionMetrics.headingFont)
                    .monospacedDigit()
                    .foregroundStyle(Color(tokens.faint))
            }
        }
        .lineLimit(1)
        .notionLeading(tokens, NotionMetrics.headingFont, .semibold, height: NotionMetrics.headingLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A select option: its words on the tone's fill, 21 high with small corners. "Local", "Building",
/// "7 decide".
struct NotionTag: View {
    let text: String
    let tone: NotionTone
    @Environment(\.notionTokens) private var tokens

    init(_ text: String, tone: NotionTone = .default) {
        self.text = text
        self.tone = tone
    }

    var body: some View {
        if Quiet.on {
            // The quiet design: the tone is a dot, and the words are quiet.
            HStack(spacing: NotionMetrics.statusGap) {
                if tone != .default {
                    Circle().fill(tone.quietDot).frame(width: Quiet.dot, height: Quiet.dot)
                }
                Text(text)
                    .font(tokens.ui(NotionMetrics.smallFont))
                    .foregroundStyle(Color(tokens.soft))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(height: NotionMetrics.tagHeight)
            .accessibilityElement(children: .combine)
        } else {
            Text(text)
                .font(tokens.ui(NotionMetrics.smallFont))
                .foregroundStyle(NotionTone.text.color)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, NotionMetrics.tagInset)
                .frame(height: NotionMetrics.tagHeight)
                .background(RoundedRectangle(cornerRadius: NotionMetrics.tagRadius).fill(tone.fill.color))
        }
    }
}

/// A status: a round pill with a dot in the tone's color, then its words. `busy` turns the dot into a
/// small spinner: "6 agents at work", "Connecting".
struct NotionStatus: View {
    let text: String
    let tone: NotionTone
    let busy: Bool
    @Environment(\.notionTokens) private var tokens

    init(_ text: String, tone: NotionTone, busy: Bool = false) {
        self.text = text
        self.tone = tone
        self.busy = busy
    }

    var body: some View {
        HStack(spacing: NotionMetrics.statusGap) {
            if busy {
                NotionSpinner(size: NotionMetrics.statusSpinner, label: "")
            } else {
                Circle().fill(Quiet.on ? tone.quietDot : tone.dot.color).frame(width: NotionMetrics.statusDot, height: NotionMetrics.statusDot)
            }
            Text(text)
                .font(tokens.ui(NotionMetrics.smallFont))
                .foregroundStyle(Quiet.on ? Color(tokens.soft) : NotionTone.text.color)
                .lineLimit(1)
        }
        .padding(.leading, Quiet.on ? 0 : NotionMetrics.statusLead)
        .padding(.trailing, Quiet.on ? 0 : NotionMetrics.statusTrail)
        .frame(height: NotionMetrics.statusHeight)
        .background(Capsule().fill(Quiet.on ? .clear : tone.fill.color))
        .fixedSize()
        // Its words, as a text: the dot says nothing more and the spinner beside words is hidden.
        .accessibilityElement(children: .combine)
    }
}

/// The small turning arc: a ring in the quiet text at 30%, its top quarter in the text color. It turns
/// once in 1.1 s while things move (`Motion`); with less motion it stands still, arc on top. An empty
/// `label` hides it from assistive apps, for a spinner whose words are beside it.
struct NotionSpinner: View {
    let size: CGFloat
    let label: String
    @Environment(\.notionTokens) private var tokens

    init(size: CGFloat = NotionMetrics.spinner, label: String = "Working") {
        self.size = size
        self.label = label
    }

    var body: some View {
        let moves = Motion.moves
        let line = NotionMetrics.spinnerLine
        TimelineView(.animation(minimumInterval: nil, paused: !moves)) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: NotionMetrics.spinnerTurn) / NotionMetrics.spinnerTurn
            ZStack {
                Circle().inset(by: line / 2).stroke(Color(tokens.soft, alpha: NotionMetrics.spinnerRingAlpha), lineWidth: line)
                // The arc is the top border of the round box: from the top left to the top right.
                Circle().inset(by: line / 2).trim(from: 0, to: NotionMetrics.spinnerArc)
                    .stroke(Color(tokens.text), lineWidth: line)
                    .rotationEffect(.degrees(-135))
            }
            .rotationEffect(.degrees(moves ? turn * 360 : 0))
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isImage)
        .accessibilityHidden(label.isEmpty)
    }
}

// MARK: - Cards and facts

/// A callout card: an icon at the left in the tone's color, the words, and the actions under them,
/// tinted by its tone (a plain one has a hairline edge instead). What needs you is one: orange waits
/// for you, red failed. The words take 14.5 points, lines 1.55 apart, in the text color; make the first
/// line medium (`.fontWeight(.medium)`) as Notion does.
struct NotionCallout<Icon: View, Content: View, Actions: View>: View {
    let tone: NotionTone
    let icon: Icon
    let content: Content
    let actions: Actions
    private let hasActions: Bool
    @Environment(\.notionTokens) private var tokens

    init(
        tone: NotionTone = .default, @ViewBuilder icon: () -> Icon, @ViewBuilder content: () -> Content,
        @ViewBuilder actions: () -> Actions
    ) {
        self.tone = tone
        self.icon = icon()
        self.content = content()
        self.actions = actions()
        hasActions = true
    }

    var body: some View {
        HStack(alignment: .top, spacing: NotionMetrics.calloutGap) {
            icon
                .foregroundStyle(tone.dot.color)
                .frame(width: NotionMetrics.calloutIcon, height: NotionMetrics.calloutIcon)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                content
                    .font(tokens.ui(NotionMetrics.bodyFont))
                    .foregroundStyle(Color(tokens.text))
                    .fixedSize(horizontal: false, vertical: true)
                    .notionLeading(tokens, NotionMetrics.bodyFont, height: NotionMetrics.bodyFont * NotionMetrics.bodyLeading)
                if hasActions {
                    DashboardFlow(spacing: NotionMetrics.calloutActionsGap, lineSpacing: NotionMetrics.calloutActionsGap) { actions }
                        .padding(.top, NotionMetrics.calloutActionsTop)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, NotionMetrics.calloutInset)
        .padding(.leading, NotionMetrics.calloutInset)
        .padding(.trailing, NotionMetrics.calloutTrail)
        .background(RoundedRectangle(cornerRadius: NotionMetrics.calloutRadius).fill(tone.wash.color))
        .overlay {
            if tone == .default {
                RoundedRectangle(cornerRadius: NotionMetrics.calloutRadius).strokeBorder(tokens.lineShade, lineWidth: 1)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

extension NotionCallout where Actions == EmptyView {
    /// A callout with no action: it only says.
    init(tone: NotionTone = .default, @ViewBuilder icon: () -> Icon, @ViewBuilder content: () -> Content) {
        self.tone = tone
        self.icon = icon()
        self.content = content()
        actions = EmptyView()
        hasActions = false
    }
}

/// One row of `NotionFacts`: a quiet label, then its value.
struct NotionFact {
    let label: String
    let value: AnyView

    /// A value in words, in the text color.
    init(_ label: String, _ value: String) {
        self.label = label
        self.value = AnyView(Text(value))
    }

    /// A value drawn by the caller: words in the faint color, an address in the code face. It takes the
    /// text color and 14 points unless it sets its own.
    init<Value: View>(_ label: String, @ViewBuilder value: () -> Value) {
        self.label = label
        self.value = AnyView(value())
    }
}

/// What something is, as short facts in two columns: the label, quiet, 112 wide; then the value.
/// "Kind  Postgres on Scaleway".
struct NotionFacts: View {
    let rows: [NotionFact]
    @Environment(\.notionTokens) private var tokens

    init(_ rows: [NotionFact]) {
        self.rows = rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NotionMetrics.factsRowGap) {
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                HStack(alignment: .firstTextBaseline, spacing: NotionMetrics.factsGap) {
                    Text(row.label)
                        .foregroundStyle(Color(tokens.soft))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: NotionMetrics.factsLabel, alignment: .leading)
                    row.value
                        .foregroundStyle(Color(tokens.text))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(tokens.ui(NotionMetrics.rowFont))
                .notionLeading(tokens, NotionMetrics.rowFont, height: NotionMetrics.factsLeading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
