import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A966: the chat controller follows, in the background, each
// chat that waits on the owner and is not in front of a group, on every
// host, with the same watch and the same state as a chat in front; it lets
// go of it when it stops waiting, follows `ChatController.followMax` at
// most, and answers it with the guards of its card. The fixture window on
// the dock, never on the screen, joined to scripted hosts in memory
// (`A929Host`): "home" and "this" of `fixture.json`.

private let home = Fixture.workHostID
private let this = "this"

private func a966Workspace(_ id: String) -> PWWorkspace {
    var workspace = PWWorkspace()
    workspace.workspaceID = id
    workspace.name = id
    workspace.branch = "marc/\(id)"
    workspace.state = .ready
    return workspace
}

/// The record of a chat: waiting on an approval, or idle.
private func a966Record(_ id: String, in workspace: String = "w1", waits: Bool, active: UInt64 = 1, title: String? = nil) -> PWChat {
    var chat = PWChat()
    chat.chatID = id
    chat.workspaceID = workspace
    chat.agent = "claude"
    chat.title = title ?? id
    chat.createdMs = active
    chat.activeMs = active
    chat.state = waits ? .requiresAction : .idle
    chat.pendingApprovals = waits ? 1 : 0
    return chat
}

/// A request of part 3 ("Allow" and "Deny"); `server`: an engine
/// question; `choices`: a request of part 5.
private func a966Request(
    _ id: String, tool: String = "Bash", server: String = "", options: [PWApprovalOption] = [.allowOnce, .deny],
    choices: [(String, PWApprovalOption)] = [], cut: Bool = false
) -> PWApprovalRequested {
    var request = PWApprovalRequested()
    request.requestID = id
    request.toolName = tool
    request.title = "Run a command"
    request.inputJson = #"{"command":"npm test"}"#
    request.inputCut = cut
    request.options = options
    request.server = server
    request.choices = choices.map { id, kind in
        var choice = PWApprovalChoice()
        choice.id = id
        choice.label = id
        choice.kind = kind
        return choice
    }
    return request
}

/// The `answer_approval` that a host got, as one line, its message included.
private func a966Line(_ answer: PWAnswerApproval) -> String {
    "\(answer.chatID) \(answer.requestID) \(answer.decision) \(answer.choiceID)" + (answer.message.isEmpty ? "" : " \(answer.message)")
}

@MainActor
private final class A966Bench {
    let window: FixtureDock
    var hosts: [WorkHost]
    var links: [String: A929Host] = [:]
    private var readers: [Task<Void, Never>] = []
    private var gone: [A929Host] = []
    /// How many times the controller asked the window to draw again.
    var changes = 0
    /// True: the window does not draw again when the controller asks (a draw follows the hosts again).
    var holdsRedraws = false
    var chat: ChatController { window.chat }

    init(_ work: [String: [PWChat]], workspaces: [String] = ["w1"]) async throws {
        let model = try Fixture.shellModel()
        window = FixtureDock(model: model, state: WorkState())
        hosts = model.hosts.map { chip in
            var state = WorkState()
            if let chats = work[chip.id] {
                state.workspaces = workspaces.map(a966Workspace)
                state.chats = chats
            }
            return WorkHost(chip: chip, work: state)
        }
        for hostID in work.keys.sorted() {
            try await join(hostID)
        }
        window.work.hosts = { [weak self] in self?.hosts ?? [] }
        window.chat.hosts = { [weak self] in self?.hosts ?? [] }
        window.chat.connection = { [weak self] hostID in self?.links[hostID]?.connection }
        let redraw = window.chat.changed
        window.chat.changed = { [weak self] in
            self?.changes += 1
            if self?.holdsRedraws != true { redraw() }
        }
        window.refresh()
    }

    /// A new connection to a host in memory, whose chat events the controller reads.
    private func join(_ hostID: String) async throws {
        let link = try await A929Host()
        links[hostID] = link
        let connection = link.connection
        readers.append(
            Task { [weak self] in
                for await event in connection.chatEvents { self?.chat.receive(event, from: hostID) }
            })
    }

    /// Card A966b. The app replaces the connection of a host (`AppModel.machineAdded`):
    /// the old one stops, a new one to a new host in memory takes its place.
    func reconnect(_ hostID: String, redraw: Bool = true) async throws {
        if let old = links[hostID] {
            gone.append(old)
            await old.stop()
        }
        try await join(hostID)
        if redraw { window.refresh() }
    }

