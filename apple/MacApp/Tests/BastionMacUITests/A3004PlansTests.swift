import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A3004 (CONTRACTS-30.md 10.5): the Dashboard's page "Plans".
// Each rule from the fixture host with the sample plan of docs/TODO.md 93.8:
// the three lanes in their order, the queue as one box of four, the dashed
// steps, the arrow of 5 after 4, what is not a task with the field of its
// answer, the cost line; Start sends `start_plan` once and "Yes, go on" too;
// a task dropped, a step switched, a lane and the plan stopped; a click on a
// box of each state opens the right thing; `why` and `waits`; a plan of eight
// lanes scrolls and keeps its heads; the boxes never overlap and no arrow
// crosses a box (on the frames); the list keeps the plan in front; a refusal
// in the host's words; the pulse; and what an assistive app reads. The
// pictures of each state go to apple/MacApp/.build/shots (a3004-*.png).
// Never on the screen.

private let a3004Now = Date(timeIntervalSince1970: Double(ChiefSamples.nowMs) / 1000)
private let a3004Home = DashboardRowKey(hostID: Fixture.workHostID, id: ChiefSamples.planID)

/// A host in memory that the test answers by hand: each command waits in `sent`.
@MainActor
private final class A3004Hosts {
    struct Sent {
        let hostID: String
        let command: BNCommand.OneOf_Body
        let done: @MainActor (DashboardCommands.Answer) -> Void
    }

