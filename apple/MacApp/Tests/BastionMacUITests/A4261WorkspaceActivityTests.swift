import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private struct A4261Usage: Sendable {
    let end: UInt64 = 1_800_000_000_000
    let workspace = BastionID.make()
    let running = BastionID.make()
    let failed = BastionID.make()
    let reads = Shared<[BNUsageQuery]>([])

    var work: WorkState {
        let project = BastionID.make()
        let other = BastionID.make()
        var work = WorkState()
        work.projects = [.with {
            $0.projectID = project; $0.name = "Calendar"; $0.kind = .git
            $0.createdMs = end - 120_000_000
        }]
        for id in [workspace, other] {
            work.workspaces.append(.with {
                $0.workspaceID = id; $0.name = id == workspace ? "Schedule" : "Unreported"
                $0.projectID = project; $0.state = .ready; $0.createdMs = end - 110_000_000
            })
            work.chats.append(.with {
                $0.chatID = id == workspace ? running : BastionID.make()
                $0.workspaceID = id; $0.agent = "codex"; $0.createdMs = end - 100_000_000
                $0.lastSeq = 2; $0.state = .running; $0.turnStartedMs = end - 30_000; $0.activeMs = end - 10_000
            })
        }
        work.chats.append(.with {
            $0.chatID = failed; $0.workspaceID = workspace; $0.agent = "claude"
            $0.createdMs = end - 100_000_000; $0.state = .idle; $0.activeMs = end - 20_000
            $0.lastSeq = 8; $0.lastTurn.seq = 8; $0.lastTurn.status = .failed
            $0.lastTurn.completedMs = end - 20_000; $0.failureSetAside = false
        })
        return work
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .limitHistory: return .limitSamples(.init())
        case .usageQuery(let query):
            reads.change { $0.append(query) }
            guard query.groupBy == [.workspace] else { return .usageReport(.init()) }
            return .usageReport(.with { report in
                report.rows = [.with {
                    $0.keys = [workspace]; $0.turns = 1; $0.costReportedUsd = 5
                    $0.inputNew.value = 25; $0.inputNew.reported = 1
                }]
                report.priceCoverage = [.with { $0.key = workspace; $0.rows = 1; $0.reported = 1 }]
            })
        default: return nil
        }
    }
}

@MainActor @Test func a4261_onlyCurrentChatsOfShownStepsLightTheReportWithoutOpeningThem() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }

    let appearance = AppearanceSettings.current
    defer { AppearanceSettings.current = appearance }
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    let sample = A4261Usage()
    try await withFixApp(answer: { sample.answer($0) }) { app, dock in
        let id = "rec-box"
        try await a35Until("the original Mac") { app.hosts[id]?.state.epoch != nil }
        app.hosts[id]?.work = sample.work
        app.hosts[id]?.clockOffset = 0
        app.usage.now = { Date(timeIntervalSince1970: Double(sample.end) / 1000) }
        app.usage.timeZone = .gmt
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .usage)
        let usage = DashboardUsage.of(model)
        usage.show()
        try await a35Until("the verified period") { !usage.data.isLoading && usage.workspaceRequest != nil }
        let period = try #require(usage.workspaceRequest)
        let original = try #require(app.hosts[id])
        let panes = Set(app.chat.slots.keys)
        let follows = app.chat.followedChats
        let reads = sample.reads.value
        let signal = try #require(usage.workspaceActivity(in: period)[sample.workspace])
        #expect(signal.running == 1 && signal.failed == 1)

        for measure in WorkspaceBreakdown.Measure.allCases {
            AppearanceSettings.current.motion = measure == .tokens ? .less : .full
            let root = NSHostingView(rootView: ScrollViewReader { reader in
                ScrollView {
                    DashboardWorkspaceBreakdown(usage: usage, rows: usage.allWorkspaceRows, look: model.look,
                                                measure: .constant(measure), reader: reader)
                }
            })
            let window = host(root, size: NSSize(width: 350, height: 900))
            defer { window.close() }

            @MainActor func node(_ id: String) -> AnyObject? {
                root.layoutSubtreeIfNeeded()
                var stack: [AnyObject] = [root]
                var seen = Set<ObjectIdentifier>()
                while let item = stack.popLast() {
                    guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                    if item.accessibilityIdentifier?() == id { return item }
                    stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
                }
                return nil
            }

            @MainActor func label() -> String {
                node("usage.workspace.toggle." + sample.workspace)?.accessibilityLabel?() ?? ""
            }

            try await a35Until("both signals on the collapsed row") {
                node("usage.workspace.live") != nil && label().contains("1 running") && label().contains("1 with a failed last turn")
            }
            #expect(label().contains("Schedule") && label().contains("Cost") && label().contains("Tokens"))
            // Another workspace is still running, but it doesn't have a reported step.
            let key = ChatKey(hostID: id, chatID: sample.running)
            app.chat.follows.behind.insert(key)
            usage.refreshSwitching()
            try await a35Until("the host and transcript must agree") {
                node("usage.workspace.live") == nil && !label().contains("running") && label().contains("failed last turn")
            }
            app.chat.follows.behind.remove(key)
            app.hosts[id]?.work.chats[2].failureSetAside = true
            usage.refreshSwitching()
            try await a35Until("the owner has set the failure aside") {
                node("usage.workspace.live") != nil && label().contains("1 running") && !label().contains("failed last turn")
            }
            app.hosts[id]?.verifiedClockOffset = nil
            usage.refreshSwitching()
            try await a35Until("losing the clock hides the signals only") {
                label().contains("Schedule") && !label().contains("Chats now") && node("usage.workspace.live") == nil
            }
            app.hosts[id] = original
            usage.refreshSwitching()
            #expect(!window.isVisible && !window.isKeyWindow)
        }

        for change: (inout AppModel.Host) -> Void in [
            { $0.work.projects[0].createdMs += 1 }, { $0.work.workspaces[0].createdMs += 1 },
            { $0.work.chats[0].nativeSessionID = "another"; $0.work.chats[2].createdMs += 1 },
            { $0.work.chats[0].pendingApprovals = 1; $0.work.chats[2].queued = 1 },
            { $0.state.epoch = nil }, { $0.welcomeHostID = "other" },
        ] {
            var changed = original
            change(&changed)
            app.hosts[id] = changed
            #expect(usage.workspaceActivity(in: period)[sample.workspace] == nil)
        }
        app.hosts[id] = original
        #expect(sample.reads.value == reads && app.chat.followedChats == follows && Set(app.chat.slots.keys) == panes)
        usage.selectPeriod(.week)
        #expect(usage.workspaceActivity(in: period).isEmpty)
    }
}
