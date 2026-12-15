import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3626Queue() -> NeedsYouValues {
    var values = NeedsYouChiefSample.values()
    values.setups = [NeedsYouSetup(
        recordID: "other", workspaceID: "checkout", workspace: "Checkout", project: "Shop",
        cause: "Setup failed", age: "2m", machine: .work)]
    return values
}

@MainActor @Test func a3626_countsMatchTheEntireQueueWithoutDuplicatingAsks() throws {
    var queue = a3626Queue()
    var other = try #require(queue.asks.first)
    queue.asks.append(other)
    other.recordID = "another"
    queue.asks.append(other)
    let needs = PhoneHomeNeeds(queue, machines: [])
    #expect(needs.counts == [.all: 6, .decide: 4, .test: 1, .do: 1])
    #expect(needs.items.map(\.kind) == [.chief, .chief, .chief, .stopped])
    #expect(needs.additional.map(\.kind) == [.stopped, .setup])
    #expect(needs.items.count + needs.more == needs.total)
    #expect(Set((needs.items + needs.additional).map(\.id)).count == needs.total)
}

@MainActor @Test func a3626_onlyCurrentAndFullyRepresentedWorkCanClaimActivityAndClear() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    var host = try #require(setup.model.hosts.first)
    host.work.projects[0].kind = .git
    host.work.workspaces[0].createdMs = 1
    host.work.chats[0].createdMs = 2
    host.work.chats[0].agent = "claude"
    host.work.agents = AgentSamples.agents
    let rows = PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date())
    let machine = PhoneMachineRow(recordID: host.id, machine: .home, address: "home", link: .connected, workspaces: 1)
    var queue = NeedsYouValues(host: .home)
    let current = PhoneHomeValues.of(rows: rows, needsYou: queue, machines: [machine], hosts: [host])
    let verified = PhoneAgentDetails(home: current, hosts: [host], sources: PhoneDrawerGroups.live(setup.model), generations: [:])
    let live = PhoneHomeOverview(current, details: verified, available: true)
    #expect(live.active == 1 && live.clear)
    #expect(!PhoneHomeOverview(current, details: verified, available: false).clear)
    #expect(PhoneHomeOverview(current, details: PhoneAgentDetails(), available: true).active == nil)
    var missing = current
    missing.rows = []
    #expect(!PhoneHomeOverview(missing, details: verified, available: true).clear)
    missing = current
    missing.syncedRecordIDs = nil
    #expect(PhoneHomeOverview(missing, details: verified, available: true).active == nil)
    missing = current
    missing.machines[0].needsYou = 1
    #expect(!PhoneHomeOverview(missing, details: verified, available: true).clear)
    missing = current
    missing.waiting = PhoneHomeNeeds(a3626Queue(), machines: [machine])
    #expect(!PhoneHomeOverview(missing, details: verified, available: true).clear)
    queue.stale = true
    missing.waiting = PhoneHomeNeeds(queue, machines: [machine])
    let stale = PhoneHomeOverview(missing, details: verified, available: true)
    #expect(!stale.clear && stale.active == nil)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3626_narrowLayoutExpandsLocallyAndKeepsTheAllRoute() async throws {
    let needs = PhoneHomeNeeds(a3626Queue(), machines: [])
    let hidden = "home.needsYou." + (try #require(needs.additional.first)).id
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        var opens = 0
        let content = ScrollView {
            VStack(alignment: .leading) {
                PhoneHomeOverviewHeader(date: NeedsYouChiefSample.now, active: 2)
                PhoneHomeNeedsHeader(count: needs.total, counts: needs.counts) { opens += 1 }
                PhoneHomeNeedsList(needs: needs, expandInPlace: true) { opens += 1 }
            }
        }.frame(width: 284)
        let (window, root) = PhoneSnapshot.laidOutView(of: content, dynamicTypeSize: size)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(root)
        for id in ["home.date", "home.working", "home.needsYou.kind.decide", "home.needsYou.kind.test", "home.needsYou.kind.do"] {
            #expect(nodes.contains { $0.id == id })
        }
        #expect(!nodes.contains { $0.id == hidden })
        let more = try #require(nodes.first { $0.id == "home.needsYou.more" })
        #expect(more.press())
        await phoneEventually("Extra row appears") { a3012Nodes(root).contains { $0.id == hidden } }
        #expect(opens == 0)
        let extra = try #require(a3012Nodes(root).first { $0.id == hidden })
        #expect(extra.press() && opens == 1)
        let collapse = try #require(a3012Nodes(root).first { $0.id == "home.needsYou.more" })
        #expect(collapse.press())
        await phoneEventually("Extra row goes away") { !a3012Nodes(root).contains { $0.id == hidden } }
        let all = try #require(a3012Nodes(root).first { $0.id == "home.needsYou" })
        #expect(all.press() && opens == 2)
    }
}
#endif
