import Foundation
import Testing

@testable import BastionKit

// Tests of card A3000: the sample of Chief (CONTRACTS-30.md 10.1 point 3)
// and the host of the fixtures, which answers the nine commands of 2.3 as an
// engine would.

private let now = ChiefSamples.nowMs + 1_000

private func result(_ host: inout ChiefSampleHost, _ command: BNCommand.OneOf_Body) -> BNCommandResult.OneOf_Result? {
    host.answer(command, nowMs: now)?.result
}

private func code(_ result: BNCommandResult.OneOf_Result?) -> BNErrorCode? {
    if case .error(let error)? = result { error.code } else { nil }
}

private func decide(_ id: String, _ decision: BNChiefDecisionKind, text: String? = nil) -> BNCommand.OneOf_Body {
    var decide = BNDecideChiefAction()
    decide.actionID = id
    decide.decision = decision
    if let text { decide.text = text }
    return .decideChiefAction(decide)
}

private func answer(_ id: String, choice: String = "", note: String = "") -> BNCommand.OneOf_Body {
    var answer = BNAnswerChiefItem()
    answer.itemID = id
    answer.choiceID = choice
    answer.note = note
    return .answerChiefItem(answer)
}

private func change(_ planID: String, _ change: BNChangePlan.OneOf_Change?) -> BNCommand.OneOf_Body {
    var body = BNChangePlan()
    body.planID = planID
    body.change = change
    return .changePlan(body)
}

private func step(_ lane: String, _ kind: BNPlanStepKind, on: Bool) -> BNChangePlan.OneOf_Change {
    var step = BNPlanStepSwitch()
    step.laneID = lane
    step.kind = kind
    step.on = on
    return .step(step)
}

private func planAnswer(_ number: UInt32, _ text: String) -> BNChangePlan.OneOf_Change {
    var answer = BNPlanAnswer()
    answer.number = number
    answer.answer = text
    return .answer(answer)
}

private func start(_ planID: String) -> BNCommand.OneOf_Body {
    var start = BNStartPlan()
    start.planID = planID
    return .startPlan(start)
}

private func stop(_ planID: String, lane: String = "") -> BNCommand.OneOf_Body {
    var stop = BNStopPlan()
    stop.planID = planID
    stop.laneID = lane
    return .stopPlan(stop)
}

private func level(_ workspaceID: String, _ level: BNWorkspaceLevel) -> BNCommand.OneOf_Body {
    var set = BNSetWorkspaceLevel()
    set.workspaceID = workspaceID
    set.level = level
    return .setWorkspaceLevel(set)
}

private func workspace(_ id: String) -> BNWorkspace {
    var workspace = BNWorkspace()
    workspace.workspaceID = id
    workspace.projectID = "p"
    workspace.state = .ready
    return workspace
}

/// An app that folds the snapshot of a host, and then its events.
private struct App {
    var work = WorkState()
    var seq: UInt64 = 0

    init(_ host: ChiefSampleHost) {
        var snapshot = BNHostSnapshot()
        snapshot.workspaces = host.workspaces
        host.fill(&snapshot)
        var message = BNHostMessage()
        message.resumeReset.host.snapshot = snapshot
        WorkStore.reduce(&work, message)
        fold(host.afterSnapshot)
    }

    mutating func fold(_ events: [BNHostEvent.OneOf_Event]) {
        for event in events {
            seq += 1
            var message = BNHostMessage()
            message.hostEvent.seq = seq
            message.hostEvent.event = event
            WorkStore.reduce(&work, message)
        }
    }
}

// MARK: - The sample

@Test func a3000_theSamplePlanIsTheTenThingsOfTheWalkAndItRuns() {
    let plan = ChiefSamples.plan()
    #expect(plan.planID == ChiefSamples.planID && plan.threadID == ChiefSamples.planThreadID && plan.state == .running)
    #expect(plan.items.map(\.number) == Array(1...10))
    #expect(plan.items.allSatisfy { !$0.said.isEmpty })
    #expect(plan.items.map(\.kind) == [.task, .task, .task, .task, .task, .task, .idea, .questionToChief, .questionForOwner, .task])
    // Queue A, Lane B and Lane C: one workspace and one PR each.
    #expect(plan.lanes.map(\.queue) == [true, false, false])
    #expect(plan.lanes.map { $0.tasks.flatMap(\.items) } == [[1, 2, 3, 10], [4, 5], [6]])
    #expect(plan.lanes.allSatisfy { !$0.workspaceID.isEmpty && !$0.chatID.isEmpty && $0.afterLaneID.isEmpty })
    // Every task item is in exactly one task, and no other item is in one (8.3 rule 2).
    let placed = plan.lanes.flatMap(\.tasks).flatMap(\.items).sorted()
    #expect(placed == plan.items.filter { $0.kind == .task }.map(\.number))
    // 6 is of high risk and was reviewed by Codex; every lane is tested by the owner (8.3 rule 6).
    #expect(plan.lanes[2].tasks[0].highRisk && plan.lanes[2].steps.map(\.kind) == [.review, .ownerTest] && plan.lanes[2].steps[0].agent == "codex")
    #expect(plan.lanes.allSatisfy { $0.steps.last?.kind == .ownerTest })
    // 2 waits for the answer to 9, which is a question for the owner.
    #expect(plan.lanes[0].tasks[1].waitsForItem == 9 && plan.items[8].answer.isEmpty)
    #expect(plan.cost == "3 workspaces, 3 at once, 3 PRs. 7 tasks. 1 waits for your answer.")
}

