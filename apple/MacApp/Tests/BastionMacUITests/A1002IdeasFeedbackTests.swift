import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A1002 (CONTRACTS-10.md 7): the Dashboard's pages Ideas and
// Feedback. Two hosts in memory that the test answers by hand, one command
// at a time, so an answer can come late, fail or come for an older ask:
// the feedback of one kind and title is one row with its count; the filters
// of kind and state narrow the rows and count them; Accept sends
// `update_feedback` for the right ID to the right host, says "Sending…"
// until the host answers, shows a failed answer and keeps the state; the
// answer of an older read is dropped. The ideas come newest first from every
// connected host, and the idea in front is read whole. One test goes
// through a real `Connection` to a scripted host; the pictures are the
// fixture's. Never on the screen.

/// The fixture's moment: 2:23 PM, 12 November 2026, UTC.
private let a1002Now = Date(timeIntervalSince1970: 1_794_493_380)
private let a1002NowMs: Int64 = 1_794_493_380_000
private let a1002Shots = URL(fileURLWithPath: "/tmp/a1002-shots", isDirectory: true)

/// Two hosts in memory: each command waits in `sent` until the test answers it.
@MainActor
private final class A1002Hosts {
    struct Sent {
        let hostID: String
        let command: BNCommand.OneOf_Body
        let done: @MainActor (DashboardCommands.Answer) -> Void
    }

    var sent: [Sent] = []
    var chips = [
        HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#4ade80"),
        HostChip(id: "work", name: "Work Mac", shortName: "Work", colorHex: "#60a5fa"),
    ]
    var ready: Set<String> = ["home", "work"]
    var works: [String: WorkState] = [:]
    /// The Dashboard whose pages ask these hosts: kept while the test holds the hosts (a page holds its model weakly).
    var model: DashboardModel?

    var commands: DashboardCommands {
        DashboardCommands(
            hosts: { [weak self] in
                guard let self else { return [] }
                return self.chips.map { WorkHost(chip: $0, work: self.works[$0.id] ?? WorkState()) }
            },
            isReady: { [weak self] hostID in self?.ready.contains(hostID) ?? false },
            send: { [weak self] hostID, command, done in self?.sent.append(Sent(hostID: hostID, command: command, done: done)) })
    }

    /// The commands of one kind, with their host, in the order they were sent.
    func commands<T>(_ pick: (BNCommand.OneOf_Body) -> T?) -> [(hostID: String, value: T)] {
        sent.compactMap { sent in pick(sent.command).map { (sent.hostID, $0) } }
    }

    /// Answers the `index`-th command sent.
    func answer(_ index: Int, _ answer: DashboardCommands.Answer) {
        sent[index].done(answer)
    }

    /// The index of the last command of a kind sent to `hostID`.
    func last(_ hostID: String, _ matches: (BNCommand.OneOf_Body) -> Bool) -> Int? {
        sent.lastIndex { $0.hostID == hostID && matches($0.command) }
    }
}

@MainActor
private func a1002Model(_ hosts: A1002Hosts) -> DashboardModel {
    let defaults = MemoryDefaults()
    let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
    model.clock = { a1002Now }
    model.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    model.refresh()
    DashboardCommands.register(hosts.commands, for: model)
    hosts.model = model
    return model
}

private func a1002Report(
    _ id: String, _ kind: BNFeedbackKind, _ title: String, state: BNFeedbackState = .new, minutesAgo: Int64, chat: String = "c1",
    workspace: String = "w1"
) -> BNFeedback {
    var feedback = BNFeedback()
    feedback.feedbackID = id
    feedback.kind = kind
    feedback.title = title
    feedback.details = "What I tried, what happened, what I expected."
    feedback.state = state
    feedback.chatID = chat
    feedback.workspaceID = workspace
    feedback.projectID = "p1"
    feedback.agent = "claude"
    feedback.model = "opus"
    feedback.createdMs = a1002NowMs - minutesAgo * 60_000
    return feedback
}

private func a1002List(_ feedback: [BNFeedback]) -> DashboardCommands.Answer {
    var list = BNFeedbackList()
    list.feedback = feedback
    return .success(.feedbackList(list))
}

