import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3689_onlyAnExplicitCheckReadsBothCurrentRegistries() async throws {
    let folder = try PhoneTempFolder().make()
    let home = FixtureWorld()
    let work = FixtureWorld()
    try folder.records.save([FixtureHost.record, FixtureToolComparison.record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { url in
            url == FixtureHost.awayEndpoint ? FixtureDialer(world: work, comparison: .work) :
                FixtureDialer(world: home, comparison: .home)
        }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    func rows() -> [PhoneMachineRow] {
        PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    }
    await phoneEventually("Both paired Macs have reported their agents") {
        let options = PhoneToolsComparisonChecks.options(rows(), model: model)
        return options.count == 2 && options.allSatisfy { $0.mac.checks["codex"] == .unchecked }
    }
    let machines = rows()
    let options = PhoneToolsComparisonChecks.options(machines, model: model)
    let left = try #require(options.first)
    let right = try #require(options.last)
    let checks = PhoneToolsComparisonChecks()
    checks.reconcile(options)
    checks.select(right.mac.id, first: true, from: options)
    let selected = checks.selection(options)
    #expect(selected == [right, left])
    let duplicates = PhoneToolsComparisonChecks.options(machines + machines, model: model)
    #expect(duplicates.isEmpty)
    checks.check(options, machines: machines, model: model)
    #expect(!checks.busy)
    #expect(await home.agentChecks.isEmpty)
    #expect(await work.agentChecks.isEmpty)

    checks.check(selected, machines: machines, model: model)
    checks.check(selected, machines: machines, model: model)
    #expect(checks.busy)
    await phoneEventually("Checks completed") { !checks.busy }
    #expect(checks.notice == nil)
    for world in [home, work] {
        let commands = await world.agentChecks
        #expect(commands.map(\.agentID).sorted() == ["claude", "codex"])
        #expect(commands.allSatisfy { $0.account == "a" })
    }
    let report = checks.results(for: selected)
    let first = try #require(report[right.mac.id])
    let second = try #require(report[left.mac.id])
    let comparisons = DashboardCheckRow.rows(first, second)
    #expect(comparisons.first(where: { $0.id == "codex" })?.result == .different)
    #expect(comparisons.first(where: { $0.id == "claude" })?.result == .same)
    let replaced = PhoneToolsComparisonChecks.Target(link: right.link, registry: ~right.registry, mac: right.mac)
    #expect(checks.results(for: [replaced, left]).isEmpty)
    checks.reconcile([replaced, left])
    #expect(checks.results(for: selected).isEmpty)
    #expect(checks.notice != nil)

    checks.check(selected, machines: machines, model: model)
    model.modelListsConnection[left.mac.id, default: 0] += 1
    await phoneEventually("Replaced generation expires the pending pair") { !checks.busy }
    #expect(checks.results(for: selected).isEmpty)
    #expect(checks.notice != nil)
    #expect(await home.agentChecks.count == 2)
    #expect(await work.agentChecks.count == 2)
}
#endif
