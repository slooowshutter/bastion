import SwiftUI

// Card A1001 (CONTRACTS-10.md 5.1, 5.3). The Ideas tab: the Talk button with
// the last two lines of the talk under it, the field "Type an idea", then
// every idea, newest first.

private typealias C = PhoneTheme.Color
private typealias W = PhoneTheme.Workspaces
private typealias I = PhoneTheme.Ideas

/// One row of the list.
struct IdeaRow: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    /// The first line of the summary, else of the body; may be empty.
    var line: String
    /// "now", "12m", "3h", "2d".
    var age: String
    /// Still in the pending file: "Not sent yet".
    var pending: Bool
    /// "Voice" or "Typed": the second line of an idea with no summary and no body.
    var source: String
}

/// The rows of one day or span, under its head.
struct IdeaSection: Identifiable, Equatable, Sendable {
    var title: String
    var rows: [IdeaRow]
    var id: String { title }
}

/// The talk, as the Ideas tab shows it.
struct IdeasTalkValues: Equatable, Sendable {
    var phase: VoiceTalkPhase
    /// The whole transcript of the talk on screen, or of the last one.
    var lines: [String]
    var end: VoiceTalkEnd?

    static let idle = IdeasTalkValues(phase: .idle, lines: [], end: nil)

    /// The last two lines, as "who" and "what was said" (5.3).
    var lastTwo: [(who: String, said: String, owner: Bool)] {
        lines.suffix(2).map(IdeasScreen.turn)
    }
}

/// Where the list of the host stands, in one line above the rows; nil when
/// the list is there.
enum IdeasNote: Equatable, Sendable {
    case notConnected(host: String)
    case loading
    case failed(String)

    var text: String {
        switch self {
        case .notConnected(let host): "Ideas kept on \(host.isEmpty ? "your Mac" : host) show here when it is connected."
        case .loading: "Loading your ideas…"
        case .failed(let reason): "Your ideas could not be loaded. \(reason)"
        }
    }
}

/// What the Ideas tab shows.
struct IdeasValues: Equatable, Sendable {
    /// The Mac that keeps the ideas, in the pill.
    var host: PhoneMachine
    var hostMuted: Bool
    var sections: [IdeaSection]
    var note: IdeasNote?
    var talk: IdeasTalkValues

    var count: Int { sections.reduce(0) { $0 + $1.rows.count } }
    var pendingCount: Int { sections.reduce(0) { $0 + $1.rows.filter(\.pending).count } }

    /// The line under "Ideas": "14 ideas · 1 not sent yet".
    var summary: String {
        guard count > 0 else { return "No ideas yet" }
        var parts = [count == 1 ? "1 idea" : "\(count) ideas"]
        if pendingCount > 0 { parts.append("\(pendingCount) not sent yet") }
        return parts.joined(separator: " · ")
    }
}

/// What the Ideas tab does.
struct IdeasActions: Sendable {
    var talk: @MainActor @Sendable () -> Void
    var stop: @MainActor @Sendable () -> Void
    /// Return in the field: the idea is saved (`source` `typed`); false when
    /// the text holds nothing, and the field keeps it.
    var save: @MainActor @Sendable (String) -> Bool
    var open: @MainActor @Sendable (_ ideaID: String) -> Void
    /// Pull to refresh, and "Try again" of a list that failed.
    var refresh: @MainActor @Sendable () async -> Void
    /// The owner picked how far the music goes down while someone talks.
    var music: @MainActor @Sendable (MusicDuck) -> Void = { _ in }

    static let none = IdeasActions(talk: {}, stop: {}, save: { _ in false }, open: { _ in }, refresh: {})
}

struct IdeasScreen: View {
    var values: IdeasValues
    var actions: IdeasActions = .none
    /// What the field holds at first: the pictures.
    var draft = ""

    @State private var moved = false