    /// Changes the work of a host, as its `host` stream does, and draws again.
    func put(_ hostID: String, _ change: (inout WorkState) -> Void) {
        guard let index = hosts.firstIndex(where: { $0.chip.id == hostID }) else { return }
        change(&hosts[index].work)
        window.refresh()
        window.root.layoutSubtreeIfNeeded()
    }

    func setRecord(_ hostID: String, _ record: PWChat) {
        put(hostID) { work in
            work.chats = work.chats.map { $0.chatID == record.chatID ? record : $0 }
        }
    }

    func subscribed(_ hostID: String) async -> [String] { await links[hostID]?.host.subscribed ?? [] }
    func unsubscribed(_ hostID: String) async -> [String] { await links[hostID]?.host.unsubscribed ?? [] }

    func answers(_ hostID: String) async -> [String] { await calls(hostID).map(a966Line) }

    /// The whole `answer_approval` commands that a host got.
    func calls(_ hostID: String) async -> [PWAnswerApproval] {
        await (links[hostID]?.host.commands ?? []).compactMap { command in
            if case .answerApproval(let answer)? = command.body { answer } else { nil }
        }
    }

    /// The first reset of the stream of a chat, then its approvals as events.
    func open(_ hostID: String, _ record: PWChat, _ requests: [PWApprovalRequested]) async throws {
        try await a35Until("the stream of \(record.chatID) on \(hostID)") { await subscribed(hostID).contains("session:\(record.chatID)") }
        await links[hostID]?.host.resetSession(record)
        for (index, request) in requests.enumerated() {
            await send(hostID, request, in: record.chatID, seq: UInt64(index + 1))
        }
        let ids = requests.map(\.requestID)
        try await a35Until("the approvals of \(record.chatID) on \(hostID)") {
            chat.heldState(ofChat: record.chatID, onHost: hostID)?.approvals.map(\.id) == ids
        }
    }

    func send(_ hostID: String, _ request: PWApprovalRequested, in chatID: String, seq: UInt64) async {
        var event = PWAgentEvent()
        event.seq = seq
        event.tsMs = 1_794_493_900_000 + seq
        event.itemID = "item-\(request.requestID)"
        event.body = .approvalRequested(request)
        await links[hostID]?.host.sendSession(event, of: chatID)
    }

    func stop() async {
        for link in links.values + gone { await link.stop() }
        for reader in readers { reader.cancel() }
    }
}

