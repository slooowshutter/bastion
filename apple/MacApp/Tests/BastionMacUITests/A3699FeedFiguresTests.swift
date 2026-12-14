import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private struct A3699Data: Sendable {
    let workspace = BastionID.make()
    let project = BastionID.make()
    let organization = BastionID.make()
    let chat = BastionID.make()
    let second = BastionID.make()
    let midnight = UInt64(Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_794_493_380)).timeIntervalSince1970 * 1_000)
    var created: UInt64 { midnight - 120_000 }
    var end: UInt64 { midnight + 180_000 }

    var snapshot: BNHostSnapshot {
        var value = BNHostSnapshot()
        value.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
        value.projects = [.with {
            $0.projectID = project
            $0.organizationID = organization
            $0.name = "Bastion"
            $0.kind = .folder
            $0.createdMs = created
        }]
        value.workspaces = [.with {
            $0.workspaceID = workspace
            $0.projectID = project
            $0.name = "Billing"
            $0.state = .ready
            $0.createdMs = created
        }]
        value.chats = [.with {
            $0.chatID = chat
            $0.workspaceID = workspace
            $0.agent = "codex"
            $0.title = "Price chart"
            $0.createdMs = created
            $0.activeMs = midnight + 10_000
        }]
        return value
    }

    var report: BNUsageReport {
        func row(_ id: String, _ turn: String, _ ms: UInt64, known: Bool) -> BNUsageRow {
            var value = BNUsageRow()
            value.keys = [workspace, id + "/" + turn]
            value.chatID = id
            value.turnID = turn
            value.turns = 1
            value.tsMs = ms
            if known {
                value.output.reported = 1
                value.output.value = 25
                value.durationMs = 7_000
                value.costReportedUsd = 0.125
            }
            return value
        }
        var result = BNUsageReport()
        result.rows = [
            row(chat, "one", midnight - 1, known: false),
            row(chat, "two", midnight, known: true),
            row(second, "three", midnight, known: true)
        ]
        return result
    }
}

private struct A3699Dialer: TransportDialer {
    let host: A35Host
    let snapshot: BNHostSnapshot
    func dial() async throws -> any Transport { Link(host: host, snapshot: snapshot, id: await host.accept()) }

    struct Link: Transport {
        let host: A35Host
        let snapshot: BNHostSnapshot
        let id: Int
        func close() async { await host.cut(id) }
        func send(_ frame: Data) async throws { try await host.received(id, frame) }
        func receive() async throws -> Data? {
            guard let frame = await host.next(id) else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(frame) else { return frame }
            switch message.body {
            case .welcome:
                message.welcome.protocol = Limits.protocolVersion
                message.welcome.hostID = "host-lab"
                message.welcome.os = "macos"
                message.welcome.features = ["workspaces"]
            case .resumeReset(let reset):
                if case .host = reset.state { message.resumeReset.host.snapshot = snapshot }
            default: return frame
            }
            return try FrameCodec.encode(message)
        }
    }
}

private func a3699Usage(_ command: BNCommand) -> BNUsageQuery? {
    guard case .usageQuery(let query) = command.body, query.groupBy == [.workspace, .turn] else { return nil }
    return query
}

@MainActor private final class A3699Scene {
    let host = A35Host()
    let data = A3699Data()
    let dock: DockAppHost
    let panel: WorkspaceFeedPanel
    let visible = Shared(true)
    var usage: FeedFigures.Display? { panel.figures.display }

    init(_ app: AppModel) async throws {
        dock = try #require(app.host as? DockAppHost)
        panel = dock.controller.feed
        let data = data, host = host, visible = visible
        panel.attach(app, visibility: { _ in visible.value })
        app.makeConnection = nil
        app.dialer = { _ in A3699Dialer(host: host, snapshot: data.snapshot) }
        var record = try #require(app.hosts["rec-home"]?.record)
        record.id = "lab"
        record.name = "Lab Mac"
        record.firstHostID = nil
        await host.set { a3699Usage($0) == nil ? nil : .usageReport(data.report) }
        try await app.addHost(record)
        try await a35Until("the lab workspace") { app.hosts["lab"]?.work.workspaces.first?.workspaceID == data.workspace }
        app.hosts["lab"]?.clockOffset = 60
        app.chat.now = { Date(timeIntervalSince1970: Double(data.end) / 1_000 - 60) }
        app.work.show(workspaceID: data.workspace, onHost: "lab")
        panel.open()
        dock.rootView.layoutSubtreeIfNeeded()
        try #require(panel.feed?.key == app.review.key && panel.visible)
        try await ready()
    }

