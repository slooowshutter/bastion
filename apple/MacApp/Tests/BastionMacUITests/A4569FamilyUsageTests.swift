import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A4569Family: Sendable {
    let workspace: String
    let lead = BastionID.make()
    let helper = BastionID.make()
    let nested = BastionID.make()
    let other = BastionID.make()
    let end: UInt64 = 1_800_000_000_000
    let cut = Shared(false)

    var chats: [BNChat] {
        [lead, helper, nested, other].enumerated().map { index, id in
            .with {
                $0.chatID = id; $0.workspaceID = workspace; $0.agent = "claude"
                $0.title = "Task \(index)"; $0.model = "Sonnet"; $0.state = .idle
                $0.createdMs = end - 100_000_000 + UInt64(index)
                $0.parentChatID = id == helper ? lead : id == nested ? helper : ""
            }
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .limitHistory: return .limitSamples(.init())
        case .usageQuery(let query) where query.groupBy == [.workspace]:
            return .usageReport(.with { $0.rows = [.with {
                $0.keys = [workspace]; $0.turns = 3; $0.costReportedUsd = 1.50
                $0.inputNew.value = 60; $0.inputNew.reported = 3
            }] })
        case .usageQuery(let query) where query.groupBy.contains(.turnStatus):
            return .usageReport(.with { report in
                report.cut = cut.value
                report.rows = [lead, helper, nested].enumerated().map { index, id in
                    BNUsageRow.with {
                        $0.chatID = id; $0.turnID = "early"; $0.turns = 1
                        $0.keys = [workspace, id + "/early", "completed", "reported", "reported"]
                        $0.tsMs = end - 60_000; $0.durationMs = 10_000
                        $0.costReportedUsd = Double(index + 1) * 0.25
                        $0.inputNew.value = UInt64(index + 1) * 10; $0.inputNew.reported = 1
                    }
                }
            })
        case .usageQuery: return .usageReport(.init())
        default: return nil
        }
    }
}

@MainActor private struct A4569Scene {
    let app: AppModel
    let host: A35Host
    let board: DashboardController
    let usage: DashboardUsage
    let source: A4569Family
    var read: String { "usage.turns.family.read." + source.lead }
    var hide: String { "usage.turns.family.hide." + source.lead }
    var error: String { "usage.turns.family.error." + source.lead }

