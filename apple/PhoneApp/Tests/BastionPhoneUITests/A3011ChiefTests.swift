import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// Tests of card A3011 (CONTRACTS-30.md 11.1): Chief on the iPhone. The tab
// and its place in the bar; the list with no thread, one and three; a
// thread opened as a chat; Chief's project out of the workspaces and the
// pickers; the strip of 10.3 rules 1 to 3; a draft edited and sent; a prompt
// of each author; the level chip and its menu; the mark on a workspace row.
// The pictures are in `A3011ChiefShotsTests.swift`.

private let a3011_now = PhoneChiefSample.now
private let a3011_utc = TimeZone(identifier: "UTC") ?? .gmt
private let a3011_posix = Locale(identifier: "en_US_POSIX")

/// A host of the sample, as the model holds one: Chief open (or not), with
/// its threads, a git project with one workspace at `level`, and Chief's
/// project marked as a git one too when `chiefIsGit`, to prove that the flag
/// and not the kind keeps it out.
private func a3011_host(
    opened: Bool = true, threads: Int = 2, level: BNWorkspaceLevel = .chiefSteers, state: ConnectionState = .ready,
    chiefIsGit: Bool = false
) throws -> PhoneHost {
    var snapshot = BNHostSnapshot()
    var organization = BNOrganization()
    organization.organizationID = "org"
    organization.name = "Personal"
    snapshot.organizations = [organization]
    var project = BNProject()
    project.projectID = ChiefSamples.workProjectID
    project.name = "Bastion"
    project.kind = .git
    project.organizationID = "org"
    var folder = BNProject()
    folder.projectID = "p-notes"
    folder.name = "Notes"
    folder.kind = .folder
    snapshot.projects = [project, folder]
    var space = BNWorkspace()
    space.workspaceID = ChiefSamples.steeredWorkspaceID
    space.projectID = project.projectID
    space.name = "beijing"
    space.branch = "bern/login"
    space.state = .ready
    space.level = level
    var notes = BNWorkspace()
    notes.workspaceID = "ws-notes"
    notes.projectID = folder.projectID
    notes.name = "Notes"
    notes.state = .ready
    snapshot.workspaces = [space, notes]
    var chat = BNChat()
    chat.chatID = ChiefSamples.steeredChatID
    chat.workspaceID = space.workspaceID
    chat.title = "Fix the login"
    snapshot.chats = [chat]
    let sample = ChiefSampleHost(organizationID: "org", opened: opened)
    sample.fill(&snapshot)
    if chiefIsGit, let index = snapshot.projects.firstIndex(where: \.chief) { snapshot.projects[index].kind = .git }
    let kept = Set(ChiefSamples.threads().prefix(threads).map(\.chatID))
    snapshot.chats.removeAll { $0.workspaceID == ChiefSamples.workspaceID && !kept.contains($0.chatID) }
    var reset = BNHostMessage()
    reset.resumeReset.handle = 1
    reset.resumeReset.host.snapshot = snapshot
    var host = HostState()
    _ = HostStore.reduce(&host, reset)
    var work = WorkState()
    _ = WorkStore.reduce(&work, reset)
    for case .chiefActionUpserted(let action) in sample.afterSnapshot { work.chief.fold(action) }
    let url = try #require(URL(string: "ws://100.64.0.1:7433/v1/socket"))
    let record = HostRecord(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#4ade80", endpoint: .webSocket(url: url), deviceID: "d")
    return PhoneHost(record: record, state: state, row: nil, host: host, work: work, catchingUp: false)
}

/// A model on the fixture host, connected: with Chief (`--fixture --chief`) or a host older than part 30.
@MainActor private func a3011_model(chief: Bool) async throws -> (model: PhoneModel, temp: PhoneTempFolder) {
    let keys = try FixtureHost.keys()
    let temp = try PhoneTempFolder().make()
    let folder = try FixtureHost.folder(in: temp.url)
    let world = FixtureWorld(chief: chief)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer(world: world) }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("the fixture is ready") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    return (model, temp)
}