@Test func a3000_theSamplePlanShowsTheStatesOfAPlanThatRuns() {
    let plan = ChiefSamples.plan()
    #expect(plan.lanes.map(\.state) == [.running, .needsYou, .inReview])
    #expect(Set(plan.lanes.flatMap(\.tasks).map(\.state)) == [.running, .waiting, .done])
    #expect(Set(plan.lanes.flatMap(\.steps).map(\.state)) == [.waiting, .running, .done])
    // Each state it holds has a word, and the lanes show four tones.
    let tones = Set(plan.lanes.map { PlanWords.word($0.state).tone } + plan.lanes.flatMap(\.tasks).map { PlanWords.word($0.state).tone })
    #expect(tones == [.working, .needsYou, .inReview, .quiet, .done])
    // The lane that waits says for what, and the one in review has its PR.
    #expect(plan.lanes[1].waits == "waits for your test" && !plan.lanes[2].pullRequestURL.isEmpty)
    // The proposed plan: nothing has started.
    let proposed = ChiefSamples.proposedPlan()
    #expect(proposed.state == .proposed && proposed.startedMs == 0 && proposed.threadID == ChiefSamples.threadID)
    #expect(proposed.lanes.allSatisfy { $0.state == .waiting && $0.workspaceID.isEmpty && $0.chatID.isEmpty })
    #expect(proposed.lanes.flatMap(\.tasks).allSatisfy { $0.state == .waiting } && proposed.items.allSatisfy { $0.ideaID.isEmpty })
}

@Test func a3000_theThreeSampleActions() throws {
    let actions = Dictionary(ChiefSamples.actions().map { ($0.actionID, $0) }, uniquingKeysWith: { first, _ in first })
    #expect(ChiefSamples.actions().map(\.state) == [.draft, .failed, .held])
    #expect(ChiefSamples.actions().allSatisfy { $0.threadID == ChiefSamples.threadID && !$0.text.isEmpty })
    let held = try #require(actions[ChiefSamples.heldActionID])
    #expect(held.kind == .send && held.chatID == ChiefSamples.steeredChatID)
    // Held for the undo wait, of which 3 s are left at the sample's moment.
    #expect(held.runsAtMs == held.createdMs + UInt64(Limits.chiefUndoWait * 1000))
    #expect(held.runsAtMs == ChiefSamples.nowMs + 3_000)
    let draft = try #require(actions[ChiefSamples.draftActionID])
    #expect(draft.kind == .send && draft.runsAtMs == 0 && draft.endedMs == 0)
    let failed = try #require(actions[ChiefSamples.failedActionID])
    #expect(failed.kind == .startChat && !failed.problem.isEmpty && failed.chatID.isEmpty)
    // Of the last minute, so the strip still shows it.
    #expect(ChiefSamples.state().failed(ofThread: ChiefSamples.threadID, nowMs: ChiefSamples.nowMs).map(\.actionID) == [ChiefSamples.failedActionID])
    // Another moment moves every time with it.
    let moved: [UInt64] = [8_760_000, 8_975_000, 8_998_000]
    #expect(ChiefSamples.actions(nowMs: 9_000_000).map(\.createdMs) == moved)
}

@Test func a3000_theThreeSampleItems() throws {
    let items = ChiefSamples.items()
    #expect(items.map(\.kind) == [.question, .result, .test])
    #expect(items.map(\.itemID) == [ChiefSamples.questionItemID, ChiefSamples.resultItemID, ChiefSamples.testItemID])
    #expect(items.allSatisfy { ChiefState.isOpen($0) && !$0.title.isEmpty && !$0.body.isEmpty })
    // Oldest first.
    #expect(items.map(\.createdMs) == items.map(\.createdMs).sorted())
    #expect(items[0].choices.count == 3)
    // A result: "right" and "wrong", two decisions oldest first, its PR and its cost.
    #expect(items[1].choices.map(\.choiceID) == ["right", "wrong"] && items[1].choices.map(\.label) == ["Looks right", "Something is wrong"])
    #expect(items[1].decisions.count == 2 && items[1].decisions[0].atMs < items[1].decisions[1].atMs)
    #expect(!items[1].pullRequestURL.isEmpty && items[1].cost == "14 turns in 1 h 12 min")
    // A test: "works" and "does_not_work", of a lane of the plan whose test runs.
    #expect(items[2].choices.map(\.choiceID) == ["works", "does_not_work"])
    #expect(items[2].planID == ChiefSamples.planID && items[2].laneID == ChiefSamples.ideasLaneID)
    let lane = try #require(ChiefSamples.plan().lanes.first { $0.laneID == items[2].laneID })
    #expect(lane.steps.contains { $0.kind == .ownerTest && $0.state == .running && $0.itemID == items[2].itemID })
    #expect(items[2].title == "Test \(lane.title)" && items[2].workspaceID == lane.workspaceID)
}

