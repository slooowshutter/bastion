import PitwallKit
import SwiftUI

// The text of the agent: words that wrap, with inline code on a rounded wash
// and file links with a line under them. A `Text` can not draw a rounded
// wash with space at its sides, so the words are views in a layout.

private typealias C = PhoneTheme.Color
private typealias K = PhoneTheme.Chat

/// One word or one piece of code. A token has no space inside, so a line
/// breaks only between two tokens.
private struct FlowToken: Identifiable {
    var id: Int
    var segments: [PhoneRun]
    var isSpace: Bool
}

private func tokens(of runs: [PhoneRun]) -> [FlowToken] {
    var result: [FlowToken] = []
    var open: [PhoneRun] = []
    func closeWord() {
        guard !open.isEmpty else { return }
        result.append(FlowToken(id: result.count, segments: open, isSpace: false))
        open = []
    }
    func space() {
        closeWord()
        // One space is enough: a run of spaces is one gap.
        if result.last?.isSpace == false {
            result.append(FlowToken(id: result.count, segments: [.plain(" ")], isSpace: true))
        }
    }
    for run in runs {
        switch run {
        case .plain(let text), .bold(let text):
            var word = ""
            func flush() {
                guard !word.isEmpty else { return }
                if case .bold = run { open.append(.bold(word)) } else { open.append(.plain(word)) }
                word = ""
            }
            for character in text {
                if character == " " {
                    flush()
                    space()
                } else {
                    word.append(character)
                }
            }
            flush()
        case .code, .file, .link:
            open.append(run)
        }
    }
    closeWord()
    return result
}

struct PhoneFlowText: View {
    var runs: [PhoneRun]

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        PhoneFlowLayout(lineHeight: K.textLine * PhoneTheme.factor(setting)) {
            ForEach(tokens(of: runs)) { token in
                if token.isSpace {
                    Text(" ")
                        .phoneFont(K.textSize)
                        .layoutValue(key: FlowSpaceKey.self, value: true)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        ForEach(Array(token.segments.enumerated()), id: \.offset) { _, segment in
                            FlowSegment(run: segment)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        runs.map { run in
            switch run {
            case .plain(let text), .bold(let text), .code(let text), .link(let text, _): text
            case .file(let name, let line): "\(name) line \(line)"
            }
        }.joined()
    }
}

private struct FlowSegment: View {
    var run: PhoneRun

    var body: some View {
        switch run {
        case .plain(let text):
            Text(text)
                .phoneFont(K.textSize)
                .foregroundStyle(C.body)
        case .bold(let text):
            Text(text)
                .phoneFont(K.textSize, .semibold)
                .foregroundStyle(C.text)
        case .code(let text):
            Text(text)
                .phoneFont(K.codeSize, mono: true)
                .foregroundStyle(C.text)
                .padding(.horizontal, K.codeSide)
                .padding(.vertical, K.codeVertical)
                .background(RoundedRectangle(cornerRadius: K.codeRadius, style: .continuous).fill(C.codeWash))
        case .file(let name, let line):
            Text("\(name):\(line)")
                .phoneFont(K.codeSize, mono: true)
                .foregroundStyle(C.text)
                .underline(true, color: C.linkLine)
        case .link(let text, let link):
            FlowLink(text: text, link: link)
        }
    }
}

/// A link of the text of a host (card A722): `text` in the look of a file
/// link, opened only through `link` (`SafeLink.open`, 9.4) with the
/// `openURL` of the environment; a long press shows the target. Simulator
/// test of card A718: `a718_simLinkOpensOnlyThroughSafeLink`.
private struct FlowLink: View {
    var text: String
    var link: SafeLink

    // `Text` until the card draws it (`some View` then): SwiftUI refuses a
    // view whose body has the type `Never`, before the body runs.
    var body: Text {
        Self.notDrawn()
    }

    private static func notDrawn() -> Text {
        notBuilt("A722")
    }
}

private struct FlowSpaceKey: LayoutValueKey {
    static let defaultValue = false
}

/// Places its subviews from left to right and wraps them at the width. Every
/// line is `lineHeight` high at least, and the parts of a line sit on one
/// baseline. A subview marked as a space is a gap that may break a line.
struct PhoneFlowLayout: Layout {
    var lineHeight: CGFloat

    private struct Arrangement {
        var frames: [CGRect] = []
        var size: CGSize = .zero
        var firstBaseline: CGFloat = 0
        var lastBaseline: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(width: bounds.width, subviews: subviews)
        for (index, subview) in subviews.enumerated() {
            let frame = arrangement.frames[index]
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGFloat? {
        let arrangement = arrange(width: bounds.width, subviews: subviews)
        if guide == .firstTextBaseline { return bounds.minY + arrangement.firstBaseline }
        if guide == .lastTextBaseline { return bounds.minY + arrangement.lastBaseline }
        return nil
    }

    private func arrange(width: CGFloat?, subviews: Subviews) -> Arrangement {
        let limit = (width?.isFinite ?? false) ? (width ?? .infinity) : .infinity
        // A token wider than the line takes the line and wraps inside it.
        let proposals = subviews.map { subview -> ProposedViewSize in
            subview.sizeThatFits(.unspecified).width > limit ? ProposedViewSize(width: limit, height: nil) : .unspecified
        }
        let sizes = zip(subviews, proposals).map { $0.sizeThatFits($1) }
        let baselines = zip(subviews, proposals).map { $0.dimensions(in: $1)[.firstTextBaseline] }

        // First the lines: which subview sits in which line, and where.
        struct Line {
            var items: [(index: Int, x: CGFloat)] = []
            var width: CGFloat = 0
        }
        var lines = [Line()]
        var x: CGFloat = 0
        var pending: CGFloat = 0
        for index in subviews.indices {
            if subviews[index][FlowSpaceKey.self] {
                pending += sizes[index].width
                continue
            }
            let needed = x + pending + sizes[index].width
            if needed > limit, x > 0 {
                lines.append(Line())
                x = 0
            } else if x > 0 {
                x += pending
            }
            pending = 0
            lines[lines.count - 1].items.append((index, x))
            x += sizes[index].width
            lines[lines.count - 1].width = x
        }

        // Then the baselines: every line is as high as its tallest part.
        var arrangement = Arrangement()
        arrangement.frames = Array(repeating: .zero, count: subviews.count)
        var top: CGFloat = 0
        for (number, line) in lines.enumerated() {
            let ascent = line.items.map { baselines[$0.index] }.max() ?? 0
            let descent = line.items.map { sizes[$0.index].height - baselines[$0.index] }.max() ?? 0
            let height = max(lineHeight, ascent + descent)
            let baseline = top + (height - (ascent + descent)) / 2 + ascent
            for item in line.items {
                arrangement.frames[item.index] = CGRect(
                    x: item.x, y: baseline - baselines[item.index],
                    width: sizes[item.index].width, height: sizes[item.index].height)
            }
            if number == 0 { arrangement.firstBaseline = baseline }
            arrangement.lastBaseline = baseline
            arrangement.size.width = max(arrangement.size.width, line.width)
            top += height
        }
        arrangement.size.height = top
        // A gap that breaks a line, and a gap at the start, are not drawn.
        for index in subviews.indices where subviews[index][FlowSpaceKey.self] {
            arrangement.frames[index] = CGRect(origin: .zero, size: sizes[index])
        }
        return arrangement
    }
}
