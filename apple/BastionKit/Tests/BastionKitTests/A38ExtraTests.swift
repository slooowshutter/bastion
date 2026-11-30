import Foundation
import Testing

@testable import BastionKit

// Own tests of card A38: what the acceptance tests do not reach.

private func delta(_ text: String, at offset: UInt64, item: String = "exec-1", channel: BNDeltaChannel = .output, seq: UInt64 = 0) -> BNAgentEvent {
    var event = BNAgentEvent()
    event.seq = seq
    event.turnID = "t1"
    event.itemID = item
    event.itemDelta.channel = channel
    event.itemDelta.text = text
    event.itemDelta.offset = offset
    return event
}

private func item(_ state: ChatState, _ id: String) -> BNItem? {
    for entry in state.entries where entry.id == id {
        if case .item(let item) = entry.body { return item }
    }
    return nil
}

@Test func a38_aStoredOutputDeltaCountsAsATransientOne() {
    var state = AgentSamples.codexState()
    let before = state.lastSeq
    ChatStore.apply(&state, delta("one\n", at: 0, seq: before + 1))
    ChatStore.apply(&state, delta("two\n", at: 4, seq: before + 2))
    #expect(item(state, "exec-1")?.output == "one\ntwo\n")
    #expect(state.lastSeq == before + 2)
    // The same stored number again changes nothing.
    ChatStore.apply(&state, delta("two\n", at: 4, seq: before + 2))
    #expect(item(state, "exec-1")?.output == "one\ntwo\n")
    // Its row does not become a row that streams.
    #expect(state.entries.first { $0.id == "exec-1" }?.isStreaming == false)
}

@Test func a38_anOutputDeltaDoesNotChangeAnAssistantText() {
    var state = ChatState()
    var started = BNAgentEvent()
    started.turnID = "t1"
    started.itemID = "msg-1"
    started.itemStarted.item.itemID = "msg-1"
    started.itemStarted.item.kind = .assistantText
    started.itemStarted.item.text = "Hello"
    ChatStore.apply(&state, started)
    ChatStore.apply(&state, delta("output", at: 0, item: "msg-1"))
    #expect(item(state, "msg-1")?.text == "Hello")
    #expect(item(state, "msg-1")?.output == "")
    // Its own channel still works, so the output delta did not touch what is held.
    ChatStore.apply(&state, delta(" there", at: 0, item: "msg-1", channel: .text))
    #expect(item(state, "msg-1")?.text == "Hello there")
}

@Test func a38_prependOfAPageWithoutTheToolCallKeepsItsOutput() {
    var state = ChatState()
    var reset = BNSessionReset()
    reset.chat = AgentSamples.codexChat
    reset.seq = 5
    ChatStore.reset(&state, reset)
    var updated = BNAgentEvent()
    updated.seq = 6
    updated.turnID = "t1"
    updated.itemID = "exec-1"
    updated.itemUpdated.item = AgentSamples.runningTest
    ChatStore.apply(&state, updated)
    ChatStore.apply(&state, delta("héllo\n", at: 0))
    let held = "héllo\n".utf8.count

    var page = BNAgentEvent()
    page.seq = 5
    page.turnID = "t1"
    page.sessionState.state = .running
    #expect(ChatStore.prepend(&state, [page]))
    #expect(item(state, "exec-1")?.output == "héllo\n")

    // The count is of bytes: 7, not 6 characters.
    ChatStore.apply(&state, delta("next\n", at: UInt64(held)))
    #expect(item(state, "exec-1")?.output == "héllo\nnext\n")
}
