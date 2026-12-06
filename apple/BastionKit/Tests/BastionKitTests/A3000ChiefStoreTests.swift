import Foundation
import Testing

@testable import BastionKit

// Tests of card A3000: the fold of the snapshot fields and the events of
// part 30 (CONTRACTS-30.md 2.1, 2.3 and 10.1 point 1), on messages made by
// hand.

// MARK: - Messages by hand

private func reset(_ snapshot: BNHostSnapshot) -> BNHostMessage {
    var message = BNHostMessage()
    message.resumeReset.epoch = 1
    message.resumeReset.host.snapshot = snapshot
    return message
}

private func event(_ body: BNHostEvent.OneOf_Event, seq: UInt64 = 1) -> BNHostMessage {
    var message = BNHostMessage()
    message.hostEvent.seq = seq
    message.hostEvent.event = body
    return message
}

private func action(_ id: String, _ state: BNChiefActionState, createdMs: UInt64 = 10, endedMs: UInt64 = 0, thread: String = "t") -> BNChiefAction {
    var action = BNChiefAction()
    action.actionID = id
    action.threadID = thread
    action.kind = .send
    action.state = state
    action.createdMs = createdMs
    action.endedMs = endedMs
    return action
}

private func item(_ id: String, createdMs: UInt64 = 10, answeredMs: UInt64 = 0) -> BNChiefItem {
    var item = BNChiefItem()
    item.itemID = id
    item.kind = .question
    item.createdMs = createdMs
    item.answeredMs = answeredMs
    return item
}

private func plan(_ id: String, _ state: BNPlanState, createdMs: UInt64 = 10, thread: String = "t") -> BNPlan {
    var plan = BNPlan()
    plan.planID = id
    plan.threadID = thread
    plan.state = state
    plan.createdMs = createdMs
    return plan
}

private func project(_ id: String, chief: Bool = false) -> BNProject {
    var project = BNProject()
    project.projectID = id
    project.name = chief ? "Chief" : id
    project.kind = chief ? .folder : .git
    project.chief = chief
    return project
}

private func workspace(_ id: String, project: String, level: BNWorkspaceLevel = .unspecified, thread: String = "") -> BNWorkspace {
    var workspace = BNWorkspace()
    workspace.workspaceID = id
    workspace.projectID = project
    workspace.state = .ready
    workspace.level = level
    workspace.chiefThreadID = thread
    return workspace
}

private func chat(_ id: String, workspace: String, activeMs: UInt64 = 1) -> BNChat {
    var chat = BNChat()
    chat.chatID = id
    chat.workspaceID = workspace
    chat.activeMs = activeMs
    return chat
}

// MARK: - The snapshot

@Test func a3000_theSnapshotGivesTheHomeAndTheThreeOpenSets() {
    var snapshot = BNHostSnapshot()
    snapshot.chief.projectID = "p-chief"
    snapshot.chief.workspaceID = "ws-chief"
    snapshot.chiefActions = [action("b", .draft, createdMs: 20), action("a", .held, createdMs: 20), action("c", .held, createdMs: 5)]
    snapshot.chiefItems = [item("j", createdMs: 9), item("i", createdMs: 3)]
    snapshot.plans = [plan("old", .running, createdMs: 1), plan("new", .proposed, createdMs: 7)]

    var work = WorkState()
    #expect(WorkStore.reduce(&work, reset(snapshot)))
    #expect(work.chief.home?.projectID == "p-chief" && work.chief.home?.workspaceID == "ws-chief")
    // Oldest first, then by the ID.
    #expect(work.chief.actions.map(\.actionID) == ["c", "a", "b"])
    #expect(work.chief.items.map(\.itemID) == ["i", "j"])
    // Newest first.
    #expect(work.chief.plans.map(\.planID) == ["new", "old"])
    #expect(work.chief.failed.isEmpty)
}

@Test func a3000_aSnapshotWithNoChiefGivesAnEmptyStateAndNoHome() {
    var work = WorkState()
    work.chief = ChiefSamples.state()
    WorkStore.reduce(&work, reset(BNHostSnapshot()))
    #expect(work.chief == ChiefState())
    #expect(work.chief.home == nil && work.chiefProject == nil && work.chiefThreads.isEmpty)
}