@Test func a3000_theSampleStateIsWhatAnAppFoldsFromTheHost() {
    let state = ChiefSamples.state()
    #expect(state.home == ChiefSamples.home)
    #expect(state.actions.map(\.actionID) == [ChiefSamples.draftActionID, ChiefSamples.heldActionID])
    #expect(state.failed.map(\.actionID) == [ChiefSamples.failedActionID])
    #expect(state.items.count == 3)
    // Newest first.
    #expect(state.plans.map(\.planID) == [ChiefSamples.proposedPlanID, ChiefSamples.planID, ChiefSamples.changedPlanID])
    // The three items and the draft.
    #expect(state.count == 4)
    #expect(ChiefSamples.state(opened: false).home == nil)

    // The strip of the first thread has every kind of row; the other has its plan.
    #expect(state.held(ofThread: ChiefSamples.threadID).count == 1 && state.drafts(ofThread: ChiefSamples.threadID).count == 1)
    #expect(state.plans(ofThread: ChiefSamples.threadID).map(\.planID) == [ChiefSamples.proposedPlanID, ChiefSamples.changedPlanID])
    #expect(state.plans(ofThread: ChiefSamples.planThreadID).map(\.planID) == [ChiefSamples.planID])
    #expect(state.held(ofThread: ChiefSamples.planThreadID).isEmpty)

    // The same through the stores, from a snapshot and the events after it.
    let app = App(ChiefSampleHost(opened: true))
    #expect(app.work.chief == state)
    #expect(app.work.chiefProject?.name == "Chief" && app.work.chiefProject?.kind == .folder)
    #expect(app.work.chiefThreads.map(\.chatID) == [ChiefSamples.threadID, ChiefSamples.planThreadID])
    #expect(app.work.isChiefWorkspace(ChiefSamples.workspaceID) && app.work.level(ofWorkspace: ChiefSamples.workspaceID) == .youSteer)
}

// MARK: - The nine commands

@Test func a3000_theHostAnswersOnlyTheCommandsOfChief() {
    var host = ChiefSampleHost()
    let before = host
    #expect(host.answer(.listAsks(BNListAsks()), nowMs: now) == nil)
    #expect(host.answer(.createChat(BNCreateChat()), nowMs: now) == nil)
    #expect(host == before)
    // Each of the nine has an answer.
    let nine: [BNCommand.OneOf_Body] = [
        .openChief(BNOpenChief()), level("x", .chiefSteers), decide("x", .undo), answer("x"), .readPlan(BNReadPlan()), .listPlans(BNListPlans()),
        change("x", nil), start("x"), stop("x"),
    ]
    for command in nine {
        #expect(ChiefSampleHost.isCommand(command), "\(command)")
        #expect(host.answer(command, nowMs: now) != nil, "\(command)")
    }
    #expect(!ChiefSampleHost.isCommand(.listAsks(BNListAsks())) && !ChiefSampleHost.isCommand(.createChat(BNCreateChat())))
}

@Test func a3000_aWorkspaceMadeLaterCanChangeItsLevelToo() {
    var host = ChiefSampleHost(workspaces: [workspace("ws-a")])
    #expect(code(result(&host, level("ws-new", .chiefDrafts))) == .notFound)
    host.track(workspace("ws-new"))
    #expect(code(result(&host, level("ws-new", .chiefDrafts))) == nil)
    // Told again with another state: its level and its thread stay, the rest is taken.
    var ready = workspace("ws-new")
    ready.name = "named now"
    host.track(ready)
    #expect(host.workspaces.map(\.workspaceID) == ["ws-a", "ws-new"])
    #expect(host.workspaces[1].level == .chiefDrafts && !host.workspaces[1].chiefThreadID.isEmpty && host.workspaces[1].name == "named now")
    // Chief's own workspace is not one of them.
    host.track(ChiefSamples.workspace())
    #expect(host.workspaces.count == 2)
}

@Test func a3000_openChiefMakesTheProjectOnceWithItsThreads() {
    var host = ChiefSampleHost()
    var app = App(host)
    #expect(host.home == nil && app.work.chief.home == nil && app.work.chiefThreads.isEmpty)
    // The sample of a host with no home yet still has its actions, items and plans.
    #expect(app.work.chief.items.count == 3 && app.work.chief.plans.count == 3)

    let first = host.answer(.openChief(BNOpenChief()), nowMs: now)
    #expect(first?.result == .chief(ChiefSamples.home))
    #expect(first?.events.count == 4)
    app.fold(first?.events ?? [])
    #expect(app.work.chief.home == ChiefSamples.home)
    #expect(app.work.chiefProject?.projectID == ChiefSamples.projectID)
    #expect(app.work.chiefThreads.map(\.chatID) == [ChiefSamples.threadID, ChiefSamples.planThreadID])

    // Safe to repeat: the same answer, and nothing published.
    let again = host.answer(.openChief(BNOpenChief()), nowMs: now)
    #expect(again?.result == .chief(ChiefSamples.home) && again?.events.isEmpty == true)
    // A snapshot made now carries the home and the lists.
    #expect(App(host).work == app.work)
}

@Test func a3000_theLevelOfAWorkspaceChangesAndARaiseGivesItsThread() {
    var host = ChiefSampleHost(workspaces: [workspace("ws-a"), workspace("ws-b")])
    var app = App(host)
    // A raise on a host with no Chief yet makes Chief's project too (section 3 rule 3).
    let raised = host.answer(level("ws-a", .chiefSteers), nowMs: now)
    guard case .workspace(let steered)? = raised?.result else {
        Issue.record("no workspace")
        return
    }
    // The newest thread: the one that was made last.
    #expect(steered.level == .chiefSteers && steered.chiefThreadID == ChiefSamples.planThreadID)
    app.fold(raised?.events ?? [])
    #expect(app.work.level(ofWorkspace: "ws-a") == .chiefSteers && app.work.level(ofWorkspace: "ws-b") == .youSteer)
    #expect(app.work.chief.home == ChiefSamples.home)

    // "Take back": the level goes, the thread stays.
    let back = host.answer(level("ws-a", .youSteer), nowMs: now)
    guard case .workspace(let taken)? = back?.result else {
        Issue.record("no workspace")
        return
    }
    #expect(taken.level == .youSteer && taken.chiefThreadID == ChiefSamples.planThreadID)
    #expect(back?.events == [.workspaceUpserted(taken)])
    app.fold(back?.events ?? [])
    #expect(app.work.level(ofWorkspace: "ws-a") == .youSteer)

    #expect(code(result(&host, level("ws-b", .chiefDrafts))) == nil)
    #expect(host.workspaces.map(\.level) == [.youSteer, .chiefDrafts])
    // The refusals: Chief's own workspace, a workspace that is not there, no level.
    #expect(code(result(&host, level(ChiefSamples.workspaceID, .chiefSteers))) == .failedPrecondition)
    #expect(code(result(&host, level("gone", .chiefSteers))) == .notFound)
    #expect(code(result(&host, level("ws-b", .unspecified))) == .invalidArgument)
    #expect(host.workspaces.map(\.level) == [.youSteer, .chiefDrafts])
}

