import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4541_workspaceWarningsTrackTheReportingMacAndItsCurrentWork() throws {
    let project = BastionID.make(), space = BastionID.make()
    let hosts = Shared(["Home", "Studio"].map { name -> WorkHost in
        var work = WorkState()
        work.agents = AgentSamples.agents
        work.projects = [.with { $0.projectID = project; $0.kind = .git; $0.createdMs = 1; $0.name = "Atlas" }]
        work.workspaces = [.with {
            $0.workspaceID = space
            $0.projectID = project
            $0.createdMs = 2
            $0.state = .ready
            $0.name = name == "Studio" ? "Reports" : "Search"
        }]
        work.chats = [.with {
            $0.chatID = BastionID.make()
            $0.workspaceID = space
            $0.agent = "codex"
            $0.createdMs = 3
            $0.state = .idle
        }]
        return WorkHost(chip: HostChip(id: name, name: name, shortName: name, colorHex: "#224466"), work: work)
    })
    let online = Shared(true)
    let source = DashboardToolsSource(
        hosts: { hosts.value }, statuses: { id in
            var statuses = AgentSamples.statuses
            if id == "Studio" { statuses["codex"] = .with { $0.agentID = "codex"; $0.account = "a"; $0.found = false } }
            return statuses
        }, servers: { _ in [] }, allowed: { _ in .local }, calls: { [] },
        readTools: { _, _ in Issue.record("Unexpected read"); return nil },
        openSettings: { _ in Issue.record("Unexpected route") }, openServers: { _ in Issue.record("Unexpected route") },
        isReady: { $0 == "Home" || online.value })
    source.watchChecks(true)
    defer { source.watchChecks(false) }
    try #require(source.checkMacs.count == 2)
    #expect(source.checkMacs.allSatisfy { $0.workspaceWarnings.isEmpty })
    source.hasCurrentWork = { _ in true }
    source.refreshChecks()
    let warning = "Studio · Atlas › Reports has a chat assigned to Codex."
    #expect(source.checkMacs[0].workspaceWarnings.isEmpty)
    #expect(source.checkMacs[1].workspaceWarnings["codex"] == warning)
    hosts.change { $0.reverse() }
    source.refreshChecks()
    #expect(source.checkMacs[0].workspaceWarnings["codex"] == warning)
    #expect(source.checkMacs[1].workspaceWarnings.isEmpty)
    hosts.change { $0[0].work.chats.removeAll() }
    source.refreshChecks()
    #expect(source.checkMacs[0].workspaceWarnings.isEmpty)
    online.change { $0 = false }
    source.refreshChecks()
    #expect(source.checkMacs.map(\.id) == ["Home"])
}
