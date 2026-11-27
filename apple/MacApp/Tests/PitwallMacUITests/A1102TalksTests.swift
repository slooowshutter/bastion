import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A1102 (CONTRACTS-11.md 8): the Dashboard's page Talks, after
// Ideas, and the link between the two pages. Two hosts in memory that the
// test answers by hand, one command at a time: a row says the title, else the
// owner's first line, its date ("Now" while it runs), its length and its
// number of ideas; the page sends `list_talks` to every connected host and
// `read_talk` for the talk in front to its own host, and reads it again with
// each read of the list; the parts come in order with a divider "Resumed …"
// before parts 2 and up; the ideas sit among the lines by time; an idea of a
// talk opens on the Ideas page and an idea said in a talk opens that talk.
// One test goes through a real `Connection`; the pictures are the fixture's.
// Never on the screen.

/// The fixture's moment: 2:23 PM, 12 November 2026, UTC.
private let a1102Now = Date(timeIntervalSince1970: 1_794_493_380)
private let a1102NowMs: Int64 = 1_794_493_380_000
private let a1102Shots = URL(fileURLWithPath: "/tmp/a1102-shots", isDirectory: true)

/// Two hosts in memory: each command waits in `sent` until the test answers it.
@MainActor
private final class A1102Hosts {
    struct Sent {
        let hostID: String
        let command: PWCommand.OneOf_Body
        let done: @MainActor (DashboardCommands.Answer) -> Void
    }

    var sent: [Sent] = []
    var chips = [
        HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#4ade80"),
        HostChip(id: "work", name: "Work Mac", shortName: "Work", colorHex: "#60a5fa"),
    ]
    var ready: Set<String> = ["home", "work"]
    /// The Dashboard whose pages ask these hosts: kept while the test holds the hosts (a page holds its model weakly).
    var model: DashboardModel?

    var commands: DashboardCommands {
        DashboardCommands(
            hosts: { [weak self] in self?.chips.map { WorkHost(chip: $0, work: WorkState()) } ?? [] },
            isReady: { [weak self] hostID in self?.ready.contains(hostID) ?? false },
            send: { [weak self] hostID, command, done in self?.sent.append(Sent(hostID: hostID, command: command, done: done)) })
    }

    /// The `list_talks` sent, by host, in their order.
    var listTalks: [String] { sent.compactMap { if case .listTalks = $0.command { $0.hostID } else { nil } } }

    /// The `read_talk` sent: their host and the talk's ID.
    var readTalks: [DashboardRowKey] {
        sent.compactMap { if case .readTalk(let read) = $0.command { DashboardRowKey(hostID: $0.hostID, id: read.talkID) } else { nil } }
    }

    func answer(_ index: Int, _ answer: DashboardCommands.Answer) {
        sent[index].done(answer)
    }

    /// The index of the last command sent to `hostID` that `matches`.
    func last(_ hostID: String, _ matches: (PWCommand.OneOf_Body) -> Bool) -> Int? {
        sent.lastIndex { $0.hostID == hostID && matches($0.command) }
    }
}

private func isListTalks(_ body: PWCommand.OneOf_Body) -> Bool {
    if case .listTalks = body { return true }
    return false
}

private func isReadTalk(_ body: PWCommand.OneOf_Body) -> Bool {
    if case .readTalk = body { return true }
    return false
}

private func isListIdeas(_ body: PWCommand.OneOf_Body) -> Bool {
    if case .listIdeas = body { return true }
    return false
}

@MainActor
private func a1102Model(_ hosts: A1102Hosts) -> DashboardModel {
    let defaults = MemoryDefaults()
    let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
    model.clock = { a1102Now }
    model.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    model.refresh()
    DashboardCommands.register(hosts.commands, for: model)
    hosts.model = model
    return model
}

private func a1102Ms(minutesAgo: Int64) -> Int64 { a1102NowMs - minutesAgo * 60_000 }

private func a1102Part(_ number: UInt32, started: Int64, ended: Int64?, summary: String = "") -> PWTalkPart {
    var part = PWTalkPart()
    part.part = number
    part.startedMs = a1102Ms(minutesAgo: started)
    part.endedMs = ended.map { a1102Ms(minutesAgo: $0) } ?? 0
    part.endReason = ended == nil ? .unspecified : .stopped
    part.summary = summary
    return part
}