private func a1002Idea(_ id: String, _ title: String, minutesAgo: Int64, source: String = "voice", summary: String = "", body: String = "") -> BNIdea {
    var idea = BNIdea()
    idea.ideaID = id
    idea.title = title
    idea.summary = summary
    idea.body = body
    idea.source = source
    idea.createdMs = a1002NowMs - minutesAgo * 60_000
    idea.deviceID = "phone"
    return idea
}

private func a1002Ideas(_ ideas: [BNIdea]) -> DashboardCommands.Answer {
    var list = BNIdeaList()
    list.ideas = ideas
    return .success(.ideas(list))
}

/// The answer of a host to `update_feedback`: the feedback in its new state.
private func a1002Updated(_ feedback: BNFeedback, _ state: BNFeedbackState) -> DashboardCommands.Answer {
    var updated = feedback
    updated.state = state
    return .success(.feedback(updated))
}

private func isListFeedback(_ body: BNCommand.OneOf_Body) -> Bool {
    if case .listFeedback = body { return true }
    return false
}

private func isListIdeas(_ body: BNCommand.OneOf_Body) -> Bool {
    if case .listIdeas = body { return true }
    return false
}

/// The feedback of both hosts: "A tool to read PDF files" three times (two hosts, one of them accepted already),
/// the same title as an error once, two errors of one title, a bad design dropped.
private let a1002Home = [
    a1002Report("f-pdf-1", .missingTool, "A tool to read PDF files", minutesAgo: 10),
    a1002Report("f-port", .badDesign, "workspace_info gives no port", minutesAgo: 30, chat: "c2"),
    a1002Report("f-pdf-err", .error, "A tool to read PDF files", minutesAgo: 40),
    a1002Report("f-pnpm-1", .error, "pnpm install times out", minutesAgo: 50, chat: "gone"),
    a1002Report("f-pdf-old", .missingTool, "A tool to read PDF files", state: .accepted, minutesAgo: 600),
    a1002Report("f-out", .badDesign, "Tool output is cut", state: .dropped, minutesAgo: 900),
]
private let a1002Work = [
    a1002Report("f-pdf-2", .missingTool, "A tool to read PDF files", minutesAgo: 20, chat: "c9", workspace: "w9"),
    a1002Report("f-pnpm-2", .error, "pnpm install times out", minutesAgo: 70, chat: "c9", workspace: "w9"),
]

/// A Dashboard whose Feedback page read both hosts.
@MainActor
private func a1002Feedback() -> (hosts: A1002Hosts, model: DashboardModel, feedback: DashboardFeedback) {
    let hosts = A1002Hosts()
    let model = a1002Model(hosts)
    let feedback = DashboardFeedback.of(model)
    feedback.refresh()
    if let home = hosts.last("home", isListFeedback) { hosts.answer(home, a1002List(a1002Home)) }
    if let work = hosts.last("work", isListFeedback) { hosts.answer(work, a1002List(a1002Work)) }
    return (hosts, model, feedback)
}

// MARK: - The pages

@MainActor @Test func a1002_theTwoPagesAreBuiltAfterTheWebsEight() throws {
    // The web's eight stay as they are; the two come after them in the page list and the command bar.
    #expect(DashboardPage.all.count == 8 && !DashboardPage.all.contains { $0.id == .ideas || $0.id == .feedback })
    // Part 11 puts Talks between them (CONTRACTS-11.md 8.1).
    // Part 18 puts Asks last (CONTRACTS-18.md 6.4).
    #expect(DashboardPage.listed.map(\.id) == DashboardPage.all.map(\.id) + [.ideas, .talks, .feedback, .asks])
    #expect(DashboardPage.listed.suffix(4).prefix(3).map(\.title) == ["Ideas", "Talks", "Feedback"])
    #expect(DashboardPage.of(.ideas).id == .ideas && DashboardPage.of(.feedback).id == .feedback)
    #expect(DashboardPage.ideas.isBuilt && DashboardPage.feedback.isBuilt)
    #expect(DashboardPage.ideas.building == nil && DashboardPage.feedback.building == nil)
    #expect(DashboardPageID(rawValue: "ideas") == .ideas && DashboardPageID(rawValue: "feedback") == .feedback)

    // The command bar opens each, as every page.
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    window.attachDashboardSample()
    let titles = window.palette.commands().map(\.title)
    #expect(titles.contains("Dashboard: Ideas") && titles.contains("Dashboard: Feedback"))
    let dashboard = try #require(window.dashboard)
    let before = dashboard.model.forward
    window.openDashboard(page: .feedback)
    #expect(dashboard.model.page == .feedback)
    #expect(dashboard.model.forward > before, "the tab coming forward reads the hosts again")
}

