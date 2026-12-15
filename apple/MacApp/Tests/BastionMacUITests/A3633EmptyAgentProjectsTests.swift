import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a3633Host(_ id: String, hasChat: Bool = false) -> WorkHost {
    var work = WorkState()
    work.projects = [
        .with { $0.projectID = "idle"; $0.name = "Archive" },
        .with { $0.projectID = "p-app"; $0.name = "Studio" },
        .with { $0.projectID = "chief"; $0.name = "Chief"; $0.chief = true }
    ]
    if hasChat {
        work.workspaces = [a959Workspace("space", "Landing")]
        work.chats = [.with { $0.workspaceID = "space"; $0.chatID = "agent-\(id)" }]
    }
    return WorkHost(chip: HostChip(id: id, name: "Mac", shortName: "Mac", colorHex: ""), work: work)
}

@MainActor private func a3633State(_ hosts: [WorkHost]) -> DashboardState {
    let dots = hosts.flatMap(\.work.chats).map {
        ChatDotInfo(id: $0.chatID, workspaceID: $0.workspaceID, workspaceName: "Landing", chatTitle: "Release", dot: .needsYou)
    }
    return DashboardState.make(hosts: hosts, dots: dots)
}

@MainActor @Test func a3633_leadsKeepRailOrderAndEmptyProjectsKeepTheirHostAndMark() throws {
    let left = a3633Host("one", hasChat: true)
    var right = a3633Host("two", hasChat: true)
    right.work.projects.append(.with { $0.projectID = "copy"; $0.name = "Archive" })
    let state = a3633State([left, right])
    let projects = AgentsProject.choices(in: state)
    #expect(projects.map(\.title) == ["Studio · Mac (one)", "Studio · Mac (two)", "Archive · Mac (one)",
                                     "Archive (idle) · Mac (two)", "Archive (copy) · Mac (two)"])
    let empty = try #require(projects.last)
    let last = try #require(right.work.projects.last)
    #expect(empty.face == ProjectFace.of(last))
    let link = AgentsLink()
    link.focus(empty.id)
    let selected = link.visible(in: state)
    #expect(link.projectID == empty.id && selected.all.isEmpty)
    #expect(link.front(in: selected) == nil && state.waiting.count == 2)
    #expect(!link.pin(state.leads[0], in: state))
    let missing = a3633State([left])
    #expect(link.visible(in: missing) == missing)
    #expect(link.projectID == nil)
}

@MainActor @Test func a3633_ambiguousIDsPrivateProjectsAndInvalidLabelsCannotBeSelected() {
    var host = a3633Host("one", hasChat: true)
    host.work.projects.append(.with { $0.projectID = "p-app"; $0.name = "Copy" })
    host.work.projects.append(.with { $0.projectID = " "; $0.name = "Empty" })
    host.work.projects.append(.with { $0.projectID = "bad"; $0.name = "Broken\nlabel" })
    let state = a3633State([host])
    #expect(AgentsProject.choices(in: state).map(\.name) == ["Archive"])
    #expect(state.all.count == 1 && state.leads.first?.project == nil)
    #expect(AgentsProject.choices(in: a3633State([host, host])).isEmpty)
    #expect(AgentsProject.choices(in: a3633State([a3633Host("")])).isEmpty)
}

@MainActor @Test func a3633_theLastAgentLeavingKeepsTheProjectButRetiresTheArmedAnswer() async throws {
    try await withA35 { bench in
        let host = a3633Host(Fixture.workHostID, hasChat: true)
        let state = a3633State([host])
        let agent = try #require(state.leads.first)
        let project = try #require(agent.project)
        let sample = a959Asking(host.work.chats[0], said: "Check the build", [a959Request("ask-build")])
        bench.chat.sampleState = { id in id == agent.id ? sample : nil }
        let link = AgentsLink(chat: bench.chat)
        link.focus(project.id)
        try #require(link.pin(agent, in: state))
        link.clock = { 0 }
        link.appeared()
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        link.saw(frame, in: frame)
        let request = try #require(link.detail(of: agent, timeZone: .gmt, locale: .current).request)
        let button = try #require(request.buttons.first)
        let delay = link.armDelay
        link.clock = { delay }
        try #require(link.isArmed(request, of: agent))
        let empty = link.visible(in: a3633State([a3633Host(Fixture.workHostID), a3633Host("second", hasChat: true)]))
        #expect(link.projectID == project.id && link.front(in: empty) == nil && link.pinned == nil)
        #expect(!link.isArmed(request, of: agent))
        #expect(!link.answer(button, request: request, of: agent))
        #expect(link.front(in: link.visible(in: state)) == agent)
        _ = link.detail(of: agent, timeZone: .gmt, locale: .current)
        #expect(!link.isArmed(request, of: agent))
        let sent: [BNAnswerApproval] = await bench.commands { if case .answerApproval(let value) = $0 { value } else { nil } }
        #expect(sent.isEmpty)
    }
}

@MainActor @Test func a3633_anEmptyPageKeepsTheAccessiblePickerAndCanReturnToAll() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let kit: NSObject = NSApplication.shared
    let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = kit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: previous), with: key) }
    for layout in [PageLayout.classic, .notion] {
        let model = DashboardModel(style: StyleModel(defaults: MemoryDefaults()), defaults: MemoryDefaults())
        model.registeredApp = { nil }
        model.layout = { layout }
        model.page = .agents
        model.openChat = { _ in Issue.record("A filter must never open a chat") }
        let state = a3633State([a3633Host("one"), a3633Host("two")])
        model.read = { state }
        model.refresh()
        let link = AgentsLink.of(model)
        let selected = try #require(state.emptyProjects.last)
        let view = NSHostingView(rootView: DashboardAgentsPage(model: model).background(Color(model.look.tokens.work.color())))
        let size = NSSize(width: layout == .classic ? 1160 : 336, height: 300)
        let window = host(view, size: size)
        defer { window.close() }

        @MainActor func node(_ word: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let element = pending.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                let read: (() -> Any?)? = element.accessibilityValue
                if element.accessibilityIdentifier?() == word || element.accessibilityLabel?() == word ||
                    (read?() as? String) == word { return element }
                pending += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        try await a35Until("the menu is still present with no leads") { node("Project") != nil }
        link.focus(selected.id)
        try await a35Until("a current, machine-specific explanation") {
            node("No agents are currently listed for Studio on Mac (two).") != nil && node("dashboard.agents.empty.all") != nil
        }
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3633-empty-\(Int(size.width)).png")
        try #require(node("dashboard.agents.empty.all")?.accessibilityPerformPress?() == true)
        try await a35Until("return to all") {
            link.projectID == nil && node("dashboard.agents.empty.all") == nil && node("Project") != nil
        }
        #expect(model.state == state)
    }
}
