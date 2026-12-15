import Foundation
import BastionKit

// Card A1102. What the Dashboard's Talks page knows (CONTRACTS-11.md 8): the
// talks of every connected host (`list_talks`: each with its last part only,
// no lines, no ideas), newest first by the start of their last part, and the
// whole talk in front (`read_talk`): its parts, its lines and the ideas it
// saved, merged by time. It reads them when the page comes forward and on
// Refresh, never on a clock, as the Ideas page does. Unlike an idea, a talk
// changes after it is read: it grows while it runs, a resume adds a part, and
// its title and summaries come minutes after a part ends. So the talk in front
// is read again with each read of the list, and a talk picked again is read
// again when its last read is older than the list. Each row is keyed by its
// host and its ID; an idea of a talk is keyed by the same host and its ID.

/// One talk of the list.
struct DashboardTalkRow: Equatable, Identifiable {
    let id: DashboardRowKey
    /// As `list_talks` gave it: its last part only, no lines, no ideas.
    let talk: BNTalk

    /// ElevenLabs' title, else the owner's first line (CONTRACTS-11.md 3.6), on one line.
    var title: String {
        DashboardTalkRow.oneLine(talk.title) ?? DashboardTalkRow.oneLine(talk.firstLine) ?? "Untitled talk"
    }

    /// The part that came last; nil for a talk with no part.
    var lastPart: BNTalkPart? { talk.parts.max { $0.part < $1.part } }

    /// A part that runs has no end yet.
    var isRunning: Bool { lastPart?.endedMs == 0 }

    /// When it was last talked: the start of its last part, as `list_talks` orders the talks.
    var lastMs: Int64 {
        guard let start = lastPart?.startedMs, start > 0 else { return talk.startedMs }
        return start
    }

    /// What the row says under the title: the first line of its last part's summary, else the owner's first line
    /// when the title is ElevenLabs' (the title already says it otherwise).
    var subtitle: String {
        if let summary = lastPart?.summary,
            let line = summary.split(whereSeparator: \.isNewline).lazy.map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty })
        {
            return PairSheetModel.shown(DashboardIdeaRow.bare(line))
        }
        guard DashboardTalkRow.oneLine(talk.title) != nil else { return "" }
        return DashboardTalkRow.oneLine(talk.firstLine) ?? ""
    }

    /// "22 min · 2 ideas": its length and its number of ideas.
    var facts: String {
        "\(DashboardTalksWords.length(talk.lengthMs)) · \(DashboardTalksWords.ideas(Int(talk.ideaCount)))"
    }

    /// A text trimmed and on one line, nil when nothing is left.
    static func oneLine(_ text: String) -> String? {
        let shown = PairSheetModel.shown(text.trimmingCharacters(in: .whitespacesAndNewlines))
        return shown.isEmpty ? nil : shown
    }
}

/// The talks of a time, as the list groups them: today, yesterday, the week, the month, then each month.
struct DashboardTalkSection: Equatable, Identifiable {
    var id: String { title }
    let title: String
    let rows: [DashboardTalkRow]
}

/// The talk in front as `read_talk` gave it, in its parts: each with its summary, and its lines and ideas merged by
/// time.
struct DashboardTalkWhole: Equatable {
    /// A line of the talk, or an idea that the agent saved, at its place in time.
    enum Item: Equatable, Identifiable {
        case line(BNTalkLine)
        case idea(BNIdea)

        var id: String {
            switch self {
            case .line(let line): "line.\(line.seq)"
            case .idea(let idea): "idea.\(idea.ideaID)"
            }
        }
    }

    struct Part: Equatable, Identifiable {
        var id: UInt32 { part.part }
        let part: BNTalkPart
        /// ElevenLabs' summary, trimmed, its hidden characters marked; empty until it comes.
        let summary: String
        let items: [Item]
    }

    let talk: BNTalk
    let parts: [Part]

    init(_ talk: BNTalk) {
        self.talk = talk
        parts = Self.parts(of: talk)
    }

