import Foundation

// Card A3000 (CONTRACTS-30.md 2.3 and the card's point 3). The host of the
// fixtures for Chief: it holds the sample of `ChiefSamples` and answers the
// nine commands of part 30 at once, as an engine would, with the events
// that an engine would publish. It has no agent and no clock: nothing runs
// by itself, and every time is the `nowMs` of its caller. A value with no
// connection: the fixture host of each app keeps one, sends its events down
// its own `host` stream, and both apps then show the same sample.

public struct ChiefSampleHost: Equatable, Sendable {
    /// The answer to one command.
    public struct Answer: Equatable, Sendable {
        /// The result of the command: its arm of 2.3, or `error`.
        public var result: BNCommandResult.OneOf_Result
        /// What the host publishes on its `host` stream, in order. Empty
        /// for a read and for a refusal.
        public var events: [BNHostEvent.OneOf_Event]
    }

    /// `nil` until `open_chief`, or a raise of a level, made Chief's project.
    public private(set) var home: BNChiefHome?
    /// Chief's project, its workspace and its two threads: in the lists of
    /// the host once `home` is set.
    public let project: BNProject
    public let workspace: BNWorkspace
    public let threads: [BNChat]
    /// Every action, item and plan, also those that left their open set.
    public private(set) var actions: [BNChiefAction]
    public private(set) var items: [BNChiefItem]
    public private(set) var plans: [BNPlan]
    /// The other workspaces of the host, whose level `set_workspace_level`
    /// changes.
    public private(set) var workspaces: [BNWorkspace]

    /// `workspaces`: those of the fixture that holds this host.
    /// `organizationID`: the organization of Chief's project. `opened`:
    /// Chief's project is there from the start, as on a host where Chief is
    /// in use; else the first `open_chief` makes it, with its two threads.
    /// `plans`: the plans of the host, for a picture of another state;
    /// `nil` gives the three of `ChiefSamples`.
    public init(
        nowMs: UInt64 = ChiefSamples.nowMs, organizationID: String = "", workspaces: [BNWorkspace] = [], opened: Bool = false,
        plans: [BNPlan]? = nil
    ) {
        project = ChiefSamples.project(organizationID: organizationID, nowMs: nowMs)
        workspace = ChiefSamples.workspace(nowMs: nowMs)
        threads = ChiefSamples.threads(nowMs: nowMs)
        actions = ChiefSamples.actions(nowMs: nowMs)
        items = ChiefSamples.items(nowMs: nowMs)
        self.plans =
            plans ?? [ChiefSamples.proposedPlan(nowMs: nowMs), ChiefSamples.plan(nowMs: nowMs), ChiefSamples.changedPlan(nowMs: nowMs)]
        self.workspaces = workspaces
        home = opened ? ChiefSamples.home : nil
    }

    // MARK: What an app sees

    /// What an app holds once it folded the snapshot and `afterSnapshot`.
    public var state: ChiefState {
        var snapshot = BNHostSnapshot()
        fill(&snapshot)
        var state = ChiefState(snapshot: snapshot)
        for case .chiefActionUpserted(let action) in afterSnapshot { state.fold(action) }
        return state
    }

    /// Puts the fields of part 30 into a snapshot: the home, the open
    /// actions, items and plans, and with a home Chief's project, its
    /// workspace and its threads in the lists.
    public func fill(_ snapshot: inout BNHostSnapshot) {
        snapshot.chiefActions = actions.filter(ChiefState.isOpen)
        snapshot.chiefItems = items.filter(ChiefState.isOpen)
        snapshot.plans = plans.filter(ChiefState.isOpen)
        guard let home else { return }
        snapshot.chief = home
        snapshot.projects.removeAll { $0.projectID == project.projectID }
        snapshot.projects.append(project)
        snapshot.workspaces.removeAll { $0.workspaceID == workspace.workspaceID }
        snapshot.workspaces.append(workspace)
        snapshot.chats.removeAll { chat in threads.contains { $0.chatID == chat.chatID } }
        snapshot.chats.append(contentsOf: threads)
    }

    /// The events that follow a snapshot: the actions that failed. A
    /// snapshot holds only the open ones (2.3), so an app learns a failed
    /// action from its event.
    public var afterSnapshot: [BNHostEvent.OneOf_Event] {
        actions.filter { $0.state == .failed }.map { .chiefActionUpserted($0) }
    }