    var sent: [Sent] = []
    var chips = [HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#4ade80")]
    var ready: Set<String> = ["home"]
    /// What each host's `host` stream holds of Chief.
    var plans: [String: [BNPlan]] = [:]
    var model: DashboardModel?

    var commands: DashboardCommands {
        DashboardCommands(
            hosts: { [weak self] in
                guard let self else { return [] }
                return self.chips.map { chip in
                    var work = WorkState()
                    work.chief.plans = self.plans[chip.id] ?? []
                    return WorkHost(chip: chip, work: work)
                }
            },
            isReady: { [weak self] hostID in self?.ready.contains(hostID) ?? false },
            send: { [weak self] hostID, command, done in self?.sent.append(Sent(hostID: hostID, command: command, done: done)) })
    }

    func count(_ matches: (BNCommand.OneOf_Body) -> Bool) -> Int { sent.filter { matches($0.command) }.count }
}

/// A Dashboard whose page asks `commands`, at the fixture's moment.
@MainActor
private func a3004Model(_ commands: DashboardCommands) -> DashboardModel {
    let defaults = MemoryDefaults()
    let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
    model.clock = { a3004Now }
    model.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    model.refresh()
    DashboardCommands.register(commands, for: model)
    return model
}

/// An engine in memory with `plans` (the fixture's `PlansSampleHost`), answering at once, and the page of it.
@MainActor
private func a3004Engine(_ plans: [BNPlan] = PlansFixture.plans(.running)) -> (model: DashboardModel, plans: DashboardPlans, host: PlansSampleHost) {
    let host = PlansSampleHost(plans: plans)
    let chip = HostChip(id: Fixture.workHostID, name: "Home Mac", shortName: "Home", colorHex: "#4ade80")
    let commands = DashboardCommands(
        hosts: { PlansFixture.named([host.on(WorkHost(chip: chip, work: WorkState()))]) }, isReady: { _ in true },
        send: { _, command, done in done(host.answer(command) ?? .failure(DashboardCommandFailure("not a command of a plan"))) })
    let model = a3004Model(commands)
    let store = DashboardPlans.of(model)
    store.refresh()
    return (model, store, host)
}

private func a3004Columns(_ plan: BNPlan) -> [String] { PlanLayout(plan).columns.map(\.lane.laneID) }

private func a3004IsStart(_ body: BNCommand.OneOf_Body) -> Bool {
    if case .startPlan = body { return true }
    return false
}

private func a3004IsList(_ body: BNCommand.OneOf_Body) -> Bool {
    if case .listPlans = body { return true }
    return false
}

/// A height for each part, as different as boxes are: a queue is taller with each task, a step is short.
private func a3004Heights(_ layout: PlanLayout) -> (heads: [CGFloat], boxes: [String: CGFloat]) {
    var boxes: [String: CGFloat] = [:]
    for (index, box) in layout.columns.flatMap(\.boxes).enumerated() {
        switch box.kind {
        case .task: boxes[box.id] = 88 + CGFloat(index % 3) * 17
        case .queue(let lines): boxes[box.id] = 70 + CGFloat(lines.count) * 34
        case .step: boxes[box.id] = 64 + CGFloat(index % 2) * 20
        }
    }
    return (layout.columns.indices.map { 60 + CGFloat($0 % 3) * 14 }, boxes)
}

@MainActor
private func a3004Geometry(_ plan: BNPlan, laneWidth: CGFloat = 240) -> (PlanLayout, PlanGraphGeometry) {
    let layout = PlanLayout(plan)
    let heights = a3004Heights(layout)
    return (layout, PlanGraphGeometry(layout, laneWidth: laneWidth, heads: heights.heads, boxes: heights.boxes))
}

// MARK: - The page

@MainActor @Test func a3004_plansIsABuiltPageAfterEveryOther() {
    #expect(DashboardPage.plans.isBuilt && DashboardPage.plans.building == nil && DashboardPage.plans.title == "Plans")
    #expect(DashboardPage.shown.last?.id == .plans)
}

@MainActor @Test func a3004_noAppAndNoFixtureShowsNothingMadeUp() {
    let defaults = MemoryDefaults()
    let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
    #expect(DashboardCommands.of(model) == nil)
}

// MARK: - The graph of the sample plan (10.5 rule 2)

@MainActor @Test func a3004_theThreeLanesInTheirOrderFromTheFixtureHost() throws {
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    window.attachDashboardSample()
    window.attachChiefSample()
    let dashboard = try #require(window.dashboard)
    let plans = DashboardPlans.of(dashboard.model)
    plans.refresh()
    // Newest first: the plan that waits for the yes, the walk, the plan Chief changed.
    #expect(plans.rows.map(\.id.id) == [ChiefSamples.proposedPlanID, ChiefSamples.planID, ChiefSamples.changedPlanID])
    #expect(plans.front?.id.id == ChiefSamples.proposedPlanID)
    DashboardPlansFront.show(ChiefSamples.planID, in: dashboard.model)
    let front = try #require(plans.front)
    #expect(front.id == a3004Home)
    #expect(a3004Columns(front.plan) == [ChiefSamples.queueLaneID, ChiefSamples.ideasLaneID, ChiefSamples.shareLaneID])
    #expect(PlanLayout(front.plan).columns.map(\.lane.title) == ["Small fixes", "Ideas start a workspace", "Share into an idea"])
    // The lanes of the plan's project, by its name on the host.
    let context = PlanContext(key: front.id, plan: front.plan, plans: plans, look: dashboard.model.look, host: plans.host(Fixture.workHostID))
    #expect(context.project(ChiefSamples.workProjectID) == "Bastion")
    #expect(context.taskMeta(front.plan.lanes[0]) == "Bastion · Claude Code · Sonnet")
    #expect(PlanPageWords.laneMeta(front.plan.lanes[0], project: "Bastion") == "Bastion · Queue · 1 PR")
    #expect(PlanPageWords.laneMeta(front.plan.lanes[2], project: "Bastion") == "Bastion · PR #181")
    // A lane after another sits right of it, and starts on the row after its last box.
    let chain = ChiefSamples.proposedPlan()
    #expect(a3004Columns(chain) == ["lane-talk-button", "lane-talk-length", "lane-talk-search"])
    #expect(PlanGraphGeometry.startRows(PlanLayout(chain)) == [0, 2, 4])
}

@MainActor @Test func a3004_theQueueIsOneBoxOfFourAndTheStepsAreDashed() throws {
    let layout = PlanLayout(ChiefSamples.plan())
    let queue = try #require(layout.columns.first)
    #expect(queue.boxes.count == 2)
    guard case .queue(let lines) = queue.boxes[0].kind else {
        Issue.record("the queue is not one box")
        return
    }
    #expect(lines.map(\.number) == ["1", "2", "3", "10"])
    #expect(PlanPageWords.queueStates(lines) == "1 running · 3 waiting")
    #expect(PlanPageWords.spoken(queue: lines).hasPrefix("queue of 4 tasks: task 1, Fix \"Recieve\", size S, running; task 2"))
    // Every step is dashed, every task is not; a step says who.
    let steps = layout.columns.flatMap(\.boxes).filter(\.isDashed)
    #expect(steps.count == 4 && layout.columns.flatMap(\.boxes).filter { !$0.isDashed }.allSatisfy { if case .step = $0.kind { false } else { true } })
    var codex = BNAgent()
    codex.agentID = "codex"
    codex.kind = .codex
    let titles = steps.compactMap { box -> String? in if case .step(let step) = box.kind { PlanPageWords.stepTitle(step, agents: [codex]) } else { nil } }
    #expect(titles == ["You test", "You test", "Review by Codex", "You test"])
    var unnamed = BNPlanStep()
    unnamed.kind = .review
    #expect(PlanPageWords.stepTitle(unnamed, agents: []) == "Review by another agent")
}

@MainActor @Test func a3004_theArrowOf5After4AndOneElbowBetweenLanes() throws {
    let (layout, geometry) = a3004Geometry(ChiefSamples.plan())
    let four = "task:\(ChiefSamples.ideasLaneID):task-4"
    let five = "task:\(ChiefSamples.ideasLaneID):task-5"
    let arrow = try #require(geometry.lines.first { $0.from == four && $0.to == five })
    #expect(!arrow.betweenLanes && arrow.points.count == 2)
    // Straight down, from the foot of 4 to the head of 5.
    let from = try #require(geometry.boxes[four])
    let to = try #require(geometry.boxes[five])
    #expect(arrow.points == [CGPoint(x: from.midX, y: from.maxY), CGPoint(x: to.midX, y: to.minY)])
    #expect(layout.arrows.count == geometry.lines.count)
    // Between lanes: from the side of the last box, across, then down into the first box: one elbow.
    let (_, chain) = a3004Geometry(ChiefSamples.proposedPlan())
    let across = chain.lines.filter(\.betweenLanes)
    #expect(across.count == 2)
    for line in across {
        let start = try #require(chain.boxes[line.from])
        let end = try #require(chain.boxes[line.to])
        #expect(line.points.count == 3)
        #expect(line.points[0] == CGPoint(x: start.maxX, y: start.midY))
        #expect(line.points[1].y == line.points[0].y && line.points[1].x == end.midX)
        #expect(line.points[2] == CGPoint(x: end.midX, y: end.minY))
    }
}

@MainActor @Test func a3004_theBoxFramesDoNotOverlapAndNoArrowCrossesABox() {
    // A lane with two lanes after it, the first with one of its own: the arrow to the second crosses the column of
    // the first, which starts lower.
    var fan = ChiefSamples.proposedPlan()
    fan.lanes[2].afterLaneID = fan.lanes[0].laneID
    var fourth = fan.lanes[1]
    fourth.laneID = "lane-talk-fourth"
    fourth.afterLaneID = fan.lanes[1].laneID
    fourth.tasks = fourth.tasks.map { var task = $0; task.taskID += "-4"; return task }
    fan.lanes.append(fourth)
    for plan in [ChiefSamples.plan(), ChiefSamples.proposedPlan(), ChiefSamples.changedPlan(), PlansFixture.statesPlan(), PlansFixture.walkProposed(), fan] {
        let (layout, geometry) = a3004Geometry(plan)
        let frames = Array(geometry.boxes)
        #expect(frames.count == layout.columns.flatMap(\.boxes).count, "\(plan.title)")
        for (index, (id, frame)) in frames.enumerated() {
            #expect(frame.width == 240)
            for (other, second) in frames[(index + 1)...] {
                #expect(!frame.intersects(second), "\(plan.title): \(id) and \(other) overlap")
            }
            for head in geometry.heads { #expect(head.maxY < frame.minY, "\(plan.title): a head over \(id)") }
        }
        // Boxes of one row share their top.
        let rows = PlanGraphGeometry.rows(layout)
        for (id, row) in rows {
            for (other, same) in rows where same == row {
                #expect(geometry.boxes[id]?.minY == geometry.boxes[other]?.minY, "\(plan.title): row \(row)")
            }
        }
        // No arrow runs under a box: each of its straight parts misses every box but at its two ends.
        for line in geometry.lines {
            #expect(line.points.count == (line.betweenLanes ? 3 : 2), "\(plan.title): \(line.from) → \(line.to)")
            for (a, b) in zip(line.points, line.points.dropFirst()) {
                #expect(a.x == b.x || a.y == b.y, "\(plan.title): a slanted arrow")
                let part = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)).insetBy(dx: -0.25, dy: -0.25)
                for (id, frame) in geometry.boxes {
                    #expect(!frame.insetBy(dx: 1, dy: 1).intersects(part), "\(plan.title): \(line.from) → \(line.to) crosses \(id)")
                }
                #expect(b.y >= a.y, "\(plan.title): an arrow climbs")
            }
        }
    }
}

