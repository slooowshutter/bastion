import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4301_theLiveReadUsesTodaysExactIntervalOnTheOriginalConnectionOnly() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let record = setup.record.id
    let host = try #require(PhoneUsageSource.live(recordID: record, model: setup.model))
    let source = try #require(host.models)
    let calls = try #require(source.toolCalls)
    let zone = try #require(TimeZone(identifier: "Asia/Kathmandu"))
    func visit(_ period: PhoneUsagePeriod) -> PhoneModelSpendSource.Request {
        .init(attempt: UUID(), id: source.id, period: period,
              range: PhoneUsageRange(period, now: host.now, timeZone: zone), zone: zone)
    }
    func queries() async -> [BNUsageQuery] {
        await setup.host.commands.compactMap { command in
            if case .usageQuery(let query) = command { return query }
            return nil
        }
    }
    let today = visit(.today)
    do {
        _ = try await calls(visit(.week))
        Issue.record("A weekly request reached the host")
    } catch is CancellationError {}
    #expect(await queries().isEmpty)
    do {
        _ = try await calls(today)
        Issue.record("The fixture does not implement usage reports")
    } catch {
        #expect(!(error is CancellationError))
    }
    let expected = BNUsageQuery.with {
        $0.groupBy = [.source]
        $0.fromMs = today.range.tokensFromMs
        $0.toMs = today.range.toMs
        $0.utcOffsetMinutes = Int32(today.range.offsetMinutes)
    }
    #expect(await queries() == [expected])
    setup.model.modelListsConnection[record, default: 0] += 1
    do {
        _ = try await calls(today)
        Issue.record("A retired generation reached the host")
    } catch is CancellationError {}
    #expect(await queries() == [expected])
}

#if os(macOS)
import AppKit

@MainActor @Observable private final class A4301Reports {
    var verified = true
    var workspaces: [PhoneUsageRange] = []
    var models: [PhoneUsageRange] = []
    var calls: [PhoneModelSpendSource.Request] = []
    let first = AsyncStream<Void>.makeStream()

    func workspace(_ range: PhoneUsageRange) -> BNUsageReport {
        workspaces.append(range)
        return .with {
            $0.rows = [.with {
                $0.keys = ["east"]
                $0.turns = 1
                $0.inputNew = .with { $0.value = 42; $0.reported = 1 }
            }]
        }
    }

    func model(_ range: PhoneUsageRange) -> BNUsageReport {
        models.append(range)
        return .with { $0.rows = [.with { $0.keys = ["Large"]; $0.turns = 1; $0.costReportedUsd = 3 }] }
    }

    func count(_ request: PhoneModelSpendSource.Request) async -> UInt64 {
        calls.append(request)
        if calls.count == 1 {
            for await _ in first.stream { break }
        }
        return 7
    }
}

@MainActor @Test func a4301_onlyTheExpandedAllModelsReportCanCountCallsAndRefreshRetiresTheRead() async throws {
    let reports = A4301Reports()
    defer { reports.first.continuation.finish() }
    let mac = PhoneMachineRow(recordID: "mac", machine: .home, address: "home", link: .connected)
    let machine = PhoneToolActivity.Identity(recordID: mac.id, hostID: "paired", connection: ObjectIdentifier(reports), generation: 1)
    let owner = PhoneModelSpendSource.ID(machine: machine, epoch: 1)
    let sheet = PhoneUsageSheet(machines: [mac]) { _ in
        PhoneUsageSource(
            connectionID: machine.connection, now: Date(timeIntervalSince1970: 1_794_493_380),
            limits: { _ in .init() }, tokens: { await reports.workspace($0) },
            models: .init(id: owner, current: { reports.verified }, query: { await reports.model($0) },
                          toolCalls: { await reports.count($0) }))
    }
    let view = sheet.environment(\.scenePhase, .active).environment(\.timeZone, .gmt).frame(width: 284, height: 1700)
    let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.close() }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "usage." + id }
    }
    func press(_ id: String) throws { try #require(node(id)?.press() == true) }
    let check = "models.calls.check"
    let count = "models.calls.count"
    await phoneEventually("workspace totals") { node("models") != nil }
    #expect(node(check) == nil && reports.models.isEmpty)
    try press("models")
    await phoneEventually("all models") { node(check) != nil && node("models.tokens") != nil }
    #expect(reports.models.count == 1 && reports.workspaces.count == 1 && reports.calls.isEmpty)
    try press("models.row.0")
    await phoneEventually("model selection hides the totals") { node("models.tokens") == nil && node(check) == nil }
    try press("models.row.0")
    await phoneEventually("return to all models") { node(check) != nil }
    try press(check)
    await phoneEventually("first count started") { reports.calls.count == 1 }
    let first = try #require(reports.calls.first)
    let range = try #require(reports.workspaces.first)
    #expect(first.id == owner && first.period == .today)
    #expect(first.range.tokensFromMs == range.tokensFromMs && first.range.toMs == range.toMs)
    #expect(first.range.offsetMinutes == range.offsetMinutes && reports.models.count == 1)
    try press("refresh")
    await phoneEventually("a new report requires another tap") { reports.models.count == 2 && node(check) != nil }
    reports.first.continuation.finish()
    #expect(reports.calls.count == 1 && node(count) == nil)
    try press(check)
    await phoneEventually("confirmed count") { node(count) != nil }
    #expect(reports.calls.count == 2 && reports.calls.last?.attempt != first.attempt)
    try press("week")
    await phoneEventually("weekly report") { reports.models.count == 3 && node("models.report") != nil }
    #expect(node(count) == nil && node(check) == nil && node("models.tokens") == nil)
    try press("today")
    await phoneEventually("today again") { node(check) != nil }
    reports.verified = false
    await phoneEventually("retired report") { node("models.tokens") == nil && node(check) == nil }
    #expect(reports.calls.count == 2 && reports.models.count == 4 && !window.isVisible)
}
#endif
