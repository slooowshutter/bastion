import Foundation

// Card A3000 (CONTRACTS-30.md 10.1 point 2, 10.5 and docs/TODO.md 93.5). A
// plan as both apps draw it: one column for each lane, read from top to
// bottom; in a column a box for each task, or one box for a queue with its
// tasks inside, then a dashed box for each step; an arrow for each "after";
// and under the graph the items that are not tasks. The Mac puts the columns
// side by side, the iPhone one under the other (11.2). A pure function of
// the plan: no size and no color here.

/// A plan laid out.
public struct PlanLayout: Equatable, Sendable {
    /// One task in a box.
    public struct TaskLine: Equatable, Sendable, Identifiable {
        public var task: BNPlanTask
        /// `PlanWords.number(of:)`: "4", or "4, 5".
        public var number: String
        /// `PlanWords.waits`: "waits for your answer to 9", or empty.
        public var waits: String

        public var id: String { task.taskID }
    }

    /// One box of a column.
    public struct Box: Equatable, Sendable, Identifiable {
        public enum Kind: Equatable, Sendable {
            case task(TaskLine)
            /// A queue: its tasks, in the order they run. Never empty.
            case queue([TaskLine])
            /// A review, or a test by the owner.
            case step(BNPlanStep)
        }

        /// `task:<lane_id>:<task_id>`, `queue:<lane_id>` or
        /// `step:<lane_id>:<n>`, `n` the place of the step in its lane. In
        /// a plan that the engine checked (its IDs are unique, 8.3 rule 7)
        /// no two boxes have the same.
        public var id: String
        public var laneID: String
        public var kind: Kind
        /// The place of its column in `columns`, and its place in the
        /// column, both from 0.
        public var column: Int
        public var row: Int

        /// A step is drawn dashed (docs/TODO.md 93.5).
        public var isDashed: Bool {
            if case .step = kind { true } else { false }
        }
    }

    /// One lane.
    public struct Column: Equatable, Sendable, Identifiable {
        /// The lane, with its title, project, agent, state, `why` and `waits`.
        public var lane: BNPlanLane
        /// Top to bottom. A lane with no task and no step has none.
        public var boxes: [Box]
        /// The title of the lane that it is after, for "after <title>"
        /// (`PlanWords.after`). Empty: it is after none, or after a lane
        /// that the plan does not have.
        public var afterTitle: String

        public var id: String { lane.laneID }
    }

    /// "After": the box at the head runs once the box at the tail is done.
    public struct Arrow: Equatable, Sendable {
        /// The IDs of the two boxes.
        public var from: String
        public var to: String
        /// False: the next box of one lane. True: from the last box of a
        /// lane to the first box of the lane that is after it.
        public var betweenLanes: Bool
    }

    /// One item that is not a task.
    public struct NotTask: Equatable, Sendable, Identifiable {
        public var item: BNPlanItem
        /// `PlanWords.notTask`: "7 → Ideas", "9 → asked: …".
        public var text: String

        public var id: UInt32 { item.number }
    }

    /// The lanes, left to right: a lane sits right of the lane it is after.
    public var columns: [Column]
    /// First the arrows inside each column, in the order of the columns,
    /// then those between lanes.
    public var arrows: [Arrow]
    /// The items that are not tasks, in the order of their numbers.
    public var notTasks: [NotTask]