@Test func a3000_aSnapshotKeepsOnlyWhatIsOpen() {
    // A host sends only the open ones (2.3). The app does not trust that.
    var snapshot = BNHostSnapshot()
    snapshot.chiefActions = [action("held", .held), action("done", .done), action("failed", .failed), action("undone", .undone), action("none", .unspecified)]
    snapshot.chiefItems = [item("open"), item("answered", answeredMs: 5)]
    snapshot.plans = [plan("proposed", .proposed), plan("done", .done), plan("stopped", .stopped), plan("none", .unspecified)]
    let state = ChiefState(snapshot: snapshot)
    #expect(state.actions.map(\.actionID) == ["held"])
    #expect(state.items.map(\.itemID) == ["open"])
    #expect(state.plans.map(\.planID) == ["proposed"])
}

@Test func a3000_aNewSnapshotReplacesWhatWasHeldAndEmptiesTheFailedActions() {
    var work = WorkState()
    var first = BNHostSnapshot()
    first.chiefActions = [action("a", .held)]
    WorkStore.reduce(&work, reset(first))
    WorkStore.reduce(&work, event(.chiefActionUpserted(action("f", .failed, endedMs: 50))))
    #expect(work.chief.failed.map(\.actionID) == ["f"])

    var second = BNHostSnapshot()
    second.chiefItems = [item("i")]
    WorkStore.reduce(&work, reset(second))
    #expect(work.chief.actions.isEmpty && work.chief.failed.isEmpty)
    #expect(work.chief.items.map(\.itemID) == ["i"])
}

// MARK: - The level, the thread and Chief's project

@Test func a3000_aWorkspaceCarriesItsLevelAndItsThreadAndAProjectItsChief() {
    var snapshot = BNHostSnapshot()
    snapshot.projects = [project("p-chief", chief: true), project("p-app")]
    snapshot.workspaces = [
        workspace("ws-chief", project: "p-chief", level: .youSteer),
        workspace("ws-a", project: "p-app", level: .chiefSteers, thread: "thread-1"),
        workspace("ws-b", project: "p-app", level: .chiefDrafts),
        workspace("ws-c", project: "p-app"),
    ]
    snapshot.chats = [chat("thread-1", workspace: "ws-chief", activeMs: 5), chat("thread-2", workspace: "ws-chief", activeMs: 9), chat("c", workspace: "ws-a")]
    var work = WorkState()
    WorkStore.reduce(&work, reset(snapshot))

    #expect(work.level(ofWorkspace: "ws-a") == .chiefSteers)
    #expect(work.level(ofWorkspace: "ws-b") == .chiefDrafts)
    // UNSPECIFIED is read as "You steer", and so is a workspace that is not there.
    #expect(work.level(ofWorkspace: "ws-c") == .youSteer && work.level(ofWorkspace: "gone") == .youSteer)
    #expect(work.workspaces.first { $0.workspaceID == "ws-a" }?.chiefThreadID == "thread-1")
    #expect(work.chiefProject?.projectID == "p-chief")
    // The snapshot named no home: the lists tell it.
    #expect(work.chief.home?.projectID == "p-chief" && work.chief.home?.workspaceID == "ws-chief")
    #expect(work.isChiefWorkspace("ws-chief") && !work.isChiefWorkspace("ws-a"))
    // Newest first, as `chats`.
    #expect(work.chiefThreads.map(\.chatID) == ["thread-2", "thread-1"])
    #expect(work.isChiefThread("thread-1") && !work.isChiefThread("c") && !work.isChiefThread("gone"))

    // A level that changes comes with its workspace.
    WorkStore.reduce(&work, event(.workspaceUpserted(workspace("ws-c", project: "p-app", level: .chiefSteers, thread: "thread-2"))))
    #expect(work.level(ofWorkspace: "ws-c") == .chiefSteers)
    #expect(work.workspaces.first { $0.workspaceID == "ws-c" }?.chiefThreadID == "thread-2")
}

