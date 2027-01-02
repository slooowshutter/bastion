import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private func liveSummary(_ text: String) -> ChatState {
    var state = ChatState()
    state.chat.state = .running
    ChatStore.apply(&state, .with {
        $0.itemID = "summary"
        $0.itemStarted.item.itemID = "summary"
        $0.itemStarted.item.kind = .reasoning
    })
    ChatStore.apply(&state, .with {
        $0.itemID = "summary"
        $0.itemDelta.channel = .reasoning
        $0.itemDelta.text = text
    })
    return state
}

@MainActor @Test(arguments: [false, true])
func chatActivity_streamingSummaryShowsMoreThanItsFirstLine(_ notion: Bool) throws {
    let suite = "activity." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let list = ChatListView()
    list.settings = ChatSettings(defaults: defaults)
    list.appearanceSettings = AppearanceSettings(defaults: defaults)
    list.appearanceSettings.layout = notion ? .notion : .classic
    let window = host(list, size: NSSize(width: 306, height: 360))
    defer { window.orderOut(nil) }
    let id = ChatBlockID.reasoningToggle("summary")
    let first = "Checking the scores\nTwo players share the same rank."
    var state = liveSummary(first)
    func draw() {
        list.setRows(chatRows(state), hasOlder: false)
        list.applyPending()
        list.layoutSubtreeIfNeeded()
        // An offscreen table creates cells on demand.
        for index in 0..<list.tableView.numberOfRows {
            _ = list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true)
        }
    }
    draw()
    #expect(shownText(list).contains(first))
    let heading = try #require(find(list, id) as? NSButton)
    #expect(heading.subviews.contains { $0 is NSImageView })
    #expect(heading.accessibilityLabel()?.contains("Thinking") == true)
    #expect(heading.isAccessibilityExpanded())
    #expect(strays(list).isEmpty)
    #expect(list.settings.set(.thinking, to: "false"))
    draw()
    #expect(find(list, id) == nil && !shownText(list).contains(first))
    #expect(shownText(list).contains("Working"))
    #expect(list.settings.set(.thinking, to: "true"))
    draw()
    list.onAction = { [weak list] action in
        if case .toggle(let id) = action { _ = list?.toggleLiveReasoning(id) }
    }
    #expect(press(list, id))
    draw()
    #expect(!shownText(list).contains(first))
    let suffix = "\nChecking the tie breaker."
    ChatStore.apply(&state, .with {
        $0.itemID = "summary"
        $0.itemDelta.channel = .reasoning
        $0.itemDelta.offset = UInt64(first.utf8.count)
        $0.itemDelta.text = suffix
    })
    draw()
    #expect(!shownText(list).contains(suffix))
    #expect(press(list, id))
    draw()
    #expect(shownText(list).contains(first + suffix))
    ChatStore.apply(&state, .with {
        $0.seq = 1
        $0.itemID = "summary"
        $0.itemCompleted.item = .with { $0.itemID = "summary"; $0.kind = .reasoning; $0.text = first + suffix }
    })
    draw()
    #expect(!shownText(list).contains(suffix))
    #expect(shownText(list).contains("Checking the scores"))
    let closed = try #require(find(list, id) as? NSButton)
    #expect(!closed.isAccessibilityExpanded())
    list.onAction = { [weak list] action in
        if case .toggle(let id) = action { list?.expanded = [id] }
    }
    #expect(press(list, id))
    draw()
    #expect(shownText(list).contains(first + suffix))
}

@MainActor @Test func chatActivity_unavailableSummaryHasNoFalseDisclosure() throws {
    let row = ChatRow.reasoning(ReasoningRow(id: "empty", gapAbove: .none, text: "", redacted: false,
                                            isStreaming: false, title: "Thought", preview: ""))
    let view = ChatBlockViews.makeView(for: row, width: 250, expanded: [], host: nil) { _ in Issue.record("Unexpected toggle") }
    let button = try #require(find(view, ChatBlockID.reasoningToggle(row.id)) as? NSButton)
    #expect(!button.isEnabled && !button.subviews.contains { $0 is NSImageView })
    #expect(shownText(view).contains("No summary"))
    #expect(button.accessibilityLabel()?.contains("No summary") == true)
}