    /// The talk's parts in order. Each line goes in its own part; each idea in the part that ran when it was saved
    /// (the last one that started before it), before the first line of that part said after it. A line and an idea
    /// of the same moment: the line first, as the agent saves what was just said.
    static func parts(of talk: BNTalk) -> [Part] {
        var parts = talk.parts.sorted { $0.part < $1.part }
        if parts.isEmpty {
            // Every talk has a part; one made up from the talk keeps its lines in sight.
            var one = BNTalkPart()
            one.part = 1
            one.startedMs = talk.startedMs
            parts = [one]
        }
        var lines = Array(repeating: [BNTalkLine](), count: parts.count)
        for line in talk.lines.sorted(by: { $0.seq < $1.seq }) {
            lines[parts.lastIndex { $0.part <= line.part } ?? 0].append(line)
        }
        var ideas = Array(repeating: [BNIdea](), count: parts.count)
        for idea in talk.ideas.sorted(by: { ($0.createdMs, $0.ideaID) < ($1.createdMs, $1.ideaID) }) {
            ideas[parts.lastIndex { $0.startedMs <= idea.createdMs } ?? 0].append(idea)
        }
        return parts.indices.map { index in
            var items: [Item] = []
            var waiting = ideas[index][...]
            for line in lines[index] {
                while let idea = waiting.first, idea.createdMs < line.atMs {
                    items.append(.idea(idea))
                    waiting.removeFirst()
                }
                items.append(.line(line))
            }
            items += waiting.map(Item.idea)
            let summary = ChatRows.mark(parts[index].summary.trimmingCharacters(in: .whitespacesAndNewlines))
            return Part(part: parts[index], summary: summary, items: items)
        }
    }
}

/// The Talks page's data and its reads, kept with the Dashboard's model while it lives.
@MainActor
final class DashboardTalks: ObservableObject {
    @Published private(set) var lists = DashboardHostLists<BNTalk>()
    /// The talk the owner picked, or a link opened; nil: the newest.
    @Published private(set) var picked: DashboardRowKey?
    /// The whole talks read so far, by key: the last read of each.
    @Published private(set) var wholes: [DashboardRowKey: DashboardTalkWhole] = [:]
    /// The talk whose `read_talk` is on its way.
    @Published private(set) var reading: DashboardRowKey?
    /// Why the talk in front could not be read.
    @Published private(set) var readError: (key: DashboardRowKey, text: String)?
    /// The talk a link opened: the list shows its row once it holds it.
    @Published var reveal: DashboardRowKey?
    /// The number of the last read of a talk: the answer of another is dropped.
    private(set) var readNumber = 0
    /// The read of the list that each whole talk came with: older, it is read again when it comes in front.
    private var readWith: [DashboardRowKey: Int] = [:]

    private weak var dashboard: DashboardModel?
    private static let kept = NSMapTable<DashboardModel, DashboardTalks>.weakToStrongObjects()

    /// The talks of the page of `dashboard`, made once.
    static func of(_ dashboard: DashboardModel) -> DashboardTalks {
        if let talks = kept.object(forKey: dashboard) { return talks }
        let talks = DashboardTalks(dashboard: dashboard)
        kept.setObject(talks, forKey: dashboard)
        return talks
    }

    private init(dashboard: DashboardModel) {
        self.dashboard = dashboard
    }

    /// Keep the talk and its transcript, including when a read from before deletion is still in flight.
    static func removeIdea(_ row: DashboardIdeaRow, in dashboard: DashboardModel) {
        guard let key = row.talk, let talks = kept.object(forKey: dashboard) else { return }
        if talks.reading == key {
            talks.readNumber += 1
            talks.reading = nil
        }
        talks.readWith[key] = nil
        guard var talk = talks.wholes[key]?.talk else { return }
        talk.ideas.removeAll { $0.ideaID == row.id.id && $0.createdMs == row.idea.createdMs && $0.editedMs <= row.idea.editedMs }
        talks.wholes[key] = DashboardTalkWhole(talk)
    }