@Test func a3000_theHomeComesWithTheProjectAndTheWorkspaceThatOpenChiefMade() {
    var work = WorkState()
    WorkStore.reduce(&work, reset(BNHostSnapshot()))
    // The project alone is no home yet: it has no workspace.
    WorkStore.reduce(&work, event(.projectUpserted(project("p-chief", chief: true))))
    #expect(work.chief.home == nil)
    #expect(work.chiefProject?.projectID == "p-chief")
    WorkStore.reduce(&work, event(.workspaceUpserted(workspace("ws-chief", project: "p-chief"))))
    #expect(work.chief.home?.projectID == "p-chief" && work.chief.home?.workspaceID == "ws-chief")
    // A project that is not Chief's makes none.
    var other = WorkState()
    WorkStore.reduce(&other, event(.projectUpserted(project("p-app"))))
    WorkStore.reduce(&other, event(.workspaceUpserted(workspace("ws-a", project: "p-app"))))
    #expect(other.chief.home == nil && !other.isChiefWorkspace("ws-a"))
    // Its project removed: no home.
    var removed = BNRemoved()
    removed.id = "p-chief"
    WorkStore.reduce(&work, event(.projectRemoved(removed)))
    #expect(work.chief.home == nil)
}

// MARK: - The three events

@Test func a3000_anActionIsUpsertedAndLeavesWhenItIsNoLongerHeldOrADraft() {
    var work = WorkState()
    #expect(WorkStore.reduce(&work, event(.chiefActionUpserted(action("a", .held, createdMs: 30)))))
    WorkStore.reduce(&work, event(.chiefActionUpserted(action("b", .draft, createdMs: 20))))
    #expect(work.chief.actions.map(\.actionID) == ["b", "a"])

    // The same ID again: in place, with its new state.
    var changed = action("b", .draft, createdMs: 20)
    changed.text = "new words"
    WorkStore.reduce(&work, event(.chiefActionUpserted(changed)))
    #expect(work.chief.actions.count == 2 && work.chief.action("b")?.text == "new words")

    // Each state that is not open takes the action out, once.
    for state in [BNChiefActionState.done, .undone, .dropped, .unspecified, .UNRECOGNIZED(9)] {
        var held = WorkState()
        WorkStore.reduce(&held, event(.chiefActionUpserted(action("a", .held))))
        #expect(WorkStore.reduce(&held, event(.chiefActionUpserted(action("a", state)))), "\(state)")
        #expect(held.chief.actions.isEmpty && held.chief.failed.isEmpty, "\(state)")
        // To leave what is not there is no error, and no change.
        #expect(!WorkStore.reduce(&held, event(.chiefActionUpserted(action("a", state)))), "\(state)")
    }
}

@Test func a3000_aFailedActionLeavesTheOpenSetAndIsKeptForTheStrip() {
    var state = ChiefState()
    state.fold(action("a", .held, thread: "t1"))
    state.fold(action("a", .failed, endedMs: 100_000, thread: "t1"))
    #expect(state.actions.isEmpty)
    #expect(state.failed.map(\.actionID) == ["a"])
    // Shown for `chiefFailedShown` after it ended, on the host's clock, in its own thread.
    let shown = UInt64(Limits.chiefFailedShown * 1000)
    #expect(state.failed(ofThread: "t1", nowMs: 100_000 + shown - 1).map(\.actionID) == ["a"])
    #expect(state.failed(ofThread: "t1", nowMs: 100_000 + shown).isEmpty)
    #expect(state.failed(ofThread: "t2", nowMs: 100_001).isEmpty)

    // A newer failure drops the ones that ended too long before it; one of the last minute stays.
    state.fold(action("b", .failed, endedMs: 100_000 + shown - 1, thread: "t1"))
    #expect(state.failed.map(\.actionID) == ["a", "b"])
    state.fold(action("c", .failed, endedMs: 100_000 + shown + 1, thread: "t1"))
    #expect(state.failed.map(\.actionID) == ["b", "c"])
    // The same action again is not there twice.
    state.fold(action("c", .failed, endedMs: 100_000 + shown + 1, thread: "t1"))
    #expect(state.failed.map(\.actionID) == ["b", "c"])
}

@Test func a3000_anItemIsUpsertedAndLeavesWhenItIsAnswered() {
    var work = WorkState()
    WorkStore.reduce(&work, event(.chiefItemUpserted(item("late", createdMs: 9))))
    WorkStore.reduce(&work, event(.chiefItemUpserted(item("early", createdMs: 2))))
    #expect(work.chief.items.map(\.itemID) == ["early", "late"])
    var body = item("late", createdMs: 9)
    body.body = "a second report replaces the first"
    WorkStore.reduce(&work, event(.chiefItemUpserted(body)))
    #expect(work.chief.items.count == 2 && work.chief.item("late")?.body == "a second report replaces the first")

    #expect(WorkStore.reduce(&work, event(.chiefItemUpserted(item("early", createdMs: 2, answeredMs: 77)))))
    #expect(work.chief.items.map(\.itemID) == ["late"] && work.chief.item("early") == nil)
    #expect(!WorkStore.reduce(&work, event(.chiefItemUpserted(item("early", createdMs: 2, answeredMs: 77)))))
}