    var body: some View {
        VStack(spacing: 0) {
            IdeasHead(values: values)
                .overlay(alignment: .bottom) { PhoneHairline().opacity(moved ? 1 : 0) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    TalkPanel(talk: values.talk, actions: actions)
                        .padding(.horizontal, PhoneTheme.Metric.side)
                        .padding(.top, I.talkTop)
                    IdeaField(draft: draft, save: actions.save)
                        .padding(.horizontal, PhoneTheme.Metric.side)
                        .padding(.top, I.fieldTop)
                    list
                        .padding(.top, I.listTop)
                }
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: ListOffsetKey.self, value: proxy.frame(in: .named(Self.space)).minY)
                    }
                )
            }
            .contentMargins(.bottom, W.listBottom, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            .coordinateSpace(name: Self.space)
            .onPreferenceChange(ListOffsetKey.self) { moved = $0 < -PhoneTheme.Metric.moved }
            .refreshable { await actions.refresh() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.ideas")
    }

    private static let space = "ideas.list"

    @ViewBuilder private var list: some View {
        if let note = values.note {
            NoteLine(note: note, refresh: actions.refresh)
        }
        if values.sections.isEmpty, values.note == nil {
            EmptyIdeas()
        }
        ForEach(Array(values.sections.enumerated()), id: \.element.id) { index, section in
            WorkspaceGroupHead(title: section.title, count: section.rows.count, first: index == 0)
            ForEach(section.rows) { row in
                Button { actions.open(row.id) } label: { IdeaRowView(row: row) }
                    .buttonStyle(WorkspaceRowStyle())
                    .accessibilityLabel(Self.spoken(row))
                    .accessibilityIdentifier("idea.\(row.id)")
            }
        }
    }


    nonisolated static func spoken(_ row: IdeaRow) -> String {
        [row.title, row.line, row.age, row.pending ? IdeaRowView.pendingText : ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// One line of a transcript as who said it and what: "Owner: …" is the
    /// owner, "Agent: …" the voice agent (Bastion).
    nonisolated static func turn(_ line: String) -> (who: String, said: String, owner: Bool) {
        if line.hasPrefix("Owner: ") { return ("You", String(line.dropFirst(7)), true) }
        if line.hasPrefix("Agent: ") { return ("Bastion", String(line.dropFirst(7)), false) }
        return ("", line, false)
    }
}

// MARK: Head

private struct IdeasHead: View {
    var values: IdeasValues

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let factor = PhoneTheme.factor(setting)
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: W.orgRadius * factor, style: .continuous)
                .fill(C.text)
                .frame(width: W.orgSquare * factor, height: W.orgSquare * factor)
                .overlay {
                    Image(systemName: "lightbulb.fill")
                        .phoneFont(I.headIcon, .semibold)
                        .foregroundStyle(C.bg)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Ideas")
                    .phoneFont(W.orgNameSize, .semibold)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(values.summary)
                    .phoneFont(W.orgMetaSize)
                    .foregroundStyle(C.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ideas.summary")
            }
            .padding(.leading, W.orgGap)
            Spacer(minLength: W.orgGap)
            HostPill(machine: values.host, muted: values.hostMuted)
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .frame(minHeight: W.headHeight)
    }
}

// MARK: Talk

private struct TalkPanel: View {
    var talk: IdeasTalkValues
    var actions: IdeasActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if talk.phase == .idle {
                talkButton
            } else {
                livePanel
            }
            if !talk.lines.isEmpty {
                VStack(alignment: .leading, spacing: I.lineGap) {
                    ForEach(Array(talk.lastTwo.enumerated()), id: \.offset) { _, turn in
                        TalkLine(who: turn.who, said: turn.said, owner: turn.owner, live: talk.phase != .idle)
                    }
                }
                .padding(.top, I.linesTop)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("talk.lines")
            }
            MusicRow(actions: actions)
                .padding(.top, I.noteTop)
            if let end = talk.end {
                Text(end.text)
                    .phoneFont(I.noteSize)
                    .foregroundStyle(end.isError ? C.del : C.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, I.noteTop)
                    .accessibilityIdentifier("talk.end")
            }
        }
    }

    private var talkButton: some View {
        Button { actions.talk() } label: {
            HStack(spacing: I.talkGap) {
                Image(systemName: "waveform")
                    .phoneFont(I.talkIcon, .semibold)
                Text("Talk")
                    .phoneFont(I.talkSize, .semibold)
            }
            .foregroundStyle(C.bg)
            .frame(maxWidth: .infinity)
            .phoneMinHeight(I.talkHeight, text: I.talkSize)
            .background(RoundedRectangle(cornerRadius: I.talkRadius, style: .continuous).fill(C.text))
            .contentShape(RoundedRectangle(cornerRadius: I.talkRadius, style: .continuous))
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel("Talk")
        .accessibilityHint("Starts a talk with your voice agent")
        .accessibilityIdentifier("talk.start")
    }

    private var livePanel: some View {
        let connecting = talk.phase == .connecting
        return HStack(spacing: 0) {
            PhoneDot(color: connecting ? C.amber : C.add, size: I.liveDot, pulses: true)
                .padding(.trailing, I.liveDotGap)
            Text(connecting ? "Connecting…" : "Talking")
                .phoneFont(I.liveSize, .semibold)
                .foregroundStyle(C.text)
                .lineLimit(1)
                .accessibilityIdentifier("talk.state")
            Spacer(minLength: I.talkGap)
            Button { actions.stop() } label: {
                Text("Stop")
                    .phoneFont(I.stopSize, .semibold)
                    .foregroundStyle(C.bg)
                    .padding(.horizontal, I.stopSide)
                    .phoneMinHeight(I.stopHeight, text: I.stopSize)
                    .background(Capsule().fill(C.text))
                    .tapTarget(height: I.stopHeight)
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel("Stop the talk")
            .accessibilityIdentifier("talk.stop")
        }
        .padding(.leading, I.liveSide)
        .padding(.trailing, (I.talkHeight - I.stopHeight) / 2)
        .frame(maxWidth: .infinity)
        .phoneMinHeight(I.talkHeight, text: I.liveSize)
        .background(RoundedRectangle(cornerRadius: I.talkRadius, style: .continuous).fill(C.raised))
        .overlay(
            RoundedRectangle(cornerRadius: I.talkRadius, style: .continuous)
                .strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
        .accessibilityElement(children: .contain)
    }
}

/// How far the music of other apps goes down while the agent or the owner
/// speaks; a change takes effect at once, also during a talk.
private struct MusicRow: View {
    var actions: IdeasActions
    @AppStorage(MusicDuck.key) private var music = MusicDuck.standard

    var body: some View {
        Menu {
            Picker("Your music while talking", selection: $music) {
                ForEach(MusicDuck.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            HStack(spacing: I.talkGap / 2) {
                Image(systemName: "music.note")
                    .accessibilityHidden(true)
                Text("Your music: \(music.title.prefix(1).lowercased() + music.title.dropFirst())")
                Image(systemName: "chevron.up.chevron.down")
                    .accessibilityHidden(true)
            }
            .phoneFont(I.noteSize)
            .foregroundStyle(C.mute)
            .tapTarget(height: I.stopHeight)
        }
        .onChange(of: music) { _, picked in actions.music(picked) }
        .accessibilityLabel("Your music while talking")
        .accessibilityValue(music.title)
        .accessibilityIdentifier("talk.music")
    }
}

private struct TalkLine: View {
    var who: String
    var said: String
    var owner: Bool
    /// The talk runs: the lines are bright; after it they are quieter.
    var live: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: I.whoGap) {
            if !who.isEmpty {
                Text(who)
                    .phoneFont(I.whoSize, .medium)
                    .foregroundStyle(C.mute)
            }
            // What was said is text of a talk: shown as it is, never read as Markdown.
            Text(verbatim: said)
                .phoneFont(I.saidSize, owner ? .medium : .regular, lineHeight: I.saidLine)
                .foregroundStyle(live ? (owner ? C.text : C.body) : C.soft)
                .lineLimit(I.saidMaxLines)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: The field

private struct IdeaField: View {
    var save: @MainActor @Sendable (String) -> Bool

    @State private var text: String
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var setting

    init(draft: String, save: @escaping @MainActor @Sendable (String) -> Bool) {
        self.save = save
        _text = State(initialValue: draft)
    }

    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func submit() {
        guard save(text) else { return }
        text = ""
    }

    var body: some View {
        let side = I.saveButton * PhoneTheme.factor(setting)
        HStack(spacing: 0) {
            ZStack(alignment: .leading) {
                if text.isEmpty {
                    Text(Self.placeholder)
                        .phoneFont(I.fieldSize)
                        .foregroundStyle(C.placeholder)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .phoneFont(I.fieldSize)
                    .foregroundStyle(C.text)
                    .tint(C.text)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(submit)
                    .accessibilityLabel(Self.placeholder)
                    .accessibilityIdentifier("ideas.field")
            }
            .padding(.leading, I.fieldSide)
            if !empty {
                Button(action: submit) {
                    Image(systemName: "arrow.up")
                        .phoneFont(I.saveIcon, .semibold)
                        .foregroundStyle(C.bg)
                        .frame(width: side, height: side)
                        .background(Circle().fill(C.text))
                        .tapTarget(width: side, height: side)
                }
                .buttonStyle(PhonePlainStyle())
                .padding(.horizontal, I.fieldButtonSide)
                .accessibilityLabel("Save the idea")
                .accessibilityIdentifier("ideas.save")
            } else {
                Spacer(minLength: I.fieldSide)
                    .frame(maxWidth: I.fieldSide)
            }
        }
        .phoneMinHeight(I.fieldHeight, text: I.fieldSize)
        .background(RoundedRectangle(cornerRadius: I.fieldRadius, style: .continuous).fill(C.surface))
        .overlay(
            RoundedRectangle(cornerRadius: I.fieldRadius, style: .continuous)
                .strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }

    static let placeholder = "Type an idea"
}

// MARK: The list

/// The tab before the first idea: how a talk goes, in three lines.
private struct EmptyIdeas: View {
    static let steps: [(symbol: String, text: String)] = [
        ("figure.walk", "Talk while you walk. Your music keeps playing, and the phone can lock."),
        ("bubble.left.and.text.bubble.right", "Bastion asks one sharp question at a time, pushes back, and saves each idea by itself."),
        ("macbook.and.iphone", "Every idea is kept on your Mac, with its transcript. Read it here or there."),
    ]

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let box = I.stepBox * PhoneTheme.factor(setting)
        VStack(alignment: .leading, spacing: I.stepsGap) {
            ForEach(Array(Self.steps.enumerated()), id: \.offset) { _, step in
                HStack(alignment: .center, spacing: I.stepGap) {
                    Image(systemName: step.symbol)
                        .phoneFont(I.stepIcon, .medium)
                        .foregroundStyle(C.soft)
                        .frame(width: box, height: box)
                        .background(RoundedRectangle(cornerRadius: I.stepRadius, style: .continuous).fill(C.raised))
                        .accessibilityHidden(true)
                    Text(step.text)
                        .phoneFont(I.stepSize, lineHeight: I.stepLine)
                        .foregroundStyle(C.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, I.stepsTop)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ideas.empty")
    }
}

private struct NoteLine: View {
    var note: IdeasNote
    var refresh: @MainActor @Sendable () async -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: PhoneTheme.Metric.side) {
            Text(note.text)
                .phoneFont(W.detailSize)
                .foregroundStyle(C.mute)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("ideas.note")
            if case .failed = note {
                Button { Task { await refresh() } } label: {
                    Text(PairingTexts.tryAgain)
                        .phoneFont(W.detailSize, .medium)
                        .foregroundStyle(C.text)
                        .tapTarget()
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("ideas.tryAgain")
            }
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, W.groupTopFirst)
    }
}

struct IdeaRowView: View {
    var row: IdeaRow

    nonisolated static let pendingText = "Not sent yet"

    var body: some View {
        VStack(alignment: .leading, spacing: W.rowLineGap) {
            HStack(alignment: .firstTextBaseline, spacing: W.detailGap) {
                Text(verbatim: row.title)
                    .phoneFont(W.nameSize, .medium)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Text(row.age)
                    .phoneFont(W.ageSize)
                    .foregroundStyle(C.mute)
                    .lineLimit(1)
                    .fixedSize()
            }
            HStack(alignment: .firstTextBaseline, spacing: W.detailGap) {
                // An idea of one line says where it came from, so every row has two lines.
                Text(verbatim: row.line.isEmpty ? row.source : row.line)
                    .phoneFont(W.detailSize)
                    .foregroundStyle(row.line.isEmpty ? C.mute : C.soft)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if row.pending {
                    Text(Self.pendingText)
                        .phoneFont(I.pendingSize, .medium)
                        .foregroundStyle(C.amber)
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityIdentifier("idea.\(row.id).pending")
                }
            }
        }
        .padding(.vertical, W.rowVertical)
        .frame(maxWidth: .infinity, minHeight: W.rowMinHeight, alignment: .leading)
    }
}

// MARK: The values from the store

extension IdeasScreen {
    /// The sections of the list: Today, Yesterday, Previous 7 days and
    /// Earlier, each newest first, with the age of each idea at `now`.
    nonisolated static func sections(_ ideas: [PhoneIdea], pending: Set<String>, now: Date, calendar: Calendar = .current) -> [IdeaSection] {
        var sections: [IdeaSection] = []
        for idea in ideas.sorted(by: IdeasStore.newestFirst) {
            let title = sectionTitle(idea.created, now: now, calendar: calendar)
            let row = IdeaRow(
                id: idea.ideaID, title: idea.title, line: idea.firstLine,
                age: PhoneFormat.age(seconds: max(0, Int(now.timeIntervalSince(idea.created)))), pending: pending.contains(idea.ideaID),
                source: idea.source == PhoneIdea.Source.voice ? "Voice" : "Typed")
            if sections.last?.title == title {
                sections[sections.count - 1].rows.append(row)
            } else {
                sections.append(IdeaSection(title: title, rows: [row]))
            }
        }
        return sections
    }

    nonisolated static func sectionTitle(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        switch days {
        case ..<1: return "Today"
        case 1: return "Yesterday"
        case ..<8: return "Previous 7 days"
        default: return "Earlier"
        }
    }

    /// The note above the list: none once the list came; else why it did not.
    nonisolated static func note(list: IdeasListState, hostReady: Bool, hostName: String) -> IdeasNote? {
        switch list {
        case .loaded: return nil
        case .loading: return .loading
        case .failed(let reason): return .failed(reason)
        case .notLoaded: return hostReady ? .loading : .notConnected(host: hostName)
        }
    }
}
