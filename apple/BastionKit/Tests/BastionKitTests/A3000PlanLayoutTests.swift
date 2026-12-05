import Foundation
import Testing

@testable import BastionKit

// Tests of card A3000: `PlanLayout` on the sample plan, the ten things of
// docs/TODO.md 93.8, and on plans made by hand (CONTRACTS-30.md 10.5).

private func lane(_ id: String, after: String = "", tasks: [String] = ["t"], steps: [BNPlanStepKind] = [], queue: Bool = false) -> BNPlanLane {
    var lane = BNPlanLane()
    lane.laneID = id
    lane.title = "Lane \(id)"
    lane.afterLaneID = after
    lane.queue = queue
    lane.tasks = tasks.map { name in
        var task = BNPlanTask()
        task.taskID = "\(id)-\(name)"
        task.title = name
        return task
    }
    lane.steps = steps.map { kind in
        var step = BNPlanStep()
        step.kind = kind
        return step
    }
    return lane
}

private func plan(_ lanes: [BNPlanLane]) -> BNPlan {
    var plan = BNPlan()
    plan.planID = "p"
    plan.lanes = lanes
    return plan
}

/// The numbers of the tasks of a box.
private func numbers(_ box: PlanLayout.Box) -> [String] {
    switch box.kind {
    case .task(let line): [line.number]
    case .queue(let lines): lines.map(\.number)
    case .step: []
    }
}

// MARK: - The sample plan

@Test func a3000_theSamplePlanIsThreeColumns() {
    let layout = PlanLayout(ChiefSamples.plan())
    #expect(layout.columns.map(\.id) == [ChiefSamples.queueLaneID, ChiefSamples.ideasLaneID, ChiefSamples.shareLaneID])
    #expect(layout.columns.map(\.lane.title) == ["Small fixes", "Ideas start a workspace", "Share into an idea"])
    // Lanes side by side: none is after another.
    #expect(layout.columns.map(\.afterTitle) == ["", "", ""])
    #expect(layout.arrows.allSatisfy { !$0.betweenLanes })
    // Each box knows its place.
    for (index, column) in layout.columns.enumerated() {
        #expect(column.boxes.map(\.column) == Array(repeating: index, count: column.boxes.count))
        #expect(column.boxes.map(\.row) == Array(column.boxes.indices))
        #expect(column.boxes.allSatisfy { $0.laneID == column.id })
    }
    let ids = layout.columns.flatMap(\.boxes).map(\.id)
    #expect(Set(ids).count == ids.count && ids.count == 8)
    #expect(ids.allSatisfy { layout.box($0)?.id == $0 } && layout.box("none") == nil)
}

@Test func a3000_theQueueOfTheSamplePlanIsOneBoxOfFour() throws {
    let layout = PlanLayout(ChiefSamples.plan())
    let column = try #require(layout.columns.first)
    #expect(column.lane.queue)
    #expect(column.boxes.count == 2)
    guard case .queue(let lines) = column.boxes[0].kind else {
        Issue.record("the first box of Queue A is not a queue")
        return
    }
    #expect(column.boxes[0].id == "queue:\(ChiefSamples.queueLaneID)" && !column.boxes[0].isDashed)
    // In the order they run, each with its number.
    #expect(lines.map(\.number) == ["1", "2", "3", "10"])
    #expect(lines.map(\.task.title) == ["Fix \"Recieve\"", "Run button orange", "Voice icon, Settings", "\"No talks yet\""])
    #expect(lines.map(\.task.size) == ["S", "S", "S", "S"])
    // 2 waits for the answer to 9, which the owner did not give yet.
    #expect(lines.map(\.waits) == ["", "waits for your answer to 9", "", ""])
}

@Test func a3000_theStepsOfTheSamplePlanAreDashedBoxesUnderTheTasks() {
    let layout = PlanLayout(ChiefSamples.plan())
    let shapes = layout.columns.map { column in
        column.boxes.map { box -> String in
            switch box.kind {
            case .task: "task"
            case .queue: "queue"
            case .step(let step): step.kind == .review ? "review" : "test"
            }
        }
    }
    #expect(shapes == [["queue", "test"], ["task", "task", "test"], ["task", "review", "test"]])
    for box in layout.columns.flatMap(\.boxes) {
        #expect(box.isDashed == (numbers(box).isEmpty), "\(box.id)")
    }
    // Lane C: reviewed by Codex, then tested.
    #expect(layout.columns[2].boxes.map(\.id) == ["task:lane-share:task-6", "step:lane-share:0", "step:lane-share:1"])
    guard case .step(let review) = layout.columns[2].boxes[1].kind else {
        Issue.record("the second box of Lane C is not a step")
        return
    }
    #expect(review.kind == .review && review.agent == "codex" && PlanWords.title(of: review, agentName: "Codex") == "Review by Codex")
}

