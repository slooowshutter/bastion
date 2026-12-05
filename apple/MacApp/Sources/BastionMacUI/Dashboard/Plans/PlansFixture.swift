import AppKit
import BastionKit

// Card A3004. The page "Plans" in the fixture window (`BastionApp --fixture
// --dashboard plans`): the plans of the fixture's Chief (`ChiefFixture`, on
// for this page), with the project "Bastion" that they work in named on the
// fixture's Home Mac. `--plans <what>` puts one plan in front for a picture,
// on a host in memory that answers the commands of a plan as an engine would
// (`ChiefSampleHost`):
//
//   --plans proposed   the ten things of docs/TODO.md 93.8 before the yes: Start, and "2 waits for your answer to 9"
//   --plans running    the same plan 28 minutes after the yes (`ChiefSamples.plan`)
//   --plans changed    the plan that Chief changed after the yes: "Chief changed the plan" and "Yes, go on"
//   --plans states     a plan of eight lanes, each in a state the three of the walk do not show
//   --plans empty      a host with no plan
//
// A fixture window whose Chief is off has a host with no plan.

@MainActor
enum PlansFixture {
    static let flag = "--plans"

    enum Case: String, CaseIterable {
        case proposed, running, changed, states, empty
    }

    /// The plan of eight lanes.
    static let statesPlanID = "plan-release"

