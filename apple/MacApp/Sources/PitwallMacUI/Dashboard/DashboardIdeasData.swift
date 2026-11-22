import Foundation
import PitwallKit

// Card A1002. What the Dashboard's Ideas page knows (CONTRACTS-10.md 7.1): the
// ideas of every connected host (`list_ideas`, each without its transcript),
// newest first, and the whole idea in front (`read_idea`). It reads them when
// the page comes forward and on Refresh, never on a clock. Each row is keyed
// by its host and its ID; the idea in front is the one picked, kept by its
// key through a refresh. A read of the idea in front belongs to the selection
// it was made for: its answer is dropped once another idea is picked or read.
// Card A1102: an idea said in a talk (`talk_id`) opens its talk on the Talks
// page, and an idea of a talk there opens here, in front.

/// One idea of the list.
struct DashboardIdeaRow: Equatable, Identifiable {
    let id: DashboardRowKey
    /// As `list_ideas` gave it: its transcript is empty.
    let idea: PWIdea

    var isVoice: Bool { idea.source == "voice" }

    /// Card A1102. The talk it was said in, on its own host; nil for an idea typed, or of version 1.
    var talk: DashboardRowKey? { idea.talkID.isEmpty ? nil : DashboardRowKey(hostID: id.hostID, id: idea.talkID) }

    /// The title on one line, never a control or a line break.
    var title: String {
        let title = PairSheetModel.shown(idea.title)
        return title.isEmpty ? "Untitled idea" : title
    }

    /// The first line of its summary, else of its body: what the row says under the title.
    var firstLine: String {
        for text in [idea.summary, idea.body] {
            if let line = text.split(whereSeparator: \.isNewline).lazy.map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) {
                return PairSheetModel.shown(Self.bare(line))
            }
        }
        return ""
    }

    /// A line without the marks of a list that the agent may write ("- ", "• ", "1. ").
    static func bare(_ line: String) -> String {
        for mark in ["- ", "• ", "* "] where line.hasPrefix(mark) { return String(line.dropFirst(mark.count)) }
        if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty {
            return line[line.index(after: dot)...].trimmingCharacters(in: .whitespaces)
        }
        return line
    }
}

/// One turn of a talk: "Owner: …" is the owner's, "Agent: …" the voice agent's.
struct DashboardTranscriptTurn: Equatable, Identifiable {
    enum Speaker: Equatable {
        case owner, agent
    }

    let id: Int
    /// Nil: a line with no speaker before it.
    let speaker: Speaker?
    let text: String

    /// The turns of a transcript, one "Owner: …" or "Agent: …" line for each (CONTRACTS-10.md, `SaveIdea`). A line
    /// with no speaker goes on the turn before it; a hidden character shows as its mark.
    static func turns(_ transcript: String) -> [DashboardTranscriptTurn] {
        var turns: [(speaker: Speaker?, text: String)] = []
        for line in transcript.split(separator: "\n", omittingEmptySubsequences: false) {
            let text = String(line)
            if let said = said(text, by: "Owner:") {
                turns.append((.owner, said))
            } else if let said = said(text, by: "Agent:") {
                turns.append((.agent, said))
            } else if text.trimmingCharacters(in: .whitespaces).isEmpty {
                continue
            } else if let last = turns.indices.last {
                turns[last].text += "\n" + text
            } else {
                turns.append((nil, text))
            }
        }
        return turns.enumerated().map { DashboardTranscriptTurn(id: $0.offset, speaker: $0.element.speaker, text: ChatRows.mark($0.element.text)) }
    }

    private static func said(_ line: String, by speaker: String) -> String? {
        guard line.hasPrefix(speaker) else { return nil }
        return line.dropFirst(speaker.count).trimmingCharacters(in: .whitespaces)
    }
}

/// The idea in front as `read_idea` gave it: its texts as the page shows them, and its talk in turns.
struct DashboardIdeaWhole: Equatable {
    let idea: PWIdea
    let body: String
    let summary: String
    let turns: [DashboardTranscriptTurn]

    init(_ idea: PWIdea) {
        self.idea = idea
        body = ChatRows.mark(idea.body.trimmingCharacters(in: .whitespacesAndNewlines))
        summary = ChatRows.mark(idea.summary.trimmingCharacters(in: .whitespacesAndNewlines))
        turns = DashboardTranscriptTurn.turns(idea.transcript)
    }
}

/// The ideas of a time, as the list groups them: today, yesterday, the week, the month, then each month.
struct DashboardIdeaSection: Equatable, Identifiable {
    var id: String { title }
    let title: String
    let rows: [DashboardIdeaRow]
}

/// The Ideas page's data and its reads, kept with the Dashboard's model while it lives.
@MainActor
final class DashboardIdeas: ObservableObject {
    @Published private(set) var lists = DashboardHostLists<PWIdea>()
    /// The idea the owner picked; nil: the newest.
    @Published private(set) var picked: DashboardRowKey?
    /// The whole ideas read so far, by key. An idea never changes once saved.
    @Published private(set) var wholes: [DashboardRowKey: DashboardIdeaWhole] = [:]
    /// The idea whose `read_idea` is on its way.
    @Published private(set) var reading: DashboardRowKey?
    /// Why the idea in front could not be read.
    @Published private(set) var readError: (key: DashboardRowKey, text: String)?
    /// The number of the last read of an idea: the answer of another is dropped.
    private(set) var readNumber = 0
    /// Card A1102. The idea a link opened: the list shows its row once it holds it.
    @Published var reveal: DashboardRowKey?

    private weak var dashboard: DashboardModel?
    private static let kept = NSMapTable<DashboardModel, DashboardIdeas>.weakToStrongObjects()

