import AppKit
import BastionKit
@testable import BastionMacUI
import Testing

@MainActor
private func projectAgents(secondName: String = "App") -> DashboardState {
    var hosts: [WorkHost] = []
    var dots: [ChatDotInfo] = []
    for id in ["one", "two"] {
        let chip = HostChip(id: id, name: "Mac", shortName: "Mac", colorHex: "")
        var work = WorkState()
        work.projects = [.with { $0.projectID = "app"; $0.name = id == "one" ? "App" : secondName }]
        work.workspaces = [.with { $0.projectID = "app"; $0.workspaceID = "workspace"; $0.state = .ready }]
        for (chat, parent, dot) in [("lead", "", AgentDot.idle), ("child", "lead", .working),
                                    ("nested", "child", .needsYou), ("other", "", .error)] {
            let chatID = "\(id)-\(chat)"
            work.chats.append(.with {
                $0.chatID = chatID
                $0.parentChatID = parent.isEmpty ? "" : "\(id)-\(parent)"
                $0.workspaceID = "workspace"
            })
            dots.append(ChatDotInfo(id: chatID, workspaceID: "workspace", workspaceName: "Workspace", chatTitle: chat, dot: dot))
        }
        hosts.append(WorkHost(chip: chip, work: work))
    }
    return DashboardState.make(hosts: hosts, dots: dots)
}

@MainActor @Test func a3113_sameProjectAndMachineNamesKeepFamiliesAndCountsSeparate() throws {
    let state = projectAgents()
    let projects = AgentsProject.choices(in: state)
    #expect(projects.map(\.title) == ["App · Mac (one)", "App · Mac (two)"])
    let second = try #require(projects.last)
    let link = AgentsLink()
    link.focus(second.id)
    let visible = link.visible(in: state)
    #expect(visible.all.allSatisfy { $0.project == second && $0.hostID == "two" })
    #expect(visible.running.map(\.id) == ["two-child"])
    #expect(visible.waiting.map(\.id) == ["two-nested"])
    #expect(visible.needsYou.count == 2)
    #expect(state.running.count == 2 && state.waiting.count == 2 && state.needsYou.count == 4)
    let revealed = AgentsData.revealing("two-nested", in: visible, folded: ["two-child", "two-lead", "one-lead"])
    #expect(revealed == ["one-lead"])
    #expect(AgentsData.tree(visible, folded: revealed).map(\.id) == ["two-lead", "two-child", "two-nested", "two-other"])
    link.focus(nil)
    #expect(link.visible(in: state) == state)
}

@MainActor @Test func a3113_chiefsPrivateProjectNeverEntersThePicker() {
    var work = WorkState()
    work.projects = [.with { $0.projectID = "chief"; $0.name = "Chief"; $0.chief = true }]
    let chip = HostChip(id: "home", name: "Home", shortName: "Home", colorHex: "")
    #expect(AgentsProject.byID([WorkHost(chip: chip, work: work)]).isEmpty)
}

@MainActor @Test func a3113_renamesKeepThePinAndMissingProjectsReturnToAll() throws {
    let state = projectAgents()
    let nested = try #require(AgentsData.agent("two-nested", in: state))
    let link = AgentsLink()
    link.focus(try #require(nested.project).id)
    #expect(link.pin(nested, in: state))
    let updated = link.visible(in: projectAgents(secondName: "Renamed"))
    #expect(link.front(in: updated)?.project?.name == "Renamed")
    #expect(link.pinned == nested.id)
    var missing = state
    missing.leads.removeAll { $0.hostID == "two" }
    let unmatched = DashboardAgent(id: "unknown", hostID: "one", workspaceID: "missing", name: "Chat",
                                   model: "Agent", task: "Test", status: .running)
    missing.leads.append(unmatched)
    #expect(link.visible(in: missing).all.contains(unmatched))
    #expect(link.projectID == nil)
    #expect(!link.pin(nested, in: missing))
    #expect(link.pin(unmatched, in: missing))
    #expect(link.front(in: missing) == unmatched)
    link.focus(try #require(AgentsProject.choices(in: missing).first).id)
    #expect(!link.visible(in: missing).all.contains(unmatched))
    #expect(!link.pin(unmatched, in: missing))
    #expect(link.front(in: link.visible(in: missing))?.hostID == "one")
}

@MainActor @Test func a3113_changedScopeOrLiveTargetRetiresTheDrawnApproval() async throws {
    try await withA35 { bench in
        let state = projectAgents()
        let other = try #require(AgentsData.agent("two-nested", in: state))
        let original = try #require(AgentsData.agent("one-nested", in: state))
        let agent = DashboardAgent(id: original.id, hostID: Fixture.workHostID, workspaceID: original.workspaceID,
                                   name: "Review", model: "Agent", task: "", status: .needsYou)
        var sample = ChatState()
        sample.chat.chatID = agent.id
        var ask = BNApprovalRequested()
        ask.requestID = "request"
        ask.toolName = "Bash"
        ask.inputJson = #"{"command":"echo hello"}"#
        sample.approvals = [ChatApproval(itemID: "tool", request: ask)]
        bench.chat.sampleState = { [sample] id in id == agent.id ? sample : nil }
        let link = AgentsLink(chat: bench.chat)
        let all = DashboardState(leads: [agent, other])
        #expect(link.pin(agent, in: all))
        link.clock = { 0 }
        link.appeared()
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        link.saw(frame, in: frame)
        let request = try #require(link.detail(of: agent, timeZone: .gmt, locale: .current).request)
        let button = try #require(request.buttons.first)
        let delay = link.armDelay
        link.clock = { delay }
        #expect(link.isArmed(request, of: agent))
        link.focus(try #require(other.project).id)
        #expect(link.front(in: link.visible(in: all)) == other)
        #expect(!link.answer(button, request: request, of: agent))
        link.focus(nil)
        #expect(link.pin(agent, in: all))
        _ = link.detail(of: agent, timeZone: .gmt, locale: .current)
        link.clock = { delay * 2 }
        #expect(link.isArmed(request, of: agent))
        // Same chat and workspace IDs on another host after a refresh.
        let replacement = DashboardState(leads: [original])
        #expect(!link.pin(agent, in: replacement))
        #expect(link.front(in: replacement) == original)
        #expect(!link.answer(button, request: request, of: agent))
        #expect(!link.isArmed(request, of: original))
        let sent: [BNAnswerApproval] = await bench.commands { if case .answerApproval(let answer) = $0 { answer } else { nil } }
        #expect(sent.isEmpty)
    }
}
