import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func a3571Owner() -> BNOrganization {
    .with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.accounts = [
            .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Main" },
            .with { $0.accountID = BastionID.make(); $0.agent = "codex"; $0.name = "Main" },
            .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Reserve" },
        ]
    }
}

@Test func a3571_namesMustResolveToOneValidOrganizationAndTheExactConfiguredOrder() throws {
    let owner = a3571Owner()
    #expect(OrganizationAccounts.claudeOwner(of: "Reserve", in: [owner]) == owner)
    var changed = owner
    changed.organizationID = BastionID.make()
    changed.name = "Other"
    changed.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "reserve" }]
    #expect(OrganizationAccounts.claudeOwner(of: "Reserve", in: [owner, changed]) == nil)
    let account = try #require(owner.accounts.first)
    changed.accounts[0].name = "Different"
    changed.accounts[0].accountID = account.accountID
    #expect(OrganizationAccounts.claudeOwner(of: "Reserve", in: [owner, changed]) == nil)
    let edits: [(inout BNOrganization) -> Void] = [
        { $0.accounts[0].agent = "" }, { $0.accounts[0].accountID = "missing" },
        { $0.accounts[0].name = " reserve " }, { $0.organizationID = "" },
        { $0.name = "Other\nMac" },
    ]
    for edit in edits {
        var invalid = owner
        edit(&invalid)
        #expect(OrganizationAccounts.claudeOwner(of: "Reserve", in: [invalid]) == nil)
    }
    let selected = try #require(owner.accounts.last)
    let request = BNPreferClaudeAccount.with {
        $0.organizationID = owner.organizationID
        $0.organizationName = owner.name
        $0.expectedAccounts = owner.accounts
        $0.accountID = selected.accountID
    }
    let expected = try #require(PhoneAccountOrder.preferred(request, in: owner))
    #expect(expected.accounts == [selected, owner.accounts[1], account])
    #expect(PhoneAccountOrder.preferred(request, in: expected) == nil)
    var readings = PhoneUsageReport()
    readings.limits = [.init(id: .init(kind: "claude", account: "Main", name: "session"),
                             percent: 45, reset: nil, expired: false)]
    let rows = PhoneHomeUsageAccount.claudeRows(readings, organizations: [expected])
    #expect(rows.map(\.title) == ["Reserve", "Main"])
    #expect(rows.first?.windows.allSatisfy { $0.percent == nil } == true)
    #expect(rows.last?.windows.first?.percent == 45)
    readings.limitsCut = true
    let partial = PhoneHomeUsageAccount.claudeRows(readings, organizations: [expected])
    #expect(partial.map(\.title) == ["Reserve", "Main"] && partial.flatMap(\.windows).allSatisfy { $0.percent == nil })
}

@MainActor @Test func a3571_onlyOneConfirmedChoiceOnTheSelectedMacAndNoFallbackForOlderHosts() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let home = PhoneTestHost()
    let office = PhoneTestHost()
    let owner = a3571Owner()
    var records: [HostRecord] = []
    for (name, host) in [("Home", home), ("Office", office)] {
        var snapshot = phoneSnapshot()
        snapshot.organizations = [owner]
        snapshot.projects[0].organizationID = owner.organizationID
        await host.set(snapshot: snapshot)
        let url = try #require(URL(string: "ws://127.0.0.1:\(name == "Home" ? 7433 : 7434)/v1/socket"))
        records.append(try await pairedRecord(id: name, name: name, url: url, host: host, keys: keys))
    }
    try folder.records.save(records)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { PhoneTestDialer(host: $0.port == 7434 ? office : home, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop() } }
    let picker = PhoneAccountPicker(model)
    await phoneEventually("both Macs current") { model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp } }
    let first = try #require(picker.option("Main", on: "Office"))
    let chosen = try #require(picker.option("Reserve", on: "Office"))
    #expect(first.first && !chosen.first)
    #expect(await picker.prepare(first) == nil)
    #expect(chosen != picker.option("Reserve", on: "Home"))
    #expect(chosen.explanation.contains("Office") && chosen.explanation.contains("Studio") && chosen.explanation.contains("Reserve"))
    #if os(macOS)
    let source = try #require(PhoneUsageSource.live(recordID: "Office", model: model, home: true))
    let noReadings = PhoneHomeUsageAccount.claudeRows(.init(), organizations: source.organizations)
    let cards = PhoneAccountWindows(
        accounts: noReadings, host: source, scope: "settings.accounts", choice: .constant(.week),
        priority: (picker, "Office"))
    let (window, view) = PhoneSnapshot.laidOutView(
        of: cards.frame(width: PhoneTheme.Drawer.width), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(view)
    #expect(nodes.contains { $0.id == "settings.accounts.first" })
    #expect(nodes.contains { $0.id == "settings.accounts.pick" })
    #endif
    let cancelled = try #require(await picker.prepare(chosen))
    picker.cancel()
    let confirm = try #require(await picker.prepare(chosen))
    await picker.confirm(cancelled)
    func writes(_ host: PhoneTestHost) async -> [BNCommand.OneOf_Body] {
        await host.commands.filter {
            switch $0 {
            case .preferClaudeAccount, .updateOrganization: true
            default: false
            }
        }
    }
    #expect(await writes(office).isEmpty)
    // This older test server answers unknown commands with Done. It cannot confirm an order.
    async let once: Void = picker.confirm(confirm)
    async let duplicate: Void = picker.confirm(confirm)
    _ = await (once, duplicate)
    #expect(await writes(office) == [.preferClaudeAccount(chosen.request)])
    #expect(await writes(home).isEmpty)
    #expect(!picker.busy && picker.message(on: "Office") != nil && picker.message(on: "Home") == nil)
    #expect(picker.option("Main", on: "Office") == first)
    let stale = try #require(await picker.prepare(chosen))
    var renamed = owner
    renamed.name = "Different"
    try await office.pushHostEvent(.with { $0.organizationUpserted = renamed })
    await phoneEventually("new owner") { picker.option("Reserve", on: "Office")?.owner == renamed }
    await picker.confirm(stale)
    #expect(await picker.prepare(chosen) == nil)
    #expect(await writes(office).count == 1)
    #expect(await writes(home).isEmpty)
}
