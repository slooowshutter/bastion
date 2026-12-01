import AppKit
import BastionKit
import Foundation
import Testing
import os

@testable import BastionMacUI

// Mac batching (29 Nov 2026, `.context/batching/mac.md` causes 1 to 5). A
// chat of a thousand tool calls replayed its ~3,000 events one by one, and
// the pane made every row of the chat again at each one: 20 to 40 seconds of
// main thread. Now the app takes what waits as one array; a chat with a pane
// is drawn once, when its replay is all there, scrolled to its end; and no
// older page is asked for while it catches up.

/// What a closure of the main actor counts or keeps.
@MainActor
private final class Box<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
}

/// The record of a chat of the sample workspace that no sample holds: its
/// rows come from its stream.
private func batchesChat(lastSeq: UInt64) -> BNChat {
    var chat = BNChat()
    chat.chatID = "chat-batches"
    chat.workspaceID = Fixture.chatWorkspaceID
    chat.agent = "claude"
    chat.account = "a"
    chat.model = "opus"
    chat.title = "Long chat"
    chat.createdMs = 1_794_493_390_000
    chat.activeMs = chat.createdMs
    chat.state = .idle
    chat.lastSeq = lastSeq
    return chat
}

/// The stored events of `turns` turns, numbered from `first`: a message of
/// the owner, `tools` tool calls with a text of the agent before every
/// fifth, the end of the turn, and the state of the session around it.
private func batchesEvents(turns: Int, tools: Int, from first: UInt64 = 1) -> [BNAgentEvent] {
    var events: [BNAgentEvent] = []
    func add(_ turn: Int, _ itemID: String, _ body: BNAgentEvent.OneOf_Body) {
        var event = BNAgentEvent()
        event.seq = first + UInt64(events.count)
        event.tsMs = 1_794_493_391_000 + event.seq * 1_000
        event.turnID = "t\(turn)"
        event.itemID = itemID
        event.body = body
        events.append(event)
    }
    func item(_ id: String, _ kind: BNItemKind, _ text: String = "") -> BNItem {
        var item = BNItem()
        item.itemID = id
        item.kind = kind
        item.text = text
        return item
    }
    for turn in 0..<turns {
        add(turn, "", .sessionState(BNSessionStateChanged.with { $0.state = .running }))
        add(turn, "", .turnStarted(BNTurnStarted()))
        let user = item("u\(turn)", .userMessage, "Make the list faster, part \(turn).")
        add(turn, user.itemID, .itemCompleted(BNItemCompleted.with { $0.item = user }))
        for call in 0..<tools {
            if call % 5 == 0 {
                let text = item("a\(turn)-\(call)", .assistantText, "Now I **check** the `list`, step \(call).")
                add(turn, text.itemID, .itemCompleted(BNItemCompleted.with { $0.item = text }))
            }
            var tool = item("c\(turn)-\(call)", .toolCall)
            switch call % 3 {
            case 0:
                tool.toolKind = .read
                tool.name = "Read"
                tool.inputJson = #"{"file_path":"/x/Sources/File\#(call).swift"}"#
            case 1:
                tool.toolKind = .execute
                tool.name = "Bash"
                tool.inputJson = #"{"command":"grep -rn render Sources | head -\#(call)"}"#
            default:
                tool.toolKind = .edit
                tool.name = "Edit"
                tool.inputJson = #"{"file_path":"/x/Sources/File\#(call).swift","old_string":"let a = \#(call)","new_string":"let b = \#(call)"}"#
            }
            tool.status = .running
            let started = tool
            add(turn, tool.itemID, .itemStarted(BNItemStarted.with { $0.item = started }))
            tool.status = .completed
            tool.output = "line \(call)"
            let completed = tool
            add(turn, tool.itemID, .itemCompleted(BNItemCompleted.with { $0.item = completed }))
        }
        add(turn, "", .turnCompleted(BNTurnCompleted.with {
            $0.status = .completed
            $0.durationMs = 60_000
        }))
        add(turn, "", .sessionState(BNSessionStateChanged.with { $0.state = .idle }))
    }
    return events
}

private func batchesReset(_ chat: BNChat, seq: UInt64) -> ChatEvent {
    var reset = BNSessionReset()
    reset.chat = chat
    reset.seq = seq
    return .reset(chatID: chat.chatID, reset)
}

/// What the connection hands over for a new watch: behind, the reset, the
/// stored events, current again after the one of `last_seq`.
private func batchesReplay(_ chat: BNChat, _ events: [BNAgentEvent], resetSeq: UInt64 = 0) -> [ChatEvent] {
    [.catchingUp(chatID: chat.chatID, true), batchesReset(chat, seq: resetSeq)]
        + events.map { ChatEvent.event(chatID: chat.chatID, $0) } + [.catchingUp(chatID: chat.chatID, false)]
}