@MainActor @Test func a1002_noAppAndNoFixtureSaysNotConnectedYet() {
    let defaults = MemoryDefaults()
    let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
    model.registeredApp = { nil }
    #expect(DashboardCommands.of(model) == nil)
    let ideas = DashboardIdeas.of(model)
    ideas.refresh()
    #expect(!ideas.lists.asked && ideas.rows.isEmpty, "nothing asked, nothing made up")
    let feedback = DashboardFeedback.of(model)
    feedback.refresh()
    #expect(!feedback.lists.asked && feedback.groups.isEmpty)
}

// MARK: - Feedback: rows, filters

@MainActor @Test func a1002_feedbackOfOneKindAndTitleIsOneRowWithItsCount() {
    let (_, _, feedback) = a1002Feedback()
    // New, of every kind: the rows by their newest report, newest first.
    let groups = feedback.groups
    #expect(groups.map(\.id.title) == ["A tool to read PDF files", "workspace_info gives no port", "A tool to read PDF files", "pnpm install times out"])
    #expect(groups.map(\.id.kind) == [.missingTool, .badDesign, .error, .error])
    // The same kind and title from two hosts: one row, its reports newest first, each keyed by its host and ID.
    let pdf = groups[0]
    #expect(pdf.count == 2)
    #expect(pdf.reports.map(\.id) == [DashboardRowKey(hostID: "home", id: "f-pdf-1"), DashboardRowKey(hostID: "work", id: "f-pdf-2")])
    // The same title of another kind is its own row; an accepted report is not under New.
    #expect(groups[2].count == 1 && groups[2].reports.first?.id.id == "f-pdf-err")
    #expect(groups[3].count == 2)
    // Under All, the accepted one joins its row.
    feedback.state = .all
    #expect(feedback.groups.first { $0.id == pdf.id }?.count == 3)
    #expect(DashboardFeedbackWords.states(feedback.groups.first { $0.id == pdf.id } ?? pdf) == "2 new, 1 accepted")
    // The grouping alone: rows in the order of their newest report.
    let reports = [
        DashboardFeedbackReport(id: DashboardRowKey(hostID: "h", id: "a"), feedback: a1002Report("a", .error, "X", minutesAgo: 5)),
        DashboardFeedbackReport(id: DashboardRowKey(hostID: "h", id: "b"), feedback: a1002Report("b", .error, "Y", minutesAgo: 1)),
        DashboardFeedbackReport(id: DashboardRowKey(hostID: "h", id: "c"), feedback: a1002Report("c", .error, "X", minutesAgo: 0)),
    ]
    let made = DashboardFeedback.groups(reports, kind: .all, state: .new)
    #expect(made.map(\.id.title) == ["X", "Y"] && made.first?.reports.map(\.id.id) == ["c", "a"])
}

@MainActor @Test func a1002_theFiltersOfKindAndStateNarrowTheRowsAndCountThem() {
    let (_, _, feedback) = a1002Feedback()
    #expect(feedback.state == .new && feedback.kind == .all, "New, every kind, by default")
    // The counts of the rows each choice would show.
    #expect(DashboardFeedbackKindFilter.allCases.map { feedback.count($0) } == [4, 1, 1, 2])
    #expect(DashboardFeedbackStateFilter.allCases.map { feedback.count($0) } == [4, 1, 1, 5])
    #expect(DashboardFeedbackKindFilter.allCases.map(\.label) == ["All", "Missing tool", "Bad design", "Error"])
    #expect(DashboardFeedbackStateFilter.allCases.map(\.label) == ["New", "Accepted", "Dropped", "All"])

    // The row in front stays while a filter keeps it; else the first of the new list comes.
    let errors = feedback.groups[3].id
    feedback.pick(errors)
    feedback.kind = .error
    feedback.filtered()
    #expect(feedback.groups.map(\.id.kind) == [.error, .error])
    #expect(feedback.front?.id == errors)
    #expect(DashboardFeedbackStateFilter.allCases.map { feedback.count($0) } == [2, 0, 0, 2])
    feedback.kind = .badDesign
    feedback.filtered()
    #expect(feedback.front?.id.title == "workspace_info gives no port")
    feedback.state = .dropped
    feedback.filtered()
    #expect(feedback.groups.map(\.id.title) == ["Tool output is cut"])
    feedback.state = .accepted
    feedback.filtered()
    #expect(feedback.groups.isEmpty && feedback.front == nil)
}