    /// A workspace that the fixture made after this host: its level can
    /// change too. One that the host knows already keeps its level and its
    /// thread, and takes the rest of the record.
    public mutating func track(_ workspace: BNWorkspace) {
        guard workspace.workspaceID != self.workspace.workspaceID else { return }
        guard let index = workspaces.firstIndex(where: { $0.workspaceID == workspace.workspaceID }) else {
            workspaces.append(workspace)
            return
        }
        var kept = workspace
        kept.level = workspaces[index].level
        kept.chiefThreadID = workspaces[index].chiefThreadID
        workspaces[index] = kept
    }

    // MARK: The nine commands

    /// True for the nine commands of part 30 (2.3), which `answer` answers.
    public static func isCommand(_ command: BNCommand.OneOf_Body) -> Bool {
        switch command {
        case .openChief, .setWorkspaceLevel, .decideChiefAction, .answerChiefItem, .readPlan, .listPlans, .changePlan, .startPlan, .stopPlan: true
        default: false
        }
    }

    /// Answers a command of part 30 at `nowMs`. `nil` for a command of
    /// another part.
    ///
    /// - `open_chief`: `chief`. The first one makes the project, the
    ///   workspace and the two threads.
    /// - `set_workspace_level`: `workspace`. Refused for Chief's own
    ///   workspace, for one that this host does not have and for no level.
    ///   A raise sets `chief_thread_id` to the newest thread when it is
    ///   empty, and makes Chief's project when it is not there (section 3
    ///   rule 3).
    /// - `decide_chief_action`: `chief_action`. Undo on a held action: it
    ///   is UNDONE. Send on a draft: it is DONE, with the owner's text when
    ///   he changed it. Drop on a draft: DROPPED. Any other pair is refused
    ///   (5.2 step 5).
    /// - `answer_chief_item`: `chief_item`. Refused for an answered item,
    ///   for a choice that the item does not offer, for a result or a test
    ///   with no choice, for "wrong" with no note and for a question with
    ///   neither a choice nor a note (section 7). The answer of a test
    ///   moves its lane: "works" ends the step and opens the PR of the
    ///   lane, which is then in review; "does_not_work" sends the lane back
    ///   to work with the note on its step.
    /// - `read_plan`: `plan`. `list_plans`: `plans`, newest first.
    /// - `change_plan`: `plan`, on a plan that is proposed or runs. A task
    ///   that did not start is dropped, and its lane with its last task. A
    ///   step that waits is switched off, and one that is off is switched
    ///   on. An answer goes to its question, and a lane that waited for it
    ///   goes on. The change is the owner's own (8.1): a plan that has his
    ///   yes keeps it (`started_ms` follows `changed_ms`), and one that
    ///   waits for a yes still waits. The cost line stays the sample's.
    /// - `start_plan`: `plan`, on a proposed plan, or on a running one that
    ///   waits for the yes to a change (`PlanWords.waitsForYes`). It runs
    ///   from now (`started_ms`): each idea with no ID yet gets one, and
    ///   each lane that waits starts its first task (or waits for the answer
    ///   that the task needs), unless it is after a lane that did not merge,
    ///   which it waits for. A lane that started already goes on as it is.
    ///   Refused on a plan that runs with the owner's yes.
    /// - `stop_plan`: `plan`. One lane, or with no lane every lane that did
    ///   not end, is STOPPED; with every lane ended the plan is STOPPED.
    /// - In a plan that runs, after a start, a change or a stop: a lane that
    ///   waits for a lane that ended FAILED, STOPPED or DROPPED is FAILED
    ///   with "It needed <title>, which did not merge." (8.5), and a plan
    ///   whose lanes all ended is DONE.
    public mutating func answer(_ command: BNCommand.OneOf_Body, nowMs: UInt64) -> Answer? {
        switch command {
        case .openChief:
            let events = open()
            return Answer(result: .chief(home ?? ChiefSamples.home), events: events)
        case .setWorkspaceLevel(let set):
            return setLevel(set)
        case .decideChiefAction(let decide):
            return decided(decide, nowMs: nowMs)
        case .answerChiefItem(let answer):
            return self.answer(answer, nowMs: nowMs)
        case .readPlan(let read):
            guard let plan = plans.first(where: { $0.planID == read.planID }) else { return Self.noPlan }
            return Answer(result: .plan(plan), events: [])
        case .listPlans:
            var list = BNPlans()
            list.plans = plans.sorted { $0.createdMs != $1.createdMs ? $0.createdMs > $1.createdMs : $0.planID < $1.planID }
            return Answer(result: .plans(list), events: [])
        case .changePlan(let change):
            return self.change(change, nowMs: nowMs)
        case .startPlan(let start):
            return self.start(start.planID, nowMs: nowMs)
        case .stopPlan(let stop):
            return self.stop(stop, nowMs: nowMs)
        default:
            return nil
        }
    }

