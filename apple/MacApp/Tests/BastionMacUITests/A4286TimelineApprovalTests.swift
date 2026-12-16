import BastionKit
import Testing
@testable import BastionMacUI

@Test func a4286_onlyOneHeldPendingToolCanSupplyAWaitTime() throws {
    let chat = a959Chat("chat", "work", minutesAgo: 1)
    var state = a959Asking(chat, said: "Earlier", [a959Request("ask")])
    let request = try #require(state.approvals.first)
    let item = BNItem.with {
        $0.kind = .toolCall
        $0.itemID = request.itemID
        $0.toolKind = .read
        $0.status = .awaitingApproval
    }
    func entry(_ item: BNItem, turn: String = "current") -> ChatEntry {
        ChatEntry(id: request.itemID, turnID: turn, tsMs: chat.activeMs, body: .item(item))
    }
    let pending = entry(item)
    state.entries.append(pending)
    let verified = try #require(FeedWait.pending(in: state))
    #expect(verified.entry == pending && verified.first == request)
    var changed = state
    changed.approvals.append(request)
    #expect(FeedWait.pending(in: changed) == nil)
    changed = state
    changed.entries.append(pending)
    #expect(FeedWait.pending(in: changed) == nil)
    changed = state
    changed.entries.append(ChatEntry(id: "new", turnID: "later", tsMs: chat.activeMs,
                                    body: .item(.with { $0.itemID = "new"; $0.kind = .assistantText })))
    #expect(FeedWait.pending(in: changed) == nil)
    for change: (inout BNItem) -> Void in [
        { $0.status = .completed }, { $0.status = .declined }, { $0.redacted = true },
        { $0.itemID = "another" }, { $0.kind = .assistantText },
    ] {
        var other = item
        change(&other)
        changed = state
        changed.entries = [entry(other)]
        #expect(FeedWait.pending(in: changed) == nil)
    }
}