private func a1102Talk(
    _ id: String, title: String = "", firstLine: String = "", started: Int64, lengthMs: Int64 = 0, ideas: UInt32 = 0, parts: [PWTalkPart] = []
) -> PWTalk {
    var talk = PWTalk()
    talk.talkID = id
    talk.deviceID = "phone"
    talk.startedMs = a1102Ms(minutesAgo: started)
    talk.title = title
    talk.firstLine = firstLine
    talk.ideaCount = ideas
    talk.lengthMs = lengthMs
    talk.parts = parts
    return talk
}

/// A line `seconds` after the start of a talk at `base`.
private func a1102Line(_ seq: UInt32, _ who: String, _ text: String, at ms: Int64, part: UInt32 = 1) -> PWTalkLine {
    var line = PWTalkLine()
    line.seq = seq
    line.who = who
    line.text = text
    line.atMs = ms
    line.part = part
    return line
}

private func a1102Idea(_ id: String, _ title: String, at ms: Int64, talk: String = "", source: String = "voice") -> PWIdea {
    var idea = PWIdea()
    idea.ideaID = id
    idea.title = title
    idea.source = source
    idea.createdMs = ms
    idea.deviceID = "phone"
    idea.talkID = talk
    return idea
}

private func a1102Talks(_ talks: [PWTalk]) -> DashboardCommands.Answer {
    var list = PWTalkList()
    list.talks = talks
    return .success(.talks(list))
}

private func a1102Ideas(_ ideas: [PWIdea]) -> DashboardCommands.Answer {
    var list = PWIdeaList()
    list.ideas = ideas
    return .success(.ideas(list))
}

/// Home keeps a talk resumed 40 minutes ago (started 7 hours ago, ElevenLabs' title, two ideas) and one with no title;
/// Work keeps a talk that runs now and one of October. Each as `list_talks` gives it: its last part only.
private let a1102Home = [
    a1102Talk(
        "t-resumed", title: "Fitfight retention", firstLine: "Morning. Retention drops after week two.", started: 420, lengthMs: 17 * 60_000, ideas: 2,
        parts: [a1102Part(2, started: 40, ended: 31, summary: "\n  - Back on the notifications.\nOne digest at eight.")]),
    a1102Talk(
        "t-untitled", firstLine: "What are the agents doing right now?", started: 180, lengthMs: 105_000,
        parts: [a1102Part(1, started: 180, ended: 178)]),
]
private let a1102Work = [
    a1102Talk("t-now", firstLine: "  Quick one:\nthe badge copy  ", started: 2, lengthMs: 29_000, ideas: 1, parts: [a1102Part(1, started: 2, ended: nil)]),
    a1102Talk(
        "t-old", title: "Image sizes", firstLine: "The image sizes list is endless.", started: 40 * 1440, lengthMs: 75 * 60_000, ideas: 3,
        parts: [a1102Part(1, started: 40 * 1440, ended: 40 * 1440 - 75)]),
]

/// A Dashboard whose Talks page read both hosts.
@MainActor
private func a1102Read() -> (hosts: A1102Hosts, model: DashboardModel, talks: DashboardTalks) {
    let hosts = A1102Hosts()
    let model = a1102Model(hosts)
    let talks = DashboardTalks.of(model)
    talks.refresh()
    if let home = hosts.last("home", isListTalks) { hosts.answer(home, a1102Talks(a1102Home)) }
    if let work = hosts.last("work", isListTalks) { hosts.answer(work, a1102Talks(a1102Work)) }
    return (hosts, model, talks)
}

// MARK: - The page

@MainActor @Test func a1102_talksIsAPageAfterIdeas() throws {
    // The web's eight stay first; Talks comes right after Ideas.
    let more = DashboardPage.listed.dropFirst(DashboardPage.all.count).map(\.id)
    #expect(more == [.ideas, .talks, .feedback, .asks])
    #expect(DashboardPage.of(.talks).id == .talks && DashboardPage.talks.title == "Talks")
    #expect(DashboardPage.talks.isBuilt && DashboardPage.talks.building == nil)
    #expect(DashboardPageID(rawValue: "talks") == .talks)

    // The command bar opens it, as every page, and the tab coming forward reads the hosts again.
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    window.attachDashboardSample()
    #expect(window.palette.commands().map(\.title).contains("Dashboard: Talks"))
    let dashboard = try #require(window.dashboard)
    let before = dashboard.model.forward
    window.openDashboard(page: .talks)
    #expect(dashboard.model.page == .talks && dashboard.model.forward > before)
}