    // MARK: - Private

    private static let noPlan = refusal(.notFound, "This plan is not on the host.")

    private static func refusal(_ code: BNErrorCode, _ message: String) -> Answer {
        var error = BNError()
        error.code = code
        error.message = message
        return Answer(result: .error(error), events: [])
    }

    /// Makes Chief's project when it is not there: the events of its
    /// project, its workspace and its threads.
    private mutating func open() -> [BNHostEvent.OneOf_Event] {
        guard home == nil else { return [] }
        home = ChiefSamples.home
        return [.projectUpserted(project), .workspaceUpserted(workspace)] + threads.map { .chatUpserted($0) }
    }

    private mutating func setLevel(_ set: BNSetWorkspaceLevel) -> Answer {
        guard set.workspaceID != workspace.workspaceID else { return Self.refusal(.failedPrecondition, "This is Chief's own project.") }
        guard let index = workspaces.firstIndex(where: { $0.workspaceID == set.workspaceID }) else {
            return Self.refusal(.notFound, "This workspace is not on the host.")
        }
        guard WorkspaceLevels.all.contains(set.level) else { return Self.refusal(.invalidArgument, "A workspace has one of the three levels.") }
        var events: [BNHostEvent.OneOf_Event] = []
        workspaces[index].level = set.level
        if set.level != .youSteer {
            events += open()
            if workspaces[index].chiefThreadID.isEmpty, let newest = threads.max(by: { $0.createdMs < $1.createdMs }) {
                workspaces[index].chiefThreadID = newest.chatID
            }
        }
        events.append(.workspaceUpserted(workspaces[index]))
        return Answer(result: .workspace(workspaces[index]), events: events)
    }

    private mutating func decided(_ decide: BNDecideChiefAction, nowMs: UInt64) -> Answer {
        guard let index = actions.firstIndex(where: { $0.actionID == decide.actionID }) else {
            return Self.refusal(.notFound, "This action is not on the host.")
        }
        switch (decide.decision, actions[index].state) {
        case (.undo, .held):
            actions[index].state = .undone
        case (.send, .draft):
            if decide.hasText { actions[index].text = decide.text }
            actions[index].state = .done
        case (.drop, .draft):
            actions[index].state = .dropped
        default:
            return Self.refusal(.failedPrecondition, "This action does not wait for that any more.")
        }
        actions[index].endedMs = nowMs
        return Answer(result: .chiefAction(actions[index]), events: [.chiefActionUpserted(actions[index])])
    }

    private mutating func answer(_ answer: BNAnswerChiefItem, nowMs: UInt64) -> Answer {
        guard let index = items.firstIndex(where: { $0.itemID == answer.itemID }) else {
            return Self.refusal(.notFound, "This item is not on the host.")
        }
        let item = items[index]
        guard ChiefState.isOpen(item) else { return Self.refusal(.failedPrecondition, "This item is answered already.") }
        let note = answer.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !answer.choiceID.isEmpty, !item.choices.contains(where: { $0.choiceID == answer.choiceID }) {
            return Self.refusal(.invalidArgument, "This item has no such choice.")
        }
        switch item.kind {
        case .result, .test:
            guard !answer.choiceID.isEmpty else { return Self.refusal(.invalidArgument, "Pick one of the two answers.") }
            if answer.choiceID == "wrong", note.isEmpty { return Self.refusal(.invalidArgument, "Say what is wrong.") }
        default:
            if answer.choiceID.isEmpty, note.isEmpty { return Self.refusal(.invalidArgument, "Pick an answer, or write one.") }
        }
        items[index].choiceID = answer.choiceID
        items[index].note = answer.note
        items[index].answeredMs = nowMs
        var events: [BNHostEvent.OneOf_Event] = [.chiefItemUpserted(items[index])]
        if item.kind == .test, let plan = tested(item, works: answer.choiceID == "works", note: answer.note, nowMs: nowMs) {
            events.append(.planUpserted(plan))
        }
        return Answer(result: .chiefItem(items[index]), events: events)
    }

