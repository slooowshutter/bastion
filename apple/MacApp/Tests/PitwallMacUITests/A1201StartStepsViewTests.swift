import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A1201 (CONTRACTS-12.md 8.11): the steps of a start in the
// list of a chat, their open state in the app's settings, the cause and its
// button, the folded line, the notice of a login that expired with its
// button, and the signpost of the first row. No window comes on the screen.

/// A sample state of `StartStepsSamples` whose start has an ID of its own:
/// the list keeps when each step began by start (`StartStepsContainer`).
private func sample(_ name: String, startID: String) throws -> ChatState {
    var state = try #require(StartStepsSamples.state(name))
    state.startSteps?.startID = startID
    for index in state.entries.indices {
        guard case .start(var steps) = state.entries[index].body else { continue }
        steps.startID = startID
        state.entries[index].body = .start(steps)
        state.entries[index].id = "start-\(startID)"
    }
    return state
}

/// The fixture's window with the chat in front, "Tie-break rule", in `state`,
/// its list and its controller reading `settings`.
@MainActor
private func fixture(_ state: ChatState, settings: ChatSettings) throws -> (window: FixtureDock, slot: ChatPaneSlot) {
    let window = try FixtureDock.chat()
    let chatID = Fixture.chatIDs[0]
    let samples = window.chat.sampleState
    window.chat.sampleState = { $0 == chatID ? state : samples($0) }
    window.chat.chatSettings = settings
    let slot = try #require(window.chat.slots[chatID])
    slot.pane.list.settings = settings
    slot.rowsAreStale = true
    window.chat.renderPane(slot)
    window.root.layoutSubtreeIfNeeded()
    return (window, slot)
}

@MainActor
private func control(_ root: NSView, _ id: String) throws -> NSControl {
    try #require(find(root, id) as? NSControl, "no control \(id)")
}

@MainActor
private func container(in root: NSView) -> StartStepsContainer? {
    if let found = root as? StartStepsContainer { return found }
    for child in root.subviews {
        if let found = container(in: child) { return found }
    }
    return nil
}

// MARK: - The head

@MainActor @Test func a1201_theHeadShowsTheStepThatRunsAndItsTimeCounts() throws {
    let start = Date(timeIntervalSince1970: 1_794_493_400)
    var now = start
    StartStepsContainer.now = { now }
    defer { StartStepsContainer.now = { Date() } }
    let state = try sample("collapsed", startID: "a1201-head")
    let list = ChatListView()
    list.settings = ChatSettings(defaults: MemoryDefaults())
    _ = host(list, size: Theme.Metric.referenceSize)
    list.setRows(chatRows(state), hasOlder: false)
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    let index = try #require(list.tableView.numberOfRows > 0 ? list.tableView.numberOfRows - 1 : nil)
    let cell = try #require(list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true))

    let key = "start-a1201-head"
    let head = try control(cell, StartStepsID.head(key))
    #expect(shownText(head) == "Connecting MCP servers · 12 s")
    let title = try #require(find(cell, StartStepsID.headTitle(key)) as? NSTextField)
    let line = title.attributedStringValue
    #expect(close(line.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, Theme.Color.blue), "the step that runs is in the accent color")
    #expect(close(line.attribute(.foregroundColor, at: line.length - 1, effectiveRange: nil) as? NSColor, Theme.Color.soft), "its time is not")
    #expect(find(cell, StartStepsID.step(key, "mcp")) == nil, "closed at first")

    // The time counts on, a tenth at a time.
    now = start.addingTimeInterval(3.4)
    try #require(container(in: cell)).tick()
    #expect(title.stringValue == "Connecting MCP servers · 16 s")

    // A new event of the same step: its view is made again, its time goes on.
    var later = state
    later.startStepsTsMs += 2_000
    list.setRows(chatRows(later), hasOlder: false)
    list.applyPending()
    let again = try #require(list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true))
    #expect((find(again, StartStepsID.headTitle(key)) as? NSTextField)?.stringValue == "Connecting MCP servers · 16 s")
}