    var commands: DashboardCommands? { dashboard.flatMap(DashboardCommands.of) }

    /// Every talk, newest first by the start of its last part (a resumed talk comes to the top), then by its ID.
    var rows: [DashboardTalkRow] {
        lists.all.map { DashboardTalkRow(id: DashboardRowKey(hostID: $0.hostID, id: $0.item.talkID), talk: $0.item) }
            .sorted { ($0.lastMs, $0.id.id) > ($1.lastMs, $1.id.id) }
    }

    /// The talk in front: the one picked while the list holds it, else the newest.
    var front: DashboardTalkRow? {
        let rows = rows
        return rows.first { $0.id == picked } ?? rows.first
    }

    // MARK: Reading

    /// Reads the list of every connected host again, and the talk in front with it. A visit does nothing while a read
    /// is on its way; Refresh (`again`) starts a new one, and the answers of the one before are dropped.
    func refresh(again: Bool = false) {
        guard let commands else { return }
        if lists.isLoading && !again { return }
        let hosts = commands.hosts().map(\.chip)
        let (number, ask) = lists.start(hosts: hosts, ready: Set(hosts.map(\.id).filter { commands.isReady($0) }))
        if let key = front?.id, again || reading != key { read(key, again: true) }
        for hostID in ask {
            commands.send(hostID, .listTalks(BNListTalks())) { [weak self] answer in
                guard let self else { return }
                let talks = answer.flatMap { result -> Result<[BNTalk], DashboardCommandFailure> in
                    if case .talks(let list) = result { return .success(list.talks) }
                    return .failure(.unexpected)
                }
                _ = self.lists.take(hostID, read: number, talks)
            }
        }
    }

    /// The owner picks a talk: it comes in front, and a read made for another selection no longer counts.
    func pick(_ key: DashboardRowKey) {
        guard key != front?.id else { return }
        picked = key
        readNumber += 1
        reading = nil
    }

    /// A link of the Ideas page opens the talk `key`: it comes in front, also before the list holds it, and the list
    /// shows its row.
    func show(_ key: DashboardRowKey) {
        pick(key)
        picked = key
        reveal = key
    }

    /// An idea of a talk opens on the Ideas page, in front there (CONTRACTS-11.md 8.1).
    func openIdea(_ key: DashboardRowKey) {
        guard let dashboard else { return }
        DashboardIdeas.of(dashboard).show(key)
        dashboard.page = .ideas
    }

    /// Reads the whole talk `key` unless its last read came with this read of the list, or a read is on its way. Its
    /// answer counts only while no other read or pick came after it.
    func read(_ key: DashboardRowKey, again: Bool = false) {
        guard let commands else { return }
        if !again, readWith[key] == lists.read || reading == key { return }
        readNumber += 1
        let number = readNumber
        reading = key
        readError = nil
        var request = BNReadTalk()
        request.talkID = key.id
        commands.send(key.hostID, .readTalk(request)) { [weak self] answer in
            guard let self, number == self.readNumber else { return }
            self.reading = nil
            switch answer {
            case .success(.talk(let talk)) where talk.talkID == key.id:
                self.wholes[key] = DashboardTalkWhole(talk)
                self.readWith[key] = self.lists.read
            case .success:
                self.readError = (key, DashboardCommandFailure.unexpected.text)
            case .failure(let failure):
                self.readError = (key, failure.text)
            }
        }
    }

    /// The talk in front is shown: it is read unless it is read already with this list. A read that failed waits for
    /// Refresh or "Try again".
    func frontShown(_ key: DashboardRowKey) {
        if readWith[key] != lists.read, reading != key, readError?.key != key { read(key) }
    }

    /// The list in its sections, by the start of each talk's last part, as the Ideas page groups its ideas.
    static func sections(_ rows: [DashboardTalkRow], now: Date, timeZone: TimeZone) -> [DashboardTalkSection] {
        DashboardIdeas.grouped(rows, at: \.lastMs, now: now, timeZone: timeZone).map { DashboardTalkSection(title: $0.title, rows: $0.rows) }
    }
}