    /// The owner tested a lane (8.5 step 5). The plan as it is then, or
    /// `nil` when the item names no lane whose test runs.
    private mutating func tested(_ item: BNChiefItem, works: Bool, note: String, nowMs: UInt64) -> BNPlan? {
        guard let planIndex = plans.firstIndex(where: { $0.planID == item.planID }),
            let laneIndex = plans[planIndex].lanes.firstIndex(where: { $0.laneID == item.laneID }),
            let stepIndex = plans[planIndex].lanes[laneIndex].steps.firstIndex(where: { $0.kind == .ownerTest && $0.state == .running })
        else { return nil }
        var lane = plans[planIndex].lanes[laneIndex]
        lane.steps[stepIndex].note = note
        lane.waits = ""
        if works {
            lane.steps[stepIndex].state = .done
            lane.state = .inReview
            if lane.pullRequestURL.isEmpty { lane.pullRequestURL = ChiefSamples.pullRequest(182) }
        } else {
            // The note went to the lane's chat: it works on it, and a new test follows.
            lane.steps[stepIndex].state = .waiting
            lane.steps[stepIndex].itemID = ""
            lane.state = .running
        }
        plans[planIndex].lanes[laneIndex] = lane
        return plans[planIndex]
    }

    private mutating func change(_ change: BNChangePlan, nowMs: UInt64) -> Answer {
        guard let index = plans.firstIndex(where: { $0.planID == change.planID }) else { return Self.noPlan }
        var plan = plans[index]
        guard ChiefState.isOpen(plan) else { return Self.refusal(.failedPrecondition, "This plan ended.") }
        let approved = plan.state == .running && !PlanWords.waitsForYes(plan)
        switch change.change {
        case .dropTaskID(let taskID)?:
            guard let lane = plan.lanes.firstIndex(where: { lane in lane.tasks.contains { $0.taskID == taskID } }),
                let task = plan.lanes[lane].tasks.firstIndex(where: { $0.taskID == taskID })
            else { return Self.refusal(.notFound, "This plan has no such task.") }
            guard Self.waits(plan.lanes[lane].tasks[task].state) else { return Self.refusal(.failedPrecondition, "This task started already.") }
            plan.lanes[lane].tasks[task].state = .dropped
            if plan.lanes[lane].tasks.allSatisfy({ $0.state == .dropped }) {
                plan.lanes[lane].state = .dropped
                plan.lanes[lane].waits = ""
            }
        case .step(let step)?:
            guard let lane = plan.lanes.firstIndex(where: { $0.laneID == step.laneID }) else {
                return Self.refusal(.notFound, "This plan has no such lane.")
            }
            guard let at = plan.lanes[lane].steps.firstIndex(where: { $0.kind == step.kind }) else {
                return Self.refusal(.notFound, "This lane has no such step.")
            }
            switch (step.on, plan.lanes[lane].steps[at].state) {
            case (true, .off): plan.lanes[lane].steps[at].state = .waiting
            case (false, .waiting), (false, .unspecified): plan.lanes[lane].steps[at].state = .off
            case (true, .waiting), (true, .unspecified), (false, .off): break
            default: return Self.refusal(.failedPrecondition, "This step started already.")
            }
        case .answer(let answer)?:
            guard let item = plan.items.firstIndex(where: { $0.number == answer.number && $0.kind == .questionForOwner }) else {
                return Self.refusal(.notFound, "This plan asks no such question.")
            }
            guard !answer.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return Self.refusal(.invalidArgument, "Write an answer.")
            }
            plan.items[item].answer = answer.answer
            // A lane that stood at the task of this question goes on (8.5 step 3).
            for lane in plan.lanes.indices where plan.lanes[lane].state == .needsYou {
                guard let next = plan.lanes[lane].tasks.firstIndex(where: { Self.waits($0.state) }),
                    plan.lanes[lane].tasks[next].waitsForItem == answer.number
                else { continue }
                plan.lanes[lane].tasks[next].state = .running
                plan.lanes[lane].state = .running
                plan.lanes[lane].waits = ""
            }
        case nil:
            return Self.refusal(.invalidArgument, "A change names a task, a step or an answer.")
        }
        plan.changedMs = nowMs
        // A change by hand is the owner's own (8.1): his yes stays; a plan that waits for one still waits.
        if approved { plan.startedMs = nowMs }
        return publish(plan, at: index, nowMs: nowMs)
    }

    private mutating func start(_ planID: String, nowMs: UInt64) -> Answer {
        guard let index = plans.firstIndex(where: { $0.planID == planID }) else { return Self.noPlan }
        var plan = plans[index]
        guard plan.state == .proposed || PlanWords.waitsForYes(plan) else {
            return Self.refusal(.failedPrecondition, "This plan started already.")
        }
        plan.state = .running
        plan.startedMs = nowMs
        // An idea is saved at the yes, not before; one that Chief added to a running plan at the next yes (8.4).
        for item in plan.items.indices where plan.items[item].kind == .idea && plan.items[item].ideaID.isEmpty {
            plan.items[item].ideaID = "idea-\(plan.planID)-\(plan.items[item].number)"
        }
        // A lane that started goes on as it is; one that waits starts now, or waits for the lane it is after.
        for lane in plan.lanes.indices where plan.lanes[lane].state == .waiting || plan.lanes[lane].state == .unspecified {
            let after = plan.lanes[lane].afterLaneID
            if after != plan.lanes[lane].laneID, let before = plan.lanes.first(where: { $0.laneID == after }), before.state != .merged {
                plan.lanes[lane].state = .waiting
                plan.lanes[lane].waits = "waits for \(before.title) to merge"
                continue
            }
            let slug = plan.lanes[lane].laneID
            plan.lanes[lane].workspaceID = "ws-\(slug)"
            plan.lanes[lane].chatID = "chat-\(slug)"
            plan.lanes[lane].waits = ""
            guard let first = plan.lanes[lane].tasks.firstIndex(where: { Self.waits($0.state) }) else { continue }
            let question = plan.lanes[lane].tasks[first].waitsForItem
            if question != 0, plan.items.first(where: { $0.number == question })?.answer.isEmpty == true {
                plan.lanes[lane].state = .needsYou
                plan.lanes[lane].waits = "waits for your answer to \(question)"
            } else {
                plan.lanes[lane].tasks[first].state = .running
                plan.lanes[lane].state = .running
            }
        }
        return publish(plan, at: index, nowMs: nowMs)
    }

    private mutating func stop(_ stop: BNStopPlan, nowMs: UInt64) -> Answer {
        guard let index = plans.firstIndex(where: { $0.planID == stop.planID }) else { return Self.noPlan }
        var plan = plans[index]
        guard ChiefState.isOpen(plan) else { return Self.refusal(.failedPrecondition, "This plan ended.") }
        if stop.laneID.isEmpty {
            for lane in plan.lanes.indices where !Self.ended(plan.lanes[lane].state) {
                plan.lanes[lane].state = .stopped
                plan.lanes[lane].waits = ""
            }
        } else {
            guard let lane = plan.lanes.firstIndex(where: { $0.laneID == stop.laneID }) else {
                return Self.refusal(.notFound, "This plan has no such lane.")
            }
            guard !Self.ended(plan.lanes[lane].state) else { return Self.refusal(.failedPrecondition, "This lane ended.") }
            plan.lanes[lane].state = .stopped
            plan.lanes[lane].waits = ""
        }
        if plan.state == .running { Self.failAfterUnmerged(&plan) }
        if plan.lanes.allSatisfy({ Self.ended($0.state) }) { plan.state = .stopped }
        return publish(plan, at: index, nowMs: nowMs)
    }

    /// Stores a plan that changed and answers it. In a plan that runs, a
    /// lane after one that ended without a merge fails; a plan whose lanes
    /// all ended has ended too.
    private mutating func publish(_ changed: BNPlan, at index: Int, nowMs: UInt64) -> Answer {
        var plan = changed
        if plan.state == .running { Self.failAfterUnmerged(&plan) }
        if plan.state == .running, plan.lanes.allSatisfy({ Self.ended($0.state) }) { plan.state = .done }
        if !ChiefState.isOpen(plan), plan.endedMs == 0 { plan.endedMs = nowMs }
        plans[index] = plan
        return Answer(result: .plan(plan), events: [.planUpserted(plan)])
    }

    /// A lane that waits for a lane that ended FAILED, STOPPED or DROPPED
    /// is FAILED, and so is the rest of its chain (8.5).
    private static func failAfterUnmerged(_ plan: inout BNPlan) {
        var changed = true
        while changed {
            changed = false
            for lane in plan.lanes.indices where plan.lanes[lane].state == .waiting || plan.lanes[lane].state == .unspecified {
                let after = plan.lanes[lane].afterLaneID
                guard after != plan.lanes[lane].laneID, let before = plan.lanes.first(where: { $0.laneID == after }),
                    before.state != .merged, ended(before.state)
                else { continue }
                plan.lanes[lane].state = .failed
                plan.lanes[lane].problem = "It needed \(before.title), which did not merge."
                plan.lanes[lane].waits = ""
                changed = true
            }
        }
    }

    /// A task that did not start.
    private static func waits(_ state: BNPlanTaskState) -> Bool {
        state == .waiting || state == .unspecified
    }

    /// MERGED, FAILED, STOPPED or DROPPED (8.5).
    private static func ended(_ state: BNPlanLaneState) -> Bool {
        switch state {
        case .merged, .failed, .stopped, .dropped: true
        default: false
        }
    }
}