@MainActor
private func withA966(
    _ work: [String: [PWChat]], workspaces: [String] = ["w1"], _ test: @MainActor (A966Bench) async throws -> Void
) async throws {
    let bench = try await A966Bench(work, workspaces: workspaces)
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

// MARK: - Followed, read, answered

@MainActor @Test func a966_aChatThatStartsWaitingOutOfFrontIsFollowedAndAnsweredAsItsCardDoes() async throws {
    try await withA966([home: [a966Record("c1", waits: false)]]) { bench in
        let chat = bench.chat
        #expect(chat.followedChats.isEmpty, "an idle chat is not followed")
        #expect(await bench.subscribed(home).isEmpty)

        // It starts waiting, in no group's front: watched, with no pane.
        bench.setRecord(home, a966Record("c1", waits: true))
        let part3 = a966Request("r3")
        let engine = a966Request("re", server: "github", options: [.allowOnce, .allowAlways, .deny])
        let part5 = a966Request("r5", options: [.allowOnce, .denyAndStop], choices: [("yes", .allowOnce), ("no", .denyAndStop)])
        try await bench.open(home, a966Record("c1", waits: true), [part3, engine, part5])
        #expect(chat.followedChats == [ShownChat(hostID: home, workspaceID: "w1", chatID: "c1")])
        #expect(chat.slots["c1"] == nil, "no pane: no rows, no markdown")
        #expect(chat.heldState(ofChat: "c1", onHost: home)?.approvals.first?.request.toolName == "Bash")
        #expect(chat.heldState(ofChat: "c1", onHost: this) == nil, "keyed by host too")

        // Streamed text draws nothing; a stored event draws once.
        let before = bench.changes
        var started = PWAgentEvent()
        started.itemID = "item-text"
        started.body = .itemStarted(PWItemStarted.with { $0.item = PWItem.with { $0.itemID = "item-text"; $0.kind = .assistantText } })
        await bench.links[home]?.host.sendSession(started, of: "c1")
        var streamed = ""
        for index in 0..<20 {
            var delta = PWAgentEvent()
            delta.itemID = "item-text"
            let piece = "word \(index) "
            delta.body = .itemDelta(PWItemDelta.with { $0.channel = .text; $0.text = piece; $0.offset = UInt64(streamed.utf8.count) })
            streamed += piece
            await bench.links[home]?.host.sendSession(delta, of: "c1")
        }
        await bench.send(home, a966Request("r4"), in: "c1", seq: 4)
        try await a35Until("the fourth approval") { chat.heldState(ofChat: "c1", onHost: home)?.approvals.count == 4 }
        let text = chat.heldState(ofChat: "c1", onHost: home)?.entries.first { $0.id == "item-text" }.flatMap { entry -> String? in
            if case .item(let item) = entry.body { item.text } else { nil }
        }
        #expect(text == streamed, "every delta was taken")
        #expect(bench.changes - before == 1, "drawn \(bench.changes - before) times")

        // Each answer sends what the card's own action sends for the same button.
        let shown = ShownChat(hostID: home, workspaceID: "w1", chatID: "c1")
        let cases: [(String, ApprovalAnswer)] = [("r3", .decision(.allowOnce)), ("re", .decision(.allowAlways)), ("r5", .choice(id: "yes", kind: .allowOnce))]
        for (index, (request, answer)) in cases.enumerated() {
            #expect(chat.answer(request, with: answer, ofChat: "c1", onHost: home))
            chat.answer(request, with: answer, in: shown)
            try await a35Until("the two answers to \(request)") { await bench.answers(home).count == 2 * (index + 1) }
        }
        let sent = await bench.calls(home)
        let expected = cases.flatMap { request, answer -> [PWAnswerApproval] in
            let call = PWAnswerApproval.with {
                $0.chatID = "c1"
                $0.requestID = request
                switch answer {
                case .decision(let decision): $0.decision = decision
                case .choice(let id, let kind):
                    $0.decision = kind
                    $0.choiceID = id
                }
            }
            return [call, call]
        }
        #expect(sent == expected, "the whole command, the message included, as the card sends it")
        #expect(chat.answerError(ofChat: "c1", onHost: home) == nil)
    }
}

@MainActor @Test func a966_theAnswersOfAFollowedChatKeepTheGuardsOfItsCard() async throws {
    try await withA966([home: [a966Record("c1", waits: true)]]) { bench in
        let chat = bench.chat
        try await bench.open(
            home, a966Record("c1", waits: true),
            [
                a966Request("r3"),
                a966Request("cut", cut: true),
                a966Request("eng", server: "github", options: [.allowOnce, .allowAlways, .deny]),
                a966Request("eng-cut", server: "github", options: [.allowOnce, .allowAlways, .deny]).changed { $0.inputJson = #"{"cut":true}"# },
                a966Request("five", options: [.allowOnce, .denyAndStop], choices: [("yes", .allowOnce), ("no", .denyAndStop)], cut: true),
            ])
        @MainActor func answer(_ request: String, _ answer: ApprovalAnswer) -> Bool { chat.answer(request, with: answer, ofChat: "c1", onHost: home) }

        // "Always" only where the card offers it; nothing that allows a cut input.
        #expect(!answer("r3", .decision(.allowAlways)))
        #expect(!answer("r3", .decision(.allowSession)))
        #expect(!answer("r3", .choice(id: "yes", kind: .allowOnce)))
        #expect(!answer("cut", .decision(.allowOnce)))
        #expect(answer("cut", .decision(.deny)))
        #expect(answer("eng", .decision(.allowAlways)))
        #expect(!answer("eng-cut", .decision(.allowAlways)))
        #expect(!answer("eng-cut", .decision(.allowOnce)))
        #expect(answer("eng-cut", .decision(.deny)))
        #expect(!answer("five", .choice(id: "yes", kind: .allowOnce)), "an allowing choice of a cut input")
        #expect(!answer("five", .decision(.denyAndStop)), "the card sends the choice")
        #expect(!answer("five", .choice(id: "maybe", kind: .deny)))
        #expect(answer("five", .choice(id: "no", kind: .denyAndStop)))
        #expect(!answer("gone", .decision(.deny)), "a request that does not wait")
        #expect(!chat.answer("r3", with: .decision(.deny), ofChat: "c1", onHost: this), "the same chat on another host")

        // A workspace that moves: nothing.
        bench.put(home) { work in
            work.workspaces[0].state = .moving
            work.workspaces[0].movedToHostID = "host-studio"
        }
        #expect(chat.followedChats.count == 1, "still on this host while it moves")
        #expect(!answer("r3", .decision(.deny)))
        bench.put(home) { work in work.workspaces[0].state = .ready }
        #expect(answer("r3", .decision(.deny)))

        // The host got the answers that passed, in their order, and no other.
        try await a35Until("five answers") { await bench.answers(home).count == 5 }
        #expect(
            await bench.answers(home) == ["c1 cut deny ", "c1 eng allowAlways ", "c1 eng-cut deny ", "c1 five denyAndStop no", "c1 r3 deny "])
    }
}

// MARK: - Let go

@MainActor @Test func a966_aFollowedChatIsLetGoWhenItStopsWaiting() async throws {
    try await withA966([home: [a966Record("c1", waits: true), a966Record("c2", waits: true, active: 2)]]) { bench in
        let chat = bench.chat
        try await bench.open(home, a966Record("c1", waits: true), [a966Request("r1")])
        #expect(Set(chat.followedChats.map(\.chatID)) == ["c1", "c2"])

        bench.setRecord(home, a966Record("c1", waits: false))
        #expect(chat.followedChats.map(\.chatID) == ["c2"])
        #expect(chat.heldState(ofChat: "c1", onHost: home) == nil)
        #expect(!chat.answer("r1", with: .decision(.deny), ofChat: "c1", onHost: home))
        try await a35Until("c1 let go on its host") { await bench.unsubscribed(home) == ["session:c1"] }

        // It waits again: followed again, from a new reset.
        bench.setRecord(home, a966Record("c1", waits: true))
        try await a35Until("c1 watched again") { await bench.subscribed(home).filter { $0 == "session:c1" }.count == 2 }
        #expect(Set(chat.followedChats.map(\.chatID)) == ["c1", "c2"])
    }
}

// MARK: - In front

@MainActor @Test func a966_aChatInFrontIsNotWatchedTwiceAndKeepsWhatItsFollowHeld() async throws {
    try await withA966([home: [a966Record("c1", waits: true)]], workspaces: ["w1", "w2"]) { bench in
        let chat = bench.chat
        try await bench.open(home, a966Record("c1", waits: true), [a966Request("r1")])

        // It comes in front: its pane takes the followed state, with no new watch.
        bench.window.work.show(workspaceID: "w1", onHost: home)
        bench.window.refresh()
        bench.window.root.layoutSubtreeIfNeeded()
        try await a35Until("c1 in front") { chat.slots["c1"] != nil && chat.followedChats.isEmpty }
        #expect(chat.heldState(ofChat: "c1", onHost: home)?.approvals.map(\.id) == ["r1"])
        await bench.send(home, a966Request("r2"), in: "c1", seq: 2)
        try await a35Until("the pane gets the stream") { chat.heldState(ofChat: "c1", onHost: home)?.approvals.map(\.id) == ["r1", "r2"] }
        bench.window.refresh()
        #expect(await bench.subscribed(home) == ["session:c1"], "watched once")
        #expect(await bench.unsubscribed(home).isEmpty)
        #expect(chat.followedChats.isEmpty)

        // The accessor answers a chat in front too, through its card's path.
        #expect(chat.answer("r2", with: .decision(.deny), ofChat: "c1", onHost: home))
        #expect(!chat.answer("r2", with: .decision(.allowAlways), ofChat: "c1", onHost: home))
        try await a35Until("the answer") { await bench.answers(home) == ["c1 r2 deny "] }

        // It leaves the front while it waits: followed again, on the same watch.
        bench.window.work.show(workspaceID: "w2", onHost: home)
        bench.window.refresh()
        bench.window.root.layoutSubtreeIfNeeded()
        try await a35Until("c1 out of front") { chat.slots["c1"] == nil }
        #expect(chat.followedChats == [ShownChat(hostID: home, workspaceID: "w1", chatID: "c1")])
        #expect(chat.heldState(ofChat: "c1", onHost: home)?.approvals.map(\.id) == ["r1", "r2"])
        await bench.send(home, a966Request("r3"), in: "c1", seq: 3)
        try await a35Until("the follow gets the stream") { chat.heldState(ofChat: "c1", onHost: home)?.approvals.count == 3 }
        #expect(await bench.subscribed(home) == ["session:c1"], "still watched once")
        #expect(await bench.unsubscribed(home).isEmpty)
    }
}

// MARK: - Two hosts

@MainActor @Test func a966_theSameChatAndRequestOnTwoHostsDoNotMix() async throws {
    try await withA966([home: [a966Record("c1", waits: true, title: "On home")], this: [a966Record("c1", waits: true, title: "On this")]]) { bench in
        let chat = bench.chat
        try await bench.open(home, a966Record("c1", waits: true, title: "On home"), [a966Request("r1", tool: "Bash")])
        try await bench.open(this, a966Record("c1", waits: true, title: "On this"), [a966Request("r1", tool: "Edit")])
        #expect(chat.followedChats.count == 2)
        #expect(chat.heldState(ofChat: "c1", onHost: home)?.chat.title == "On home")
        #expect(chat.heldState(ofChat: "c1", onHost: this)?.chat.title == "On this")
        #expect(chat.heldState(ofChat: "c1", onHost: home)?.approvals.first?.request.toolName == "Bash")
        #expect(chat.heldState(ofChat: "c1", onHost: this)?.approvals.first?.request.toolName == "Edit")

        #expect(chat.answer("r1", with: .decision(.deny), ofChat: "c1", onHost: this))
        #expect(chat.answer("r1", with: .decision(.allowOnce), ofChat: "c1", onHost: home))
        try await a35Until("one answer on each host") {
            let there = await bench.answers(this).count
            let here = await bench.answers(home).count
            return there == 1 && here == 1
        }
        #expect(await bench.answers(this) == ["c1 r1 deny "])
        #expect(await bench.answers(home) == ["c1 r1 allowOnce "])

        // One stops waiting: only its host lets it go.
        bench.setRecord(home, a966Record("c1", waits: false, title: "On home"))
        #expect(chat.followedChats == [ShownChat(hostID: this, workspaceID: "w1", chatID: "c1")])
        try await a35Until("home lets go") { await bench.unsubscribed(home) == ["session:c1"] }
        #expect(await bench.unsubscribed(this).isEmpty)
        #expect(chat.heldState(ofChat: "c1", onHost: this)?.chat.title == "On this")
    }
}

// MARK: - The cap

@MainActor @Test func a966_theCapHoldsAndTheLongestWaitsComeFirst() async throws {
    #expect(ChatController.followMax == 8)
    // Ten chats wait; the oldest waits are c1 to c8.
    let records = (1...10).map { a966Record("c\($0)", waits: true, active: UInt64($0)) }
    try await withA966([home: records.reversed()]) { bench in
        let chat = bench.chat
        let first = (1...8).map { "c\($0)" }
        #expect(Set(chat.followedChats.map(\.chatID)) == Set(first))
        try await a35Until("eight streams") { await bench.subscribed(home).count == 8 }
        #expect(Set(await bench.subscribed(home)) == Set(first.map { "session:\($0)" }))

        // Another draw follows no more.
        bench.window.refresh()
        #expect(chat.followedChats.count == 8)

        // One stops waiting: its place goes to the next that waits longest.
        bench.setRecord(home, a966Record("c3", waits: false, active: 3))
        #expect(Set(chat.followedChats.map(\.chatID)) == Set(first.filter { $0 != "c3" } + ["c9"]))
        try await a35Until("c3 let go, c9 watched") {
            let gone = await bench.unsubscribed(home)
            let watched = await bench.subscribed(home)
            return gone == ["session:c3"] && watched.last == "session:c9"
        }
        #expect(await bench.subscribed(home).count == 9)
    }
}

extension PWApprovalRequested {
    fileprivate func changed(_ change: (inout PWApprovalRequested) -> Void) -> PWApprovalRequested {
        var copy = self
        change(&copy)
        return copy
    }
}

// MARK: - Card A966b

@MainActor @Test func a966b_aReplayWhileBehindDrawsOnceAndAnswersWaitForIt() async throws {
    try await withA966([home: [a966Record("c1", waits: true)]]) { bench in
        let chat = bench.chat
        try await bench.open(home, a966Record("c1", waits: true), [a966Request("r1")])
        #expect(!chat.isBehind(ofChat: "c1", onHost: home), "current after its reset")

        // Behind (the connection lost, then a replay): nothing is answered, and the replay draws nothing.
        chat.receive(.catchingUp(chatID: "c1", true), from: home)
        #expect(chat.isBehind(ofChat: "c1", onHost: home))
        #expect(!chat.answer("r1", with: .decision(.deny), ofChat: "c1", onHost: home))
        let before = bench.changes
        for seq in 2...21 { await bench.send(home, a966Request("r\(seq)"), in: "c1", seq: UInt64(seq)) }
        try await a35Until("the replay") { chat.heldState(ofChat: "c1", onHost: home)?.approvals.count == 21 }
        #expect(bench.changes == before, "no draw during the replay")

        // Current again: one draw, and the answers go.
        chat.receive(.catchingUp(chatID: "c1", false), from: home)
        #expect(bench.changes - before == 1)
        #expect(chat.answer("r21", with: .decision(.deny), ofChat: "c1", onHost: home))
        try await a35Until("the answer") { await bench.answers(home) == ["c1 r21 deny "] }
    }
}

@MainActor @Test func a966b_aStreamThatFailedIsNotWatchedAgainUntilItsHostConnectsAgain() async throws {
    try await withA966([home: [a966Record("c1", waits: true), a966Record("c2", waits: true, active: 2)]]) { bench in
        let chat = bench.chat
        try await bench.open(home, a966Record("c1", waits: true), [a966Request("r1")])
        try await a35Until("c2 watched") { await bench.subscribed(home).contains("session:c2") }

        // NOT_FOUND: let go, and not watched again at the next draws.
        chat.receive(.streamFailed(chatID: "c1", code: .notFound, message: "no such chat"), from: home)
        #expect(chat.followedChats.map(\.chatID) == ["c2"])
        bench.window.refresh()
        bench.window.refresh()
        #expect(chat.followedChats.map(\.chatID) == ["c2"])
        try await a35Until("c1 let go") { await bench.unsubscribed(home) == ["session:c1"] }
        #expect(await bench.subscribed(home).filter { $0 == "session:c1" }.count == 1)

        // Another code: the connection keeps the watch; so does the follow.
        chat.receive(.streamFailed(chatID: "c2", code: .staleEpoch, message: "later"), from: home)
        #expect(chat.followedChats.map(\.chatID) == ["c2"])

        // The host connects again: both are followed on the new connection.
        try await bench.reconnect(home)
        try await a35Until("both watched on the new connection") { Set(await bench.subscribed(home)) == ["session:c1", "session:c2"] }
        #expect(Set(chat.followedChats.map(\.chatID)) == ["c1", "c2"])
    }
}

@MainActor @Test func a966b_aReconnectFollowsAgainOnTheNewConnectionAndNothingGoesToTheOld() async throws {
    try await withA966([home: [a966Record("c1", waits: true)]]) { bench in
        let chat = bench.chat
        try await bench.open(home, a966Record("c1", waits: true), [a966Request("r1")])
        let old = try #require(bench.links[home])

        // The connection is replaced; before the next draw, the follow is on the old one: no answer.
        bench.holdsRedraws = true
        try await bench.reconnect(home, redraw: false)
        #expect(!chat.answer("r1", with: .decision(.deny), ofChat: "c1", onHost: home))
        // Not only because the old stream fell behind when it stopped: on the old connection, no answer either way.
        try await a35Until("the old stream is behind") { chat.isBehind(ofChat: "c1", onHost: home) }
        chat.receive(.catchingUp(chatID: "c1", false), from: home)
        #expect(chat.followedChats.map(\.chatID) == ["c1"] && chat.heldState(ofChat: "c1", onHost: home) != nil, "still the old follow")
        #expect(!chat.answer("r1", with: .decision(.deny), ofChat: "c1", onHost: home))
        bench.holdsRedraws = false

        // The next draw follows it on the new one, from its reset there.
        bench.window.refresh()
        try await bench.open(home, a966Record("c1", waits: true), [a966Request("r1")])
        #expect(chat.followedChats.map(\.chatID) == ["c1"])
        #expect(chat.answer("r1", with: .decision(.deny), ofChat: "c1", onHost: home))
        try await a35Until("the answer on the new connection") { await bench.answers(home) == ["c1 r1 deny "] }
        let oldCalls = await old.host.commands.filter { if case .answerApproval? = $0.body { true } else { false } }
        #expect(oldCalls.isEmpty)
    }
}

@MainActor @Test func a966b_aWorkspaceMovedOrArchivedWhileFollowedIsLetGo() async throws {
    try await withA966([home: [a966Record("c1", waits: true), a966Record("c2", in: "w2", waits: true, active: 2)]], workspaces: ["w1", "w2"]) { bench in
        let chat = bench.chat
        try await a35Until("both watched") { await bench.subscribed(home).count == 2 }
        #expect(chat.followedChats.count == 2)

        bench.put(home) { work in
            work.workspaces[0].state = .moved
            work.workspaces[0].movedToHostID = "host-studio"
        }
        #expect(chat.followedChats.map(\.chatID) == ["c2"])
        try await a35Until("c1 let go") { await bench.unsubscribed(home) == ["session:c1"] }

        bench.put(home) { work in work.workspaces[1].state = .archived }
        #expect(chat.followedChats.isEmpty)
        try await a35Until("c2 let go") { await bench.unsubscribed(home) == ["session:c1", "session:c2"] }
    }
}

@MainActor @Test func a966b_aWaitingChatThatLeavesTheFrontWithTheCapFullIsLetGo() async throws {
    // Eight wait in w1; c9 waits in w2, and comes in front.
    let records = (1...8).map { a966Record("c\($0)", waits: true, active: UInt64($0)) } + [a966Record("c9", in: "w2", waits: true, active: 9)]
    try await withA966([home: records], workspaces: ["w1", "w2", "w3"]) { bench in
        let chat = bench.chat
        bench.window.work.show(workspaceID: "w2", onHost: home)
        bench.window.refresh()
        bench.window.root.layoutSubtreeIfNeeded()
        try await a35Until("c9 in front, eight followed") { chat.slots["c9"] != nil && chat.followedChats.count == 8 }
        try await a35Until("nine streams") { await bench.subscribed(home).count == 9 }

        // It leaves the front: no place for it, so its watch ends.
        bench.window.work.show(workspaceID: "w3", onHost: home)
        bench.window.refresh()
        bench.window.root.layoutSubtreeIfNeeded()
        try await a35Until("c9 out of front") { chat.slots["c9"] == nil }
        #expect(chat.followedChats.count == 8 && !chat.followedChats.contains { $0.chatID == "c9" })
        try await a35Until("c9 let go") { await bench.unsubscribed(home) == ["session:c9"] }
    }
}

@MainActor @Test func a966b_theSameChatIDInFrontOnOneHostAndFollowedOnAnotherDoNotMix() async throws {
    try await withA966([home: [a966Record("c1", waits: true, title: "On home")], this: [a966Record("c1", waits: true, title: "On this")]]) { bench in
        let chat = bench.chat
        bench.window.work.show(workspaceID: "w1", onHost: home)
        bench.window.refresh()
        bench.window.root.layoutSubtreeIfNeeded()
        try await a35Until("home's c1 in front") { chat.slots["c1"]?.chat.hostID == home }
        #expect(chat.followedChats == [ShownChat(hostID: this, workspaceID: "w1", chatID: "c1")])
        try await bench.open(home, a966Record("c1", waits: true, title: "On home"), [a966Request("r1", tool: "Bash")])
        try await bench.open(this, a966Record("c1", waits: true, title: "On this"), [a966Request("r1", tool: "Edit")])
        #expect(await bench.subscribed(home) == ["session:c1"])
        #expect(await bench.subscribed(this) == ["session:c1"])
        #expect(chat.heldState(ofChat: "c1", onHost: home)?.chat.title == "On home")
        #expect(chat.heldState(ofChat: "c1", onHost: this)?.approvals.first?.request.toolName == "Edit")

        #expect(chat.answer("r1", with: .decision(.deny), ofChat: "c1", onHost: this))
        #expect(chat.answer("r1", with: .decision(.allowOnce), ofChat: "c1", onHost: home))
        try await a35Until("one answer on each host") {
            let there = await bench.answers(this)
            let here = await bench.answers(home)
            return there == ["c1 r1 deny "] && here == ["c1 r1 allowOnce "]
        }
    }
}