// MARK: - Under the graph (10.5 rule 3)

@MainActor @Test func a3004_theLineOfWhatIsNotATaskTheFieldOfTheAnswerAndTheCost() throws {
    let plan = ChiefSamples.plan()
    let layout = PlanLayout(plan)
    #expect(layout.notTasks.map(\.text) == ["7 → Ideas", "8 → answered: Yes. Its checks passed 20 minutes ago.", "9 → asked: The accent of the Mac app, or the orange of 2?"])
    #expect(plan.cost == "3 workspaces, 3 at once, 3 PRs. 7 tasks. 1 waits for your answer.")

    // The answer goes to the host once, with the owner's words; an empty one sends nothing.
    let engine = a3004Engine()
    engine.plans.answer(a3004Home, number: 9)
    let draft = PlanAction.draft(a3004Home, 9)
    engine.plans.drafts[draft] = "  "
    engine.plans.answer(a3004Home, number: 9)
    #expect(engine.plans.known[a3004Home]?.items.first { $0.number == 9 }?.answer == "")
    engine.plans.drafts[draft] = "The Run button"
    engine.plans.answer(a3004Home, number: 9)
    let answered = try #require(engine.plans.known[a3004Home])
    #expect(answered.items.first { $0.number == 9 }?.answer == "The Run button")
    #expect(engine.plans.drafts[draft] == nil, "the field is empty again")
    // Task 2 no longer waits.
    #expect(PlanPageWords.waitLines(PlanLayout(answered)).isEmpty)

    // A click on the queue of a lane that stands at task 2 puts the keyboard in that field.
    var standing = plan
    standing.lanes[0].state = .needsYou
    standing.lanes[0].tasks[0].state = .done
    let queue = try #require(PlanLayout(standing).columns.first?.boxes.first)
    #expect(PlanOpen.of(queue, lane: standing.lanes[0], plan: standing) == .answer(9))
    engine.plans.open(.answer(9), on: a3004Home)
    #expect(engine.plans.focusAnswer == 9)
}

