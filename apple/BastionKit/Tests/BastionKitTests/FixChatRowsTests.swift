import Foundation
import Testing

@testable import BastionKit

// Fix wave, brief "kit", items 3 and 6: `ChatRows.make` keeps the parsed
// blocks of each item, formats with one formatter, finds the restore points
// and the models in one pass, and names the agent that starts.

private let utc = TimeZone(identifier: "UTC") ?? .gmt
private let posix = Locale(identifier: "en_US_POSIX")

private func item(_ id: String, _ kind: BNItemKind, text: String = "", model: String = "", synthetic: Bool = false) -> BNItem {
    var item = BNItem()
    item.itemID = id
    item.kind = kind
    item.text = text
    item.model = model
    item.synthetic = synthetic
    if kind == .userMessage {
        var block = BNPromptBlock()
        block.text = text
        item.blocks = [block]
    }
    return item
}

private func checkpoint(_ n: UInt32, _ kind: BNCheckpointKind, restored: Bool) -> BNCheckpointEvent {
    var checkpoint = BNCheckpointEvent()
    checkpoint.n = n
    checkpoint.kind = kind
    checkpoint.restored = restored
    return checkpoint
}

/// A long chat that mixes every entry the two lookups read, from a fixed seed.
private func mixedChat(entries count: Int) -> ChatState {
    var state = ChatState()
    state.chat.chatID = "c1"
    var seed: UInt64 = 42
    func next(_ bound: UInt64) -> UInt64 {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return (seed >> 33) % bound
    }
    let models = ["", "claude-opus-5-5", "claude-sonnet-5", "gpt-6"]
    for index in 0..<count {
        let turn = "t\(index / 7)"
        let body: ChatEntry.Body
        let id: String
        switch next(6) {
        case 0:
            id = "u\(index)"
            body = .item(item(id, .userMessage, text: "message \(index)", synthetic: next(4) == 0))
        case 1:
            let kinds: [BNCheckpointKind] = [.beforePrompt, .turnEnd, .beforeRestore]
            id = "checkpoint-\(index)"
            body = .checkpoint(checkpoint(UInt32(index), kinds[Int(next(3))], restored: next(5) == 0))
        case 2, 3:
            id = "a\(index)"
            body = .item(item(id, .assistantText, text: "answer \(index)", model: models[Int(next(4))]))
        case 4:
            var chatTurn = ChatTurn()
            var completed = BNTurnCompleted()
            completed.status = .completed
            chatTurn.completed = completed
            var usage = BNModelUsage()
            usage.model = models[Int(next(4))]
            chatTurn.usage = next(2) == 0 ? [usage] : []
            id = "turn-\(index)"
            body = .turn(chatTurn)
        default:
            var notice = BNNotice()
            notice.text = "notice \(index)"
            id = "notice-\(index)"
            body = .notice(notice)
        }
        state.entries.append(ChatEntry(id: id, turnID: turn, tsMs: 1_794_492_900_000 + UInt64(index) * 1000, body: body))
    }
    return state
}

/// The search of before the fix, for each user row: back from the last
/// entry with the ID.
private func oldRestorePoint(entries: [ChatEntry], forID id: String) -> UInt32? {
    guard let start = entries.lastIndex(where: { $0.id == id }) else { return nil }
    var index = start - 1
    while index >= 0 {
        switch entries[index].body {
        case .checkpoint(let checkpoint):
            if checkpoint.kind == .beforePrompt && !checkpoint.restored { return checkpoint.n }
        case .item(let item):
            if item.kind == .userMessage && !item.synthetic { return nil }
        default:
            break
        }
        index -= 1
    }
    return nil
}

/// The search of before the fix, for each turn end.
private func oldModelName(entry: ChatEntry, turn: ChatTurn, entries: [ChatEntry]) -> String {
    for candidate in entries.reversed() {
        if case .item(let item) = candidate.body, item.kind == .assistantText, candidate.turnID == entry.turnID, !item.model.isEmpty {
            return ModelChoices.name(item.model)
        }
    }
    if let first = turn.usage.first, !first.model.isEmpty { return ModelChoices.name(first.model) }
    return ""
}

@Test func fix_restorePointsAndModelsAreThoseOfTheOldSearch() {
    let state = mixedChat(entries: 1_500)
    let rows = ChatRows.make(state, timeZone: utc, locale: posix)
    var users = 0
    var ends = 0
    for row in rows {
        switch row {
        case .user(let user):
            users += 1
            #expect(user.restorePoint == oldRestorePoint(entries: state.entries, forID: user.id), "\(user.id)")
        case .turnEnd(let end):
            ends += 1
            guard let entry = state.entries.first(where: { $0.id == end.id }), case .turn(let turn) = entry.body else {
                Issue.record("no entry for \(end.id)")
                continue
            }
            #expect(end.model == oldModelName(entry: entry, turn: turn, entries: state.entries), "\(end.id)")
        default:
            break
        }
    }
    // The seed gives enough of each that the check means something.
    #expect(users > 100)
    #expect(ends > 100)
    #expect(rows.contains { if case .user(let user) = $0 { user.restorePoint != nil } else { false } })
}

