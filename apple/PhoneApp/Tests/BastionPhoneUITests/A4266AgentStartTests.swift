#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4266_showsOnlyTheVerifiedLocalStartWithoutChangingTheElapsedTimer() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let controls = PhoneAgentControls(model)
    var snapshot = phoneSnapshot(chatState: .running, lastSeq: 1)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1_000
    snapshot.workspaces[0].createdMs = 2_000
    snapshot.agents = AgentSamples.agents
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].createdMs = 3_000
    snapshot.chats[0].turnStartedMs = 4_000
    snapshot.chats[0].activeMs = 6_000
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current agent") { model.hosts.first?.work.chats.count == 1 && model.hosts.first?.catchingUp == false }
    let watches = await setup.host.subscribes
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    let row = try #require(rows.first)
    var agent = try #require(controls.details(in: home).agents(row).first)
    let local = Date(timeIntervalSince1970: 4 - model.hostClock(of: setup.record.id).offset)
    try #require(agent.turnStarted == local)
    for verified in [true, false] {
        if !verified { agent.turnStarted = nil }
        let context = PhoneAgentContext(agent: agent, model: nil).frame(width: 284)
        let (window, root) = PhoneSnapshot.laidOutView(of: context, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(root)
        let starts = nodes.filter { $0.id == "inspect.started" }
        #expect(starts.count == (verified ? 1 : 0))
        #expect(nodes.contains { $0.id == "inspect.elapsed" } == verified)
        if let field = starts.first {
            let value: String? = field.object.accessibilityValueDescription?()
            #expect(value == local.formatted(date: .abbreviated, time: .shortened))
        }
    }
    #expect(await setup.host.subscribes == watches)
    #expect(model.chat == nil)
}
#endif