    /// The ideas of the page of `dashboard`, made once.
    static func of(_ dashboard: DashboardModel) -> DashboardIdeas {
        if let ideas = kept.object(forKey: dashboard) { return ideas }
        let ideas = DashboardIdeas(dashboard: dashboard)
        kept.setObject(ideas, forKey: dashboard)
        return ideas
    }

    private init(dashboard: DashboardModel) {
        self.dashboard = dashboard
    }

    var commands: DashboardCommands? { dashboard.flatMap(DashboardCommands.of) }

    /// Every idea, newest first by when it was saved on the phone, then by its ID (as `list_ideas` orders them).
    var rows: [DashboardIdeaRow] {
        lists.all.map { DashboardIdeaRow(id: DashboardRowKey(hostID: $0.hostID, id: $0.item.ideaID), idea: $0.item) }
            .sorted { ($0.idea.createdMs, $0.id.id) > ($1.idea.createdMs, $1.id.id) }
    }

    /// The idea in front: the one picked while the list holds it, else the newest.
    var front: DashboardIdeaRow? {
        let rows = rows
        return rows.first { $0.id == picked } ?? rows.first
    }

    // MARK: Reading

    /// Reads the list of every connected host again. A visit does nothing while a read is on its way; Refresh
    /// (`again`) starts a new one, and the answers of the one before are dropped.
    func refresh(again: Bool = false) {
        guard let commands else { return }
        if lists.isLoading && !again { return }
        let hosts = commands.hosts().map(\.chip)
        let (number, ask) = lists.start(hosts: hosts, ready: Set(hosts.map(\.id).filter { commands.isReady($0) }))
        // A read of the idea in front that failed is tried again with the list.
        if let error = readError, error.key == front?.id { read(error.key, again: true) }
        for hostID in ask {
            commands.send(hostID, .listIdeas(PWListIdeas())) { [weak self] answer in
                guard let self else { return }
                let ideas = answer.flatMap { result -> Result<[PWIdea], DashboardCommandFailure> in
                    if case .ideas(let list) = result { return .success(list.ideas) }
                    return .failure(.unexpected)
                }
                _ = self.lists.take(hostID, read: number, ideas)
            }
        }
    }

    /// The owner picks an idea: it comes in front, and a read made for another selection no longer counts.
    func pick(_ key: DashboardRowKey) {
        guard key != front?.id else { return }
        picked = key
        readNumber += 1
        reading = nil
    }

    /// Card A1102. A link opens the idea `key` (an idea of a talk): it comes in front, also before the list holds it,
    /// and the list shows its row.
    func show(_ key: DashboardRowKey) {
        pick(key)
        picked = key
        reveal = key
    }

    /// Card A1102. The talk that `row` was said in opens on the Talks page (CONTRACTS-11.md 8.2). An idea typed, or
    /// of version 1, has none: nothing happens.
    func openTalk(of row: DashboardIdeaRow) {
        guard let dashboard, let talk = row.talk else { return }
        DashboardTalks.of(dashboard).show(talk)
        dashboard.page = .talks
    }

    /// Reads the whole idea `key` (its transcript) unless it is read already, or on its way. Its answer counts only
    /// while no other read or pick came after it.
    func read(_ key: DashboardRowKey, again: Bool = false) {
        guard let commands else { return }
        if !again, wholes[key] != nil || reading == key { return }
        readNumber += 1
        let number = readNumber
        reading = key
        readError = nil
        var request = PWReadIdea()
        request.ideaID = key.id
        commands.send(key.hostID, .readIdea(request)) { [weak self] answer in
            guard let self, number == self.readNumber else { return }
            self.reading = nil
            switch answer {
            case .success(.idea(let idea)) where idea.ideaID == key.id:
                self.wholes[key] = DashboardIdeaWhole(idea)
            case .success:
                self.readError = (key, DashboardCommandFailure.unexpected.text)
            case .failure(let failure):
                self.readError = (key, failure.text)
            }
        }
    }

    /// The idea in front is shown: its whole idea is read if it is not yet.
    func frontShown(_ key: DashboardRowKey) {
        if wholes[key] == nil, reading != key, readError?.key != key { read(key) }
    }

    // MARK: Words

    /// The list in its sections, at `now` in `timeZone`: Today, Yesterday, Previous 7 days, Previous 30 days, then
    /// each month ("October", "October 2025"), newest first.
    static func sections(_ rows: [DashboardIdeaRow], now: Date, timeZone: TimeZone) -> [DashboardIdeaSection] {
        grouped(rows, at: \.idea.createdMs, now: now, timeZone: timeZone).map { DashboardIdeaSection(title: $0.title, rows: $0.rows) }
    }

    /// Card A1102. Rows in the sections of their moment `at`, in their order: the Ideas and Talks pages group alike.
    static func grouped<Row>(_ rows: [Row], at ms: (Row) -> Int64, now: Date, timeZone: TimeZone) -> [(title: String, rows: [Row])] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        var titles: [String] = []
        var byTitle: [String: [Row]] = [:]
        for row in rows {
            let date = Date(timeIntervalSince1970: Double(ms(row)) / 1000)
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 0
            let title: String
            switch days {
            case ...0: title = "Today"
            case 1: title = "Yesterday"
            case 2...7: title = "Previous 7 days"
            case 8...30: title = "Previous 30 days"
            default:
                let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
                let style = Date.FormatStyle(locale: Locale(identifier: "en_GB"), timeZone: timeZone).month(.wide)
                title = sameYear ? date.formatted(style) : date.formatted(style.year())
            }
            if byTitle[title] == nil { titles.append(title) }
            byTitle[title, default: []].append(row)
        }
        return titles.map { ($0, byTitle[$0] ?? []) }
    }
}