    func ready() async throws {
        try await a35Until("a manual usage check on this visible Feed") { self.usage?.check != nil }
    }

    var queries: [BNUsageQuery] { get async { await host.commands.compactMap(a3699Usage) } }

    func begin() async throws {
        let check = try #require(usage?.check)
        await host.hold { a3699Usage($0) != nil }
        check()
        check()
        try #require(usage?.busy == true)
        try await a35Until("a single workspace query") { await self.queries.count == 1 }
    }
}

@MainActor private func a3699Node(_ root: NSView, _ id: String) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var nodes = [root as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let node = nodes.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == id { return node }
        nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3699_manualCheckShowsOnlyTheSelectedWorkspaceAcrossViewsWithoutRefreshing() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    try await withA949App { bench in
        let scene = try await A3699Scene(bench.app)
        let view = try #require(scene.dock.dockView.panel(WorkspaceFeedPanel.id)?.view)
        view.frame = NSRect(x: 0, y: 0, width: 320, height: 900)
        let id = "feed.usage.check"
        try await a35Until("Check usage is accessible") { a3699Node(view, id) != nil }
        #expect(await scene.queries.isEmpty)
        let button = try #require(a3699Node(view, id))
        #expect(button.accessibilityRole?() == NSAccessibility.Role.button)
        #expect(button.accessibilityLabel?() == "Check usage")
        try #require(button.accessibilityPerformPress?() == true)
        try await a35Until("the workspace total") { a3699Node(view, "feed.usage.total") != nil }
        let query = try #require(await scene.queries.first)
        #expect(query.fromMs == scene.data.created && query.toMs == scene.data.end)
        #expect(query.filter.count == 1 && query.filter.first?.key == .workspace)
        #expect(query.filter.first?.values == [scene.data.workspace])
        let report = try #require(scene.usage?.report)
        #expect(report.total.chats == 2 && report.total.turns == 3)
        let words = FeedFigureLine.words(report.total)
        #expect(words.contains("14s (partial)") && words.contains("$0.25 (partial)") && words.contains("50 (partial)"))
        let days = try #require(scene.panel.feed?.laneDays())
        let last = try #require(days.first?.id)
        let previous = try #require(days.last?.id)
        let today = try #require(report.figures(on: last, calendar: .current))
        let yesterday = try #require(report.figures(on: previous, calendar: .current))
        #expect(today.turns == 2 && today.chats == 2 && today.durationPartial == false)
        #expect(yesterday.turns == 1 && yesterday.tokens == nil)
        #expect(FeedFigureLine.words(yesterday).contains("Cost not reported · Tokens not reported"))
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3699-timeline.png")
        let stale = try #require(scene.usage?.check)
        scene.panel.layout = .lanes
        view.frame.size.width = 720
        try await a35Until("the reported day totals in Lanes") { a3699Node(view, "feed.usage.day") != nil }
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3699-lanes.png")
        stale()
        scene.panel.follow()
        #expect(await scene.queries.count == 1)
        let refresh = try #require(a3699Node(view, id))
        #expect(refresh.accessibilityLabel?() == "Refresh usage")
        try #require(refresh.accessibilityPerformPress?() == true)
        try await a35Until("one refresh") { await scene.queries.count == 2 && scene.usage?.report != nil }
        let elsewhere: [BNUsageQuery] = await bench.sent { if case .usageQuery(let query) = $0, query.groupBy == [.workspace, .turn] { query } else { nil } }
        #expect(elsewhere.isEmpty)
    }
}

