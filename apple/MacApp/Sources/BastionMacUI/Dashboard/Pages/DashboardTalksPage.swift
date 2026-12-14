import BastionKit
import SwiftUI

// Card A1102. The Dashboard's page "Talks" (CONTRACTS-11.md 8): every talk
// the owner had with the voice agent on his iPhone, as each engine keeps it,
// after Ideas and in its look. On the left the talks, newest first by the
// start of their last part (a resumed talk comes to the top), in the sections
// of a day, a week, a month: each with its title (else the owner's first
// line), its date ("Now" while it runs), the first line of its summary, its
// length and its number of ideas. On the right the talk in front, whole
// (`read_talk`): its title, then each part, with a divider "Resumed <when>"
// before parts 2 and up, its summary and its turns, and the ideas the agent
// saved at their place in time, each of which opens on the Ideas page. No
// Resume here: talks are on the phone. Read each time the page comes forward
// and on Refresh (`DashboardTalksData.swift`).

extension DashboardPage {
    static let talks = DashboardPage(id: .talks, title: "Talks") { model in AnyView(DashboardTalksPage(model: model)) }
}

/// The ids that the tests and the pictures find the parts by.
enum DashboardTalksID {
    static let page = "dashboard.page.talks"
    static let list = "talks-list"
    static let front = "talks-item"
    static let empty = "talks-empty"
    static let refresh = "talks.refresh"
    static let transcript = "talks.transcript"
    static func row(_ key: DashboardRowKey) -> String { "talks.row.\(key.hostID).\(key.id)" }
    static func idea(_ key: DashboardRowKey) -> String { "talks.idea.\(key.hostID).\(key.id)" }
    static func resumed(_ part: UInt32) -> String { "talks.resumed.\(part)" }
}

/// The page's words.
@MainActor
enum DashboardTalksWords {
    static func count(_ n: Int) -> String { n == 1 ? "1 talk" : "\(n) talks" }
    static let from = "With your voice agent on your iPhone"
    static let emptyTitle = "No talks yet"
    static let emptyText = "Start a conversation here or on your iPhone. Each talk shows here with the ideas it saved."
    static let reading = "Reading your talks…"
    /// A talk that runs, in place of its date.
    static let now = "Now"

    /// The time talked: "Under 1 min", "12 min", "1 h 05 min".
    nonisolated static func length(_ ms: Int64) -> String {
        let minutes = Int((max(0, ms) + 30_000) / 60_000)
        if minutes < 1 { return "Under 1 min" }
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(String(format: "%02d", minutes % 60)) min"
    }

    /// "No ideas", "1 idea", "3 ideas".
    nonisolated static func ideas(_ n: Int) -> String { n == 0 ? "No ideas" : DashboardIdeasWords.count(n) }

    /// The divider before a part that resumed the talk: "Resumed 39m ago", "Resumed yesterday", "Resumed 3 days ago".
    static func resumed(_ ms: Int64, in model: DashboardModel) -> String {
        let ago = DashboardDates.ago(ms, in: model)
        return "Resumed \(ago.prefix(1).lowercased())\(ago.dropFirst())"
    }

    /// What the talk in front says over its title: when it started, how long it ran, how many ideas it saved.
    static func meta(_ row: DashboardTalkRow, in model: DashboardModel) -> String {
        let length = length(row.talk.lengthMs)
        return [
            row.isRunning ? now : DashboardDates.long(row.talk.startedMs, in: model), row.isRunning ? "\(length) so far" : length,
            ideas(Int(row.talk.ideaCount)),
        ].joined(separator: " · ")
    }

    /// The mark of an idea among the turns: "Idea saved · 6:43 AM".
    static func saved(_ idea: BNIdea, in model: DashboardModel) -> String {
        "Idea saved · \(model.clock(of: DashboardDates.date(idea.createdMs)))"
    }
}

struct DashboardTalksPage: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        Group {
            if DashboardCommands.of(model) != nil {
                DashboardTalksBody(model: model, talks: DashboardTalks.of(model))
            } else {
                // No app yet, and not the fixture: nothing made up (card A974).
                DashboardNotConnected(look: model.look)
            }
        }
        .accessibilityIdentifier(DashboardTalksID.page)
    }
}

