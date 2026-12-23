import AppKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func lead4421(_ chat: String, _ workspace: String, on host: String = "home") -> DashboardAgent {
    let project = AgentsProject(id: .init(hostID: host, projectID: "app"), name: "Calendar", machine: "Mac")
    return DashboardAgent(id: chat, hostID: host, workspaceID: workspace, project: project,
                          name: "Week", model: "", task: "Build", status: .running)
}

@MainActor @Test func a4421_multipleChatsAndChildrenCountOnceAndOnlyOnTheSelectedMac() throws {
    var lead = lead4421("one", "same")
    lead.children = [lead4421("helper", "unrelated")]
    var chief = lead4421("chief", "private")
    chief.isChief = true
    let remote = lead4421("remote", "same", on: "remote")
    var state = DashboardState(leads: [lead, lead4421("two", "same"), lead4421("three", "other"), chief, remote])
    let link = AgentsLink()
    func count() -> Int? {
        let visible = link.visible(in: state)
        return AgentsProject.workspaceCount(for: link.projectID, in: visible)
    }
    #expect(count() == nil)
    link.focus(try #require(lead.project).id)
    #expect(count() == 2)
    link.focus(try #require(remote.project).id)
    #expect(count() == 1)
    state.leads.removeAll { $0.hostID == remote.hostID }
    let renamed = AgentsProject(id: try #require(remote.project).id, name: "Board", machine: "Mac")
    state.emptyProjects = [renamed]
    #expect(count() == 0)
    #expect(link.projectID == renamed.id)
    state.emptyProjects = []
    #expect(count() == nil)
    #expect(link.projectID == nil)
}

@Test func a4421_incompleteOrMixedIdentityCannotShowAPartialTotal() throws {
    let lead = lead4421("one", "work")
    let selected = try #require(lead.project).id
    var wrongHost = lead4421("two", "other", on: "office")
    wrongHost.project = lead.project
    var missing = lead4421("missing", "other")
    missing.project = nil
    for bad in [wrongHost, missing, lead4421("", "work"), lead4421("empty", ""),
                lead4421("blank", " "), lead4421("foreign", "work", on: "office")] {
        #expect(AgentsProject.workspaceCount(for: selected, in: DashboardState(leads: [lead, bad])) == nil)
    }
    #expect(AgentsProject.workspaceCount(for: selected, in: DashboardState()) == nil)
}

@MainActor @Test func a4421_workspaceTotalIsAccessibleAndFitsBothHeadings() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let prior = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: prior), with: key) }

    let state = DashboardState(leads: [lead4421("one", "same"), lead4421("two", "same")])
    for layout in [PageLayout.classic, .notion] {
        let model = DashboardModel(style: StyleModel(defaults: MemoryDefaults()), defaults: MemoryDefaults())
        model.registeredApp = { nil }
        model.layout = { layout }
        model.read = { state }
        model.refresh()
        let link = AgentsLink.of(model)
        link.focus(try #require(state.leads.first?.project).id)
        let head = AgentsHead(model: model, link: link, state: link.visible(in: state)) { _ in
            Issue.record("Displaying a workspace count must not choose an agent.")
        }
        let root = NSHostingView(rootView: head)
        root.sizingOptions = []
        let window = host(root, size: NSSize(width: 320, height: 300))
        defer { window.close() }
        @MainActor func total() -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [root]
            var seen = Set<ObjectIdentifier>()
            while let item = pending.popLast() {
                guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                if item.accessibilityIdentifier?() == "dashboard.agents.workspaceCount" { return item }
                pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        for width in [320, 900] {
            window.setContentSize(NSSize(width: width, height: 300))
            try await a923Until("Workspace total fits the \(layout) heading at \(width) points") {
                guard let item = total(), let frame = item.accessibilityFrame?() else { return false }
                return frame.width > 0 && frame.minX >= window.frame.minX && frame.maxX <= window.frame.maxX
            }
            let item = try #require(total())
            // AppKit may expose SwiftUI static text as its value instead of its label.
            let label = item.accessibilityLabel?() ?? ""
            let read: (() -> Any?)? = item.accessibilityValue
            let value = read?()
            let spoken = label.isEmpty ? (value as? String ?? (value as? NSAttributedString)?.string) : label
            #expect(spoken == "1 workspace with agents")
        }
        link.focus(nil)
        try await a923Until("All projects keeps the existing agent totals only") { total() == nil }
    }
}
