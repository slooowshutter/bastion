import AppKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4323Agent(_ id: String, _ status: DashboardAgent.Status, parent: String? = nil,
                         host: String = "home", workspace: String = "calendar") -> DashboardAgent {
    DashboardAgent(id: id, hostID: host, workspaceID: workspace, name: id, model: "", task: "",
                   status: status, parentID: parent)
}

private func a4323Family(_ status: DashboardAgent.Status) -> DashboardAgent {
    var lead = a4323Agent("lead", .idle)
    // The host can list a grandchild before its caller.
    lead.children = [a4323Agent("check", status, parent: "build"),
                     a4323Agent("build", .idle, parent: "lead"),
                     a4323Agent("review", .idle, parent: "lead")]
    return lead
}

@Test func a4323_familyUrgencyRespectsRailTiesVisitAndNewArrivals() {
    let running = a4323Agent("running", .running)
    let failed = a4323Agent("failed", .failed)
    let waiting = a4323Agent("waiting", .needsYou)
    let lead = a4323Family(.needsYou)
    let state = DashboardState(leads: [running, waiting, lead, failed])
    let first = AgentsData.forTree(state, keeping: [])
    #expect(first.leads.map(\.id) == ["waiting", "lead", "failed", "running"])
    #expect(first.leads[1].status == .idle && state.leads.first?.id == "running")
    let order = first.leads.map(AgentsData.leadKey)
    let answered = DashboardState(leads: [running, waiting, a4323Family(.done), failed])
    #expect(AgentsData.forTree(answered, keeping: order).leads.map(\.id) == order.map(\.id))
    #expect(AgentsData.forTree(answered, keeping: []).leads.map(\.id) == ["waiting", "failed", "running", "lead"])

    for status in [DashboardAgent.Status.needsYou, .failed] {
        let arriving = DashboardState(leads: [running, a4323Family(status), waiting])
        let updated = AgentsData.forTree(arriving, keeping: [AgentsData.leadKey(waiting)])
        #expect(updated.leads.map(\.id) == ["waiting", "lead", "running"])
    }
    let working = DashboardState(leads: [a4323Agent("done", .done), a4323Family(.running)])
    #expect(AgentsData.forTree(working, keeping: []).leads.first?.id == "lead")
}

@Test func a4323_onlyTheFoldedAncestorReportsAWaitAndItRetiresWhenAnswered() {
    let state = DashboardState(leads: [a4323Family(.needsYou)])
    let initial = AgentsData.foldedAtFirst(state)
    #expect(initial == ["lead"])
    let closed = AgentsData.tree(state, folded: initial)
    #expect(closed.map(\.id) == ["lead"] && closed.first?.waitingBelow == true)
    let branch = AgentsData.tree(state, folded: ["build"])
    #expect(branch.map(\.id) == ["lead", "build", "review"])
    #expect(branch.filter(\.waitingBelow).map(\.id) == ["build"])
    let opened = AgentsData.tree(state, folded: [])
    #expect(opened.map(\.id) == ["lead", "build", "check", "review"])
    #expect(opened.allSatisfy { !$0.waitingBelow })
    let answered = DashboardState(leads: [a4323Family(.done)])
    #expect(AgentsData.tree(answered, folded: initial).first?.waitingBelow == false)
}

@Test func a4323_foreignChildrenDoNotChangeOrderOrIndicateAWait() {
    var lead = a4323Agent("lead", .idle)
    lead.children = [a4323Agent("other", .needsYou, parent: "lead", host: "studio"),
                     a4323Agent("elsewhere", .needsYou, parent: "lead", workspace: "notes"),
                     a4323Agent("detached", .needsYou, parent: "other")]
    let state = DashboardState(leads: [lead, a4323Agent("running", .running)])
    let tree = AgentsData.forTree(state, keeping: [])
    #expect(tree.leads.map(\.id) == ["running", "lead"])
    #expect(AgentsData.tree(tree, folded: ["lead"]).allSatisfy { !$0.waitingBelow })
}

@MainActor @Test func a4323_foldedCardSpeaksTheWaitSeparatelyFromItsOwnStatus() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let model = DashboardModel(style: StyleModel(defaults: MemoryDefaults()), defaults: MemoryDefaults())
    model.registeredApp = { nil }
    model.layout = { .classic }
    @MainActor func tree(_ status: DashboardAgent.Status) -> AgentsTree {
        AgentsTree(model: model, link: AgentsLink.of(model), state: DashboardState(leads: [a4323Family(status)]),
                   front: "lead", folded: ["lead"], select: { _ in Issue.record("Selected an agent") },
                   fold: { _ in Issue.record("Changed a fold") })
    }
    let root = NSHostingView(rootView: tree(.needsYou))
    let window = host(root, size: NSSize(width: 300, height: 360))
    defer { window.close() }
    #expect(!window.isVisible)
    @MainActor func node(_ suffix: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let item = pending.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == AgentsID.card("lead") + suffix { return item }
            pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    try await a923Until("a folded child is waiting") { node(".waitingBelow") != nil }
    let hint = try #require(node(".waitingBelow"))
    let parent = try #require(node(""))
    let value: (() -> Any?)? = hint.accessibilityValue
    let label = hint.accessibilityLabel?() ?? ""
    #expect(label == "A sub-agent needs you" || (value?() as? String) == "A sub-agent needs you")
    #expect(parent.accessibilityLabel?() == "lead, Idle")
    root.rootView = tree(.done)
    try await a923Until("the answer clears the hint and keeps the fold") {
        node(".waitingBelow") == nil && node(".fold") != nil
    }
}
