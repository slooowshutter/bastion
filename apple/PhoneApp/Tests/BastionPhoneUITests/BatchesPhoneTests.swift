import Foundation
import Observation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// The phone takes a replay as a few arrays (`AsyncStream.batches`), not one
// event per pass of the main run loop with a screen update between two: a
// chat of 1,000 tool calls was 2,500 updates of every screen.

/// A chat of `turns` turns of `tools` tool calls each, as the engine stores
/// it, numbered from `after + 1`. Every fifth call has a text of the agent
/// before it.
private func batchesChat(turns: Int, tools: Int, after: UInt64) -> [BNAgentEvent] {
    var events: [BNAgentEvent] = []
    var seq = after
    func add(_ turn: String, item: String = "", _ body: BNAgentEvent.OneOf_Body) {
        seq += 1
        var event = BNAgentEvent()
        event.seq = seq
        event.tsMs = 1_764_000_000_000 + seq * 1000
        event.turnID = turn
        event.itemID = item
        event.body = body
        events.append(event)
    }
    func item(_ id: String, _ kind: BNItemKind) -> BNItem {
        var item = BNItem()
        item.itemID = id
        item.kind = kind
        return item
    }
    for t in 0..<turns {
        let turn = "turn-\(t)"
        add(turn, .turnStarted(BNTurnStarted()))
        var user = item("u\(t)", .userMessage)
        var block = BNPromptBlock()
        block.text = "Make the list faster, step \(t)."
        user.blocks = [block]
        var userDone = BNItemCompleted()
        userDone.item = user
        add(turn, item: user.itemID, .itemCompleted(userDone))
        for k in 0..<tools {
            if k % 5 == 0 {
                var text = item("a\(t)-\(k)", .assistantText)
                text.text = "Now I **check** the `list`, part \(k)."
                var textDone = BNItemCompleted()
                textDone.item = text
                add(turn, item: text.itemID, .itemCompleted(textDone))
            }
            var call = item("c\(t)-\(k)", .toolCall)
            call.toolKind = .read
            call.name = "Read"
            call.inputJson = #"{"file_path":"/Users/x/project/Sources/File\#(k).swift"}"#
            call.status = .running
            var started = BNItemStarted()
            started.item = call
            add(turn, item: call.itemID, .itemStarted(started))
            call.status = .completed
            call.output = "line \(k)\n"
            var completed = BNItemCompleted()
            completed.item = call
            add(turn, item: call.itemID, .itemCompleted(completed))
        }
        var done = BNTurnCompleted()
        done.status = .completed
        add(turn, .turnCompleted(done))
    }
    return events
}

/// Stands for SwiftUI: counts each change of what the screens read (the
/// chat on screen, `chatFacts`), and after a change draws once, on the main
/// actor, what changed (the values of the chat screen, those of the root
/// when the facts changed) plus `drawMs` of work, then watches again.
/// Changes made before it draws are drawn together, as SwiftUI does.
@MainActor
private final class BatchesScreen {
    let model: PhoneModel
    let drawMs: Double
    private(set) var chatChanges = 0
    private(set) var factsChanges = 0
    private var drawing = false
    private var factsMoved = false

    init(model: PhoneModel, drawMs: Double) {
        self.model = model
        self.drawMs = drawMs
        watchChat()
        watchFacts()
    }

    private func watchChat() {
        withObservationTracking { _ = model.chat?.state } onChange: { [weak self] in
            MainActor.assumeIsolated {
                self?.chatChanges += 1
                self?.watchChat()
                self?.draw()
            }
        }
    }

    private func watchFacts() {
        withObservationTracking { _ = model.chatFacts } onChange: { [weak self] in
            MainActor.assumeIsolated {
                self?.factsChanges += 1
                self?.factsMoved = true
                self?.watchFacts()
                self?.draw()
            }
        }
    }

    private func draw() {
        guard !drawing else { return }
        drawing = true
        Task { @MainActor in
            self.drawing = false
            _ = PhoneRoot.chatValues(of: self.model, workspaceID: "ws-1")
            if self.factsMoved {
                self.factsMoved = false
                _ = PhoneRoot.workspacesValues(hosts: self.model.hosts, facts: self.model.chatFacts, notificationsOff: false, now: Date())
            }
            if self.drawMs > 0 { usleep(useconds_t(self.drawMs * 1000)) }
        }
    }
}

