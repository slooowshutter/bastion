import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A6: the input path. CONTRACTS.md section 12.

private func bytes(_ text: String) -> Data { Data(text.utf8) }

@Test func a06_inputLeavesInOrder() {
    var queue = InputQueue()
    #expect(queue.isEmpty)
    queue.enqueue(bytes("l"), now: 10.0)
    queue.enqueue(bytes("s"), now: 10.1)
    queue.enqueue(bytes("\r"), now: 10.2)
    #expect(!queue.isEmpty)
    let drained = queue.drain(now: 10.3)
    #expect(drained.droppedOld == 0)
    #expect(drained.payloads.reduce(Data(), +) == bytes("ls\r"))
    #expect(queue.isEmpty)
    #expect(queue.drain(now: 10.4) == DrainedInput(payloads: [], droppedOld: 0), "what was drained is never returned again")
}

@Test func a06_keysOlderThanTwoSecondsAreDropped() {
    var queue = InputQueue()
    queue.enqueue(bytes("old1"), now: 100.0)
    queue.enqueue(bytes("old2"), now: 100.5)
    queue.enqueue(bytes("edge"), now: 101.0)
    queue.enqueue(bytes("new"), now: 102.5)
    let drained = queue.drain(now: 103.0)
    #expect(drained.droppedOld == 2, "the entries of 3.0 and 2.5 seconds ago")
    #expect(drained.payloads.reduce(Data(), +) == bytes("edgenew"), "an entry of exactly 2 seconds is sent")
    #expect(queue.isEmpty)
}

@Test func a06_theLimitIsTheLimitOfTheContract() {
    #expect(Limits.inputMaxAge == 2)
    var short = InputQueue(maxAge: 0.5)
    short.enqueue(bytes("a"), now: 1.0)
    short.enqueue(bytes("b"), now: 1.6)
    let drained = short.drain(now: 2.0)
    #expect(drained.droppedOld == 1)
    #expect(drained.payloads == [bytes("b")])
}

@Test func a06_everythingOldMeansNothingIsSent() {
    var queue = InputQueue()
    queue.enqueue(bytes("rm -rf build\r"), now: 0)
    let drained = queue.drain(now: 60)
    #expect(drained == DrainedInput(payloads: [], droppedOld: 1))
    #expect(queue.isEmpty)
}

@Test func a06_aNewEpochDropsEverything() {
    var queue = InputQueue()
    queue.enqueue(bytes("a"), now: 1)
    queue.enqueue(bytes("b"), now: 1)
    queue.enqueue(bytes("c"), now: 1)
    #expect(queue.dropAll() == 3)
    #expect(queue.isEmpty)
    #expect(queue.dropAll() == 0)
    #expect(queue.drain(now: 1) == DrainedInput(payloads: [], droppedOld: 0), "no old input reaches a new process")
}

@Test func a06_aLargePasteIsCutIntoFrames() {
    var queue = InputQueue()
    let paste = Data((0..<(Limits.maxTerminalPayload * 2 + 10)).map { UInt8($0 % 251) })
    queue.enqueue(bytes("x"), now: 5)
    queue.enqueue(paste, now: 5)
    let drained = queue.drain(now: 5)
    #expect(drained.payloads.allSatisfy { !$0.isEmpty && $0.count <= Limits.maxTerminalPayload })
    #expect(drained.payloads.reduce(Data(), +) == bytes("x") + paste, "no byte is lost or moved")
    #expect(drained.payloads.count <= 4)

    var edge = InputQueue()
    edge.enqueue(Data(repeating: 7, count: Limits.maxTerminalPayload), now: 5)
    #expect(edge.drain(now: 5).payloads.map(\.count) == [Limits.maxTerminalPayload], "a paste of exactly the limit is one frame")
}

@Test func a06_emptyInputAddsNothing() {
    var queue = InputQueue()
    queue.enqueue(Data(), now: 1)
    #expect(queue.isEmpty)
    #expect(queue.dropAll() == 0)
}

@Test func a06_theNotice() {
    #expect(InputQueue.notice(droppedOld: 0) == nil)
    #expect(InputQueue.notice(droppedOld: 1) == "1 key was not sent, because it waited too long.")
    #expect(InputQueue.notice(droppedOld: 5) == "5 keys were not sent, because they waited too long.")
}

@Test func a06_shiftEnterBytes() {
    #expect(SpecialKeys.shiftEnter == Data([0x1b, 0x0d]))
}