// MARK: - The yes (10.5 rule 4)

@MainActor @Test func a3004_startSendsStartPlanOnceAndWaitsOnlyForItsLane() throws {
    let hosts = A3004Hosts()
    var proposed = PlansFixture.walkProposed()
    proposed.planID = "plan-a"
    hosts.plans["home"] = [proposed]
    let model = a3004Model(hosts.commands)
    let plans = DashboardPlans.of(model)
    plans.refresh()
    let key = DashboardRowKey(hostID: "home", id: "plan-a")
    #expect(PlanWords.yes(proposed) == "Start")
    // The plan can start: the line under Start says what only lane A waits for.
    #expect(PlanPageWords.startOff(proposed, hostName: "Home Mac", ready: true) == nil)
    #expect(PlanPageWords.waitLines(PlanLayout(proposed)) == ["2 waits for your answer to 9"])
    #expect(PlanPageWords.startOff(proposed, hostName: "Home Mac", ready: false) == "Home Mac is not connected.")

    plans.start(key)
    plans.start(key)
    #expect(hosts.count(a3004IsStart) == 1, "a double click sends once")
    #expect(plans.isSending(key, PlanAction.start))
    let index = try #require(hosts.sent.lastIndex { a3004IsStart($0.command) })
    guard case .startPlan(let start) = hosts.sent[index].command else { return }
    #expect(start.planID == "plan-a" && hosts.sent[index].hostID == "home")
    var running = proposed
    running.state = .running
    running.startedMs = ChiefSamples.nowMs
    hosts.sent[index].done(.success(.plan(running)))
    #expect(!plans.isSending(key, PlanAction.start) && plans.known[key]?.state == .running)
    #expect(PlanWords.yes(running) == nil)
    // Once answered, a click sends again.
    plans.start(key)
    #expect(hosts.count(a3004IsStart) == 2)
}

@MainActor @Test func a3004_aPlanChiefChangedWaitsForYesGoOn() throws {
    let engine = a3004Engine()
    let key = DashboardRowKey(hostID: Fixture.workHostID, id: ChiefSamples.changedPlanID)
    let changed = try #require(engine.plans.known[key])
    #expect(PlanWords.waitsForYes(changed) && PlanWords.yes(changed) == "Yes, go on")
    let marked = changed.lanes.filter { PlanWords.waitsForYes($0, of: changed) }.map(\.laneID)
    #expect(marked == [ChiefSamples.newDeviceLaneID])
    engine.model.refresh()
    #expect(PlanPageWords.changed(changed, in: engine.model) == "1m ago. The lanes that started go on; Warn of a new device waits for your yes.")
    engine.plans.start(key)
    let after = try #require(engine.plans.known[key])
    #expect(!PlanWords.waitsForYes(after) && after.startedMs == ChiefSamples.nowMs)
}

