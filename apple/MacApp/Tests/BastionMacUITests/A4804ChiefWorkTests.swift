import BastionKit
import Testing
@testable import BastionMacUI

@Test @MainActor func a4804_macLegacyStartCannotApproveAReportedPlan() {
    var plan = BNPlan()
    plan.planID = BastionID.make()
    plan.threadID = BastionID.make()
    plan.state = .proposed
    plan.requiresWorkerReports = true
    let chip = HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#4ade80")
    var state = WorkState()
    state.chief.plans = [plan]
    var starts: [String] = []
    let commands = DashboardCommands(hosts: { [WorkHost(chip: chip, work: state)] }, isReady: { _ in true },
                                     send: { _, body, _ in
        if case .startPlan(let start) = body { starts.append(start.planID) }
    })
    let defaults = MemoryDefaults()
    let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
    DashboardCommands.register(commands, for: model)
    let plans = DashboardPlans.of(model)
    let key = DashboardRowKey(hostID: chip.id, id: plan.planID)
    plans.sync()
    plans.start(key)
    #expect(starts.isEmpty)
    state.chief.plans[0].requiresWorkerReports = false
    plans.sync()
    plans.start(key)
    #expect(starts == [plan.planID])
}

@Test @MainActor func a4804_macQuestionDraftCannotMoveToAnotherRevisionOrMac() {
    var plan = BNPlan()
    plan.planID = BastionID.make()
    plan.requiresWorkerReports = true
    plan.workRevision.append(1)
    let key = DashboardRowKey(hostID: BastionID.make(), id: plan.planID)
    let original = PlanAction.draft(key, 1, plan: plan)
    let secondMac = DashboardRowKey(hostID: BastionID.make(), id: plan.planID)
    #expect(PlanAction.draft(secondMac, 1, plan: plan) != original)
    plan.workRevision.append(2)
    #expect(PlanAction.draft(key, 1, plan: plan) != original)
    plan.requiresWorkerReports = false
    #expect(PlanAction.draft(key, 1, plan: plan) == PlanAction.draft(key, 1))
}