@MainActor @Test func a1102_noAppAndNoFixtureAsksNothing() {
    let defaults = MemoryDefaults()
    let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
    model.registeredApp = { nil }
    let talks = DashboardTalks.of(model)
    talks.refresh()
    #expect(!talks.lists.asked && talks.rows.isEmpty && talks.front == nil, "nothing asked, nothing made up")
}

// MARK: - The rows

@MainActor @Test func a1102_aRowSaysItsTitleElseItsFirstLineItsLengthAndItsIdeas() throws {
    let (_, model, talks) = a1102Read()
    let rows = talks.rows
    // Newest first by the start of the last part: the talk resumed 40 minutes ago comes before the one of 3 hours ago,
    // though it started first; the one that runs is on top.
    #expect(rows.map(\.id.id) == ["t-now", "t-resumed", "t-untitled", "t-old"])
    #expect(rows.map(\.id.hostID) == ["work", "home", "home", "work"])
    #expect(rows[1].lastMs == a1102Ms(minutesAgo: 40) && rows[1].talk.startedMs == a1102Ms(minutesAgo: 420))
    // ElevenLabs' title, else the owner's first line on one line, never a line break.
    #expect(rows.map(\.title) == ["Quick one:\\nthe badge copy", "Fitfight retention", "What are the agents doing right now?", "Image sizes"])
    // Under it: its last part's summary, its first line bare; else the first line when the title is ElevenLabs'.
    #expect(rows.map(\.subtitle) == ["", "Back on the notifications.", "", "The image sizes list is endless."])
    // Its length and its count of ideas.
    #expect(rows.map(\.facts) == ["Under 1 min · 1 idea", "17 min · 2 ideas", "2 min · No ideas", "1 h 15 min · 3 ideas"])
    // "Now" while it runs, in place of its date.
    #expect(rows.map(\.isRunning) == [true, false, false, false])
    #expect(DashboardTalksWords.now == "Now")
    #expect(DashboardTalksWords.meta(rows[0], in: model) == "Now · Under 1 min so far · 1 idea")
    #expect(DashboardTalksWords.meta(rows[1], in: model).replacingOccurrences(of: "\u{202F}", with: " ") == "Thursday 12 November, 7:23 AM · 17 min · 2 ideas")
    // The sections of the Ideas page.
    #expect(DashboardTalks.sections(rows, now: a1102Now, timeZone: model.timeZone).map(\.title) == ["Today", "October"])
    #expect(DashboardTalks.sections(rows, now: a1102Now, timeZone: model.timeZone).first?.rows.count == 3)

    // The words of a length, rounded to the minute.
    let lengths: [(Int64, String)] = [
        (0, "Under 1 min"), (29_999, "Under 1 min"), (30_000, "1 min"), (12 * 60_000, "12 min"), (59 * 60_000 + 29_999, "59 min"),
        (60 * 60_000, "1 h 00 min"), (125 * 60_000, "2 h 05 min"), (-5, "Under 1 min"),
    ]
    for (ms, words) in lengths { #expect(DashboardTalksWords.length(ms) == words, "\(ms)") }
    #expect([0, 1, 3].map(DashboardTalksWords.ideas) == ["No ideas", "1 idea", "3 ideas"])
    #expect([0, 1, 5].map(DashboardTalksWords.count) == ["0 talks", "1 talk", "5 talks"])
    // A talk with nothing yet: still a row.
    #expect(DashboardTalkRow(id: DashboardRowKey(hostID: "h", id: "x"), talk: PWTalk()).title == "Untitled talk")
}

// MARK: - The commands

@MainActor @Test func a1102_thePageSendsListTalksToEachHostAndReadTalkForTheTalkInFront() throws {
    let hosts = A1102Hosts()
    let model = a1102Model(hosts)
    let talks = DashboardTalks.of(model)
    talks.refresh()
    // One `list_talks` to each connected host; no talk in front yet, so nothing read.
    #expect(hosts.listTalks == ["home", "work"] && hosts.readTalks.isEmpty)
    // A visit while it is on its way asks nothing more.
    talks.refresh()
    #expect(hosts.sent.count == 2)
    hosts.answer(0, a1102Talks(a1102Home))
    hosts.answer(1, a1102Talks(a1102Work))

    // The newest is in front; shown, it is read on its own host, with its own ID.
    let now = try #require(talks.front)
    #expect(now.id == DashboardRowKey(hostID: "work", id: "t-now"))
    talks.frontShown(now.id)
    #expect(hosts.readTalks == [now.id] && talks.reading == now.id)
    talks.frontShown(now.id)
    #expect(hosts.readTalks.count == 1, "on its way: not asked twice")
    var whole = a1102Work[0]
    whole.lines = [a1102Line(1, "owner", "Quick one", at: a1102Ms(minutesAgo: 2))]
    hosts.answer(2, .success(.talk(whole)))
    #expect(talks.wholes[now.id]?.parts.first?.items.count == 1 && talks.reading == nil)
    talks.frontShown(now.id)
    #expect(hosts.readTalks.count == 1, "read with this list: not read again")

    // Another talk picked: read on its host. A read for an older selection is dropped.
    let resumed = DashboardRowKey(hostID: "home", id: "t-resumed")
    let untitled = DashboardRowKey(hostID: "home", id: "t-untitled")
    talks.pick(resumed)
    talks.frontShown(resumed)
    talks.pick(untitled)
    talks.frontShown(untitled)
    #expect(hosts.readTalks.suffix(2) == [resumed, untitled])
    hosts.answer(3, .success(.talk(a1102Home[0])))
    #expect(talks.wholes[resumed] == nil && talks.reading == untitled)
    // A host that answers with another talk: an error, said for its talk.
    hosts.answer(4, .success(.talk(a1102Home[0])))
    #expect(talks.readError?.key == untitled && talks.readError?.text == "an answer of another kind")
    let count = hosts.sent.count
    talks.frontShown(untitled)
    #expect(hosts.sent.count == count, "a read that failed waits for Refresh or Try again")

    // Refresh reads every list again and the talk in front with it: a talk grows while it runs, and its title and
    // summaries come after it ends.
    talks.refresh(again: true)
    #expect(hosts.listTalks == ["home", "work", "home", "work"])
    #expect(hosts.readTalks.last == untitled)
    // The talk read with the older list is read again when it comes in front.
    talks.pick(now.id)
    talks.frontShown(now.id)
    #expect(hosts.readTalks.last == now.id)
}

@MainActor @Test func a1102_aHostNotConnectedIsNotAskedAndAHostThatRefusesIsNamed() {
    let hosts = A1102Hosts()
    hosts.ready = ["home"]
    let model = a1102Model(hosts)
    let talks = DashboardTalks.of(model)
    talks.refresh()
    #expect(hosts.listTalks == ["home"])
    hosts.answer(0, .failure(DashboardCommandFailure("This command needs protocol 2.")))
    #expect(
        talks.lists.notes("talks").map(\.text) == [
            "Work Mac is not connected. Its talks will show once it is.", "Home Mac could not list its talks: This command needs protocol 2.",
        ])
    #expect(talks.rows.isEmpty && !talks.lists.isLoading)
}