@Test func a3000_theArrowOfFiveAfterFour() throws {
    let layout = PlanLayout(ChiefSamples.plan())
    let four = "task:\(ChiefSamples.ideasLaneID):task-4"
    let five = "task:\(ChiefSamples.ideasLaneID):task-5"
    #expect(layout.arrows.contains(PlanLayout.Arrow(from: four, to: five, betweenLanes: false)))
    // 5 sits under 4, in the same column.
    let upper = try #require(layout.box(four))
    let lower = try #require(layout.box(five))
    #expect(upper.column == lower.column && lower.row == upper.row + 1)
    #expect(numbers(upper) == ["4"] && numbers(lower) == ["5"])
    #expect(layout.columns[1].lane.why == "5 after 4: both change the screen of one idea")
    // One arrow from each box to the next of its column, and no other.
    #expect(layout.arrows.count == 1 + 2 + 2)
    for column in layout.columns {
        for (from, to) in zip(column.boxes, column.boxes.dropFirst()) {
            #expect(layout.arrows.contains(PlanLayout.Arrow(from: from.id, to: to.id, betweenLanes: false)))
        }
    }
}

@Test func a3000_aLaneOfTheSamplePlanSitsRightOfTheLaneItIsAfter() throws {
    // The plan of 93.8 has no lane after another. Chief then says: "the share sheet after the idea screen".
    var plan = ChiefSamples.plan()
    plan.lanes[2].afterLaneID = ChiefSamples.ideasLaneID
    // And lists the lanes in another order.
    plan.lanes = [plan.lanes[2], plan.lanes[0], plan.lanes[1]]
    let layout = PlanLayout(plan)
    #expect(layout.columns.map(\.id) == [ChiefSamples.queueLaneID, ChiefSamples.ideasLaneID, ChiefSamples.shareLaneID])
    let places = Dictionary(layout.columns.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    for column in layout.columns where !column.lane.afterLaneID.isEmpty {
        #expect(try #require(places[column.id]) > (try #require(places[column.lane.afterLaneID])))
    }
    #expect(layout.columns.map(\.afterTitle) == ["", "", "Ideas start a workspace"])
    // The arrow: from the last box of Lane B to the first of Lane C.
    let between = layout.arrows.filter(\.betweenLanes)
    #expect(between == [PlanLayout.Arrow(from: "step:\(ChiefSamples.ideasLaneID):0", to: "task:\(ChiefSamples.shareLaneID):task-6", betweenLanes: true)])
    #expect(layout.arrows.last == between.first)
}

@Test func a3000_theLineOfWhatIsNotATaskOfTheSamplePlan() {
    let layout = PlanLayout(ChiefSamples.plan())
    #expect(layout.notTasks.map(\.id) == [7, 8, 9])
    #expect(layout.notTasks.map(\.text) == [
        "7 → Ideas", "8 → answered: Yes. Its checks passed 20 minutes ago.", "9 → asked: The accent of the Mac app, or the orange of 2?",
    ])
    #expect(layout.notTasksLine == "Not tasks: 7 → Ideas, 8 → answered: Yes. Its checks passed 20 minutes ago., 9 → asked: The accent of the Mac app, or the orange of 2?")
    // The question waits for the owner: the page has a field for its answer.
    #expect(layout.notTasks.last?.item.kind == .questionForOwner && layout.notTasks.last?.item.answer.isEmpty == true)
    // The seven tasks are all in a box, once.
    let boxed = layout.columns.flatMap(\.boxes).flatMap(numbers).sorted()
    #expect(boxed == ["1", "10", "2", "3", "4", "5", "6"])
}

// MARK: - A chain

@Test func a3000_aChainOfThreeLanesReadsLeftToRightWhateverTheOrderOfThePlan() {
    // The proposed sample: Talk button, then Length of a talk, then Search the talks.
    let sample = ChiefSamples.proposedPlan()
    let chain = PlanLayout(sample)
    #expect(chain.columns.map(\.lane.title) == ["Talk button", "Length of a talk", "Search the talks"])
    #expect(chain.columns.map(\.afterTitle) == ["", "Talk button", "Length of a talk"])

    for order in [[0, 1, 2], [2, 1, 0], [1, 2, 0], [2, 0, 1], [0, 2, 1], [1, 0, 2]] {
        var plan = sample
        plan.lanes = order.map { sample.lanes[$0] }
        let layout = PlanLayout(plan)
        #expect(layout.columns.map(\.id) == chain.columns.map(\.id), "\(order)")
        // Two arrows between lanes: each from the last box of a lane to the first of the next.
        #expect(layout.arrows.filter(\.betweenLanes) == [
            PlanLayout.Arrow(from: "step:lane-talk-button:0", to: "task:lane-talk-length:talks-task-2", betweenLanes: true),
            PlanLayout.Arrow(from: "step:lane-talk-length:0", to: "task:lane-talk-search:talks-task-3", betweenLanes: true),
        ], "\(order)")
        #expect(layout == chain, "\(order)")
    }
    #expect(chain.notTasksLine == "Not tasks: 4 → Ideas")
}

