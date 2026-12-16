import SwiftUI

struct HabitBrief: View {
    let note: String
    @State var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What it does").font(.headline).accessibilityAddTraits(.isHeader)
            Text("Each report counts this project’s workspaces, active chats, turns and tool calls, including failures. It uses the previous week of activity saved on this Mac.")
            Text("It never runs prompts or edits files. A manual run keeps the schedule unchanged.")
                .font(.caption).foregroundStyle(.secondary)
            if !note.isEmpty {
                Text("Your note is for context only. It cannot change what runs.")
                    .font(.callout).foregroundStyle(.secondary)
                MeasuredQuote {
                    quote(lines: Limits.habitBriefLines)
                        .hidden().accessibilityHidden(true).allowsHitTesting(false)
                    ViewThatFits(in: .vertical) {
                        quote(lines: nil)
                        VStack(alignment: .leading, spacing: 8) {
                            quote(lines: expanded ? nil : Limits.habitBriefLines)
                            Button(expanded ? "Show less" : "Show all") { expanded.toggle() }
                                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                                .accessibilityIdentifier("habits.brief.toggle")
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func quote(lines: Int?) -> some View {
        Text(verbatim: note)
            .lineLimit(lines)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 10)
            .overlay(alignment: .leading) {
                Rectangle().fill(.secondary.opacity(0.4)).frame(width: 2)
            }
            .textSelection(.enabled)
            .privacySensitive()
    }
}

// Give ViewThatFits the height of the capped quote, even while expanded.
// Its fallback can grow to fit both the note and its button in the board's scroll view.
private struct MeasuredQuote: Layout {
    private func limit(_ width: CGFloat?, _ sample: LayoutSubview) -> ProposedViewSize {
        ProposedViewSize(sample.sizeThatFits(ProposedViewSize(width: width, height: nil)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews[1].sizeThatFits(limit(proposal.width, subviews[0]))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[1].place(at: bounds.origin, anchor: .topLeading, proposal: limit(bounds.width, subviews[0]))
    }
}