    /// The word after `--plans` in `arguments`.
    static func choice(_ arguments: [String] = CommandLine.arguments) -> Case? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return Case(rawValue: arguments[index + 1])
    }

    /// Gives the page of the fixture's `model` its commands, and the plan the picture asks for in front.
    static func attach(_ plans: DashboardPlans, to model: DashboardModel, arguments: [String] = CommandLine.arguments) {
        guard let base = DashboardCommands.of(model) else { return }
        let asked = choice(arguments)
        let chiefOn = model.owner?.chiefSample?.isOn == true
        if chiefOn, asked == nil || asked == .running || asked == .changed {
            // The window's own Chief answers, as it answers "Needs you" and the strip of a chat.
            plans.source = DashboardCommands(
                hosts: { named(base.hosts()) }, isReady: base.isReady,
                send: { hostID, command, done in
                    if hostID != Fixture.workHostID, let answer = PlansSampleHost.none(command) { return done(answer) }
                    base.send(hostID, command, done)
                },
                modelLists: base.modelLists)
        } else {
            let host = PlansSampleHost(plans: Self.plans(asked))
            plans.source = DashboardCommands(
                hosts: { named(base.hosts()).map { item in item.chip.id == Fixture.workHostID ? host.on(item) : item } },
                isReady: base.isReady,
                send: { hostID, command, done in
                    if let answer = hostID == Fixture.workHostID ? host.answer(command) : PlansSampleHost.none(command) { return done(answer) }
                    base.send(hostID, command, done)
                },
                modelLists: base.modelLists)
        }
        switch asked {
        case .proposed?, .running?: plans.show(planID: ChiefSamples.planID)
        case .changed?: plans.show(planID: ChiefSamples.changedPlanID)
        case .states?: plans.show(planID: statesPlanID)
        case .empty?, nil: break
        }
    }

    /// The plans of the host in memory for `asked`.
    static func plans(_ asked: Case?) -> [BNPlan] {
        switch asked {
        case nil, .empty?: []
        case .proposed?: [walkProposed(), ChiefSamples.proposedPlan(), ChiefSamples.changedPlan()]
        case .running?, .changed?: [ChiefSamples.proposedPlan(), ChiefSamples.plan(), ChiefSamples.changedPlan()]
        case .states?: [statesPlan(), ChiefSamples.proposedPlan(), ChiefSamples.plan(), ChiefSamples.changedPlan()]
        }
    }

    /// The fixture's Home Mac with the project of the sample's plans: their lanes name it.
    static func named(_ hosts: [WorkHost]) -> [WorkHost] {
        hosts.map { item in
            guard item.chip.id == Fixture.workHostID, !item.work.projects.contains(where: { $0.projectID == ChiefSamples.workProjectID }) else {
                return item
            }
            var work = item.work
            var project = BNProject()
            project.projectID = ChiefSamples.workProjectID
            project.name = "Bastion"
            project.folderName = "bastion"
            project.kind = .git
            work.projects.append(project)
            return WorkHost(chip: item.chip, work: work)
        }
    }

    // MARK: The plans of the pictures

    /// The ten things of the walk as Chief shows them before the yes: every lane, task and step waiting, no workspace,
    /// 9 not answered, and 7 not saved to Ideas yet (CONTRACTS-30.md 8.4).
    static func walkProposed(nowMs: UInt64 = ChiefSamples.nowMs) -> BNPlan {
        var plan = ChiefSamples.plan(nowMs: nowMs)
        plan.state = .proposed
        plan.createdMs = nowMs - 2 * 60_000
        plan.changedMs = plan.createdMs
        plan.startedMs = 0
        for index in plan.items.indices {
            plan.items[index].ideaID = ""
            plan.items[index].answer = ""
        }
        for lane in plan.lanes.indices {
            plan.lanes[lane].state = .waiting
            plan.lanes[lane].workspaceID = ""
            plan.lanes[lane].chatID = ""
            plan.lanes[lane].pullRequestURL = ""
            plan.lanes[lane].waits = ""
            plan.lanes[lane].problem = ""
            for task in plan.lanes[lane].tasks.indices { plan.lanes[lane].tasks[task].state = .waiting }
            for step in plan.lanes[lane].steps.indices {
                var fresh = BNPlanStep()
                fresh.kind = plan.lanes[lane].steps[step].kind
                fresh.agent = plan.lanes[lane].steps[step].agent
                fresh.state = .waiting
                plan.lanes[lane].steps[step] = fresh
            }
        }
        return plan
    }

    /// "Release week": eight lanes that show the states the walk does not: failed by a review, reviewing, waiting for
    /// a lane to merge, merged, starting, stopped, dropped, and failed by a turn. A queue with a dropped task, a step
    /// switched off and a failed task among them.
    static func statesPlan(nowMs: UInt64 = ChiefSamples.nowMs) -> BNPlan {
        let minute: UInt64 = 60_000
        var plan = BNPlan()
        plan.planID = statesPlanID
        plan.threadID = ChiefSamples.planThreadID
        plan.title = "Release week"
        plan.state = .running
        plan.createdMs = nowMs - 3 * 60 * minute
        plan.startedMs = nowMs - 170 * minute
        plan.changedMs = plan.startedMs
        plan.cost = "8 workspaces, 3 at once, 8 PRs. 12 tasks."
        let said = [
            "The billing totals are off by a cent", "Let me search my talks", "Show where each idea is", "The onboarding still says Pitwall",
            "Share from the phone's share sheet", "Passkeys, finally", "Bastion in the car", "Warn me of a sign-in from a new device",
            "The onboarding button says Next twice", "Fix the typo on the last onboarding page", "And the title of step two", "Search inside a talk too",
        ]
        plan.items = said.enumerated().map { index, words in
            var item = BNPlanItem()
            item.number = UInt32(index + 1)
            item.said = words
            item.kind = .task
            return item
        }

        var billing = lane("lane-billing", "Billing totals", .failed, workspace: "ws-rel-billing")
        billing.tasks = [task(1, "Round the totals once", "bug", "M", .done)]
        var review = step(.review, .failed)
        review.agent = "codex"
        review.rounds = 1
        review.chatID = "chat-rel-billing-review"
        review.note = "Stop: the totals still round each line, not the sum."
        billing.steps = [review, step(.ownerTest, .waiting)]
        billing.problem = "The review said stop: the totals still round each line, not the sum."

        var search = lane("lane-search", "Search the talks", .review, workspace: "ws-rel-search")
        search.tasks = [task(2, "Search the talks", "feature", "L", .done), task(12, "Search inside a talk", "feature", "M", .done)]
        var reviewing = step(.review, .running)
        reviewing.agent = "codex"
        reviewing.rounds = 1
        reviewing.chatID = "chat-rel-search-review"
        search.steps = [reviewing, step(.ownerTest, .waiting)]

        var badge = lane("lane-badge", "Where each idea is", .waiting, workspace: "")
        badge.afterLaneID = search.laneID
        badge.why = "Where each idea is after Search the talks: both change Ideas/IdeaScreen.swift"
        badge.waits = "waits for Search the talks to merge"
        badge.tasks = [task(3, "Badge of an idea", "feature", "M", .waiting)]
        badge.steps = [step(.ownerTest, .waiting)]

        var onboarding = lane("lane-onboarding", "Onboarding copy", .merged, workspace: "ws-rel-onboarding")
        onboarding.queue = true
        onboarding.pullRequestURL = ChiefSamples.pullRequest(170)
        onboarding.tasks = [
            task(4, "Pitwall → Bastion", "copy", "S", .done), task(9, "One Next, not two", "copy", "S", .done),
            task(10, "Typo on the last page", "copy", "S", .done), task(11, "Title of step two", "copy", "S", .dropped),
        ]
        onboarding.steps = [step(.ownerTest, .done)]

        var share = lane("lane-share", "Share sheet", .starting, workspace: "")
        share.tasks = [task(5, "Share into an idea", "feature", "L", .waiting, highRisk: true)]
        share.steps = [step(.review, .waiting), step(.ownerTest, .waiting)]

        var passkeys = lane("lane-passkeys", "Passkeys", .stopped, workspace: "ws-rel-passkeys")
        passkeys.tasks = [task(6, "Sign in with a passkey", "feature", "L", .waiting, highRisk: true)]
        passkeys.steps = [step(.review, .waiting), step(.ownerTest, .off)]

        var car = lane("lane-car", "Car mode", .dropped, workspace: "")
        car.tasks = [task(7, "A screen for the car", "research", "M", .dropped)]
        car.steps = [step(.ownerTest, .off)]

        var alerts = lane("lane-alerts", "Sign-in alerts", .failed, workspace: "ws-rel-alerts")
        var failed = task(8, "Warn of a new device", "feature", "M", .failed, highRisk: true)
        failed.problem = "The turn failed: the agent stopped at its limit."
        alerts.tasks = [failed]
        alerts.steps = [step(.review, .waiting), step(.ownerTest, .waiting)]
        alerts.problem = "Task 8 failed."

        plan.lanes = [billing, search, badge, onboarding, share, passkeys, car, alerts]
        return plan
    }

    private static func lane(_ id: String, _ title: String, _ state: BNPlanLaneState, workspace: String) -> BNPlanLane {
        var lane = BNPlanLane()
        lane.laneID = id
        lane.title = title
        lane.projectID = ChiefSamples.workProjectID
        lane.agent = "claude"
        lane.model = "opus"
        lane.state = state
        lane.workspaceID = workspace
        if !workspace.isEmpty { lane.chatID = "chat-" + workspace.dropFirst("ws-".count) }
        return lane
    }

    private static func task(
        _ number: UInt32, _ title: String, _ kind: String, _ size: String, _ state: BNPlanTaskState, highRisk: Bool = false
    ) -> BNPlanTask {
        var task = BNPlanTask()
        task.taskID = "rel-task-\(number)"
        task.items = [number]
        task.title = title
        task.kind = kind
        task.size = size
        task.highRisk = highRisk
        task.prompt = "\(title). Change only what this needs, and run the project's own check."
        task.state = state
        return task
    }

    private static func step(_ kind: BNPlanStepKind, _ state: BNPlanStepState) -> BNPlanStep {
        var step = BNPlanStep()
        step.kind = kind
        step.state = state
        return step
    }
}