/// The fixture window with `chat` in front, watched on a connection that
/// never connects: every event of the chat comes from the test.
@MainActor
private func batchesWindow(_ chat: BNChat) throws -> (window: FixtureDock, slot: ChatPaneSlot) {
    let window = try FixtureDock.chat()
    var hosts = window.chat.hosts()
    for index in hosts.indices where hosts[index].chip.id == Fixture.workHostID { hosts[index].work.chats.append(chat) }
    let fixed = hosts
    window.work.hosts = { fixed }
    window.chat.hosts = { fixed }
    window.review.hosts = { fixed }
    let url = try #require(URL(string: "ws://127.0.0.1:9"))
    window.connect(Connection(dialer: WebSocketDialer(url: url), credentials: Credentials(deviceID: "d", token: "t", build: "b")))
    window.chat.send(ChatTabsAction.select(chat.chatID))
    window.root.layoutSubtreeIfNeeded()
    let slot = try #require(window.chat.slots[chat.chatID])
    #expect(slot.model != nil, "the chat in front has its stream")
    return (window, slot)
}

@MainActor @Test func batches_aReplayOfThousandsOfEventsDrawsThePaneOnceScrolledToItsEnd() throws {
    let events = batchesEvents(turns: 10, tools: 120)
    #expect(events.count > 2_500)
    let chat = batchesChat(lastSeq: events.last?.seq ?? 0)
    let replay = batchesReplay(chat, events)
    // The state that the store gives one event at a time.
    var expected = ChatState()
    if case .reset(_, let reset) = replay[1] { ChatStore.reset(&expected, reset) }
    for event in events { ChatStore.apply(&expected, event) }
    var tables: [[ChatRow]] = []
    // As one array; in arrays of 64, as `batches()` gives a busy reader; and
    // one event at a time, as the reader before it gave them.
    for size in [replay.count, 64, 1] {
        let (window, slot) = try batchesWindow(chat)
        let draws = Box(0)
        let owner = window.chat.changed
        window.chat.changed = {
            draws.value += 1
            owner()
        }
        let made = slot.rowsMade
        let list = slot.pane.list
        for start in stride(from: 0, to: replay.count, by: size) {
            let end = min(start + size, replay.count)
            window.chat.receive(Array(replay[start..<end]), from: Fixture.workHostID)
            // The rows are made once the last stored event is in (`replays`),
            // or with the end of the replay: not before.
            if end < replay.count - 1 {
                #expect(slot.rowsMade == made, "nothing is drawn while the chat catches up (arrays of \(size))")
            }
        }
        #expect(slot.rowsMade - made == 1, "the rows were made \(slot.rowsMade - made) times for \(replay.count) events (arrays of \(size))")
        #expect(draws.value <= 1, "the window was drawn \(draws.value) times (arrays of \(size))")
        #expect(window.chat.state == expected, "the state of one event at a time (arrays of \(size))")
        #expect(list.tableView.numberOfRows == list.rowsInTable.count)
        #expect(list.rowsInTable.count > 400, "the whole chat is drawn: \(list.rowsInTable.count) rows")
        #expect(list.isAtBottom, "at the end of the chat (arrays of \(size))")
        tables.append(list.rowsInTable)
    }
    #expect(tables.dropFirst().allSatisfy { $0 == tables.first }, "the same rows for each way the events came")
}

@MainActor @Test func batches_theRowsOfABatchedReplayAreTheRowsOfEachEventDrawnAsItCame() throws {
    let events = batchesEvents(turns: 2, tools: 25)
    let chat = batchesChat(lastSeq: events.last?.seq ?? 0)
    // A chat that is current, drawn at each event as it comes: the rows of
    // the list are compared with the table at each one.
    let (live, liveSlot) = try batchesWindow(chat)
    live.chat.receive(batchesReset(chat, seq: 0), from: Fixture.workHostID)
    for event in events { live.chat.receive(ChatEvent.event(chatID: chat.chatID, event), from: Fixture.workHostID) }
    #expect(liveSlot.rowsMade > events.count / 2, "the live chat was drawn at its events: \(liveSlot.rowsMade)")
    // The same events as the replay of a new watch, in one array.
    let (replayed, replayedSlot) = try batchesWindow(chat)
    let made = replayedSlot.rowsMade
    replayed.chat.receive(batchesReplay(chat, events), from: Fixture.workHostID)
    #expect(replayedSlot.rowsMade - made == 1)
    let rows = replayedSlot.pane.list.rowsInTable
    #expect(rows.count > 15, "the whole chat: \(rows.count) rows")
    #expect(rows == liveSlot.pane.list.rowsInTable)
    #expect(replayed.chat.state == live.chat.state)
}