// MARK: - Feedback: Accept and Drop

@MainActor @Test func a1002_acceptSendsUpdateFeedbackForTheRightIDToItsHost() throws {
    let (hosts, _, feedback) = a1002Feedback()
    let pdf = try #require(feedback.groups.first)
    let next = feedback.groups[1].id
    hosts.sent = []
    #expect(feedback.perform(.accepted, on: pdf))
    // One `update_feedback` for each report of the row, to its own host, with its own ID.
    let updates = hosts.commands { if case .updateFeedback(let update) = $0 { update } else { nil } }
    #expect(updates.map(\.hostID) == ["home", "work"])
    #expect(updates.map(\.value.feedbackID) == ["f-pdf-1", "f-pdf-2"])
    #expect(updates.allSatisfy { $0.value.state == .accepted })
    // "Sending…" until the hosts answer; no second send meanwhile; the reports keep their state.
    #expect(feedback.sendingState(pdf) == .accepted && feedback.isSending(pdf))
    #expect(!feedback.perform(.accepted, on: pdf) && !feedback.perform(.dropped, on: pdf))
    #expect(hosts.sent.count == 2)
    #expect(feedback.groups.first?.id == pdf.id && feedback.groups.first?.count == 2, "never shown as done before the host says so")

    // The first host answers: its report is accepted, the other still sends; the row stays in front.
    hosts.answer(0, a1002Updated(a1002Home[0], .accepted))
    #expect(feedback.groups.first?.count == 1 && feedback.front?.id == pdf.id && feedback.isSending(feedback.groups[0]))
    // The second answers: the row leaves New, and the one after it comes in front by itself.
    hosts.answer(1, a1002Updated(a1002Work[0], .accepted))
    #expect(!feedback.groups.contains { $0.id == pdf.id })
    #expect(feedback.front?.id == next && feedback.advanced == next, "its buttons wait a moment")
    // A row the owner clicks takes a click at once.
    feedback.pick(next)
    #expect(feedback.advanced == nil)
    feedback.state = .accepted
    feedback.filtered()
    #expect(feedback.groups.first { $0.id == pdf.id }?.count == 3)
}

@MainActor @Test func a1002_dropSkipsTheReportsAlreadyDroppedAndAnAcceptedRowOffersNoAccept() throws {
    let (hosts, _, feedback) = a1002Feedback()
    feedback.state = .all
    let out = try #require(feedback.groups.first { $0.id.title == "Tool output is cut" })
    hosts.sent = []
    #expect(!feedback.perform(.dropped, on: out), "every report is dropped already: nothing to send")
    #expect(hosts.sent.isEmpty)
    #expect(!feedback.perform(.unspecified, on: out) && !feedback.perform(.new, on: out), "only Accept and Drop")
    let pdf = try #require(feedback.groups.first { $0.id.title == "A tool to read PDF files" && $0.id.kind == .missingTool })
    #expect(feedback.perform(.dropped, on: pdf))
    let ids = hosts.commands { if case .updateFeedback(let update) = $0 { update.feedbackID } else { nil } }.map(\.value)
    #expect(Set(ids) == ["f-pdf-1", "f-pdf-2", "f-pdf-old"], "each report not dropped yet, the accepted one too")
}