@MainActor private final class BatchesCount {
    var count = 0
}

/// A model with one record whose host holds `chat-1` with `events` after a
/// reset at `resetAt`, as the engine sends it: the record of the reset and
/// the one of the `host` stream have the `last_seq` of the last event.
@MainActor
private func batchesModel(_ events: [BNAgentEvent], resetAt: UInt64) async throws
    -> (model: PhoneModel, host: PhoneTestHost, record: HostRecord, reset: BNSessionReset, folder: PhoneTempFolder)
{
    let host = PhoneTestHost()
    let folder = try PhoneTempFolder().make()
    let last = events.last?.seq ?? resetAt
    await host.set(snapshot: phoneSnapshot(lastSeq: last))
    var reset = phoneSession(seq: resetAt)
    reset.chat.lastSeq = last
    await host.set(session: reset, for: "chat-1")
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    return (phoneModel(folder, host: host, keys: keys), host, record, reset, folder)
}

/// The frames of `events` on the `session:` stream of `chat-1`.
private func batchesFrames(_ events: [BNAgentEvent], handle: UInt32) throws -> [Data] {
    try events.map { event in
        var message = BNHostMessage()
        message.sessionEvent.handle = handle
        message.sessionEvent.event = event
        return try FrameCodec.encode(message)
    }
}

/// Watches `chat-1` with its stream held, lets its reset go, and waits until
/// the chat holds it: the chat then catches up until the events come.
@MainActor
private func batchesWatchUntilReset(_ model: PhoneModel, _ host: PhoneTestHost, _ record: HostRecord, resetAt: UInt64) async throws
    -> PhoneTestWire
{
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    await host.hold("session:chat-1")
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("subscribed") { await host.subscriber(of: "session:chat-1") != nil }
    try await host.release("session:chat-1")
    await phoneEventually("the reset") { model.chat?.state.lastSeq == resetAt && model.chat?.state.chat.chatID == "chat-1" }
    return try #require(await host.subscriber(of: "session:chat-1")).wire
}

/// The state of `reset` and `events` applied one after the other.
private func batchesOneByOne(_ reset: BNSessionReset, _ events: [BNAgentEvent]) -> ChatState {
    var state = ChatState()
    ChatStore.reset(&state, reset)
    for event in events { ChatStore.apply(&state, event) }
    return state
}

@MainActor @Test func batches_aReplayInOneArrayIsOneChange() async throws {
    let resetAt: UInt64 = 10
    let events = batchesChat(turns: 20, tools: 50, after: resetAt)
    #expect(events.count > 2000, "a chat of 1,000 tool calls")
    let (model, host, record, reset, folder) = try await batchesModel(events, resetAt: resetAt)
    defer { folder.remove() }
    _ = try await batchesWatchUntilReset(model, host, record, resetAt: resetAt)
    let connection = try #require(model.connection(ofRecord: record.id))
    let screen = BatchesScreen(model: model, drawMs: 0)
    // What the reader hands the model when the whole replay waited for it.
    model.received(events.map { ChatEvent.event(chatID: "chat-1", $0) }, recordID: record.id, connection: connection)
    #expect(screen.chatChanges == 1, "one change of the chat for the array")
    #expect(screen.factsChanges == 1, "one write of the facts for the array")
    #expect(model.chat?.state == batchesOneByOne(reset, events), "the state of the events one by one")
    await model.stop()
}

@MainActor @Test func batches_aReplayOverTheConnection() async throws {
    let resetAt: UInt64 = 10
    let turns = 20
    let events = batchesChat(turns: turns, tools: 50, after: resetAt)
    let (model, host, record, reset, folder) = try await batchesModel(events, resetAt: resetAt)
    defer { folder.remove() }
    let wire = try await batchesWatchUntilReset(model, host, record, resetAt: resetAt)
    #expect(model.chatCatchingUp)
    // Each draw takes 20 ms, as a screen update: what comes meanwhile is
    // taken in the next array.
    let screen = BatchesScreen(model: model, drawMs: 20)
    let handle = try #require(await host.subscriber(of: "session:chat-1")).handle
    let frames = try batchesFrames(events, handle: handle)
    Task.detached {
        for frame in frames { await wire.push(frame) }
    }
    await phoneEventually("caught up", seconds: 30) { model.chatCatchingUp == false }

    #expect(model.chat?.state.lastSeq == events.last?.seq)
    // Arrays of many events, not one per event (the bound leaves room for a
    // slow decode: a debug build under load).
    #expect(screen.chatChanges * 10 <= events.count, "\(screen.chatChanges) changes for \(events.count) events")
    // At most one write per turn end, whatever the arrays.
    #expect(screen.factsChanges <= turns + 1, "\(screen.factsChanges) writes of the facts")
    #expect(model.chat?.state == batchesOneByOne(reset, events))
    #expect(PhoneRoot.chatValues(of: model, workspaceID: "ws-1")?.blocks.isEmpty == false, "the whole chat once current")
    await model.stop()
}