// MARK: - The tab

@MainActor @Test func a3011_chiefIsTheFourthTabWithItsMarkAndItTwinklesWhileAThreadWorks() throws {
    #expect(PhoneTab.allCases.firstIndex(of: .chief) == 3 && PhoneTab.allCases.last == .chief)
    #expect(PhoneTab.chief.title == "Chief")
    // The sample's first thread runs: the mark of the tab twinkles under every tab.
    let working = try a3011_host()
    #expect(PhoneRoot.chiefWorking([working]))
    var idle = working
    idle.work.chats = idle.work.chats.map { chat in
        var chat = chat
        chat.state = .idle
        return chat
    }
    #expect(!PhoneRoot.chiefWorking([idle]))
    // A chat of another workspace that works is not Chief at work.
    idle.work.chats = idle.work.chats.map { chat in
        var chat = chat
        if chat.workspaceID != ChiefSamples.workspaceID { chat.state = .running }
        return chat
    }
    #expect(!PhoneRoot.chiefWorking([idle]))
}

@MainActor @Test func a3011_theListWithNoThreadOneAndThree() throws {
    // No thread: the Mac's part says what Chief does; New thread makes the first.
    let none = PhoneRoot.chiefTabValues(hosts: [try a3011_host(threads: 0)], facts: [:], phases: [:], now: a3011_now)
    #expect(none.hosts.first?.phase == .ready && none.threads.isEmpty && none.summary.main == "No thread yet")
    #expect(none.startable.map(\.recordID) == ["home"])

    // One thread: still the list; nothing opens by itself.
    let one = PhoneRoot.chiefTabValues(hosts: [try a3011_host(threads: 1)], facts: [:], phases: [:], now: a3011_now)
    #expect(one.threads.map(\.chatID) == [ChiefSamples.threadID])

    // Three, newest first, each with its state and what it asks.
    let three = PhoneChiefSample.tab
    #expect(three.threads.map(\.chatID) == [ChiefSamples.threadID, ChiefSamples.planThreadID, PhoneChiefSample.shipThreadID])
    let rows = three.threads
    #expect(rows[0].state == .working && rows[0].tone == .needsYou && rows[0].detail == "1 draft and 2 plans wait for you")
    #expect(rows[1].detail == "Plan running · 3 of 7 tasks done" && rows[1].tone == .active)
    #expect(rows[2].state == .idle && rows[2].detail == "Idle" && rows[2].age == "3h")
    #expect(three.summary.main == "3 threads · 1 working" && three.summary.waits == "1 waits for you")
    #expect(ChiefTabValues.kept("3 threads · 1 working") == "3\u{00A0}threads · 1\u{00A0}working")

    // The words of what waits.
    #expect(ChiefThreadRow.waiting(drafts: 1, plans: 0) == "1 draft waits for you")
    #expect(ChiefThreadRow.waiting(drafts: 0, plans: 1) == "1 plan waits for your yes")
    #expect(ChiefThreadRow.waiting(drafts: 2, plans: 3) == "2 drafts and 3 plans wait for you")
    // A held message, with nothing that waits for the owner: where it goes.
    var work = try a3011_host().work
    work.chief.actions.removeAll { $0.state == .draft }
    work.chief.plans.removeAll { $0.threadID == ChiefSamples.threadID }
    let chat = try #require(work.chiefThreads.first)
    #expect(PhoneRoot.chiefThreadRow(chat, in: work, facts: [:], now: a3011_now).detail == "Sending → beijing / Fix the login")
}