private struct DashboardTalksBody: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var talks: DashboardTalks
    // Both widths present the same sheet even when the two-pane layout replaces its bar.
    @State private var showingTalk = false

    var body: some View {
        let look = model.look
        let rows = talks.rows
        let front = talks.front
        DashboardTwoPanes(look: look, isEmpty: rows.isEmpty) {
            TalksTop(model: model, talks: talks, count: rows.count) {
                guard model.page == .talks, !model.isFixture else { return }
                showingTalk = true
            }
        } list: {
            TalksList(model: model, talks: talks, rows: rows, front: front?.id)
        } front: {
            if let front {
                TalkFront(model: model, talks: talks, row: front)
                    .id(front.id)
                    .accessibilityIdentifier(DashboardTalksID.front)
            }
        } empty: {
            TalksEmpty(model: model, talks: talks)
        }
        // Read each time the page comes forward: shown, its tab in front again, the app there at last.
        .onAppear {
            if model.takeOverviewTalk() { showingTalk = true }
            talks.refresh()
        }
        .onChange(of: model.forward) { _, _ in talks.refresh() }
        .onChange(of: model.appGeneration) { _, _ in talks.refresh() }
        .sheet(isPresented: $showingTalk, onDismiss: {
            model.talkRoom.close()
            if model.page == .talks { talks.refresh(again: true) }
        }) {
            MacTalkPanel(model: model, room: model.talkRoom)
        }
    }
}

// MARK: - The bar

private struct TalksTop: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var talks: DashboardTalks
    let count: Int
    let showTalk: () -> Void

    var body: some View {
        let look = model.look
        HStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    headline(look)
                    Text(DashboardTalksWords.from).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft).lineLimit(1)
                }
                headline(look)
            }
            Spacer(minLength: 12)
            if !model.isFixture {
                Button(action: showTalk) {
                    Label("Talk…", systemImage: "mic")
                }
                .accessibilityLabel("Talk…")
                .accessibilityIdentifier("talk.show")
            }
            DashboardRefreshButton(look: look, isLoading: talks.lists.isLoading, id: DashboardTalksID.refresh) { talks.refresh(again: true) }
        }
        .frame(minHeight: 32)
    }

    private func headline(_ look: DashboardLook) -> some View {
        let words = !talks.lists.asked || (count == 0 && talks.lists.isLoading) ? DashboardTalksWords.reading
            : count == 0 ? DashboardTalksWords.emptyTitle : DashboardTalksWords.count(count)
        return Text(words).font(look.ui(DashboardMetrics.titleFont - 1, .medium)).foregroundStyle(look.strong).fixedSize()
    }
}

// MARK: - The list

private struct TalksList: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var talks: DashboardTalks
    let rows: [DashboardTalkRow]
    let front: DashboardRowKey?

    var body: some View {
        let look = model.look
        let notes = talks.lists.notes("talks")
        let sections = DashboardTalks.sections(rows, now: model.now, timeZone: model.timeZone)
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                if !notes.isEmpty {
                    DashboardHostNotes(notes: notes, look: look).padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 2)
                }
                ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                    DashboardListHead(title: section.title, count: nil, look: look).padding(.top, index == 0 ? 2 : 8)
                    ForEach(section.rows) { row in
                        TalkRowView(model: model, talks: talks, row: row, isOn: row.id == front).id(row.id)
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 6)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            // A talk opened from one of its ideas: its row in sight, once the list holds it.
            .onAppear { reveal(proxy) }
            .onChange(of: talks.reveal) { _, _ in reveal(proxy) }
            .onChange(of: rows.map(\.id)) { _, _ in reveal(proxy) }
        }
        .accessibilityIdentifier(DashboardTalksID.list)
    }

    private func reveal(_ proxy: ScrollViewProxy) {
        guard let key = talks.reveal, rows.contains(where: { $0.id == key }) else { return }
        proxy.scrollTo(key, anchor: .center)
        talks.reveal = nil
    }
}

/// One talk: its title and its date ("Now" while it runs); under them the first line of its summary, its length and
/// its number of ideas.
private struct TalkRowView: View {
    @ObservedObject var model: DashboardModel
    let talks: DashboardTalks
    let row: DashboardTalkRow
    let isOn: Bool
    @State private var hovering = false

