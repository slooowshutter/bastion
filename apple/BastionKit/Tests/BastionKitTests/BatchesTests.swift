import Foundation
import Testing
import os

@testable import BastionKit

// `AsyncStream.batches()`: every element once, in order, and a busy reader
// gets what waited in one array.

@Test func batches_keepEveryElementInOrder() async {
    let (source, input) = AsyncStream<Int>.makeStream()
    for n in 0..<1000 { input.yield(n) }
    input.finish()
    var seen: [Int] = []
    for await batch in source.batches() {
        #expect(!batch.isEmpty)
        seen += batch
    }
    #expect(seen == Array(0..<1000))
}

@Test func batches_aMainActorReaderThatRendersTakesFewArrays() async {
    let (source, input) = AsyncStream<Int>.makeStream()
    for n in 0..<3000 { input.yield(n) }
    input.finish()
    let arrays = await Task { @MainActor in
        var arrays = 0
        for await _ in source.batches() {
            arrays += 1
            // A render of 5 ms per array, as the chat pane costs.
            usleep(5_000)
        }
        return arrays
    }.value
    // One array per event before: 3,000 renders.
    #expect(arrays < 20)
}

@Test func batches_aBusyReaderGetsWhatWaitedInOneArray() async {
    let (source, input) = AsyncStream<Int>.makeStream()
    var iterator = source.batches().makeAsyncIterator()
    input.yield(1)
    #expect(await iterator.next() == [1])
    // The reader is busy while 500 more arrive.
    for n in 2...501 { input.yield(n) }
    try? await Task.sleep(for: .milliseconds(100))
    #expect(await iterator.next() == Array(2...501))
    input.finish()
    #expect(await iterator.next() == nil)
}

// `ChatModel.receive([ChatEvent])`: the same state as one by one, and one
// change for the view.

@MainActor @Test func batches_chatModelTakesAnArrayAsOneChange() throws {
    let url = try #require(URL(string: "ws://127.0.0.1:9"))
    let connection = Connection(dialer: WebSocketDialer(url: url), credentials: Credentials(deviceID: "d", token: "t", build: "b"))
    var reset = BNSessionReset()
    reset.seq = 0
    var events: [ChatEvent] = [.reset(chatID: "c", reset)]
    for seq in UInt64(1)...300 {
        var item = BNItem()
        item.itemID = "i\(seq)"
        item.kind = .assistantText
        item.text = "text \(seq)"
        var started = BNItemStarted()
        started.item = item
        var event = BNAgentEvent()
        event.seq = seq
        event.turnID = "t1"
        event.itemID = item.itemID
        event.body = .itemStarted(started)
        events.append(.event(chatID: "c", event))
    }
    events.append(.event(chatID: "other", BNAgentEvent()))

    let oneByOne = ChatModel(chatID: "c", connection: connection)
    for event in events { oneByOne.receive(event) }
    let batched = ChatModel(chatID: "c", connection: connection)
    let changes = OSAllocatedUnfairLock(initialState: 0)
    withObservationTracking { _ = batched.state } onChange: { changes.withLock { $0 += 1 } }
    batched.receive(events)
    #expect(batched.state == oneByOne.state)
    #expect(batched.state.lastSeq == 300)
    #expect(changes.withLock { $0 } == 1)
}