@MainActor @Test func a3004_aTaskDroppedAndAStepSwitched() throws {
    let engine = a3004Engine()
    let key = DashboardRowKey(hostID: Fixture.workHostID, id: ChiefSamples.proposedPlanID)
    engine.plans.drop(key, taskID: "talks-task-1")
    var plan = try #require(engine.plans.known[key])
    #expect(plan.lanes[0].tasks[0].state == .dropped && plan.lanes[0].state == .dropped, "its last task: the lane is dropped")
    engine.plans.switchStep(key, laneID: "lane-talk-search", kind: .review, on: false)
    plan = try #require(engine.plans.known[key])
    #expect(plan.lanes[2].steps.first { $0.kind == .review }?.state == .off)
    engine.plans.switchStep(key, laneID: "lane-talk-search", kind: .review, on: true)
    plan = try #require(engine.plans.known[key])
    #expect(plan.lanes[2].steps.first { $0.kind == .review }?.state == .waiting)
    // A plan whose every task is dropped has nothing to start.
    engine.plans.drop(key, taskID: "talks-task-2")
    engine.plans.drop(key, taskID: "talks-task-3")
    plan = try #require(engine.plans.known[key])
    #expect(PlanPageWords.startOff(plan, hostName: "Home Mac", ready: true) == PlanPageWords.nothingToStart)
}

@MainActor @Test func a3004_stopOfALaneAndOfThePlan() throws {
    let engine = a3004Engine()
    engine.plans.stop(a3004Home, laneID: ChiefSamples.queueLaneID)
    var plan = try #require(engine.plans.known[a3004Home])
    #expect(plan.lanes[0].state == .stopped && plan.state == .running)
    #expect(PlanLaneHead.ended(plan.lanes[0].state), "a stopped lane has no Stop")
    engine.plans.stop(a3004Home)
    plan = try #require(engine.plans.known[a3004Home])
    #expect(plan.state == .stopped && plan.lanes.allSatisfy { PlanLaneHead.ended($0.state) })
    // It left the open set: the page still shows how it ended, under "Ended".
    engine.plans.sync()
    #expect(engine.plans.rows.contains { $0.id == a3004Home && $0.plan.state == .stopped })
}

@MainActor @Test func a3004_aRefusalShowsInTheHostsWords() throws {
    let engine = a3004Engine()
    engine.plans.start(a3004Home)
    let failure = try #require(engine.plans.failure)
    #expect(failure.key == a3004Home && failure.text == "The plan did not start: This plan started already.")
    // The next command of that plan takes the line away.
    engine.plans.stop(a3004Home, laneID: ChiefSamples.queueLaneID)
    #expect(engine.plans.failure == nil)
}

// MARK: - A click on a box (10.5 rule 4)

