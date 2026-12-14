import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3999_theSameCountCannotOpenAnotherSessionOrReconnectedMac() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let controls = PhoneAgentControls(model)
    var snapshot = phoneSnapshot(chatState: .running)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.agents = AgentSamples.agents
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].agent = "claude"
    var other = snapshot.chats[0]
    other.chatID = "another"
    other.state = .idle
    snapshot.chats.append(other)
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current machine") { model.hosts.first?.work.chats.count == 2 && model.hosts.first?.catchingUp == false }
    let watches = await setup.host.subscribes
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    let home = PhoneHomeValues.of(rows: rows, needsYou: NeedsYouValues(host: .home), machines: machines, hosts: model.hosts)
    let details = controls.details(in: home)
    let overview = PhoneHomeOverview(home, details: details, available: true)
    #expect(overview.active == 1)
    #expect(overview.canShowWorking(in: home, details: details))
    let matched = PhoneAgentsFilter(state: .working).groups(rows: rows, projects: [], page: .agents)
    #expect(matched.flatMap(\.agents).map(\.chat.id) == ["chat-1"])
    var stale = home
    stale.syncedRecordIDs = []
    #expect(!overview.canShowWorking(in: stale, details: details))
    var swapped = home
    for index in swapped.rows[0].chats.indices {
        swapped.rows[0].chats[index].state = swapped.rows[0].chats[index].id == other.chatID ? .working : .idle
    }
    #expect(swapped.workingCount == home.workingCount)
    #expect(!overview.canShowWorking(in: swapped, details: controls.details(in: swapped)))
    let host = try #require(model.hosts.first)
    let replaced = PhoneAgentDetails(home: home, hosts: model.hosts, sources: PhoneDrawerGroups.live(model),
                                     generations: [host.id: model.modelListsConnection[host.id, default: 0] + 1])
    #expect(PhoneHomeOverview(home, details: replaced, available: true).active == 1)
    #expect(!overview.canShowWorking(in: home, details: replaced))
    var changed = snapshot.chats[0]
    changed.nativeSessionID = "replacement"
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = changed })
    await phoneEventually("Same chat with another session") {
        model.hosts.first?.work.chats.contains(where: { $0.nativeSessionID == "replacement" }) == true
    }
    #expect(!overview.canShowWorking(in: home, details: controls.details(in: home)))
    #expect(model.chat == nil && model.terminal == nil)
    #expect(await setup.host.subscribes == watches)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3999_theNarrowHeaderOffersOnlyVerifiedPositiveCounts() throws {
    for active: Int? in [nil, 0, 1, 23] {
        var opens = 0
        let header = PhoneHomeOverviewHeader(date: NeedsYouChiefSample.now, active: active) { opens += 1 }
        let (window, view) = PhoneSnapshot.laidOutView(of: header.frame(width: 284), dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(view)
        #expect(nodes.contains { $0.id == "home.date" })
        let action = nodes.first { $0.id == "home.working" }
        if let active, active > 0 {
            let button = try #require(action)
            #expect(button.press())
            #expect(opens == 1)
        } else {
            #expect(action == nil && opens == 0)
        }
    }
}
#endif
