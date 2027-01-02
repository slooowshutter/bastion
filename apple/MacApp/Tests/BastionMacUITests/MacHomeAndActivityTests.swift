import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func macHome_keepsOverviewInFrontOfRestoredTerminals() async throws {
    let bench = try await A713Bench(terminals: [("restored", .init(cols: 80, rows: 24))])
    do {
        bench.app.openHomeAtLaunch()
        let controller = bench.dock.controller
        #expect(controller.home.isOn && controller.dashboard?.model.page == .overview)
        try await bench.untilLive(1)
        await bench.host.cutNewest()
        try await a35Until("the Mac reconnected") { await bench.host.dials == 2 }
        try await bench.untilLive(1)
        try await bench.settle()
        #expect(controller.home.isOn)
        #expect(bench.app.host.model.tabs.map(\.id) == ["restored"])
        bench.app.showGetStarted()
        #expect(!controller.home.isOn && bench.dock.isGetStartedOpen)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

@MainActor @Test func macHome_remembersTheChipByRecordAcrossLaunches() throws {
    let suite = "bastion.test.home.\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let local = HostRecord(id: "local", name: "This Mac", shortName: "This Mac", colorHex: "#dddddd",
                           endpoint: .local(socketPath: "local"), deviceID: "device")
    let remote = HostRecord(id: "remote", name: "14", shortName: "14", colorHex: "#dddddd",
                            endpoint: .webSocket(url: try #require(URL(string: "ws://example.invalid"))), deviceID: "paired")
    func launch(_ records: [HostRecord]) throws -> WorkController {
        let work = WorkController(shell: dockHost())
        let defaults = try #require(UserDefaults(suiteName: suite))
        work.hostDefaults = defaults
        work.restoreHost(from: records)
        work.hosts = {
            records.map {
                WorkHost(chip: HostChip(id: $0.id, name: $0.name, shortName: $0.shortName, colorHex: $0.colorHex), work: WorkState())
            }
        }
        return work
    }
    let first = try launch([local, remote])
    #expect(first.currentHostID == remote.id)
    first.selectHost(local.id)
    let second = try launch([remote, local])
    #expect(second.currentHostID == local.id)
    second.selectHost(remote.id)
    var renamed = remote
    renamed.name = "New name"
    var extra = remote
    extra.id = "another"
    let third = try launch([local, extra, renamed])
    #expect(third.currentHostID == remote.id)
    #expect(try launch([local]).currentHostID == local.id)
    third.selectHost(local.id)
    third.restoreHost(from: [local, remote])
    #expect(third.currentHostID == local.id)
}

@MainActor @Test func macHome_sidebarShowsArchiveOnHoverAndKeepsChangesInHelp() throws {
    _ = NSApplication.shared
    let previous = Quiet.on
    Quiet.on = true
    defer { Quiet.on = previous }
    let layout = DockLayout.standard(left: [DockWorkShell.panelID], middle: ["chat"], right: [], bottom: [])
    let rect = CGRect(x: 0, y: 0, width: 1400, height: 900)
    #expect(layout.sizingSidebar().placement(in: rect, gap: 0).groups.first?.rect.width == 312)
    var custom = layout
    custom.resize(at: [], sash: 0, by: 25, minimum: DockLayout.minimumGroup)
    #expect(custom.sizingSidebar() == custom)
    let item = SidebarRow(row: WorkspaceRow(id: "one", name: "Review the standings", branch: "scores", status: .ready,
                                            detail: "", portBase: 0), projectID: "app",
                          progress: .with { $0.linesAdded = 23; $0.linesRemoved = 4 })
    let row = SidebarWorkspaceRow(item: item, selected: true, homeOn: false, mark: .idle, readOnly: false,
                                  retrying: false, byOwner: true)
    row.frame.size = NSSize(width: 296, height: SidebarMetrics.rowHeight)
    var asked = false
    row.showArchive { asked = true }
    row.layoutSubtreeIfNeeded()
    let archive = try #require(find(row, SidebarID.rowArchive("one")) as? NSButton)
    #expect(archive.isHidden)
    #expect(find(row, SidebarID.rowAdded("one")) == nil && find(row, SidebarID.rowRemoved("one")) == nil)
    #expect(row.toolTip?.contains("23 lines added") == true)
    #expect(row.accessibilityLabel()?.contains("4 lines removed") == true)
    row.setHovered(true, animated: false)
    row.layoutSubtreeIfNeeded()
    #expect(!archive.isHidden && archive.frame.minX >= row.nameField.frame.maxX)
    archive.performClick(nil)
    #expect(asked)
    row.setHovered(false, animated: false)
    #expect(archive.isHidden)
}

private func activityRows() -> [ChatRow] {
    var state = ChatState()
    var sequence: UInt64 = 0
    func append(_ item: BNItem) {
        sequence += 1
        var event = BNAgentEvent()
        event.seq = sequence
        event.tsMs = sequence * 100
        event.turnID = "turn"
        event.itemID = item.itemID
        event.itemCompleted.item = item
        ChatStore.apply(&state, event)
    }
    append(.with { $0.itemID = "empty"; $0.kind = .reasoning; $0.status = .completed })
    append(.with { $0.itemID = "check"; $0.kind = .assistantText; $0.text = "I’ll check the scores.\n\nThen I’ll run the tests." })
    append(.with {
        $0.itemID = "cmd"; $0.kind = .toolCall; $0.toolKind = .execute; $0.status = .failed
        $0.name = "Bash"; $0.inputJson = #"{"command":"swift test"}"#; $0.output = "No tests found"
    })
    append(.with { $0.itemID = "note"; $0.kind = .assistantText; $0.text = "I found a missing tie-break." })
    append(.with {
        $0.itemID = "picture"; $0.kind = .toolCall; $0.toolKind = .read; $0.status = .completed
        $0.title = "docs/result.png"
    })
    append(.with {
        $0.itemID = "worker"; $0.kind = .toolCall; $0.toolKind = .agent; $0.status = .completed; $0.title = "Scoring"
    })
    append(.with {
        $0.itemID = "edit"; $0.kind = .toolCall; $0.toolKind = .edit; $0.status = .completed
        $0.name = "Edit"; $0.title = "src/Changed.swift"
        $0.inputJson = #"{"file_path":"src/Changed.swift","old_string":"a\nb","new_string":"c"}"#
    })
    append(.with { $0.itemID = "reply"; $0.kind = .assistantText; $0.text = "Here are the results." })
    return ChatRows.make(state, nestedRuns: [], timeZone: chatTimeZone, locale: chatLocale, agents: [], fileReferences: true)
}

@MainActor @Test(arguments: [false, true])
func macHome_activityHeaderHoverOnlyChangesTitleColor(_ open: Bool) throws {
    _ = NSApplication.shared
    let previous = Quiet.on
    Quiet.on = true
    defer { Quiet.on = previous }
    let rows = ChatActivity.rows(activityRows(), expanded: [], opensTools: false, decisions: [:], artifacts: [:])
    guard case .tools(let summary) = rows.first else { Issue.record("Missing activity summary"); return }
    let view = ChatBlockViews.makeTools(summary, width: 510, expanded: open ? [summary.id] : [], scale: 1) { _ in }
    let header = try #require(find(view, ChatBlockID.toolsToggle(summary.id)) as? NSButton)
    let title = try #require(header.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == summary.title })
    let background = header.layer?.backgroundColor
    #expect(title.textColor == Theme.Color.soft)
    header.mouseEntered(with: NSEvent())
    #expect(title.textColor == Theme.Color.text)
    #expect(header.layer?.backgroundColor == background)
    #expect(header.isAccessibilityExpanded() == open)
    header.mouseExited(with: NSEvent())
    #expect(title.textColor == Theme.Color.soft)
    #expect(header.layer?.backgroundColor == background)
}

@MainActor @Test func macHome_activityOpensInOrderAndKeepsFileLinksAndOutput() throws {
    _ = NSApplication.shared
    let previous = Quiet.on
    Quiet.on = true
    defer { Quiet.on = previous }
    let list = ChatListView()
    list.host = homeMac
    list.settings = ChatSettings(defaults: MemoryDefaults())
    let appearance = AppearanceSettings(defaults: MemoryDefaults())
    #expect(appearance.chatSize == 14.5)
    appearance.layout = .notion
    list.appearanceSettings = appearance
    list.onAction = { [weak list] action in
        if case .toggle(let id) = action { list?.expanded.formSymmetricDifference([id]) }
    }
    let window = host(list, size: NSSize(width: 510, height: 740))
    defer { window.orderOut(nil) }
    var files = FileListing()
    files.items = [FileItem(path: "src/Changed.swift")]
    list.fileListing = ChatFileListing(.init(hostID: "mac", workspaceID: "ws"), listing: files)
    var opened = [String]()
    list.onFileReference = { opened.append($0.path) }
    list.setRows(activityRows(), hasOlder: false)
    func update() {
        list.applyPending()
        list.layoutSubtreeIfNeeded()
        // The offscreen window creates its table cells on demand.
        for index in 0..<list.tableView.numberOfRows {
            _ = list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true)
        }
    }
    update()
    let id = ChatBlockID.toolsToggle("cmd#activity")
    let header = try #require(find(list, id) as? NSButton)
    #expect(header.accessibilityLabel() == "4 tools, 2 messages, 1 subagent, 1 failed")
    #expect(find(list, ChatListID.row("reply#0")) != nil && find(list, ChatBlockID.toolLine("cmd")) == nil)
    header.performClick(nil)
    update()
    #expect(find(list, ChatBlockID.reasoningToggle("empty")) == nil)
    #expect(find(list, ChatListID.row("note#0")) != nil)
    for (key, title) in [("cmd", "Terminal"), ("worker", "Agent"), ("picture", "Read image"), ("edit", "Edit")] {
        let button = try #require(find(list, ChatBlockID.toolLine(key)) as? NSButton)
        #expect(button.accessibilityLabel()?.hasPrefix(title) == true)
        let icon = try #require(button.subviews.compactMap { $0 as? NSImageView }.first)
        let point = button.convert(NSPoint(x: icon.frame.midX, y: icon.frame.midY), to: button.superview)
        #expect(button.hitTest(point) === button)
        let normal = try #require(icon.image)
        button.mouseEntered(with: NSEvent())
        #expect(icon.image != nil && icon.image !== normal)
        button.mouseExited(with: NSEvent())
        #expect(icon.image === normal)
    }
    let edit = try #require(find(list, ChatBlockID.toolLine("edit")) as? NSButton)
    let count = try #require(edit.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "+1 −2" })
    let link = try #require(edit.superview?.subviews.compactMap { $0 as? ChatTextView }.first)
    #expect(link.frame.maxX < count.frame.minX)
    let reference = try #require(link.textStorage?.attribute(.link, at: 0, effectiveRange: nil) as? ChatFileReference)
    link.clicked(onLink: reference, at: 0)
    #expect(opened == ["src/Changed.swift"])
    try #require(find(list, ChatBlockID.toolLine("cmd")) as? NSButton).performClick(nil)
    update()
    let output = try #require(find(list, ChatBlockID.toolOutput("cmd")) as? NSTextView)
    #expect(output.string == "$ swift test\nNo tests found" && output.isSelectable && !output.isEditable)
    try #require(find(list, id) as? NSButton).performClick(nil)
    update()
    #expect(find(list, ChatBlockID.toolOutput("cmd")) == nil)
    list.settings.set(.toolsOpen, to: "true")
    update()
    #expect(find(list, ChatBlockID.toolOutput("cmd")) != nil)
}

@Test func macHome_longRunsRespectApprovalsAndTurnBoundaries() throws {
    var rows: [ChatRow] = []
    for group in 0..<12 {
        rows.append(.text(.init(id: "note-\(group)#0", gapAbove: .block, block: .paragraph([InlineRun("Update")]), isStreaming: false)))
        let lines = (0..<12).map { index in
            ToolLine(id: "step-\(group)-\(index)", verb: index == 0 && group < 6 ? "Asked an agent" : "Read",
                     name: "Scoring", isPath: false, status: .done, command: "", output: "", outputCut: false, inputJSON: "")
        }
        rows.append(.tools(.init(id: "step-\(group)-0", gapAbove: .block, lines: lines, title: "12 tool calls", failed: 0, running: false)))
    }
    let final = ChatRow.text(.init(id: "answer#0", gapAbove: .block, block: .paragraph([InlineRun("Done")]), isStreaming: false))
    let end = ChatRow.turnEnd(.init(id: "end", gapAbove: .block, model: "", time: "", duration: "", status: nil, isError: false))
    let approval = ChatRow.approval(.init(id: "approval", gapAbove: .block, requestID: "req", itemID: "item",
                                         summary: .init(title: "Run tests", box: "swift test", boxIsCommand: true), isFirst: true))
    rows += [final, end, approval]
    let folded = ChatActivity.rows(rows, expanded: [], opensTools: false, decisions: [:], artifacts: [:])
    guard case .tools(let summary) = folded.first else { Issue.record("Missing activity summary"); return }
    #expect(summary.title == "144 tools, 12 messages, 6 subagents")
    #expect(Array(folded.dropFirst()) == [final, end, approval])
    let open = ChatActivity.rows(rows, expanded: [summary.id], opensTools: false, decisions: [:], artifacts: [:])
    #expect(open.dropFirst().map(\.id) == rows.map(\.id))
    rows.insert(approval, at: 2)
    rows.removeLast()
    let divided = ChatActivity.rows(rows, expanded: [], opensTools: false, decisions: [:], artifacts: [:])
    #expect(divided.map(\.id) == ["step-0-0#activity", "approval", "step-1-0#activity", "answer#0", "end"])
}

@Test func macHome_keepsTheWholeReplyWhenTestsRunAfterIt() {
    let rows = ChatRows.make(ChatSamples.reference(), timeZone: chatTimeZone, locale: chatLocale)
    let folded = ChatActivity.rows(rows, expanded: [], opensTools: false, decisions: [:], artifacts: [:])
    let reply = folded.filter { $0.id.hasPrefix("text-1#") }
    #expect(reply.count == 4)
    #expect(reply == rows.filter { $0.id.hasPrefix("text-1#") })
    #expect(folded.contains { $0.id == "tool-5" })
    #expect(folded.contains { $0.id == "approval-req-1" })
}

@MainActor @Test func macHome_keepsResultsAndTitleButtonsSeparateInANarrowWindow() throws {
    _ = NSApplication.shared
    let previous = Quiet.on
    Quiet.on = true
    defer { Quiet.on = previous }
    let scene = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    let window = try #require(scene.window)
    defer { window.orderOut(nil) }
    scene.showSidebarSample()
    window.setContentSize(NSSize(width: 1300, height: 820))
    scene.root.layoutSubtreeIfNeeded()
    let tools = try #require(scene.dock.overviewGroup)
    let panel = try #require(find(scene.root, "quiet.panel"))
    let rect = try #require(scene.dock.placement.rect(of: tools.id))
    #expect(!panel.isHidden && panel.frame.maxX <= rect.minX)

    let rows = ChatRows.make(ChatSamples.reference(), timeZone: chatTimeZone, locale: chatLocale)
    guard case .tools(let check) = rows.first(where: { $0.id == "tool-5" }),
          let line = check.lines.first else {
        Issue.record("Missing test run")
        return
    }
    let result = try #require(line.recordedResult)
    let duration = try #require(line.recordedDuration)
    for width: CGFloat in [300, 440] {
        let view = ChatBlockViews.makeTools(check, width: width, expanded: [], scale: 1, showsTimes: true) { _ in }
        let button = try #require(find(view, ChatBlockID.toolLine(line.id)))
        let fields = button.subviews.compactMap { $0 as? NSTextField }
        let count = try #require(fields.first { $0.stringValue == result })
        let time = try #require(fields.first { $0.stringValue == duration })
        #expect(count.frame.maxX < time.frame.minX)
        #expect(time.frame.maxX <= button.bounds.maxX)
    }
}
