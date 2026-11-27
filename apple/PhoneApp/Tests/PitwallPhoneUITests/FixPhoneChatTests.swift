import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Fix wave, brief "kit", items 2, 4 and 5: a stop that cannot leave says so
// and is never queued; the chat of the phone takes the parsed blocks of the
// rows (no second parse, no search of the chat for each row) and is rebuilt
// only when its own state changes; `ChatText` keeps one entry per item.

private let utc = TimeZone(identifier: "UTC") ?? .gmt
private let posix = Locale(identifier: "en_US_POSIX")

private func entry(_ id: String, _ kind: PWItemKind, texts: [String], attachment: String? = nil) -> ChatEntry {
    var item = PWItem()
    item.itemID = id
    item.kind = kind
    if kind == .assistantText {
        item.text = texts.joined()
    } else {
        item.blocks = texts.map { text in
            var block = PWPromptBlock()
            block.text = text
            return block
        }
        if let attachment {
            var block = PWPromptBlock()
            block.attachment.path = attachment
            block.attachment.mediaType = "image/png"
            item.blocks.append(block)
        }
    }
    return ChatEntry(id: id, turnID: "t1", tsMs: 1_794_492_900_000, body: .item(item))
}

/// The chat blocks of before the fix, for the messages of the owner and the
/// texts of the agent: each text item parsed again from its text, found by a
/// search of the entries.
private func oldBlocks(_ rows: [ChatRow], state: ChatState) -> [PhoneChatEntry] {
    func item(_ id: String) -> PWItem? {
        for entry in state.entries where entry.id == id {
            if case .item(let item) = entry.body { return item }
        }
        return nil
    }
    var blocks: [PhoneChatEntry] = []
    for row in rows {
        switch row {
        case .user(let user):
            let text = (item(user.id)?.blocks ?? []).compactMap { block -> String? in
                if case .text(let text)? = block.block { return text }
                return nil
            }.joined(separator: "\n")
            blocks.append(PhoneChatEntry(id: user.id, block: .owner(time: user.time, text: text)))
        case .text(let text):
            guard text.id.hasSuffix("#0") else { continue }
            let itemID = String(text.id.dropLast(2))
            for (index, block) in ChatText.blocks(item(itemID)?.text ?? "").enumerated() {
                blocks.append(PhoneChatEntry(id: "\(itemID)#\(index)", block: block))
            }
        default:
            Issue.record("a row of another kind: \(row.id)")
        }
    }
    return blocks
}

private let richText = """
    # Plan for **the** fix

    Read [the docs](https://example.com/docs) or https://example.com/raw, not [this](javascript:alert(1)).

    - one
    - two with `code`
      - nested
    1. first
    2. second

    ---

    | name | state |
    |---|---|
    | a | done |
    | b | open |

    ```swift
    let answer = 42
    ```

    > A quote with `code`.
    """

private func mixedChat() -> ChatState {
    var state = ChatState()
    state.chat.chatID = "chat-fix"
    let many = (1...12).map { "Paragraph \($0) of a long answer." }.joined(separator: "\n\n")
    state.entries = [
        entry("fix-u1", .userMessage, texts: ["First **line**", "Second block\n\nwith a gap"], attachment: ".context/attachments/x/shot.png"),
        entry("fix-a1", .assistantText, texts: [richText]),
        entry("fix-a2", .assistantText, texts: ["- ends\n- in a list"]),
        entry("fix-a3", .assistantText, texts: ["- starts\n- in a list\n\nthen text"]),
        entry("fix-a#4", .assistantText, texts: [many]),
        entry("fix-a5", .assistantText, texts: ["   \n "]),
        entry("fix-u2", .userMessage, texts: ["Use `make` and *stars*"]),
        entry("fix-a6", .assistantText, texts: ["Plain answer."]),
    ]
    return state
}