// MARK: - The parts, the lines, the ideas

@MainActor @Test func a1102_thePartsComeInOrderWithADividerBeforeEachResume() throws {
    let hosts = A1102Hosts()
    let model = a1102Model(hosts)
    var talk = a1102Talk(
        "t", title: "Fitfight retention", started: 3 * 1440,
        parts: [
            a1102Part(3, started: 40, ended: 30, summary: "Third."), a1102Part(1, started: 3 * 1440, ended: 3 * 1440 - 10, summary: "  First.\n"),
            a1102Part(2, started: 1440 + 5, ended: 1440, summary: ""),
        ])
    talk.lines = [
        a1102Line(1, "owner", "One", at: a1102Ms(minutesAgo: 3 * 1440 - 1)),
        a1102Line(2, "agent", "Two", at: a1102Ms(minutesAgo: 3 * 1440 - 2)),
        a1102Line(3, "owner", "Three", at: a1102Ms(minutesAgo: 1440 + 4), part: 2),
        a1102Line(4, "agent", "Four\u{202E}", at: a1102Ms(minutesAgo: 39), part: 3),
    ]
    let whole = DashboardTalkWhole(talk)
    #expect(whole.parts.map(\.part.part) == [1, 2, 3])
    #expect(whole.parts.map(\.summary) == ["First.", "", "Third."])
    #expect(whole.parts.map { $0.items.map(\.id) } == [["line.1", "line.2"], ["line.3"], ["line.4"]])
    // Before parts 2 and up, "Resumed" and when, as the Dashboard says how long ago.
    #expect(whole.parts.dropFirst().map { DashboardTalksWords.resumed($0.part.startedMs, in: model) } == ["Resumed yesterday", "Resumed 40m ago"])
    #expect(DashboardTalksWords.resumed(a1102NowMs - 10_000, in: model) == "Resumed just now")
    #expect(DashboardTalksWords.resumed(a1102Ms(minutesAgo: 3 * 1440), in: model) == "Resumed 3 days ago")
    #expect(DashboardTalksWords.resumed(a1102Ms(minutesAgo: 130), in: model) == "Resumed 2h 10m ago")
    // A line's speaker; any other word has none.
    #expect(["owner", "agent", "system"].map(DashboardTalkTurns.speaker) == [.owner, .agent, nil])

    // Drawn whole, in front.
    let talks = DashboardTalks.of(model)
    talks.refresh()
    hosts.answer(0, a1102Talks([DashboardTalksSampleHost.listed(talk)]))
    hosts.answer(1, a1102Talks([]))
    let key = try #require(talks.front?.id)
    talks.frontShown(key)
    try hosts.answer(#require(hosts.last("home", isReadTalk)), .success(.talk(talk)))
    #expect(talks.wholes[key]?.parts.count == 3)
    // A sparse page (one row, four turns): drawn, not empty.
    let ink = try a1102Draw(model, .talks, size: NSSize(width: 1280, height: 1400))
    #expect(ink > 0.01, "\(ink)")
}

@MainActor @Test func a1102_theIdeasSitAmongTheLinesByTime() {
    let base = a1102Ms(minutesAgo: 60)
    func at(_ seconds: Int64) -> Int64 { base + seconds * 1000 }
    var talk = PWTalk()
    talk.talkID = "t"
    var one = PWTalkPart()
    one.part = 1
    one.startedMs = at(0)
    var two = PWTalkPart()
    two.part = 2
    two.startedMs = at(100)
    talk.parts = [one, two]
    talk.lines = [
        a1102Line(3, "owner", "c", at: at(20)), a1102Line(1, "owner", "a", at: at(1)), a1102Line(2, "agent", "b", at: at(10)),
        a1102Line(4, "agent", "d", at: at(105), part: 2), a1102Line(5, "owner", "e", at: at(110), part: 2),
    ]
    talk.ideas = [
        a1102Idea("late", "After the last line", at: at(200)),
        a1102Idea("mid", "Between b and c", at: at(15)),
        a1102Idea("tie", "Said with c", at: at(20)),
        a1102Idea("first", "Before any line", at: at(0)),
        a1102Idea("resumed", "In part 2 before its first line", at: at(102)),
    ]
    let parts = DashboardTalkWhole(talk).parts
    // In seq order; an idea before the first line said after it; a line and an idea of one moment: the line first; an
    // idea in the part that ran when it was saved, also before that part's first line.
    #expect(parts.map { $0.items.map(\.id) } == [
        ["idea.first", "line.1", "line.2", "idea.mid", "line.3", "idea.tie"],
        ["idea.resumed", "line.4", "line.5", "idea.late"],
    ])
    // A talk with no part keeps its lines, in a part made for them.
    var bare = PWTalk()
    bare.lines = [a1102Line(1, "owner", "Hello", at: at(1))]
    #expect(DashboardTalkWhole(bare).parts.map { $0.items.map(\.id) } == [["line.1"]])
    // A line of a part the talk does not list goes in the part before it.
    var odd = talk
    odd.lines.append(a1102Line(6, "agent", "f", at: at(120), part: 7))
    #expect(DashboardTalkWhole(odd).parts.last?.items.map(\.id) == ["idea.resumed", "line.4", "line.5", "line.6", "idea.late"])
}