    var body: some View {
        let look = model.look
        let subtitle = row.subtitle
        Button {
            talks.pick(row.id)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.title)
                        .font(look.ui(13, .medium)).foregroundStyle(look.strong)
                        .lineLimit(2).lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if row.isRunning {
                        DashboardTalkNow(look: look)
                    } else {
                        Text(DashboardDates.short(row.lastMs, in: model))
                            .font(look.ui(12)).monospacedDigit().foregroundStyle(look.soft).fixedSize()
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(subtitle.isEmpty ? " " : subtitle)
                        .font(look.ui(12.5)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 8)
                    Text(row.facts).font(look.ui(11.5)).monospacedDigit().foregroundStyle(look.muted).fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dashboardRow(look, isOn: isOn, hovering: hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier(DashboardTalksID.row(row.id))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// "Now": a talk that runs, in the color of what works now.
private struct DashboardTalkNow: View {
    let look: DashboardLook

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(look.accent).frame(width: 6, height: 6)
            Text(DashboardTalksWords.now).font(look.ui(12, .medium)).foregroundStyle(look.accent)
        }
        .fixedSize()
    }
}

// MARK: - The talk in front

private struct TalkFront: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var talks: DashboardTalks
    let row: DashboardTalkRow

    var body: some View {
        let look = model.look
        let whole = talks.wholes[row.id]
        // The talk as last read; the list's until then (its title, its length, its count).
        let shown = whole.map { DashboardTalkRow(id: row.id, talk: $0.talk) } ?? row
        DashboardFrontColumn {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    if shown.isRunning {
                        Circle().fill(look.accent).frame(width: 6, height: 6)
                    } else {
                        Image(systemName: "waveform").font(.system(size: 11, weight: .semibold))
                    }
                    Text(DashboardTalksWords.meta(shown, in: model)).lineLimit(1).truncationMode(.tail)
                }
                .font(look.ui(12.5))
                .foregroundStyle(look.soft)
                Text(shown.title)
                    .font(look.ui(18, .medium)).foregroundStyle(look.strong)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.top, 8)
                if let whole {
                    TalkWholeView(model: model, talks: talks, key: row.id, whole: whole)
                } else {
                    TalkWaiting(model: model, talks: talks, key: row.id).padding(.top, 20)
                }
            }
        }
        .onAppear { talks.frontShown(row.id) }
        .onChange(of: row.id) { _, key in talks.frontShown(key) }
    }
}

/// The talk once `read_talk` gave it: the summary of its first part, then its turns part by part.
private struct TalkWholeView: View {
    @ObservedObject var model: DashboardModel
    let talks: DashboardTalks
    let key: DashboardRowKey
    let whole: DashboardTalkWhole

    var body: some View {
        let look = model.look
        let turns = whole.talk.lines.count
        VStack(alignment: .leading, spacing: 0) {
            if let first = whole.parts.first, !first.summary.isEmpty {
                DashboardFrontSection(title: "Summary", look: look) {
                    DashboardSummaryText(text: first.summary, look: look)
                }
                .padding(.top, 20)
            }
            DashboardFrontSection(title: "Transcript", count: turns == 0 ? nil : turns == 1 ? "1 turn" : "\(turns) turns", look: look) {
                VStack(alignment: .leading, spacing: 10) {
                    if turns == 0 && whole.talk.ideas.isEmpty {
                        Text("Nothing was said in this talk.").font(look.ui(13)).foregroundStyle(look.soft)
                    }
                    ForEach(Array(whole.parts.enumerated()), id: \.element.id) { index, part in
                        if index > 0 {
                            TalkResumed(model: model, part: part).padding(.top, 14).padding(.bottom, 4)
                        }
                        ForEach(part.items) { item in
                            switch item {
                            case .line(let line):
                                DashboardTurnView(speaker: DashboardTalkTurns.speaker(line.who), text: ChatRows.mark(line.text), look: look)
                            case .idea(let idea):
                                TalkIdeaCard(model: model, talks: talks, key: DashboardRowKey(hostID: key.hostID, id: idea.ideaID), idea: idea)
                                    .padding(.vertical, 4)
                            }
                        }
                        if index > 0 && part.items.isEmpty {
                            Text("Nothing was said in this part.").font(look.ui(13)).foregroundStyle(look.soft)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier(DashboardTalksID.transcript)
            }
            .padding(.top, whole.parts.first?.summary.isEmpty == false ? 24 : 20)
        }
    }
}

/// The speaker of a stored line: "owner" or "agent" (CONTRACTS-11.md 3.1).
enum DashboardTalkTurns {
    static func speaker(_ who: String) -> DashboardTranscriptTurn.Speaker? {
        switch who {
        case "owner": .owner
        case "agent": .agent
        default: nil
        }
    }
}

/// The divider before a part that resumed the talk: "Resumed 39m ago" and a rule, then the part's summary.
private struct TalkResumed: View {
    @ObservedObject var model: DashboardModel
    let part: DashboardTalkWhole.Part

    var body: some View {
        let look = model.look
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.uturn.forward").font(.system(size: 10, weight: .semibold)).foregroundStyle(look.muted)
                Text(DashboardTalksWords.resumed(part.part.startedMs, in: model))
                    .font(look.ui(12, .medium)).foregroundStyle(look.soft).fixedSize()
                Rectangle().fill(look.line).frame(height: 1)
            }
            .help(DashboardDates.long(part.part.startedMs, in: model))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(DashboardTalksID.resumed(part.part.part))
            if !part.summary.isEmpty {
                DashboardSummaryText(text: part.summary, look: look).padding(.bottom, 4)
            }
        }
    }
}

/// An idea the agent saved, at its place among the turns: a card that opens it on the Ideas page.
private struct TalkIdeaCard: View {
    @ObservedObject var model: DashboardModel
    let talks: DashboardTalks
    let key: DashboardRowKey
    let idea: BNIdea
    @State private var hovering = false