@Test func fix_aTextThatGrowsIsParsedAgainAndNothingStale() {
    var state = ChatState()
    state.chat.chatID = "c1"
    let steps = ["# Plan", "# Plan\n\n- one", "# Plan\n\n- one\n- two **bold**", "# Plan\n\n- one\n- two **bold**\n\n```swift\nlet a = 1\n```"]
    for text in steps {
        state.entries = [
            ChatEntry(id: "fix-grow-a", turnID: "t1", tsMs: 0, body: .item(item("fix-grow-a", .assistantText, text: text))),
            ChatEntry(id: "fix-grow-u", turnID: "t1", tsMs: 0, body: .item(item("fix-grow-u", .userMessage, text: text))),
        ]
        let rows = ChatRows.make(state, timeZone: utc, locale: posix)
        let texts = rows.compactMap { if case .text(let row) = $0 { row.block } else { nil } }
        #expect(texts == ChatMarkdown.blocks(text), "the answer is the parse of its whole text: \(text)")
        let user = rows.compactMap { if case .user(let row) = $0 { row.blocks } else { nil } }
        #expect(user == [ChatMarkdown.blocks(text)], "the message of the owner too")
    }
    // The same ID with a shorter text, as after a reset: the new text wins.
    state.entries = [ChatEntry(id: "fix-grow-a", turnID: "t1", tsMs: 0, body: .item(item("fix-grow-a", .assistantText, text: "just this")))]
    let rows = ChatRows.make(state, timeZone: utc, locale: posix)
    #expect(rows.compactMap { if case .text(let row) = $0 { row.block } else { nil } } == ChatMarkdown.blocks("just this"))
}

@Test func fix_oneFormatterGivesTheTimesOfAFreshOne() async {
    let zones = [utc, TimeZone(identifier: "Europe/Paris") ?? utc, TimeZone(identifier: "Asia/Tokyo") ?? utc]
    let locales = [posix, Locale(identifier: "fr_FR"), Locale(identifier: "ja_JP")]
    let times: [UInt64] = [0, 1_794_492_900_000, 1_794_536_100_000]
    for zone in zones {
        for locale in locales {
            let fresh = DateFormatter()
            fresh.dateFormat = "h:mm a"
            fresh.timeZone = zone
            fresh.locale = locale
            for ms in times {
                #expect(ChatRows.time(ms, timeZone: zone, locale: locale) == fresh.string(from: Date(timeIntervalSince1970: Double(ms) / 1000)))
            }
        }
    }
    // Many callers at once share the formatter.
    let expected = ChatRows.time(1_794_492_900_000, timeZone: utc, locale: posix)
    let results = await withTaskGroup(of: String.self) { group in
        for _ in 0..<64 { group.addTask { ChatRows.time(1_794_492_900_000, timeZone: utc, locale: posix) } }
        return await group.reduce(into: []) { $0.append($1) }
    }
    #expect(results.allSatisfy { $0 == expected })
    #expect(expected == "2:15 PM")
}

private func startingText(agent: String, agents: [BNAgent]) -> String? {
    var state = ChatState()
    state.chat.chatID = "c1"
    state.chat.agent = agent
    state.chat.state = .starting
    let rows = ChatRows.make(state, nestedRuns: [], timeZone: utc, locale: posix, agents: agents)
    return rows.compactMap { if case .working(let row) = $0 { row.text } else { nil } }.first
}

@Test func fix_theStartingRowNamesTheAgentOfTheChat() {
    let registry = AgentSamples.agents
    #expect(startingText(agent: "codex", agents: registry) == "Starting Codex")
    #expect(startingText(agent: "opencode", agents: registry) == "Starting OpenCode")
    #expect(startingText(agent: "claude", agents: registry) == "Starting Claude Code", "the name of the host's list")
    #expect(startingText(agent: "", agents: registry) == "Starting Claude Code", "an empty agent is claude")
    // With no list: never Claude for another agent. From the check of wave 2 (lead, 25 Nov 2026): the name of the
    // kinds table, never "Claude" alone nor "Starting" alone.
    #expect(startingText(agent: "codex", agents: []) == "Starting \(AgentKinds.name(ofAgent: "codex", in: []))")
    #expect(startingText(agent: "my-agent", agents: registry) == "Starting my-agent", "an agent that the list does not hold")
    #expect(startingText(agent: "claude", agents: []) == "Starting \(AgentKinds.claude.name)")
    #expect(startingText(agent: "", agents: []) == "Starting \(AgentKinds.claude.name)", "an engine before part 5")
}
