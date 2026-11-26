import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Fix wave "mac", items 2 and 3 (25 Nov 2026). Each streamed event of a chat
// read the hosts and sorted the chats of its workspace about six times, and
// walked every entry of the chat for its dot; while the window was key it
// also wrote the seen position to the defaults at each event. Now one read
// of the hosts per event, the dot reads the last turn from the end, and the
// seen position is written at most once a second.

/// The dot as `ChatController.dot(of:)` made it before: every turn of the
/// chat listed, then the last one read.
private func dotAsBefore(_ record: PWChat, _ state: ChatState, seenSeq: UInt64) -> AgentDot {
    var chat = record
    chat.state = state.sessionState
    chat.lastSeq = max(chat.lastSeq, state.lastSeq)
    chat.pendingApprovals = UInt32(clamping: state.approvals.count)
    let turns = state.entries.compactMap { entry -> ChatTurn? in
        if case .turn(let turn) = entry.body { return turn }
        return nil
    }
    return AgentDot.of(chat: chat, seenSeq: seenSeq, lastTurnFailed: turns.last?.status == .failed)
}

/// A turn that ended with `status`, as the entry of a chat.
private func turn(_ id: String, _ status: PWTurnStatus) -> ChatEntry {
    var completed = PWTurnCompleted()
    completed.status = status
    var turn = ChatTurn()
    turn.completed = completed
    return ChatEntry(id: "turn-\(id)", turnID: id, tsMs: 1_794_493_391_000, body: .turn(turn))
}

@MainActor @Test func fix_aChatsDotFromItsLastTurnIsTheDotOfTheWholeList() throws {
    let window = try FixtureDock.chat()
    let chat = window.chat
    let records = chat.chats(ofWorkspace: Fixture.chatWorkspaceID, onHost: Fixture.workHostID)
    let samples = Fixture.chatStates()
    var seen: Set<AgentDot> = []
    var checked = 0
    for record in records {
        guard let sample = samples[record.chatID] else { continue }
        // Idle with nothing to answer, so a failed last turn shows.
        var idle = sample
        idle.chat.state = .idle
        idle.approvals = []
        var lastFailed = idle
        lastFailed.entries += [turn("t8", .completed), turn("t9", .failed)]
        var earlierFailed = idle
        earlierFailed.entries += [turn("t8", .failed), turn("t9", .completed)]
        var empty = idle
        empty.entries = []
        for variant in [sample, idle, lastFailed, earlierFailed, empty] {
            chat.sampleState = { $0 == record.chatID ? variant : samples[$0] }
            let dot = chat.dot(of: record)
            #expect(dot == dotAsBefore(record, variant, seenSeq: 0), "\(record.title)")
            seen.insert(dot)
            checked += 1
        }
    }
    #expect(checked >= 10)
    #expect(seen.contains(.error) && seen.count > 1, "the variants reach a failed last turn and another dot: \(seen)")
}

/// A chat of the sample workspace that no sample state holds: its rows come from its stream.
private func liveChat() -> PWChat {
    var chat = PWChat()
    chat.chatID = "chat-live"
    chat.workspaceID = Fixture.chatWorkspaceID
    chat.agent = "claude"
    chat.account = "a"
    chat.model = "opus"
    chat.title = "Live chat"
    chat.createdMs = 1_794_493_390_000
    chat.activeMs = chat.createdMs
    chat.state = .idle
    return chat
}

private func textEvent(_ seq: UInt64) -> PWAgentEvent {
    var completed = PWItemCompleted()
    completed.item.itemID = "m\(seq)"
    completed.item.kind = .assistantText
    completed.item.text = "Line \(seq)."
    var event = PWAgentEvent()
    event.seq = seq
    event.turnID = "t1"
    event.tsMs = 1_794_493_391_000 + seq
    event.body = .itemCompleted(completed)
    return event
}

@MainActor
private final class Count {
    var value = 0
}