@MainActor @Test func a1201_theOpenStateIsKeptInTheAppSettings() throws {
    let defaults = MemoryDefaults()
    let settings = ChatSettings(defaults: defaults)
    #expect(!settings.opensStartSteps, "closed at first")
    let (window, _) = try fixture(try sample("collapsed", startID: "a1201-open"), settings: settings)
    let key = "start-a1201-open"
    #expect(find(window.root, StartStepsID.step(key, "mcp")) == nil)

    try control(window.root, StartStepsID.head(key)).performClick(nil)
    window.root.layoutSubtreeIfNeeded()
    #expect(settings.opensStartSteps && defaults.object(forKey: ChatSettings.startStepsKey) as? Bool == true)
    let steps = ["prepare", "spawn", "hooks", "checkpoint", "mcp", "first_reply"].compactMap { find(window.root, StartStepsID.step(key, $0)) }
    #expect(steps.count == 6, "the six steps show")
    #expect(shownText(steps[1]) == "Start Claude\n2.1.322\n0.3 s" && shownText(steps[2]) == "Startup hooks\n5/5\n32 s")
    #expect(shownText(steps[4]) == "MCP servers\n2 connected · 34 need sign-in · 9 failed · 7 connecting\n12 s")
    #expect(close((find(steps[2], StartStepsID.time(key, "hooks")) as? NSTextField)?.textColor, Theme.Color.blue), "the slowest time past 2 s")
    #expect(close((find(steps[0], StartStepsID.time(key, "prepare")) as? NSTextField)?.textColor, Theme.Color.mute))
    // Open, the head is the whole start, quiet: the step that runs has the accent below it.
    let head = try #require(find(window.root, StartStepsID.headTitle(key)) as? NSTextField)
    // The working row's own text: the agent's name in the host's registry ("Starting Claude Code").
    let agent = AgentChoices.name(of: try sample("collapsed", startID: "a1201-open").chat.agent, in: window.chat.agents(onHost: Fixture.workHostID))
    #expect(head.stringValue == "Starting \(agent) · 45 s", "32.63 s to the MCP servers, then 12.3 s")
    #expect(close(head.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, Theme.Color.soft))
    let mcpLabel = try #require(steps[4].subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "MCP servers" })
    #expect(close(mcpLabel.textColor, Theme.Color.blue), "the step that runs is in the accent color")

    // The next start shows them open: the setting is saved.
    #expect(ChatSettings(defaults: defaults).opensStartSteps)
    let (next, _) = try fixture(try sample("collapsed", startID: "a1201-next"), settings: ChatSettings(defaults: defaults))
    #expect(find(next.root, StartStepsID.step("start-a1201-next", "mcp")) != nil)

    // Closed again.
    try control(window.root, StartStepsID.head(key)).performClick(nil)
    window.root.layoutSubtreeIfNeeded()
    #expect(!settings.opensStartSteps && find(window.root, StartStepsID.step(key, "mcp")) == nil)
    #expect(defaults.object(forKey: ChatSettings.startStepsKey) as? Bool == false)
}

// MARK: - The folded line

@MainActor @Test func a1201_theFoldedLineOpensOnAClickWithItsGroupsOfServers() throws {
    let settings = ChatSettings(defaults: MemoryDefaults())
    let (window, _) = try fixture(try sample("cause", startID: "a1201-line"), settings: settings)
    let key = "start-a1201-line"
    let head = try control(window.root, StartStepsID.head(key))
    #expect(shownText(head) == "Started in 38 s · slowest: MCP servers 31 s")
    #expect(find(window.root, StartStepsID.step(key, "mcp")) == nil, "folded")

    head.performClick(nil)
    window.root.layoutSubtreeIfNeeded()
    let mcp = try #require(find(window.root, StartStepsID.step(key, "mcp")))
    #expect(shownText(mcp) == "MCP servers\n2 connected · 34 need sign-in · 16 failed\n31 s")
    #expect(!settings.opensStartSteps, "a folded line opens alone: the setting is for the start that runs")

    // The failed and the needs-sign-in servers are closed at first, the connected ones open.
    func shown(_ name: String) -> Bool { shownText(window.root).split(separator: "\n").contains { $0 == name } }
    // A server of a plugin shows its own name, the plugin in its detail (the lead, 7c02ea06); Bastion's own server
    // and a connector of claude.ai their names as the Agents page shows them (A1206).
    #expect(shown("Bastion") && !shown("Notion") && !shown("gmail"))
    #expect(shownText(try control(window.root, StartStepsID.group(key, "failed"))) == "Failed\n16")
    try control(window.root, StartStepsID.group(key, "failed")).performClick(nil)
    window.root.layoutSubtreeIfNeeded()
    #expect(shown("gmail") && shown("sales · ETIMEDOUT") && !shown("Notion"))
    #expect(shownText(try control(window.root, StartStepsID.showAll(key))) == "Show all 52")
    try control(window.root, StartStepsID.showAll(key)).performClick(nil)
    window.root.layoutSubtreeIfNeeded()
    #expect(shown("Notion") && find(window.root, StartStepsID.showAll(key)) == nil, "every group is open")

    // Folded again by a click.
    try control(window.root, StartStepsID.head(key)).performClick(nil)
    window.root.layoutSubtreeIfNeeded()
    #expect(find(window.root, StartStepsID.step(key, "mcp")) == nil)
}