@Test func a3000_anUndoASendAndADropEndTheirAction() {
    var host = ChiefSampleHost(opened: true)
    var app = App(host)

    // Undo the held one: it does not run.
    let undone = host.answer(decide(ChiefSamples.heldActionID, .undo), nowMs: now)
    guard case .chiefAction(let held)? = undone?.result else {
        Issue.record("no action")
        return
    }
    #expect(held.state == .undone && held.endedMs == now)
    app.fold(undone?.events ?? [])
    #expect(app.work.chief.actions.map(\.actionID) == [ChiefSamples.draftActionID])
    // A second click finds nothing to undo.
    #expect(code(result(&host, decide(ChiefSamples.heldActionID, .undo))) == .failedPrecondition)

    // Send the draft with the owner's words.
    var other = host
    let sent = other.answer(decide(ChiefSamples.draftActionID, .send, text: "In euros. Two decimals."), nowMs: now)
    guard case .chiefAction(let done)? = sent?.result else {
        Issue.record("no action")
        return
    }
    #expect(done.state == .done && done.text == "In euros. Two decimals." && done.endedMs == now)
    var sentApp = app
    sentApp.fold(sent?.events ?? [])
    #expect(sentApp.work.chief.actions.isEmpty && sentApp.work.chief.count == 3)
    // With no text: Chief's own words go.
    var plain = host
    guard case .chiefAction(let asWritten)? = result(&plain, decide(ChiefSamples.draftActionID, .send)) else {
        Issue.record("no action")
        return
    }
    #expect(asWritten.state == .done && asWritten.text == ChiefSamples.actions().first { $0.actionID == ChiefSamples.draftActionID }?.text)

    // Drop it.
    let dropped = host.answer(decide(ChiefSamples.draftActionID, .drop), nowMs: now)
    guard case .chiefAction(let gone)? = dropped?.result else {
        Issue.record("no action")
        return
    }
    #expect(gone.state == .dropped)
    app.fold(dropped?.events ?? [])
    #expect(app.work.chief.actions.isEmpty)

    // Every other pair is refused (5.2 step 5), and changes nothing.
    var fresh = ChiefSampleHost(opened: true)
    let before = fresh
    #expect(code(result(&fresh, decide(ChiefSamples.heldActionID, .send))) == .failedPrecondition)
    #expect(code(result(&fresh, decide(ChiefSamples.heldActionID, .drop))) == .failedPrecondition)
    #expect(code(result(&fresh, decide(ChiefSamples.draftActionID, .undo))) == .failedPrecondition)
    #expect(code(result(&fresh, decide(ChiefSamples.failedActionID, .undo))) == .failedPrecondition)
    #expect(code(result(&fresh, decide(ChiefSamples.draftActionID, .unspecified))) == .failedPrecondition)
    #expect(code(result(&fresh, decide("gone", .undo))) == .notFound)
    #expect(fresh == before)
}

@Test func a3000_anAnswerClosesAnItem() {
    var host = ChiefSampleHost(opened: true)
    var app = App(host)

    // The question: a choice, or the owner's own words.
    let picked = host.answer(answer(ChiefSamples.questionItemID, choice: "eur"), nowMs: now)
    guard case .chiefItem(let question)? = picked?.result else {
        Issue.record("no item")
        return
    }
    #expect(question.choiceID == "eur" && question.answeredMs == now)
    app.fold(picked?.events ?? [])
    #expect(app.work.chief.items.map(\.itemID) == [ChiefSamples.resultItemID, ChiefSamples.testItemID])
    // An answered item cannot be answered again (section 7 rule 1).
    #expect(code(result(&host, answer(ChiefSamples.questionItemID, choice: "usd"))) == .failedPrecondition)

    var written = ChiefSampleHost(opened: true)
    #expect(code(result(&written, answer(ChiefSamples.questionItemID))) == .invalidArgument)
    #expect(code(result(&written, answer(ChiefSamples.questionItemID, note: "  \n"))) == .invalidArgument)
    #expect(code(result(&written, answer(ChiefSamples.questionItemID, choice: "pounds"))) == .invalidArgument)
    #expect(code(result(&written, answer(ChiefSamples.questionItemID, note: "Euros, and say so on the page."))) == nil)

    // The result: "wrong" needs a note (rule 2); a result needs one of its two answers.
    #expect(code(result(&host, answer(ChiefSamples.resultItemID, choice: "wrong"))) == .invalidArgument)
    #expect(code(result(&host, answer(ChiefSamples.resultItemID, note: "fine"))) == .invalidArgument)
    let wrong = host.answer(answer(ChiefSamples.resultItemID, choice: "wrong", note: "The cookie is gone after a restart."), nowMs: now)
    guard case .chiefItem(let judged)? = wrong?.result else {
        Issue.record("no item")
        return
    }
    #expect(judged.choiceID == "wrong" && judged.note == "The cookie is gone after a restart.")
    app.fold(wrong?.events ?? [])
    #expect(app.work.chief.items.map(\.itemID) == [ChiefSamples.testItemID])
    var right = ChiefSampleHost(opened: true)
    #expect(code(result(&right, answer(ChiefSamples.resultItemID, choice: "right"))) == nil)

    #expect(code(result(&host, answer("gone", choice: "right"))) == .notFound)
}

