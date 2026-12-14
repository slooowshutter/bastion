import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private func answer75(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    switch command.body {
    case .limitHistory: return .limitSamples(BNLimitSamples())
    case .usageQuery(let query):
        func row(_ key: String, _ amount: Double) -> BNUsageRow {
            var value = BNUsageRow()
            value.keys = [key]
            value.costReportedUsd = amount
            return value
        }
        var report = BNUsageReport()
        if query.groupBy == [.model] {
            report.rows = [row("Pine", 1), row("Cedar", 3), row("Spruce", 0)]
        } else {
            report.rows = [row(query.groupBy == [.chat] ? "chat" : "studio", 4)]
        }
        return .usageReport(report)
    default: return nil
    }
}

@MainActor private func page75(_ bench: A35Bench) throws -> (DashboardModel, DashboardUsage, UsageController) {
    let model = try #require(bench.window.dock.controller.dashboard?.model)
    let page = DashboardUsage.of(model)
    let usage = UsageController(shell: bench.window.dock)
    usage.host = { ("home", bench.connection) }
    usage.now = { Date(timeIntervalSince1970: 1_794_493_380) }
    usage.timeZone = try #require(TimeZone(identifier: "Asia/Kathmandu"))
    page.usage = { usage }
    page.show()
    return (model, page, usage)
}

@MainActor private func requests75(_ bench: A35Bench) async -> [BNUsageQuery] {
    await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } }
}

@MainActor @Test func a3575_expandingTheCardSharesTheWorkspacePeriodAndExcludesUnknownPrices() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    try await withA35(answer: answer75) { bench in
        let (model, page, _) = try page75(bench)
        let size = NSSize(width: 314, height: 236)
        let view = NSHostingView(rootView: DashboardModelSpend(usage: page, look: model.look)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Color(model.look.tokens.work.color())))
        let window = host(view, size: size)
        defer { window.close() }

        @MainActor func node(_ word: String, button: Bool = false) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [view]
            while let next = pending.popLast() {
                let read: (() -> Any?)? = next.accessibilityValue
                if let title = next.accessibilityLabel?(), title.contains(word) { return next }
                if !button, let value = read?() as? String, value.contains(word) { return next }
                pending += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a35Until("cached price") { node("reported across workspaces") != nil }
        #expect(await requests75(bench).map(\.groupBy) == [[.workspace], [.chat]])
        try #require(node("Show by model")?.accessibilityPerformPress?() == true)
        try await a35Until("model results") { node("75%") != nil && node("Some prices are missing") != nil }
        #expect(node("Spruce") == nil)
        let day = await requests75(bench)
        try #require(day.map(\.groupBy) == [[.workspace], [.chat], [.model]])
        #expect(day[2].fromMs == day[0].fromMs)
        #expect(day[2].toMs == day[0].toMs)
        #expect(day[2].utcOffsetMinutes == 345)
        #expect(day[2].utcOffsetMinutes == day[0].utcOffsetMinutes)
        try #require(node("Cedar", button: true)?.accessibilityPerformPress?() == true)
        try await a35Until("selected price") { node("Cedar ·") != nil && node("4.00 reported") == nil }
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3575-selected.png")
        page.selectPeriod(.week)
        try await a35Until("weekly model results") { await requests75(bench).count == 6 && node("Last 7 days") != nil && node("25%") != nil }
        let week = await requests75(bench)
        #expect(week[5].groupBy == [.model])
        #expect(week[5].fromMs == week[3].fromMs)
        #expect(week[5].toMs == week[3].toMs)
        #expect(week[5].toMs - week[5].fromMs == UsageRange.week.milliseconds)
        try #require(node("Hide models")?.accessibilityPerformPress?() == true)
        try await a35Until("collapsed") { node("Cedar") == nil }
        page.selectPeriod(.today)
        try await a35Until("workspace and chat only") { !page.data.isLoading }
        #expect(await requests75(bench).count == 8)
    }
}

@MainActor @Test func a3575_movedHostIgnoresTheOldAnswerAndCannotReadItsReportAgain() async throws {
    try await withA35(answer: answer75) { bench in
        let (_, page, usage) = try page75(bench)
        try await a35Until("today") { !page.data.isLoading }
        let first = try #require(page.spendRequest)
        await bench.host.hold { command in
            if case .usageQuery(let query) = command.body { return query.groupBy == [.model] }
            return false
        }
        let reading = Task { await page.modelSpend(first) }
        try await a35Until("reading original Mac") { await requests75(bench).count == 3 }
        usage.host = { ("another", bench.connection) }
        #expect(page.spendRequest == nil)
        await bench.host.release()
        #expect(await reading.value == nil)
        #expect(await page.modelSpend(first) == nil)
        #expect(await requests75(bench).count == 3)
    }
}
