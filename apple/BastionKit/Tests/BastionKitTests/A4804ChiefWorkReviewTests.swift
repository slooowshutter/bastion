import Foundation
import Testing
@testable import BastionKit

@Test func a4804_ideasCanBeApprovedWithoutCreatingAWorkerLane() throws {
    let plan = BNPlan.with {
        $0.planID = BastionID.make()
        $0.threadID = BastionID.make()
        $0.requiresWorkerReports = true
        $0.workRevision = Data(BastionID.make().utf8)
        $0.state = .proposed
        $0.changedMs = 1
        $0.items = [.with { $0.number = 1; $0.kind = .idea; $0.said = "Save a shortcut idea" }]
    }
    let start = try #require(ChiefWork.start(plan))
    #expect(start.workRevision == plan.workRevision)
}

@Test func a4804_codexDefaultEffortsCannotRuleOutAnotherModel() {
    let agent = BNAgent.with { $0.kind = .codex; $0.agentID = "codex" }
    let lane = BNPlanLane.with {
        $0.state = .waiting
        $0.agent = agent.agentID
        $0.model = "other"
        $0.effort = "high"
    }
    let list = BNModelList.with {
        $0.models = [.with { $0.id = "default" }, .with { $0.id = lane.model }]
        $0.efforts = ["low"]
    }
    #expect(ChiefWork.routeIssue(lane, agents: [agent], list: list) == nil)
}

@Test func a4804_priorAssignmentsAreSelectableOnlyInTheThreadHistory() throws {
    let target = BNReadChiefWork.with { $0.threadID = BastionID.make() }
    let link = BNChiefWorkLink.with { $0.kind = .action; $0.actionID = BastionID.make() }
    let message = BNChiefWorkLink.with {
        $0.kind = .message
        $0.chatID = target.threadID
        $0.promptID = BastionID.make()
    }
    let request = BNChiefRequest.with {
        $0.requestID = BastionID.make()
        $0.threadID = target.threadID
        $0.revision = Data(BastionID.make().utf8)
        $0.title = "Report"
        $0.links = [message]
    }
    var page = BNChiefWork.with {
        $0.target = target
        $0.selectionRevision = request.revision
        $0.checkedMs = 2
        $0.requests = [request]
        $0.work = [.with {
            $0.link = link
            $0.title = "Worker assignment"
            $0.attempt.promptID = link.actionID
            $0.attempt.startedMs = 1
        }]
    }
    #expect(try ChiefWork.accepts(page, for: target))
    let source = try #require(ChiefLinkChoice.assignments(page).first)
    let change = try #require(ChiefWork.change(.attach, in: page, request: request, link: source.source))
    #expect(change.link == link)
    page.work[0].attempt.promptID = BastionID.make()
    #expect(try !ChiefWork.accepts(page, for: target))
    page.work[0].attempt.originalPromptID = link.actionID
    page.work[0].attempt.reportOnly = true
    #expect(try ChiefWork.accepts(page, for: target))
    page.target.requestID = request.requestID
    #expect(try !ChiefWork.accepts(page, for: page.target))
    page.target = target
    page.target.chatID = message.chatID
    page.target.promptID = message.promptID
    #expect(try !ChiefWork.accepts(page, for: page.target))
}

@Test func a4804_pickerDoesNotUseAnAssignmentChatTitleAsItsLabel() throws {
    let thread = BastionID.make()
    let action = BastionID.make()
    var state = WorkState()
    state.chief.actions = [.with {
        $0.threadID = thread
        $0.actionID = action
        $0.kind = .send
        $0.chatTitle = "First line of a private prompt"
    }]
    let choice = try #require(ChiefLinkChoice.sources(state, thread: thread).first)
    #expect(choice.label == "Assignment " + action)
}
