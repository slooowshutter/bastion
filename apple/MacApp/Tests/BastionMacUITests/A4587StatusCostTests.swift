import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4587_theSentenceUsesOnlyThePeriodTheItemProvides() {
    var item = StatusBarItem(.cost, text: "$263", tooltip: "Workspace cost")
    for detail: String? in [nil, "", "  "] {
        item.detail = detail
        #expect(SentenceBar.phrase(item) == ("", "$263", ""))
    }
    for detail in ["this week", "today"] {
        item.detail = detail
        #expect(SentenceBar.phrase(item) == ("", "$263", " " + detail))
    }

    let entry = StatusBarCatalog.entry(.cost)
    #expect(entry.short == "Cost" && entry.name.contains("last 7 days"))
    #expect(entry.description.contains("reported costs") && entry.description.contains("this workspace"))
}

@MainActor @Test func a4587_verifiedZeroKeepsItsPeriodAndUsageActionWhileUnknownStaysHidden() async throws {
    try await withA35(answer: { command in
        switch command.body {
        case .limitHistory: return .limitSamples(BNLimitSamples())
        case .usageQuery(let query):
            var report = BNUsageReport()
            if query.groupBy == [.workspace] {
                for id in ["free", "unknownPrice"] {
                    report.rows.append(.with { $0.keys = [id]; $0.turns = 1 })
                    report.priceCoverage.append(.with {
                        $0.key = id
                        $0.rows = 1
                        $0.reported = id == "free" ? 1 : 0
                    })
                }
            }
            return .usageReport(report)
        default: return nil
        }
    }) { bench in
        let usage = UsageController(shell: bench.window.dock)
        usage.now = { Date(timeIntervalSince1970: 1_794_493_380) }
        usage.timeZone = .gmt
        usage.host = { ("box", bench.connection) }
        usage.show()
        try await a35Until("workspace cost coverage") { usage.summarySource != nil && usage.model?.isLoading == false }

        var work = WorkState()
        work.workspaces = ["free", "unknownPrice"].map { id in
            BNWorkspace.with { $0.workspaceID = id; $0.state = .ready }
        }
        let host = WorkHost(chip: HostChip(id: "box", name: "Box", shortName: "box", colorHex: ""), work: work)
        var actions = AppStatusActions.none
        var clicks = 0
        actions.openUsage = { clicks += 1 }
        @MainActor func cost(_ id: String) -> StatusBarItem? {
            var state = AppStatusState(machines: [.init(id: "box", name: "Box")], hostID: "box", workspaceID: id)
            state.week = StatusWorkspaceWeek(selection: state, hosts: [host], usage: usage, connection: bench.connection)
            return AppStatusWords.cost(state, actions)
        }

        let item = try #require(cost("free"))
        #expect(SentenceBar.phrase(item) == ("", "$0.00", " reported · 7 days"))
        let view = StatusBarItemView(item: item, look: SentenceBar())
        #expect(view.accessibilityLabel() == item.tooltip)
        #expect(item.tooltip.contains("last 7 days") && item.tooltip.contains("reported costs only"))
        #expect(view.accessibilityPerformPress() && clicks == 1)
        #expect(cost("unknownPrice") == nil)
        usage.invalidateSummarySource()
        #expect(cost("free") == nil)
    }
}