@MainActor @Test func a3004_aClickOnABoxOfEachStateOpensTheRightThing() throws {
    let walk = ChiefSamples.plan()
    let layout = PlanLayout(walk)
    func open(_ id: String, in plan: BNPlan = walk, _ layout: PlanLayout? = nil) -> PlanOpen? {
        let layout = layout ?? PlanLayout(plan)
        guard let box = layout.box(id), let lane = plan.lanes.first(where: { $0.laneID == box.laneID }) else { return nil }
        return PlanOpen.of(box, lane: lane, plan: plan)
    }
    // Running: the workspace at its chat.
    #expect(open("queue:\(ChiefSamples.queueLaneID)", layout) == .workspace(workspaceID: "ws-plan-fixes", chatID: "chat-plan-fixes"))
    #expect(open("task:\(ChiefSamples.ideasLaneID):task-4", layout) == .workspace(workspaceID: "ws-plan-ideas", chatID: "chat-plan-ideas"))
    // Needs you: the test on "Needs you".
    #expect(open("step:\(ChiefSamples.ideasLaneID):0", layout) == .item(ChiefSamples.testItemID))
    // In review: the PR; its review: the reviewer's chat.
    let pr = try #require(URL(string: ChiefSamples.pullRequest(181)))
    #expect(open("task:\(ChiefSamples.shareLaneID):task-6", layout) == .pullRequest(pr))
    #expect(open("step:\(ChiefSamples.shareLaneID):0", layout) == .workspace(workspaceID: "ws-plan-share", chatID: "chat-plan-share-review"))
    #expect(open("step:\(ChiefSamples.shareLaneID):1", layout) == .pullRequest(pr))
    // A step that did not start opens nothing; nor does any box of a proposed plan.
    #expect(open("step:\(ChiefSamples.queueLaneID):0", layout) == nil)
    let proposed = PlansFixture.walkProposed()
    #expect(PlanLayout(proposed).columns.flatMap(\.boxes).allSatisfy { box in
        PlanOpen.of(box, lane: proposed.lanes.first { $0.laneID == box.laneID } ?? BNPlanLane(), plan: proposed) == nil
    })
    // The other states.
    let states = PlansFixture.statesPlan()
    #expect(open("step:lane-billing:0", in: states) == .workspace(workspaceID: "ws-rel-billing", chatID: "chat-rel-billing-review"))
    #expect(open("task:lane-alerts:rel-task-8", in: states) == .workspace(workspaceID: "ws-rel-alerts", chatID: "chat-rel-alerts"))
    #expect(open("queue:lane-onboarding", in: states) == .pullRequest(try #require(URL(string: ChiefSamples.pullRequest(170)))))
    #expect(open("task:lane-badge:rel-task-3", in: states) == nil, "no workspace yet")
    #expect(open("task:lane-car:rel-task-7", in: states) == nil, "dropped")
    #expect(open("task:lane-passkeys:rel-task-6", in: states) == .workspace(workspaceID: "ws-rel-passkeys", chatID: "chat-rel-passkeys"))

    // Each target reaches its way out.
    let engine = a3004Engine()
    var opened: [String] = []
    engine.plans.openWorkspace = { hostID, workspaceID, chatID in opened.append("ws \(hostID) \(workspaceID) \(chatID)") }
    engine.plans.openURL = { opened.append("url \($0.absoluteString)") }
    engine.plans.openItem = { hostID, itemID in opened.append("item \(hostID) \(itemID)") }
    engine.plans.open(.workspace(workspaceID: "ws-plan-fixes", chatID: "chat-plan-fixes"), on: a3004Home)
    engine.plans.open(.pullRequest(pr), on: a3004Home)
    engine.plans.open(.item(ChiefSamples.testItemID), on: a3004Home)
    #expect(opened == ["ws home ws-plan-fixes chat-plan-fixes", "url \(pr.absoluteString)", "item home \(ChiefSamples.testItemID)"])
    // In the app, the test of a lane opens on "Needs you".
    let own = a3004Engine()
    own.plans.open(.item(ChiefSamples.testItemID), on: a3004Home)
    #expect(own.model.page == .needsYou)
}

// MARK: - Why and waits (10.5 rule 5)

@MainActor @Test func a3004_aLanesWhyAndWaitsAreReadUnderItsHead() {
    let walk = ChiefSamples.plan()
    let ideas = walk.lanes[1]
    #expect(ideas.why == "5 after 4: both change the screen of one idea" && ideas.waits == "waits for your test")
    #expect(PlanPageWords.spoken(lane: ideas) == "lane Ideas start a workspace, needs you, 5 after 4: both change the screen of one idea, waits for your test")
    let changed = ChiefSamples.changedPlan()
    #expect(PlanPageWords.spoken(lane: changed.lanes[1]).hasSuffix("waits for your yes to the change"))
    let badge = PlansFixture.statesPlan().lanes[2]
    #expect(PlanPageWords.spoken(lane: badge).hasSuffix("waits for Search the talks to merge"))
}

// MARK: - Eight lanes (10.5 rule 6)

@MainActor @Test func a3004_aPlanOfEightLanesScrollsAndKeepsItsHeads() throws {
    let plan = PlansFixture.statesPlan()
    #expect(plan.lanes.count == 8)
    // At the window's usual size the pane gives the graph the room of three lanes; eight are wider.
    let room = PlanFrontMetrics.graphWidth(Theme.Metric.referenceSize.width * 0.55)
    let width = PlanGraphMetrics.laneWidth(in: room, lanes: 8)
    #expect(width == PlanGraphMetrics.laneMin)
    let (_, geometry) = a3004Geometry(plan, laneWidth: width)
    #expect(geometry.size.width > room)
    // Every lane keeps its head, all on the first row.
    #expect(geometry.heads.count == 8 && Set(geometry.heads.map(\.minY)).count == 1)
    // Scrolled down, the heads come along to stay in sight, until the foot of the graph.
    let head = geometry.heads[0]
    #expect(geometry.stuck(head, by: 0) == head)
    #expect(geometry.stuck(head, by: 120).minY == head.minY + 120)
    #expect(geometry.stuck(head, by: 100_000).maxY == geometry.size.height - PlanGraphMetrics.inset)
    // Three lanes of the walk fit beside the list.
    #expect(PlanGraphMetrics.laneWidth(in: PlanFrontMetrics.graphWidth(1140 - PlansPageMetrics.listMax - NeedsYouMetrics.gap), lanes: 3) > PlanGraphMetrics.laneMin)
}

