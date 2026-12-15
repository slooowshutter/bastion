import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private let a3629Now = Date(timeIntervalSince1970: 1_800_000_000)

private struct A3629Source: Sendable {
    let snapshot: BNHostSnapshot
    let history: BNLimitSamples
    let queries = Shared<[BNUsageQuery]>([])
    let response: Shared<BNCommandResult.OneOf_Result>

    init() {
        let owner = BNOrganization.with {
            $0.organizationID = BastionID.make()
            $0.name = "Studio"
            $0.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Work" }]
        }
        let project = BNProject.with { $0.projectID = BastionID.make(); $0.organizationID = owner.organizationID }
        let spaces: [BNWorkspace] = ["Dashboard", "App review"].map { name in
            .with { $0.workspaceID = BastionID.make(); $0.projectID = project.projectID; $0.name = name; $0.state = .ready }
        }
        snapshot = .with {
            $0.organizations = [owner]
            $0.projects = [project]
            $0.workspaces = spaces
            $0.agents = [.with { $0.agentID = "claude"; $0.kind = .claude; $0.name = "Claude Code" }]
        }
        history = .with {
            $0.samples = ["session", "weekly_all", "weekly_fable"].map { window in
                .with {
                    $0.account = "Work"
                    $0.agent = "claude"
                    $0.standardWindow = window
                    $0.usedPercent = 80
                    $0.tsMs = 1_799_999_900_000
                    $0.resetsAtMs = 1_800_000_600_000
                }
            }
        }
        let report = BNUsageReport.with {
            $0.rows = spaces.enumerated().map { index, space in
                .with {
                    $0.keys = [owner.organizationID, "claude", "Work", "model", space.workspaceID]
                    $0.turns = 2
                    $0.costReportedUsd = index == 0 ? 3 : 1
                }
            }
        }
        response = Shared(.usageReport(report))
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .limitHistory: return .limitSamples(history)
        case .usageQuery(let query):
            guard query.groupBy.contains(.account) else { return .usageReport(BNUsageReport()) }
            queries.change { $0.append(query) }
            return response.value
        default: return nil
        }
    }
}

@MainActor private func a3629Usage(_ source: A3629Source, run: @MainActor (AppModel, DashboardModel, DashboardUsage) async throws -> Void) async throws {
    try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, dock in
        try await a35Until("the live workspace names") { app.work.hosts().first?.work.workspaces.count == 2 }
        app.usage.now = { a3629Now }
        app.usage.timeZone = .gmt
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .usage)
        let usage = DashboardUsage.of(model)
        usage.show()
        try await a35Until("the verified session") { !usage.data.isLoading && usage.splitRequest(for: "Work") != nil }
        try await run(app, model, usage)
    }
}