// MARK: - The link between the pages

@MainActor @Test func a1102_anIdeaOfATalkOpensOnTheIdeasPage() throws {
    let hosts = A1102Hosts()
    let model = a1102Model(hosts)
    model.page = .talks
    let talks = DashboardTalks.of(model)
    let ideas = DashboardIdeas.of(model)
    // The card of an idea in the talk: the Ideas page comes, that idea in front, its row in sight.
    let key = DashboardRowKey(hostID: "home", id: "i-said")
    talks.openIdea(key)
    #expect(model.page == .ideas && ideas.reveal == key)
    ideas.refresh()
    try hosts.answer(
        #require(hosts.last("home", isListIdeas)),
        a1102Ideas([a1102Idea("i-new", "Newer", at: a1102Ms(minutesAgo: 1)), a1102Idea("i-said", "Said in the talk", at: a1102Ms(minutesAgo: 30), talk: "t-1")]))
    try hosts.answer(#require(hosts.last("work", isListIdeas)), a1102Ideas([]))
    #expect(ideas.front?.id == key, "the idea opened, not the newest")
    // The Ideas page reads it whole, on its host.
    ideas.frontShown(key)
    #expect(hosts.sent.last.map { if case .readIdea(let read) = $0.command { read.ideaID } else { "" } } == "i-said")
}

@MainActor @Test func a1102_anIdeaSaidInATalkOpensThatTalk() throws {
    let hosts = A1102Hosts()
    let model = a1102Model(hosts)
    let ideas = DashboardIdeas.of(model)
    ideas.refresh()
    let said = a1102Idea("i-said", "Said in the talk", at: a1102Ms(minutesAgo: 31), talk: "t-resumed")
    let typed = a1102Idea("i-typed", "Typed", at: a1102Ms(minutesAgo: 60), source: "typed")
    try hosts.answer(#require(hosts.last("home", isListIdeas)), a1102Ideas([said, typed]))
    try hosts.answer(#require(hosts.last("work", isListIdeas)), a1102Ideas([]))
    let row = try #require(ideas.rows.first)
    // "From the talk of <date>": the day it was said, its year when not this year.
    #expect(DashboardIdeasWords.fromTalk(row.idea.createdMs, in: model) == "From the talk of Thursday 12 November")
    #expect(DashboardIdeasWords.fromTalk(a1102Ms(minutesAgo: 400 * 1440), in: model) == "From the talk of Wednesday, 8 October 2025")
    // The link shows for an idea with a talk, on the idea's own host.
    #expect(row.talk == DashboardRowKey(hostID: "home", id: "t-resumed"))
    #expect(try a1102Draw(model, .ideas, size: NSSize(width: 1280, height: 900)) > 0.01)

    // A click: the Talks page comes, that talk in front once the list holds it (not the newest), read on its host.
    ideas.openTalk(of: row)
    let key = DashboardRowKey(hostID: "home", id: "t-resumed")
    let talks = DashboardTalks.of(model)
    #expect(model.page == .talks && talks.reveal == key)
    talks.refresh()
    try hosts.answer(#require(hosts.last("home", isListTalks)), a1102Talks(a1102Home))
    try hosts.answer(#require(hosts.last("work", isListTalks)), a1102Talks(a1102Work))
    #expect(talks.front?.id == key)
    talks.frontShown(key)
    #expect(hosts.readTalks.last == key)

    // A typed idea has no talk: no link, and nothing opens.
    model.page = .ideas
    let typedRow = try #require(ideas.rows.first { $0.id.id == "i-typed" })
    ideas.pick(typedRow.id)
    ideas.openTalk(of: typedRow)
    #expect(model.page == .ideas && typedRow.talk == nil)
}

// MARK: - Through a real connection

@MainActor @Test func a1102_listTalksAndReadTalkReachTheHostOnTheWire() async throws {
    let stored = DashboardTalkSamples.talks
    try await withA35(answer: { command in
        switch command.body {
        case .listTalks?:
            var list = PWTalkList()
            list.talks = stored.map(DashboardTalksSampleHost.listed)
            return .talks(list)
        case .readTalk(let read)?:
            return stored.first { $0.talkID == read.talkID }.map { .talk($0) }
        default:
            return nil
        }
    }) { bench in
        let dashboard = try #require(bench.window.dock.controller.dashboard)
        let home = try #require(bench.window.shown.hosts.first { $0.id == Fixture.workHostID })
        let connection = bench.connection
        DashboardCommands.register(
            DashboardCommands(
                hosts: { [WorkHost(chip: home, work: WorkState())] }, isReady: { _ in true },
                send: { _, command, done in DashboardCommands.send(command, on: connection, done: done) }),
            for: dashboard.model)
        let talks = DashboardTalks.of(dashboard.model)
        talks.refresh()
        try await a35Until("the list") { talks.rows.count == stored.count }
        let front = try #require(talks.front)
        #expect(front.title == "Fitfight retention")
        talks.frontShown(front.id)
        try await a35Until("the talk") { talks.wholes[front.id] != nil }
        let reads = await bench.commands { if case .readTalk(let read) = $0 { read.talkID } else { nil } }
        #expect(reads == [front.id.id])
        #expect(talks.wholes[front.id]?.parts.count == 2)
    }
}

// MARK: - The fixture, drawn

/// The Dashboard of `model` on `page`, drawn at `size` off the screen: the share of its pixels that are not the tab's
/// background.
@MainActor
private func a1102Draw(_ model: DashboardModel, _ page: DashboardPageID, size: NSSize) throws -> Double {
    model.page = page
    let view = NSHostingView(rootView: DashboardView(model: model))
    let window = host(view, size: size)
    view.layoutSubtreeIfNeeded()
    let png = try Snapshotter.png(of: view, size: size)
    window.close()
    try FileManager.default.createDirectory(at: a1102Shots, withIntermediateDirectories: true)
    try png.write(to: a1102Shots.appendingPathComponent("draw-\(page.rawValue).png"))
    return inkShare(of: png, background: model.look.tokens.work.color())
}

@MainActor @Test func a1102_theFixtureShowsItsTalksWideAndNarrow() throws {
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    window.attachDashboardSample()
    let dashboard = try #require(window.dashboard)
    let talks = DashboardTalks.of(dashboard.model)
    let ideas = DashboardIdeas.of(dashboard.model)
    // Read at once from the host in memory: five talks, the one resumed after lunch in front, read whole.
    #expect(talks.rows.count == 5)
    #expect(talks.rows.allSatisfy { $0.talk.lines.isEmpty && $0.talk.ideas.isEmpty && $0.talk.parts.count == 1 }, "as list_talks gives them")
    let front = try #require(talks.front)
    #expect(front.title == "Fitfight retention" && front.facts == "17 min · 2 ideas")
    let whole = try #require(talks.wholes[front.id])
    #expect(whole.parts.count == 2 && whole.talk.ideas.count == 2)
    #expect(whole.parts.map { $0.items.filter { if case .idea = $0 { true } else { false } }.count } == [1, 1], "one idea in each part")
    #expect(talks.rows.contains { $0.talk.title.isEmpty && $0.title == "What are the agents doing right now?" })
    dashboard.model.refresh()
    #expect(DashboardTalksWords.resumed(whole.parts[1].part.startedMs, in: dashboard.model) == "Resumed 38m ago")

    // The ideas: as many as before, the ones said in a talk with their talk, the newest read with its talk's lines.
    #expect(ideas.rows.count == DashboardSamples.ideas.count)
    #expect(ideas.rows.filter { !$0.idea.talkID.isEmpty }.count == 5)
    let idea = try #require(ideas.front)
    #expect(idea.idea.talkID == front.id.id)
    #expect(ideas.wholes[idea.id]?.turns.count == whole.talk.lines.count, "its transcript is the whole talk")
    // An idea of version 1 keeps its own transcript and has no talk.
    let old = try #require(ideas.rows.first { $0.idea.title.hasPrefix("A slower voice") })
    #expect(old.idea.talkID.isEmpty)

    // The card of an idea opens it on the Ideas page; its link opens the talk again.
    talks.openIdea(DashboardRowKey(hostID: front.id.hostID, id: "9f2a4c61-7b3d-4e58-a1c9-6d0e8f2b5a33"))
    #expect(dashboard.model.page == .ideas && ideas.front?.title == "Challenge leagues by city for Fitfight")
    ideas.openTalk(of: try #require(ideas.front))
    #expect(dashboard.model.page == .talks && talks.front?.id == front.id)
    ideas.show(idea.id)

    try FileManager.default.createDirectory(at: a1102Shots, withIntermediateDirectories: true)
    for page in [DashboardPageID.talks, .ideas] {
        for size in [NSSize(width: 1280, height: 800), NSSize(width: 720, height: 900)] {
            window.window?.setContentSize(size)
            window.openDashboard(page: page, alone: true)
            dashboard.view.layoutSubtreeIfNeeded()
            let png = try Snapshotter.png(of: dashboard.view, size: dashboard.view.bounds.size)
            try png.write(to: a1102Shots.appendingPathComponent("test-\(page.rawValue)-\(Int(size.width)).png"))
            let ink = inkShare(of: png, background: dashboard.model.look.tokens.work.color())
            #expect(ink > 0.05, "\(page.rawValue) at \(Int(size.width)): \(ink)")
        }
    }
}
