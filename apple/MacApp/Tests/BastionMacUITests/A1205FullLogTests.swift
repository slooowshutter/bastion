import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A1205 (CONTRACTS-12.md 10.5 point 3): "Full log" under the
// open steps of a start. It shows in the open steps, live or of a folded
// start opened again, never in the closed ones; a click sends
// `list_log_files` to the host of the chat and opens that chat's
// `claude_debug` entry as the page "Files and logs" opens it: in the app's
// reader, redacted, on every host, This Mac too (a debug file can hold MCP
// headers; the page opens only This Mac's other logs in the editor); no
// entry, or an error of
// the host, says "No log for this start" beside the link; an answer for a
// pane given up is dropped. Two hosts in memory, answered by hand; never on
// the screen. The pictures are in /tmp/a1205-shots/.

private let a1205Shots = URL(fileURLWithPath: "/tmp/a1205-shots", isDirectory: true)

/// Two hosts in memory: each command waits in `sent` until the test answers it.
@MainActor
private final class A1205Hosts {
    struct Sent {
        let hostID: String
        let command: BNCommand.OneOf_Body
        let done: @MainActor (FilesSource.Answer) -> Void
    }

    var sent: [Sent] = []
    var hosts = [
        FilesHost(id: "this", name: "This Mac", isLocal: true, isReady: true),
        FilesHost(id: Fixture.workHostID, name: "Home Mac", isLocal: false, isReady: true),
    ]
    let titles = [Fixture.chatIDs[0]: "Tie-break rule", Fixture.chatIDs[1]: "Review before merge"]
    /// The host of the window in front: the page "Files and logs" shows it.
    var current = Fixture.workHostID

    var source: FilesSource {
        FilesSource(
            hosts: { [weak self] in self?.hosts ?? [] },
            current: { [weak self] in self?.current },
            chatTitles: { [weak self] hostID in hostID == Fixture.workHostID ? self?.titles ?? [:] : [:] },
            send: { [weak self] hostID, command, done in self?.sent.append(Sent(hostID: hostID, command: command, done: done)) })
    }

    /// The hosts and kinds of the commands sent, in their order.
    var lists: [String] {
        sent.map { sent in
            if case .listLogFiles = sent.command { return sent.hostID }
            return "\(sent.hostID): another command"
        }
    }
}

/// What the test's "Full log" opened.
@MainActor
private final class A1205Opened {
    var files: [URL] = []
    var reads: [FilesReading] = []

    var actions: FilesActions {
        FilesActions(open: { [weak self] in self?.files.append($0) }, read: { [weak self] reading, _ in self?.reads.append(reading) })
    }
}

private let a1205Root = "/opt/bastion/state"

private func a1205File(_ kind: String, _ path: String, size: UInt64, chat: String = "", files: UInt32 = 1) -> BNLogFile {
    var file = BNLogFile()
    file.kind = kind
    file.id = "\(kind):state/\(path)"
    file.path = "\(a1205Root)/\(path)"
    file.size = size
    file.modifiedMs = 1_795_357_380_000
    file.files = files
    file.chatID = chat
    file.deletable = kind == "claude_debug"
    return file
}

/// The files of a host with the debug files of two chats (one entry each, named after its newest file), and
/// `withTieRule` false: of "Review before merge" alone, the journal of "Tie-break rule" still there.
private func a1205List(withTieRule: Bool = true) -> FilesSource.Answer {
    var list = BNLogFiles()
    list.files = [
        a1205File("engine_log", "bastiond.log", size: 12_874_321),
        a1205File("claude_debug", "chats/\(Fixture.chatIDs[1])/claude-2.txt", size: 88_412, chat: Fixture.chatIDs[1], files: 2),
    ]
    if withTieRule {
        list.files.append(a1205File("claude_debug", "chats/\(Fixture.chatIDs[0])/claude-3.txt", size: 402_114, chat: Fixture.chatIDs[0], files: 3))
    }
    list.files.append(a1205File("chat_journal", "chats/\(Fixture.chatIDs[0])", size: 1_204_000, chat: Fixture.chatIDs[0], files: 4))
    return .success(.logFiles(list))
}

private let tieRuleDebugID = "claude_debug:state/chats/\(Fixture.chatIDs[0])/claude-3.txt"
private let tieRuleDebugPath = "\(a1205Root)/chats/\(Fixture.chatIDs[0])/claude-3.txt"

