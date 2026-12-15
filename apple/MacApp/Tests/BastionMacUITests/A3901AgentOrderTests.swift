import Testing
@testable import BastionMacUI

private func lead3901(_ id: String, _ status: DashboardAgent.Status, host: String = "home") -> DashboardAgent {
    DashboardAgent(id: id, hostID: host, workspaceID: "ws-" + id, name: id, model: "", task: "", status: status)
}

@Test func a3901_orderIsStableWhileAnsweringAndFilteringWithoutMovingOtherDashboardPages() {
    var waiting = lead3901("ask", .needsYou)
    var child = lead3901("worker", .running)
    child.parentID = waiting.id
    waiting.children = [child]
    let other = lead3901("other", .needsYou)
    let failure = lead3901("fail", .failed)
    let working = lead3901("working", .running)
    let rail = DashboardState(leads: [lead3901("idle", .idle), working, failure, waiting, lead3901("done", .done), other])
    let first = AgentsData.forTree(rail, keeping: [])
    let order = first.leads.map(AgentsData.leadKey)
    #expect(first.leads.map(\.id) == ["ask", "other", "fail", "working", "done", "idle"])
    #expect(rail.leads.first?.id == "idle")
    #expect(AgentsData.tree(first, folded: []).prefix(3).map(\.id) == ["ask", "worker", "other"])
    #expect(AgentsData.tree(first, folded: ["ask"]).prefix(2).map(\.id) == ["ask", "other"])

    waiting.status = .done
    let filtered = DashboardState(leads: [working, failure, waiting])
    let shown = AgentsData.forTree(filtered, keeping: order)
    #expect(shown.leads.map(\.id) == ["ask", "fail", "working"])
    #expect(shown.leads.first?.status == .done)
    #expect(AgentsData.forTree(filtered, keeping: []).leads.map(\.id) == ["fail", "working", "ask"])
}

@Test func a3901_newLeadsAppendInTheirOwnOrderAndAReplacementMacDoesNotInheritTheOldPlace() {
    let source = [lead3901("old", .running), lead3901("gone", .failed), lead3901("keep", .idle)]
    let update = DashboardState(leads: [lead3901("old", .running, host: "work"), source[2], lead3901("new", .needsYou)])
    let shown = AgentsData.forTree(update, keeping: source.map(AgentsData.leadKey))
    #expect(shown.leads.map(\.id) == ["keep", "new", "old"])
    #expect(shown.leads.last?.hostID == "work")
}