@MainActor @Test func a1201_theFoldedLineOfSlowHooksNamesTheHookWithNoButton() throws {
    let (window, _) = try fixture(try sample("finished", startID: "a1201-hooks"), settings: ChatSettings(defaults: MemoryDefaults()))
    let key = "start-a1201-hooks"
    let title = try #require(find(window.root, StartStepsID.headTitle(key)) as? NSTextField)
    #expect(title.stringValue == "Started in 52 s · slowest: startup hooks 32 s")
    let line = title.attributedStringValue
    #expect(close(line.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, Theme.Color.soft))
    #expect(close(line.attribute(.foregroundColor, at: line.length - 1, effectiveRange: nil) as? NSColor, Theme.Color.blue), "the slowest time past 2 s")
    #expect((find(window.root, StartStepsID.cause(key)) as? NSTextField)?.stringValue == "The startup hook stripe took 31 s")
    #expect(find(window.root, StartStepsID.servers(key)) == nil, "no button: Bastion cannot make a hook faster")
}

// MARK: - The failed start

@MainActor @Test func a1201_aFailedStartIsRedWithNoAccent() throws {
    let settings = ChatSettings(defaults: MemoryDefaults())
    let (window, _) = try fixture(try sample("auth-error", startID: "a1201-red"), settings: settings)
    let key = "start-a1201-red"
    try control(window.root, StartStepsID.head(key)).performClick(nil)
    window.root.layoutSubtreeIfNeeded()
    let title = try #require(find(window.root, StartStepsID.headTitle(key)) as? NSTextField)
    #expect(close(title.textColor, Theme.Color.del))
    let reply = try #require(find(window.root, StartStepsID.step(key, "first_reply")))
    #expect(close(reply.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "First reply" }?.textColor, Theme.Color.del))
    for id in ["prepare", "spawn", "hooks", "checkpoint", "mcp", "first_reply"] {
        #expect(close((find(window.root, StartStepsID.time(key, id)) as? NSTextField)?.textColor, Theme.Color.mute), "\(id): no accent in a failed start")
    }
}

// MARK: - The cause

@MainActor @Test func a1201_theCauseLineAndItsButtonOpenTheAgentsPageOfTheHost() throws {
    let (window, _) = try fixture(try sample("cause", startID: "a1201-cause"), settings: ChatSettings(defaults: MemoryDefaults()))
    let key = "start-a1201-cause"
    #expect((find(window.root, StartStepsID.cause(key)) as? NSTextField)?.stringValue == "50 MCP servers did not connect (34 need sign-in, 16 failed)")
    let button = try control(window.root, StartStepsID.servers(key))
    #expect(shownText(button) == "MCP servers…")

    var servers: [String] = []
    window.chat.openServers = { servers.append($0) }
    button.performClick(nil)
    #expect(servers == [Fixture.workHostID], "the servers of the host of the chat, as the host's menu opens them")

    // With no app around it, the Agents page of Settings for that host.
    var pages: [String] = []
    window.chat.openServers = nil
    window.chat.part5.openAgentsPage = { pages.append($0) }
    try control(window.root, StartStepsID.servers(key)).performClick(nil)
    #expect(pages == [Fixture.workHostID] && window.chat.part5.agentsHost == Fixture.workHostID)
}

// MARK: - The login that expired