@MainActor @Test func fix_phoneChatBlocksAreThoseOfTheSecondParse() {
    let state = mixedChat()
    let rows = ChatRows.make(state, timeZone: utc, locale: posix)
    let new = PhoneRoot.chatBlocks(rows, state: state, chatID: "chat-fix", machine: .home, answers: [:], failed: [])
    #expect(new == oldBlocks(rows, state: state))
    #expect(new.contains { $0.id == "fix-a#4#11" }, "an item of more than ten blocks, with a # in its ID")
    #expect(new.filter { $0.id.hasPrefix("fix-a2#") }.count == 1, "a list at the end of one item")
    #expect(new.filter { $0.id.hasPrefix("fix-a3#") }.count == 2, "and one at the start of the next stay apart")
    if case .owner(_, let text) = new.first?.block {
        #expect(text == "First **line**\nSecond block\n\nwith a gap", "the owner's text as typed")
    } else {
        Issue.record("the first block is not the owner's")
    }

    // While an answer streams, every step is the parse of its whole text.
    var streaming = state
    for end in stride(from: 10, through: richText.count, by: 37) {
        streaming.entries[1] = entry("fix-a1", .assistantText, texts: [String(richText.prefix(end))])
        let rows = ChatRows.make(streaming, timeZone: utc, locale: posix)
        #expect(PhoneRoot.chatBlocks(rows, state: streaming, chatID: "chat-fix", machine: .home, answers: [:], failed: []) == oldBlocks(rows, state: streaming))
    }
}

@MainActor @Test func fix_theBlocksOfTheChatFollowItsStateAndItsAnswers() {
    var state = mixedChat()
    var request = PWApprovalRequested()
    request.requestID = "req-1"
    request.toolName = "Bash"
    state.entries.append(ChatEntry(id: "fix-tool", turnID: "t1", tsMs: 0, body: .item({
        var item = PWItem()
        item.itemID = "fix-tool"
        item.kind = .toolCall
        return item
    }())))
    state.approvals = [ChatApproval(itemID: "fix-tool", request: request)]
    func input(_ state: ChatState, answers: [PhoneApprovalKey: PhoneApprovalAnswer] = [:], failed: Set<PhoneApprovalKey> = []) -> PhoneRoot.ChatBlocksInput {
        PhoneRoot.ChatBlocksInput(chatID: "chat-fix", state: state, machine: .home, answers: answers, failed: failed, timeZone: utc, locale: posix)
    }
    func direct(_ input: PhoneRoot.ChatBlocksInput) -> [PhoneChatEntry] {
        PhoneRoot.chatBlocks(
            ChatRows.make(input.state, timeZone: input.timeZone, locale: input.locale), state: input.state, chatID: input.chatID,
            machine: input.machine, answers: input.answers, failed: input.failed)
    }
    let first = input(state)
    #expect(PhoneRoot.chatBlocks(of: first) == direct(first))
    #expect(PhoneRoot.chatBlocks(of: first) == direct(first), "the same input again")

    let key = PhoneApprovalKey(chatID: "chat-fix", requestID: "req-1")
    let answered = input(state, answers: [key: PhoneApprovalAnswer(decision: .allowOnce, choiceID: "")])
    let blocks = PhoneRoot.chatBlocks(of: answered)
    #expect(blocks == direct(answered))
    #expect(blocks.contains { if case .approval(let card) = $0.block { card.answering != nil } else { false } }, "an answer on its way shows")
    let failed = input(state, failed: [key])
    #expect(PhoneRoot.chatBlocks(of: failed) == direct(failed))

    state.entries.append(entry("fix-a7", .assistantText, texts: ["A new answer."]))
    let grown = input(state)
    #expect(PhoneRoot.chatBlocks(of: grown) == direct(grown))
    #expect(PhoneRoot.chatBlocks(of: grown).contains { $0.id == "fix-a7#0" }, "an event of the chat shows")
}

@Test func fix_chatTextKeepsOneEntryForAnItemThatGrows() {
    var text = ""
    for word in (0..<300).map({ "word\($0) " }) {
        text += word
        if text.count % 7 == 0 { text += "\n\n- item **\(text.count)**\n" }
        let markdown = ChatMarkdown.blocks(text)
        #expect(ChatText.blocks(item: "fix-grow", markdown: markdown) == ChatText.blocks(markdown: markdown))
    }
    // The same item with other blocks, as after a reset: never the old ones.
    let other = ChatMarkdown.blocks("Something else")
    #expect(ChatText.blocks(item: "fix-grow", markdown: other) == [.agentText([.plain("Something else")])])
    #expect(ChatText.blocks(text) == ChatText.blocks(markdown: ChatMarkdown.blocks(text)))
}

// MARK: - Stop while the host is not connected (item 2)

@MainActor private final class FixStops {
    var count = 0
}

