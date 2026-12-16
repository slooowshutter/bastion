import AppKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func family4379(_ id: String, _ status: DashboardAgent.Status, on mac: String = "Studio") -> DashboardAgent {
    var lead = DashboardAgent(id: id, hostID: mac, workspaceID: "work", name: "Calendar", model: "",
                              task: "Private task", status: status)
    lead.project = AgentsProject(id: .init(hostID: mac, projectID: "project"), name: "Week", machine: mac)
    return lead
}

@Test func a4379_aNestedWaitGroupsItsLeadOnlyOnceAndAStaleSectionCannotSelectIt() throws {
    var lead = family4379("lead", .idle)
    var helper = family4379("helper", .running)
    var nested = family4379("nested", .needsYou)
    helper.parentID = lead.id
    nested.parentID = helper.id
    lead.children = [nested, helper]
    let other = family4379("other", .failed, on: "Office")
    let state = DashboardState(leads: [other, lead, family4379("idle", .idle), family4379("done", .done)])
    let grouped = Dictionary(grouping: state.leads, by: AgentsData.FamilyGroup.init)
    #expect(grouped[.attention]?.map(\.id) == ["other", "lead"])
    #expect(grouped[.quiet]?.map(\.id) == ["idle", "done"])
    #expect(grouped[.running] == nil)
    let section = AgentsData.FamilyGroup(lead)
    #expect(section.current(lead, in: state)?.id == lead.id)
    var changed = state
    changed.leads[1].children[0].status = .done
    #expect(AgentsData.FamilyGroup(changed.leads[1]) == .running)
    #expect(section.current(lead, in: changed) == nil)
    for replacement in [other, family4379("lead", .failed, on: "Office")] {
        #expect(section.current(lead, in: DashboardState(leads: [replacement])) == nil)
    }
    changed = state
    changed.leads[1].project = nil
    #expect(section.current(lead, in: changed) == nil)
    #expect(section.current(lead, in: DashboardState(leads: [lead, lead])) == nil)
}

@MainActor @Test func a4379_agentTotalOpensOnlyInNotionAndAChoiceNamesItsMachine() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let prior = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: prior), with: key) }

    let model = DashboardModel(style: StyleModel(defaults: MemoryDefaults()), defaults: MemoryDefaults())
    model.registeredApp = { nil }
    model.layout = { .notion }
    let office = family4379("second", .running, on: "Office")
    var chief = family4379("chief", .idle)
    chief.isChief = true
    let state = DashboardState(leads: [chief, family4379("first", .running), office])
    let link = AgentsLink.of(model)
    var chosen: [String] = []
    func head() -> AgentsHead {
        AgentsHead(model: model, link: link, state: state) { chosen.append($0.id) }
    }
    let root = NSHostingView(rootView: AnyView(head()))
    let window = host(root, size: NSSize(width: 320, height: 360))
    defer { window.close() }
    func item(_ identifier: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [root]
        var visited: Set<ObjectIdentifier> = []
        while let next = pending.popLast() {
            guard visited.insert(ObjectIdentifier(next)).inserted else { continue }
            if next.accessibilityIdentifier?() == identifier { return next }
            pending += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    try await a923Until("Narrow heading") { item("agents.families") != nil }
    window.setContentSize(NSSize(width: 830, height: 380))
    try await a923Until("Wide heading") { item("agents.families") != nil }
    model.layout = { .classic }
    root.rootView = AnyView(head().id("classic"))
    try await a923Until("Classic keeps the original total") { item("agents.families") == nil }
    // Host the exact menu actions without showing a system menu or moving focus.
    root.rootView = AnyView(VStack {
        AgentsFamilyChoices(state: state) { lead, group in
            if let current = group.current(lead, in: state) { chosen.append(current.hostID) }
        }
    })
    try await a923Until("Two ordinary family actions") { item("agents.family.first") != nil && item("agents.family.second") != nil }
    #expect(item("agents.family.chief") == nil)
    let choice = try #require(item("agents.family.second"))
    let label = choice.accessibilityLabel?() ?? ""
    #expect(label.contains("Calendar") && label.contains("Office") && !label.contains("Private task"))
    try #require(choice.accessibilityPerformPress?() == true)
    try await a923Until("The Office lead is selected") { !chosen.isEmpty }
    #expect(chosen == ["Office"] && !window.isVisible)
}
