import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS)
import AppKit
#endif

// Card A3012 (CONTRACTS-30.md 11.2 rule 2, as 10.5): the plan on the phone.
// The sample plan as one column (the three lanes in order, the queue of
// four, the dashed steps, "after" in lane B and between two lanes); the line
// of what is not a task and the answer to a question; Start once; a task
// dropped; a step switched; Stop; "Chief changed the plan" and "Yes, go on".
// The commands go to a scripted run, then to the fixture host with Chief's
// sample, which answers as an engine would.

/// Holds a command until the test lets it go.
private actor A3012PlanGate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var open = false
    private(set) var runs = 0

    func run() async {
        runs += 1
        if open { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        open = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

// MARK: - One column

@MainActor
@Test func a3012_theSamplePlanIsOneColumnOfItsLanesInOrder() throws {
    let values = PlanSample.running
    let plan = try #require(values.plan)
    let layout = PlanLayout(plan)
    // The three lanes one under the other, Queue A, Lane B, Lane C of docs/TODO.md 93.8.
    #expect(layout.columns.map(\.lane.title) == ["Small fixes", "Ideas start a workspace", "Share into an idea"])
    // The queue is one box with its four tasks, in the order they run, then its test, dashed.
    let queue = layout.columns[0].boxes
    #expect(queue.count == 2)
    guard case .queue(let lines) = queue[0].kind else {
        Issue.record("the queue is not one box")
        return
    }
    #expect(lines.map(\.number) == ["1", "2", "3", "10"] && !queue[0].isDashed)
    #expect(lines.map(\.waits) == ["", "waits for your answer to 9", "", ""])
    #expect(queue[1].isDashed && values.stepTitles[queue[1].id] == "You test")
    // Lane B: 4, then 5 after it in the same lane, then its test; its head says why 5 comes after 4.
    let ideas = layout.columns[1]
    #expect(ideas.boxes.map(\.isDashed) == [false, false, true])
    #expect(layout.arrows.contains(PlanLayout.Arrow(from: ideas.boxes[0].id, to: ideas.boxes[1].id, betweenLanes: false)))
    #expect(ideas.lane.why == "5 after 4: both change the screen of one idea" && ideas.lane.waits == "waits for your test")
    // Lane C: its task, the review by Codex, the owner's test, both dashed.
    let share = layout.columns[2].boxes
    #expect(share.map(\.isDashed) == [false, true, true])
    #expect(share.dropFirst().map { values.stepTitles[$0.id] } == ["Review by Codex", "You test"])
    // Under each lane's title: the queue, the project, the agent and the model, by the names that the Mac gives.
    #expect(values.laneLines[ChiefSamples.queueLaneID] == "Queue of 4 · Bastion · Claude Code · Sonnet")
    #expect(values.laneLines[ChiefSamples.ideasLaneID] == "Bastion · Claude Code · Opus")
    // Its lanes' workspaces open from it, by their names.
    #expect(values.workspaces["ws-plan-ideas"] == "lima" && values.workspaces.count == 3)
    // A running plan: no yes to give.
    #expect(PlanWords.yes(plan) == nil)
}

@MainActor
@Test func a3012_aLaneAfterAnotherSaysAfterItsTitle() throws {
    let plan = try #require(PlanSample.proposed.plan)
    let layout = PlanLayout(plan)
    // A chain of three: each lane right under the one it is after, with "after <title>" in place of an arrow.
    #expect(layout.columns.map(\.lane.title) == ["Talk button", "Length of a talk", "Search the talks"])
    #expect(layout.columns.map(\.afterTitle) == ["", "Talk button", "Length of a talk"])
    #expect(layout.columns.map { $0.afterTitle.isEmpty ? "" : PlanWords.after($0.afterTitle) } == ["", "after Talk button", "after Length of a talk"])
    // In any order of the plan, the chain reads top to bottom.
    var shuffled = plan
    shuffled.lanes.reverse()
    #expect(PlanLayout(shuffled).columns.map(\.lane.title) == ["Talk button", "Length of a talk", "Search the talks"])
    // The review of a high risk task, with no agent named: the engine picks one.
    let search = layout.columns[2].boxes
    #expect(PlanSample.proposed.stepTitles[search[1].id] == "Review by another agent")
    #expect(PlanWords.yes(plan) == PlanWords.start && PlanScreenWords.proposed.contains("Start"))
}

@MainActor
@Test func a3012_theLineOfWhatIsNotATaskAndTheAnswerToAQuestion() throws {
    let plan = try #require(PlanSample.running.plan)
    let layout = PlanLayout(plan)
    #expect(layout.notTasks.map(\.text) == ["7 → Ideas", "8 → answered: Yes. Its checks passed 20 minutes ago.", "9 → asked: The accent of the Mac app, or the orange of 2?"])
    #expect(layout.notTasksLine.hasPrefix("Not tasks: 7 → Ideas, 8 → answered:"))
    // The sheet of the answer to 9 asks Chief's question, and says which task waits for it.
    let nine = try #require(plan.items.first { $0.number == 9 })
    let words = PlanScreenWords.answer(nine, plan: plan)
    #expect(words.title == "Answer 9" && words.ask == "The accent of the Mac app, or the orange of 2?")
    #expect(words.hint == "It goes into the plan: task 2 waits for it, and Chief reads it.")
    #expect(PlanScreenWords.list(["A", "B", "C"]) == "A, B and C" && PlanScreenWords.list(["A"]) == "A")
}

@MainActor
@Test func a3012_aRunningPlanThatChiefChangedWaitsForYesGoOn() throws {
    let values = PlanSample.changed
    let plan = try #require(values.plan)
    #expect(PlanWords.waitsForYes(plan) && PlanWords.yes(plan) == "Yes, go on")
    #expect(PlanWords.changedLine == "Chief changed the plan")
    #expect(PlanScreenWords.changed(plan) == "Warn of a new device waits for your yes. The lanes that started go on.")
    // The lane that waits for the yes is marked; the one that started is not.
    #expect(plan.lanes.map { PlanWords.waitsForYes($0, of: plan) } == [false, true])
    var none = plan
    none.lanes.removeLast()
    #expect(PlanScreenWords.changed(none) == "Nothing new starts until you say yes. The lanes that started go on.")
}

#if os(macOS)
@MainActor
@Test func a3012_eachStateDrawsItsOwnScreen() throws {
    // The plan of the root's picture is the plan that runs.
    #expect(try PhoneSnapshot.png(of: .plan) == PhoneSnapshot.png(drawing: PlanScreen(values: PlanSample.running)))
    let shots = try [PlanSample.proposed, PlanSample.running, PlanSample.changed].map { try PhoneSnapshot.png(drawing: PlanScreen(values: $0)) }
    #expect(Set(shots).count == 3)
    // A command on its way, and a refusal, change the picture.
    let proposed = try #require(PlanSample.proposed.plan)
    #expect(try PhoneSnapshot.png(drawing: PlanScreen(values: PlanSample.values(proposed, sending: .start))) != shots[0])
    #expect(try PhoneSnapshot.png(drawing: PlanScreen(values: PlanSample.values(proposed, failure: "Not taken: This plan started already."))) != shots[0])
    // With no plan: it is read, or the Mac does not have it.
    var reading = PlanValues()
    reading.machine = .home
    var gone = reading
    gone.missing = "This plan is not on Home Mac."
    #expect(try PhoneSnapshot.png(drawing: PlanScreen(values: reading)) != PhoneSnapshot.png(drawing: PlanScreen(values: gone)))
}
#endif

// MARK: - The commands, one at a time

@MainActor
@Test func a3012_startGoesOnceForADoubleTap() async throws {
    let sender = PlanSender()
    let gate = A3012PlanGate()
    var started = ChiefSamples.proposedPlan()
    started.state = .running
    let answer = started
    let run: @Sendable () async throws -> BNPlan = {
        await gate.run()
        return answer
    }
    sender.send(.start, machine: "Home Mac", run: run)
    sender.send(.start, machine: "Home Mac", run: run)
    sender.send(.stop(laneID: ""), machine: "Home Mac", run: run)
    await phoneEventually("Start is on its way") { await gate.runs == 1 }
    // "Sending…" on Start, every other control off.
    #expect(sender.sending == .start)
    let values = PlanSample.values(ChiefSamples.proposedPlan(), sending: sender.sending)
    #expect(values.sending == .start)
    await gate.release()
    await phoneEventually("the Mac answered") { sender.sending == nil }
    #expect(await gate.runs == 1)
    #expect(sender.last?.state == .running && sender.failure == nil)
}

@MainActor
@Test func a3012_aRefusalIsSaidAndTheNextCommandGoes() async throws {
    let sender = PlanSender()
    sender.send(.start, machine: "Home Mac") { throw CommandError(code: .failedPrecondition, message: "This plan started already.") }
    await phoneEventually("refused") { sender.sending == nil && sender.failure != nil }
    #expect(sender.failure == "Not taken: This plan started already.")
    sender.send(.start, machine: "Home Mac", run: nil)
    #expect(sender.failure == "It did not reach Home Mac. Try again." && sender.sending == nil)
    let plan = ChiefSamples.plan()
    sender.send(.stop(laneID: ChiefSamples.queueLaneID), machine: "Home Mac") { plan }
    await phoneEventually("taken") { sender.sending == nil && sender.last != nil }
    #expect(sender.failure == nil)
}

@Test func a3012_theScreenShowsTheNewestPlan() {
    let open = ChiefSamples.plan()
    var answered = open
    answered.state = .stopped
    answered.endedMs = open.changedMs + 1000
    // The answer of a command is newer than the open plan until its event comes.
    #expect(PlanSender.shown(open: open, last: answered)?.state == .stopped)
    // The runner moves lanes with no change of version: the open plan wins then.
    var stepped = open
    stepped.lanes[0].state = .needsYou
    #expect(PlanSender.shown(open: stepped, last: open)?.lanes[0].state == .needsYou)
    // A plan that left the open set: the last answer, or the last read.
    #expect(PlanSender.shown(open: nil, last: answered)?.state == .stopped)
    #expect(PlanSender.shown(open: nil, last: nil) == nil)
}

@Test func a3012_whatAskFirstAndWhatItSends() {
    let task = ChiefSamples.proposedPlan().lanes[1].tasks[0]
    let lane = ChiefSamples.plan().lanes[0]
    #expect(PlanAsk.drop(task).title == "Drop 2, “Show the length of a talk”?")
    #expect(PlanAsk.drop(task).command == .drop(taskID: task.taskID))
    #expect(PlanAsk.stopLane(lane).title == "Stop “Small fixes”?" && PlanAsk.stopLane(lane).command == .stop(laneID: ChiefSamples.queueLaneID))
    #expect(PlanAsk.stopPlan.command == .stop(laneID: "") && PlanAsk.stopPlan.button == "Stop the plan")
    #expect(PlanLaneCard.ended(.merged) && PlanLaneCard.ended(.stopped) && !PlanLaneCard.ended(.inReview) && !PlanLaneCard.ended(.waiting))
}

#if DEBUG || targetEnvironment(simulator)
// MARK: - Through the fixture host

@MainActor
@Test func a3012_startDropSwitchAnswerAndStopReachTheMac() async throws {
    let keys = try FixtureHost.keys()
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let world = FixtureWorld(chief: true)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer(world: world) }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("the fixture holds Chief's plans") { model.hosts.first?.state == .ready && model.hosts.first?.work.chief.plans.count == 3 }
    let connection = try #require(model.connection(ofRecord: FixtureHost.recordID))
    let sender = PlanSender()
    func send(_ command: PlanCommand, _ planID: String) async {
        sender.send(command, machine: "Home Mac") { try await command.run(planID, on: connection) }
        await phoneEventually("\(command) answered") { sender.sending == nil }
        #expect(sender.failure == nil, "\(command): \(sender.failure ?? "")")
    }
    func plan(_ planID: String) -> BNPlan? { model.hosts.first?.work.chief.plan(planID) }
    let proposedID = ChiefSamples.proposedPlanID

    // A task dropped: the last task of its lane, so the lane is dropped too (8.2).
    await send(.drop(taskID: "talks-task-2"), proposedID)
    await phoneEventually("the drop is folded") { plan(proposedID)?.lanes[1].state == .dropped }
    #expect(plan(proposedID)?.lanes[1].tasks[0].state == .dropped && plan(proposedID)?.state == .proposed)
    // A step switched off, then on again.
    await send(.step(laneID: "lane-talk-search", kind: .review, on: false), proposedID)
    await phoneEventually("off") { plan(proposedID)?.lanes[2].steps[0].state == .off }
    await send(.step(laneID: "lane-talk-search", kind: .review, on: true), proposedID)
    await phoneEventually("on") { plan(proposedID)?.lanes[2].steps[0].state == .waiting }
    // Start: the plan runs; its idea is saved at the yes (8.4).
    await send(.start, proposedID)
    await phoneEventually("it runs") { plan(proposedID)?.state == .running }
    #expect(plan(proposedID)?.items.first { $0.number == 4 }?.ideaID.isEmpty == false)
    // The values of the screen follow: no yes to give, and the dropped lane says so.
    let running = PlanValues.of(
        plan: plan(proposedID), missing: nil, work: model.hosts.first?.work ?? WorkState(), recordID: FixtureHost.recordID,
        models: model.modelLists, machine: .home, off: false, sending: nil, failure: nil)
    #expect(running.plan.map(PlanWords.yes) == .some(nil))
    #expect(running.plan?.lanes[1].state == .dropped)

    // The answer to a question of the plan of the walk: task 2 no longer waits for it.
    await send(.answer(number: 9, text: "The Run button"), ChiefSamples.planID)
    await phoneEventually("answered") { plan(ChiefSamples.planID)?.items.first { $0.number == 9 }?.answer == "The Run button" }
    let walk = try #require(plan(ChiefSamples.planID))
    guard case .queue(let lines)? = PlanLayout(walk).columns.first?.boxes.first?.kind else {
        Issue.record("no queue")
        return
    }
    #expect(lines.allSatisfy { $0.waits.isEmpty })

    // "Yes, go on" to the plan that Chief changed.
    await send(.start, ChiefSamples.changedPlanID)
    await phoneEventually("approved") { plan(ChiefSamples.changedPlanID).map(PlanWords.waitsForYes) == false }

    // Stop one lane, then the plan: it leaves the open set, and the screen keeps its last state.
    await send(.stop(laneID: ChiefSamples.queueLaneID), ChiefSamples.planID)
    await phoneEventually("the lane stopped") { plan(ChiefSamples.planID)?.lanes.first?.state == .stopped }
    await send(.stop(laneID: ""), ChiefSamples.planID)
    await phoneEventually("the plan left the open set") { plan(ChiefSamples.planID) == nil }
    let shown = PlanSender.shown(open: plan(ChiefSamples.planID), last: sender.last)
    #expect(shown?.state == .stopped && shown?.planID == ChiefSamples.planID)
    // A plan that is not open is read for its last state.
    let reader = PlanSender()
    await reader.read(machine: "Home Mac") { try await connection.readPlan(ChiefSamples.planID) }
    #expect(reader.last?.state == .stopped && reader.missing == nil)
    await reader.read(machine: "Home Mac") { try await connection.readPlan("plan-gone") }
    #expect(reader.missing == "This plan is not on Home Mac.")
    await model.stop()
}
#endif