@MainActor @Test func a3011_theTabSaysWhereChiefIsOnEachMac() throws {
    // No home yet on a connected Mac: the tab sends `open_chief` and says that it opens.
    let closed = try a3011_host(opened: false)
    #expect(PhoneRoot.chiefToOpen([closed]) == ["home"])
    #expect(PhoneRoot.chiefTabHost(closed, facts: [:], phase: nil, now: a3011_now).phase == .opening)
    #expect(PhoneRoot.chiefTabHost(closed, facts: [:], phase: .opened, now: a3011_now).phase == .opening)
    // A refusal in the host's words, with Try again; a host older than part 30 in one sentence.
    #expect(PhoneRoot.chiefTabHost(closed, facts: [:], phase: .failed("Add an organization first."), now: a3011_now).phase == .failed("Add an organization first."))
    #expect(PhoneRoot.chiefTabHost(closed, facts: [:], phase: .older, now: a3011_now).phase == .older)
    #expect(ChiefStripRowState.failedLine(.send, "This action does not wait for that any more.") == "Not sent: This action does not wait for that any more.")
    #expect(PhoneModel.olderThanChief("charlot") == "Bastion on charlot is older than Chief. Update it to talk to Chief from this phone")
    // A Mac that is away is not asked: its row says why.
    let away = try a3011_host(opened: false, state: .disconnected)
    #expect(PhoneRoot.chiefToOpen([away]).isEmpty && PhoneRoot.chiefTabHost(away, facts: [:], phase: nil, now: a3011_now).phase == .away)
    // Once open, it is never asked again.
    let open = try a3011_host()
    #expect(PhoneRoot.chiefToOpen([open]).isEmpty && PhoneRoot.chiefWorkspaceID(of: open.work) == ChiefSamples.workspaceID)
}

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3011_theTabOpensChiefOnceAndSaysARefusalOrAnOlderHost() async throws {
    let (model, temp) = try await a3011_model(chief: true)
    defer { temp.remove() }
    #expect(PhoneRoot.chiefToOpen(model.hosts) == [FixtureHost.recordID])
    let opener = PhoneChiefOpener()
    opener.open(FixtureHost.recordID, on: model)
    // A second ask while the first is on its way, or after it, sends nothing.
    opener.open(FixtureHost.recordID, on: model)
    #expect(opener.phases[FixtureHost.recordID] == .opening)
    await phoneEventually("Chief is open with its two threads") {
        opener.phases[FixtureHost.recordID] == .opened && model.hosts.first?.work.chiefThreads.count == 2
    }
    #expect(PhoneRoot.chiefToOpen(model.hosts).isEmpty)
    let values = PhoneRoot.chiefTabValues(hosts: model.hosts, facts: model.chatFacts, phases: opener.phases, now: Date())
    #expect(values.hosts.first?.phase == .ready && values.threads.count == 2)
    await model.stop()

    // A refusal: the host's words, and Try again asks once more.
    let (refusing, refusingTemp) = try await a3011_model(chief: false)
    defer { refusingTemp.remove() }
    let asked = PhoneChiefOpener()
    asked.open(FixtureHost.recordID, on: refusing)
    let words = "This fixture host knows no Chief. Start the app with --fixture --chief."
    await phoneEventually("the refusal is said") { asked.phases[FixtureHost.recordID] == .failed(words) }
    asked.retry(FixtureHost.recordID, on: refusing)
    #expect(asked.phases[FixtureHost.recordID] == .opening)
    await phoneEventually("again") { asked.phases[FixtureHost.recordID] == .failed(words) }
    await refusing.stop()
    #expect(PhoneModel.clause(words) == "This fixture host knows no Chief. Start the app with --fixture --chief")

    // A host older than part 30 answers a command it does not know with these words: one sentence, nothing to click.
    for older in ["the command has no body", "This command needs protocol 2."] {
        #expect(PhoneModel.isOlderHost(CommandError(code: .invalidArgument, message: older)))
    }
    #expect(!PhoneModel.isOlderHost(CommandError(code: .invalidArgument, message: words)))
    #expect(!PhoneModel.isOlderHost(CommandError(code: .failedPrecondition, message: "the command has no body")))
}

