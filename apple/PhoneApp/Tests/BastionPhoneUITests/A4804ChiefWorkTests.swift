import Foundation
import BastionKit
import Testing
@testable import BastionPhoneUI

@Test @MainActor func a4804_phoneQuietModeRetainsWholeMixedGroupsAndOwnerReplies() {
    var state = ChatState()
    let turn = BastionID.make()
    let tool = BNItem.with { $0.itemID = "read"; $0.kind = .toolCall; $0.toolKind = .read; $0.status = .completed }
    var end = ChatTurn()
    end.completed = .with { $0.status = .completed }
    state.entries = [
        ChatEntry(id: "read", turnID: turn, tsMs: 1, body: .item(tool)),
        ChatEntry(id: "turn-" + turn, turnID: turn, tsMs: 2, body: .turn(end))
    ]
    let success = PhoneStep(id: "read", kind: .read, label: "Read", preview: "file")
    let failed = PhoneStep(id: "failed", kind: .run, label: "Run", preview: "check", status: .failed)
    let good = PhoneChatEntry(id: "read", block: .tool(title: "Read", status: "done", steps: [success]))
    let mixed = PhoneChatEntry(id: "mixed", block: .tool(title: "Two calls", status: "failed", steps: [success, failed]))
    let answer = PhoneChatEntry(id: "answer", block: .agentText([.plain("The fixture is missing.")]))
    let rows = [good, mixed, answer]
    #expect(PhoneChiefWork.visible(rows, in: state) == [mixed, answer])
    state.entries.removeLast()
    #expect(PhoneChiefWork.visible(rows, in: state) == rows)
}

@Test func a4804_phoneClassifiesOnlyPlanEditsAsCheckedEdits() {
    let taskID = BastionID.make()
    let laneID = BastionID.make()
    #expect(PlanCommand.start.edit == nil)
    #expect(PlanCommand.stop(laneID: laneID).edit == nil)
    #expect(PlanCommand.drop(taskID: taskID).edit == .dropTaskID(taskID))
    let review = BNPlanStepSwitch.with { $0.laneID = laneID; $0.kind = .review; $0.on = true }
    #expect(PlanCommand.step(laneID: laneID, kind: .review, on: true).edit == .step(review))
    let answer = BNPlanAnswer.with { $0.number = 4; $0.answer = "Use B." }
    #expect(PlanCommand.answer(number: 4, text: "Use B.").edit == .answer(answer))
}

@Test func a4804_phoneNeverSendsAnOldDraftUnderANewRevision() {
    var plan = BNPlan()
    plan.planID = BastionID.make()
    plan.items = [.with { $0.number = 1; $0.kind = .questionForOwner; $0.note = "Sample B?" }]
    plan.requiresWorkerReports = true
    plan.workRevision.append(1)
    let editing = PlanQuestion(item: plan.items[0], plan: plan)
    #expect(editing.matches(plan))
    plan.items[0].answer = "Already done"
    #expect(!editing.matches(plan))
    plan.items[0].answer = ""
    plan.workRevision.append(2)
    #expect(!editing.matches(plan))
}