/// A sample state of `StartStepsSamples` whose start has an ID of its own:
/// the list keeps when each step began by start (`StartStepsContainer`).
private func a1205Sample(_ name: String, startID: String) throws -> ChatState {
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

/// The fixture's window with "Tie-break rule" in front in `state`, the steps that run open when `opens`, its
/// "Full log" reaching `hosts` and opening into `opened`.
@MainActor
private func a1205Window(_ state: ChatState, opens: Bool, hosts: A1205Hosts, opened: A1205Opened) throws -> FixtureDock {
    let window = try FixtureDock.chat()
    let chatID = Fixture.chatIDs[0]
    let samples = window.chat.sampleState
    window.chat.sampleState = { $0 == chatID ? state : samples($0) }
    let settings = ChatSettings(defaults: MemoryDefaults())
    settings.setOpensStartSteps(opens)
    window.chat.chatSettings = settings
    window.chat.logFiles = hosts.source
    window.chat.logActions = opened.actions
    let slot = try #require(window.chat.slots[chatID])
    slot.pane.list.settings = settings
    slot.rowsAreStale = true
    window.chat.renderPane(slot)
    window.root.layoutSubtreeIfNeeded()
    return window
}

@MainActor
private func a1205Control(_ root: NSView, _ id: String) throws -> NSControl {
    try #require(find(root, id) as? NSControl, "no control \(id)")
}

@MainActor
private func click(_ window: FixtureDock, _ id: String) throws {
    try a1205Control(window.root, id).performClick(nil)
    window.root.layoutSubtreeIfNeeded()
}

// MARK: - Where the link shows

@MainActor @Test func a1205_theLinkShowsUnderTheOpenStepsLiveAndFoldedNeverInTheClosedOnes() throws {
    let hosts = A1205Hosts()
    let opened = A1205Opened()

    // The steps of a start that runs: closed, then opened by the owner.
    let live = try a1205Window(try a1205Sample("collapsed", startID: "a1205-live"), opens: false, hosts: hosts, opened: opened)
    let liveKey = "start-a1205-live"
    #expect(find(live.root, StartStepsID.fullLog(liveKey)) == nil, "not in the closed steps")
    try click(live, StartStepsID.head(liveKey))
    let link = try a1205Control(live.root, StartStepsID.fullLog(liveKey))
    #expect(shownText(link) == "Full log" && link.accessibilityLabel() == "Full log")
    // Quiet: the secondary text, under the last step, in the column of the labels of the steps.
    let title = try #require(link.subviews.compactMap { $0 as? NSTextField }.first)
    #expect(close(title.textColor, Theme.Color.soft))
    let reply = try #require(find(live.root, StartStepsID.step(liveKey, "first_reply")))
    let linkFrame = link.convert(link.bounds, to: nil)
    let replyFrame = reply.convert(reply.bounds, to: nil)
    #expect(linkFrame.maxY <= replyFrame.minY + 0.5, "under the six steps")
    let label = try #require(reply.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "First reply" })
    #expect(abs(title.convert(title.bounds, to: nil).minX - label.convert(label.bounds, to: nil).minX) < 0.5)
    #expect(find(live.root, StartStepsID.noLog(liveKey)) == nil, "nothing said before a click")
    try click(live, StartStepsID.head(liveKey))
    #expect(find(live.root, StartStepsID.fullLog(liveKey)) == nil, "closed again")

    // The folded line of a start that ended: opened again by a click, then folded.
    let done = try a1205Window(try a1205Sample("finished", startID: "a1205-done"), opens: true, hosts: hosts, opened: opened)
    let doneKey = "start-a1205-done"
    #expect(find(done.root, StartStepsID.fullLog(doneKey)) == nil, "not in the folded line, whatever the setting of the steps that run")
    try click(done, StartStepsID.head(doneKey))
    #expect(shownText(try a1205Control(done.root, StartStepsID.fullLog(doneKey))) == "Full log")
    try click(done, StartStepsID.head(doneKey))
    #expect(find(done.root, StartStepsID.fullLog(doneKey)) == nil)
    #expect(hosts.sent.isEmpty, "nothing is asked before a click")
}

@MainActor @Test func a1205_aListWithNoChatHasNoLink() throws {
    // The steps drawn outside a chat's pane (no host, no chat): nothing to open, no link.
    let settings = ChatSettings(defaults: MemoryDefaults())
    settings.setOpensStartSteps(true)
    let list = ChatListView()
    list.settings = settings
    let window = host(list, size: NSSize(width: 760, height: 1_600))
    list.setRows(chatRows(try a1205Sample("collapsed", startID: "a1205-nochat")), hasOlder: false)
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    let key = "start-a1205-nochat"
    func cell() throws -> NSView {
        try #require(list.tableView.view(atColumn: 0, row: list.tableView.numberOfRows - 1, makeIfNecessary: true))
    }
    let before = try cell()
    #expect(find(before, StartStepsID.step(key, "mcp")) != nil && find(before, StartStepsID.fullLog(key)) == nil)
    let closed = list.tableView.rect(ofRow: list.tableView.numberOfRows - 1).height

    // The host and the chat given: the steps are drawn again, with the link, one line higher.
    list.host = HostChip(id: Fixture.workHostID, name: "Home Mac", shortName: "Home", colorHex: "#22c55e")
    list.chatID = Fixture.chatIDs[0]
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    let after = try cell()
    #expect(find(after, StartStepsID.fullLog(key)) != nil)
    #expect(abs(list.tableView.rect(ofRow: list.tableView.numberOfRows - 1).height - closed - Theme.Chat.startFootHeight) < 0.5)
    withExtendedLifetime(window) {}
}

// MARK: - A click

@MainActor @Test func a1205_aClickAsksTheHostOfTheChatAndOpensTheChatsEntry() throws {
    let hosts = A1205Hosts()
    let opened = A1205Opened()
    let window = try a1205Window(try a1205Sample("collapsed", startID: "a1205-click"), opens: true, hosts: hosts, opened: opened)
    let key = "start-a1205-click"

    // Home Mac, another host: `list_log_files` there, then its reader on the entry of this chat.
    try click(window, StartStepsID.fullLog(key))
    #expect(hosts.lists == [Fixture.workHostID], "list_log_files, to the host of the chat alone")
    #expect(opened.files.isEmpty && opened.reads.isEmpty, "nothing opens before the answer")
    hosts.sent[0].done(a1205List())
    let reading = try #require(opened.reads.first)
    #expect(opened.reads.count == 1 && opened.files.isEmpty)
    #expect(reading.hostID == Fixture.workHostID && reading.hostName == "Home Mac")
    #expect(reading.entryID == tieRuleDebugID && reading.kind == "claude_debug", "the entry of this chat, not of the other chat, nor its journal")
    #expect(reading.path == tieRuleDebugPath && reading.size == 402_114)
    #expect(reading.name == "Tie-break rule", "the reader is named after the chat, as the page names its entry")
    #expect(find(window.root, StartStepsID.noLog(key)) == nil)

    // The same chat on This Mac: its debug file opens in the reader too, redacted, never in the editor (it can hold
    // MCP headers).
    hosts.hosts = hosts.hosts.map { FilesHost(id: $0.id, name: $0.name, isLocal: $0.id == Fixture.workHostID, isReady: true) }
    try click(window, StartStepsID.fullLog(key))
    #expect(hosts.lists == [Fixture.workHostID, Fixture.workHostID])
    hosts.sent[1].done(a1205List())
    #expect(opened.files.isEmpty && opened.reads.count == 2)
    let local = try #require(opened.reads.last)
    #expect(local.hostID == Fixture.workHostID && local.entryID == tieRuleDebugID && local.comesRedacted)
}

@MainActor @Test func a1205_noEntryOrAnErrorSaysNoLogForThisStartBesideTheLink() throws {
    let hosts = A1205Hosts()
    let opened = A1205Opened()
    let window = try a1205Window(try a1205Sample("finished", startID: "a1205-nolog"), opens: false, hosts: hosts, opened: opened)
    let key = "start-a1205-nolog"
    try click(window, StartStepsID.head(key))

    // The host lists the other chat's debug file and this chat's journal: no log of this chat.
    try click(window, StartStepsID.fullLog(key))
    hosts.sent[0].done(a1205List(withTieRule: false))
    window.root.layoutSubtreeIfNeeded()
    let note = try #require(find(window.root, StartStepsID.noLog(key)) as? NSTextField)
    #expect(note.stringValue == "No log for this start")
    #expect(close(note.textColor, Theme.Color.mute), "quiet, never red")
    #expect(opened.files.isEmpty && opened.reads.isEmpty)
    #expect(NSApplication.shared.modalWindow == nil && window.chat.slots[Fixture.chatIDs[0]]?.pane.notice == nil, "no dialog, no notice line")
    let link = try a1205Control(window.root, StartStepsID.fullLog(key))
    #expect(note.convert(note.bounds, to: nil).minX > link.convert(link.bounds, to: nil).maxX, "beside the link, which stays")

    // An error of the host: the same quiet text.
    try click(window, StartStepsID.fullLog(key))
    hosts.sent[1].done(.failure(DashboardCommandFailure("permission denied: \(a1205Root)/chats")))
    window.root.layoutSubtreeIfNeeded()
    #expect((find(window.root, StartStepsID.noLog(key)) as? NSTextField)?.stringValue == "No log for this start")
    #expect(!shownText(window.root).contains("permission denied"), "the host's words, which can hold a path, are not shown")

    // An answer of another kind: the same.
    try click(window, StartStepsID.fullLog(key))
    hosts.sent[2].done(.success(.chatStarts(BNChatStarts())))
    window.root.layoutSubtreeIfNeeded()
    #expect(find(window.root, StartStepsID.noLog(key)) != nil)

    // Claude wrote its file since: the next click opens it, and the text goes.
    try click(window, StartStepsID.fullLog(key))
    hosts.sent[3].done(a1205List())
    window.root.layoutSubtreeIfNeeded()
    #expect(find(window.root, StartStepsID.noLog(key)) == nil && opened.reads.map(\.entryID) == [tieRuleDebugID])
    #expect(hosts.lists == Array(repeating: Fixture.workHostID, count: 4))
}

// MARK: - Bound to the chat it was shown for

@MainActor @Test func a1205_aLateAnswerForAChatNoLongerShownIsDropped() throws {
    let hosts = A1205Hosts()
    let opened = A1205Opened()
    let window = try a1205Window(try a1205Sample("collapsed", startID: "a1205-late"), opens: true, hosts: hosts, opened: opened)
    let key = "start-a1205-late"
    let tieRule = Fixture.chatIDs[0]
    /// Shows `chatID` in front, as a click on its tab does; the new list of a pane reads the test's settings.
    func select(_ chatID: String) {
        window.chat.send(ChatTabsAction.select(chatID))
        if let slot = window.chat.slots[chatID] {
            slot.pane.list.settings = window.chat.chatSettings
            slot.rowsAreStale = true
            window.chat.renderPane(slot)
        }
        window.root.layoutSubtreeIfNeeded()
    }

    // The owner clicks, then looks at another chat: the pane of this one is given up.
    try click(window, StartStepsID.fullLog(key))
    select(Fixture.chatIDs[1])
    #expect(window.chat.slots[tieRule] == nil, "the chat has no pane any more")
    hosts.sent[0].done(a1205List())
    #expect(opened.files.isEmpty && opened.reads.isEmpty, "the answer is dropped")

    // Back on the chat: a new pane. An answer of a click in the old one is still dropped, also one that says no log.
    select(tieRule)
    try click(window, StartStepsID.fullLog(key))
    select(Fixture.chatIDs[1])
    select(tieRule)
    hosts.sent[1].done(a1205List(withTieRule: false))
    window.root.layoutSubtreeIfNeeded()
    #expect(opened.reads.isEmpty && find(window.root, StartStepsID.noLog(key)) == nil)

    // The pane that asked is still there: its answer acts.
    try click(window, StartStepsID.fullLog(key))
    hosts.sent[2].done(a1205List())
    #expect(opened.reads.map(\.entryID) == [tieRuleDebugID])

    // An action for another host or another chat than the list's is refused: nothing is sent.
    let slot = try #require(window.chat.slots[tieRule])
    window.chat.send(.fullLog(hostID: "this", chatID: tieRule, start: key), in: slot)
    window.chat.send(.fullLog(hostID: Fixture.workHostID, chatID: Fixture.chatIDs[1], start: key), in: slot)
    #expect(hosts.sent.count == 3)
}

@MainActor @Test func a1205_withNoWayToTheHostsTheLinkSaysNoLog() throws {
    let hosts = A1205Hosts()
    let opened = A1205Opened()
    let window = try a1205Window(try a1205Sample("collapsed", startID: "a1205-nosource"), opens: true, hosts: hosts, opened: opened)
    let key = "start-a1205-nosource"
    window.chat.logFiles = nil
    try click(window, StartStepsID.fullLog(key))
    #expect((find(window.root, StartStepsID.noLog(key)) as? NSTextField)?.stringValue == "No log for this start")
    #expect(hosts.sent.isEmpty && opened.reads.isEmpty && opened.files.isEmpty)
}

// MARK: - Open, on the page and by the link

/// CONTRACTS-12.md 10.5 point 2: on This Mac, the page opens a log in the default editor and a Claude debug file in
/// the app's reader, redacted; the link opens through the same function.
@MainActor @Test func a1205_onThisMacALogOpensInTheEditorAndADebugFileInTheReader() throws {
    let hosts = A1205Hosts()
    hosts.current = "this"
    let opened = A1205Opened()
    let feed = FilesAndLogsFeed(source: hosts.source)
    feed.actions = opened.actions
    feed.appeared()
    let ask = try #require(hosts.sent.last)
    #expect(ask.hostID == "this" && hosts.lists == ["this"])
    ask.done(a1205List())
    let groups = feed.facts.groups
    let log = try #require(groups.first { $0.kind.raw == "engine_log" }?.entries.first)
    let debug = try #require(groups.first { $0.kind.raw == "claude_debug" }?.entries.first { $0.chatID == Fixture.chatIDs[0] })

    feed.open(log, tokens: Theme.style)
    #expect(opened.files == [URL(fileURLWithPath: "\(a1205Root)/bastiond.log")] && opened.reads.isEmpty, "a log: the editor")
    feed.open(debug, tokens: Theme.style)
    #expect(opened.files.count == 1, "a debug file: never the editor")
    let reading = try #require(opened.reads.first)
    #expect(reading.hostID == "this" && reading.hostName == "This Mac" && reading.entryID == tieRuleDebugID && reading.comesRedacted)

    // The same function, as the link calls it: another host's debug file to the reader too, named after its chat.
    let home = FilesPageFacts.entry(
        of: a1205File("claude_debug", "chats/\(Fixture.chatIDs[0])/claude-3.txt", size: 402_114, chat: Fixture.chatIDs[0], files: 3),
        kind: FilesKind(raw: "claude_debug"), hostID: Fixture.workHostID, isLocal: false, titles: hosts.titles, nowMs: 1_795_357_380_000)
    opened.actions.open(home, on: hosts.hosts[1], send: hosts.source.send, tokens: Theme.style)
    #expect(opened.reads.count == 2 && opened.reads.last?.hostID == Fixture.workHostID && opened.reads.last?.name == "Tie-break rule")
    #expect(opened.files.count == 1)
}

// MARK: - Pictures

/// The open steps with "Full log" under them, live and folded, the cause line, and the text of no log, in Graphite
/// and in a light look made from Graphite with the owner's colors: "/tmp/a1205-shots/a1205-<state>-<look>.png".
@MainActor @Test func a1205_picturesOfTheOpenStepsWithTheLink() throws {
    let saved = Theme.style
    defer { Theme.style = saved }
    try FileManager.default.createDirectory(at: a1205Shots, withIntermediateDirectories: true)
    let graphite = try #require(Themes.named("graphite"))
    func rgb(_ hex: String) throws -> RGB { try #require(RGB(hex: hex)) }
    let light = ThemeCustom(colors: [
        .window: try rgb("#e9e7e2"), .sheet: try rgb("#f6f5f2"), .raised: try rgb("#e2e0da"), .text: try rgb("#1c1b19"), .soft: try rgb("#5c5a55"),
        .accent: try rgb("#8a6420"),
    ])
    let looks = [("graphite", StyleTokens(ThemeLook(graphite))), ("light", StyleTokens(ThemeLook(graphite, custom: light)))]
    // The name of the picture, the sample, the folded line opened, and no log found.
    let pictures: [(name: String, sample: String, opensLine: Bool, noLog: Bool)] = [
        ("expanded", "expanded", false, false), ("finished-open", "finished", true, false), ("cause-open", "cause", true, false),
        ("no-log", "finished", true, true),
    ]
    for (look, tokens) in looks {
        Theme.style = tokens
        for picture in pictures {
            let startID = "a1205-shot-\(picture.name)-\(look)"
            let key = "start-\(startID)"
            let state = try a1205Sample(picture.sample, startID: startID)
            let settings = ChatSettings(defaults: MemoryDefaults())
            settings.setOpensStartSteps(!picture.opensLine)
            let list = ChatListView()
            list.settings = settings
            list.host = HostChip(id: Fixture.workHostID, name: "Home Mac", shortName: "Home", colorHex: "#22c55e")
            list.chatID = Fixture.chatIDs[0]
            var expanded: Set<String> = picture.opensLine ? [key] : []
            if picture.noLog { expanded.insert(StartStepsView.noLogKey(key)) }
            list.expanded = expanded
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
            for index in 0..<list.tableView.numberOfRows { _ = list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true) }
            #expect(find(list, StartStepsID.fullLog(key)) != nil, "\(look) \(picture.name): the link")
            #expect((find(list, StartStepsID.noLog(key)) != nil) == picture.noLog, "\(look) \(picture.name): the text of no log")
            let png = try withExtendedLifetime(window) { try Snapshotter.png(of: list, size: size) }
            try png.write(to: a1205Shots.appendingPathComponent("a1205-\(picture.name)-\(look).png"))
            #expect(inkShare(of: png, background: Theme.Color.bg) > 0.01, "\(look) \(picture.name): the steps are drawn")
            #expect(cutLabels(list).isEmpty, "\(look) \(picture.name): no text cut without its …")
        }
    }
}