@Test func a3000_theAnswerOfATestMovesItsLane() throws {
    // Works: the step is done, and the PR of the lane is open.
    var host = ChiefSampleHost(opened: true)
    var app = App(host)
    let works = host.answer(answer(ChiefSamples.testItemID, choice: "works"), nowMs: now)
    #expect(works?.events.count == 2)
    app.fold(works?.events ?? [])
    #expect(app.work.chief.items.count == 2 && app.work.chief.item(ChiefSamples.testItemID) == nil)
    var lane = try #require(app.work.chief.plan(ChiefSamples.planID)?.lanes.first { $0.laneID == ChiefSamples.ideasLaneID })
    #expect(lane.state == .inReview && !lane.pullRequestURL.isEmpty && lane.waits.isEmpty)
    #expect(lane.steps.map(\.state) == [.done])

    // Does not work: the note goes to the lane, which works again.
    var other = ChiefSampleHost(opened: true)
    var otherApp = App(other)
    let broken = other.answer(answer(ChiefSamples.testItemID, choice: "does_not_work", note: "The badge is empty."), nowMs: now)
    otherApp.fold(broken?.events ?? [])
    lane = try #require(otherApp.work.chief.plan(ChiefSamples.planID)?.lanes.first { $0.laneID == ChiefSamples.ideasLaneID })
    #expect(lane.state == .running && lane.pullRequestURL.isEmpty)
    #expect(lane.steps.map(\.state) == [.waiting] && lane.steps.map(\.note) == ["The badge is empty."])
    // A test needs one of its two answers.
    var none = ChiefSampleHost(opened: true)
    #expect(code(result(&none, answer(ChiefSamples.testItemID, note: "hm"))) == .invalidArgument)
}

@Test func a3000_aPlanIsReadAndListed() throws {
    var host = ChiefSampleHost(opened: true)
    var read = BNReadPlan()
    read.planID = ChiefSamples.planID
    #expect(result(&host, .readPlan(read)) == .plan(ChiefSamples.plan()))
    read.planID = "gone"
    #expect(code(result(&host, .readPlan(read))) == .notFound)

    // Every plan, newest first: also one that ended, which the snapshot leaves out.
    #expect(code(result(&host, stop(ChiefSamples.planID))) == nil)
    guard case .plans(let list)? = result(&host, .listPlans(BNListPlans())) else {
        Issue.record("no list")
        return
    }
    #expect(list.plans.map(\.planID) == [ChiefSamples.proposedPlanID, ChiefSamples.planID, ChiefSamples.changedPlanID])
    #expect(list.plans.map(\.state) == [.proposed, .stopped, .running])
    #expect(App(host).work.chief.plans.map(\.planID) == [ChiefSamples.proposedPlanID, ChiefSamples.changedPlanID])
    read.planID = ChiefSamples.planID
    guard case .plan(let stopped)? = result(&host, .readPlan(read)) else {
        Issue.record("no plan")
        return
    }
    #expect(stopped.state == .stopped && stopped.endedMs == now)
}

@Test func a3000_aStartRunsAProposedPlan() throws {
    var host = ChiefSampleHost(opened: true)
    var app = App(host)
    let started = host.answer(start(ChiefSamples.proposedPlanID), nowMs: now)
    guard case .plan(let plan)? = started?.result else {
        Issue.record("no plan")
        return
    }
    #expect(plan.state == .running && plan.startedMs == now)
    // The lane that is after none works on its first task; the two others wait for the lane before them.
    #expect(plan.lanes.map(\.state) == [.running, .waiting, .waiting])
    #expect(plan.lanes[0].tasks.map(\.state) == [.running] && !plan.lanes[0].workspaceID.isEmpty && !plan.lanes[0].chatID.isEmpty)
    #expect(plan.lanes.map(\.waits) == ["", "waits for Talk button to merge", "waits for Length of a talk to merge"])
    #expect(plan.lanes[1].workspaceID.isEmpty)
    // The idea is saved at the yes (8.4).
    #expect(plan.items.filter { $0.kind == .idea }.allSatisfy { !$0.ideaID.isEmpty })
    app.fold(started?.events ?? [])
    #expect(app.work.chief.plan(ChiefSamples.proposedPlanID)?.state == .running)

    // Not a second time, not a plan that runs, not one that is not there.
    #expect(code(result(&host, start(ChiefSamples.proposedPlanID))) == .failedPrecondition)
    #expect(code(result(&host, start(ChiefSamples.planID))) == .failedPrecondition)
    #expect(code(result(&host, start("gone"))) == .notFound)
}

/// The plan of the walk before its yes, with the task that waits for 9 first in its queue.
private func walkBeforeTheYes() -> BNPlan {
    var plan = ChiefSamples.plan()
    plan.state = .proposed
    plan.startedMs = 0
    for lane in plan.lanes.indices {
        plan.lanes[lane].state = .waiting
        plan.lanes[lane].waits = ""
        plan.lanes[lane].workspaceID = ""
        plan.lanes[lane].chatID = ""
        plan.lanes[lane].pullRequestURL = ""
        for task in plan.lanes[lane].tasks.indices { plan.lanes[lane].tasks[task].state = .waiting }
        for step in plan.lanes[lane].steps.indices { plan.lanes[lane].steps[step].state = .waiting }
    }
    plan.lanes[0].tasks.removeFirst()
    return plan
}

