import BastionKit
import SwiftUI

// Card A3012. The plans of `ChiefSamples` as the plan screen shows them, for
// the pictures and the tests: the plan of the walk that runs, the plan that
// waits for Start, and the plan that Chief changed after the yes, which waits
// for "Yes, go on". On Home Mac, whose project Bastion holds the lanes'
// workspaces, and whose Claude Code lists the models by their names, as
// `list_models` gives them.

@MainActor
enum PlanSample {
    /// The Mac of the sample.
    static let recordID = "sample-home"

    static var running: PlanValues { values(ChiefSamples.plan()) }
    static var proposed: PlanValues { values(ChiefSamples.proposedPlan()) }
    static var changed: PlanValues { values(ChiefSamples.changedPlan()) }

    /// `plan` on the sample Mac.
    static func values(_ plan: BNPlan, sending: PlanCommand? = nil, failure: String? = nil, off: Bool = false) -> PlanValues {
        PlanValues.of(
            plan: plan, missing: nil, work: work, recordID: recordID, models: models, machine: .home, off: off, sending: sending, failure: failure)
    }

    /// The lists of the sample Mac: the project Bastion, and the workspaces
    /// that the running lanes made.
    static var work: WorkState {
        var work = WorkState()
        var project = BNProject()
        project.projectID = ChiefSamples.workProjectID
        project.name = "Bastion"
        project.kind = .git
        work.projects = [project]
        work.workspaces = [("ws-plan-fixes", "kyoto"), ("ws-plan-ideas", "lima"), ("ws-plan-share", "oslo"), ("ws-plan-sessions", "quito")].map {
            var space = BNWorkspace()
            space.workspaceID = $0.0
            space.projectID = ChiefSamples.workProjectID
            space.name = $0.1
            space.state = .ready
            space.level = .chiefSteers
            return space
        }
        return work
    }

    /// Claude Code's models on the sample Mac.
    static var models: ModelLists {
        var list = BNModelList()
        list.models = [("opus", "Opus"), ("sonnet", "Sonnet")].map {
            var model = BNModelChoice()
            model.id = $0.0
            model.name = $0.1
            return model
        }
        var lists = ModelLists()
        lists.remember(list, host: recordID, agent: AgentKinds.claude.builtInID)
        return lists
    }
}
