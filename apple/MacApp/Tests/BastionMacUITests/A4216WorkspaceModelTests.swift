import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private struct A4216Source: Sendable {
    let end: UInt64 = 1_800_000_000_000
    let studio = BastionID.make()
    let chief = BastionID.make()
    let removed = BastionID.make()
    let queries = Shared<[BNUsageQuery]>([])
    let report = Shared(BNUsageReport())

    var snapshot: BNHostSnapshot {
        let org = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = org; $0.name = "Company" }]
            for id in [studio, chief] {
                let project = BastionID.make()
                let name = id == chief ? "Chief" : "Studio"
                state.projects.append(.with {
                    $0.projectID = project; $0.organizationID = org; $0.name = name
                    $0.chief = id == chief; $0.kind = id == chief ? .folder : .git
                    $0.createdMs = end - 120_000_000
                })
                state.workspaces.append(.with {
                    $0.workspaceID = id; $0.projectID = project; $0.name = name
                    $0.state = .ready; $0.createdMs = end - 110_000_000
                })
                if id == chief {
                    state.chief.projectID = project
                    state.chief.workspaceID = id
                    state.chats = [.with {
                        $0.chatID = BastionID.make(); $0.workspaceID = id; $0.agent = "claude"
                        $0.state = .idle; $0.createdMs = end - 100_000_000
                    }]
                }
            }
        }
    }

    var recorded: BNUsageReport {
        var result = BNUsageReport()
        for id in [studio, chief, removed].sorted() {
            result.rows.append(.with {
                $0.keys = [id]; $0.turns = 3; $0.durationMs = 57_000
                $0.costReportedUsd = id == studio ? 7 : 2
                $0.inputNew.reported = 3; $0.inputNew.value = id == chief ? 90 : 15
            })
            result.priceCoverage.append(.with { $0.key = id; $0.rows = 3; $0.reported = 3 })
            result.workspaceModels.append(.with {
                $0.workspaceID = id; $0.turns = 3
                $0.model = id == studio ? "model-pine" : (id == chief ? "model-oak" : "model-elm")
            })
        }
        return result
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .limitHistory: return .limitSamples(.init())
        case .usageQuery(let query):
            queries.change { $0.append(query) }
            return .usageReport(query.groupBy == [.workspace] ? report.value : .init())
        default: return nil
        }
    }
}

@MainActor @Test func a4216_onlyRecordedModelsOnTheirVerifiedCollapsedSteps() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }

    let source = A4216Source()
    source.report.value = source.recorded
    try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, dock in
        try await a35Until("the live workspaces") { app.work.hosts().first?.work.chief.home?.workspaceID == source.chief }
        app.usage.now = { Date(timeIntervalSince1970: Double(source.end) / 1000) }
        app.usage.timeZone = .gmt
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .usage)
        let usage = DashboardUsage.of(model)
        usage.show()
        try await a35Until("the verified period") { !usage.data.isLoading && usage.workspaceRequest != nil }
        let period = try #require(usage.workspaceRequest)
        let chief = try #require(usage.allWorkspaceRows.first { $0.id == source.chief })
        #expect(usage.workspaceTurns(chief, period: period, checkCover: false) == nil)

        @MainActor func check(_ measure: WorkspaceBreakdown.Measure, models: Bool) async throws {
            let before = source.queries.value
            let root = NSHostingView(rootView: ScrollViewReader { reader in
                ScrollView {
                    DashboardWorkspaceBreakdown(usage: usage, rows: usage.allWorkspaceRows, look: model.look,
                                                measure: .constant(measure), reader: reader)
                }
            })
            let window = host(root, size: NSSize(width: 350, height: 900))
            defer { window.close() }
            @MainActor func label(_ id: String) -> String? {
                root.layoutSubtreeIfNeeded()
                var stack: [AnyObject] = [root]
                var seen = Set<ObjectIdentifier>()
                while let item = stack.popLast() {
                    guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                    if item.accessibilityIdentifier?() == "usage.workspace.toggle." + id { return item.accessibilityLabel?() }
                    stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
                }
                return nil
            }
            try await a35Until("all collapsed steps") {
                label(source.removed) != nil && label(source.chief) != nil && label(source.studio) != nil
            }
            let chief = try #require(label(source.chief))
            let studio = try #require(label(source.studio))
            let removed = try #require(label(source.removed))
            #expect(chief.contains("Chief") && studio.contains("Studio") && removed.contains("Deleted workspace"))
            #expect(!removed.contains("model-") && !chief.contains("model-pine") && !studio.contains("model-oak"))
            #expect(chief.contains("model-oak") == models && studio.contains("model-pine") == models)
            #expect(chief.contains("57s") && studio.contains("57s"))
            if models { #expect(chief.contains("3") && studio.contains("3")) }
            #expect(source.queries.value == before)
            #expect(!window.isVisible)
        }

        try await check(.cost, models: true)
        try await check(.tokens, models: true)
        let original = try #require(app.hosts[period.host])
        var replaced = original
        replaced.work.workspaces[0].createdMs += 1
        app.hosts[period.host] = replaced
        #expect(usage.workspaceModelTitles(in: period)[replaced.work.workspaces[0].workspaceID] == nil)
        replaced = original
        replaced.welcomeHostID = "another-host"
        app.hosts[period.host] = replaced
        #expect(usage.workspaceModelTitles(in: period).isEmpty)
        app.hosts[period.host] = original

        source.report.change { $0.workspaceModels.removeAll() }
        usage.selectPeriod(.week)
        try await a35Until("legacy week") { usage.workspaceRequest?.period == .week && !usage.data.isLoading }
        #expect(usage.workspaceModelTitles(in: period).isEmpty)
        try await check(.cost, models: false)
        source.report.value = source.recorded
        source.report.change { $0.workspaceModels[0].turns = 4 }
        usage.selectPeriod(.today)
        try await a35Until("invalid model counts") { usage.workspaceRequest?.period == .today && !usage.data.isLoading }
        try await check(.tokens, models: false)
        #expect(usage.data.breakdown?.totalCost == 11)
    }
}
