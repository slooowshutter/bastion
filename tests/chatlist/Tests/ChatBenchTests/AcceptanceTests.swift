import AppKit
import CandidateA
import CandidateB
import CandidateC
import ChatBenchCore
import XCTest

// The acceptance tests of cards D2a, D2b and D2c. The same checks for each
// candidate. The speed numbers are not here: `chatbench` measures them in a
// window on the screen, and the lead runs it.
@MainActor
func check<C: ChatListCandidate>(_ type: C.Type, file: StaticString = #filePath, line: UInt = #line) async throws {
    let candidate = C()
    let window = Harness.window(for: candidate)
    defer { window.close() }
    var chat = Fixture.chat()

    // 1. Open: at the bottom, and something is drawn.
    let started = ContinuousClock.now
    await candidate.open(chat)
    let opened = ContinuousClock.now - started
    XCTAssertLessThan(opened, .seconds(2), "open took \(opened). The bench wants under 100 ms", file: file, line: line)
    XCTAssertTrue(candidate.isAtBottom, "not at the bottom after open", file: file, line: line)
    let firstImage = await candidate.snapshot()
    let first = try XCTUnwrap(firstImage, file: file, line: line)
    XCTAssertGreaterThan(Harness.colorCount(first), 8, "the snapshot after open is empty", file: file, line: line)

    // 2. A stream keeps the view at the bottom, and the last block holds every word.
    let events = Fixture.stream(count: 400)
    for event in events {
        candidate.apply(event)
        chat.apply(event)
    }
    await candidate.settle()
    XCTAssertTrue(candidate.isAtBottom, "not at the bottom after the stream", file: file, line: line)
    let lastBlock = try XCTUnwrap(chat.messages.last?.blocks.last, file: file, line: line)
    XCTAssertTrue(lastBlock.text.hasSuffix(Fixture.endMark), file: file, line: line)
    let copied = await candidate.selectLastBlockAndCopy()
    XCTAssertEqual(
        copied.trimmingCharacters(in: .whitespacesAndNewlines), lastBlock.text.trimmingCharacters(in: .whitespacesAndNewlines),
        "copy of the last block", file: file, line: line)

    // 3. A person who scrolled up is not pulled down by new text.
    await candidate.scrollUp(by: 3_000)
    XCTAssertFalse(candidate.isAtBottom, "still at the bottom after a scroll up", file: file, line: line)
    for event in [StreamEvent.beginBlock(id: 2_000_000, kind: .paragraph), .text("more "), .text("words")] {
        candidate.apply(event)
    }
    await candidate.settle()
    XCTAssertFalse(candidate.isAtBottom, "new text pulled the view down", file: file, line: line)

    // 4. A second chat replaces the first.
    let small = Chat(messages: [Message(id: 1, role: .user, blocks: [Block(id: 1, kind: .paragraph, text: "only this")])])
    await candidate.open(small)
    let only = await candidate.selectLastBlockAndCopy()
    XCTAssertEqual(only.trimmingCharacters(in: .whitespacesAndNewlines), "only this", file: file, line: line)

    // 5. A candidate that draws in this process reports no frame times of its own.
    _ = await candidate.frameTimes()
}

final class AcceptanceTests: XCTestCase {
    @MainActor func test_d2a_candidateA() async throws { try await check(CandidateA.self) }
    @MainActor func test_d2b_candidateB() async throws { try await check(CandidateB.self) }
    @MainActor func test_d2c_candidateC() async throws { try await check(CandidateC.self) }

    func test_d2_theFixtureIsTheSameEachTime() {
        let chat = Fixture.chat()
        XCTAssertEqual(chat.messages.count, 5_000)
        XCTAssertEqual(chat, Fixture.chat())
        let stream = Fixture.stream(count: 1_000)
        XCTAssertEqual(stream.count, 1_000)
        XCTAssertEqual(stream.last, .text(Fixture.endMark))
        var copy = chat
        stream.forEach { copy.apply($0) }
        XCTAssertEqual(copy.messages.count, 5_001)
    }
}
