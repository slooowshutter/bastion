import SwiftUI

// Card A1001 (CONTRACTS-10.md 5.1). One idea: its title, body and summary,
// then the transcript of its talk (`read_idea`). Card A1101 (CONTRACTS-11.md
// 7.7): an idea said in a talk links to it, "From the talk of <date>". Card
// A1501 (CONTRACTS-15.md 4.4): its photos and its link under the meta line,
// "edited <when>", and Edit in the top bar. Card A1803 (CONTRACTS-18.md 7):
// Build it in the top bar.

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
    /// "Voice", "Typed" or "Shared".
    var source: String
    var pending: Bool
    /// Why the host refused it, for one that waits.
    var refused: String?
    var transcript: IdeaTranscript
    /// The talk it was said in, or nil.
    var talk: IdeaTalkLink? = nil
    /// Card A1501: the photos, the first one first.
    var photos: [IdeaPhotoTile] = []
    /// The link, or nil.
    var link: IdeaLinkValues? = nil
    /// "edited 3h ago", for an idea changed on a device.
    var edited: String? = nil

    /// The values of `idea` at `now`. `talkStarted` is the start of its
    /// talk when the phone knows it; else the line dates the idea. `photos`
    /// are the tiles of its photos, as far as the phone has them.
    static func of(
        _ idea: PhoneIdea, pending: Bool, refused: String?, transcript: IdeaTranscript, now: Date, talkStarted: Date? = nil,
        calendar: Calendar = .current, photos: [IdeaPhotoTile]? = nil
    ) -> IdeaValues {
        IdeaValues(
            title: idea.title, body: idea.body, summary: idea.summary, date: date(idea.created, now: now, calendar: calendar),
            source: sourceName(idea.source), pending: pending, refused: refused, transcript: transcript,
            talk: idea.talkID.isEmpty
                ? nil
                : IdeaTalkLink(
                    talkID: idea.talkID, text: "From the talk of \(date(talkStarted ?? idea.created, now: now, calendar: calendar))"),
            photos: photos ?? idea.photos.map { IdeaPhotoTile(id: $0.photoID, width: $0.width, height: $0.height) },
            link: IdeaLinkValues.of(idea.url),
            edited: edited(idea.editedMs, now: now))
    }

    /// "Voice", "Typed" or "Shared", as the screens name a source.
    nonisolated static func sourceName(_ source: String) -> String {
        switch source {
        case PhoneIdea.Source.voice: "Voice"
        case PhoneIdea.Source.shared: "Shared"
        default: "Typed"
        }
    }

    /// "edited 3h ago", "edited just now"; nil for an idea never changed.
    nonisolated static func edited(_ editedMs: Int64, now: Date) -> String? {
        guard editedMs > 0 else { return nil }
        let age = PhoneFormat.age(seconds: max(0, Int(now.timeIntervalSince1970 - Double(editedMs) / 1000)))
        // No break inside: the meta line wraps before it, not in it.
        return age == "now" ? "edited\u{00A0}just\u{00A0}now" : "edited\u{00A0}\(age)\u{00A0}ago"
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
    /// Card A1501: Edit opens the editor (4.1).
    var edit: (@MainActor @Sendable () -> Void)? = nil
    /// A photo opens full screen.
    var openPhoto: @MainActor @Sendable (_ index: Int) -> Void = { _ in }
    /// A photo on screen that the phone does not have yet is read.
    var loadPhoto: @MainActor @Sendable (_ photoID: String) async -> Void = { _ in }
    /// Card A1803: Build it opens its sheet; nil for an idea not on the host yet.
    var build: (@MainActor @Sendable () -> Void)? = nil
    var copyLink: (@MainActor @Sendable () -> Void)? = nil
    var delete: (@MainActor @Sendable () -> Void)? = nil

    @Environment(\.openURL) private var openURL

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
                if let delete {
                    Button(role: .destructive, action: delete) {
                        Image(systemName: "trash")
                            .phoneFont(H.terminalIcon, .medium)
                            .foregroundStyle(C.del)
                            .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityLabel("Delete idea…")
                    .accessibilityHint("Review before permanently removing this saved idea and its photos")
                    .accessibilityIdentifier("idea.delete")
                }
                if let build {
                    Button { build() } label: {
                        Image(systemName: "hammer")
                            .phoneFont(H.terminalIcon, .medium)
                            .foregroundStyle(C.soft)
                            .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityLabel("Build it")
                    .accessibilityHint("Starts an agent on this idea in one of your projects")
                    .accessibilityIdentifier("idea.build")
                }
                ShareLink(item: values.share) {
                    Image(systemName: "square.and.arrow.up")
                        .phoneFont(H.terminalIcon, .medium)
                        .foregroundStyle(C.soft)
                        .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel("Share the idea")
                .accessibilityIdentifier("idea.share")
                if let edit {
                    Button { edit() } label: {
                        Text("Edit")
                            .phoneFont(H.titleSize, .medium)
                            .foregroundStyle(C.text)
                            .padding(.horizontal, PhoneTheme.Metric.side)
                            .frame(minHeight: PhoneTheme.Metric.tap)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityLabel("Edit the idea")
                    .accessibilityIdentifier("idea.edit")
                }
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
                    if let copyLink {
                        Button(action: copyLink) {
                            Label("Copy idea link", systemImage: "link")
                                .phoneFont(H.titleSize, .medium)
                                .foregroundStyle(C.accent)
                                .frame(minHeight: PhoneTheme.Metric.tap)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PhonePlainStyle())
                        .accessibilityHint("Opens in Bastion on a phone paired with this Mac.")
                        .accessibilityIdentifier("idea.copyLink")
                    }
                    if !values.photos.isEmpty {
                        IdeaPhotos(photos: values.photos, open: openPhoto, load: loadPhoto)
                            .padding(.top, PhoneTheme.IdeaPhotos.top)
                    }
                    if let link = values.link {
                        Group {
                            if let opens = link.opens {
                                Button { openURL(opens) } label: { IdeaLinkCard(link: link) }
                                    .buttonStyle(PhonePlainStyle())
                                    .accessibilityHint("Opens the link")
                            } else {
                                // Not a web link: its text only, with no tap.
                                IdeaLinkCard(link: link)
                            }
                        }
                        .accessibilityIdentifier("idea.link")
                        .padding(.top, values.photos.isEmpty ? PhoneTheme.IdeaPhotos.top : PhoneTheme.IdeaPhotos.linkTop)
                    }
                    if !values.body.isEmpty {
                        points(values.body)
                            .padding(.top, I.bodyTop)
                            .accessibilityIdentifier("idea.body")
                    }
                    if !values.summary.isEmpty {
                        // A card, as the summary of a talk.
                        VStack(alignment: .leading, spacing: PhoneTheme.Talks.summaryHeadGap) {
                            Text("Summary")
                                .phoneFont(I.sectionHeadSize, .medium)
                                .foregroundStyle(C.mute)
                                .accessibilityAddTraits(.isHeader)
                            paragraph(values.summary, color: C.body)
                                .accessibilityIdentifier("idea.summary")
                        }
                        .padding(PhoneTheme.Talks.summaryInside)
                        .background(RoundedRectangle(cornerRadius: PhoneTheme.Talks.summaryRadius, style: .continuous).fill(C.surface))
                        .overlay(
                            RoundedRectangle(cornerRadius: PhoneTheme.Talks.summaryRadius, style: .continuous)
                                .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
                        .padding(.top, I.sectionTop)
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
            // The parts wrap as words, so a long date and "edited" stay readable.
            (Text(Image(systemName: Self.symbol(values.source))).foregroundColor(C.mute)
                + Text("  \(values.source)").foregroundColor(C.soft)
                + Text("  ·  ").foregroundColor(C.faint)
                + Text(values.date).foregroundColor(C.mute)
                + Text(values.edited.map { "  ·\u{00A0}\u{00A0}\($0)" } ?? "").foregroundColor(C.mute))
                .phoneFont(I.metaSize)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("idea.meta")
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
                Text(values.refused.map(Self.notSent) ?? "Not sent yet. It goes to your Mac when it is connected.")
                    .phoneFont(I.metaSize, .medium)
                    .foregroundStyle(values.refused == nil ? C.amber : C.del)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("idea.pending")
            }
        }
    }

    /// The line of an idea that a host refused. The line of an older host
    /// says itself what to do (card A1501).
    nonisolated static func notSent(_ reason: String) -> String {
        reason == IdeasStore.olderHost ? "Not sent yet. \(reason)" : "Not sent yet. Your Mac refused it: \(reason)"
    }

    /// The mark of a source in the meta line.
    nonisolated static func symbol(_ source: String) -> String {
        switch source {
        case "Voice": "waveform"
        case "Shared": "square.and.arrow.down"
        default: "keyboard"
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