@Test func a3000_aStartStopsAtATaskThatWaitsForAnAnswerAndTheAnswerLetsItGoOn() throws {
    var host = ChiefSampleHost(opened: true, plans: [walkBeforeTheYes()])
    var app = App(host)
    #expect(app.work.chief.plans.map(\.state) == [.proposed])
    let started = host.answer(start(ChiefSamples.planID), nowMs: now)
    guard case .plan(let plan)? = started?.result else {
        Issue.record("no plan")
        return
    }
    // The queue stands at 2, which waits for the answer to 9; the two other lanes work.
    #expect(plan.lanes.map(\.state) == [.needsYou, .running, .running])
    #expect(plan.lanes[0].waits == "waits for your answer to 9" && plan.lanes[0].tasks.allSatisfy { $0.state == .waiting })
    #expect(plan.lanes[1].tasks.map(\.state) == [.running, .waiting] && plan.lanes[2].tasks.map(\.state) == [.running])
    app.fold(started?.events ?? [])

    let answered = host.answer(change(ChiefSamples.planID, planAnswer(9, "The Run button")), nowMs: now + 5)
    guard case .plan(let going)? = answered?.result else {
        Issue.record("no plan")
        return
    }
    #expect(going.items[8].answer == "The Run button" && going.changedMs == now + 5)
    #expect(going.lanes[0].state == .running && going.lanes[0].waits.isEmpty)
    #expect(going.lanes[0].tasks.map(\.state) == [.running, .waiting, .waiting])
    app.fold(answered?.events ?? [])
    #expect(app.work.chief.plan(ChiefSamples.planID) == going)
}

@Test func a3000_anAnswerToAQuestionOfThePlanThatRuns() throws {
    var host = ChiefSampleHost(opened: true)
    // Only a question for the owner takes an answer, and an answer has words.
    #expect(code(result(&host, change(ChiefSamples.planID, planAnswer(8, "no")))) == .notFound, "8 is a question to Chief")
    #expect(code(result(&host, change(ChiefSamples.planID, planAnswer(1, "no")))) == .notFound, "1 is a task")
    #expect(code(result(&host, change(ChiefSamples.proposedPlanID, planAnswer(4, "no")))) == .notFound, "4 is an idea")
    #expect(code(result(&host, change(ChiefSamples.planID, planAnswer(9, " ")))) == .invalidArgument)
    #expect(code(result(&host, change("gone", planAnswer(9, "x")))) == .notFound)
    #expect(code(result(&host, change(ChiefSamples.planID, nil))) == .invalidArgument)
    #expect(host == ChiefSampleHost(opened: true))

    guard case .plan(let plan)? = result(&host, change(ChiefSamples.planID, planAnswer(9, "The Run button"))) else {
        Issue.record("no plan")
        return
    }
    #expect(plan.items[8].answer == "The Run button" && plan.changedMs == now)
    // 2 no longer waits for it. Queue A still runs its first task: the answer only frees the second.
    guard case .queue(let lines)? = PlanLayout(plan).columns.first?.boxes.first?.kind else {
        Issue.record("no queue")
        return
    }
    #expect(lines.map(\.waits) == ["", "", "", ""])
    #expect(plan.lanes[0].state == .running && plan.lanes[0].tasks.map(\.state) == [.running, .waiting, .waiting, .waiting])
}

@Test func a3000_aTaskThatDidNotStartIsDroppedAndItsLaneWithItsLastTask() throws {
    var host = ChiefSampleHost(opened: true)
    var app = App(host)
    func drop(_ id: String) -> BNCommand.OneOf_Body { change(ChiefSamples.planID, .dropTaskID(id)) }

    // 3 did not start: dropped. Its lane goes on.
    let dropped = host.answer(drop("task-3"), nowMs: now)
    guard case .plan(let plan)? = dropped?.result else {
        Issue.record("no plan")
        return
    }
    #expect(plan.lanes[0].tasks.map(\.state) == [.running, .waiting, .dropped, .waiting])
    #expect(plan.lanes[0].state == .running && plan.changedMs == now && plan.state == .running)
    app.fold(dropped?.events ?? [])
    #expect(app.work.chief.plan(ChiefSamples.planID) == plan)
    // The box of the queue still lists it, with its word.
    #expect(PlanLayout(plan).columns[0].boxes.count == 2)

    // A task that runs or is done cannot be dropped; nor one that is not there.
    #expect(code(result(&host, drop("task-1"))) == .failedPrecondition)
    #expect(code(result(&host, drop("task-4"))) == .failedPrecondition)
    #expect(code(result(&host, drop("task-3"))) == .failedPrecondition, "dropped already")
    #expect(code(result(&host, drop("gone"))) == .notFound)

    // The last task of a lane drops the lane (8.2).
    var proposed = ChiefSampleHost(opened: true)
    guard case .plan(let shorter)? = result(&proposed, change(ChiefSamples.proposedPlanID, .dropTaskID("talks-task-1"))) else {
        Issue.record("no plan")
        return
    }
    #expect(shorter.lanes.map(\.state) == [.dropped, .waiting, .waiting] && shorter.state == .proposed)
}