    /// Lays out `plan`.
    ///
    /// **The order of the columns.** A lane with no `after_lane_id`, or
    /// with one that names no lane of the plan (or itself), keeps the order
    /// of the plan. Right after a lane come the lanes that are after it, in
    /// the order of the plan, each followed by its own. So a chain reads
    /// left to right whatever the order of the plan. The engine refuses a
    /// circle (8.3 rule 4); the lanes of one still get a column, after all
    /// the others, in the order of the plan.
    ///
    /// **The boxes.** A lane with `queue`: one `.queue` box with all its
    /// tasks (none when it has no task). Any other lane: one `.task` box
    /// for each task. Then one `.step` box for each step, in the order of
    /// the lane. A dropped task and a step that is off keep their box: its
    /// state says so, and the owner can switch a step on again.
    ///
    /// **The arrows.** One from each box to the next of its column. One
    /// from the last box of a lane to the first box of each lane that is
    /// after it, when both have a box.
    public init(_ plan: BNPlan) {
        let lanes = Self.ordered(plan.lanes)
        let titles = Dictionary(plan.lanes.map { ($0.laneID, $0.title) }, uniquingKeysWith: { first, _ in first })

        var columns: [Column] = []
        for (column, lane) in lanes.enumerated() {
            var boxes: [Box] = []
            func add(_ id: String, _ kind: Box.Kind) {
                boxes.append(Box(id: id, laneID: lane.laneID, kind: kind, column: column, row: boxes.count))
            }
            let lines = lane.tasks.map { TaskLine(task: $0, number: PlanWords.number(of: $0), waits: PlanWords.waits($0, items: plan.items)) }
            if lane.queue {
                if !lines.isEmpty { add("queue:\(lane.laneID)", .queue(lines)) }
            } else {
                for (index, line) in lines.enumerated() {
                    // A task with no ID yet is named by its place.
                    add("task:\(lane.laneID):\(line.task.taskID.isEmpty ? "#\(index)" : line.task.taskID)", .task(line))
                }
            }
            for (index, step) in lane.steps.enumerated() { add("step:\(lane.laneID):\(index)", .step(step)) }
            let after = lane.afterLaneID == lane.laneID ? "" : titles[lane.afterLaneID] ?? ""
            columns.append(Column(lane: lane, boxes: boxes, afterTitle: after))
        }

        var arrows: [Arrow] = []
        for column in columns {
            for (from, to) in zip(column.boxes, column.boxes.dropFirst()) {
                arrows.append(Arrow(from: from.id, to: to.id, betweenLanes: false))
            }
        }
        let byLane = Dictionary(columns.map { ($0.lane.laneID, $0) }, uniquingKeysWith: { first, _ in first })
        for column in columns {
            let before = column.lane.afterLaneID
            guard before != column.lane.laneID, let from = byLane[before]?.boxes.last, let to = column.boxes.first else { continue }
            arrows.append(Arrow(from: from.id, to: to.id, betweenLanes: true))
        }

        self.columns = columns
        self.arrows = arrows
        self.notTasks = plan.items.sorted { $0.number < $1.number }.compactMap { item in
            PlanWords.notTask(item).map { NotTask(item: item, text: $0) }
        }
    }

    /// The line of what is not a task, as one text (docs/TODO.md 93.8):
    /// "Not tasks: 7 → Ideas, 8 → answered: …". Empty when every item is a
    /// task.
    public var notTasksLine: String {
        notTasks.isEmpty ? "" : "Not tasks: " + notTasks.map(\.text).joined(separator: ", ")
    }

    /// The box with that ID.
    public func box(_ id: String) -> Box? {
        for column in columns {
            if let box = column.boxes.first(where: { $0.id == id }) { return box }
        }
        return nil
    }

    /// The lanes in the order of the columns. Every lane gets a place, also
    /// one whose ID another lane has.
    private static func ordered(_ lanes: [BNPlanLane]) -> [BNPlanLane] {
        let known = Set(lanes.map(\.laneID))
        var placed = Set<Int>()
        var order: [BNPlanLane] = []

        func place(_ index: Int) {
            guard placed.insert(index).inserted else { return }
            let lane = lanes[index]
            order.append(lane)
            guard !lane.laneID.isEmpty else { return }
            for (next, other) in lanes.enumerated() where other.afterLaneID == lane.laneID && other.laneID != lane.laneID { place(next) }
        }
        // The lanes that are after none: each with its chain behind it.
        for (index, lane) in lanes.enumerated()
        where lane.afterLaneID.isEmpty || lane.afterLaneID == lane.laneID || !known.contains(lane.afterLaneID) {
            place(index)
        }
        // What is left is in a circle.
        for index in lanes.indices { place(index) }
        return order
    }
}