@Test func a3000_aPlanIsUpsertedAndLeavesWhenItIsDoneOrStopped() {
    var work = WorkState()
    WorkStore.reduce(&work, event(.planUpserted(plan("a", .proposed, createdMs: 1))))
    WorkStore.reduce(&work, event(.planUpserted(plan("b", .running, createdMs: 5))))
    #expect(work.chief.plans.map(\.planID) == ["b", "a"])
    // The yes: the same plan, now running.
    WorkStore.reduce(&work, event(.planUpserted(plan("a", .running, createdMs: 1))))
    #expect(work.chief.plans.count == 2 && work.chief.plan("a")?.state == .running)

    for state in [BNPlanState.done, .stopped, .unspecified, .UNRECOGNIZED(9)] {
        var held = WorkState()
        WorkStore.reduce(&held, event(.planUpserted(plan("a", .running))))
        #expect(WorkStore.reduce(&held, event(.planUpserted(plan("a", state)))), "\(state)")
        #expect(held.chief.plans.isEmpty && held.chief.plan("a") == nil, "\(state)")
    }
}

@Test func a3000_theEventsOfChiefChangeNoTerminalAndKeepTheirPlaceInTheStream() {
    var host = HostState()
    var first = BNHostMessage()
    first.resumeReset.epoch = 1
    first.resumeReset.host.seq = 4
    #expect(HostStore.reduce(&host, first) == .none)
    let before = host.terminals
    for (index, body) in [BNHostEvent.OneOf_Event.chiefActionUpserted(action("a", .held)), .chiefItemUpserted(item("i")), .planUpserted(plan("p", .running))].enumerated() {
        #expect(HostStore.reduce(&host, event(body, seq: 5 + UInt64(index))) == .none)
    }
    #expect(host.seq == 7 && host.terminals == before)
    // One that is missing is a gap, as for every event.
    #expect(HostStore.reduce(&host, event(.planUpserted(plan("p", .done)), seq: 9)) == .subscribeAgain)
}

// MARK: - What the screens read

@Test func a3000_theStripOfAThreadAndTheCountOfChiefsRow() {
    var state = ChiefState()
    state.fold(action("held-1", .held, createdMs: 1, thread: "t1"))
    state.fold(action("draft-1", .draft, createdMs: 2, thread: "t1"))
    state.fold(action("draft-2", .draft, createdMs: 3, thread: "t2"))
    state.fold(item("i1"))
    state.fold(item("i2"))
    state.fold(plan("p1", .running, thread: "t1"))
    state.fold(plan("p2", .proposed, thread: "t2"))

    #expect(state.held(ofThread: "t1").map(\.actionID) == ["held-1"] && state.held(ofThread: "t2").isEmpty)
    #expect(state.drafts(ofThread: "t1").map(\.actionID) == ["draft-1"])
    #expect(state.drafts.map(\.actionID) == ["draft-1", "draft-2"])
    #expect(state.plans(ofThread: "t1").map(\.planID) == ["p1"] && state.plans(ofThread: "none").isEmpty)
    // The open items and the drafts: a held action is not counted.
    #expect(state.count == 4)
    #expect(ChiefState().count == 0)
}

@Test func a3000_aDraftWaitsAboveItsChatOnlyAtChiefDrafts() {
    func work(_ level: BNWorkspaceLevel) -> WorkState {
        var work = WorkState()
        work.workspaces = [workspace("ws", project: "p", level: level)]
        work.chats = [chat("c", workspace: "ws"), chat("other", workspace: "ws")]
        var draft = action("d", .draft)
        draft.chatID = "c"
        var held = action("h", .held)
        held.chatID = "c"
        work.chief.fold(draft)
        work.chief.fold(held)
        return work
    }
    #expect(work(.chiefDrafts).chiefDrafts(forChat: "c").map(\.actionID) == ["d"])
    #expect(work(.chiefDrafts).chiefDrafts(forChat: "other").isEmpty)
    // At "You steer" a draft shows only in Chief's thread; at "Chief steers" the contract names no strip for it.
    #expect(work(.youSteer).chiefDrafts(forChat: "c").isEmpty)
    #expect(work(.unspecified).chiefDrafts(forChat: "c").isEmpty)
    #expect(work(.chiefSteers).chiefDrafts(forChat: "c").isEmpty)
    #expect(work(.chiefDrafts).chiefDrafts(forChat: "gone").isEmpty)
}