@MainActor @Test func batches_factsAndDotAfterAReplay() async throws {
    let resetAt: UInt64 = 10
    let events = batchesChat(turns: 3, tools: 10, after: resetAt)
    let last = try #require(events.last?.seq)
    let (model, host, record, _, folder) = try await batchesModel(events, resetAt: resetAt)
    defer { folder.remove() }
    let wire = try await batchesWatchUntilReset(model, host, record, resetAt: resetAt)
    let handle = try #require(await host.subscriber(of: "session:chat-1")).handle
    let screen = BatchesScreen(model: model, drawMs: 0)
    // One event at a time, each in its own array, as a slow link gives them.
    for frame in try batchesFrames(events, handle: handle) {
        let before = model.chat?.state.lastSeq ?? 0
        await wire.push(frame)
        await phoneEventually("the event") { (model.chat?.state.lastSeq ?? 0) > before }
    }
    await phoneEventually("caught up") { model.chatCatchingUp == false }
    // Three turn ends write the facts; the other events change no dot.
    #expect(screen.factsChanges <= 3, "not one write per event: \(screen.factsChanges)")
    let listed = try #require(model.hosts.first?.work.chats.first { $0.chatID == "chat-1" })
    #expect(PhoneRoot.dot(of: listed, facts: model.chatFacts) == .idle, "all of it seen")

    // The host stream then tells of an event that the session stream gave
    // already: the dot stays read.
    var more = BNAgentEvent()
    more.seq = last + 1
    more.turnID = "turn-9"
    more.turnStarted = BNTurnStarted()
    try await host.pushSessionEvent(more, chat: "chat-1")
    await phoneEventually("the event") { model.chat?.state.lastSeq == last + 1 }
    var upserted = listed
    upserted.lastSeq = last + 1
    var event = BNHostEvent()
    event.chatUpserted = upserted
    try await host.pushHostEvent(event)
    await phoneEventually("the host stream") { model.hosts.first?.work.chats.first?.lastSeq == last + 1 }
    let now = try #require(model.hosts.first?.work.chats.first { $0.chatID == "chat-1" })
    #expect(PhoneRoot.dot(of: now, facts: model.chatFacts) == .idle)

    // What was seen is kept when the chat leaves the screen.
    model.unwatchChat()
    #expect(model.chatFacts["chat-1"]?.seenSeq == last + 1)
    await model.stop()
}

@MainActor @Test func batches_noOlderPageWhileCatchingUp() async throws {
    let resetAt: UInt64 = 10
    let events = batchesChat(turns: 1, tools: 5, after: resetAt)
    let (model, host, record, _, folder) = try await batchesModel(events, resetAt: resetAt)
    defer { folder.remove() }
    let wire = try await batchesWatchUntilReset(model, host, record, resetAt: resetAt)
    #expect(model.chatCatchingUp && model.chat?.state.hasOlder == true, "behind, with older events")

    // The screen asks nothing, and the model sends nothing, while it catches up.
    // The screen draws the chat of before its replay (#169's `drawnState`):
    // none for a new watch, so it shows no older page either. The rule of
    // `ChatScreen.loadOlder` is tested with one anyway.
    var values = try #require(PhoneRoot.chatValues(of: model, workspaceID: "ws-1"))
    #expect(values.catchingUp && !values.hasOlder)
    values.hasOlder = true
    let asked = BatchesCount()
    var actions = ChatActions.none
    actions.loadOlder = { asked.count += 1 }
    ChatScreen.loadOlder(values: values, actions: actions)
    #expect(asked.count == 0, "the top of the list asks no page")
    model.loadOlder()
    try await Task.sleep(for: .milliseconds(200))
    #expect(await !host.commands.contains { if case .readEvents = $0 { true } else { false } }, "no read_events")
    #expect(values.blocks.isEmpty, "a new watch shows no row before its replay is in")

    let handle = try #require(await host.subscriber(of: "session:chat-1")).handle
    for frame in try batchesFrames(events, handle: handle) { await wire.push(frame) }
    await phoneEventually("caught up") { model.chatCatchingUp == false }
    let current = try #require(PhoneRoot.chatValues(of: model, workspaceID: "ws-1"))
    #expect(!current.blocks.isEmpty, "the whole chat at once")
    ChatScreen.loadOlder(values: current, actions: actions)
    #expect(asked.count == 1, "the top of the list asks once it is current")
    model.loadOlder()
    await phoneEventually("read_events once current") {
        await host.commands.contains { if case .readEvents = $0 { true } else { false } }
    }
    await model.stop()
}

