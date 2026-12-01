import Foundation
import BastionKit

// Card A962. The sample's steps of the tour, on the fixture's workspace
// "Standings tie-break": the chat's asking turn as it streams, the answer
// that the approval gets (the tour's pointer, or the person's own click), and
// the command typed in the terminal with its lines. Everything here is data:
// nothing is sent to a host, and nothing runs on any Mac.

enum TourSample {
    /// The chat that asks, its request, and the item of its words.
    static let chatID = Fixture.chatIDs[0]
    static let requestID = "req-1"
    private static let wordsID = "text-2"
    private static let commandID = "tool-6"
    /// The two files the tour opens: the fix (at its line) and the route the command bar finds.
    static let fix = Fixture.reviewFile
    static let fixLine = 16
    static let route = "web/app/api/v1/fights/[id]/standings/route.ts"
    /// The terminal the tour types in, and the other one that joins it at the end.
    static let terminalID = "t-tests"

    // MARK: The chat

    /// The chat as it asks: the reference sample, its approval waiting.
    static func asking() -> ChatState { ChatSamples.reference() }

    /// What the agent says before it asks, as the reference has it.
    static var words: String {
        for entry in asking().entries where entry.id == wordsID {
            if case .item(let item) = entry.body { return item.text }
        }
        return ""
    }

    /// The chat before its turn says anything: the owner's message, and the agent at work.
    static func thinking() -> ChatState {
        var state = asking()
        state.entries.removeAll { $0.id == wordsID || $0.id == commandID }
        state.approvals = []
        state.chat.state = .running
        state.chat.pendingApprovals = 0
        return state
    }

    /// The turn as it streams: `said` of its words so far, as the host sends
    /// them (`item_started`, then one `item_delta` with the text so far).
    static func streaming(_ said: String) -> ChatState {
        var state = thinking()
        var item = BNItem()
        item.itemID = wordsID
        item.kind = .assistantText
        item.model = "claude-opus-5-5"
        var started = BNItemStarted()
        started.item = item
        ChatStore.apply(&state, event(.itemStarted(started), item: wordsID, seq: 0))
        var delta = BNItemDelta()
        delta.channel = .text
        delta.text = said
        delta.offset = 0
        ChatStore.apply(&state, event(.itemDelta(delta), item: wordsID, seq: 0))
        return state
    }

    /// The stops of the stream: the words so far, one more word at each.
    static func streamStops() -> [String] {
        let text = words
        var stops: [String] = []
        var index = text.startIndex
        while index < text.endIndex {
            guard let space = text[index...].firstIndex(of: " ") else {
                stops.append(text)
                break
            }
            stops.append(String(text[..<space]))
            index = text.index(after: space)
        }
        return stops
    }

    /// The approval answered. `allow`: the command runs on Home Mac; with
    /// `ran`, it is done and the agent says so. Denied: the agent says it did
    /// not run it. The answer is the tour's or the person's own; it goes to no host.
    static func answered(allow: Bool, ran: Bool) -> ChatState {
        var state = asking()
        var seq = state.lastSeq
        func stored(_ body: BNAgentEvent.OneOf_Body, item: String = "", after ms: UInt64) {
            seq += 1
            ChatStore.apply(&state, event(body, item: item, seq: seq, after: ms))
        }
        var resolved = BNApprovalResolved()
        resolved.requestID = requestID
        resolved.outcome = allow ? .allowOnce : .deny
        resolved.by = .user
        stored(.approvalResolved(resolved), after: 18_000)
        var server = command(status: allow ? .running : .failed)
        var updated = BNItemUpdated()
        updated.item = server
        stored(.itemUpdated(updated), item: commandID, after: 18_000)
        stored(.sessionState(session(.running)), after: 18_000)
        guard ran || !allow else { return state }
        if allow {
            server.status = .completed
            server.output = "> web@0.1.0 dev\n> next dev --port 3000\n\nready on http://localhost:3000"
            var done = BNItemCompleted()
            done.item = server
            stored(.itemCompleted(done), item: commandID, after: 19_800)
        }
        var reply = BNItem()
        reply.itemID = "text-3"
        reply.kind = .assistantText
        reply.model = "claude-opus-5-5"
        reply.text = allow ? "It runs on Home Mac now. Open `http://home-mac:3000` from this laptop or your phone." : "Okay, I did not run it. Tell me when you want me to."
        var said = BNItemCompleted()
        said.item = reply
        stored(.itemCompleted(said), item: reply.itemID, after: 22_000)
        var ended = BNTurnCompleted()
        ended.status = .completed
        ended.durationMs = 22_000
        ended.numTurns = 2
        stored(.turnCompleted(ended), after: 22_000)
        stored(.sessionState(session(.idle)), after: 22_000)
        return state
    }

    private static func command(status: BNToolStatus) -> BNItem {
        var item = BNItem()
        item.itemID = commandID
        item.kind = .toolCall
        item.name = "Bash"
        item.toolKind = .execute
        item.title = "the dev server"
        item.status = status
        return item
    }

    private static func session(_ value: BNSessionState) -> BNSessionStateChanged {
        var changed = BNSessionStateChanged()
        changed.state = value
        return changed
    }

    /// The second prompt of the reference, 12 Nov 2026 at 2:21:05 PM UTC: the times of the turn count from it.
    private static let secondPrompt: UInt64 = 1_794_493_265_000

    private static func event(_ body: BNAgentEvent.OneOf_Body, item: String, seq: UInt64, after ms: UInt64 = 4_000) -> BNAgentEvent {
        var event = BNAgentEvent()
        event.seq = seq
        if seq > 0 { event.rawRef.segment = 1 }
        event.tsMs = secondPrompt + ms
        event.turnID = "t2"
        event.itemID = item
        event.body = body
        return event
    }

    // MARK: The terminal

    /// The prompt of the tour's terminal, the web's: the folder in the green of Home Mac, then ❯. Short, so the
    /// command it is given holds on one line of the terminal in its default place.
    static let prompt = "\u{1B}[38;2;74;222;128mstandings-tie-break \u{1B}[38;2;108;108;115m❯ \u{1B}[38;2;244;244;245m"

    /// The lines the command prints: the fixture's lines of "tests" between its command and its next prompt.
    static var output: [String] {
        Array((Fixture.terminalLines[terminalID] ?? "").components(separatedBy: "\r\n").dropFirst().dropLast())
    }

    /// Everything the terminal shows once the command ran.
    static var ranAll: String {
        ([prompt + TourText.command] + output + [prompt]).joined(separator: "\r\n")
    }

    /// The line of the file where the fix is, as the editor shows the file: where a click on the fix in the diff
    /// opens it. (The sample's diff counts the new side from its own hunk, which the sample's file does not follow.)
    static var fixInFile: Int {
        let lines = Fixture.reviewFileText.components(separatedBy: "\n")
        return (lines.firstIndex { $0.contains("other > value") } ?? fixLine - 1) + 1
    }
}