@MainActor @Test func a3011_aThreadOpensAsAChatOfChiefsWorkspace() async throws {
    let (model, temp) = try await a3011_model(chief: true)
    defer { temp.remove() }
    try await model.openChief(on: FixtureHost.recordID)
    await phoneEventually("the threads") { model.hosts.first?.work.chiefThreads.count == 2 }
    model.watchChat(ChiefSamples.threadID, on: FixtureHost.recordID)
    await phoneEventually("the thread is on screen") {
        PhoneRoot.chiefThreadValues(of: model, recordID: FixtureHost.recordID, now: Date())?.catchingUp == false
    }
    let values = try #require(PhoneRoot.chiefThreadValues(of: model, recordID: FixtureHost.recordID, now: Date()))
    // The head of a thread: "Chief", no level chip; its threads are its tabs.
    #expect(values.thread && values.level == nil && values.chatID == ChiefSamples.threadID)
    #expect(Set(values.tabs.map(\.id)) == [ChiefSamples.threadID, ChiefSamples.planThreadID])
    // The strip of the thread, in the order of 10.3 rule 1.
    #expect(values.strip.map(\.id).prefix(2) == [ChiefSamples.heldActionID, ChiefSamples.draftActionID])
    #expect(values.strip.contains { $0.id == ChiefSamples.changedPlanID } && values.strip.contains { $0.id == ChiefSamples.proposedPlanID })
    // A chat of a workspace is not a thread.
    #expect(PhoneRoot.chiefThreadRoute(of: [.chat(recordID: FixtureHost.recordID, workspaceID: ChiefSamples.workspaceID)], model: model)
        == .thread(recordID: FixtureHost.recordID, chatID: ChiefSamples.threadID))
    #expect(PhoneRoot.chiefThreadRoute(of: [.chat(recordID: FixtureHost.recordID, workspaceID: PhoneSample.chatWorkspace.id)], model: model) == nil)
    #expect(!PhoneRoot.chiefThreadIsGone(model: model, recordID: FixtureHost.recordID, chatID: ChiefSamples.threadID))

    // "+" of the tabs, and New thread of the tab: a chat in Chief's workspace, on screen.
    let made = try await model.newThread(on: FixtureHost.recordID)
    #expect(model.chat?.chatID == made)
    await phoneEventually("three threads") { model.hosts.first?.work.chiefThreads.count == 3 }
    #expect(model.hosts.first?.work.isChiefThread(made) == true)
    await model.stop()
}
#endif

@MainActor @Test func a3011_theStacksShowOneChatAtATime() {
    let thread = PhoneChiefRoute.thread(recordID: "home", chatID: "c")
    let plan = PhoneChiefRoute.plan(recordID: "home", planID: "p")
    // A chat opened in another tab closes the thread, and what was over it.
    #expect(PhoneRoot.withoutThreads([thread, plan]) == [])
    #expect(PhoneRoot.withoutThreads([plan]) == [plan])
    // A thread on screen counts as a chat: it stays watched.
    #expect(PhoneRoot.chatRoutes(of: [thread, plan]).count == 1 && PhoneRoot.chatRoutes(of: [plan]).isEmpty)
}

// MARK: - Chief's project

@MainActor @Test func a3011_chiefsProjectIsNeitherAWorkspaceNorInThePicker() throws {
    let host = try a3011_host(chiefIsGit: true)
    let values = PhoneRoot.workspacesValues(hosts: [host], facts: [:], notificationsOff: false, now: a3011_now)
    #expect(!values.workspaces.contains { $0.id == ChiefSamples.workspaceID })
    #expect(values.workspaces.map(\.id).sorted() == [ChiefSamples.steeredWorkspaceID, "ws-notes"])
    #expect(values.machines.first?.workspaces == 2)
    // New workspace offers the git projects, never Chief's, whatever its kind.
    #expect(PhoneRoot.projects(of: [host]).map(\.projectID) == [ChiefSamples.workProjectID])
    #expect(PhoneRoot.stages(of: [host], now: a3011_now)[PhoneStageChip.key(recordID: "home", workspaceID: ChiefSamples.workspaceID)] == nil)
}

// MARK: - The strip