@MainActor @Test func fix_stopWithTheHostAwaySaysSoAndSendsNothing() {
    let stops = FixStops()
    let actions = ChatActions(
        back: {}, openTerminal: {}, selectChat: { _ in }, send: { _ in }, stop: { stops.count += 1 }, answer: { _, _, _, _ in },
        loadOlder: {})
    var values = ChatValues.sample
    values.chatID = "chat-a"
    values.running = true
    values.connected = false
    var composer = ChatComposer()
    composer.stop(chat: "chat-a", values: values, actions: actions)
    #expect(stops.count == 0, "nothing is sent while the host is away")
    #expect(composer.showsStopError(chat: "chat-a"))
    #expect(composer.stopWasAsked(chat: "chat-a") == false, "Stop stays on")
    #expect(composer.showsStopError(chat: "chat-b") == false, "by chat")
    ChatScreen.stop(values: values, actions: actions)
    #expect(stops.count == 0, "the rule of the button too")
    #expect(ChatScreen.stopFailedLine == "The turn was not stopped: your Mac is not connected.")

    composer.connected(chat: "chat-a")
    #expect(composer.showsStopError(chat: "chat-a") == false, "the line goes when the host is back")
    values.connected = true
    composer.stop(chat: "chat-a", values: values, actions: actions)
    #expect(stops.count == 1, "connected: one stop")
    #expect(composer.showsStopError(chat: "chat-a") == false)
}

private actor FixGate {
    private(set) var down = false
    func set(down: Bool) { self.down = down }
}

/// The dialer of the tests, but a dial fails while the gate is down: a host
/// that cannot be reached.
private struct FixDownDialer: TransportDialer {
    let inner: PhoneTestDialer
    let gate: FixGate
    var endpoint: URL? { inner.endpoint }

    func dial() async throws -> any Transport {
        if await gate.down { throw TransportError.notConnected("the host is down") }
        return try await inner.dial()
    }
}

@MainActor @Test func fix_aStopWhileTheHostIsAwayIsNeverSentLater() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    let gate = FixGate()
    await host.set(snapshot: phoneSnapshot(chatState: .running))
    await host.set(session: phoneSession(), for: "chat-1")
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { FixDownDialer(inner: PhoneTestDialer(host: host, url: $0), gate: gate) }, hasTailnet: { true },
        timing: phoneTestTiming, makeTerminalSurface: PhoneTerminalModel.makeSurface)
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("current") { model.chatCatchingUp == false && model.chat?.state.chat.chatID == "chat-1" }
    #expect(PhoneRoot.chatValues(of: model, recordID: record.id, workspaceID: "ws-1")?.connected == true)

    // The host goes away. The owner taps Stop.
    await gate.set(down: true)
    await host.dropAll()
    await phoneEventually("not connected") { model.hosts.first?.state != .ready }
    #expect(PhoneRoot.chatValues(of: model, recordID: record.id, workspaceID: "ws-1")?.connected == false, "the screen knows")
    model.interruptChat()

    // Much later the host is back: the stop of before must not stop what runs now.
    await gate.set(down: false)
    await phoneEventually("ready again") { model.hosts.first?.state == .ready }
    await phoneEventually("current again") { model.chatCatchingUp == false }
    try await model.send("after")
    let commands = await host.commands
    #expect(commands.contains { if case .sendPrompt = $0 { true } else { false } })
    #expect(!commands.contains { if case .interruptChat = $0 { true } else { false } }, "the stop was not queued")
    await model.stop()
}

// MARK: - A cancelled command is no failure (item 1, on the phone)

@MainActor @Test func fix_aPhotoLoadCancelledByItsTileIsNoFailure() async {
    // `Connection.run` now ends a cancelled caller with `CancellationError`,
    // as a tile that scrolls away cancels its load.
    let cache = IdeaPhotoCache(bytes: { _ in
        try await Task.sleep(for: .seconds(30))
        return Data()
    })
    let load = Task { await cache.load("fix-photo", .thumb) }
    try? await Task.sleep(for: .milliseconds(50))
    load.cancel()
    await load.value
    #expect(cache.failed.isEmpty, "the tile does not show a failure; it loads again when it comes back")

    // A load that fails on its own still marks the tile.
    let broken = IdeaPhotoCache(bytes: { _ in throw CancellationError() })
    await broken.load("fix-photo", .thumb)
    #expect(broken.failed == ["fix-photo"])
}