@MainActor @Test func a3699_cutFailedAndEmptyAreDifferentAndDoNotDisplayStaleTotals() async throws {
    try await withA949App { bench in
        let scene = try await A3699Scene(bench.app)
        scene.usage?.check?()
        try await a35Until("the complete initial reading") { scene.usage?.report != nil }
        await scene.host.set { a3699Usage($0) == nil ? nil : .usageReport(.with { $0.cut = true }) }
        scene.usage?.check?()
        try await scene.ready()
        #expect(scene.usage?.report == nil && scene.usage?.message?.contains("incomplete") == true)
        await scene.host.set { a3699Usage($0) == nil ? nil : a35Error(.internal, "raw host error") }
        scene.usage?.check?()
        try await scene.ready()
        #expect(scene.usage?.report == nil && scene.usage?.message == "Couldn’t verify usage. Check the connection and try again.")
        await scene.host.set { a3699Usage($0) == nil ? nil : .usageReport(.init()) }
        scene.usage?.check?()
        try await scene.ready()
        let empty = try #require(scene.usage?.report)
        #expect(FeedFigureLine.words(empty.total) == "No turns reported.")
        #expect(await scene.queries.count == 4)
    }
}

@MainActor @Test func a3699_staleButtonSheetHiddenViewAndChangedCreationCannotDispatch() async throws {
    try await withA949App { bench in
        let scene = try await A3699Scene(bench.app)
        let old = try #require(scene.usage?.check)
        scene.dock.setSheet(NSView(frame: scene.dock.rootView.bounds))
        old()
        #expect(scene.usage?.busy == false)
        scene.dock.setSheet(nil)
        scene.visible.value = false
        old()
        #expect(scene.usage?.busy == false)
        scene.visible.value = true
        let saved = try #require(bench.app.hosts["lab"])
        bench.app.hosts["lab"]?.work.workspaces[0].createdMs = 0
        old()
        #expect(scene.usage?.busy == false)
        bench.app.hosts["lab"] = saved
        old()
        scene.panel.layout = .report
        try await scene.ready()
        old()
        #expect(await scene.queries.isEmpty)
        #expect(scene.usage?.report == nil)
    }
}

@MainActor @Test func a3699_movingToAnotherWorkspaceOrReplacingTheHostRetiresLateReplies() async throws {
    for replacing in [false, true] {
        try await withA949App { bench in
            let scene = try await A3699Scene(bench.app)
            try await scene.begin()
            let original = try #require(bench.app.hosts["lab"])
            if replacing {
                let other = try #require(bench.app.hosts["rec-home"]?.connection)
                bench.app.hosts["lab"]?.connection = other
                scene.panel.follow()
                bench.app.hosts["lab"] = original
                scene.panel.follow()
            } else {
                bench.app.work.show(workspaceID: "w-o1", onHost: "rec-home")
                bench.app.work.show(workspaceID: scene.data.workspace, onHost: "lab")
                scene.panel.open()
            }
            await scene.host.release()
            try await scene.ready()
            #expect(scene.usage?.report == nil && scene.usage?.message == nil)
            #expect(await scene.queries.count == 1)
        }
    }
}

@MainActor @Test func a3699_closingAndReopeningNeverCarriesThePendingReading() async throws {
    try await withA949App { bench in
        let scene = try await A3699Scene(bench.app)
        try await scene.begin()
        scene.dock.dockView.remove(WorkspaceFeedPanel.id)
        scene.panel.open()
        await scene.host.release()
        try await scene.ready()
        #expect(scene.usage?.report == nil)
        #expect(await scene.queries.count == 1)
    }
}

@MainActor @Test func a3699_disconnectedOrHiddenWhileWaitingMakesTheReadIneligible() async throws {
    for disconnect in [true, false] {
        try await withA949App { bench in
            let scene = try await A3699Scene(bench.app)
            try await scene.begin()
            if disconnect {
                await scene.host.cut(1)
            } else {
                scene.visible.value = false
                await scene.host.release()
            }
            try await a35Until("the pending check is gone") { scene.usage?.busy != true }
            #expect(scene.usage?.report == nil)
            #expect(await scene.queries.count == 1)
        }
    }
}