@MainActor @Test func a1002_aFailedAnswerIsShownAndTheReportKeepsItsState() throws {
    let (hosts, _, feedback) = a1002Feedback()
    let pdf = try #require(feedback.groups.first)
    hosts.sent = []
    feedback.perform(.accepted, on: pdf)
    hosts.answer(0, a1002Updated(a1002Home[0], .accepted))
    hosts.answer(1, .failure(DashboardCommandFailure("no connection to this host")))
    // The report that failed is still New, its row in front with the failure; the other went.
    let row = try #require(feedback.groups.first { $0.id == pdf.id })
    #expect(row.reports.map(\.id.id) == ["f-pdf-2"] && row.all(.new))
    #expect(feedback.front?.id == pdf.id && feedback.advanced == nil)
    #expect(feedback.failure(row) == "Not saved: no connection to this host")
    #expect(!feedback.isSending(row))
    // Under All, the row says how many were not saved.
    feedback.state = .all
    let all = try #require(feedback.groups.first { $0.id == pdf.id })
    #expect(feedback.failure(all) == "1 of 3 not saved: no connection to this host")
    // A new try clears the failure while it is on its way.
    feedback.state = .new
    feedback.perform(.accepted, on: row)
    #expect(feedback.failure(row) == nil && feedback.sendingState(row) == .accepted)
    // A host that answers with another feedback is a failure, never done.
    hosts.answer(2, a1002Updated(a1002Home[1], .accepted))
    #expect(feedback.failure(row) == "Not saved: an answer of another kind")
    #expect(feedback.groups.first { $0.id == pdf.id }?.all(.new) == true)
}

@MainActor @Test func a1002_theAnswerOfAnOlderReadIsDropped() {
    let hosts = A1002Hosts()
    let model = a1002Model(hosts)
    let feedback = DashboardFeedback.of(model)
    feedback.refresh()
    #expect(hosts.sent.count == 2 && feedback.lists.isLoading)
    // A visit while a read is on its way asks nothing more; Refresh starts a new read.
    feedback.refresh()
    #expect(hosts.sent.count == 2)
    feedback.refresh(again: true)
    #expect(hosts.sent.count == 4)
    // The first read's answer comes last: dropped.
    hosts.answer(2, a1002List(a1002Home))
    hosts.answer(3, a1002List(a1002Work))
    hosts.answer(0, a1002List([a1002Report("stale", .error, "Old", minutesAgo: 1)]))
    #expect(!feedback.reports.contains { $0.id.id == "stale" })
    #expect(feedback.reports.count == a1002Home.count + a1002Work.count && !feedback.lists.isLoading)
}

@MainActor @Test func a1002_aHostNotConnectedIsNotAskedAndAHostThatRefusesIsNamed() {
    let hosts = A1002Hosts()
    hosts.ready = ["home"]
    let model = a1002Model(hosts)
    let ideas = DashboardIdeas.of(model)
    ideas.refresh()
    #expect(hosts.sent.map(\.hostID) == ["home"], "Work Mac is not connected: not asked")
    hosts.answer(0, .failure(DashboardCommandFailure("This command needs protocol 2.")))
    let notes = ideas.lists.notes("ideas")
    #expect(notes.map(\.text) == ["Work Mac is not connected. Its ideas will show once it is.", "Home Mac could not list its ideas: This command needs protocol 2."])
    #expect(notes.map(\.isError) == [false, true])
    #expect(ideas.rows.isEmpty && !ideas.lists.isLoading)
}

/// The chats a test's Dashboard opened.
@MainActor
private final class A1002Opened {
    var ids: [String] = []
}

@MainActor @Test func a1002_openChatShowsWhileTheChatCanBeShown() throws {
    let (_, model, feedback) = a1002Feedback()
    var read = DashboardState()
    read.leads = [DashboardAgent(id: "c1", hostID: "home", workspaceID: "w1", name: "Alpha", model: "Opus 5.5", task: "Fix", status: .idle)]
    let state = read
    model.read = { state }
    model.refresh()
    let opened = A1002Opened()
    model.openChat = { opened.ids.append($0.id) }
    let reports = feedback.reports
    let live = try #require(reports.first { $0.id.id == "f-pdf-1" })
    let gone = try #require(reports.first { $0.id.id == "f-pnpm-1" })
    #expect(feedback.chat(of: gone) == nil, "its chat is gone: no Open chat")
    let agent = try #require(feedback.chat(of: live))
    model.openChat(agent)
    #expect(opened.ids == ["c1"])
}