// MARK: - The author of a prompt in the rows of a chat

private func agentEvent(_ seq: UInt64, turn: String = "t1", item: String = "", _ body: BNAgentEvent.OneOf_Body) -> BNAgentEvent {
    var event = BNAgentEvent()
    event.seq = seq
    event.tsMs = 1_000 + seq
    event.turnID = turn
    event.itemID = item
    event.body = body
    return event
}

private func block(_ text: String) -> BNPromptBlock {
    var block = BNPromptBlock()
    block.text = text
    return block
}

private func prompt(_ seq: UInt64, _ id: String, _ state: BNPromptState, author: String = "", text: String = "") -> BNAgentEvent {
    var body = BNPromptEvent()
    body.promptID = id
    body.state = state
    body.author = author
    if !text.isEmpty { body.blocks = [block(text)] }
    return agentEvent(seq, .prompt(body))
}

private func message(_ seq: UInt64, _ promptID: String, _ text: String, turn: String = "t1") -> BNAgentEvent {
    var item = BNItem()
    item.itemID = "prompt-\(promptID)"
    item.kind = .userMessage
    item.blocks = [block(text)]
    var body = BNItemCompleted()
    body.item = item
    return agentEvent(seq, turn: turn, item: item.itemID, .itemCompleted(body))
}

private let chiefText = "From Chief, the owner's main agent, for the owner:\n\nRun the login tests again."
private let wakeText = "From Bastion, not from the owner:\n\n→ Bastion / beijing / Fix the login: the turn ended"

@Test func a3000_theRowOfAPromptHasTheAuthorOfItsPromptEvents() {
    var state = ChatState()
    // Chief's message: accepted, then delivered with its turn, then its message.
    ChatStore.apply(&state, prompt(1, "p1", .accepted, author: "chief", text: chiefText))
    #expect(state.queue.map(\.author) == [.chief])
    #expect(state.queue.first.map { $0.author.blocks($0.blocks) } == [block("Run the login tests again.")])
    ChatStore.apply(&state, prompt(2, "p1", .delivered))
    ChatStore.apply(&state, message(3, "p1", chiefText))
    // A wake of the engine, whose two events both say the author.
    ChatStore.apply(&state, prompt(4, "p2", .accepted, author: "bastion", text: wakeText))
    ChatStore.apply(&state, prompt(5, "p2", .delivered, author: "bastion"))
    ChatStore.apply(&state, message(6, "p2", wakeText, turn: "t2"))
    // The owner's own, and one whose author this build does not know.
    ChatStore.apply(&state, prompt(7, "p3", .accepted, text: "And mine"))
    ChatStore.apply(&state, prompt(8, "p3", .delivered))
    ChatStore.apply(&state, message(9, "p3", "And mine", turn: "t3"))
    ChatStore.apply(&state, prompt(10, "p4", .accepted, author: "someone-new", text: "From a newer host"))
    ChatStore.apply(&state, message(11, "p4", "From a newer host", turn: "t4"))

    #expect(state.queue.map(\.id) == ["p4"], "p4 was never delivered")
    // An author that this build does not know keeps its word: it is never the owner.
    #expect(state.queue.map(\.author) == [.other("someone-new")])
    #expect(state.entries.map(\.id) == ["prompt-p1", "prompt-p2", "prompt-p3", "prompt-p4"])
    #expect(state.entries.map(\.author) == [.chief, .bastion, .owner, .other("someone-new")])
}

