import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor
private func a3102Needs(tests: Bool = false, setup: Bool = false, multiple: Bool = false) -> NeedsYouValues {
    var host = NeedsYouChiefSample.host
    var snapshot = BNHostSnapshot()
    snapshot.projects = host.work.projects
    if tests {
        snapshot.workspaces = [.with {
            $0.workspaceID = "ws-f1"
            $0.name = "Live standings"
            $0.state = .ready
        }]
    }
    NeedsYouFixture.add(to: &snapshot, setupFailed: setup, now: NeedsYouChiefSample.now)
    host.work.chief = ChiefState()
    host.work.workspaces = snapshot.workspaces
    for progress in snapshot.workspaceProgress { host.work.progress[progress.workspaceID] = progress }
    var other = host
    other.record.id = "work"
    other.record.name = "Work Mac"
    return NeedsYouValues.of(hosts: multiple ? [host, other] : [host], facts: [:], answers: NeedsYouAnswerState(), now: NeedsYouChiefSample.now)
}

@MainActor
private func a3102Home(_ needs: NeedsYouValues) -> PhoneHomeValues {
    .of(rows: PhoneDrawerSample.rows, needsYou: needs, machines: [], talking: true)
}

@MainActor
@Test func a3102_emptyPreservesWorkingShippingAndTalk() throws {
    let home = a3102Home(a3102Needs())
    let waiting = try #require(home.waiting)
    #expect(waiting.items.isEmpty && waiting.more == 0 && home.needsYou == 0)
    #expect(home.working == PhoneDrawerSample.home.working)
    #expect(home.ship == PhoneDrawerSample.home.ship)
    #expect(home.talking)
}

@MainActor
@Test func a3102_testsAloneShowOpenTitlesAndIgnoreDeferredTests() throws {
    let home = a3102Home(a3102Needs(tests: true))
    let waiting = try #require(home.waiting)
    #expect(home.needsYou == 0)
    #expect(home.summary.contains("1 item needs you"))
    #expect(waiting.items.map(\.kind) == [.test])
    #expect(waiting.items.first?.title == "Watch the lap times refresh")
    #expect(waiting.items.first?.detail == "Live standings")
}

@MainActor
@Test func a3102_failedSetupAloneNamesTheWorkspaceWithoutItsLog() throws {
    let home = a3102Home(a3102Needs(setup: true))
    let waiting = try #require(home.waiting)
    #expect(home.needsYou == 0 && waiting.total == 1)
    #expect(waiting.items.map(\.kind) == [.setup])
    #expect(waiting.items.first?.title == "The setup of Stripe checkout failed")
    #expect(waiting.items.first?.detail == "Bastion")
}

@MainActor
@Test func a3102_priorityKeepsUrgentBadgeSeparateAndCountsOverflow() throws {
    var needs = a3102Needs(tests: true, setup: true)
    let urgent = NeedsYouChiefSample.values()
    needs.chief = Array(urgent.chief.prefix(1))
    needs.asks = urgent.asks
    let home = a3102Home(needs)
    let waiting = try #require(home.waiting)
    #expect(home.needsYou == 2 && waiting.total == 4 && waiting.more == 0)
    #expect(waiting.items.map(\.kind) == [.chief, .stopped, .test, .setup])
    #expect(waiting.items.map(\.title) == [
        "Which currency on the billing page?", "Tie-break rules", "Watch the lap times refresh", "The setup of Stripe checkout failed",
    ])
    #expect(waiting.items[1].detail.contains("Standings tie-break"))
    #expect(waiting.items[1].detail.contains("Approve or deny"))
    needs.chief = urgent.chief
    let overflow = try #require(a3102Home(needs).waiting)
    #expect(overflow.items.map(\.kind) == [.chief, .chief, .chief, .stopped])
    #expect(overflow.more == 2 && overflow.total == 6)
}

@MainActor
@Test func a3102_staleKeepsLastKnownTitlesAndAvoidsLiveClaims() throws {
    var needs = a3102Needs(tests: true)
    needs.stale = true
    let home = a3102Home(needs)
    #expect(home.waiting?.items.first?.title == "Watch the lap times refresh")
    #expect(home.summary.contains("last known"))
    #expect(!home.summary.contains("working"))
    let machine = PhoneMachineRow(recordID: "home", machine: .home, address: "", link: .connecting)
    let reconnecting = PhoneHomeValues.of(rows: [], needsYou: a3102Needs(), machines: [machine])
    #expect(reconnecting.summary.contains("last known"))
    #expect(reconnecting.waiting?.items.isEmpty == true)
}

@MainActor
@Test func a3102_sameWorkspaceAndItemOnTwoMachinesRemainDistinct() throws {
    let waiting = try #require(a3102Home(a3102Needs(tests: true, multiple: true)).waiting)
    #expect(Set(waiting.items.map(\.id)).count == 2)
    #expect(waiting.items.map(\.detail) == ["Live standings · Home Mac", "Live standings · Work Mac"])
}

#if os(macOS)
@MainActor
@Test func a3102_dashboardDrawsWaitingItemsAtBothTextSizes() throws {
    var needs = a3102Needs(tests: true, setup: true)
    let urgent = NeedsYouChiefSample.values()
    needs.chief = Array(urgent.chief.prefix(1))
    needs.asks = urgent.asks
    let home = PhoneHomeValues.of(rows: PhoneDrawerSample.rows, needsYou: needs, machines: [])
    let screen = PhoneHomeScreen(values: home).environment(\.phoneDrawerMenu, {})
    let regular = try PhoneSnapshot.png(drawing: screen)
    let large = try PhoneSnapshot.png(drawing: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    #expect(!regular.isEmpty && regular != large)
    if let folder = ProcessInfo.processInfo.environment["A3102_SHOTS"], !folder.isEmpty {
        let path = URL(fileURLWithPath: folder, isDirectory: true)
        try regular.write(to: path.appendingPathComponent("dashboard.png"))
        try large.write(to: path.appendingPathComponent("dashboard-large.png"))
    }
}
#endif