@Test func a3000_theLanesAfterOneLaneFollowItInTheOrderOfThePlan() {
    // A fork: b and d are after a; c is after b; e is after none.
    let layout = PlanLayout(plan([lane("e"), lane("d", after: "a"), lane("c", after: "b"), lane("b", after: "a"), lane("a")]))
    #expect(layout.columns.map(\.id) == ["e", "a", "d", "b", "c"])
    let places = Dictionary(layout.columns.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    for column in layout.columns where !column.lane.afterLaneID.isEmpty {
        #expect((places[column.id] ?? -1) > (places[column.lane.afterLaneID] ?? 99), "\(column.id)")
    }
    #expect(layout.arrows.filter(\.betweenLanes).count == 3)
}

@Test func a3000_aLaneAfterALaneThatIsNotThereAndALaneAfterItselfKeepTheirPlace() {
    let layout = PlanLayout(plan([lane("a", after: "gone"), lane("b", after: "b"), lane("c")]))
    #expect(layout.columns.map(\.id) == ["a", "b", "c"])
    #expect(layout.columns.map(\.afterTitle) == ["", "", ""])
    #expect(layout.arrows.filter(\.betweenLanes).isEmpty)
}

@Test func a3000_aCircleStillGetsItsColumns() {
    // The engine refuses a circle (8.3 rule 4). A layout must not hang on one, nor lose a lane.
    let layout = PlanLayout(plan([lane("a", after: "c"), lane("b", after: "a"), lane("c", after: "b"), lane("free")]))
    #expect(layout.columns.map(\.id) == ["free", "a", "b", "c"])
    #expect(Set(layout.columns.map(\.id)).count == 4)
}

@Test func a3000_twoLanesWithOneIDBothGetAColumn() {
    let layout = PlanLayout(plan([lane(""), lane(""), lane("x"), lane("x")]))
    #expect(layout.columns.count == 4)
}

// MARK: - The boxes

@Test func a3000_theBoxesOfALane() {
    // No task and no step: a column with no box, and no arrow to it.
    let empty = PlanLayout(plan([lane("a", tasks: [], steps: []), lane("b", after: "a")]))
    #expect(empty.columns.map(\.boxes.count) == [0, 1])
    #expect(empty.arrows.isEmpty)
    // A queue with no task has no box for it; its steps stay.
    let bare = PlanLayout(plan([lane("q", tasks: [], steps: [.ownerTest], queue: true)]))
    #expect(bare.columns[0].boxes.map(\.id) == ["step:q:0"])
    // A queue of one task is still a queue.
    let one = PlanLayout(plan([lane("q", tasks: ["only"], queue: true)]))
    if case .queue(let lines) = one.columns[0].boxes[0].kind { #expect(lines.count == 1) } else { Issue.record("not a queue") }
    // A lane with steps only: its first step takes the arrow of the lane before.
    let steps = PlanLayout(plan([lane("a"), lane("b", after: "a", tasks: [], steps: [.review, .ownerTest])]))
    #expect(steps.arrows == [
        PlanLayout.Arrow(from: "step:b:0", to: "step:b:1", betweenLanes: false), PlanLayout.Arrow(from: "task:a:a-t", to: "step:b:0", betweenLanes: true),
    ])
    // A task with no ID yet is named by its place, so two of them are two boxes.
    var draft = lane("a", tasks: [])
    draft.tasks = [BNPlanTask(), BNPlanTask()]
    #expect(PlanLayout(plan([draft])).columns[0].boxes.map(\.id) == ["task:a:#0", "task:a:#1"])
}

@Test func a3000_aDroppedTaskAndAStepThatIsOffKeepTheirBox() {
    var only = lane("a", tasks: ["one", "two"], steps: [.ownerTest])
    only.tasks[0].state = .dropped
    only.steps[0].state = .off
    let layout = PlanLayout(plan([only]))
    #expect(layout.columns[0].boxes.count == 3)
    guard case .task(let line) = layout.columns[0].boxes[0].kind, case .step(let step) = layout.columns[0].boxes[2].kind else {
        Issue.record("the boxes are not a task and a step")
        return
    }
    #expect(PlanWords.word(line.task.state).label == "Dropped" && PlanWords.word(step).label == "Off")
}

@Test func a3000_aPlanWithNoLaneAndNoItem() {
    let layout = PlanLayout(BNPlan())
    #expect(layout.columns.isEmpty && layout.arrows.isEmpty && layout.notTasks.isEmpty && layout.notTasksLine == "")
}

@Test func a3000_theItemsThatAreNotTasksComeInTheOrderOfTheirNumbers() {
    var plan = BNPlan()
    for (number, kind) in [(UInt32(5), BNPlanItemKind.idea), (2, .notPlaced), (3, .task), (1, .questionToChief)] {
        var item = BNPlanItem()
        item.number = number
        item.kind = kind
        plan.items.append(item)
    }
    #expect(PlanLayout(plan).notTasks.map(\.text) == ["1 → answered", "2 → not placed", "5 → Ideas"])
}