@MainActor @Test func batches_noOlderPageIsAskedForWhileTheChatCatchesUp() async throws {
    try await withA35 { bench in
        // A chat with older events than its replay: the reset is at 1000.
        let events = batchesEvents(turns: 1, tools: 4, from: 1_001)
        let chat = batchesChat(lastSeq: events.last?.seq ?? 0)
        let hostID = Fixture.workHostID
        a35ChangeWork(bench) { $0.chats.append(chat) }
        bench.chat.send(ChatTabsAction.select(chat.chatID))
        bench.layout()
        try await a35Until("the chat is watched, and behind until its replay") {
            await bench.host.subscribed.contains("session:\(chat.chatID)") && bench.chat.isBehind(ofChat: chat.chatID, onHost: hostID)
        }
        let slot = try #require(bench.chat.slots[chat.chatID])
        let asked = Box(0)
        let wired = slot.pane.list.onAction
        slot.pane.list.onAction = { action in
            if action == .loadOlder { asked.value += 1 }
            wired?(action)
        }
        func readEvents() async -> [BNReadEvents] {
            await bench.commands { body -> BNReadEvents? in
                if case .readEvents(let read) = body { return read }
                return nil
            }
        }

        // Half of the replay. Whatever draws the window meanwhile makes no
        // rows yet, and asks for no older page; nor does the controller
        // send one when the list asks.
        bench.chat.receive([batchesReset(chat, seq: 1_000)] + events.prefix(6).map { ChatEvent.event(chatID: chat.chatID, $0) }, from: hostID)
        bench.window.refresh()
        bench.layout()
        bench.chat.send(ChatListAction.loadOlder)
        try await Task.sleep(for: .milliseconds(300))
        #expect(asked.value == 0, "the list asked for an older page while the chat caught up")
        #expect(await readEvents().isEmpty, "read_events went out while the chat caught up")

        // The rest, and the chat is current: the whole chat is drawn, and
        // its top row on the screen asks for the page before it.
        bench.chat.receive(events.dropFirst(6).map { ChatEvent.event(chatID: chat.chatID, $0) } + [ChatEvent.catchingUp(chatID: chat.chatID, false)], from: hostID)
        #expect(bench.chat.state.lastSeq == events.last?.seq)
        try await a35Until("the older page is asked for once the chat is current") { await !readEvents().isEmpty }
        #expect(await readEvents().map(\.beforeSeq) == [1_001])
        #expect(asked.value == 1)
    }
}

/// A source of events that counts how many the reader asked for.
private final class CountedEvents: @unchecked Sendable {
    // Unchecked: the one reader asks from one task at a time; the count has its lock.
    private var iterator: AsyncStream<ConnectionEvent>.Iterator
    let asked = OSAllocatedUnfairLock(initialState: 0)

    init(_ events: AsyncStream<ConnectionEvent>) {
        iterator = events.makeAsyncIterator()
    }

    func next() async -> ConnectionEvent? {
        asked.withLock { $0 += 1 }
        return await iterator.next()
    }
}

private func batchesName(_ event: ConnectionEvent) -> String {
    switch event {
    case .notice(_, let text): text
    case .terminalOutput(let terminalID, _): "output \(terminalID)"
    default: "other"
    }
}

@Test func batches_hostEventsEndAnArrayAtTerminalOutputUntilTheAppFedIt() async {
    let (source, input) = AsyncStream<ConnectionEvent>.makeStream()
    let counted = CountedEvents(source)
    let reader = HostEventBatches(AsyncStream { await counted.next() })
    for text in ["a", "b"] { input.yield(.notice(terminalID: nil, text: text)) }
    input.yield(.terminalOutput(terminalID: "t1", bytes: Data(repeating: 65, count: 65_520)))
    for text in ["c", "d"] { input.yield(.notice(terminalID: nil, text: text)) }
    input.finish()
    var iterator = reader.batches.makeAsyncIterator()
    var first: [ConnectionEvent] = []
    while first.last.map(batchesName) != "output t1", let next = await iterator.next() { first += next }
    #expect(first.map(batchesName) == ["a", "b", "output t1"])
    // The connection counts the output as taken at the next ask: none
    // goes out until the app fed it.
    try? await Task.sleep(for: .milliseconds(100))
    #expect(counted.asked.withLock { $0 } == 3)
    reader.handled(first)
    var rest: [ConnectionEvent] = []
    while let next = await iterator.next() { rest += next }
    #expect(rest.map(batchesName) == ["c", "d"])
}
