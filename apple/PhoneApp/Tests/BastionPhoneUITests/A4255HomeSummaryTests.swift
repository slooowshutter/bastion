import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a4255Mac(_ setup: A710Setup) throws -> PhoneHost {
    var mac = try #require(setup.model.hosts.first)
    mac.work.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    mac.work.projects[0].kind = .git
    mac.work.projects[0].organizationID = "org"
    mac.work.projects[0].originURL = "git@github.com:team/board.git"
    let id = mac.work.workspaces[0].workspaceID
    mac.work.progress[id] = .with {
        $0.workspaceID = id
        $0.stage = .inReview
        $0.left = [
            .with { $0.id = "pr_open"; $0.state = .done; $0.url = "https://github.com/team/board/pull/42" },
            .with { $0.id = "merge"; $0.state = .notDone }
        ]
    }
    return mac
}

@MainActor @Test func a4255_activeReviewIsSeparateFromWorkingUrgentAndReadyCounts() async throws {
    let setup = try await A710Setup.make(bundle: nil)
    defer { Task { await setup.end() } }
    var mac = try a4255Mac(setup)
    let connection = try #require(setup.model.connection(ofRecord: mac.id))
    let source = PhoneDrawerGroups(mac, machine: mac.record.name, connection: connection)
    let machine = PhoneMachineRow(recordID: mac.id, machine: .home, address: "", link: .connected)
    var ready = mac.work.workspaces[0]
    ready.workspaceID = "ready"
    ready.branch = "next"
    mac.work.workspaces.append(ready)
    mac.work.progress[ready.workspaceID] = .with { $0.workspaceID = ready.workspaceID; $0.stage = .readyForPr }
    let rows = PhoneRoot.drawerRows(hosts: [mac], facts: [:], now: Date())
    let active = try #require(rows.first { $0.stage == .inReview })
    #expect(PhoneHomeReview(active, in: [source])?.available == false)
    let home = PhoneHomeValues.of(rows: rows, needsYou: 1, machines: [machine])
    #expect(home.summary == "1 agent is working, 1 item needs you, and 1 is ready to ship.")
    #expect(home.summary(includingAgents: true, reviewSources: [source])
            == "1 agent is working, 1 item needs you, 1 workspace is in review, and 1 is ready to ship.")
    #expect(home.summary(includingAgents: false, reviewSources: [source])
            == "1 item needs you, 1 workspace is in review, and 1 is ready to ship.")
    #expect(home.ship.map(\.workspace.id) == [ready.workspaceID])
    #expect(home.needsYou == 1 && home.workingCount == 1)
}

@MainActor @Test func a4255_sameWorkspaceIDDifferentMacsCountsOnceOnEach() async throws {
    let setup = try await A710Setup.make(bundle: nil)
    defer { Task { await setup.end() } }
    var home = try a4255Mac(setup)
    home.work.chats = []
    let connection = try #require(setup.model.connection(ofRecord: home.id))
    var office = home
    office.record.id = "office"
    office.record.firstHostID = "other-mac"
    let hosts = [home, office]
    let machines = hosts.map { PhoneMachineRow(recordID: $0.id, machine: .home, address: "", link: .connected) }
    let sources = hosts.map { PhoneDrawerGroups($0, machine: $0.record.name, connection: connection) }
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: Date())
    let needs = NeedsYouValues(host: .home)
    let values = PhoneHomeValues.of(rows: rows + rows, needsYou: needs, machines: machines, hosts: hosts, shippingTargets: [:])
    #expect(values.summary(includingAgents: false, reviewSources: sources) == "2 workspaces are in review.")
    #expect(values.summary(includingAgents: false, reviewSources: [sources[0]]) == "1 workspace is in review.")
    #expect(values.ship.isEmpty && values.needsYou == 0 && values.waiting?.total == 0)
    #expect(needs.shippingNote == nil && needs.count == 0)
    #expect(values.summary(includingAgents: false).isEmpty)
    let empty = PhoneHomeValues.of(rows: [], needsYou: 0, machines: machines)
    #expect(empty.summary(includingAgents: false, reviewSources: sources).isEmpty)
}

@MainActor @Test func a4255_incompleteStaleOrAmbiguousReviewSourcesCannotSupplyACount() async throws {
    let setup = try await A710Setup.make(bundle: nil)
    defer { Task { await setup.end() } }
    let mac = try a4255Mac(setup)
    let connection = try #require(setup.model.connection(ofRecord: mac.id))
    let machine = PhoneMachineRow(recordID: mac.id, machine: .home, address: "", link: .connected)
    func rows(_ host: PhoneHost) -> [PhoneDrawerRow] { PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()) }
    func source(_ host: PhoneHost) -> PhoneDrawerGroups {
        PhoneDrawerGroups(host, machine: host.record.name, connection: connection)
    }
    let live = source(mac)
    var values = PhoneHomeValues.of(rows: rows(mac), needsYou: 0, machines: [machine])
    #expect(values.summary(includingAgents: false, reviewSources: [live]) == "1 workspace is in review.")
    let offline = PhoneDrawerGroups(mac, machine: mac.record.name, connection: nil)
    var duplicate = mac
    duplicate.record.id = "same-mac"
    for sources in [[], [offline], [live, live], [live, source(duplicate)]] {
        #expect(values.summary(includingAgents: false, reviewSources: sources).isEmpty)
    }
    let changes: [(inout PhoneHost) -> Void] = [
        { $0.state = .disconnected }, { $0.catchingUp = true }, { $0.record.firstHostID = "replacement" },
        { $0.host.epoch = nil }
    ]
    for change in changes {
        var changed = mac
        change(&changed)
        #expect(values.summary(includingAgents: false, reviewSources: [source(changed)]).isEmpty)
    }
    var wrong = mac
    wrong.work.projects[0].originURL = "https://github.com/team/other"
    let invalid = PhoneHomeValues.of(rows: rows(wrong), needsYou: 0, machines: [machine])
    #expect(invalid.summary(includingAgents: false, reviewSources: [live]).isEmpty)
    values.machines = [machine, machine]
    #expect(values.summary(includingAgents: false, reviewSources: [live]).isEmpty)
    values.machines = [machine]
    values.machines[0].link = .connecting
    #expect(values.summary(includingAgents: false, reviewSources: [live]).isEmpty)
    let stale = PhoneHomeValues.of(rows: rows(mac), needsYou: NeedsYouValues(host: .home, stale: true), machines: [machine])
    #expect(stale.summary(includingAgents: true, reviewSources: [live]) == stale.summary)
    #expect(stale.summary.contains("last known"))
}