/// A host in memory for the pictures: Chief's sample with the plans a picture asks for, answering as an engine would.
@MainActor
final class PlansSampleHost {
    private var host: ChiefSampleHost

    init(plans: [BNPlan]) {
        host = ChiefSampleHost(nowMs: ChiefSamples.nowMs, opened: true, plans: plans)
    }

    /// The fixture's Home Mac with this host's plans, as its `host` stream would give them.
    func on(_ item: WorkHost) -> WorkHost {
        var work = item.work
        work.chief.plans = host.state.plans
        return WorkHost(chip: item.chip, work: work)
    }

    /// The fixture's other Macs: engines of part 30 with no plan. `nil` for a command that is not of a plan.
    static func none(_ command: BNCommand.OneOf_Body) -> DashboardCommands.Answer? {
        switch command {
        case .listPlans: .success(.plans(BNPlans()))
        case .readPlan, .changePlan, .startPlan, .stopPlan: .failure(DashboardCommandFailure("This plan is not on the host."))
        default: nil
        }
    }

    /// The answer to a command of part 30; `nil` for a command of another part.
    func answer(_ command: BNCommand.OneOf_Body) -> DashboardCommands.Answer? {
        guard ChiefSampleHost.isCommand(command), let answer = host.answer(command, nowMs: ChiefSamples.nowMs) else { return nil }
        if case .error(let error) = answer.result { return .failure(DashboardCommandFailure(error.message)) }
        return .success(answer.result)
    }
}
