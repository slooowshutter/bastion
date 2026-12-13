import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A3630Host {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var work = WorkState()
    var connected = true
    var cut = false
    var disconnectDuringQuery = false
    var requests: [UsageSplitCosts.Request] = []
    let history: BNLimitSamples

    init() {
        let owner = BNOrganization.with {
            $0.organizationID = BastionID.make()
            $0.name = "Studio"
            $0.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Team" }]
        }
        let project = BNProject.with { $0.projectID = BastionID.make(); $0.organizationID = owner.organizationID }
        work.organizations = [owner]
        work.projects = [project]
        work.agents = [.with { $0.agentID = "claude"; $0.kind = .claude }]
        work.workspaces = ["Landing", "Reports"].map { name in
            .with { $0.workspaceID = BastionID.make(); $0.projectID = project.projectID; $0.name = name }
        }
        history = .with { samples in
            samples.samples = ["session", "weekly_all"].map { window in
                .with {
                    $0.tsMs = 1_799_999_999_000
                    $0.agent = "claude"
                    $0.account = "Team"
                    $0.standardWindow = window
                    $0.usedPercent = 80
                    $0.resetsAtMs = 1_800_000_060_000
                }
            }
        }
    }

    func host() -> PhoneUsageSource {
        let machine = PhoneToolActivity.Identity(recordID: "mac", hostID: "paired", connection: ObjectIdentifier(self), generation: 1)
        let identity = PhoneModelSpendSource.ID(machine: machine, epoch: 2)
        return PhoneUsageSource(
            connectionID: machine.connection, now: now, organizations: work.organizations,
            limits: { [history] _ in history }, tokens: { _ in .init() },
            models: .init(id: identity, current: { self.connected }, query: { _ in .init() }),
            split: .init(id: identity, current: { self.connected ? (self.work, self.now) : nil }, query: { await self.costs($0) }))
    }

    private func costs(_ request: UsageSplitCosts.Request) -> BNUsageReport {
        requests.append(request)
        if disconnectDuringQuery { connected = false }
        return .with { report in
            report.cut = cut
            report.rows = zip(work.workspaces, [6.0, 2.0]).map { space, amount in
                .with {
                    $0.keys = [work.organizations[0].organizationID, "claude", "Team", "model", space.workspaceID]
                    $0.turns = 1
                    $0.costReportedUsd = amount
                }
            }
        }
    }
}

@MainActor @Test func a3630_onlyDistinctVerifiedReadingsAreEligibleAndStaleResultsAreDiscarded() async throws {
    let live = A3630Host()
    let host = live.host()
    let split = try #require(host.split)
    let loader = PhoneUsageLoader()
    let query = PhoneUsageLoader.Request(recordID: "mac", period: .today, connectionID: host.connectionID, identity: split.id)
    await loader.load(query, source: host)
    var report = try #require(loader.report)
    let revision = try #require(report.splitRevision(on: host, selected: "mac"))
    #expect(report.splitRevision(on: host, selected: "other") == nil)
    let limit = try #require(report.limits.first)
    let target = try #require(split.target(limit, revision: revision, now: live.now))
    #expect(target.request.toMs == 1_799_999_999_001)
    #expect(split.target(limit, revision: revision, now: live.now.addingTimeInterval(60)) == nil)
    #expect(live.requests.isEmpty)
    var history = live.history
    history.cut = true
    report.read(history, now: live.now)
    #expect(report.splitRevision(on: host, selected: "mac") == nil)
    history.cut = false
    var conflicting = history.samples[0]
    conflicting.usedPercent = 45
    history.samples.append(conflicting)
    report.read(history, now: live.now)
    #expect(report.limits.first?.point == nil)
    live.cut = true
    guard case .failure = await split.read(target) else { Issue.record("Incomplete report was accepted"); return }
    live.cut = false
    live.disconnectDuringQuery = true
    #expect(await split.read(target) == nil)
    #expect(await split.read(target) == nil)
    live.connected = true
    live.work.workspaces[0].createdMs += 1
    #expect(await split.read(target) == nil)
    #expect(live.requests == [target.request, target.request])
}

@MainActor @Test func a3630_liveSplitRequiresTheSameUsageGenerationAndIsUnavailableOnHome() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    let id = setup.record.id
    let home = try #require(PhoneUsageSource.live(recordID: id, model: model, home: true))
    #expect(home.split == nil)
    let source = try #require(PhoneUsageSource.live(recordID: id, model: model)?.split)
    #expect(source.current() != nil)
    model.modelListsConnection[id, default: 0] += 1
    #expect(source.current() == nil)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3630_onlyTappingTheDisclosureReadsCostsEvenAtTheLargestTextSize() async throws {
    let live = A3630Host()
    let mac = PhoneMachineRow(recordID: "mac", machine: .home, address: "home", link: .connected)
    let sheet = PhoneUsageSheet(machines: [mac]) { _ in live.host() }
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet.frame(width: 284), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    func press(_ id: String) throws {
        let button = try #require(node(id))
        #expect(button.press())
    }
    await phoneEventually("First disclosure") { node("usage.split") != nil }
    #expect(live.requests.isEmpty)
    try press("usage.split")
    await phoneEventually("Reported cost legend") { node("usage.split.part.0") != nil }
    let part = try #require(node("usage.split.part.0"))
    let words = part.object.accessibilityLabel?() ?? ""
    #expect(words.contains("Landing") && words.contains("$6.00") && words.contains("75%"))
    #expect(part.press())
    try press("usage.accounts.weekly_all")
    await phoneEventually("Weekly disclosure waits for a new tap") {
        node("usage.split.part.0") == nil && node("usage.split") != nil
    }
    #expect(live.requests.map(\.period) == ["5-hour window"])
    try press("usage.split")
    await phoneEventually("Weekly split") { node("usage.split.part.0") != nil }
    try press("usage.split")
    await phoneEventually("Closed report") { node("usage.split.part.0") == nil }
    #expect(live.requests.map(\.period) == ["5-hour window", "7-day window"])
}
#endif
