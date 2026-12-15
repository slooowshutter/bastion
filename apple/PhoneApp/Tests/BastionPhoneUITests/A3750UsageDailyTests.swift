import Observation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3750_queryIsExplicitOnTheLoadedMacWithItsOwnActorGeneration() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let id = setup.record.id
    let model = setup.model
    // An actor replacement does not reset the view generation.
    model.modelListsConnection[id, default: 0] += 1
    let host = try #require(PhoneUsageSource.live(recordID: id, model: model))
    let source = try #require(host.daily)
    #expect(PhoneUsageSource.live(recordID: id, model: model, home: true)?.daily == nil)
    let loader = PhoneUsageLoader()
    let zone = try #require(TimeZone(identifier: "Asia/Kathmandu"))
    let visit = PhoneUsageLoader.Request(recordID: id, period: .week, connectionID: host.connectionID, identity: host.models?.id)
    await loader.load(visit, source: host, timeZone: zone)
    let request = try #require(loader.report?.models)
    let target = try #require(loader.report?.daily)
    let record = setup.record
    var machine = PhoneMachineRow(recordID: id, machine: PhoneRoot.machine(of: record),
                                  address: PairingAddress.text(of: record.endpoint), link: .connected)
    #expect(source.target(request, timeZone: zone, on: machine) == target)
    #expect(source.target(request, timeZone: .gmt, on: machine) == nil)
    machine.recordID = "another"
    #expect(source.target(request, timeZone: zone, on: machine) == nil)
    func queries() async -> [BNUsageQuery] {
        await setup.host.commands.compactMap { command in
            if case .usageQuery(let query) = command { return query }
            return nil
        }
    }
    let initial = await queries()
    #expect(initial.map(\.groupBy) == [[.workspace]])
    var expected = try #require(initial.first)
    expected.groupBy = [.day, .organization, .agent, .account]
    // The test host refuses usage reads. Check the real bound command, including both endpoints and offset.
    do {
        _ = try await source.query(target.request)
        Issue.record("The scripted Mac did not refuse usage.")
    } catch {
        #expect(error is CommandError)
    }
    #expect(await queries() == initial + [expected])
    await loader.load(visit, source: host, timeZone: zone)
    #expect(loader.report?.daily?.attempt != target.attempt)
    model.modelListsConnection[id, default: 0] += 1
    #expect(source.target(request, timeZone: zone) == nil)
    let replaced = try #require(PhoneUsageSource.live(recordID: id, model: model)?.daily)
    #expect(replaced.target(request, timeZone: zone) == nil)
    #expect(await queries().map(\.groupBy) == [[.workspace], expected.groupBy, [.workspace]])
}

@MainActor @Observable private final class A3750Host {
    let machine = PhoneMachineRow(recordID: "mac", machine: .home, address: "home", link: .connected)
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var work = WorkState()
    var epoch: UInt32 = 1
    var online = true
    var changeDuringRead = false
    var requests: [DailyAccountSpend.Request] = []

    init() {
        work.organizations = [.with {
            $0.organizationID = BastionID.make()
            $0.name = "Studio"
            $0.createdMs = 1
            $0.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Team" }]
        }]
        work.agents = [.with { $0.agentID = "claude"; $0.kind = .claude }]
    }

    func source() -> PhoneUsageSource {
        let identity = PhoneToolActivity.Identity(recordID: machine.id, hostID: "paired", connection: ObjectIdentifier(self), generation: 4)
        let link = PhoneMachineLink.ID(source: identity, commandGeneration: 1, device: "phone", epoch: epoch)
        return PhoneUsageSource(
            connectionID: identity.connection, now: now, organizations: work.organizations,
            limits: { _ in .init() }, tokens: { _ in .init() },
            models: .init(id: .init(machine: identity, epoch: epoch), current: { self.online }, query: { _ in .init() }),
            daily: .init(link: link, current: { row in
                guard self.online, self.epoch == link.epoch, row == nil || row == self.machine else { return nil }
                return (self.work, self.now)
            }, query: { try await self.spend($0) }))
    }

