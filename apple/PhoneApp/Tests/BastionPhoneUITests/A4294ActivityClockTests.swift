import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4294_recentContinueAndAllWorkspacesCompareTheSameInstantAcrossMacs() throws {
    let now = Date(timeIntervalSince1970: 1_790_000_000)
    func machine(_ name: String, _ ms: UInt64) -> PhoneHost {
        var host = NeedsYouChiefSample.host
        host.record.id = name
        host.record.name = name
        host.record.firstHostID = "host-" + name
        host.host.epoch = 7
        var sample = phoneSnapshot()
        sample.projects[0].kind = .git
        sample.workspaces[0].createdMs = 1_789_000_000_000
        sample.chats[0].activeMs = ms
        host.work.projects = sample.projects
        host.work.workspaces = sample.workspaces
        host.work.chats = [sample.chats[0]]
        return host
    }
    let hosts = [machine("Local", 1_789_999_994_000), machine("Fast", 1_790_000_599_000),
                 machine("Slow", 1_789_999_398_000), machine("Future", 1_790_000_601_000)]
    let link = Connection(dialer: FixtureDialer(), credentials: Credentials(deviceID: BastionID.make(), token: BastionID.make(), build: "test"))
    let sources = hosts.map { PhoneDrawerGroups($0, machine: $0.id, connection: link, recordGeneration: 3) }
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: now)
    let values = PhoneDrawerValues(rows: rows, groupHosts: sources)
    let machines = hosts.map { PhoneMachineRow(recordID: $0.id, machine: .home, address: $0.id, link: .connected) }
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: machines)
    let details = PhoneAgentDetails(home: home, hosts: hosts, sources: sources, generations: [:])
    let offsets: [String: TimeInterval] = ["Fast": 600, "Slow": -600, "Future": 600]
    let clocks = PhoneModel.HostClock.activityClocks(in: sources) { identity in
        guard identity.generation == 3, identity.connection == ObjectIdentifier(link),
              identity.epoch == 7, identity.hostID == "host-" + identity.recordID,
              let seconds = offsets[identity.recordID] else { return nil }
        return .init(host: .init(recordID: identity.recordID, offset: seconds), watched: nil)
    }
    #expect(clocks.count == 3)
    let order = ["Fast", "Slow", "Local"]
    let recents = PhoneCommandRecent.list(in: values, at: now, clocks: clocks)
    #expect(recents.map(\.row.recordID) == order)
    #expect(recents.first?.chat.activeMs == 1_790_000_599_000)
    let cards = home.continuations(at: now, clocks: clocks)
    #expect(cards.map(\.row.recordID) == order)
    #expect(cards.first?.touched == 1_789_999_999_000)
    #expect(cards.first?.chat.activeMs == recents.first?.chat.activeMs)
    let workspaces = details.byActivity(at: now, clocks: clocks)
    #expect(workspaces.map(\.workspace.machine) == order + ["Future"])
    #expect(workspaces.first?.activity == now.addingTimeInterval(-1))
    #expect(workspaces.last?.activity == nil)

    let retired = PhoneModel.HostClock.activityClocks(in: sources) { _ in nil }
    #expect(retired.isEmpty)
    #expect(PhoneCommandRecent.list(in: values, at: now, clocks: retired).map(\.row.recordID) == ["Local", "Slow"])
    let duplicate = PhoneModel.HostClock.activityClocks(in: sources + sources) { _ in
        Issue.record("An ambiguous pairing must not supply a clock")
        return nil
    }
    #expect(duplicate.isEmpty)
    let fast = try #require(rows.first { $0.recordID == "Fast" })
    var chat = try #require(fast.chats.first)
    for ms in [UInt64.zero, 1, UInt64.max] {
        chat.activeMs = ms
        #expect(fast.activityMs(chat, clocks: clocks, through: 1_790_000_000_000) == nil)
    }
}
