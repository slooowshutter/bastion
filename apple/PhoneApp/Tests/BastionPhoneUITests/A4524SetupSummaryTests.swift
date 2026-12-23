import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a4524_directionalSummaryRequiresTheCurrentPairAndDoesNotRepeatChecks() async throws {
    let folder = try PhoneTempFolder().make()
    let home = FixtureWorld(), work = FixtureWorld()
    try folder.records.save([FixtureHost.record, FixtureToolComparison.record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { url in
            url == FixtureHost.awayEndpoint ? FixtureDialer(world: work, comparison: .work) :
                FixtureDialer(world: home, comparison: .home)
        }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    @MainActor func machines() -> [PhoneMachineRow] {
        PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    }
    let checks = PhoneToolsComparisonChecks()
    @MainActor func selection() -> [PhoneToolsComparisonChecks.Target] {
        checks.selection(PhoneToolsComparisonChecks.options(machines(), model: model))
    }
    await phoneEventually("Both Macs ready") {
        let pair = selection()
        return pair.count == 2 && pair.allSatisfy { $0.mac.checks["codex"] == .unchecked }
    }
    let pair = selection()
    try #require(pair.count == 2)
    #expect(checks.results(for: pair).isEmpty)
    checks.check(pair, machines: machines(), model: model)
    await phoneEventually("Checked once") { !checks.busy }
    let report = checks.results(for: pair)
    let first = try #require(report[pair[0].mac.id])
    let second = try #require(report[pair[1].mac.id])
    let summary = try #require(DashboardCheckRow.setupSummary(from: first, to: second))
    #expect(summary.contains("\(second.name) compared with \(first.name)"))
    #expect(summary.contains("Codex"))
    model.modelListsConnection[second.id, default: 0] += 1
    #expect(checks.results(for: selection()).isEmpty)
    #expect(await home.agentChecks.count == 2)
    #expect(await work.agentChecks.count == 2)
}
#endif
