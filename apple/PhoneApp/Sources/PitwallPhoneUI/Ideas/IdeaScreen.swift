import SwiftUI

// Card A1001 (CONTRACTS-10.md 5.1). One idea: its title, body and summary,
// then the transcript of its talk (`read_idea`). Card A1101 (CONTRACTS-11.md
// 7.7): an idea said in a talk links to it, "From the talk of <date>".

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Head
private typealias I = PhoneTheme.Ideas

/// The transcript of an idea, as far as the phone has it.
enum IdeaTranscript: Equatable, Sendable {
    /// `read_idea` is on its way.
    case loading
    /// The whole idea came: its transcript, which may be empty.
    case lines([String])
    /// `read_idea` failed, with the reason.
    case failed(String)
}

/// What an idea shows.
struct IdeaValues: Equatable, Sendable {
    var title: String
    var body: String
    var summary: String
    /// "Saturday 21 November at 14:05".
    var date: String
    /// "Voice" or "Typed".
    var source: String
    var pending: Bool
    /// Why the host refused it, for one that waits.
    var refused: String?
    var transcript: IdeaTranscript
    /// The talk it was said in, or nil.
    var talk: IdeaTalkLink? = nil

    /// The values of `idea` at `now`. `talkStarted` is the start of its
    /// talk when the phone knows it; else the line dates the idea.
    static func of(
        _ idea: PhoneIdea, pending: Bool, refused: String?, transcript: IdeaTranscript, now: Date, talkStarted: Date? = nil,
        calendar: Calendar = .current
    ) -> IdeaValues {
        IdeaValues(
            title: idea.title, body: idea.body, summary: idea.summary, date: date(idea.created, now: now, calendar: calendar),
            source: idea.source == PhoneIdea.Source.voice ? "Voice" : "Typed", pending: pending, refused: refused, transcript: transcript,
            talk: idea.talkID.isEmpty
                ? nil
                : IdeaTalkLink(
                    talkID: idea.talkID, text: "From the talk of \(date(talkStarted ?? idea.created, now: now, calendar: calendar))"))
    }

    static func date(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = calendar.isDate(date, equalTo: now, toGranularity: .year) ? "EEEE d MMMM 'at' HH:mm" : "d MMMM yyyy 'at' HH:mm"
        return formatter.string(from: date)
    }
}

/// The line of an idea that opens its talk.
struct IdeaTalkLink: Equatable, Sendable {
    var talkID: String
    /// "From the talk of Saturday 21 November at 14:22".
    var text: String
}

