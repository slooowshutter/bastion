import Foundation

// Card A3000 (CONTRACTS-30.md 2.3). The nine commands of part 30 as calls of
// a connection, so that no screen writes one a second time. Each one waits
// for its result over any reconnect, as `Connection.run` does
// (`ChatCommands.swift`). A host older than part 30 answers with an error,
// which is thrown.

extension Connection {
    /// Makes Chief's project and its workspace when they are not there.
    /// Safe to repeat.
    public func openChief() async throws -> BNChiefHome {
        guard case .chief(let home) = try await result(of: .openChief(BNOpenChief())) else { throw Self.otherKind }
        return home
    }

    /// App only. The host refuses it for Chief's own workspace.
    public func setWorkspaceLevel(_ level: BNWorkspaceLevel, of workspaceID: String) async throws -> BNWorkspace {
        var set = BNSetWorkspaceLevel()
        set.workspaceID = workspaceID
        set.level = level
        guard case .workspace(let workspace) = try await result(of: .setWorkspaceLevel(set)) else { throw Self.otherKind }
        return workspace
    }

    /// App only. `undo` for a held action; `send` or `drop` for a draft.
    /// `text`, for `send`: the owner's text in place of Chief's. `nil`
    /// sends the draft as it is.
    public func decideChiefAction(_ actionID: String, _ decision: BNChiefDecisionKind, text: String? = nil) async throws -> BNChiefAction {
        var decide = BNDecideChiefAction()
        decide.actionID = actionID
        decide.decision = decision
        if let text { decide.text = text }
        guard case .chiefAction(let action) = try await result(of: .decideChiefAction(decide)) else { throw Self.otherKind }
        return action
    }

    /// App only. `choiceID` empty: the owner answers with `note` alone.
    public func answerChiefItem(_ itemID: String, choiceID: String = "", note: String = "") async throws -> BNChiefItem {
        var answer = BNAnswerChiefItem()
        answer.itemID = itemID
        answer.choiceID = choiceID
        answer.note = note
        guard case .chiefItem(let item) = try await result(of: .answerChiefItem(answer)) else { throw Self.otherKind }
        return item
    }

    /// One plan, in any state.
    public func readPlan(_ planID: String) async throws -> BNPlan {
        var read = BNReadPlan()
        read.planID = planID
        guard case .plan(let plan) = try await result(of: .readPlan(read)) else { throw Self.otherKind }
        return plan
    }

    /// Every plan, newest first, at most `PLANS_LIST_MAX`.
    public func listPlans() async throws -> [BNPlan] {
        guard case .plans(let list) = try await result(of: .listPlans(BNListPlans())) else { throw Self.otherKind }
        return list.plans
    }

    /// App only. A change by hand: a task that did not start is dropped, a
    /// step is switched, or a question for the owner is answered.
    public func changePlan(_ planID: String, _ change: BNChangePlan.OneOf_Change) async throws -> BNPlan {
        var body = BNChangePlan()
        body.planID = planID
        body.change = change
        guard case .plan(let plan) = try await result(of: .changePlan(body)) else { throw Self.otherKind }
        return plan
    }

    /// App only. The owner's yes: "Start" on a proposed plan, or "Yes, go
    /// on" on a running plan that Chief changed after the yes
    /// (`PlanWords.yes`).
    public func startPlan(_ planID: String) async throws -> BNPlan {
        var start = BNStartPlan()
        start.planID = planID
        guard case .plan(let plan) = try await result(of: .startPlan(start)) else { throw Self.otherKind }
        return plan
    }

    /// App only. Stops one lane, or with an empty `laneID` the whole plan.
    public func stopPlan(_ planID: String, laneID: String = "") async throws -> BNPlan {
        var stop = BNStopPlan()
        stop.planID = planID
        stop.laneID = laneID
        guard case .plan(let plan) = try await result(of: .stopPlan(stop)) else { throw Self.otherKind }
        return plan
    }
}