@MainActor @Test(arguments: [false, true])
func chatActivity_arrivalsAndLiveWorkRespectMotion(_ moves: Bool) throws {
    let suite = "activity." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let previous = AppearanceSettings.current
    defer {
        AppearanceSettings.current = previous
        defaults.removePersistentDomain(forName: suite)
    }
    let appearance = AppearanceSettings(defaults: defaults)
    appearance.motion = moves ? .full : .less
    AppearanceSettings.current = appearance
    let list = ChatListView()
    let window = host(list, size: NSSize(width: 520, height: 360))
    defer { window.orderOut(nil) }
    let rows = chatRows(ChatSamples.reference())
    let prompt = try #require(rows.first)
    let live = try #require(chatRows(liveSummary("Checking the scores")).first)
    func draw(_ rows: [ChatRow]) throws -> NSView {
        list.setRows(rows, hasOlder: false)
        list.applyPending()
        list.layoutSubtreeIfNeeded()
        return try #require(list.tableView.view(atColumn: 0, row: rows.count - 1, makeIfNecessary: true))
    }
    func sweeps(_ view: NSView) -> Bool {
        if view.layer?.mask?.animation(forKey: "activity") != nil { return true }
        return view.subviews.contains { sweeps($0) }
    }
    let initial = try draw([prompt])
    #expect(initial.layer?.animation(forKey: "chatArrival") == nil)
    let thought = try draw([prompt, live])
    #expect((thought.layer?.animation(forKey: "chatArrival") != nil) == moves)
    #expect(sweeps(thought) == moves)
    let update = try draw([prompt] + chatRows(liveSummary("Checking the scores again")))
    #expect(update.layer?.animation(forKey: "chatArrival") == nil)
    #expect(sweeps(update) == moves)

    var state = ChatState()
    state.chat.state = .running
    let item = BNItem.with {
        $0.itemID = "call"
        $0.kind = .toolCall
        $0.name = "Read"
        $0.status = .running
    }
    state.entries = [ChatEntry(id: "call", turnID: "turn", tsMs: 1, body: .item(item))]
    list.setRows([prompt] + chatRows(state), hasOlder: false)
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    #expect(list.tableView.numberOfRows == 2)
    let head = try #require(find(list, ChatBlockID.toolsToggle("call")))
    #expect(head.accessibilityLabel()?.contains("Running") == true)
    #expect(sweeps(head) == moves)
    #expect(!shownText(list).contains("Working"))
}