@MainActor @Test func fix_aStreamedEventReadsTheHostsOnce() async throws {
    try await withA35 { bench in
        // Seen at once, so the dot stays and no event draws the whole window.
        bench.chat.windowIsKey = { true }
        let live = liveChat()
        a35ChangeWork(bench) { $0.chats.append(live) }
        bench.chat.send(ChatTabsAction.select(live.chatID))
        bench.layout()
        try await a35Until("the live chat is watched") { await bench.host.subscribed.contains("session:\(live.chatID)") }
        await bench.host.resetSession(live)
        try await a35Until("the live chat has its stream") { bench.chat.state.chat.chatID == live.chatID }

        let reads = Count()
        let hosts = bench.chat.hosts
        bench.chat.hosts = {
            reads.value += 1
            return hosts()
        }
        let hostID = try #require(bench.chat.shown?.hostID)
        let events: UInt64 = 20
        // Each event handled at once, as the connection hands it over: one read of the hosts in it, where each lookup read them again before.
        for seq in 1...events {
            let before = reads.value
            bench.chat.receive(ChatEvent.event(chatID: live.chatID, textEvent(seq)), from: hostID)
            #expect(reads.value - before <= 1, "\(reads.value - before) reads of the hosts for event \(seq)")
        }
        #expect(bench.chat.state.lastSeq == events)
        #expect(bench.chat.state.entries.count >= Int(events), "every line is in the chat")
    }
}

/// Defaults that count the writes of each key.
private final class CountingDefaults: UserDefaults {
    nonisolated(unsafe) var writes: [String: Int] = [:]

    override func set(_ value: Int, forKey defaultName: String) {
        set(value as Any?, forKey: defaultName)
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        writes[defaultName, default: 0] += 1
        super.set(value, forKey: defaultName)
    }
}

/// The fixture chat window with its own defaults, and the chat in front seen while the window is key.
@MainActor
private func seenBench() throws -> (window: FixtureDock, defaults: CountingDefaults, suite: String, chatID: String) {
    let suite = "pitwall.test.fixseen.\(UUID().uuidString)"
    let defaults = try #require(CountingDefaults(suiteName: suite))
    let window = try FixtureDock.chat(defaults: defaults)
    window.chat.windowIsKey = { true }
    let chatID = try #require(window.chat.shown?.chatID)
    return (window, defaults, suite, chatID)
}

@MainActor @Test func fix_theSeenPositionIsWrittenAtMostOnceASecondWhileAChatStreams() async throws {
    let (window, defaults, suite, chatID) = try seenBench()
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let key = "pitwall.chat.seen.\(chatID)"
    let base = window.chat.hosts()
    var last: UInt64 = 0
    // Fifty events in a row, each a newer last event of the chat in front.
    for step in 1...50 {
        var hosts = base
        for index in hosts.indices {
            for chat in hosts[index].work.chats.indices where hosts[index].work.chats[chat].chatID == chatID {
                hosts[index].work.chats[chat].lastSeq = 1_000 + UInt64(step)
                last = hosts[index].work.chats[chat].lastSeq
            }
        }
        let fixed = hosts
        window.chat.hosts = { fixed }
        window.chat.markSeen()
    }
    #expect(defaults.writes[key] == 1, "the first one at once, the others wait: \(defaults.writes[key] ?? 0)")
    #expect(defaults.integer(forKey: key) == 1_001)
    try await a35Until("the last position is written at the end of the second") { defaults.integer(forKey: key) == Int(last) }
    #expect(defaults.writes[key] == 2)
    // A position that does not change is not written again.
    window.chat.markSeen()
    window.chat.saveSeen()
    #expect(defaults.writes[key] == 2)
}

