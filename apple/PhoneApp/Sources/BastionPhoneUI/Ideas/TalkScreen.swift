import SwiftUI

// Card A1101 (CONTRACTS-11.md 7.7). One talk (`read_talk`): its title, date
// and length, then each part: "Resumed <date>" before parts 2 and up, the
// part's summary, its lines as in the live view, and each idea of the talk as
// a small card at its place in time. Resume, at the bottom, goes on with it.

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Head
private typealias I = PhoneTheme.Ideas
private typealias T = PhoneTheme.Talks
private typealias W = PhoneTheme.Workspaces

/// What the body of a talk shows.
enum TalkContent: Equatable, Sendable {
    /// `read_talk` is on its way.
    case loading
    /// The whole talk came: its parts in order.
    case parts([TalkPartBlock])
    /// `read_talk` failed, with the reason.
    case failed(String)
}

/// Whether Resume can run now.
enum TalkResume: Equatable, Sendable {
    case ready
    /// The ideas host is not ready: "Resume needs charlot."
    case needsHost(String)
    /// A talk runs now (this one or another).
    case talking
    /// Card A2803: a dictation holds the mic (one mic).
    case dictating
}

/// What a talk shows.
struct TalkValues: Equatable, Sendable {
    var title: String
    /// "Saturday 21 November at 14:22".
    var date: String
    /// "26 min · 1 idea".
    var detail: String
    var content: TalkContent
    var resume: TalkResume
    /// `now`, for the dates of the dividers.
    var now: Date

    /// The values of `talk` at `now`.
    static func of(_ talk: PhoneTalk, content: TalkContent, resume: TalkResume, now: Date, calendar: Calendar = .current) -> TalkValues {
        TalkValues(
            title: talk.heading, date: IdeaValues.date(talk.started, now: now, calendar: calendar), detail: talk.lengthAndIdeas, content: content,
            resume: resume, now: now)
    }
}