@MainActor @Test func a3011_eachRowOfTheStripAndItsButtons() {
    let state = ChiefSamples.state()
    let rows = ChiefStripRow.thread(state, threadID: ChiefSamples.threadID, nowMs: ChiefSamples.nowMs)
    #expect(rows.map(\.id) == [
        ChiefSamples.heldActionID, ChiefSamples.draftActionID, ChiefSamples.failedActionID, ChiefSamples.proposedPlanID, ChiefSamples.changedPlanID,
    ])
    // Held: where it goes, the first line of its text, and the hold.
    #expect(rows[0].place == "→ Bastion / beijing / Fix the login" && rows[0].shortPlace == "→ beijing / Fix the login")
    #expect(rows[0].line == "Run the login tests again and paste what fails.")
    guard case .held(let createdMs, let runsAtMs) = rows[0].kind else {
        Issue.record("the first row is not held")
        return
    }
    #expect(runsAtMs - createdMs == UInt64(Limits.chiefUndoWait * 1000))
    // Draft: its whole text is what Edit puts in the box.
    #expect(rows[1].kind == .draft && rows[1].place == "Draft → Bastion / tokyo / Billing page" && rows[1].text.hasPrefix("The owner wants"))
    // Failed: its problem, for a minute.
    #expect(rows[2].kind == .failed(problem: "The workspace lisbon is archived.", endedMs: ChiefSamples.nowMs - 20_000))
    #expect(rows[2].place == "New chat → fitfight / lisbon")
    let later = Date(timeIntervalSince1970: Double(ChiefSamples.nowMs + 41_000) / 1000)
    #expect(!ChiefStripRow.shown(rows, at: later).contains { $0.id == ChiefSamples.failedActionID })
    #expect(!ChiefStripRow.thread(state, threadID: ChiefSamples.threadID, nowMs: ChiefSamples.nowMs + 41_000).contains { $0.isPlan == false && $0.id == ChiefSamples.failedActionID })
    // Plans: their word and their cost line, and Open.
    #expect(rows[3].kind == .plan(PlanWord(ChiefStripRow.waitsForStart, .needsYou)) && rows[3].line == "3 workspaces, 1 at once, 3 PRs. 3 tasks.")
    #expect(rows[4].kind == .plan(PlanWord(PlanWords.changedLine, .needsYou)))
    // The other thread holds the plan that runs.
    #expect(ChiefStripRow.thread(state, threadID: ChiefSamples.planThreadID, nowMs: ChiefSamples.nowMs).map(\.kind) == [.plan(PlanWord("Running", .working))])

    // The buttons and what they send.
    #expect([ChiefStripButton.undo, .send, .edit, .drop, .open].map(\.title) == ["Undo", "Send", "Edit", "Drop", "Open"])
    #expect([ChiefStripButton.undo, .send, .edit, .drop, .open].map(\.decision) == [.undo, .send, nil, .drop, nil])
    #expect(ChiefPhoneID.button(.undo, ChiefSamples.heldActionID) == "chief.strip.act-held.undo")
    // A tap target of at least 44 points: the buttons are drawn 32 high and take the rest under the finger.
    #expect(PhoneTheme.ChiefStrip.buttonHeight < PhoneTheme.Metric.tap && PhoneTheme.Metric.tap == 44)
}

@MainActor @Test func a3011_theRingIsReadFromTheClock() {
    let created = ChiefSamples.nowMs - 2_000
    let runs = created + 5_000
    func at(_ ms: UInt64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }
    let now = ChiefStripRow.left(createdMs: created, runsAtMs: runs, at: at(ChiefSamples.nowMs))
    #expect(abs(now.share - 0.6) < 0.001 && now.seconds == 3)
    // Back from the background 2.5 s later: the ring is where the clock says, at once.
    let back = ChiefStripRow.left(createdMs: created, runsAtMs: runs, at: at(ChiefSamples.nowMs + 2_500))
    #expect(abs(back.share - 0.1) < 0.001 && back.seconds == 1)
    // The hold is over: nothing is left, and Undo would come too late.
    #expect(ChiefStripRow.left(createdMs: created, runsAtMs: runs, at: at(runs + 10)) == (0, 0))
}