    func node(_ id: String) -> AnyObject? {
        board.view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [board.view]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == id { return node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func press(_ id: String) throws {
        try #require(node(id)?.accessibilityPerformPress?() == true)
    }

    func total(_ id: String) -> String {
        guard let node = node("usage.turns.family.total." + id) else { return "" }
        let value: (() -> Any?)? = node.accessibilityValue
        let name = node.accessibilityLabel?() ?? ""
        return name.isEmpty ? (value?() as? String ?? "") : name
    }

    func queries() async -> [BNUsageQuery] {
        await host.commands.compactMap { command in
            guard case .usageQuery(let query) = command.body, query.groupBy.contains(.turnStatus) else { return nil }
            return query
        }
    }

    static func run(layout: PageLayout = .classic, _ test: @MainActor (Self) async throws -> Void) async throws {
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let kit: NSObject = NSApplication.shared
        let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = kit.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = kit.perform(set, with: NSNumber(value: previous), with: key) }
        try await a4530App { app, host, _, _ in
            let dock = try #require(app.host as? DockAppHost)
            let selected = try #require(app.work.selected)
            let source = A4569Family(workspace: selected.workspace.workspaceID)
            await host.set { source.answer($0) }
            app.hosts[selected.hostID]?.work.chats = source.chats
            app.hosts[selected.hostID]?.clockOffset = 0
            app.usage.now = { Date(timeIntervalSince1970: Double(source.end) / 1000) }
            app.usage.timeZone = .gmt
            dock.controller.attachDashboard()
            let board = try #require(dock.controller.dashboard)
            let model = board.model
            model.registeredApp = { [weak app] in app }
            model.clock = app.usage.now
            model.timeZone = .gmt
            model.layout = { layout }
            dock.controller.window?.setContentSize(NSSize(width: 1512, height: 1900))
            dock.controller.openDashboard(page: .usage, alone: true)
            model.refresh()
            dock.rootView.layoutSubtreeIfNeeded()
            let usage = DashboardUsage.of(model)
            usage.show()
            let scene = Self(app: app, host: host, board: board, usage: usage, source: source)
            let explore = "usage.workspace.explore", toggle = "usage.workspace.toggle." + source.workspace
            try await a923Until("the selected machine's report") {
                !usage.data.isLoading && usage.workspaceRequest?.host == selected.hostID && scene.node(explore) != nil
            }
            try scene.press(explore)
            try await a923Until("the workspace row") { scene.node(toggle) != nil }
            try scene.press(toggle)
            try await a923Until("the expanded family") { scene.node(scene.read) != nil }
            #expect(await scene.queries().isEmpty)
            try await test(scene)
        }
    }
}

@MainActor @Suite(.serialized)
struct A4569FamilyUsageTests {
    @Test(arguments: PageLayout.allCases)
    func a4569_oneExplicitQueryForTheShownFamilyAndPeriod(_ layout: PageLayout) async throws {
        try await A4569Scene.run(layout: layout) { scene in
            let source = scene.source, chat = scene.app.chat
            let watches = chat.followedChats, selection = scene.app.work.selected
            let period = try #require(scene.usage.workspaceRequest)
            #expect(scene.node("usage.turns.family.read." + source.other) == nil)
            #expect(scene.node("usage.turns.family.read." + source.helper) == nil)
            try scene.press(scene.read)
            try await a923Until("individual totals, including the nested agent") {
                scene.total(source.lead).contains("$0.25") && scene.total(source.helper).contains("$0.50")
                    && scene.total(source.nested).contains("$0.75")
            }
            #expect(scene.total(source.lead).contains("10 reported tokens"))
            #expect(scene.total(source.nested).contains("30 reported tokens"))
            #expect(scene.total(source.other).isEmpty)
            let requests = await scene.queries()
            let query = try #require(requests.first)
            #expect(requests.count == 1)
            #expect(query.fromMs == period.interval.lowerBound && query.toMs == period.interval.upperBound)
            #expect(query.filter.map(\.values) == [[source.workspace], [source.lead, source.helper, source.nested]])
            #expect(query.groupBy == [.workspace, .turn, .turnStatus, .costReported, .durationReported])
            #expect(chat.followedChats == watches && scene.app.work.selected == selection)
            try scene.press(scene.hide)
            try await a923Until("hide the family, leave individual reads available") {
                scene.total(source.lead).isEmpty && scene.node("usage.turns.read." + source.nested) != nil
            }
            #expect(await scene.queries().count == 1)
        }
    }

    @Test func a4569_theOriginalReportRejectsRemovedMovedAndReplacedDescendantsBeforeReading() async throws {
        try await A4569Scene.run { scene in
            let source = scene.source, usage = scene.usage, app = scene.app
            let period = try #require(usage.workspaceRequest)
            let row = try #require(usage.allWorkspaceRows.first)
            let original = try #require(app.hosts[period.host])
            let other = try #require(original.work.workspaces.first { $0.workspaceID != source.workspace })
            let index = try #require(original.work.workspaces.firstIndex { $0.workspaceID == source.workspace })
            @MainActor func prepare(_ id: String) -> AgentBranchReport.Request? {
                usage.workspaceTurns(row, period: period, checkCover: true)?
                    .family(id, workspace: source.workspace, interval: period.interval)
            }
            #expect(prepare(source.lead)?.chatIDs == [source.lead, source.helper, source.nested])
            #expect(prepare(source.other) == nil && prepare(source.helper) == nil)
            for change: (inout AppModel.Host) -> Void in [
                { $0.work.chats.remove(at: 2) }, { $0.work.chats[2].workspaceID = other.workspaceID },
                { $0.work.chats[2].parentChatID = source.other }, { $0.work.chats[2].createdMs += 1 },
                { $0.work.chats[2].nativeSessionID = "replacement" }, { $0.work.chats[2].lastSeq += 1 },
                { $0.work.workspaces[index].branch = "replacement" }, { $0.work.workspaces[index].createdMs += 1 },
                { $0.welcomeHostID = "other-machine" }, { $0.state.epoch = nil }, { $0.connectionState = .disconnected }
            ] {
                var changed = original
                change(&changed)
                app.hosts[period.host] = changed
                #expect(prepare(source.lead) == nil)
                app.hosts[period.host] = original
            }
            app.hosts[period.host]?.work.chats.remove(at: 2)
            try scene.press(scene.read)
            try await a923Until("an unconfirmed family fails visibly without a read") { scene.node(scene.error) != nil }
            #expect(await scene.queries().isEmpty)
            usage.selectPeriod(.week)
            #expect(prepare(source.lead) == nil)
        }
    }

