import Foundation
import Testing

@testable import BastionKit

// Extra tests of card A6. They cover what A06InputQueueTests.swift leaves
// open: a long run of one-byte entries must leave as few payloads as the
// limit allows, in order, and a `drain` between two `enqueue` calls never
// returns a byte twice.

private func a06extraBytes(_ text: String) -> Data { Data(text.utf8) }

@Test func a06_tenThousandOneByteEntriesLeaveAsFewPayloadsInOrder() {
    var queue = InputQueue()
    let count = 10_000
    let expected = Data((0..<count).map { UInt8($0 % 251) })
    for offset in 0..<count {
        queue.enqueue(Data([UInt8(offset % 251)]), now: 0)
    }
    #expect(!queue.isEmpty)

    let drained = queue.drain(now: 0)
    #expect(drained.droppedOld == 0)
    #expect(queue.isEmpty)

    let fewest = (count + Limits.maxTerminalPayload - 1) / Limits.maxTerminalPayload
    #expect(drained.payloads.count == fewest, "one byte per entry does not waste a frame")
    #expect(drained.payloads.allSatisfy { !$0.isEmpty && $0.count <= Limits.maxTerminalPayload })
    #expect(drained.payloads.reduce(Data(), +) == expected, "the order of the entries is kept")
}

@Test func a06_aDrainBetweenTwoEnqueuesNeverReturnsAByteTwice() {
    var queue = InputQueue()
    var sent = Data()

    for step in 0..<5 {
        queue.enqueue(a06extraBytes("a\(step)"), now: 0)
        let drained = queue.drain(now: 0)
        #expect(drained.droppedOld == 0)
        for payload in drained.payloads {
            sent.append(payload)
        }
        queue.enqueue(a06extraBytes("b\(step)"), now: 0)
        let second = queue.drain(now: 0)
        #expect(second.droppedOld == 0)
        for payload in second.payloads {
            sent.append(payload)
        }
    }

    let expected = Data((0..<5).flatMap { [a06extraBytes("a\($0)"), a06extraBytes("b\($0)")] }.reduce(Data(), +))
    #expect(sent == expected, "every byte left exactly once, in order")
}