@MainActor @Test func a1201_theLoginNoticeIsRedAndItsButtonLogsIn() async throws {
    try await withA35(answer: { command in
        guard case .openAgentLogin(let open)? = command.body else { return nil }
        var terminal = PWTerminalInfo()
        terminal.terminalID = "term-\(open.agentID)"
        return .terminal(terminal)
    }) { bench in
        let state = try sample("auth-error", startID: "a1201-login")
        let chatID = Fixture.chatIDs[0]
        let samples = bench.chat.sampleState
        bench.chat.sampleState = { $0 == chatID ? state : samples($0) }
        var terminals: [String] = []
        bench.chat.showTerminal = { _, terminal in terminals.append(terminal) }
        let slot = try #require(bench.chat.slots[chatID])
        slot.rowsAreStale = true
        bench.chat.renderPane(slot)
        bench.layout()

        #expect(shownText(try control(bench.root, StartStepsID.head("start-a1201-login"))) == "Start failed · First reply")
        let notice = try #require(chatRows(state).compactMap { if case .notice(let row) = $0 { row } else { nil } }.first)
        let text = try #require(find(bench.root, ChatListID.noticeText(notice.id)) as? NSTextView)
        #expect(text.string == "Claude is not logged in on Home Mac for account a. Log in again.")
        let color = text.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        #expect(close(color, Theme.Color.del), "an error is red")
        let logIn = try control(bench.root, ChatListID.noticeButton(notice.id, 0))
        #expect(shownText(logIn) == "Log in…" && find(bench.root, ChatListID.noticeButton(notice.id, 1)) == nil)

        // The log in of the Agents page: `open_agent_login` for the agent and the account of the chat, then its terminal.
        logIn.performClick(nil)
        try await a35Until("the host got open_agent_login") { await !bench.commands { if case .openAgentLogin(let open) = $0 { open } else { nil } }.isEmpty }
        let open = await bench.commands { if case .openAgentLogin(let open) = $0 { open } else { nil } }
        #expect(open.map(\.agentID) == ["claude"] && open.map(\.account) == ["a"])
        try await a35Until("the terminal shows") { terminals == ["term-claude"] }
        #expect(bench.chat.loginLine(ofTerminal: "term-claude") != nil, "the line of 18.5 is above it")
    }
}

// MARK: - The signposts

@MainActor @Test func a1201_theFirstRowOfTheReplyEndsTheSignpostFirstRow() throws {
    let window = try FixtureDock.chat()
    let chat = window.chat
    var marks = ChatSignposts.begin(chatID: "chat-tie-rule")
    marks.endSend()
    chat.signposts["p1"] = marks
    // The message and the steps of the start: no reply yet.
    chat.rowsDrawn(chatRows(StartStepsSamples.connecting()), chatID: "chat-tie-rule")
    chat.rowsDrawn(chatRows(StartStepsSamples.finished()), chatID: "another-chat")
    #expect(chat.signposts["p1"]?.firstRow != nil)
    // The folded line, then the answer: its first row ends the interval.
    chat.rowsDrawn(chatRows(StartStepsSamples.finished()), chatID: "chat-tie-rule")
    #expect(chat.signposts["p1"] == nil)
}

// MARK: - Times of a bad host

/// Every time of `steps` set to `value`: the start, each step's offset and
/// duration, each child's duration, the total.
private func everyTime(_ steps: inout PWStartSteps, _ value: UInt64) {
    steps.startedMs = value
    if steps.done { steps.totalMs = value }
    for index in steps.steps.indices {
        steps.steps[index].offsetMs = value
        if steps.steps[index].hasDurationMs || steps.done { steps.steps[index].durationMs = value }
        for child in steps.steps[index].children.indices { steps.steps[index].children[child].durationMs = value }
    }
}

/// The list of `state`, its steps open, every cell made and every clock ticked once.
@MainActor
private func drawn(_ state: ChatState, opens: Bool, expanded: Set<String> = []) throws -> (NSWindow, ChatListView) {
    let settings = ChatSettings(defaults: MemoryDefaults())
    settings.setOpensStartSteps(opens)
    let list = ChatListView()
    list.settings = settings
    list.expanded = expanded
    let window = host(list, size: NSSize(width: 760, height: 2_400))
    list.setRows(chatRows(state), hasOlder: false)
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    for index in 0..<list.tableView.numberOfRows {
        if let cell = list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true) { container(in: cell)?.tick() }
    }
    return (window, list)
}