@MainActor @Test func a3011_aDecisionGoesOnceOnADoubleTap() {
    var composer = ChatComposer()
    let first = composer.beginDecision("a", .undo)
    let second = composer.beginDecision("a", .undo)
    #expect(first && !second, "a second tap while the first is on its way sends nothing")
    #expect(composer.stripState("a") == .sending(.undo))
    composer.endDecision("a", .undo, failure: "This action does not wait for that any more")
    #expect(composer.stripState("a") == .failed(.undo, "This action does not wait for that any more"))
    #expect(ChiefStripRowState.failedLine(.undo, "it ran") == "Not undone: it ran.")
    // After a failure the row takes a decision again; after the host took one, never.
    let again = composer.beginDecision("a", .undo)
    #expect(again)
    composer.endDecision("a", .undo, failure: nil)
    let afterDone = composer.beginDecision("a", .undo)
    #expect(composer.stripState("a") == .done(.undo) && !afterDone)
    #expect(ChiefStripRowState.doneWord(.undo) == "Undone" && ChiefStripRowState.doneWord(.send) == "Sent")
    // The row left the strip: what was kept of it goes.
    composer.stripChanged([])
    #expect(composer.stripState("a") == .idle)
}

@MainActor @Test func a3011_aDraftIsEditedThenSentWithTheOwnersText() throws {
    let row = try #require(ChiefStripRow.thread(ChiefSamples.state(), threadID: ChiefSamples.threadID, nowMs: ChiefSamples.nowMs).first { $0.kind == .draft })
    var composer = ChatComposer()
    composer.edit("half a thought", chat: "c")
    composer.beginEdit(row, chat: "c")
    // Edit puts the draft's text in the box, in place of what was there.
    #expect(composer.text(of: "c") == row.text && composer.editingDraft(chat: "c")?.actionID == row.id)
    // Sent as Chief wrote it: no text of the owner, so the prompt stays Chief's.
    #expect(composer.draftSend(chat: "c")?.actionID == row.id && composer.draftSend(chat: "c")?.text == nil)
    composer.edit("Show the totals in euros, rounded to the cent.", chat: "c")
    #expect(composer.draftSend(chat: "c")?.text == "Show the totals in euros, rounded to the cent.")
    composer.edit("   ", chat: "c")
    #expect(composer.draftSend(chat: "c") == nil, "an empty box sends nothing")
    // A change of chat ends the edit; the draft stays in the strip, and the box of the other chat is its own.
    composer.edit("Euros.", chat: "c")
    composer.endEdit(chat: "c", clear: true)
    #expect(composer.editingDraft(chat: "c") == nil && composer.text(of: "c").isEmpty && composer.draftSend(chat: "c") == nil)
    // A draft that left the strip (the Mac sent it) ends its edit; the owner's text stays his.
    composer.beginEdit(row, chat: "d")
    composer.edit("Mine now.", chat: "d")
    composer.stripChanged([])
    #expect(composer.editingDraft(chat: "d") == nil && composer.text(of: "d") == "Mine now.")
}

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3011_undoSendAndDropReachTheHost() async throws {
    let (model, temp) = try await a3011_model(chief: true)
    defer { temp.remove() }
    #expect(model.hosts.first?.work.chief.actions.count == 2)
    let actions = PhoneRoot.chiefThreadActions(of: model, recordID: FixtureHost.recordID, back: {}, openPlan: { _ in })
    try await actions.decide(ChiefSamples.draftActionID, .send, "Show the totals in euros, rounded to the cent.")
    try await actions.decide(ChiefSamples.heldActionID, .undo, nil)
    await phoneEventually("both left the strip") { model.hosts.first?.work.chief.actions.isEmpty == true }
    // The host refuses a second answer, in its own words.
    await #expect(throws: PhoneCreateError(message: "This action does not wait for that any more.")) {
        try await actions.decide(ChiefSamples.draftActionID, .drop, nil)
    }
    await model.stop()
}
#endif

// MARK: - Who wrote a prompt