@MainActor @Test func fix_theKeysOfAChatGoWithItAndOfAWorkspaceWithItsRemovalOrArchive() throws {
    let (window, defaults, suite, chatID) = try seenBench()
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let chat = window.chat
    let workspaceID = Fixture.chatWorkspaceID
    let others = chat.chats(ofWorkspace: workspaceID, onHost: Fixture.workHostID).map(\.chatID).filter { $0 != chatID }
    let other = try #require(others.first)
    for id in [chatID, other] {
        defaults.set(5, forKey: "pitwall.chat.seen.\(id)")
        defaults.set("a draft", forKey: "pitwall.chat.draft.\(id)")
    }
    defaults.set(chatID, forKey: "pitwall.chat.selected.\(workspaceID)")
    func event(_ body: PWHostEvent.OneOf_Event) -> PWHostMessage {
        var message = PWHostMessage()
        message.hostEvent.event = body
        return message
    }

    // A chat that the host removed: its seen position and draft go, the others stay.
    var removed = PWRemoved()
    removed.id = other
    chat.receive(event(.chatRemoved(removed)), from: Fixture.workHostID)
    #expect(defaults.object(forKey: "pitwall.chat.seen.\(other)") == nil && defaults.object(forKey: "pitwall.chat.draft.\(other)") == nil)
    #expect(defaults.integer(forKey: "pitwall.chat.seen.\(chatID)") == 5)

    // Archived: only its selected chat goes. "Restore" brings its chats back as they were.
    var workspace = try #require(chat.selection()).workspace
    workspace.state = .archived
    chat.receive(event(.workspaceUpserted(workspace)), from: Fixture.workHostID)
    #expect(defaults.object(forKey: "pitwall.chat.selected.\(workspaceID)") == nil)
    #expect(defaults.integer(forKey: "pitwall.chat.seen.\(chatID)") == 5 && defaults.string(forKey: "pitwall.chat.draft.\(chatID)") == "a draft")

    // Removed: the seen positions and drafts of its chats go too.
    removed.id = workspaceID
    chat.receive(event(.workspaceRemoved(removed)), from: Fixture.workHostID)
    #expect(defaults.object(forKey: "pitwall.chat.seen.\(chatID)") == nil && defaults.object(forKey: "pitwall.chat.draft.\(chatID)") == nil)
}

// From the check of the "mac" work: a move keeps the IDs, and "Remove the old copy" removes the chats and the
// workspace from the source host while the destination still lists them. Their keys stay: the chats do not all
// turn unread, the selection stays, and a draft that was not sent is kept.
@MainActor @Test func dyn_aMoveCleanupKeepsTheKeysThatTheOtherHostStillLists() throws {
    let (window, defaults, suite, chatID) = try seenBench()
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let chat = window.chat
    let workspaceID = Fixture.chatWorkspaceID
    // The destination: the second host of the window, with the moved workspace and its chats.
    var hosts = chat.hosts()
    let source = try #require(hosts.firstIndex { $0.chip.id == Fixture.workHostID })
    let destination = try #require(hosts.indices.first { $0 != source })
    hosts[destination].work.workspaces += hosts[source].work.workspaces.filter { $0.workspaceID == workspaceID }
    hosts[destination].work.chats += hosts[source].work.chats.filter { $0.workspaceID == workspaceID }
    let both = hosts
    chat.hosts = { both }
    defaults.set(5, forKey: "pitwall.chat.seen.\(chatID)")
    defaults.set("a draft", forKey: "pitwall.chat.draft.\(chatID)")
    defaults.set(chatID, forKey: "pitwall.chat.selected.\(workspaceID)")
    func event(_ body: PWHostEvent.OneOf_Event) -> PWHostMessage {
        var message = PWHostMessage()
        message.hostEvent.event = body
        return message
    }
    var removed = PWRemoved()
    removed.id = chatID
    chat.receive(event(.chatRemoved(removed)), from: Fixture.workHostID)
    removed.id = workspaceID
    chat.receive(event(.workspaceRemoved(removed)), from: Fixture.workHostID)
    #expect(defaults.integer(forKey: "pitwall.chat.seen.\(chatID)") == 5)
    #expect(defaults.string(forKey: "pitwall.chat.draft.\(chatID)") == "a draft")
    #expect(defaults.string(forKey: "pitwall.chat.selected.\(workspaceID)") == chatID)

    // Gone from the destination too: now they go.
    chat.hosts = { [hosts[source]] }
    removed.id = chatID
    chat.receive(event(.chatRemoved(removed)), from: Fixture.workHostID)
    removed.id = workspaceID
    chat.receive(event(.workspaceRemoved(removed)), from: Fixture.workHostID)
    #expect(defaults.object(forKey: "pitwall.chat.seen.\(chatID)") == nil && defaults.object(forKey: "pitwall.chat.draft.\(chatID)") == nil)
    #expect(defaults.object(forKey: "pitwall.chat.selected.\(workspaceID)") == nil)
}