// MARK: - Ideas

@MainActor @Test func a1002_ideasComeNewestFirstFromEveryHostAndTheOneInFrontIsReadWhole() throws {
    let hosts = A1002Hosts()
    let model = a1002Model(hosts)
    let ideas = DashboardIdeas.of(model)
    ideas.refresh()
    hosts.answer(0, a1002Ideas([a1002Idea("i-2", "Second", minutesAgo: 30, summary: "- The point\nmore"), a1002Idea("i-old", "Old", minutesAgo: 60 * 24 * 40)]))
    hosts.answer(1, a1002Ideas([a1002Idea("i-1", "Newest", minutesAgo: 5, source: "typed", body: "\n  Body first line\nsecond")]))
    #expect(ideas.rows.map(\.id) == [DashboardRowKey(hostID: "work", id: "i-1"), DashboardRowKey(hostID: "home", id: "i-2"), DashboardRowKey(hostID: "home", id: "i-old")])
    #expect(ideas.rows.map(\.firstLine) == ["Body first line", "The point", ""])
    #expect(ideas.rows.map(\.isVoice) == [false, true, true])
    #expect(DashboardIdeas.sections(ideas.rows, now: a1002Now, timeZone: model.timeZone).map(\.title) == ["Today", "October"])

    // The newest is in front; shown, it is read whole on its own host.
    let front = try #require(ideas.front)
    #expect(front.id.id == "i-1")
    hosts.sent = []
    ideas.frontShown(front.id)
    let reads = hosts.commands { if case .readIdea(let read) = $0 { read.ideaID } else { nil } }
    #expect(reads.map(\.hostID) == ["work"] && reads.map(\.value) == ["i-1"])
    #expect(ideas.reading == front.id)
    var whole = a1002Idea("i-1", "Newest", minutesAgo: 5, source: "typed")
    whole.transcript = "Owner: one\nAgent: two\nstill two\n\nOwner: three"
    hosts.answer(0, .success(.idea(whole)))
    let read = try #require(ideas.wholes[front.id])
    #expect(read.turns.map(\.speaker) == [.owner, .agent, .owner])
    #expect(read.turns.map(\.text) == ["one", "two\nstill two", "three"])
    // Shown again: not read again.
    ideas.frontShown(front.id)
    #expect(hosts.sent.count == 1)
}

@MainActor @Test func a1002_aReadOfAnIdeaForAnOldSelectionIsDropped() throws {
    let hosts = A1002Hosts()
    hosts.ready = ["home"]
    let model = a1002Model(hosts)
    let ideas = DashboardIdeas.of(model)
    ideas.refresh()
    hosts.answer(0, a1002Ideas([a1002Idea("a", "A", minutesAgo: 1), a1002Idea("b", "B", minutesAgo: 2)]))
    let a = DashboardRowKey(hostID: "home", id: "a")
    let b = DashboardRowKey(hostID: "home", id: "b")
    ideas.frontShown(a)
    ideas.pick(b)
    #expect(ideas.front?.id == b && ideas.reading == nil)
    ideas.frontShown(b)
    // A's answer comes after B was picked: dropped; B's lands.
    hosts.answer(1, .success(.idea(a1002Idea("a", "A", minutesAgo: 1))))
    #expect(ideas.wholes[a] == nil && ideas.reading == b)
    hosts.answer(2, .success(.idea(a1002Idea("b", "B", minutesAgo: 2))))
    #expect(ideas.wholes[b]?.idea.ideaID == "b" && ideas.reading == nil)
    // A read that fails says why for its idea, and is not tried again by itself; Refresh tries it again.
    ideas.pick(a)
    ideas.frontShown(a)
    hosts.answer(3, .failure(DashboardCommandFailure("NOT_FOUND")))
    #expect(ideas.readError?.key == a && ideas.readError?.text == "NOT_FOUND")
    let count = hosts.sent.count
    ideas.frontShown(a)
    #expect(hosts.sent.count == count)
    ideas.refresh(again: true)
    #expect(hosts.commands { if case .readIdea(let read) = $0 { read.ideaID } else { nil } }.last?.value == "a")
}