struct TalkScreen: View {
    var values: TalkValues
    var back: @MainActor @Sendable () -> Void = {}
    /// "Try again" of a talk that did not load.
    var retry: @MainActor @Sendable () -> Void = {}
    /// A card opens its idea.
    var openIdea: @MainActor @Sendable (_ ideaID: String) -> Void = { _ in }
    var resume: @MainActor @Sendable () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button { back() } label: {
                    HStack(spacing: 0) {
                        Image(systemName: "chevron.left")
                            .phoneFont(H.backIcon, .semibold)
                            .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                        Text("Talks")
                            .phoneFont(H.titleSize, .medium)
                    }
                    .foregroundStyle(C.soft)
                    .padding(.trailing, PhoneTheme.Metric.side)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel("Back to the talks")
                .accessibilityIdentifier("back")
                Spacer(minLength: 0)
            }
            .frame(minHeight: H.height)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: values.title)
                        .phoneFont(I.titleSize, .semibold, lineHeight: I.titleLine)
                        .foregroundStyle(C.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, I.titleTop)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("talk.title")
                    meta
                        .padding(.top, I.metaTop)
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.bottom, I.bottom)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { ResumeBar(state: values.resume, resume: resume) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
        .phoneKeepsSwipeBack()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.talk")
    }

    /// One paragraph, so that a large text size wraps it as a sentence.
    private var meta: some View {
        HStack(alignment: .firstTextBaseline, spacing: I.metaGap) {
            Image(systemName: "waveform")
                .foregroundStyle(C.mute)
                .accessibilityHidden(true)
            metaText
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .phoneFont(I.metaSize)
        .accessibilityElement(children: .combine)
    }

    /// The date, then each part of the detail, each kept whole: the line
    /// breaks only at a dot.
    private var metaText: Text {
        let whole = { (text: String) in text.replacingOccurrences(of: " ", with: "\u{00A0}") }
        var text = Text(whole(values.date)).foregroundColor(C.soft)
        for piece in values.detail.components(separatedBy: " · ") where !piece.isEmpty {
            text = text + Text(" · ").foregroundColor(C.faint) + Text(whole(piece)).foregroundColor(C.mute)
        }
        return text
    }

    @ViewBuilder private var content: some View {
        switch values.content {
        case .loading:
            Text("Loading the talk…")
                .phoneFont(I.metaSize)
                .foregroundStyle(C.mute)
                .padding(.top, T.linesTop)
        case .failed(let reason):
            HStack(alignment: .firstTextBaseline, spacing: PhoneTheme.Metric.side) {
                Text("The talk could not be loaded. \(reason)")
                    .phoneFont(I.metaSize)
                    .foregroundStyle(C.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { retry() } label: {
                    Text(PairingTexts.tryAgain)
                        .phoneFont(I.metaSize, .medium)
                        .foregroundStyle(C.text)
                        .tapTarget()
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("talk.tryAgain")
            }
            .padding(.top, T.linesTop)
        case .parts(let blocks):
            ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                if index > 0 {
                    PartDivider(text: "Resumed \(PhoneTalk.relative(block.part.started, now: values.now))")
                }
                part(block, first: index == 0)
            }
        }
    }

    private func part(_ block: TalkPartBlock, first: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !block.part.summary.isEmpty {
                PartSummary(text: block.part.summary)
                    .padding(.top, first ? T.summaryTop : 0)
            }
            VStack(alignment: .leading, spacing: I.turnGap) {
                ForEach(block.items) { item in
                    switch item {
                    case .line(let line): TalkTurn(line: line)
                    case .idea(let idea): IdeaCard(idea: idea, open: openIdea)
                    }
                }
            }
            .padding(.top, block.part.summary.isEmpty && !first ? 0 : T.linesTop)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("talk.part.\(block.part.part)")
    }
}

/// "Resumed today at 14:22" between two hairlines, before parts 2 and up.
private struct PartDivider: View {
    var text: String

    var body: some View {
        HStack(spacing: T.dividerGap) {
            PhoneHairline(color: C.lineStrong)
            Text(verbatim: text)
                .phoneFont(I.sectionHeadSize, .medium)
                .foregroundStyle(C.mute)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            PhoneHairline(color: C.lineStrong)
        }
        .padding(.top, T.dividerTop)
        .padding(.bottom, T.dividerBottom)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// ElevenLabs' summary of a part, set apart from what was said.
private struct PartSummary: View {
    var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: T.summaryHeadGap) {
            Text("Summary")
                .phoneFont(I.sectionHeadSize, .medium)
                .foregroundStyle(C.mute)
            Text(verbatim: text)
                .phoneFont(I.saidSize, lineHeight: I.saidLine)
                .foregroundStyle(C.body)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(T.summaryInside)
        .background(RoundedRectangle(cornerRadius: T.summaryRadius, style: .continuous).fill(C.surface))
        .overlay(
            RoundedRectangle(cornerRadius: T.summaryRadius, style: .continuous)
                .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("talk.summary")
    }
}

/// One line of the talk, as the transcript of an idea shows it.
private struct TalkTurn: View {
    var line: PhoneTalkLine

    var body: some View {
        VStack(alignment: .leading, spacing: I.whoGap) {
            Text(line.owner ? "You" : "Bastion")
                .phoneFont(I.whoSize, .medium)
                .foregroundStyle(C.mute)
            // What was said is text of a talk: shown as it is, never read as Markdown.
            Text(verbatim: line.text)
                .phoneFont(I.turnSize, line.owner ? .medium : .regular, lineHeight: I.turnLine)
                .foregroundStyle(line.owner ? C.text : C.body)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// An idea saved in the talk, at its place in time; a tap opens it.
private struct IdeaCard: View {
    var idea: PhoneIdea
    var open: @MainActor @Sendable (String) -> Void

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        Button { open(idea.ideaID) } label: {
            HStack(alignment: .top, spacing: T.cardGap) {
                Image(systemName: "lightbulb.fill")
                    .phoneFont(T.cardIcon, .semibold)
                    .foregroundStyle(C.amber)
                    .frame(height: PhoneTheme.naturalLine(T.cardTitleSize, factor: PhoneTheme.factor(setting)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: W.rowLineGap) {
                    Text(verbatim: idea.title)
                        .phoneFont(T.cardTitleSize, .semibold)
                        .foregroundStyle(C.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !idea.firstLine.isEmpty {
                        Text(verbatim: idea.firstLine)
                            .phoneFont(T.cardLineSize)
                            .foregroundStyle(C.soft)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Idea saved")
                        .phoneFont(I.whoSize, .medium)
                        .foregroundStyle(C.mute)
                        .padding(.top, W.rowLineGap)
                }
                Image(systemName: "chevron.right")
                    .phoneFont(T.chevron, .semibold)
                    .foregroundStyle(C.faint)
                    .frame(height: PhoneTheme.naturalLine(T.cardTitleSize, factor: PhoneTheme.factor(setting)))
                    .accessibilityHidden(true)
            }
            .padding(T.cardInside)
            .background(RoundedRectangle(cornerRadius: T.cardRadius, style: .continuous).fill(C.raised))
            .overlay(
                RoundedRectangle(cornerRadius: T.cardRadius, style: .continuous)
                    .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
            .contentShape(RoundedRectangle(cornerRadius: T.cardRadius, style: .continuous))
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel("Idea saved: \(idea.title)")
        .accessibilityHint("Opens the idea")
        .accessibilityIdentifier("talk.idea.\(idea.ideaID)")
    }
}

/// Resume, pinned at the bottom of a talk, over the end of the list.
private struct ResumeBar: View {
    var state: TalkResume
    var resume: @MainActor @Sendable () -> Void

    private var note: String? {
        switch state {
        case .ready: nil
        case .needsHost(let host): "Resume needs \(host.isEmpty ? "your Mac" : host)."
        case .talking: "A talk runs now. Stop it on the Ideas tab to resume this one."
        case .dictating: "A dictation runs in a chat. Resume when it ends."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let note {
                Text(note)
                    .phoneFont(I.noteSize)
                    .foregroundStyle(C.mute)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, T.barTop)
                    .accessibilityIdentifier("talk.resume.note")
            }
            Button { resume() } label: {
                HStack(spacing: I.talkGap) {
                    Image(systemName: "waveform")
                        .phoneFont(T.barIcon, .semibold)
                    Text("Resume")
                        .phoneFont(T.barSize, .semibold)
                }
                .foregroundStyle(C.bg)
                .frame(maxWidth: .infinity)
                .phoneMinHeight(T.barHeight, text: T.barSize)
                .background(RoundedRectangle(cornerRadius: T.barRadius, style: .continuous).fill(C.accent))
                .contentShape(RoundedRectangle(cornerRadius: T.barRadius, style: .continuous))
            }
            .buttonStyle(PhonePlainStyle())
            .disabled(state != .ready)
            .opacity(state == .ready ? 1 : T.dimmed)
            .accessibilityLabel("Resume the talk")
            .accessibilityHint(note ?? "Goes back to the Ideas tab and takes this talk up again")
            .accessibilityIdentifier("talk.resume")
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, T.barTop)
        .padding(.bottom, T.barBottom)
        .background(C.bg.ignoresSafeArea(edges: .bottom))
        // The talk fades into the bar, as the list fades into the tab bar.
        .overlay(alignment: .top) {
            LinearGradient(colors: [C.bg.opacity(0), C.bg], startPoint: .top, endPoint: .bottom)
                .frame(height: PhoneTheme.Chat.fade)
                .offset(y: -PhoneTheme.Chat.fade)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
