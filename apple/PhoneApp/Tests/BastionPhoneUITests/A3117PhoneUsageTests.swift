import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private let a3117Now = Date(timeIntervalSince1970: 1_795_000_000)

private func a3117History() -> BNLimitSamples {
    let session = BNLimitSample.with {
        $0.agent = "codex"
        $0.account = "work"
        $0.window = "codex:primary:300"
        $0.standardWindow = "session"
        $0.tsMs = 1_794_999_000_000
        $0.resetsAtMs = 1_795_000_100_000
        $0.usedPercent = 45
    }
    var week = session
    week.window = "codex:secondary:10080"
    week.standardWindow = "weekly_all"
    week.usedPercent = 7
    week.resetsAtMs = 1_795_201_000_000
    return .with { $0.samples = [week, session] }
}

private func a3117Tokens(_ workspace: String = "charts") -> BNUsageReport {
    let row = BNUsageRow.with {
        $0.keys = [workspace]
        $0.inputNew = .with { $0.reported = 1; $0.value = 12_345 }
        $0.output = .with { $0.reported = 1; $0.value = 555 }
        $0.cacheRead = .with { $0.reported = 1; $0.value = 100 }
        $0.reasoning.value = 99
    }
    return .with { $0.rows = [row] }
}

@Test func a3117_dayAndMondayFollowPhoneTimeAcrossDaylightSaving() throws {
    let zone = try #require(TimeZone(identifier: "Europe/Paris"))
    let formatter = ISO8601DateFormatter()
    func ms(_ stamp: String) throws -> UInt64 {
        UInt64(try #require(formatter.date(from: stamp)).timeIntervalSince1970 * 1000)
    }
    let now = try #require(formatter.date(from: "2026-03-29T11:00:00Z"))
    let day = PhoneUsageRange(.today, now: now, timeZone: zone)
    let week = PhoneUsageRange(.week, now: now, timeZone: zone)
    #expect(day.tokensFromMs == (try ms("2026-03-28T23:00:00Z")))
    #expect(week.tokensFromMs == (try ms("2026-03-22T23:00:00Z")))
    #expect(day.limitsFromMs == (try ms("2026-03-22T12:00:00Z")))
    #expect(day.limitsFromMs == week.limitsFromMs && day.toMs == week.toMs)
    #expect(day.offsetMinutes == 120)
}

@Test func a3117_latestEachKindAccountAndWindowPreservesMissingAndReset() throws {
    var history = a3117History()
    var older = try #require(history.samples.last)
    older.usedPercent = 2
    older.tsMs -= 1
    var claude = older
    claude.agent = "claude"
    claude.window = "five_hour"
    claude.resetsAtMs = 1_795_000_000_000
    var other = older
    other.account = "home"
    other.clearUsedPercent()
    other.resetsAtMs = 0
    history.samples += [older, claude, other]
    history.cut = true
    var report = PhoneUsageReport()
    report.read(history, now: a3117Now)
    #expect(report.limitsCut && report.limits.count == 4)
    let limits = report.limits
    #expect(limits[0].id.kind == "claude" && limits[0].expired && limits[0].percent == nil)
    #expect(limits[1].id.account == "home" && limits[1].reset == nil && limits[1].percent == nil)
    #expect(limits[2].id.name == "session" && limits[2].percent == 45)
    #expect(limits[3].id.name == "weekly_all" && limits[3].percent == 7)
}

@Test func a3117_reportsOnlyKnownBucketsAndDistinguishesZeroFromAbsent() {
    var raw = a3117Tokens()
    raw.rows.append(.with { $0.keys = ["unknown"] })
    raw.rows.append(.with { $0.keys = ["zero"]; $0.output.reported = 1 })
    raw.cut = true
    var report = PhoneUsageReport()
    report.read(raw, workspaces: [.with { $0.workspaceID = "charts"; $0.name = "Admin" }])
    #expect(report.tokensCut && report.workspaces.count == 3)
    #expect(report.workspaces.first == .init(name: "Admin", tokens: 13_000))
    #expect(report.workspaces.contains(.init(name: "unknown", tokens: nil)))
    #expect(report.workspaces.contains(.init(name: "zero", tokens: 0)))

    raw.rows[0].inputNew.value = .max
    report.read(raw, workspaces: [])
    #expect(report.tokensError != nil)
    #expect(report.workspaces.contains(.init(name: "charts", tokens: nil)))
}

@MainActor
@Test func a3117_lateAnswerCannotReplaceANewMacOrRestoreOfflineData() async {
    let started = AsyncStream<Void>.makeStream()
    let resume = AsyncStream<Void>.makeStream()
    let loader = PhoneUsageLoader()
    let slow = PhoneUsageSource(now: a3117Now, limits: { _ in a3117History() }, tokens: { _ in
        started.continuation.finish()
        for await _ in resume.stream {}
        return a3117Tokens("first")
    })
    let old = Task {
        await loader.load(.init(recordID: "one", period: .today), source: slow)
    }
    for await _ in started.stream {}
    #expect(loader.report == nil)
    let other = PhoneUsageSource(now: a3117Now, limits: { _ in BNLimitSamples() }, tokens: { _ in a3117Tokens("second") })
    await loader.load(.init(recordID: "two", period: .week), source: other)
    resume.continuation.finish()
    await old.value
    #expect(loader.report?.workspaces.first?.name == "second" && loader.report?.limits.isEmpty == true)
    await loader.load(nil, source: nil)
    #expect(loader.report == nil && loader.request == nil)
}

@MainActor
@Test func a3117_oneUnavailableReportKeepsTheOtherAndRefreshReplacesIt() async {
    let loader = PhoneUsageLoader()
    let failed = PhoneUsageSource(
        now: a3117Now, limits: { _ in throw CommandError(code: .invalidArgument, message: "No limits") }, tokens: { _ in a3117Tokens() })
    await loader.load(.init(recordID: "one", period: .today), source: failed)
    #expect(loader.report?.limitsError == "No limits")
    #expect(loader.report?.workspaces.first?.tokens == 13_000)
    let empty = PhoneUsageSource(now: a3117Now, limits: { _ in BNLimitSamples() }, tokens: { _ in BNUsageReport() })
    await loader.load(.init(recordID: "one", period: .today, refresh: UUID()), source: empty)
    #expect(loader.report?.limitsError == nil && loader.report?.workspaces.isEmpty == true)
}

#if os(macOS)
import AppKit

@MainActor
private func a3117Screen(_ sheet: PhoneUsageSheet, size: DynamicTypeSize) async throws -> Data {
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: size)
    defer { withExtendedLifetime(window) {} }
    // Let SwiftUI run the sheet's asynchronous report request before taking the picture.
    for _ in 0..<100 {
        await Task.yield()
        view.layoutSubtreeIfNeeded()
        if a3012Nodes(view).contains(where: { $0.id == "usage.period" }) { break }
    }
    try #require(a3012Nodes(view).contains { $0.id == "usage.period" })
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    return try #require(bitmap.representation(using: .png, properties: [:]))
}