    @Test func a4569_partialDataNeverShowsAndRetryIsExplicit() async throws {
        try await A4569Scene.run { scene in
            scene.source.cut.value = true
            try scene.press(scene.read)
            try await a923Until("the host cut the report") { scene.node(scene.error) != nil }
            #expect(scene.total(scene.source.lead).isEmpty && scene.total(scene.source.nested).isEmpty)
            #expect(await scene.queries().count == 1)
            scene.source.cut.value = false
            try scene.press(scene.read)
            try await a923Until("the new complete report") { scene.total(scene.source.nested).contains("$0.75") }
            #expect(await scene.queries().count == 2)
        }
    }

    @Test(arguments: ["branch", "member", "held"])
    func a4569_aDisplayedFamilyRetiresWhenTheBranchOrMemberAdvances(_ change: String) async throws {
        try await A4569Scene.run { scene in
            let period = try #require(scene.usage.workspaceRequest)
            let source = scene.source
            try scene.press(scene.read)
            try await a923Until("the current family report") { scene.total(source.nested).contains("$0.75") }
            switch change {
            case "branch":
                let spaces = try #require(scene.app.hosts[period.host]?.work.workspaces)
                let index = try #require(spaces.firstIndex { $0.workspaceID == source.workspace })
                scene.app.hosts[period.host]?.work.workspaces[index].branch = "another-branch"
            case "member": scene.app.hosts[period.host]?.work.chats[2].lastSeq += 1
            default:
                var held = ChatState()
                held.chat = source.chats[2]
                held.lastSeq = held.chat.lastSeq + 1
                scene.app.chat.sampleState = { id in id == source.nested ? held : nil }
            }
            scene.usage.refreshSwitching()
            try await a923Until("the family totals retire without affecting individual turns") {
                scene.total(source.lead).isEmpty && scene.total(source.nested).isEmpty
                    && scene.node("usage.turns.read." + source.helper) != nil
            }
            #expect(await scene.queries().count == 1)
        }
    }

    @Test(arguments: ["branch", "target", "visit"])
    func a4569_changedScopeDuringAHeldReplyCannotPublish(_ change: String) async throws {
        try await A4569Scene.run { scene in
            let period = try #require(scene.usage.workspaceRequest)
            await scene.host.hold { command in
                guard case .usageQuery(let query) = command.body else { return false }
                return query.groupBy.contains(.turnStatus)
            }
            try scene.press(scene.read)
            try await a923Until("the family request reaches the host") { await scene.queries().count == 1 }
            try await a923Until("the family is reading") { scene.node(scene.hide) != nil }
            switch change {
            case "branch":
                let spaces = try #require(scene.app.hosts[period.host]?.work.workspaces)
                let index = try #require(spaces.firstIndex { $0.workspaceID == scene.source.workspace })
                scene.app.hosts[period.host]?.work.workspaces[index].branch = "elsewhere"
            case "target": scene.app.hosts[period.host]?.work.chats[2].nativeSessionID = "replacement"
            default: scene.usage.selectPeriod(.week)
            }
            await scene.host.release()
            try await a923Until("the old read is discarded") {
                !scene.usage.data.isLoading && scene.node(scene.hide) == nil
            }
            #expect(scene.total(scene.source.lead).isEmpty && scene.total(scene.source.nested).isEmpty)
            #expect(await scene.queries().count == 1)
        }
    }
}
