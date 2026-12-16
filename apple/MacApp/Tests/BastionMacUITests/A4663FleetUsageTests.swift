import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct Mac4663: Sendable {
    let project = BastionID.make(), space = BastionID.make()
    let first = BastionID.make(), helper = BastionID.make(), other = BastionID.make()
    let reads = Shared<[BNUsageQuery]>([])
    let wrong = Shared(false)
    let empty = Shared(false)

    var snapshot: BNHostSnapshot {
        var snapshot = BNHostSnapshot()
        snapshot.projects = [.with { $0.projectID = project; $0.kind = .git; $0.name = "Trail"; $0.createdMs = 1 }]
        snapshot.workspaces = [a959Workspace(space, "Maps")]
        snapshot.workspaces[0].projectID = project
        snapshot.chats = [first, helper, other].map { id in
            var chat = a959Chat(id, space, state: .idle, minutesAgo: 2)
            chat.parentChatID = id == helper ? first : ""
            chat.lastSeq = 9
            return chat
        }
        return snapshot
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        guard case .usageQuery(let query) = command.body else { return nil }
        guard query.groupBy.contains(.turnStatus) else { return .usageReport(.init()) }
        reads.change { $0.append(query) }
        if wrong.value { return .done(.init()) }
        if empty.value { return .usageReport(.init()) }
        return .usageReport(.with { value in
            value.rows = [first, helper, other].map { id in
                .with {
                    $0.chatID = id; $0.turnID = "previous"; $0.turns = 1
                    $0.keys = [space, id + "/previous", "completed", "reported", "reported"]
                    $0.tsMs = a959NowMs - 120_000; $0.durationMs = 10_000
                    $0.costReportedUsd = id == first ? 0.25 : id == helper ? 0.50 : 1
                }
            }
        })
    }
}

@MainActor private struct Fleet4663 {
    let mac: Mac4663
    let app: AppModel
    let board: DashboardController
    var model: DashboardModel { board.model }
    var link: AgentsLink { AgentsLink.of(model) }
    var control: AnyObject? { node("dashboard.agents.fleet.read") }

