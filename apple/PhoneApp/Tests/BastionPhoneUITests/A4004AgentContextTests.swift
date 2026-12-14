#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4004_compactAgentFactsRemainIndividuallyReadableAtNarrowWidths() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let controls = PhoneAgentControls(model)
    var snapshot = phoneSnapshot(name: "An unusually long workspace name with a distinct ending", chatState: .running)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.agents = AgentSamples.agents
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].model = "claude-opus-5-5"
    snapshot.chats[0].queued = 1
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current agent") { model.hosts.first?.work.chats.count == 1 && model.hosts.first?.catchingUp == false }
    let watches = await setup.host.subscribes
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    let row = try #require(rows.first)
    let agent = try #require(controls.details(in: home).agents(row).first)
    let context = PhoneAgentContext(agent: agent, model: controls.modelLabel(agent)).frame(width: 284)
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        let (window, root) = PhoneSnapshot.laidOutView(of: context, dynamicTypeSize: size)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(root)
        for id in ["inspect.title", "inspect.model", "inspect.state", "inspect.pending"] {
            #expect(nodes.count(where: { $0.id == id }) == 1)
        }
        for (name, expected) in [("Agent", agent.chat.agent), ("Model", "Opus 5.5"), ("State", "Running"),
                                 ("Workspace", row.workspace.name), ("Project", agent.project), ("Mac", agent.machine)] {
            let item = try #require(nodes.first { $0.object.accessibilityLabel?() == name })
            let spoken: String? = item.object.accessibilityValueDescription?()
            #expect(spoken == expected)
        }
    }
    #expect(await setup.host.subscribes == watches)
    #expect(model.chat == nil)
}
#endif