@MainActor @Test func a1002_aTranscriptInTurnsWithItsHiddenCharactersMarked() {
    let turns = DashboardTranscriptTurn.turns("Before\nOwner:  hi\u{202E}there\nAgent: ok")
    #expect(turns.map(\.speaker) == [nil, .owner, .agent])
    #expect(turns[1].text == "hi⟨U+202E⟩there")
    #expect(DashboardIdeaRow.bare("1. First") == "First" && DashboardIdeaRow.bare("• Point") == "Point" && DashboardIdeaRow.bare("2026 plan") == "2026 plan")
}

// MARK: - Through a real connection

@MainActor @Test func a1002_acceptReachesTheHostAsUpdateFeedbackOnTheWire() async throws {
    let stored = a1002Home
    try await withA35(answer: { command in
        switch command.body {
        case .listFeedback?:
            var list = BNFeedbackList()
            list.feedback = stored
            return .feedbackList(list)
        case .updateFeedback(let update)?:
            guard var feedback = stored.first(where: { $0.feedbackID == update.feedbackID }) else { return nil }
            feedback.state = update.state
            return .feedback(feedback)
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
        let feedback = DashboardFeedback.of(dashboard.model)
        feedback.refresh()
        try await a35Until("the list") { feedback.reports.count == stored.count }
        let port = try #require(feedback.groups.first { $0.id.title == "workspace_info gives no port" })
        #expect(feedback.perform(.accepted, on: port))
        try await a35Until("the answer") { !feedback.isSending(port) }
        let updates = await bench.commands { if case .updateFeedback(let update) = $0 { update } else { nil } }
        #expect(updates.map(\.feedbackID) == ["f-port"] && updates.map(\.state) == [.accepted])
        #expect(feedback.reports.first { $0.id.id == "f-port" }?.feedback.state == .accepted)
        #expect(!feedback.groups.contains { $0.id == port.id })
    }
}

// MARK: - The fixture, drawn

@MainActor @Test func a1002_theFixtureShowsItsIdeasAndFeedbackWideAndNarrow() throws {
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    window.attachDashboardSample()
    let dashboard = try #require(window.dashboard)
    let ideas = DashboardIdeas.of(dashboard.model)
    let feedback = DashboardFeedback.of(dashboard.model)
    // Read at once from the host in memory: the first picture shows them.
    #expect(ideas.rows.count == DashboardSamples.ideas.count && ideas.rows.allSatisfy { $0.idea.transcript.isEmpty })
    let front = try #require(ideas.front)
    #expect(ideas.wholes[front.id]?.turns.isEmpty == false, "the idea in front, whole")
    #expect(feedback.groups.count == 5 && feedback.groups.first?.count == 3)
    // Accept works in the fixture: its host in memory takes it.
    let row = try #require(feedback.groups.first { $0.id.title.hasPrefix("workspace_info") })
    #expect(feedback.perform(.accepted, on: row))
    #expect(!feedback.groups.contains { $0.id == row.id })
    #expect(DashboardSampleHost.fixture().answer(.listFeedback(BNListFeedback()), onHost: Fixture.workHostID) == a1002List(DashboardSamples.feedback.sorted {
        ($0.createdMs, $0.feedbackID) > ($1.createdMs, $1.feedbackID)
    }))

    try FileManager.default.createDirectory(at: a1002Shots, withIntermediateDirectories: true)
    for page in [DashboardPageID.ideas, .feedback] {
        for size in [NSSize(width: 1280, height: 800), NSSize(width: 720, height: 900)] {
            window.window?.setContentSize(size)
            window.openDashboard(page: page, alone: true)
            dashboard.view.layoutSubtreeIfNeeded()
            let png = try Snapshotter.png(of: dashboard.view, size: dashboard.view.bounds.size)
            try png.write(to: a1002Shots.appendingPathComponent("test-\(page.rawValue)-\(Int(size.width)).png"))
            let ink = inkShare(of: png, background: dashboard.model.look.tokens.work.color())
            #expect(ink > 0.05, "\(page.rawValue) at \(Int(size.width)): \(ink)")
        }
    }
}