@MainActor @Test func a1201_aStartWithTimesAtTheEndOfUInt64IsDrawn() throws {
    for (place, huge) in [UInt64.max, UInt64.max - 1].enumerated() {
        // The start that runs, every time at the end, its steps closed then open.
        let liveID = "a1201-huge-live-\(place)"
        var state = try sample("collapsed", startID: liveID)
        var live = try #require(state.startSteps)
        everyTime(&live, huge)
        state.startSteps = live
        state.startStepsTsMs = huge
        for opens in [false, true] {
            let (window, list) = try drawn(state, opens: opens)
            let title = try #require(find(list, StartStepsID.headTitle("start-\(liveID)")) as? NSTextField)
            #expect(title.stringValue.hasPrefix(opens ? "Starting \(AgentKinds.claude.name) · " : "Connecting MCP servers · "))
            withExtendedLifetime(window) {}
        }

        // A host clock far past the start: the time of the step that runs stops at 24 hours.
        let farID = "a1201-huge-far-\(place)"
        var far = try sample("collapsed", startID: farID)
        var steps = try #require(far.startSteps)
        steps.startedMs = 0
        for index in steps.steps.indices { steps.steps[index].offsetMs = 0 }
        far.startSteps = steps
        far.startStepsTsMs = huge
        let (farWindow, farList) = try drawn(far, opens: false)
        #expect((find(farList, StartStepsID.headTitle("start-\(farID)")) as? NSTextField)?.stringValue == "Connecting MCP servers · 86400 s")
        withExtendedLifetime(farWindow) {}

        // The folded line of a stored event, closed and open with every group of servers.
        let doneID = "a1201-huge-done-\(place)"
        var done = try sample("cause", startID: doneID)
        for index in done.entries.indices {
            guard case .start(var stored) = done.entries[index].body else { continue }
            everyTime(&stored, huge)
            done.entries[index].body = .start(stored)
        }
        let key = "start-\(doneID)"
        for expanded in [Set<String>(), [key, "\(key)#mcp.failed", "\(key)#mcp.needs_auth"]] {
            let (window, list) = try drawn(done, opens: false, expanded: expanded)
            #expect((find(list, StartStepsID.headTitle(key)) as? NSTextField)?.stringValue == "Started in > 99 h · slowest: prepare workspace > 99 h")
            withExtendedLifetime(window) {}
        }
    }
}

// MARK: - Pictures of each state

/// The list of the chat at the width of its pane in each state of
/// `StartStepsSamples`, in Graphite and in a light look made from Graphite
/// with the owner's colors (every theme of the app is dark): the PNGs go to
/// `shotsDir` for the review ("a1201-<state>-<look>.png").
@MainActor @Test func a1201_picturesOfEachStateInGraphiteAndALightLook() throws {
    let saved = Theme.style
    defer { Theme.style = saved }
    let graphite = try #require(Themes.named("graphite"))
    func rgb(_ hex: String) throws -> RGB { try #require(RGB(hex: hex)) }
    let light = ThemeCustom(colors: [
        .window: try rgb("#e9e7e2"), .sheet: try rgb("#f6f5f2"), .raised: try rgb("#e2e0da"), .text: try rgb("#1c1b19"), .soft: try rgb("#5c5a55"),
        .accent: try rgb("#8a6420"),
    ])
    let looks = [("graphite", StyleTokens(ThemeLook(graphite))), ("light", StyleTokens(ThemeLook(graphite, custom: light)))]
    // The name of the picture, the sample, the steps that run open, the folded line and every group of servers open.
    let pictures: [(name: String, sample: String, opensRun: Bool, opensLine: Bool)] = [
        ("prepare", "prepare", false, false), ("collapsed", "collapsed", false, false), ("expanded", "expanded", true, false),
        ("finished", "finished", false, false), ("finished-open", "finished", false, true), ("cause", "cause", false, false),
        ("cause-open", "cause", false, true), ("auth-error", "auth-error", false, false), ("auth-error-open", "auth-error", false, true),
    ]
    for (look, tokens) in looks {
        Theme.style = tokens
        for picture in pictures {
            // A start of its own for each look: the list keeps when each step began (`StartStepsContainer`).
            let startID = "a1201-shot-\(picture.name)-\(look)"
            let state = try sample(picture.sample, startID: startID)
            let settings = ChatSettings(defaults: MemoryDefaults())
            settings.setOpensStartSteps(picture.opensRun)
            let list = ChatListView()
            list.settings = settings
            if picture.opensLine { list.expanded = ["start-\(startID)"] }
            var size = NSSize(width: 760, height: 2_400)
            let window = host(list, size: size)
            list.setRows(chatRows(state), hasOlder: false)
            list.applyPending()
            list.layoutSubtreeIfNeeded()
            // As high as its rows, so the picture holds the whole chat and no more.
            let count = list.tableView.numberOfRows
            size.height = ceil(count > 0 ? list.tableView.rect(ofRow: count - 1).maxY : 0) + 40
            window.setContentSize(size)
            list.frame = NSRect(origin: .zero, size: size)
            list.layoutSubtreeIfNeeded()
            // With no display frame, the table makes its cells when asked.
            for index in 0..<list.tableView.numberOfRows { _ = list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true) }
            let png = try withExtendedLifetime(window) { try Snapshotter.png(of: list, size: size) }
            try png.write(to: shotsDir.appendingPathComponent("a1201-\(picture.name)-\(look).png"))
            #expect(inkShare(of: png, background: Theme.Color.bg) > 0.01, "\(look) \(picture.name): the steps are drawn")
            #expect(cutLabels(list).isEmpty, "\(look) \(picture.name): no text cut without its …")
        }
    }
}
