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
    /// A line end of the text: the next token starts a new line.
    var isBreak = false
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
    func lineEnd() {
        closeWord()
        result.append(FlowToken(id: result.count, segments: [], isSpace: false, isBreak: true))
    }
    // The words of a text with one look: `make` gives the run of a word.
    func words(_ text: String, _ make: (String) -> PhoneRun) {
        var word = ""
        func flush() {
            guard !word.isEmpty else { return }
            open.append(make(word))
            word = ""
        }
        for character in text {
            // "\r\n" is one character in Swift: both end a line.
            if character == "\n" || character == "\r\n" || character == "\r" {
                flush()
                lineEnd()
            } else if character == " " {
                flush()
                space()
            } else {
                word.append(character)
            }
        }
        flush()
    }
    for run in runs {
        switch run {
        case .plain(let text): words(text) { .plain($0) }
        case .bold(let text): words(text) { .bold($0) }
        // A link is one token, however many words it has: one control, one
        // underline.
        case .link, .code, .file: open.append(run)
        }
    }
    closeWord()
    // A gap or a line end at the end of the text draws nothing.
    while let last = result.last, last.isSpace || last.isBreak { result.removeLast() }
    return result
}

struct PhoneFlowText: View {
    var runs: [PhoneRun]
    /// The chat of a host: a paragraph of plain and bold words only is one
    /// `Text`, so that a text that streams costs one view and not one for
    /// each word. The sample keeps the layout of the approved picture.
    var compact = false

    @Environment(\.dynamicTypeSize) private var setting
    @Environment(\.openURL) private var openURL
    /// The link whose target shows before it opens.
    @State private var confirming: SafeLink?

    var body: some View {
        if compact && links.isEmpty && !runs.contains(where: Self.isCode) {
            PlainParagraph(runs: runs)
        } else {
            flow
        }
    }

    private static func isCode(_ run: PhoneRun) -> Bool {
        switch run {
        case .code, .file: true
        default: false
        }
    }