    func node(_ id: String) -> AnyObject? {
        board.view.layoutSubtreeIfNeeded()
        var nodes: [AnyObject] = [board.view]
        var seen = Set<ObjectIdentifier>()
        while let current = nodes.popLast() {
            guard seen.insert(ObjectIdentifier(current)).inserted else { continue }
            if current.accessibilityIdentifier?() == id { return current }
            nodes += ((current.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func text(_ id: String) -> String {
        guard let node = node(id) else { return "" }
        let value: (() -> Any?)? = node.accessibilityValue
        return value?() as? String ?? node.accessibilityLabel?() ?? ""
    }

    func total(_ id: String = "rec-box") -> String { text("dashboard.agents.fleet." + id) }
    func card(_ id: String) -> String { text(AgentsID.card(id) + ".usage") }

    func press() async throws {
        try await a923Until("an enabled list usage action") { control?.isAccessibilityEnabled?() == true }
        try #require(control?.accessibilityPerformPress?() == true)
    }

    func add(_ peer: A3997Fixture, _ second: Mac4663) async throws {
        var record = try #require(app.hosts["rec-box"]?.record)
        record.id = peer.kind
        record.name = "Lab"
        record.firstHostID = peer.hostID
        app.dialer = { _ in peer }
        await peer.wire.set { second.answer($0) }
        try await app.addHost(record)
        try await a35Until("the paired Lab snapshot") {
            app.hosts[peer.kind]?.state.epoch != nil && LiveMachineTarget.resolve(peer.kind, in: app)?.welcome == peer.hostID
        }
        var host = try #require(app.hosts[peer.kind])
        let data = second.snapshot
        host.work.projects = data.projects
        host.work.workspaces = data.workspaces
        host.work.chats = data.chats
        host.clockOffset = 0
        app.hosts[peer.kind] = host
        app.render()
        model.refresh()
        try await a923Until("both machines on the displayed list") {
            AgentsFleetTarget(in: model, link: link)?.machines.count == 2
                && node(AgentsID.card(second.first)) != nil
        }
    }

    static func run(_ layout: PageLayout = .classic, _ body: @MainActor (Self) async throws -> Void) async throws {
        let appKit: NSObject = NSApplication.shared
        let ax = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = appKit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: ax)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = appKit.perform(set, with: NSNumber(value: true), with: ax)
        defer { _ = appKit.perform(set, with: NSNumber(value: before), with: ax) }
        let mac = Mac4663()
        try await withFixApp(snapshot: mac.snapshot, answer: { mac.answer($0) }) { app, dock in
            try await a35Until("the verified list") { app.hosts["rec-box"]?.work.chats.count == 3 }
            dock.controller.attachDashboard()
            let board = try #require(dock.controller.dashboard)
            let scene = Self(mac: mac, app: app, board: board)
            let model = board.model
            model.registeredApp = { [weak app] in app }
            model.clock = { a959Now }
            model.timeZone = .gmt
            model.layout = { layout }
            app.hosts["rec-box"]?.clockOffset = 0
            dock.controller.window?.setContentSize(NSSize(width: layout == .classic ? 1512 : 680, height: 1820))
            dock.controller.openDashboard(page: .agents, alone: true)
            scene.link.focus(nil)
            model.refresh()
            dock.rootView.layoutSubtreeIfNeeded()
            try await a923Until("the mounted usage control") { scene.control?.isAccessibilityEnabled?() == true }
            #expect(mac.reads.value.isEmpty)
            try await body(scene)
            #expect(board.view.window?.isVisible == false && board.view.window?.isKeyWindow == false)
        }
    }
}

@MainActor @Suite(.serialized)
struct A4663FleetUsageTests {
    @Test(arguments: PageLayout.allCases)
    func a4663_oneReadIncludesFoldedHelpersAndEveryDisplayedLead(_ layout: PageLayout) async throws {
        try await Fleet4663.run(layout) { page in
            let mac = page.mac
            let selected = page.link.pinned
            let watches = page.app.chat.followedChats
            #expect(page.node(AgentsID.card(mac.helper)) == nil)
            try await page.press()
            try await a923Until("whole list, whole branch and separate own usage") {
                page.total().contains("$1.75") && page.total().contains("3 reported turns today")
                    && page.card(mac.first).contains("$0.75") && page.card(mac.first).contains("$0.25")
                    && page.card(mac.other).contains("$1.00")
            }
            let query = try #require(mac.reads.value.first)
            #expect(query.fromMs == DashboardUsage.startOfDay(a959Now, timeZone: .gmt) && query.toMs == a959NowMs)
            #expect(query.filter.first?.values == [mac.space])
            #expect(Set(query.filter.last?.values ?? []) == Set([mac.first, mac.helper, mac.other]))
            try #require(page.node(AgentsID.card(mac.first) + ".fold")?.accessibilityPerformPress?() == true)
            try await a923Until("the reported amount on a revealed card") { page.card(mac.helper).contains("$0.50") }
            try await page.press()
            try await a923Until("all summaries dismissed") { page.total().isEmpty && page.card(mac.first).isEmpty }
            #expect(page.link.pinned == selected && page.app.chat.followedChats == watches)
            #expect(mac.reads.value.count == 1 && page.model.branchUsage == nil)
        }
    }

    @Test func a4663_eachMachineIsSeparateAndFilteringExcludesOtherProjects() async throws {
        try await Fleet4663.run { page in
            let second = Mac4663()
            second.empty.value = true
            let peer = A3997Fixture(kind: "studio")
            try await page.add(peer, second)
            try await page.press()
            try await a923Until("two verified results without cross-machine totals") {
                page.total().contains("$1.75") && page.total(peer.kind).contains("No turns reported today")
            }
            #expect(!page.total(peer.kind).contains("$") && second.reads.value.count == 1)
            page.link.focus(.init(hostID: "rec-box", projectID: page.mac.project))
            try await a923Until("filter retires prior visit") { page.total().isEmpty && page.node(AgentsID.card(second.first)) == nil }
            page.mac.wrong.value = true
            try await page.press()
            try await a923Until("a wrong reply does not provide any totals") { page.total().contains("could not verify") }
            #expect(page.card(page.mac.first).isEmpty && page.total(peer.kind).isEmpty)
            #expect(page.mac.reads.value.count == 2 && second.reads.value.count == 1)
        }
    }

    @Test func a4663_staleOrAmbiguousSelectionCannotReadAndCoverRetiresAllAmounts() async throws {
        try await Fleet4663.run { page in
            let model = page.model, link = page.link
            let shown = try #require(AgentsFleetTarget(in: model, link: link))
            let host = try #require(page.app.hosts["rec-box"])
            let helper = try #require(host.work.chats.firstIndex { $0.chatID == page.mac.helper })
            try #require(host.work.chats[helper].parentChatID == page.mac.first)
            for change: (inout AppModel.Host) -> Void in [
                { $0.connectionState = .disconnected }, { $0.welcomeHostID = "replaced" }, { $0.state.epoch = nil },
                { $0.work.projects[0].createdMs += 1 }, { $0.work.workspaces[0].branch += "-moved" },
                { $0.work.chats[helper].lastSeq += 1 }, { $0.work.chats[helper].nativeSessionID = "changed" },
                { $0.work.chats[helper].parentChatID = "" }, { $0.work.chats.append(host.work.chats[helper]) },
            ] {
                var changed = host
                change(&changed)
                page.app.hosts["rec-box"] = changed
                #expect(!shown.current(in: model, link: link))
                page.app.hosts["rec-box"] = host
            }
            let usage = AgentsFleetUsage()
            let ticket = usage.revision
            link.pin(page.mac.other)
            link.pin(page.mac.first)
            usage.check(shown, revision: ticket, in: model, link: link)
            #expect(usage.target == nil && page.mac.reads.value.isEmpty)
            try await page.press()
            try await a923Until("first report") { page.total().contains("$1.75") }
            let content = try #require(page.board.view.window?.contentView)
            let cover = NSView(frame: content.bounds)
            content.addSubview(cover)
            defer { cover.removeFromSuperview() }
            link.accessCover?.look()
            try await a923Until("cover retires visible totals") { page.card(page.mac.first).isEmpty }
            cover.removeFromSuperview()
            link.accessCover?.look()
            try await page.press()
            try await a923Until("second report") { page.total().contains("$1.75") }
            model.clock = { a959Now.addingTimeInterval(86_400) }
            model.refresh()
            try await a923Until("no figures for a previous day") { page.total().isEmpty && page.card(page.mac.first).isEmpty }
            #expect(page.mac.reads.value.count == 2)
        }
    }

    @Test func a4663_aLateResultCannotFollowAFilterRoundTripOrReplacement() async throws {
        try await Fleet4663.run { page in
            let second = Mac4663(), peer = A3997Fixture(kind: "studio")
            try await page.add(peer, second)
            await peer.wire.hold { $0.usageQuery.groupBy.contains(.turnStatus) }
            try await page.press()
            try await a923Until("a pending second machine") {
                let sent = await peer.wire.commands.contains { $0.command.usageQuery.groupBy.contains(.turnStatus) }
                return sent && page.total().contains("$1.75") && page.total(peer.kind).contains("Reading")
            }
            page.link.focus(.init(hostID: "rec-box", projectID: page.mac.project))
            page.link.focus(nil)
            await peer.wire.release()
            try await a923Until("both prior results discarded") {
                second.reads.value.count == 1 && page.total().isEmpty && page.total(peer.kind).isEmpty
            }
            #expect(page.card(second.first).isEmpty && page.mac.reads.value.count == 1)
        }
    }
}
