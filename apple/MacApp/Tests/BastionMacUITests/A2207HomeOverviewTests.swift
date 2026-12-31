import AppKit
import Combine
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A2207 (CONTRACTS-22.md 7): Home's Overview in the Notion layout. Each block from a sample (the
// scripted hosts of A959 with the progress of A1712, and a port that listens); the empty states; the rules of a row
// that answers, the same as the page "Needs you"'s (A959, A1712) on this page: the delay of 0.8 s in view, again
// when its words change, when it moves and when the page comes forward, "Sending…" until the host answers, the row
// answered kept in the list, a double click on Retry sending once, the keys of host, chat and request, the whole
// request and none of it cut; the Classic layout keeps the old Overview, and a change of the layout draws the other
// at once; and pictures of the fixture in the Notion theme. The layout is pinned on the Dashboard's model, so no
// other test sees it; a test that changes the app's setting puts its own in front and the app's back after, with no
// wait in between. Never on the screen.

// MARK: - The bench

/// The hosts a test changes.
@MainActor
final class A2207Hosts {
    var hosts: [WorkHost] = []
}

/// The A959 window on `make`'s hosts, its Dashboard on the Overview in the Notion layout, with a store of "Needs you"
/// that reads the same hosts and sends its commands to `connection`.
@MainActor
struct A2207Bench {
    let window: FixtureDock
    let dashboard: DashboardController
    let work: NeedsYouWork
    let hosts: A2207Hosts
    let spy: A1712Spy

    var model: DashboardModel { dashboard.model }

    init(
        _ box: A959States, connection: Connection? = nil, pinned: Bool = true,
        hosts make: @escaping @MainActor ([HostChip], A959States) -> [WorkHost] = a1712Hosts,
        ports: @escaping @MainActor (_ workspaceID: String) -> [BNListeningPort] = a2207Ports
    ) throws {
        let hosts = A2207Hosts()
        let (window, dashboard) = try a959Window(box) { chips, box in
            hosts.hosts = make(chips, box)
            return hosts.hosts
        }
        if pinned { dashboard.model.layout = { .notion } }
        let spy = A1712Spy()
        let source = NeedsYouWorkSource(
            hosts: { hosts.hosts },
            ports: { _, workspaceID in ports(workspaceID) },
            run: { _, command in await NeedsYouWorkSource.run(command, on: connection) },
            openPage: { _, workspaceID, port, path in
                spy.opened.append("\(workspaceID) \(port)\(path)")
                return nil
            },
            startDevServer: { _, workspaceID in
                spy.started.append(workspaceID)
                return nil
            },
            openWorkspace: { _, workspaceID in spy.workspaces.append(workspaceID) })
        let work = NeedsYouWork(model: dashboard.model, source: source)
        NeedsYouWork.register(work, for: dashboard.model)
        window.dock.controller.openDashboard(page: .overview)
        dashboard.model.refresh()
        window.root.layoutSubtreeIfNeeded()
        self.window = window
        self.dashboard = dashboard
        self.work = work
        self.hosts = hosts
        self.spy = spy
    }

    var entries: [NeedsYouEntry] { NeedsYouEntry.all(model: model, work: work) }

    func item(_ chatID: String) throws -> NeedsYouItem {
        try #require(model.needsYouItems.first { $0.agent.id == chatID })
    }

    func button(_ item: NeedsYouItem, _ title: String) throws -> NeedsYouButton {
        try #require(item.buttons.first { $0.title == title })
    }

    func layout() {
        window.root.layoutSubtreeIfNeeded()
    }

    /// The row of `key` drawn on the Overview, its words and buttons wholly in view, and the page's viewport known.
    func drawn(_ key: String) async throws {
        let model = model
        try await waitUntil(
            "\(key) is drawn: shown \(model.needsYou.shownSince[key] != nil) seen \(model.needsYou.seen[key].map { Array($0.keys) } ?? []) viewport \(model.needsYou.viewport)",
            seconds: 30
        ) {
            layout()
            return model.needsYou.shownSince[key] != nil && model.needsYou.seen[key]?.count == 2 && model.needsYou.viewport != .zero
        }
        try await a959ScrollIntoView(window, dashboard, key)
    }

    /// The row of `key` drawn and in view past its delay: as the owner sees it before a click.
    func armed(_ key: String, _ box: A959States) async throws {
        try await drawn(key)
        box.advance(1)
        #expect(model.needsYouArmed(key), "\(key) is armed past its delay")
    }

    /// The hosts change: the window's controllers and the store read the new ones.
    func change(_ edit: (inout [WorkHost]) -> Void) {
        var next = hosts.hosts
        edit(&next)
        hosts.hosts = next
        let fixed = next
        window.work.hosts = { fixed }
        window.chat.hosts = { fixed }
        window.review.hosts = { fixed }
        window.refresh()
        model.refresh()
        work.refresh()
    }

    /// Lays the page out until `done` holds.
    func until(_ what: String, _ done: @MainActor () -> Bool) async throws {
        try await waitUntil(what, seconds: 30) {
            layout()
            return done()
        }
    }
}

/// A port of a dev server in "Alpha" (the progress of A1712 says it is in review).
@MainActor
func a2207Ports(_ workspaceID: String) -> [BNListeningPort] {
    guard workspaceID == "w-alpha" else { return [] }
    var port = BNListeningPort()
    port.port = 4100
    port.command = "next-server"
    return [port]
}