@Test func a3000_aStepThatWaitsIsSwitchedOffAndOnAgain() throws {
    var host = ChiefSampleHost(opened: true)
    let plan = ChiefSamples.proposedPlanID
    guard case .plan(let off)? = result(&host, change(plan, step("lane-talk-search", .review, on: false))) else {
        Issue.record("no plan")
        return
    }
    #expect(off.lanes[2].steps.map(\.state) == [.off, .waiting])
    // Off again changes nothing; on brings it back.
    #expect(code(result(&host, change(plan, step("lane-talk-search", .review, on: false)))) == nil)
    guard case .plan(let on)? = result(&host, change(plan, step("lane-talk-search", .review, on: true))) else {
        Issue.record("no plan")
        return
    }
    #expect(on.lanes[2].steps.map(\.state) == [.waiting, .waiting])

    // A step that runs or is done stays; a lane with no such step, and no such lane, are refused.
    let walk = ChiefSamples.planID
    #expect(code(result(&host, change(walk, step(ChiefSamples.ideasLaneID, .ownerTest, on: false)))) == .failedPrecondition)
    #expect(code(result(&host, change(walk, step(ChiefSamples.shareLaneID, .review, on: false)))) == .failedPrecondition)
    #expect(code(result(&host, change(walk, step(ChiefSamples.queueLaneID, .review, on: true)))) == .notFound)
    #expect(code(result(&host, change(walk, step("gone", .review, on: true)))) == .notFound)
    #expect(code(result(&host, change(walk, step(ChiefSamples.queueLaneID, .ownerTest, on: false)))) == nil)
}

@Test func a3000_aStopEndsOneLaneOrTheWholePlan() throws {
    var host = ChiefSampleHost(opened: true)
    var app = App(host)
    // One lane: the others go on, and so does the plan.
    let one = host.answer(stop(ChiefSamples.planID, lane: ChiefSamples.queueLaneID), nowMs: now)
    guard case .plan(let plan)? = one?.result else {
        Issue.record("no plan")
        return
    }
    #expect(plan.lanes.map(\.state) == [.stopped, .needsYou, .inReview] && plan.state == .running && plan.endedMs == 0)
    app.fold(one?.events ?? [])
    #expect(app.work.chief.plan(ChiefSamples.planID)?.lanes[0].state == .stopped)
    #expect(code(result(&host, stop(ChiefSamples.planID, lane: ChiefSamples.queueLaneID))) == .failedPrecondition)
    #expect(code(result(&host, stop(ChiefSamples.planID, lane: "gone"))) == .notFound)

    // The whole plan: every lane that did not end, and the plan leaves the open set.
    let all = host.answer(stop(ChiefSamples.planID), nowMs: now)
    guard case .plan(let ended)? = all?.result else {
        Issue.record("no plan")
        return
    }
    #expect(ended.lanes.map(\.state) == [.stopped, .stopped, .stopped] && ended.state == .stopped && ended.endedMs == now)
    #expect(ended.lanes.allSatisfy { $0.waits.isEmpty })
    app.fold(all?.events ?? [])
    #expect(app.work.chief.plan(ChiefSamples.planID) == nil)
    #expect(app.work.chief.plans.map(\.planID) == [ChiefSamples.proposedPlanID, ChiefSamples.changedPlanID])
    // A plan that ended takes no stop and no change.
    #expect(code(result(&host, stop(ChiefSamples.planID))) == .failedPrecondition)
    #expect(code(result(&host, change(ChiefSamples.planID, .dropTaskID("task-3")))) == .failedPrecondition)
    #expect(code(result(&host, stop("gone"))) == .notFound)

    // The last lane that runs, stopped by itself, ends the plan too.
    var walk = ChiefSampleHost(opened: true)
    for lane in [ChiefSamples.queueLaneID, ChiefSamples.ideasLaneID] {
        guard case .plan(let going)? = result(&walk, stop(ChiefSamples.planID, lane: lane)) else {
            Issue.record("no plan")
            return
        }
        #expect(going.state == .running)
    }
    guard case .plan(let last)? = result(&walk, stop(ChiefSamples.planID, lane: ChiefSamples.shareLaneID)) else {
        Issue.record("no plan")
        return
    }
    #expect(last.state == .stopped && last.endedMs == now)
}

@Test func a3000_aLaneAfterALaneThatDidNotMergeFails() throws {
    // The chain of the proposed plan, started: Talk button runs, the two others wait for the lane before them.
    var host = ChiefSampleHost(opened: true)
    var app = App(host)
    let started = host.answer(start(ChiefSamples.proposedPlanID), nowMs: now)
    app.fold(started?.events ?? [])
    let stopped = host.answer(stop(ChiefSamples.proposedPlanID, lane: "lane-talk-button"), nowMs: now)
    guard case .plan(let plan)? = stopped?.result else {
        Issue.record("no plan")
        return
    }
    // The two lanes after it fail, each naming the lane it needed (CONTRACTS-30.md 8.5), and with every lane
    // ended the plan is stopped.
    #expect(plan.lanes.map(\.state) == [.stopped, .failed, .failed])
    #expect(plan.lanes.map(\.problem) == ["", "It needed Talk button, which did not merge.", "It needed Length of a talk, which did not merge."])
    #expect(plan.lanes.allSatisfy { $0.waits.isEmpty } && plan.state == .stopped && plan.endedMs == now)
    app.fold(stopped?.events ?? [])
    #expect(app.work.chief.plan(ChiefSamples.proposedPlanID) == nil)

    // A lane dropped before the yes: the lane after it fails at the start; the plan runs on with the first.
    var dropped = ChiefSampleHost(opened: true)
    #expect(code(result(&dropped, change(ChiefSamples.proposedPlanID, .dropTaskID("talks-task-2")))) == nil)
    guard case .plan(let going)? = result(&dropped, start(ChiefSamples.proposedPlanID)) else {
        Issue.record("no plan")
        return
    }
    #expect(going.lanes.map(\.state) == [.running, .dropped, .failed] && going.state == .running)
    #expect(going.lanes[2].problem == "It needed Length of a talk, which did not merge.")
}

// MARK: - The plan that Chief changed after the yes

