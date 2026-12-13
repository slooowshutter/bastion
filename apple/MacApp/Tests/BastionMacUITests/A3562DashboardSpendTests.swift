import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private let day62: UInt64 = 1_794_441_600_000

private func answer62(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    switch command.body {
    case .limitHistory: return .limitSamples(BNLimitSamples())
    case .usageQuery(let query):
        var report = BNUsageReport()
        var row = BNUsageRow()
        row.keys = query.groupBy == [.workspace] ? ["studio"] : ["chat"]
        row.costReportedUsd = query.fromMs < day62 ? 4 : 5
        report.rows = [row]
        return .usageReport(report)
    default: return nil
    }
}

@MainActor private func page62(_ bench: A35Bench) throws -> (DashboardModel, DashboardUsage, UsageController) {
    let model = try #require(bench.window.dock.controller.dashboard?.model)
    let page = DashboardUsage.of(model)
    let usage = UsageController(shell: bench.window.dock)
    usage.host = { ("home", bench.connection) }
    usage.names = { _ in ["studio": "Studio"] }
    usage.now = { Date(timeIntervalSince1970: 1_794_493_380) }
    usage.timeZone = .gmt
    page.usage = { usage }
    return (model, page, usage)
}

@MainActor private func queries62(_ bench: A35Bench) async -> [BNUsageQuery] {
    await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } }
}

@MainActor @Test func a3562_classicWaitsForIntentThenComparesMatchingPeriods() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    try await withA35(answer: answer62) { bench in
        let (model, page, _) = try page62(bench)
        let size = NSSize(width: DashboardMetrics.spendWidth, height: 380)
        let view = NSHostingView(rootView: DashboardSpend(model: model, usage: page)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Color(model.look.tokens.work.color())))
        let window = host(view, size: size)
        defer { window.close() }
        @MainActor func node(_ word: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [view]
            while let next = pending.popLast() {
                let read: (() -> Any?)? = next.accessibilityValue
                if let title = next.accessibilityLabel?(), title.contains(word) { return next }
                if let value = read?() as? String, value.contains(word) { return next }
                pending += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a35Until("show spend") { node("Show spend") != nil }
        #expect(await queries62(bench).isEmpty)
        try #require(node("Show spend")?.accessibilityPerformPress?() == true)
        try await a35Until("compared today to the same time yesterday") { await queries62(bench).count == 3 && !page.data.isLoading }
        let queries = await queries62(bench)
        #expect(queries.map(\.groupBy) == [[.workspace], [.chat], [.workspace]])
        #expect(queries[2].fromMs == day62 - 86_400_000)
        #expect(queries[2].toMs == queries[0].toMs - 86_400_000)
        #expect(page.data.spend.total == 5)
        try await a35Until("workspace and comparison on the card") { node("Studio") != nil && node("yesterday") != nil }
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3562-today.png")
        try #require(node("Last 7 days")?.accessibilityPerformPress?() == true)
        try await a35Until("prior rolling week") { await queries62(bench).count == 6 && !page.data.isLoading }
        let week = await queries62(bench)
        #expect(week[5].toMs == week[3].fromMs)
        #expect(week[5].toMs - week[5].fromMs == UsageRange.week.milliseconds)
        #expect(page.data.spend.total == 4)
    }
}

@MainActor @Test func a3562_aLateComparisonCannotFollowASwitchedMac() async throws {
    try await withA35(answer: answer62) { bench in
        let (_, page, usage) = try page62(bench)
        page.show()
        try await a35Until("today") { !page.data.isLoading }
        let first = try #require(page.spendRequest)
        await bench.host.hold { command in
            if case .usageQuery(let query) = command.body { return query.fromMs < day62 }
            return false
        }
        let comparison = Task { await page.compare(first) }
        try await a35Until("comparison on the original Mac") { await queries62(bench).count == 3 }
        usage.host = { ("other", bench.connection) }
        #expect(page.spendRequest == nil)
        await bench.host.release()
        #expect(await comparison.value == nil)
        #expect(await page.compare(first) == nil)
        #expect(await queries62(bench).count == 3)
    }
}
