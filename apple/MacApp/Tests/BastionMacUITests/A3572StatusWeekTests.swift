import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@Test func a3572_onlyTheSelectedRowsPositivePriceCountsEvenBelowTheOverviewCutoff() {
    func row(_ keys: [String], _ amount: Double) -> UsageRowValue {
        var value = UsageRowValue(keys: keys)
        value.costUsd = amount
        return value
    }
    let rows = (1...9).map { row(["w\($0)"], Double($0)) }
    #expect(StatusWorkspaceWeek.price(of: "w1", rows: rows) == 1)
    #expect(StatusWorkspaceWeek.price(of: "w9", rows: rows + [row(["other"], 0)]) == 9)
    #expect(StatusWorkspaceWeek.price(of: "w1", rows: []) == nil)
    #expect(StatusWorkspaceWeek.price(of: "missing", rows: rows) == nil)
    for bad in [0, -1, Double.nan, .infinity] {
        #expect(StatusWorkspaceWeek.price(of: "new", rows: rows + [row(["new"], bad)]) == nil)
    }
    for malformed in [row([], 1), row(["w1", "another"], 1), row(["w4"], 3), row(["w1"], 1), row(["broken"], .nan)] {
        #expect(StatusWorkspaceWeek.price(of: "w1", rows: rows + [malformed]) == nil)
    }
}

@MainActor @Test func a3572_renderAndRecheckTheSelectedWorkspaceAcrossHostsWithoutAnyExtraRequests() async throws {
    let cut = Shared(false)
    try await withA35(answer: { command in
        switch command.body {
        case .limitHistory: return .limitSamples(BNLimitSamples())
        case .usageQuery(let query):
            var report = BNUsageReport()
            if query.groupBy == [.workspace] {
                report.cut = cut.value
                report.rows = [
                    .with { $0.keys = ["w1"]; $0.costReportedUsd = 4.25 },
                    .with { $0.keys = ["w2"]; $0.costReportedUsd = 0.001 },
                    .with { $0.keys = ["w3"] },
                ]
            }
            return .usageReport(report)
        default: return nil
        }
    }) { bench in
        let usage = UsageController(shell: bench.window.dock)
        let time = Date(timeIntervalSince1970: 1_794_493_380)
        usage.now = { time }
        usage.timeZone = .gmt
        usage.host = { ("home", bench.connection) }
        let suite = "a3572-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = StatusBarSettings(defaults: defaults)
        var clicks = 0
        var actions = AppStatusActions.none
        actions.openUsage = { clicks += 1 }
        var work = WorkState()
        work.workspaces = ["w1", "w2", "w3"].map { id in
            BNWorkspace.with { $0.workspaceID = id; $0.state = .ready }
        }
        let hosts = ["home", "away"].map { name in
            WorkHost(chip: HostChip(id: name, name: name, shortName: name, colorHex: "#4ade80"), work: work)
        }
        final class Selection {
            var state = AppStatusState(machines: [.init(id: "home", name: "Home"), .init(id: "away", name: "Away")],
                                       hostID: "home", workspaceID: "w1")
            var connected = true
        }
        let selection = Selection()
        let source = AppStatusSource(settings: settings, actions: actions) {
            var state = selection.state
            state.week = StatusWorkspaceWeek(selection: state, hosts: hosts, usage: usage,
                                             connection: selection.connected ? bench.connection : nil)
            return state
        }
        let bar = StatusBarView(source: source)
        @MainActor func current() -> StatusBarItemView? {
            source.refresh()
            bar.frame = CGRect(x: 0, y: 0, width: 320, height: bar.height)
            bar.layoutSubtreeIfNeeded()
            return bar.shown.first { $0.item.id == .cost }
        }
        #expect(current() == nil)
        usage.show()
        try await a35Until("the requested weekly report") { usage.summarySource != nil && usage.model?.isLoading == false }
        #expect(current() == nil)
        settings.apply(StatusBarCatalog.presets[3])
        for style in ["classic", "rings", "meters"] {
            settings.style = style
            let view = try #require(current())
            #expect(view.item.text == "$4.25")
            #expect(view.item.tooltip.contains("last 7 days") && view.item.tooltip.contains("reported costs only"))
            #expect(view.accessibilityPerformPress())
            let png = try Snapshotter.png(of: bar, size: bar.bounds.size, scale: 1)
            Attachment.record(png, named: "a3572-\(style).png")
        }
        #expect(clicks == 3)
        selection.state.workspaceID = "w2"
        #expect(current()?.item.text == "<$0.01")
        selection.state.workspaceID = "w3"
        #expect(current() == nil)
        selection.state.workspaceID = nil
        #expect(current() == nil)
        selection.state.workspaceID = "w1"
        selection.state.hostID = "away"
        #expect(current() == nil)
        selection.state.hostID = "home"
        selection.state.machines[0].state = .connecting
        #expect(current() == nil)
        selection.state.machines[0].state = .ready
        selection.connected = false
        #expect(current() == nil)
        selection.connected = true
        usage.now = { time.addingTimeInterval(-1) }
        #expect(current() == nil)
        let tomorrow = try #require(Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: time))
        usage.now = { tomorrow }
        #expect(current() == nil)
        usage.now = { time }
        #expect(current()?.item.text == "$4.25")
        let requests = await bench.commands { if case .usageQuery(let query) = $0, query.groupBy == [.workspace] { query } else { nil } }
        #expect(requests.count == 1)
        cut.value = true
        usage.show()
        try await a35Until("the cut weekly report") { usage.summarySource?.workspacesComplete == false }
        #expect(current() == nil)
    }
}