@MainActor
@Test func a3117_usageSheetDrawsReportsAndDoesNotQueryAnAwayMac() async throws {
    let home = PhoneMachineRow(recordID: "one", machine: .home, address: "home", link: .connected)
    let away = PhoneMachineRow(recordID: "two", machine: .work, address: "work", link: .connecting)
    let sheet = PhoneUsageSheet(machines: [home, away]) { recordID in
        #expect(recordID == home.id)
        return PhoneUsageSource(
            now: a3117Now, workspaces: [.with { $0.workspaceID = "charts"; $0.name = "Admin charts" }],
            limits: { _ in a3117History() }, tokens: { _ in a3117Tokens() })
    }
    let regular = try await a3117Screen(sheet, size: .large)
    let large = try await a3117Screen(sheet, size: PhoneTheme.largestTextSize)
    #expect(!regular.isEmpty && !large.isEmpty && regular != large)
    let offline = PhoneUsageSheet(machines: [away]) { _ in
        Issue.record("Asked an offline machine for usage")
        return nil
    }
    #expect(try PhoneSnapshot.png(drawing: offline) != regular)
    if let folder = ProcessInfo.processInfo.environment["A3117_SHOTS"], !folder.isEmpty {
        let path = URL(fileURLWithPath: folder, isDirectory: true)
        try regular.write(to: path.appendingPathComponent("usage.png"))
        try large.write(to: path.appendingPathComponent("usage-large.png"))
    }
}
#endif