// MARK: - The list (10.5 rule 1)

@MainActor @Test func a3004_theListIsNewestFirstAndKeepsThePlanInFrontWhenANewOneArrives() throws {
    let hosts = A3004Hosts()
    let walk = ChiefSamples.plan()
    hosts.plans["home"] = [walk]
    let model = a3004Model(hosts.commands)
    let plans = DashboardPlans.of(model)
    plans.refresh()
    let walkKey = DashboardRowKey(hostID: "home", id: walk.planID)
    #expect(plans.front?.id == walkKey)
    plans.frontShown(walkKey)
    // Chief proposes a new plan: it comes first in the list, and the walk stays in front.
    var newer = ChiefSamples.proposedPlan()
    newer.createdMs = ChiefSamples.nowMs
    hosts.plans["home"] = [newer, walk]
    plans.sync()
    #expect(plans.rows.map(\.id.id) == [newer.planID, walk.planID])
    #expect(plans.front?.id == walkKey)
    // A list read with an ended plan adds it, newest first by when it was made.
    var old = ChiefSamples.changedPlan()
    old.state = .done
    old.planID = "plan-old"
    old.createdMs = 1
    let index = try #require(hosts.sent.lastIndex { a3004IsList($0.command) })
    var list = BNPlans()
    list.plans = [newer, walk, old]
    hosts.sent[index].done(.success(.plans(list)))
    #expect(plans.rows.map(\.id.id) == [newer.planID, walk.planID, "plan-old"])
    // The row of a plan: its state and its facts.
    #expect(PlanPageWords.facts(walk) == "3 lanes · 7 tasks")
    #expect(PlanWords.word(walk.state).label == "Running")
}

@MainActor @Test func a3004_showPlanPutsThePlanInFrontFromWhicheverMacHasIt() throws {
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    window.attachDashboardSample()
    window.attachChiefSample()
    let dashboard = try #require(window.dashboard)
    ChiefAsk.showPlan(ChiefSamples.changedPlanID, from: window.dock)
    #expect(dashboard.model.page == .plans)
    #expect(DashboardPlans.of(dashboard.model).front?.id.id == ChiefSamples.changedPlanID)
    // A plan the page does not hold yet comes in front once a host gives it.
    let hosts = A3004Hosts()
    let model = a3004Model(hosts.commands)
    let plans = DashboardPlans.of(model)
    plans.show(planID: "plan-later")
    #expect(plans.wanted == "plan-later" && plans.front == nil)
    let index = try #require(hosts.sent.lastIndex { if case .readPlan = $0.command { true } else { false } })
    var later = ChiefSamples.plan()
    later.planID = "plan-later"
    hosts.sent[index].done(.success(.plan(later)))
    #expect(plans.front?.id == DashboardRowKey(hostID: "home", id: "plan-later") && plans.wanted == nil)
}

// MARK: - The pulse

@MainActor @Test func a3004_aBoxPulsesOnceWhileItsPlanRunsAndNotWithLessMotion() {
    #expect(PlanPulse.pulses(running: true, moves: true))
    #expect(!PlanPulse.pulses(running: true, moves: false))
    #expect(!PlanPulse.pulses(running: false, moves: true))
    #expect(!Motion.moves(.less, systemReduces: false) && !Motion.moves(.system, systemReduces: true))
}

// MARK: - What an assistive app reads, and the pictures

/// One element that assistive apps read, asked by name (SwiftUI's elements answer `NSAccessibility` without
/// declaring it).
@MainActor
private struct A3004Node {
    let object: AnyObject
    var children: [A3004Node] { ((object.accessibilityChildren?() ?? nil) ?? []).map { A3004Node(object: $0 as AnyObject) } }
    var label: String { (object.accessibilityLabel?() ?? nil) ?? "" }
    var identifier: String { (object.accessibilityIdentifier?() ?? nil) ?? "" }
}

/// Every element under `root` while the app is read as by VoiceOver: only then does SwiftUI make them.
@MainActor
private func a3004Read(_ root: NSView) -> [A3004Node] {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    for _ in 0..<100 where (root.accessibilityChildren() ?? []).isEmpty {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        root.layoutSubtreeIfNeeded()
    }
    var out: [A3004Node] = []
    var queue = [A3004Node(object: root)]
    while !queue.isEmpty {
        let next = queue.removeFirst()
        out.append(next)
        queue += next.children
    }
    return out
}