@MainActor @Test func a3011_aPromptOfEachAuthor() {
    func entry(_ id: String, _ author: PromptAuthor, _ text: String) -> ChatEntry {
        var item = BNItem()
        item.itemID = id
        item.kind = .userMessage
        var block = BNPromptBlock()
        block.text = text
        item.blocks = [block]
        var entry = ChatEntry(id: id, turnID: "t-\(id)", tsMs: ChiefSamples.nowMs, body: .item(item))
        entry.author = author
        return entry
    }
    let wake = "From Bastion, not from the owner:\n\n→ a: the turn ended.\n→ b: the turn failed.\n→ c: the stage became In review."
    let voice =
        "From the owner, by voice. His own words, as the ears heard them:\n\n```\nTry the login again.\n```\n\n\(PhoneAuthored.voiceReading)\n\n```\nRetry the login tests.\n```"
    var state = ChatState()
    state.chat.chatID = "chat"
    state.entries = [
        entry("p-owner", .owner, "Is the PR green?"),
        entry("p-chief", .chief, "From Chief, the owner's main agent, for the owner:\n\nRun the tests again."),
        entry("p-bastion", .bastion, wake),
        entry("p-cli", .cli, "From the bastion command line, not from the app:\n\nRun the billing tests."),
        entry("p-agent", .agent, "From Chief, the owner's main agent, for the owner:\n\nRead the files."),
        entry("p-voice", .voice, voice),
    ]
    func blocks(thread: Bool) -> [PhoneBlock] {
        let rows = ChatRows.make(state, timeZone: a3011_utc, locale: a3011_posix)
        return PhoneRoot.chatBlocks(rows, state: state, chatID: "chat", machine: .home, answers: [:], failed: [], thread: thread).map(\.block)
    }
    let drawn = blocks(thread: true)
    #expect(drawn.count == 6)
    guard case .owner(_, let owner) = drawn[0] else {
        Issue.record("the owner's prompt is his bubble")
        return
    }
    #expect(owner == "Is the PR green?")
    let authored = drawn.dropFirst().compactMap { if case .authored(let prompt) = $0 { prompt } else { nil } }
    #expect(authored.map(\.author) == [.chief, .bastion, .cli, .agent, .voice])
    #expect(authored.map(\.author.name) == ["Chief", "Bastion", "Command line", "An agent", "By voice"])
    // The engine's first line is not drawn; an agent's text is kept whole, whatever it starts with.
    #expect(authored[0].text == "Run the tests again." && authored[2].text == "Run the billing tests.")
    #expect(authored[3].text.hasPrefix("From Chief"))
    // A wake in a thread is folded to its first event, with the count of the others.
    #expect(authored[1].events == ["→ a: the turn ended.", "→ b: the turn failed.", "→ c: the stage became In review."])
    #expect(AuthoredMessage.more(2) == "2 more events" && AuthoredMessage.more(1) == "1 more event")
    // A voice message keeps its lines, dimmed as the heads of its two parts.
    #expect(authored[4].parts == [
        PhoneAuthored.Part(head: PromptAuthor.voice.firstLine, text: "Try the login again."),
        PhoneAuthored.Part(head: PhoneAuthored.voiceReading, text: "Retry the login tests."),
    ])
    // In a chat of a workspace, a prompt of Bastion is not a wake: it is drawn whole.
    let plain = blocks(thread: false)
    if case .authored(let bastion) = plain[2] {
        #expect(bastion.events.isEmpty && bastion.text.hasPrefix("→ a"))
    } else {
        Issue.record("Bastion's prompt is authored")
    }
    // Each author has its sign; Chief has its mark.
    #expect([PromptAuthor.bastion, .cli, .agent, .voice].map(AuthorName.symbol) == ["gearshape.fill", "terminal", "cpu", "waveform"])
}

// MARK: - The level