/// The tab's view alone, drawn as the window shows it, into `/tmp/a2207-shots/test-<name>.png`; the share of its
/// pixels that are not its ground.
@MainActor
func a2207Draw(_ bench: A2207Bench, _ name: String) throws -> Double {
    let view = bench.dashboard.view
    let png = try Snapshotter.png(of: view, size: view.bounds.size)
    let folder = URL(fileURLWithPath: "/tmp/a2207-shots", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try png.write(to: folder.appendingPathComponent("test-\(name).png"))
    return inkShare(of: png, background: bench.model.look.tokens.work.color())
}

/// The `answer_approval`s, `retry_chat`s, `answer_test_item`s and `retry_workspace`s the host got, in order.
func a2207Sent(_ host: A929Host) async -> [String] {
    await host.host.commands.compactMap { command -> String? in
        switch command.body {
        case .answerApproval(let answer)?: "\(answer.chatID) \(answer.requestID) \(answer.decision)\(answer.choiceID.isEmpty ? "" : " \(answer.choiceID)")"
        case .retryChat(let retry)?: "retry \(retry.chatID)"
        case .answerTestItem(let answer)?: "\(answer.workspaceID) \(answer.itemID) \(answer.answer)"
        case .retryWorkspace(let retry)?: "retry \(retry.workspaceID)"
        default: nil
        }
    }
}

// MARK: - What assistive apps read

/// One element that assistive apps read, asked by name (SwiftUI's elements answer `NSAccessibility` without
/// declaring it).
@MainActor
private struct A2207Node {
    let object: AnyObject

    var children: [A2207Node] { ((object.accessibilityChildren?() ?? nil) ?? []).map { A2207Node(object: $0 as AnyObject) } }
    var id: String? { object.accessibilityIdentifier?() ?? nil }
    var label: String? { object.accessibilityLabel?() ?? nil }
    var enabled: Bool { object.isAccessibilityEnabled?() ?? false }
    func press() -> Bool { object.accessibilityPerformPress?() ?? false }
}

/// `body` on the elements under `root`, while the app is read as by VoiceOver (`AXEnhancedUserInterface`): only then
/// does SwiftUI make them. The app's own value is back after, at once.
@MainActor
private func a2207Reading<T>(_ root: NSView, _ body: ([A2207Node]) throws -> T) rethrows -> T {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    for _ in 0..<100 where (root.accessibilityChildren() ?? []).isEmpty {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        root.layoutSubtreeIfNeeded()
    }
    var nodes: [A2207Node] = []
    var queue = [A2207Node(object: root)]
    while !queue.isEmpty {
        let next = queue.removeFirst()
        nodes.append(next)
        queue += next.children
    }
    return try body(nodes)
}

/// The identifiers of the elements under `root`.
@MainActor
private func a2207Ids(_ root: NSView) -> Set<String> {
    a2207Reading(root) { Set($0.compactMap(\.id)) }
}

// MARK: - Each block from a sample

@MainActor @Test func a2207_eachBlockShowsWhatTheAppHolds() async throws {
    let box = A959States()
    let bench = try A2207Bench(box)
    let model = bench.model
    model.isFixture = true
    let usage = DashboardUsage.of(model)
    usage.show()
    bench.layout()

    // The top: the day and the time, "Since you looked" as the Classic Overview counts it, and the agents at work.
    #expect(model.title.hasPrefix("Thursday 12 November, 2:23"))
    let since = HomeOverviewData.since(model.events)
    #expect(since.done == 0 && since.needs == 5 && since.failed == 2)
    #expect(HomeOverviewData.atWork(model.state.running.count) == "1 agent at work")

    // Needs you: the page's lines, decide then test then do, one tag a kind, four rows then "N more".
    let entries = bench.entries
    #expect(entries.count == model.needsYouItems.count + bench.work.tests.count + bench.work.todos.count)
    let kinds = HomeOverviewData.kinds(entries)
    #expect(kinds.map(\.kind) == [.decide, .test, .todo])
    #expect(kinds.map(\.count) == [7, bench.work.tests.count, bench.work.todos.count])
    #expect(kinds.map { "\($0.count) \($0.kind.label.lowercased())" }.first == "7 decide")
    let shown = HomeOverviewData.shown(entries, all: false, rows: HomeOverviewMetrics.needRows, answering: [])
    #expect(shown.map(\.id) == Array(entries.prefix(4)).map(\.id))
    #expect(shown.compactMap { if case .agent(let item) = $0 { item.agent.id } else { nil } } == ["c-engine", "c-wait", "c-five", "c-ask"])
    // A request's row: the chat card's title on its Mac, the command whole.
    let ask = try bench.item("c-ask")
    let request = HomeOverviewData.request(try #require(ask.approval))
    #expect(request.title == "Run a command" && request.box == "swift test" && request.whole && request.isShort)
    #expect(HomeOverviewData.buttons(ask, request: request).map(\.title) == ["Allow", "Deny"])

    // Workspaces: the one touched last first; "Gone" (moved away) is not one; each with its stage as a tag, its next
    // step, how long ago, and what runs in it.
    let workspaces = HomeOverviewData.workspaces(hosts: bench.hosts.hosts, agents: model.state.all, ports: bench.work.source.ports)
    let ids = workspaces.map(\.workspaceID)
    #expect(Set(ids.prefix(2)) == ["w-beta", "w-move"], "both changed a minute ago")
    #expect(Array(ids.suffix(3)) == ["w-alpha", "w-gamma", "w-fail"])
    #expect(!ids.contains("w-gone"))
    func row(_ id: String) throws -> HomeWorkspace { try #require(workspaces.first { $0.workspaceID == id }) }
    #expect(HomeOverviewData.stage(try row("w-alpha")) == ("In review", .purple))
    #expect(HomeOverviewData.stage(try row("w-beta")) == ("Ready to merge", .purple))
    #expect(HomeOverviewData.stage(try row("w-move")) == ("Building", .blue))
    #expect(HomeOverviewData.stage(try row("w-gamma")) == ("Stuck", .red), "its last turn failed")
    #expect(HomeOverviewData.stage(try row("w-fail")) == ("Stuck", .red), "its setup failed")
    #expect(HomeOverviewData.next(try row("w-alpha")) == "next: you test Sign up with a new email")
    #expect(HomeOverviewData.ago(try row("w-alpha").touchedMs, nowMs: model.nowMs, timeZone: model.timeZone) == "2 min")
    #expect(try row("w-alpha").ports.map(\.port) == [4100])
    #expect(try row("w-alpha").mark == .needsYou)
    #expect(try row("w-fail").touchedMs == nil && HomeOverviewData.ago(nil, nowMs: model.nowMs, timeZone: model.timeZone).isEmpty)

    // Running: the ports by project, on how many Macs.
    let running = HomeOverviewData.running(workspaces)
    #expect(running.map(\.name) == ["App"])
    #expect(running.first?.workspaces.map(\.workspaceID) == ["w-alpha"])
    #expect(HomeOverviewData.macs(running) == "On 1 Mac")
    #expect(HomeOverviewData.portName(try #require(try row("w-alpha").ports.first)) == "next-server")

    // Limits: each account's 5-hour and week windows, its organization and plan; no dollars.
    let sections = usage.data.sections
    #expect(sections.map(\.title) == ["Claude account b", "Claude account a", "Claude account c"])
    #expect(sections.first?.meters.prefix(2).map(\.percent) == [21, 38])
    #expect(sections.first.map { HomeOverviewData.accountNote($0.account) } == "Personal, Max 20x")
    #expect(!usage.data.weekLine.contains("$"))

    // Drawn: every block is there, on its ground.
    bench.layout()
    let blocks = a2207Ids(bench.dashboard.view)
    for id in [HomeOverviewID.page, HomeOverviewID.top, HomeOverviewID.since, HomeOverviewID.needs, HomeOverviewID.workspaces, HomeOverviewID.running, HomeOverviewID.limits] {
        #expect(blocks.contains(id), "\(id)")
    }
    #expect(blocks.contains(HomeOverviewID.more), "seven decide and more: 'N more'")
    #expect(blocks.contains(HomeOverviewID.workspace(try row("w-alpha").id)))
    #expect(blocks.contains(HomeOverviewID.port("w-alpha", 4100)))
    #expect(blocks.contains(HomeOverviewID.account("b")))
    #expect(!blocks.contains("overview-mission"), "not the Classic page")
    let ink = try a2207Draw(bench, "sample")
    #expect(ink > 0.03 && ink < 0.6, "\(ink)")
}

@MainActor @Test func a2207_theEmptyStatesSayNothingNeedsYouNoWorkspaceAndNothingRuns() async throws {
    let box = A959States()
    let bench = try A2207Bench(box, hosts: { chips, _ in chips.map { WorkHost(chip: $0, work: WorkState()) } })
    let model = bench.model
    #expect(bench.entries.isEmpty)
    #expect(model.state.running.isEmpty)
    #expect(HomeOverviewData.workspaces(hosts: bench.hosts.hosts, agents: model.state.all, ports: bench.work.source.ports).isEmpty)
    bench.layout()
    let ids = a2207Ids(bench.dashboard.view)
    #expect(ids.contains(HomeOverviewID.needsEmpty))
    #expect(ids.contains(HomeOverviewID.workspacesEmpty))
    #expect(ids.contains(HomeOverviewID.runningEmpty))
    #expect(!ids.contains(HomeOverviewID.more) && !ids.contains(HomeOverviewID.allWorkspaces))
    #expect(HomeNeeds.empty == "Nothing needs you right now.")
    #expect(HomeWorkspaces.empty.hasPrefix("No workspace yet"))
    #expect(HomeRunning.empty == "Nothing runs on your Macs.")
    // With no app (and not the fixture), the limits say so and make nothing up.
    #expect(DashboardUsage.of(model).data.notConnected)
    #expect(try a2207Draw(bench, "empty") > 0.005)
}

// MARK: - The rules of a row that answers

@MainActor @Test func a2207_aRowSendsOnlyAfterItsDelayInViewThenExactlyWhatTheChatsCardSends() async throws {
    let box = A959States()
    let host = try await A929Host()
    let bench = try A2207Bench(box)
    bench.window.connect(host.connection)
    let model = bench.model
    let sends = a959CountSends(model)
    do {
        let ask = try bench.item("c-ask")
        let key = try #require(ask.frontKey)
        #expect(key == NeedsYouKey.request(ask.agent.hostID, "c-ask", "req-a"), "keyed by host, chat and request")
        try await bench.drawn(key)
        // Drawn, in view, but not yet for the delay: a click sends nothing, and says why.
        #expect(!model.needsYouArmed(key))
        #expect(!model.perform(try bench.button(ask, "Allow").action, for: ask))
        #expect(model.needsYou.refusal?.text == "Not sent: it just came in front. Read it, then click again.")
        box.advance(0.5)
        #expect(!model.perform(try bench.button(ask, "Allow").action, for: ask))
        #expect(sends.count == 0)
        // Past 0.8 s it takes the click: "Sending…" until the host answers.
        box.advance(0.35)
        #expect(model.needsYouArmed(key))
        #expect(model.perform(try bench.button(ask, "Allow").action, for: ask))
        #expect(model.needsYouAnswer(key).sending)
        #expect(!model.needsYouArmed(key), "its buttons are off while it sends")
        // The others of the first four rows, each with the button of its own card.
        let engine = try bench.item("c-engine")
        try await bench.armed(try #require(engine.frontKey), box)
        #expect(model.perform(try bench.button(engine, "Always").action, for: engine))
        let five = try bench.item("c-five")
        try await bench.armed(try #require(five.frontKey), box)
        #expect(model.perform(try bench.button(five, "Always allow").action, for: five))
        try await a35Until("the three answers") { await a2207Sent(host).count == 3 }
        #expect(await a2207Sent(host) == ["c-ask req-a allowOnce", "c-engine req-e allowAlways", "c-five req-5 allowSession c2"])
        // One whose chat the app does not hold has no button of an answer: no card is registered for it.
        let wait = try bench.item("c-wait")
        #expect(wait.frontKey == nil && !model.needsYou.shown.keys.contains { $0.contains("c-wait") })
        // The row answered stays in the list with "Sending…" while its request stays.
        let answering = Set(bench.entries.filter { if case .agent(let item) = $0, let key = item.frontKey { model.needsYouAnswer(key).sending } else { false } }.map(\.id))
        #expect(answering.count == 3)
        bench.layout()
        #expect(a2207Ids(bench.dashboard.view).contains(HomeOverviewID.button("sending")))
        _ = try a2207Draw(bench, "sending")
        // The host takes them: they leave the list, and the page's "Done today" says what was allowed.
        for chatID in ["c-ask", "c-engine", "c-five"] { a959Resolve(box, chatID) }
        model.refresh()
        #expect(!model.needsYouItems.contains { ["c-ask", "c-engine", "c-five"].contains($0.agent.id) })
        #expect(model.needsYouDone.map(\.how).sorted() == ["Allowed once", "Always allow", "Always allowed"])
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a2207_newWordsAMoveAndThePageComingForwardEachWaitTheDelayAgain() async throws {
    let box = A959States()
    let host = try await A929Host()
    let bench = try A2207Bench(box)
    bench.window.connect(host.connection)
    let model = bench.model
    let sends = a959CountSends(model)
    do {
        // New words under the same request: the row waits its delay again.
        let ask = try bench.item("c-ask")
        let key = try #require(ask.frontKey)
        try await bench.armed(key, box)
        box.states["c-ask"]?.approvals = [ChatApproval(itemID: "tool-req-a", request: a959Request("req-a", input: #"{"command":"rm -rf build"}"#))]
        model.refresh()
        let changed = try bench.item("c-ask")
        let words = try #require(changed.approval)
        #expect(HomeOverviewData.request(words).box == "rm -rf build")
        try await bench.until("the new words are drawn") { model.needsYou.shown[key]?.card == .approval(words) }
        #expect(!model.perform(try bench.button(changed, "Allow").action, for: changed))
        // The old words' button, clicked once the new ones are armed, sends nothing either: the words are compared.
        box.advance(1)
        #expect(!model.perform(try bench.button(ask, "Allow").action, for: ask))
        #expect(sends.count == 0)
        #expect(model.perform(try bench.button(changed, "Allow").action, for: changed))
        #expect(sends.count == 1)

        // A row that moves: an older wait joins the list above it.
        let five = try bench.item("c-five")
        let fiveKey = try #require(five.frontKey)
        try await bench.armed(fiveKey, box)
        try await bench.until("its place is known") { model.needsYou.places[fiveKey] != nil }
        let before = try #require(model.needsYou.places[fiveKey])
        let older = a959Chat("c-older", "w-alpha", minutesAgo: 30)
        box.states["c-older"] = a959Asking(older, said: "", [a959Request("req-o")])
        bench.change { $0[0].work.chats.append(older) }
        #expect(model.needsYouItems.first?.agent.id == "c-older")
        try await bench.until("the row moved") { (model.needsYou.places[fiveKey]?.y ?? before.y) > before.y + 0.5 }
        let moved = try bench.item("c-five")
        #expect(!model.perform(try bench.button(moved, "Always allow").action, for: moved))
        #expect(sends.count == 1)

        // The page comes forward (its tab, or Home): every row waits its delay anew.
        box.advance(1)
        #expect(model.needsYouArmed(fiveKey))
        model.cameForward()
        try await bench.until("the delay starts again") { !model.needsYouArmed(fiveKey) }
        #expect(!model.perform(try bench.button(moved, "Always allow").action, for: moved))
        box.advance(1)
        #expect(model.perform(try bench.button(moved, "Always allow").action, for: moved))
        #expect(sends.count == 2)
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a2207_moreOpensTheWholeListAndARowOfAWorkspaceThatMovesIsOffWithItsReason() async throws {
    let box = A959States()
    let host = try await A929Host()
    let bench = try A2207Bench(box, hosts: a959Hosts)
    bench.window.connect(host.connection)
    let model = bench.model
    let sends = a959CountSends(model)
    do {
        // Four rows, then "3 more"; the one of the workspace that moves is not drawn yet.
        let moving = try bench.item("c-move")
        let key = try #require(moving.frontKey)
        #expect(model.needsYou.shown[key] == nil)
        bench.layout()
        let more = a2207Reading(bench.dashboard.view) { nodes in nodes.first { $0.id == HomeOverviewID.more }?.press() ?? false }
        #expect(more)
        // Opened in place: every line has its row, and "N more" is gone.
        try await bench.drawn(key)
        let ids = a2207Ids(bench.dashboard.view)
        #expect(!ids.contains(HomeOverviewID.more))
        for entry in bench.entries { #expect(ids.contains(HomeOverviewID.need(entry.id)), "\(entry.id)") }
        // Its buttons are the chat card's, off, with the chat's reason under the row; a click sends nothing.
        box.advance(1)
        let request = HomeOverviewData.request(try #require(moving.approval))
        #expect(HomeOverviewData.buttons(moving, request: request).allSatisfy { !$0.isOn })
        #expect(moving.offReason == "Moving to Work Mac")
        #expect(!model.perform(try bench.button(moving, "Allow").action, for: moving))
        #expect(sends.count == 0)
        // "Open Needs you": the page.
        let open = a2207Reading(bench.dashboard.view) { nodes in nodes.first { $0.id == HomeOverviewID.openNeedsYou }?.press() ?? false }
        #expect(open)
        #expect(model.page == .needsYou)
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

/// One that asks on the first machine, and the one whose last turn failed (with "Retry") on the second.
@MainActor
func a2207Few(_ chips: [HostChip], _ box: A959States) -> [WorkHost] {
    var hosts = a959Hosts(chips, box)
    hosts[0].work.chats.removeAll { !["c-ask", "c-run"].contains($0.chatID) }
    return hosts
}

@MainActor @Test func a2207_aDoubleClickOnRetrySendsOneRetry() async throws {
    let box = A959States()
    let host = try await A929Host()
    let bench = try A2207Bench(box, hosts: a2207Few)
    bench.window.connect(host.connection)
    let model = bench.model
    let sends = a959CountSends(model)
    do {
        #expect(model.needsYouItems.map(\.agent.id) == ["c-ask", "c-fail"])
        let fail = try bench.item("c-fail")
        let key = try #require(fail.frontKey)
        try await bench.armed(key, box)
        let retry = try bench.button(fail, "Retry").action
        #expect(model.perform(retry, for: fail))
        #expect(!model.perform(retry, for: fail), "the second click of a double click")
        #expect(sends.count == 1)
        box.advance(NeedsYouModel.noticeHold + 0.01)
        #expect(model.perform(retry, for: try bench.item("c-fail")))
        try await a35Until("the two retries") { await a2207Sent(host) == ["retry c-fail", "retry c-fail"] }
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

/// Two Codex chats of one workspace whose requests share the ID "1:0".
@MainActor
func a2207Codex(_ chips: [HostChip], _ box: A959States) -> [WorkHost] {
    var work = WorkState()
    var project = BNProject()
    project.projectID = "p-app"
    project.name = "App"
    project.kind = .git
    work.projects = [project]
    work.workspaces = [a959Workspace("w-one", "One")]
    var x = a959Chat("c-x", "w-one", minutesAgo: 6)
    x.agent = "codex"
    var y = a959Chat("c-y", "w-one", minutesAgo: 3)
    y.agent = "codex"
    work.chats = [x, y]
    box.states = [
        "c-x": a959Asking(x, said: "", [a959Request("1:0", input: #"{"command":"ls x"}"#)]),
        "c-y": a959Asking(y, said: "", [a959Request("1:0", input: #"{"command":"ls y"}"#)]),
    ]
    return [WorkHost(chip: chips[0], work: work)]
}

@MainActor @Test func a2207_aCodexRequestIDThatTwoChatsShareAnswersOnlyItsChat() async throws {
    let box = A959States()
    let host = try await A929Host()
    let bench = try A2207Bench(box, hosts: a2207Codex)
    bench.window.connect(host.connection)
    let model = bench.model
    do {
        let x = try bench.item("c-x")
        let y = try bench.item("c-y")
        #expect(x.frontKey != y.frontKey)
        try await bench.armed(try #require(y.frontKey), box)
        try await bench.armed(try #require(x.frontKey), box)
        // The answer of one chat goes to that chat only.
        #expect(model.perform(try bench.button(x, "Allow").action, for: try bench.item("c-x")))
        try await a35Until("x's answer") { await a2207Sent(host).count == 1 }
        #expect(await a2207Sent(host) == ["c-x 1:0 allowOnce"])
        #expect(model.needsYouAnswer(try #require(x.frontKey)).sending)
        #expect(!model.needsYouAnswer(try #require(y.frontKey)).sending, "the same request ID of another chat is not sending")
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

/// A chat that asks to run two lines, one that asks to run a long script, and one whose input the host cut.
@MainActor
func a2207Whole(_ chips: [HostChip], _ box: A959States) -> [WorkHost] {
    var work = WorkState()
    var project = BNProject()
    project.projectID = "p-app"
    project.name = "App"
    project.kind = .git
    work.projects = [project]
    work.workspaces = [a959Workspace("w-one", "One")]
    let two = a959Chat("c-two", "w-one", minutesAgo: 6)
    let long = a959Chat("c-long", "w-one", minutesAgo: 5)
    let cut = a959Chat("c-cut", "w-one", minutesAgo: 4)
    work.chats = [two, long, cut]
    let script = (1...20).map { "echo step \($0)" }.joined(separator: "\\n")
    box.states = [
        "c-two": a959Asking(two, said: "", [a959Request("req-2", input: #"{"command":"make build\nmake deploy"}"#)]),
        "c-long": a959Asking(long, said: "", [a959Request("req-l", input: "{\"command\":\"\(script)\"}")]),
        "c-cut": a959Asking(cut, said: "", [a959Request("req-c", input: #"{"cut":true}"#, cut: true)]),
    ]
    return [WorkHost(chip: chips[0], work: work)]
}

@MainActor @Test func a2207_aRequestIsShownWholeAndOneTheRowCannotShowWholeOffersThePageInsteadOfAllow() async throws {
    let box = A959States()
    let host = try await A929Host()
    let bench = try A2207Bench(box, hosts: a2207Whole)
    bench.window.connect(host.connection)
    let model = bench.model
    let sends = a959CountSends(model)
    do {
        // Two lines: both are shown, and the row's buttons are the chat card's.
        let two = try bench.item("c-two")
        let request = HomeOverviewData.request(try #require(two.approval))
        #expect(request.box == "make build\nmake deploy" && request.whole && !request.isShort)
        #expect(HomeOverviewData.buttons(two, request: request).map(\.title) == ["Allow", "Deny"])
        let key = try #require(two.frontKey)
        try await bench.armed(key, box)
        // A change in its second line after it was drawn: the click sends nothing.
        box.states["c-two"]?.approvals = [ChatApproval(itemID: "tool-req-2", request: a959Request("req-2", input: #"{"command":"make build\nrm -rf /"}"#))]
        #expect(!model.perform(try bench.button(two, "Allow").action, for: two))
        #expect(sends.count == 0)

        // Too long for a row: no "allow" here; "Deny" stays, and "Open" shows it whole on the page.
        let long = try bench.item("c-long")
        let longRequest = HomeOverviewData.request(try #require(long.approval))
        #expect(!longRequest.whole)
        #expect(NeedsYouItem.drawsWhole(try #require(long.approval)), "the page draws it whole")
        #expect(HomeOverviewData.buttons(long, request: longRequest).map(\.title) == ["Deny"])
        // The host cut it: no "allow" either.
        let cut = try bench.item("c-cut")
        let cutRequest = HomeOverviewData.request(try #require(cut.approval))
        #expect(!cutRequest.whole)
        #expect(!HomeOverviewData.buttons(cut, request: cutRequest).contains { $0.look != .plain })

        // "Open" of the long one: the page "Needs you", with it in front.
        bench.layout()
        let pressed = a2207Reading(bench.dashboard.view) { nodes in
            nodes.first { $0.id == HomeOverviewID.button("\(long.id).open") }?.press() ?? false
        }
        #expect(pressed)
        #expect(model.page == .needsYou)
        #expect(model.needsYouFront?.agent.id == "c-long")
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

/// One workspace with a test item to do on its page, and one whose setup failed; no agent waits.
@MainActor
func a2207Own(_ chips: [HostChip], _ box: A959States) -> [WorkHost] {
    var work = WorkState()
    var project = BNProject()
    project.projectID = "p-app"
    project.name = "App"
    project.kind = .git
    work.projects = [project]
    var alpha = a959Workspace("w-alpha", "Alpha")
    alpha.createdMs = 1
    var failing = a959Workspace("w-fail", "Failing", state: .failed)
    failing.step = .shared
    failing.error.message = "git tracks data/cache"
    failing.createdMs = 2
    work.workspaces = [alpha, failing]
    work.progress = [
        "w-alpha": a1712Progress(
            "w-alpha", .inReview, .you, next: "next: you test Sign up with a new email", tests: [a1712Item("signup", "Sign up with a new email", url: "/signup")])
    ]
    box.states = [:]
    return [WorkHost(chip: chips[0], work: work)]
}

@MainActor @Test func a2207_aTestAndASetupAreAnsweredInTheirRowAfterTheDelayAndStayWithSendingUntilTheHostAnswers() async throws {
    let box = A959States()
    let host = try await A929Host()
    let bench = try A2207Bench(box, connection: host.connection, hosts: a2207Own)
    let model = bench.model
    let work = bench.work
    do {
        let test = try #require(work.tests.first)
        let todo = try #require(work.todos.first)
        #expect(bench.entries.map(\.id) == [test.id, todo.id])
        // Before the delay: nothing is sent, and the row says why.
        try await bench.drawn(test.id)
        #expect(!work.answer(test, .works))
        #expect(model.needsYou.refusal?.text == NeedsYouWork.notYet)
        box.advance(1)
        // Past it: "Works" goes; the host holds its answer, and the row stays with "Sending…".
        await host.host.hold { if case .answerTestItem? = $0.body { true } else { false } }
        #expect(work.answer(try #require(work.tests.first), .works))
        try await a35Until("the host got the answer") { await a2207Sent(host) == ["w-alpha signup works"] }
        #expect(work.sending[test.id] != nil)
        #expect(!work.answer(test, .works), "a second click sends nothing more")
        // The host takes it from its list before it answers: the row stays where it was, kept in the short list.
        bench.change { hosts in
            hosts[0].work.progress["w-alpha"]?.tests[0].answer = .works
            hosts[0].work.progress["w-alpha"]?.updatedMs += 1000
        }
        #expect(bench.entries.first?.id == test.id)
        #expect(HomeOverviewData.shown(bench.entries, all: false, rows: 0, answering: [test.id]).map(\.id) == [test.id])
        bench.layout()
        #expect(a2207Ids(bench.dashboard.view).contains(HomeOverviewID.button("sending")))
        await host.host.release()
        try await a35Until("the answer is done") { work.sending.isEmpty }
        #expect(!bench.entries.contains { $0.id == test.id })
        #expect(work.doneToday.map(\.how) == ["Works"])

        // "Try again" of the setup that failed: `retry_workspace`, after its delay.
        try await bench.drawn(todo.id)
        #expect(!work.retry(todo))
        box.advance(1)
        #expect(work.retry(try #require(work.todos.first)))
        try await a35Until("the retry") { await a2207Sent(host).last == "retry w-fail" }
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - Classic and Notion

@MainActor @Test func a2207_theClassicLayoutKeepsTheOldOverviewAndAChangeOfTheLayoutDrawsTheOtherAtOnce() throws {
    let app = AppearanceSettings.current
    let settings = AppearanceSettings(defaults: MemoryDefaults())
    AppearanceSettings.current = settings
    defer { AppearanceSettings.current = app }
    let box = A959States()
    // The page reads the app's setting.
    let bench = try A2207Bench(box, pinned: false)
    let model = bench.model
    #expect(model.layout() == .classic)
    bench.layout()
    let classic = a2207Ids(bench.dashboard.view)
    #expect(classic.contains(DashboardOverviewID.mission) && classic.contains(DashboardOverviewID.timeline))
    #expect(!classic.contains(HomeOverviewID.page))
    // The setting changes: the model says so at once, and the page draws the other layout.
    var changes = 0
    let watch = model.objectWillChange.sink { changes += 1 }
    settings.layout = .notion
    #expect(changes >= 1)
    #expect(model.layout() == .notion)
    bench.layout()
    let notion = a2207Ids(bench.dashboard.view)
    #expect(notion.contains(HomeOverviewID.page) && !notion.contains(DashboardOverviewID.mission))
    settings.layout = .classic
    bench.layout()
    #expect(a2207Ids(bench.dashboard.view).contains(DashboardOverviewID.mission))
    watch.cancel()
}

/// The notice of a layout goes to every window. Only a page whose own layout changed starts a new visit.
@MainActor @Test func a2207_aLayoutThatChangesElsewhereKeepsTheVisitOfThisPage() throws {
    let model = try A2207Bench(A959States()).model
    let layout = Shared(PageLayout.notion)
    model.layout = { layout.value }
    let elsewhere = AppearanceSettings(defaults: MemoryDefaults())
    let visit = model.overviewVisit
    elsewhere.layout = .notion
    #expect(model.overviewVisit == visit)
    layout.value = .classic
    elsewhere.layout = .classic
    #expect(model.overviewVisit != visit)
}

/// Catches what a view asks of its window about Home, behind the window's controller.
@MainActor
final class A2207HomeCatcher: NSResponder {
    var asked: [String] = []

    @objc func leaveHome(_ sender: Any?) {
        asked.append("leaveHome")
    }
}

@MainActor @Test func a2207_aWorkspaceOpensItselfAfterLeavingHomeAndAllOpensTheSidebar() throws {
    let box = A959States()
    let bench = try A2207Bench(box)
    let model = bench.model
    bench.layout()
    // What the page asks of the window goes up its responder chain: a catcher behind the window's controller hears
    // it, unless the controller answers it itself (card A2206).
    let owner = try #require(model.owner)
    let catcher = A2207HomeCatcher()
    let next = owner.nextResponder
    owner.nextResponder = catcher
    defer { owner.nextResponder = next }
    let alpha = NeedsYouStageRow.key(try #require(model.state.leads.first { $0.workspaceID == "w-alpha" }?.hostID), "w-alpha")
    // A click on a workspace: through the store of "Needs you", its first chat, as the page's stages open it.
    let pressed = a2207Reading(bench.dashboard.view) { nodes in
        nodes.first { $0.id == HomeOverviewID.workspace(alpha) }?.press() ?? false
    }
    #expect(pressed)
    bench.layout()
    #expect(catcher.asked == ["leaveHome"] || owner.responds(to: #selector(HomeActions.leaveHome(_:))))
    #expect(bench.window.work.selected?.workspace.workspaceID == "w-alpha")
    // "All N" brings the Sidebar's list forward.
    bench.window.view.change { $0.close(DockWorkShell.panelID) }
    #expect(bench.window.view.model.group(holding: DockWorkShell.panelID) == nil)
    let all = a2207Reading(bench.dashboard.view) { nodes in
        nodes.first { $0.id == HomeOverviewID.allWorkspaces }?.press() ?? false
    }
    #expect(all)
    #expect(bench.window.view.model.group(holding: DockWorkShell.panelID) != nil)
}

// MARK: - The words and the short list

@MainActor @Test func a2207_theWordsOfTimeTheStagesAndTheShortList() {
    let utc = TimeZone(identifier: "UTC") ?? .gmt
    let now = a959NowMs
    #expect(HomeOverviewData.ago(now - 20_000, nowMs: now, timeZone: utc) == "now")
    #expect(HomeOverviewData.ago(now - 4 * 60_000, nowMs: now, timeZone: utc) == "4 min")
    #expect(HomeOverviewData.ago(now - 125 * 60_000, nowMs: now, timeZone: utc) == "2 h")
    // Thursday 12 November: two days ago is Tuesday; ten days ago is the 2nd.
    #expect(HomeOverviewData.ago(now - 2 * 86_400_000, nowMs: now, timeZone: utc) == "Tue")
    #expect(HomeOverviewData.ago(now - 10 * 86_400_000, nowMs: now, timeZone: utc) == "2 Nov")
    #expect(HomeOverviewData.atWork(1) == "1 agent at work" && HomeOverviewData.atWork(6) == "6 agents at work")

    func workspace(_ stage: BNWorkspaceStage?, _ waits: BNWaitsOn = .unspecified, mark: AgentDot = .idle) -> HomeWorkspace {
        let progress = stage.map { a1712Progress("w", $0, waits, next: "") }
        return HomeWorkspace(
            hostID: "h", hostName: "Home Mac", workspaceID: "w", name: "W", projectID: "", project: "", touchedMs: nil, progress: progress, mark: mark,
            ports: [])
    }
    #expect(HomeOverviewData.stage(workspace(.merged)) == ("Merged", .green))
    #expect(HomeOverviewData.stage(workspace(.inReview, .you, mark: .needsYou)) == ("In review", .purple))
    #expect(HomeOverviewData.stage(workspace(.building, .you)) == ("Waits on you", .orange))
    #expect(HomeOverviewData.stage(workspace(nil, mark: .needsYou)) == ("Waits on you", .orange))
    #expect(HomeOverviewData.stage(workspace(.building, .stopped)) == ("Stuck", .red))
    #expect(HomeOverviewData.stage(workspace(.building, .working)) == ("Building", .blue))
    #expect(HomeOverviewData.stage(workspace(.idea, .idle)) == ("Idea", .default))
    #expect(HomeOverviewData.stage(workspace(.readyForPr, .idle)) == ("Ready for PR", .default))
    #expect(HomeOverviewData.stage(workspace(nil)) == ("In progress", .default))
    #expect(HomeOverviewData.next(workspace(nil)).isEmpty)
    #expect(HomeOverviewData.next(workspace(.merged)) == "nothing left")

    // A workspace's mark: a failed setup is an error, one being made or moved works, else its chats' dot.
    var made = BNWorkspace()
    made.state = .creating
    #expect(HomeOverviewData.mark(of: made, dots: []) == .working)
    made.state = .failed
    #expect(HomeOverviewData.mark(of: made, dots: [.working]) == .error)
    made.state = .ready
    #expect(HomeOverviewData.mark(of: made, dots: [.unread, .needsYou]) == .needsYou)

    // The meters: red from 80, orange from 60.
    #expect(HomeOverviewData.meterTone(80) == .red && HomeOverviewData.meterTone(60) == .orange && HomeOverviewData.meterTone(59) == nil)
    #expect(HomeOverviewData.accountNote(UsageAccount(name: "c", organization: "Spare", plan: "")) == "Spare")
    #expect(HomeOverviewData.macs([HomeRunningProject(name: "A", workspaces: [workspace(nil)])]) == "On 1 Mac")
}

// MARK: - Pictures

/// The fixture's Dashboard on the Overview (`BastionApp --fixture --theme notion --dashboard overview`), in a window
/// that is never shown, at `size`, its rows past their delay; then with nothing in it. Into
/// `/tmp/a2207-shots/notion-<width>-<state>.png`.
@MainActor
private func a2207Pictures(size: NSSize) async throws -> [String: Data] {
    let suite = "bastion.test.a2207.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let style = StyleModel(defaults: defaults)
    // The Notion theme sets the app's layout: in settings of the test's own, the app's back at once.
    let app = AppearanceSettings.current
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    style.select("notion")
    AppearanceSettings.current = app
    let dock = try Fixture.dockWindow(style: style)
    dock.window?.setContentSize(size)
    dock.showDashboardSample("overview")
    let model = try #require(dock.dashboard?.model)
    model.layout = { .notion }
    model.objectWillChange.send()
    // The delays' clock, which the picture moves past them.
    let clock = A959States()
    model.needsYou.uptime = { clock.uptime }
    let content = try #require(dock.window?.contentView)
    let ask = try #require(model.needsYouItems.first { $0.approval != nil })
    let key = try #require(ask.frontKey)
    try await waitUntil("the request's row is in view: seen \(String(describing: model.needsYou.seen[key])) viewport \(model.needsYou.viewport) shown \(model.needsYou.shown.keys.sorted())", seconds: 30) {
        content.layoutSubtreeIfNeeded()
        return model.needsYou.inView.contains(key)
    }
    clock.uptime += 1
    model.objectWillChange.send()
    var out: [String: Data] = [:]
    func shot(_ state: String) async throws {
        content.layoutSubtreeIfNeeded()
        await Task.yield()
        content.layoutSubtreeIfNeeded()
        let png = try Snapshotter.png(of: content, size: size)
        try png.write(to: URL(fileURLWithPath: "/tmp/a2207-shots/notion-\(Int(size.width))-\(state).png"))
        out[state] = png
    }
    try FileManager.default.createDirectory(at: URL(fileURLWithPath: "/tmp/a2207-shots"), withIntermediateDirectories: true)
    #expect(model.needsYouArmed(key))
    try await shot("sample")
    model.read = { DashboardState() }
    NeedsYouWork.register(NeedsYouWork(model: model, source: NeedsYouWorkSource(hosts: { [] }, run: { _, _ in nil })), for: model)
    model.refresh()
    try await shot("empty")
    return out
}

@MainActor @Test func a2207_picturesOfTheOverviewInTheNotionThemeAt1600And1000() async throws {
    for size in [NSSize(width: 1600, height: 1000), NSSize(width: 1000, height: 1000)] {
        let pictures = try await a2207Pictures(size: size)
        #expect(pictures.keys.sorted() == ["empty", "sample"], "\(size.width)")
        #expect(Set(pictures.values).count == 2, "\(size.width)")
    }
}