/// The fixture window on the page "Plans" with `asked` in front, laid out at `size`.
@MainActor
private func a3004Window(_ asked: PlansFixture.Case, theme: String? = nil, size: NSSize) throws -> (DockWindowController, DashboardController) {
    let style = StyleModel(defaults: MemoryDefaults())
    if let theme { style.select(theme) }
    let window = try Fixture.dockWindow(style: style)
    window.attachDashboardSample()
    window.attachChiefSample()
    let dashboard = try #require(window.dashboard)
    window.window?.setContentSize(size)
    window.openDashboard(page: .plans, alone: true)
    PlansFixture.attach(DashboardPlans.of(dashboard.model), to: dashboard.model, arguments: ["--plans", asked.rawValue])
    for _ in 0..<3 {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        dashboard.view.layoutSubtreeIfNeeded()
    }
    return (window, dashboard)
}

@MainActor @Test func a3004_eachBoxIsOneElementThatSaysItsTaskAndItsState() throws {
    let (window, dashboard) = try a3004Window(.running, size: NSSize(width: 1512, height: 1240))
    defer { window.close() }
    let nodes = a3004Read(dashboard.view)
    func node(_ id: String) -> A3004Node? { nodes.first { $0.identifier == id } }
    #expect(node(PlanID.box("task:\(ChiefSamples.ideasLaneID):task-4"))?.label == "task 4, Start a workspace, size M, done")
    #expect(node(PlanID.box("step:\(ChiefSamples.shareLaneID):0"))?.label == "review by Codex, done")
    #expect(node(PlanID.box("queue:\(ChiefSamples.queueLaneID)"))?.label.hasPrefix("queue of 4 tasks: task 1, Fix \"Recieve\", size S, running") == true)
    #expect(node(PlanID.head(ChiefSamples.ideasLaneID))?.label.contains("5 after 4: both change the screen of one idea") == true)
    #expect(node(PlanID.stopPlan) != nil && node(PlanID.stopLane(ChiefSamples.queueLaneID)) != nil && node(PlanID.start) == nil)
    #expect(node(PlanID.cost) != nil && node(PlanID.notTask(9)) != nil && node(PlanID.answerField(9)) != nil)

    // Proposed: Start, a cross on each task and a switch on each step, and no Stop.
    let (proposedWindow, proposed) = try a3004Window(.proposed, size: NSSize(width: 1512, height: 1240))
    defer { proposedWindow.close() }
    let shown = a3004Read(proposed.view)
    let ids = Set(shown.map(\.identifier))
    #expect(ids.contains(PlanID.start) && ids.contains(PlanID.startLine) && !ids.contains(PlanID.stopPlan))
    #expect(ids.isSuperset(of: ["task-1", "task-2", "task-3", "task-10", "task-4", "task-5", "task-6"].map(PlanID.drop)))
    #expect(ids.contains(PlanID.step(ChiefSamples.shareLaneID, .review)) && ids.contains(PlanID.step(ChiefSamples.queueLaneID, .ownerTest)))
    #expect(shown.first { $0.identifier == PlanID.startLine }?.label.contains("2 waits for your answer to 9") == true)
}

@MainActor @Test func a3004_theFixtureDrawsEachStateInTwoThemes() throws {
    let shots = shotsDir
    for theme in ["graphite", "notion"] {
        for asked in PlansFixture.Case.allCases {
            let (window, dashboard) = try a3004Window(asked, theme: theme, size: NSSize(width: 1512, height: 1100))
            let png = try Snapshotter.png(of: dashboard.view, size: dashboard.view.bounds.size)
            try png.write(to: shots.appendingPathComponent("a3004-\(asked.rawValue)-\(theme).png"))
            let ink = inkShare(of: png, background: dashboard.model.look.tokens.work.color())
            #expect(ink > (asked == .empty ? 0.002 : 0.05), "\(asked.rawValue) in \(theme): \(ink)")
            window.close()
        }
    }
    // A narrow tab: the plan under the list, its graph scrolling sideways.
    let (window, dashboard) = try a3004Window(.running, size: NSSize(width: 720, height: 1000))
    let png = try Snapshotter.png(of: dashboard.view, size: dashboard.view.bounds.size)
    try png.write(to: shots.appendingPathComponent("a3004-running-narrow.png"))
    #expect(inkShare(of: png, background: dashboard.model.look.tokens.work.color()) > 0.05)
    window.close()
}