@MainActor @Test func a3011_theLevelChipAndItsMenuAreNotInAThread() throws {
    let host = try a3011_host(level: .chiefSteers)
    let work = host.work
    let steered = try #require(work.workspaces.first { $0.workspaceID == ChiefSamples.steeredWorkspaceID })
    #expect(PhoneRoot.levelChip(of: steered, in: work) == .chiefSteers)
    // Not in Chief's own workspace, not for a plain folder.
    let chief = try #require(work.workspaces.first { $0.workspaceID == ChiefSamples.workspaceID })
    let notes = try #require(work.workspaces.first { $0.workspaceID == "ws-notes" })
    #expect(PhoneRoot.levelChip(of: chief, in: work) == nil && PhoneRoot.levelChip(of: notes, in: work) == nil)
    // A level this build does not know reads as "You steer".
    var unknown = steered
    unknown.level = .UNRECOGNIZED(9)
    #expect(PhoneRoot.levelChip(of: unknown, in: work) == .youSteer)

    // The menu: the three levels with their meaning; at "Chief steers", Take back first.
    let steers = LevelSheetValues(workspace: "beijing", level: .chiefSteers)
    #expect(steers.rows == [.takeBack, .level(.youSteer), .level(.chiefDrafts), .level(.chiefSteers)])
    #expect(steers.rows.map(\.target) == [.youSteer, .youSteer, .chiefDrafts, .chiefSteers])
    #expect(LevelSheetValues(workspace: "beijing", level: .chiefDrafts).rows == WorkspaceLevels.all.map(LevelSheetRow.level))
    #expect(steers.rows.map(\.id) == [ChiefPhoneID.takeBack, "level.you-steer", "level.chief-drafts", "level.chief-steers"])
}

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3011_aPickOfTheMenuSetsTheLevel() async throws {
    let (model, temp) = try await a3011_model(chief: true)
    defer { temp.remove() }
    let workspaceID = PhoneSample.chatWorkspace.id
    model.watchChat(try #require(model.hosts.first?.work.chats(ofWorkspace: workspaceID).first?.chatID), on: FixtureHost.recordID)
    await phoneEventually("the chat") { PhoneRoot.chatValues(of: model, recordID: FixtureHost.recordID, workspaceID: workspaceID) != nil }
    #expect(PhoneRoot.chatValues(of: model, recordID: FixtureHost.recordID, workspaceID: workspaceID)?.level == .youSteer)
    let actions = PhoneRoot.chatActions(of: model, recordID: FixtureHost.recordID, workspaceID: workspaceID, back: {}, openTerminal: {})
    try await actions.setLevel(.chiefDrafts)
    await phoneEventually("the chip says Chief drafts") {
        PhoneRoot.chatValues(of: model, recordID: FixtureHost.recordID, workspaceID: workspaceID)?.level == .chiefDrafts
    }
    // The row of the workspace has the outlined mark now.
    let row = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).workspaces.first { $0.id == workspaceID }
    #expect(row?.level == .chiefDrafts)
    // Chief's own workspace is refused, in the host's words.
    try await model.openChief(on: FixtureHost.recordID)
    await #expect(throws: PhoneCreateError(message: "This is Chief's own project.")) {
        try await model.setLevel(.chiefSteers, ofWorkspace: ChiefSamples.workspaceID, on: FixtureHost.recordID)
    }
    await model.stop()
}
#endif

@MainActor @Test func a3011_theMarkOnTheRowOfAWorkspace() throws {
    for (level, shows) in [(BNWorkspaceLevel.youSteer, false), (.chiefDrafts, true), (.chiefSteers, true)] {
        let values = PhoneRoot.workspacesValues(hosts: [try a3011_host(level: level)], facts: [:], notificationsOff: false, now: a3011_now)
        let row = try #require(values.workspaces.first { $0.id == ChiefSamples.steeredWorkspaceID })
        #expect(row.level == level && WorkspaceLevels.showsMark(row.level) == shows)
        // VoiceOver says the level where Chief does something.
        #expect(row.spoken(host: .home).contains(WorkspaceLevels.name(level)) == shows)
    }
    // The sample list shows both marks: filled where Chief steers, outlined where it drafts.
    #expect(PhoneSample.workspaces.filter { WorkspaceLevels.showsMark($0.level) }.map(\.level) == [.chiefDrafts, .chiefSteers])
}
