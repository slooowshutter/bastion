import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4400_headingAndVoiceOverDistinguishFailedStartsWithoutChangingTheBadge() {
    var values = NeedsYouValues(host: .home)
    func heading(_ starts: Int, _ turns: Int) -> NeedsYouHead {
        NeedsYouHead(values: values, shipping: 0, starts: starts, turns: turns)
    }
    #expect(heading(0, 0).spokenSummary == "Nothing waits on you")
    let start = heading(1, 0)
    #expect(start.spokenSummary == "1 failed start")
    #expect(start.summaryParts == [.init(text: "1 failed start", tone: .quiet)])
    #expect(heading(0, 1).spokenSummary == "1 failed turn")
    #expect(heading(2, 1).spokenSummary == "2 failed starts · 1 failed turn")
    #expect(heading(1, 2).summaryParts.map(\.text) == ["1 failed start", "2 failed turns"])
    #expect(values.count == 0)
    values.stale = true
    #expect(heading(2, 0).spokenSummary == "2 failed starts · Not up to date")
    values.stale = false
    values.asks = [.init(recordID: "one", workspaceID: "space", chatID: "chat", workspace: "Notes",
                         chat: "", line: "Waiting", age: "now", machine: .home)]
    #expect(heading(2, 1).summaryParts == values.summaryParts)
    #expect(heading(2, 1).spokenSummary == "1 agent is stopped on you")
    #expect(values.count == 1)
    #expect(values.workingLine(2) == nil)
}

@MainActor @Test func a4400_emptyListUsesOnlyTheCurrentHomeCount() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    var snapshot = phoneSnapshot(chatState: .running)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.agents = AgentSamples.agents
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].agent = "claude"
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("The current working chat") {
        model.hosts.first?.work.chats == snapshot.chats && model.hosts.first?.catchingUp == false
    }
    var values = NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: .init(), now: .now)
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: .now).machines
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: .now)
    var home = PhoneHomeValues.of(rows: rows, needsYou: values, machines: machines, hosts: model.hosts)
    let details = PhoneAgentControls(model).details(in: home)
    let live = PhoneHomeOverview(home, details: details, available: true)
    #expect(values.workingLine(live.active) == "1 agent is still working.")
    #expect(values.workingLine(2) == "2 agents are still working.")
    #expect(values.workingLine(0) == nil)
    #expect(values.workingLine(PhoneHomeOverview(home, details: details, available: false).active) == nil)
    home.syncedRecordIDs = []
    #expect(values.workingLine(PhoneHomeOverview(home, details: details, available: true).active) == nil)
    values.stale = true
    #expect(values.workingLine(live.active) == nil)
}