@Test func a3000_theChangedSamplePlanRunsAndWaitsForTheYesToTheChange() {
    let plan = ChiefSamples.changedPlan()
    #expect(plan.planID == ChiefSamples.changedPlanID && plan.threadID == ChiefSamples.threadID && plan.state == .running)
    // Chief changed it after the yes: `started_ms` is older than `changed_ms` (CONTRACTS-30.md 8.1).
    #expect(plan.startedMs > plan.createdMs && plan.startedMs < plan.changedMs && plan.changedMs < ChiefSamples.nowMs)
    #expect(PlanWords.waitsForYes(plan) && PlanWords.yes(plan) == "Yes, go on")
    // The lane that started goes on; the one that Chief added waits for the yes, with no workspace yet.
    #expect(plan.lanes.map(\.laneID) == [ChiefSamples.sessionsLaneID, ChiefSamples.newDeviceLaneID])
    #expect(plan.lanes.map(\.state) == [.running, .waiting] && plan.lanes.map { PlanWords.waitsForYes($0, of: plan) } == [false, true])
    #expect(plan.lanes[0].tasks.map(\.state) == [.done, .running] && !plan.lanes[0].workspaceID.isEmpty)
    #expect(plan.lanes[1].waits == "waits for your yes to the change" && plan.lanes[1].workspaceID.isEmpty && plan.lanes[1].chatID.isEmpty)
    // Every task item in one task (8.3 rule 2), the steps of 8.3 rule 6, and the idea that waits for the yes to be saved (8.4).
    #expect(plan.lanes.flatMap(\.tasks).flatMap(\.items).sorted() == plan.items.filter { $0.kind == .task }.map(\.number))
    #expect(plan.lanes[1].tasks[0].highRisk && plan.lanes[1].steps.map(\.kind) == [.review, .ownerTest])
    #expect(plan.lanes.allSatisfy { $0.steps.last?.kind == .ownerTest })
    #expect(plan.items.filter { $0.kind == .idea }.count == 1 && plan.items.filter { $0.kind == .idea }.allSatisfy { $0.ideaID.isEmpty })
    #expect(plan.cost == "2 workspaces, 2 at once, 2 PRs. 3 tasks.")
    // The two other plans wait for no yes to a change: one has the yes, one waits for its first.
    #expect(!PlanWords.waitsForYes(ChiefSamples.plan()) && !PlanWords.waitsForYes(ChiefSamples.proposedPlan()))
    // No two boxes of the three plans have the same task.
    let tasks = [ChiefSamples.plan(), ChiefSamples.proposedPlan(), plan].flatMap(\.lanes).flatMap(\.tasks).map(\.taskID)
    #expect(Set(tasks).count == tasks.count)
}

@Test func a3000_yesGoOnStartsTheChangedPlanFromNow() throws {
    var host = ChiefSampleHost(opened: true)
    var app = App(host)
    #expect(app.work.chief.plan(ChiefSamples.changedPlanID).map(PlanWords.waitsForYes) == true)
    let yes = host.answer(start(ChiefSamples.changedPlanID), nowMs: now)
    guard case .plan(let plan)? = yes?.result else {
        Issue.record("no plan")
        return
    }
    // `started_ms` is now: the plan has the yes to this version, and needs no other.
    #expect(plan.state == .running && plan.startedMs == now && plan.changedMs == ChiefSamples.changedPlan().changedMs)
    #expect(!PlanWords.waitsForYes(plan) && PlanWords.yes(plan) == nil)
    // The lane that ran goes on as it was; the one that waited starts its first task.
    #expect(plan.lanes[0] == ChiefSamples.changedPlan().lanes[0])
    #expect(plan.lanes[1].state == .running && plan.lanes[1].waits.isEmpty && plan.lanes[1].tasks.map(\.state) == [.running])
    #expect(!plan.lanes[1].workspaceID.isEmpty && !plan.lanes[1].chatID.isEmpty)
    // The idea that Chief added is saved at this yes.
    #expect(plan.items.filter { $0.kind == .idea }.allSatisfy { !$0.ideaID.isEmpty })
    app.fold(yes?.events ?? [])
    #expect(app.work.chief.plan(ChiefSamples.changedPlanID) == plan)
    // It runs with the yes now: a second one is refused.
    #expect(code(result(&host, start(ChiefSamples.changedPlanID))) == .failedPrecondition)
}

@Test func a3000_aChangeByHandKeepsTheOwnersYesAndGivesNone() throws {
    var host = ChiefSampleHost(opened: true)
    // A plan with the yes keeps it: `started_ms` follows `changed_ms`.
    guard case .plan(let walk)? = result(&host, change(ChiefSamples.planID, .dropTaskID("task-3"))) else {
        Issue.record("no plan")
        return
    }
    #expect(walk.changedMs == now && walk.startedMs == now && !PlanWords.waitsForYes(walk))
    // One that waits for the yes still waits: `started_ms` stays.
    let off = step(ChiefSamples.newDeviceLaneID, .review, on: false)
    guard case .plan(let changed)? = result(&host, change(ChiefSamples.changedPlanID, off)) else {
        Issue.record("no plan")
        return
    }
    #expect(changed.changedMs == now && changed.startedMs == ChiefSamples.changedPlan().startedMs && PlanWords.waitsForYes(changed))
    #expect(changed.lanes[1].steps.map(\.state) == [.off, .waiting] && changed.lanes[1].state == .waiting)
    // A proposed plan has had no yes: still none.
    guard case .plan(let proposed)? = result(&host, change(ChiefSamples.proposedPlanID, step("lane-talk-search", .review, on: false))) else {
        Issue.record("no plan")
        return
    }
    #expect(proposed.startedMs == 0 && proposed.changedMs == now && PlanWords.yes(proposed) == "Start")
}