@MainActor @Test(arguments: [336, 890])
func a3629_theAccountDisclosureReadsOneBoundedReportAndSpeaksWorkspaceCosts(_ width: Int) async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let kit: NSObject = NSApplication.shared
    let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = kit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: previous), with: key) }
    let source = A3629Source()
    try await a3629Usage(source) { _, model, usage in
        let view = NSHostingView(rootView: DashboardUsagePage(model: model).background(Color(model.look.tokens.work.color())))
        let size = NSSize(width: CGFloat(width), height: 940)
        let window = host(view, size: size)
        defer { window.close() }

        @MainActor func node(_ phrase: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [view]
            var visited = Set<ObjectIdentifier>()
            while let element = pending.popLast() {
                guard visited.insert(ObjectIdentifier(element)).inserted else { continue }
                let read: (() -> Any?)? = element.accessibilityValue
                if element.accessibilityIdentifier?() == phrase || (element.accessibilityLabel?() ?? "").contains(phrase)
                    || ((read?() as? String) ?? "").contains(phrase) { return element }
                pending += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        let toggle = "usage.split.toggle.Work"
        try await a35Until("the account disclosure") { node(toggle) != nil && !usage.data.isLoading }
        #expect(source.queries.value.isEmpty && node("usage.split.readout") == nil)
        let request = try #require(usage.splitRequest(for: "Work"))
        try #require(node(toggle)?.accessibilityPerformPress?() == true)
        try await a35Until("separate, dated workspace costs") {
            node("usage.split.readout") != nil && node("subscription limits") != nil && node("usage.split.reading") != nil
        }
        guard case .costs(let costs) = usage.split?.result else {
            Issue.record("No cost split was drawn")
            return
        }
        #expect(costs.total == 4 && costs.parts.map(\.width) == [0.75, 0.25])
        #expect(usage.warnings?.readings["Work"]?["5-hour window"]?.percent == 80)
        let queries = source.queries.value
        try #require(queries.count == 1)
        #expect(queries[0].groupBy == [.organization, .agent, .account, .model, .workspace])
        #expect(queries[0].fromMs == 1_799_982_600_000 && queries[0].toMs == 1_799_999_900_001)
        let stamp = request.reading.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: request.zone))
        #expect(node("Through " + stamp) != nil)
        let chart = DashboardUsageSplitChart(costs: costs, look: model.look)
        let first = costs.parts[0], second = costs.parts[1]
        #expect(chart.neighbor(of: first.id, key: .rightArrow, modifiers: []) == second.id)
        #expect(chart.neighbor(of: second.id, key: .upArrow, modifiers: []) == first.id)
        #expect(chart.neighbor(of: first.id, key: .leftArrow, modifiers: []) == nil)
        #expect(chart.neighbor(of: first.id, key: .downArrow, modifiers: .command) == nil)
        try #require(node("usage.split.part." + second.id)?.accessibilityPerformPress?() == true)
        try await a35Until("the focused readout speaks the chosen workspace") {
            guard let element = node("usage.split.readout") else { return false }
            let read: (() -> Any?)? = element.accessibilityValue
            return read?() as? String == second.readout
        }
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3629-costs-\(width).png")
        try #require(node("usage-account-Work.window.week")?.accessibilityPerformPress?() == true)
        try await a35Until("changing the window closes the disclosure") {
            usage.window == .week && usage.split == nil && node("usage.split.readout") == nil
        }
        usage.openSplit(request)
        #expect(usage.split == nil && source.queries.value.count == 1)
        try #require(node(toggle)?.accessibilityPerformPress?() == true)
        try await a35Until("the week’s own report") { node("7-day window · $4.00") != nil }
        #expect(source.queries.value.last?.fromMs == 1_799_395_800_000)
        try #require(node(toggle)?.accessibilityPerformPress?() == true)
        try await a35Until("the disclosure closes without another read") { usage.split == nil && node("usage.split.reading") == nil }
        #expect(source.queries.value.count == 2)
    }
}

@MainActor @Test func a3629_aChangedMacOrExpiredSampleCannotPublishThePreviousCosts() async throws {
    let source = A3629Source()
    try await a3629Usage(source) { app, model, usage in
        let request = try #require(usage.splitRequest(for: "Work"))
        let host = try #require(app.usage.host())
        let original = app.usage.host
        app.usage.host = { source.queries.value.isEmpty ? host : ("other", host.connection) }
        usage.openSplit(request)
        usage.openSplit(request)
        try await a35Until("the previous Mac’s reply was discarded") { source.queries.value.count == 1 && usage.split == nil }
        app.usage.host = original
        usage.show()
        try await a35Until("a fresh reading") { !usage.data.isLoading && usage.splitRequest(for: "Work") != nil }
        usage.openSplit(request)
        #expect(usage.split == nil)
        let fresh = try #require(usage.splitRequest(for: "Work"))
        usage.openSplit(fresh)
        try await a35Until("the current reply") { usage.split?.result != nil }
        model.noteNeedsYouWindow(visible: false)
        usage.refreshSwitching()
        #expect(usage.split == nil && usage.splitRequest(for: "Work") == nil)
        model.noteNeedsYouWindow(visible: true)
        app.usage.now = { a3629Now.addingTimeInterval(600) }
        usage.refreshSwitching()
        #expect(usage.splitRequest(for: "Work") == nil)
        usage.openSplit(fresh)
        #expect(usage.split == nil && source.queries.value.count == 2)
    }
}

@MainActor @Test func a3629_aFailedPartialOrEmptyReportNeverGivesSharesAndDisconnectHidesEverything() async throws {
    let source = A3629Source()
    try await a3629Usage(source) { app, _, usage in
        let request = try #require(usage.splitRequest(for: "Work"))
        let cases: [(BNCommandResult.OneOf_Result, String)] = [
            (.usageReport(.with { $0.cut = true }), "cut short"),
            (.usageReport(BNUsageReport()), "No reported costs"),
            (a35Error(.failedPrecondition, "Internal detail"), "Couldn’t read")
        ]
        for (reply, reason) in cases {
            source.response.value = reply
            usage.openSplit(request)
            try await a35Until("an honest lack of results") { usage.split?.result != nil }
            guard case .unavailable(let text) = usage.split?.result else {
                Issue.record("Workspace costs were not known")
                return
            }
            #expect(text.contains(reason) && !text.contains("Internal detail"))
            usage.closeSplit()
        }
        usage.openSplit(request)
        app.work.isConnected = { _ in false }
        app.render()
        #expect(usage.split == nil && usage.splitRequest(for: "Work") == nil)
        #expect(source.queries.value.count == cases.count)
    }
}