    var body: some View {
        let look = model.look
        let title = DashboardIdeaRow(id: key, idea: idea).title
        Button {
            talks.openIdea(key)
        } label: {
            HStack(alignment: .center, spacing: 11) {
                Image(systemName: "lightbulb")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(look.body)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(look.wash))
                VStack(alignment: .leading, spacing: 2) {
                    Text(DashboardTalksWords.saved(idea, in: model)).font(look.ui(11.5)).foregroundStyle(look.soft)
                    Text(title)
                        .font(look.ui(13, .medium)).foregroundStyle(look.strong)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(hovering ? look.body : look.muted)
            }
            .padding(.leading, 10)
            .padding(.trailing, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(look.card))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(hovering ? look.hairlineStrong : look.hairline, lineWidth: 0.5))
            .shadow(color: look.shade(0.4), radius: 1, y: 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Open this idea on the Ideas page")
        .padding(.leading, DashboardTurnMetrics.indent)
        .accessibilityIdentifier(DashboardTalksID.idea(key))
    }
}

/// The talk before `read_talk` answered: on its way, or why it could not be read.
private struct TalkWaiting: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var talks: DashboardTalks
    let key: DashboardRowKey

    var body: some View {
        let look = model.look
        Group {
            if let error = talks.readError, error.key == key {
                VStack(alignment: .leading, spacing: 10) {
                    Text("The talk could not be read: \(PairSheetModel.shown(error.text))")
                        .font(look.ui(12.5)).foregroundStyle(look.red).fixedSize(horizontal: false, vertical: true)
                    DashboardGhostButton(title: "Try again", look: look, id: "talks.readAgain") { talks.read(key, again: true) }
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.mini)
                    Text("Reading the talk…").font(look.ui(12.5)).foregroundStyle(look.soft)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier(DashboardTalksID.transcript)
    }
}

// MARK: - Nothing to list

private struct TalksEmpty: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var talks: DashboardTalks

    var body: some View {
        let look = model.look
        let loading = !talks.lists.asked || talks.lists.isLoading
        let notes = talks.lists.notes("talks")
        DashboardPaneEmpty(
            look: look, glyph: "waveform", title: loading ? DashboardTalksWords.reading : DashboardTalksWords.emptyTitle,
            text: loading ? "Each connected Mac is asked for the talks it keeps." : DashboardTalksWords.emptyText, isLoading: loading
        ) {
            if !notes.isEmpty && !loading {
                DashboardHostNotes(notes: notes, look: look).frame(maxWidth: DashboardMetrics.emptyText).padding(.top, 18)
            }
        }
        .accessibilityIdentifier(DashboardTalksID.empty)
    }
}