@Test func a3000_theRowsOfThePromptsOfTheCommandLineAndOfAnAgent() throws {
    let cliText = "From the bastion command line, not from the app:\n\nRun the tests of beijing."
    var state = ChatState()
    ChatStore.apply(&state, prompt(1, "p1", .accepted, author: "cli", text: cliText))
    #expect(state.queue.map(\.author) == [.cli])
    #expect(state.queue.first.map { $0.author.blocks($0.blocks) } == [block("Run the tests of beijing.")])
    ChatStore.apply(&state, prompt(2, "p1", .delivered, author: "cli"))
    ChatStore.apply(&state, message(3, "p1", cliText))
    // A prompt of `run_agent` has no first line: its text is shown whole, also one that starts with a line of 5.2.
    ChatStore.apply(&state, prompt(4, "p2", .accepted, author: "agent", text: chiefText))
    ChatStore.apply(&state, prompt(5, "p2", .delivered, author: "agent"))
    ChatStore.apply(&state, message(6, "p2", chiefText, turn: "t2"))

    let rows = ChatRows.make(state, timeZone: TimeZone(identifier: "UTC") ?? .gmt, locale: Locale(identifier: "en_US_POSIX"))
    let users = rows.compactMap { row -> UserRow? in if case .user(let user) = row { user } else { nil } }
    try #require(users.count == 2)
    #expect(users.map(\.author) == [.cli, .agent] && users.map(\.author.name) == ["Command line", "An agent"])
    #expect(users[0].blocks == ChatMarkdown.blocks("Run the tests of beijing."))
    #expect(users[1].blocks == ChatMarkdown.blocks(chiefText))
}

@Test func a3000_theAuthorComesAlsoWhenOnlyTheDeliveredEventSaysItOrTheMessageCameFirst() {
    // A reset replays from the turn: the accepted event is older than what the app sees.
    var replayed = ChatState()
    ChatStore.apply(&replayed, prompt(5, "p1", .delivered, author: "chief"))
    ChatStore.apply(&replayed, message(6, "p1", chiefText))
    #expect(replayed.entries.map(\.author) == [.chief])

    // The message is there already when an event names the author.
    var late = ChatState()
    ChatStore.apply(&late, message(1, "p1", chiefText))
    #expect(late.entries.map(\.author) == [.owner])
    ChatStore.apply(&late, prompt(2, "p1", .delivered, author: "chief"))
    #expect(late.entries.map(\.author) == [.chief])

    // A transient event is no stored `prompt` event: it names nobody.
    var transient = ChatState()
    ChatStore.apply(&transient, prompt(0, "p1", .accepted, author: "chief", text: chiefText))
    ChatStore.apply(&transient, message(1, "p1", chiefText))
    #expect(transient.entries.map(\.author) == [.owner])

    // A cancelled prompt gets no message: its author is forgotten.
    var cancelled = ChatState()
    ChatStore.apply(&cancelled, prompt(1, "p1", .accepted, author: "chief", text: chiefText))
    ChatStore.apply(&cancelled, prompt(2, "p1", .cancelled))
    #expect(cancelled.queue.isEmpty && cancelled.promptAuthors.isEmpty)
}

@Test func a3000_anOlderPageBringsTheAuthorOfAMessageThatWasHeld() {
    // The app holds the turn (events 3 and 4); the page before it holds the accepted event.
    var state = ChatState()
    state.lastSeq = 2
    state.oldestSeq = 3
    ChatStore.apply(&state, prompt(3, "p1", .delivered))
    ChatStore.apply(&state, message(4, "p1", chiefText))
    #expect(state.entries.map(\.author) == [.owner])

    #expect(ChatStore.prepend(&state, [prompt(1, "p0", .accepted, text: "The owner's"), prompt(2, "p1", .accepted, author: "chief", text: chiefText)]))
    #expect(state.entries.map(\.id) == ["prompt-p1"])
    #expect(state.entries.map(\.author) == [.chief])

    // The same state as one stream from the first event.
    var whole = ChatState()
    for event in [prompt(1, "p0", .accepted, text: "The owner's"), prompt(2, "p1", .accepted, author: "chief", text: chiefText), prompt(3, "p1", .delivered), message(4, "p1", chiefText)] {
        ChatStore.apply(&whole, event)
    }
    #expect(whole.entries == state.entries)
}