@MainActor @Test func chatActivity_everyToolOpensBothSidesAndTracksTheRunningResult() throws {
    _ = NSApplication.shared
    let previous = Quiet.on
    Quiet.on = true
    defer { Quiet.on = previous }
    let list = ChatListView()
    list.settings = ChatSettings(defaults: MemoryDefaults())
    let window = host(list, size: NSSize(width: 336, height: 610))
    defer { window.orderOut(nil) }
    list.onAction = { [weak list] action in
        if case .toggle(let id) = action { list?.expanded.formSymmetricDifference([id]) }
    }
    var item = BNItem.with {
        $0.kind = .toolCall
        $0.toolKind = .mcp
        $0.status = .running
        $0.itemID = "lookup"
        $0.name = "mcp__bastion__overview"
        $0.title = "overview"
        $0.inputJson = #"{"workspace":"scores"}"#
    }
    var state = ChatState()
    state.chat.state = .running
    let input = "chat.toolInput.lookup"
    let output = ChatBlockID.toolOutput("lookup")
    func draw() throws -> NSButton {
        state.entries = [ChatEntry(id: "lookup", turnID: "turn", tsMs: 1, body: .item(item))]
        list.setRows(chatRows(state), hasOlder: false)
        list.applyPending()
        list.layoutSubtreeIfNeeded()
        let cell = try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true))
        return try #require(find(cell, ChatBlockID.toolLine("lookup")) as? NSButton)
    }
    let control = try draw()
    #expect(control.isEnabled && !control.isAccessibilityExpanded())
    control.performClick(nil)
    #expect(try draw().isAccessibilityExpanded())
    #expect(shownText(list).contains("Input") && shownText(list).contains("Output"))
    #expect(text(list, input)?.contains("scores") == true)
    #expect(text(list, output)?.contains("Waiting") == true)
    item.output = (1...30).map { "line \($0)" }.joined(separator: "\n")
    _ = try draw()
    #expect(text(list, output)?.hasSuffix("line 30") == true)
    #expect(press(list, ChatBlockID.showAll("lookup")))
    _ = try draw()
    #expect(text(list, output) == item.output)
    item.status = .failed
    item.output = "Workspace not found"
    _ = try draw()
    #expect(text(list, output) == item.output)
    #expect(shownText(list).contains("failed"))
    item.inputJson = ""
    item.output = ""
    _ = try draw()
    #expect(text(list, input) == "No input recorded.")
    #expect(text(list, output) == "No error details recorded.")
    item.inputJson = #"{"query":"never display"}"#
    item.output = "never display"
    item.redacted = true
    _ = try draw()
    #expect(!shownText(list).contains("never display"))
    item.redacted = false
    item.inputCut = true
    item.outputCut = true
    _ = try draw()
    #expect(text(list, input)?.contains("cut") == true && text(list, output)?.contains("cut") == true)
    #expect(!shownText(list).contains("never display"))
}

@MainActor @Test func chatActivity_foldedSummaryAndTerminalDetailsRemainReachable() throws {
    _ = NSApplication.shared
    let previous = Quiet.on
    Quiet.on = true
    defer { Quiet.on = previous }
    let list = ChatListView()
    list.settings = ChatSettings(defaults: MemoryDefaults())
    let window = host(list, size: NSSize(width: 336, height: 610))
    defer { window.orderOut(nil) }
    list.onAction = { [weak list] action in
        if case .toggle(let id) = action { list?.expanded.formSymmetricDifference([id]) }
    }
    let thought = ReasoningRow(id: "thought", gapAbove: .none, text: "Check the build.\nRun the tests.", redacted: false,
                               isStreaming: false, title: "Thought", preview: "Check the build.")
    let line = ToolLine(id: "test", verb: "Ran", name: "swift test", isPath: false, status: .running,
                        command: "swift test", output: "Building", outputCut: false, inputJSON: #"{"command":"swift test"}"#)
    let tools = ToolsRow(id: line.id, gapAbove: .block, lines: [line], title: "1 tool", failed: 0, running: true)
    list.setRows([.reasoning(thought), .tools(tools)], hasOlder: false)
    func draw() {
        list.applyPending()
        list.layoutSubtreeIfNeeded()
        for index in 0..<list.tableView.numberOfRows {
            _ = list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true)
        }
    }
    draw()
    let id = ChatBlockID.toolsToggle("test#activity")
    let header = try #require(find(list, id) as? NSButton)
    #expect(header.accessibilityLabel() == "1 tool, 1 summary, running")
    header.performClick(nil)
    draw()
    #expect(press(list, ChatBlockID.reasoningToggle(thought.id)))
    draw()
    #expect(shownText(list).contains(thought.text))
    #expect(press(list, ChatBlockID.toolLine(line.id)))
    draw()
    #expect(text(list, ChatBlockID.toolInput(line.id))?.contains(line.command) == true)
    #expect(text(list, ChatBlockID.toolOutput(line.id)) == "$ swift test\nBuilding")
    #expect(strays(list).isEmpty)
}
