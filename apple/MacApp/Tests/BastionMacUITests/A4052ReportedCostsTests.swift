import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private enum A4052Sample: CaseIterable, Sendable {
    case free, partPaid, mixed, legacy, mismatched

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .limitHistory: return .limitSamples(BNLimitSamples())
        case .usageQuery(let query):
            var report = BNUsageReport()
            guard query.groupBy == [.workspace] || query.groupBy == [.model] || (self == .mixed && query.groupBy == [.chat])
            else { return .usageReport(report) }
            func add(_ id: String, _ amount: Double, rows: UInt64 = 1, priced: UInt64 = 1) {
                var row = BNUsageRow()
                row.keys = [id]
                row.turns = 1
                row.inputNew.reported = 1
                row.cacheRead.reported = 1
                row.cacheWrite.reported = 1
                row.output.reported = 1
                row.reasoning.reported = 1
                row.output.value = 6
                row.costReportedUsd = amount
                report.rows.append(row)
                guard self != .legacy else { return }
                report.priceCoverage.append(.with {
                    $0.key = self == .mismatched ? "Other" : id
                    $0.rows = rows
                    $0.reported = priced
                })
            }
            switch self {
            case .free, .legacy: add("Pine", 0)
            case .mismatched: add("Pine", 2)
            case .partPaid: add("Pine", 2, rows: 2)
            case .mixed:
                add("Pine", 0)
                add("Cedar", 2)
                add("Elm", 0, priced: 0)
            }
            return .usageReport(report)
        default: return nil
        }
    }
}

private struct A4052Cards: View {
    let model: DashboardModel
    @ObservedObject var usage: DashboardUsage
    @State private var measure: WorkspaceBreakdown.Measure?

    var body: some View {
        HStack(alignment: .top) {
            VStack {
                DashboardSpend(model: model, usage: usage)
                DashboardModelSpend(usage: usage, look: model.look)
            }
            ScrollViewReader { reader in
                ScrollView {
                    DashboardWorkspaceBreakdown(usage: usage, rows: usage.allWorkspaceRows, look: model.look,
                                                measure: $measure, reader: reader)
                }
            }
        }
        .background(Color(model.look.tokens.work.color()))
    }
}

@MainActor @Test func a4052_costsStayConsistentAcrossOverviewModelsAndExpandedWorkspaceDetails() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(selector, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(selector, with: NSNumber(value: before), with: key) }

    for sample in A4052Sample.allCases {
        try await withA35(answer: sample.answer) { bench in
            let model = try #require(bench.window.dock.controller.dashboard?.model)
            let page = DashboardUsage.of(model)
            let source = UsageController(shell: bench.window.dock)
            source.host = { ("home", bench.connection) }
            source.names = { _ in ["Pine": "Studio", "Cedar": "Office", "Elm": "Lab"] }
            source.now = { Date(timeIntervalSince1970: 1_794_493_380) }
            source.timeZone = .gmt
            page.usage = { source }

            let view = NSHostingView(rootView: A4052Cards(model: model, usage: page))
            let size = NSSize(width: 830, height: 840)
            let window = host(view, size: size)
            defer { window.close() }

            @MainActor func node(_ word: String, in root: AnyObject? = nil) -> AnyObject? {
                view.layoutSubtreeIfNeeded()
                var pending: [AnyObject] = [root ?? view]
                var seen = Set<ObjectIdentifier>()
                while let item = pending.popLast() {
                    guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                    let read: (() -> Any?)? = item.accessibilityValue
                    if item.accessibilityIdentifier?() == word || item.accessibilityLabel?() == word || read?() as? String == word {
                        return item
                    }
                    pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
                }
                return nil
            }

            try await a35Until("spend button") { node("overview.spend.load") != nil }
            try #require(node("overview.spend.load")?.accessibilityPerformPress?() == true)
            try await a35Until("workspace spend for \(sample)") {
                !page.data.isLoading && page.workspaceRequest != nil && node("usage.workspace.explore") != nil
            }
            try #require(node("usage.workspace.explore")?.accessibilityPerformPress?() == true)
            try #require(node("usage.models.toggle")?.accessibilityPerformPress?() == true)
            let unknown = sample == .legacy || sample == .mismatched
            let total = unknown ? "not reported" : sample == .free ? "$0.00" : "$2.00"
            try await a35Until("model and workspace totals for \(sample)") {
                node("Reported cost · " + total) != nil && node(unknown ? "No usable prices in this report." : "usage.models.part.0") != nil
            }
            #expect(node("usage.workspace.top") == nil)
            switch sample {
            case .free:
                #expect(node("Studio · $0.00") != nil && node("Pine · $0.00") != nil)
                #expect(page.data.breakdown?.rows(by: .cost).first?.width == 0)
                #expect(!page.data.spend.partial)
            case .partPaid, .mixed:
                #expect(node("Partial report. Some costs are unavailable.") != nil)
                #expect(node("Some prices are missing. Shares use reported prices only.") != nil)
                #expect(node("Some amounts are missing. Totals and bars cover reported values only.") != nil)
                if sample == .mixed {
                    #expect(page.data.byWorkspace.map(\.reportedCost) == [0, 2, nil])
                    #expect(page.data.byChat.map(\.reportedCost) == [nil, nil, nil])
                    #expect(page.data.chats.total == 18)
                    #expect(node("Studio · $0.00") != nil && node("Office · $2.00") != nil)
                    #expect(node("usage.models.part.1") != nil && node("usage.models.part.2") == nil)
                }
            case .legacy, .mismatched:
                #expect(node("No costs reported for this period.") != nil)
                #expect(node("overview.spend.part.0") == nil)
            }
            let picker = try #require(node("Workspace measure"))
            try #require(node("Tokens", in: picker)?.accessibilityPerformPress?() == true)
            try await a35Until("token switch for \(sample)") {
                node("Tokens", in: node("Workspace measure"))?.isAccessibilitySelected?() == true
            }
            try #require(node("usage.workspace.toggle.Pine")?.accessibilityPerformPress?() == true)
            let price = unknown ? "Not available" : sample == .partPaid ? "$2.00" : "$0.00"
            try await a35Until("expanded \(sample) price") { node("Reported cost") != nil && node(price) != nil }
            if unknown { #expect(node("$2.00") == nil && node("$0.00") == nil) }
            let queries: [BNUsageQuery] = await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } }
            #expect(queries.map(\.groupBy) == [[.workspace], [.chat], [.model]])
        }
    }
}