    private func spend(_ request: DailyAccountSpend.Request) throws -> DailyAccountSpend {
        requests.append(request)
        if requests.count == 1 { throw CommandError(code: .internal, message: "Internal host detail") }
        var report = BNUsageReport()
        if requests.count != 2 {
            report.rows = [.with {
                $0.keys = ["2027-01-15", work.organizations[0].organizationID, "claude", "Team"]
                $0.turns = 1
                $0.costReportedUsd = 4
            }]
        }
        if changeDuringRead { work.organizations[0].accounts[0].accountID = BastionID.make() }
        return try #require(DailyAccountSpend(report, request: request))
    }
}

@MainActor @Test func a3750_revalidateTheSameCalendarAndOwnerSnapshot() async throws {
    let live = A3750Host()
    let host = live.source()
    let source = try #require(host.daily)
    let loader = PhoneUsageLoader()
    let visit = PhoneUsageLoader.Request(recordID: live.machine.id, period: .today, connectionID: host.connectionID)
    await loader.load(visit, source: host, timeZone: .gmt)
    let request = try #require(loader.report?.models)
    let target = try #require(loader.report?.daily)
    #expect(source.target(request, timeZone: .gmt) == target)
    live.now.addTimeInterval(60)
    #expect(source.target(request, timeZone: .gmt) == target)
    live.now.addTimeInterval(86_400)
    #expect(source.target(request, timeZone: .gmt) == nil)
    live.now = host.now
    live.online = false
    #expect(source.target(request, timeZone: .gmt) == nil)
    live.online = true
    live.epoch += 1
    #expect(source.target(request, timeZone: .gmt) == nil)
    #expect(live.source().daily?.target(request, timeZone: .gmt) == nil)
    live.epoch -= 1
    live.work.organizations[0].name = "Studio 2"
    #expect(source.target(request, timeZone: .gmt) != target)
    live.work.organizations[0].name = "Studio"
    #expect(source.target(request, timeZone: .gmt) == target)
    live.work.organizations[0].accounts[0].accountID = BastionID.make()
    #expect(source.target(request, timeZone: .gmt) != target)
    #expect(live.requests.isEmpty)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3750_explicitRetryAndPeriodRefreshDismissalInNarrowUsageSheet() async throws {
    let live = A3750Host()
    let sheet = PhoneUsageSheet(machines: [live.machine]) { _ in live.source() }
        .environment(\.scenePhase, .active).environment(\.timeZone, .gmt)
        .frame(width: PhoneTheme.Drawer.width)
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    func press(_ id: String) throws {
        let button = try #require(node(id))
        #expect(button.press())
    }
    await phoneEventually("daily disclosure") { node("usage.daily.open") != nil }
    #expect(live.requests.isEmpty)
    try press("usage.daily.open")
    await phoneEventually("manual retry") { node("usage.daily.retry") != nil }
    #expect(node("usage.daily.total") == nil && live.requests.count == 1)
    try press("usage.daily.retry")
    await phoneEventually("honest empty state") { node("usage.daily.empty") != nil }
    #expect(live.requests.count == 2 && live.requests.first == live.requests.last)
    try press("usage.week")
    await phoneEventually("closed for weekly period") { node("usage.daily.open") != nil && node("usage.daily.empty") == nil }
    #expect(live.requests.count == 2)
    try press("usage.daily.open")
    await phoneEventually("weekly chart") { node("usage.daily.chart") != nil }
    let legend = try #require(node("usage.daily.legend.0"))
    let label = legend.object.accessibilityLabel?() ?? ""
    #expect(label.contains("Team") && label.contains("$4.00"))
    #expect(legend.press())
    #expect(live.requests.first?.interval.lowerBound != live.requests.last?.interval.lowerBound)
    try press("usage.refresh")
    await phoneEventually("closed after refresh") { node("usage.daily.open") != nil && node("usage.daily.chart") == nil }
    #expect(live.requests.count == 3)
    live.changeDuringRead = true
    try press("usage.daily.open")
    await phoneEventually("discard account replacement") { node("usage.daily.stale") != nil }
    #expect(live.requests.count == 4 && node("usage.daily.total") == nil && node("usage.daily.open") == nil)
}
#endif