@MainActor @Test func batches_aChatThatCatchesUpAgainKeepsWhatItShowed() async throws {
    let resetAt: UInt64 = 10
    let events = batchesChat(turns: 2, tools: 5, after: resetAt)
    let (model, host, record, _, folder) = try await batchesModel(events, resetAt: resetAt)
    defer { folder.remove() }
    let wire = try await batchesWatchUntilReset(model, host, record, resetAt: resetAt)
    let handle = try #require(await host.subscriber(of: "session:chat-1")).handle
    for frame in try batchesFrames(events, handle: handle) { await wire.push(frame) }
    await phoneEventually("caught up") { model.chatCatchingUp == false }
    let shown = try #require(PhoneRoot.chatValues(of: model, workspaceID: "ws-1")).blocks
    #expect(!shown.isEmpty)

    // The connection drops: behind again, the list keeps its rows.
    await host.set(sessionResume: .current)
    await host.hold("session:chat-1")
    await host.dropAll()
    await phoneEventually("behind") { model.chatCatchingUp }
    #expect(PhoneRoot.chatValues(of: model, workspaceID: "ws-1")?.blocks == shown)
    await phoneEventually("resubscribed") { await host.subscribes.filter { $0 == "session:chat-1" }.count == 2 }
    try await host.release("session:chat-1")
    await phoneEventually("current again") { model.chatCatchingUp == false }
    #expect(PhoneRoot.chatValues(of: model, workspaceID: "ws-1")?.blocks == shown)

    // Another chat of the workspace: nothing of the first one shows while it catches up.
    await host.set(session: phoneSession(chat: "chat-2"), for: "chat-2")
    await host.hold("session:chat-2")
    model.watchChat("chat-2", on: record.id)
    #expect(model.chatCatchingUp)
    #expect(PhoneRoot.chatValues(of: model, workspaceID: "ws-1")?.blocks.isEmpty == true)
    await model.stop()
}

@MainActor @Test func batches_approvalWatchLooksOncePerArray() async throws {
    let (model, _, record, _, folder) = try await batchesModel([], resetAt: 0)
    defer { folder.remove() }
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.chat.chatID == "chat-1" }
    let watch = ApprovalWatch(model: model)
    var looks = 0
    watch.changed = { looks += 1 }
    let ref = PhoneChatRef(recordID: record.id, chatID: "chat-1")
    let chat = { (event: BNAgentEvent) in ChatEvent.event(chatID: "chat-1", event) }

    var delta = BNAgentEvent()
    delta.itemID = "item-1"
    delta.itemDelta.text = "more"
    watch.received(recordID: record.id, [.catchingUp(chatID: "chat-1", true), .reset(chatID: "chat-1", phoneSession())])
    #expect(looks == 1)
    let turn = phoneTurn("turn-1", from: 1, status: .failed)
    watch.received(recordID: record.id, [chat(turn[0]), chat(phoneApproval("req-1", tool: "Bash", seq: 2)), chat(turn[1]), chat(delta)])
    #expect(looks == 2, "one look for the whole array")
    #expect(watch.follow(of: ref)?.approvals.map(\.requestID) == ["req-1"])
    #expect(watch.follow(of: ref)?.lastTurnFailed == true)
    watch.received(recordID: record.id, [chat(delta), chat(delta)])
    #expect(looks == 2, "streamed text alone: no look")
    watch.received(recordID: "rec-other", [chat(phoneApproval("req-2", tool: "Bash", seq: 9))])
    #expect(looks == 2, "a chat that is not followed: no look")
    await model.stop()
}