struct IdeaScreen: View {
    var values: IdeaValues
    var back: @MainActor @Sendable () -> Void = {}
    /// "Try again" of a transcript that did not load.
    var retry: @MainActor @Sendable () -> Void = {}
    /// The line "From the talk of <date>" opens the talk.
    var openTalk: @MainActor @Sendable (_ talkID: String) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button { back() } label: {
                    HStack(spacing: 0) {
                        Image(systemName: "chevron.left")
                            .phoneFont(H.backIcon, .semibold)
                            .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                        Text("Ideas")
                            .phoneFont(H.titleSize, .medium)
                    }
                    .foregroundStyle(C.soft)
                    .padding(.trailing, PhoneTheme.Metric.side)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel("Back to the ideas")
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
                        .accessibilityIdentifier("idea.title")
                    meta
                        .padding(.top, I.metaTop)
                    if !values.body.isEmpty {
                        points(values.body)
                            .padding(.top, I.bodyTop)
                            .accessibilityIdentifier("idea.body")
                    }
                    if !values.summary.isEmpty {
                        section("Summary")
                        paragraph(values.summary, color: C.body)
                            .accessibilityIdentifier("idea.summary")
                    }
                    transcript
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.bottom, I.bottom)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
        .phoneKeepsSwipeBack()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.idea")
    }

    private var meta: some View {
        VStack(alignment: .leading, spacing: I.metaGap) {
            HStack(spacing: I.metaGap) {
                Image(systemName: values.source == "Voice" ? "waveform" : "keyboard")
                    .foregroundStyle(C.mute)
                    .accessibilityHidden(true)
                Text(values.source).foregroundStyle(C.soft)
                Text("·").foregroundStyle(C.faint).accessibilityHidden(true)
                Text(values.date).foregroundStyle(C.mute)
            }
            .phoneFont(I.metaSize)
            .accessibilityElement(children: .combine)
            if let talk = values.talk {
                Button { openTalk(talk.talkID) } label: {
                    HStack(spacing: I.metaGap) {
                        Text(verbatim: talk.text)
                            .phoneFont(I.metaSize, .medium)
                            .foregroundStyle(C.soft)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.right")
                            .phoneFont(PhoneTheme.Talks.chevron, .semibold)
                            .foregroundStyle(C.faint)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                    .tapTarget(height: PhoneTheme.naturalLine(I.metaSize, factor: 1))
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityHint("Opens the talk")
                .accessibilityIdentifier("idea.talk")
            }
            if values.pending {
                Text(values.refused.map { "Not sent yet. Your Mac refused it: \($0)" } ?? "Not sent yet. It goes to your Mac when it is connected.")
                    .phoneFont(I.metaSize, .medium)
                    .foregroundStyle(values.refused == nil ? C.amber : C.del)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("idea.pending")
            }
        }
    }

    private func section(_ title: String) -> some View {
        Text(title)
            .phoneFont(I.sectionHeadSize, .medium)
            .foregroundStyle(C.mute)
            .padding(.top, I.sectionTop)
            .padding(.bottom, I.sectionHeadGap)
            .accessibilityAddTraits(.isHeader)
    }

    private func paragraph(_ text: String, color: Color) -> some View {
        // The text of an idea: shown as it is, never read as Markdown.
        Text(verbatim: text)
            .phoneFont(I.bodySize, lineHeight: I.bodyLine)
            .foregroundStyle(color)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The body: one line is a paragraph; several lines are its points,
    /// each with a bullet, as the agent's lists in a chat.
    @ViewBuilder private func points(_ text: String) -> some View {
        let lines = IdeaValues.lines(of: text)
        if lines.count < 2 {
            paragraph(text, color: C.body)
        } else {
            VStack(alignment: .leading, spacing: PhoneTheme.Chat.itemGap) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("•")
                            .phoneFont(I.bodySize)
                            .foregroundStyle(C.mute)
                            .frame(width: PhoneTheme.Chat.bulletIndent, alignment: .leading)
                            .accessibilityHidden(true)
                        paragraph(Self.point(line), color: C.body)
                    }
                }
            }
        }
    }

    /// A point without the bullet or dash that the agent may have written.
    static func point(_ line: String) -> String {
        var text = line.trimmingCharacters(in: .whitespaces)
        for mark in ["- ", "• ", "* "] where text.hasPrefix(mark) {
            text = String(text.dropFirst(mark.count))
        }
        return text
    }

    @ViewBuilder private var transcript: some View {
        switch values.transcript {
        case .loading:
            section("Transcript")
            Text("Loading the transcript…")
                .phoneFont(I.metaSize)
                .foregroundStyle(C.mute)
        case .failed(let reason):
            section("Transcript")
            HStack(alignment: .firstTextBaseline, spacing: PhoneTheme.Metric.side) {
                Text("The transcript could not be loaded. \(reason)")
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
                .accessibilityIdentifier("idea.tryAgain")
            }
        case .lines(let lines) where !lines.isEmpty:
            section("Transcript")
            VStack(alignment: .leading, spacing: I.turnGap) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    let turn = IdeasScreen.turn(line)
                    VStack(alignment: .leading, spacing: I.whoGap) {
                        if !turn.who.isEmpty {
                            Text(turn.who)
                                .phoneFont(I.whoSize, .medium)
                                .foregroundStyle(C.mute)
                        }
                        Text(verbatim: turn.said)
                            .phoneFont(I.turnSize, turn.owner ? .medium : .regular, lineHeight: I.turnLine)
                            .foregroundStyle(turn.owner ? C.text : C.body)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .accessibilityIdentifier("idea.transcript")
        case .lines:
            EmptyView()
        }
    }
}

extension IdeaValues {
    /// The transcript of a text: one line for each turn, empty lines dropped.
    static func lines(of transcript: String) -> [String] {
        transcript.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}