    private var flow: some View {
        PhoneFlowLayout(lineHeight: K.textLine * PhoneTheme.factor(setting)) {
            ForEach(tokens(of: runs)) { token in
                if token.isBreak {
                    Color.clear.frame(width: 0, height: 0)
                        .layoutValue(key: FlowBreakKey.self, value: true)
                } else if token.isSpace {
                    Text(" ")
                        .phoneFont(K.textSize)
                        .layoutValue(key: FlowSpaceKey.self, value: true)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        ForEach(Array(token.segments.enumerated()), id: \.offset) { _, segment in
                            FlowSegment(run: segment, tapLink: tap)
                        }
                    }
                }
            }
        }
        .accessibilityRepresentation { accessible }
        .confirmationDialog(
            confirming?.url.absoluteString ?? "", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            titleVisibility: .visible, presenting: confirming
        ) { link in
            Button("Open") { link.open { openURL($0) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// What a person using VoiceOver gets: the paragraph as one piece, and
    /// after it one control for each link.
    @ViewBuilder private var accessible: some View {
        VStack {
            Text(verbatim: spoken)
            ForEach(Array(links.enumerated()), id: \.offset) { _, entry in
                Button(entry.text) { tap(entry.text, entry.link) }
                    .accessibilityHint(entry.link.url.absoluteString)
                    .accessibilityAddTraits(.isLink)
                    .accessibilityIdentifier("chat.link")
            }
        }
    }

    private var links: [(text: String, link: SafeLink)] {
        runs.compactMap { if case .link(let text, let link) = $0 { (text, link) } else { nil } }
    }

    /// A tap on a link, from the view or from VoiceOver.
    private func tap(_ text: String, _ link: SafeLink) {
        link.activate(shown: text, open: { openURL($0) }, confirm: { confirming = $0 })
    }

    private var spoken: String {
        runs.map { run in
            switch run {
            case .plain(let text), .bold(let text), .code(let text), .link(let text, _): text
            case .file(let name, let line): name + " line " + String(line)
            }
        }.joined()
    }
}

/// A paragraph of plain and bold words as one `Text` of the same look.
private struct PlainParagraph: View {
    var runs: [PhoneRun]

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        Text(attributed)
            .phoneFont(K.textSize, lineHeight: K.textLine)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var attributed: AttributedString {
        let size = K.textSize * PhoneTheme.factor(setting)
        var text = AttributedString()
        for run in runs {
            switch run {
            case .plain(let words):
                var part = AttributedString(words)
                part.font = .system(size: size)
                part.foregroundColor = C.body
                text += part
            case .bold(let words):
                var part = AttributedString(words)
                part.font = .system(size: size, weight: .semibold)
                part.foregroundColor = C.text
                text += part
            case .code, .file, .link: break
            }
        }
        return text
    }
}

private struct FlowSegment: View {
    var run: PhoneRun
    var tapLink: (String, SafeLink) -> Void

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
            Text(verbatim: name + ":" + String(line))
                .phoneFont(K.codeSize, mono: true)
                .foregroundStyle(C.text)
                .underline(true, color: C.linkLine)
        case .link(let text, let link):
            FlowLink(text: text, link: link, tap: tapLink)
        }
    }
}

/// A link of the text of a host (card A722), one control: `text` in the look
/// of a file link, whose tap goes through `SafeLink.activate` (9.4) in
/// `PhoneFlowText`; a long press shows the target. Simulator test of card
/// A718: `a718_simLinkOpensOnlyThroughSafeLink`.
private struct FlowLink: View {
    var text: String
    var link: SafeLink
    var tap: (String, SafeLink) -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { tap(text, link) } label: {
            Text(verbatim: text)
                .phoneFont(K.textSize)
                .foregroundStyle(C.text)
                .underline(true, color: C.linkLine)
        }
        .buttonStyle(PhonePlainStyle())
        .contextMenu { Button(link.url.absoluteString) { link.open { openURL($0) } } }
    }
}

private struct FlowBreakKey: LayoutValueKey {
    static let defaultValue = false
}

private struct FlowSpaceKey: LayoutValueKey {
    static let defaultValue = false
}

/// Places its subviews from left to right and wraps them at the width. Every
/// line is `lineHeight` high at least, and the parts of a line sit on one
/// baseline. A subview marked as a space is a gap that may break a line.
struct PhoneFlowLayout: Layout {
    var lineHeight: CGFloat

    /// The arrangement of the last width, so that the three questions of one
    /// pass (the size, the places, the baseline) ask the subviews once.
    struct Cache {
        fileprivate var width: CGFloat?
        fileprivate var arrangement: Arrangement?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    fileprivate struct Arrangement {
        var frames: [CGRect] = []
        var size: CGSize = .zero
        var firstBaseline: CGFloat = 0
        var lastBaseline: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        arranged(width: proposal.width, subviews: subviews, cache: &cache).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let arrangement = arranged(width: bounds.width, subviews: subviews, cache: &cache)
        for (index, subview) in subviews.enumerated() {
            let frame = arrangement.frames[index]
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) -> CGFloat? {
        let arrangement = arranged(width: bounds.width, subviews: subviews, cache: &cache)
        if guide == .firstTextBaseline { return bounds.minY + arrangement.firstBaseline }
        if guide == .lastTextBaseline { return bounds.minY + arrangement.lastBaseline }
        return nil
    }

    private func arranged(width: CGFloat?, subviews: Subviews, cache: inout Cache) -> Arrangement {
        if let known = cache.arrangement, cache.width == width { return known }
        let made = arrange(width: width, subviews: subviews)
        cache.width = width
        cache.arrangement = made
        return made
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
            if subviews[index][FlowBreakKey.self] {
                lines.append(Line())
                x = 0
                pending = 0
                continue
            }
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