@Test func a3000_theRowOfAVoiceMessageKeepsItsWholeTextWithItsHeadFirst() throws {
    let head = "From the owner, by voice. His own words, as the ears heard them:"
    let text = "\(head)\n\nmerge the login fix\n\nThe voice agent's message:\n\nThe owner wants the login fix merged."
    var state = ChatState()
    ChatStore.apply(&state, prompt(1, "p1", .accepted, author: "voice", text: text))
    #expect(state.queue.map(\.author) == [.voice])
    #expect(state.queue.first.map { $0.author.blocks($0.blocks) } == [block(text)])
    ChatStore.apply(&state, prompt(2, "p1", .delivered, author: "voice"))
    ChatStore.apply(&state, message(3, "p1", text))

    let rows = ChatRows.make(state, timeZone: TimeZone(identifier: "UTC") ?? .gmt, locale: Locale(identifier: "en_US_POSIX"))
    let users = rows.compactMap { row -> UserRow? in if case .user(let user) = row { user } else { nil } }
    try #require(users.count == 1)
    #expect(users[0].author == .voice && users[0].author.name == "By voice")
    // The whole text, the line included: its first block is the head that a view may draw smaller.
    #expect(users[0].blocks == ChatMarkdown.blocks(text))
    #expect(users[0].blocks.first == ChatMarkdown.blocks(head).first)

    // In the queue of a reset it is read from its line, and kept whole.
    var reset = BNSessionReset()
    var queued = BNQueuedPrompt()
    queued.promptID = "p2"
    queued.blocks = [block(text)]
    reset.queue = [queued]
    ChatStore.reset(&state, reset)
    #expect(state.queue.map(\.author) == [.voice] && state.queue.map { $0.author.blocks($0.blocks) } == [[block(text)]])
}

@Test func a3000_aResetForgetsTheAuthorsAndReadsItsQueueFromTheFirstLines() {
    var state = ChatState()
    ChatStore.apply(&state, prompt(1, "p1", .accepted, author: "chief", text: chiefText))
    var reset = BNSessionReset()
    reset.seq = 4
    // The queue of a reset has no author field (CONTRACTS-30.md 14): each prompt is read from its first line.
    reset.queue = [(chiefText, "p1"), (wakeText, "p2"), ("From the bastion command line, not from the app:\n\nRun it.", "p3"), ("Mine", "p4")]
        .map { text, id in
            var queued = BNQueuedPrompt()
            queued.promptID = id
            queued.blocks = [block(text)]
            return queued
        }
    ChatStore.reset(&state, reset)
    #expect(state.promptAuthors.isEmpty)
    #expect(state.queue.map(\.author) == [.chief, .bastion, .cli, .owner])
    #expect(state.queue.map { $0.author.blocks($0.blocks) } == [
        [block("Run the login tests again.")], [block("→ Bastion / beijing / Fix the login: the turn ended")], [block("Run it.")], [block("Mine")],
    ])

    // That reading is the queue's only: the message of a prompt takes the author of its `prompt` events.
    ChatStore.apply(&state, prompt(5, "p4", .delivered))
    ChatStore.apply(&state, message(6, "p4", chiefText))
    #expect(state.entries.map(\.author) == [.owner])
}

@Test func a3000_theRowOfAMessageOfChiefHasItsAuthorAndNoFirstLine() throws {
    var state = ChatState()
    ChatStore.apply(&state, prompt(1, "p1", .accepted, author: "chief", text: chiefText))
    ChatStore.apply(&state, prompt(2, "p1", .delivered))
    ChatStore.apply(&state, message(3, "p1", chiefText))
    ChatStore.apply(&state, prompt(4, "p2", .accepted, author: "bastion", text: wakeText))
    ChatStore.apply(&state, message(5, "p2", wakeText, turn: "t2"))
    // The owner writes the same words: his message is kept whole.
    ChatStore.apply(&state, prompt(6, "p3", .accepted, text: chiefText))
    ChatStore.apply(&state, message(7, "p3", chiefText, turn: "t3"))

    let rows = ChatRows.make(state, timeZone: TimeZone(identifier: "UTC") ?? .gmt, locale: Locale(identifier: "en_US_POSIX"))
    let users = rows.compactMap { row -> UserRow? in if case .user(let user) = row { user } else { nil } }
    try #require(users.count == 3)
    #expect(users.map(\.author) == [.chief, .bastion, .owner])
    #expect(users[0].blocks == ChatMarkdown.blocks("Run the login tests again."))
    #expect(users[1].blocks == ChatMarkdown.blocks("→ Bastion / beijing / Fix the login: the turn ended"))
    #expect(users[2].blocks == ChatMarkdown.blocks(chiefText))
    // A row made by hand, as the tests of today make it, is the owner's.
    #expect(UserRow(id: "prompt-x", gapAbove: .none, time: "", blocks: [], attachments: [], restorePoint: nil).author == .owner)
}
