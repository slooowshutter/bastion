import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

#if os(macOS)
import AppKit
#endif

// Tests of card A1901 (to-do 24, CONTRACTS-3.md 5.11) on the phone: the same
// retry line as on the Mac above the composer, its threshold, its end at the
// next frame of the model, and nothing of it in "Needs you".

private let at: UInt64 = 1_794_493_380_000

private func retry(_ attempt: UInt32, wait: UInt64) -> PWApiRetry {
    var retry = PWApiRetry()
    retry.attempt = attempt
    retry.maxRetries = 15
    retry.retryDelayMs = wait
    retry.errorStatus = 529
    retry.error = "overloaded"
    return retry
}

private func state(_ tries: [(PWApiRetry, UInt64)], then more: [PWAgentEvent.OneOf_Body] = []) -> ChatState {
    var state = ChatState()
    var seq: UInt64 = 0
    for (event, ts) in tries {
        seq += 1
        var stored = PWAgentEvent()
        stored.seq = seq
        stored.tsMs = ts
        stored.body = .apiRetry(event)
        ChatStore.apply(&state, stored)
    }
    for body in more {
        seq += 1
        var stored = PWAgentEvent()
        stored.seq = seq
        stored.tsMs = at
        stored.body = body
        ChatStore.apply(&state, stored)
    }
    return state
}

@Test func a1901_theChatShowsTheLineFromThreeSecondsOrTheSecondTry() throws {
    #expect(PhoneRoot.retryRow(of: ChatState()) == nil)
    #expect(PhoneRoot.retryRow(of: state([(retry(1, wait: 509), at)])) == nil, "a first quick retry does not flash")
    let row = try #require(PhoneRoot.retryRow(of: state([(retry(1, wait: 509), at - 1_000), (retry(2, wait: 4_000), at)])))
    #expect(row.tries.count == 2)
    #expect(RetryLineBar.text(row, at: Date(timeIntervalSince1970: Double(at) / 1000)) == "Retrying (2/15) · Anthropic is overloaded · next try in 4 s")
    #expect(RetryLineBar.text(row, at: Date(timeIntervalSince1970: Double(at + 1_500) / 1000)) == "Retrying (2/15) · Anthropic is overloaded · next try in 3 s")
    #expect(PhoneRoot.retryRow(of: state([(retry(1, wait: 3_000), at)])) != nil)
}

@Test func a1901_theLineGoesAtTheNextFrameOfTheModel() {
    var completed = PWItemCompleted()
    completed.item.itemID = "text-1"
    completed.item.kind = .assistantText
    #expect(PhoneRoot.retryRow(of: state([(retry(3, wait: 8_000), at)], then: [.itemCompleted(completed)])) == nil)
    #expect(PhoneRoot.retryRow(of: state([(retry(3, wait: 8_000), at)], then: [.turnCompleted(PWTurnCompleted())])) == nil)
}

/// Review fix: the line wakes at each second of the countdown, as the Mac's
/// timer does, and no more once it says "trying now".
@MainActor @Test func a1901_theCountdownTicksEachSecondThenStopsAtTryingNow() {
    let start = Date(timeIntervalSince1970: Double(at) / 1000)
    let ticks = Array(RetryTicks(attempt: ChatRetry.Try(retry: retry(3, wait: 2_500), tsMs: at)).entries(from: start, mode: .normal))
    #expect(ticks.count == 4, "the start, then 2, 1 and trying now: \(ticks)")
    #expect(ticks.first == start)
    let shown = ticks.map { RetryLineBar.text(RetryRow(newest: ChatRetry.Try(retry: retry(3, wait: 2_500), tsMs: at), tries: [], key: ""), at: $0) }
    #expect(shown.map { $0.components(separatedBy: " · ").last ?? "" } == ["next try in 3 s", "next try in 2 s", "next try in 1 s", "trying now"])
    let due = Date(timeIntervalSince1970: Double(at + 2_500) / 1000)
    #expect(Array(RetryTicks(attempt: ChatRetry.Try(retry: retry(3, wait: 2_500), tsMs: at)).entries(from: due, mode: .normal)) == [due])
    #expect(Array(RetryTicks(attempt: ChatRetry.Try(retry: retry(2, wait: 0), tsMs: at)).entries(from: start, mode: .normal)) == [start])
}

@Test func a1901_aRetryIsNothingThatNeedsYou() {
    var chat = PWChat()
    chat.chatID = "c"
    chat.state = .running
    chat.retry = retry(5, wait: 16_000)
    #expect(PhoneRoot.dot(of: chat, facts: [:]) == .working, "it keeps working; nothing in Needs you")
}

#if os(macOS)
/// The picture of the chat that retries holds the line in amber, in the
/// lower half of the screen, and at the size of the phone.
@MainActor @Test func a1901_theRetryLineIsDrawnInAmberAboveTheComposer() throws {
    let amber = drawnColor(PhoneTheme.Color.amber)
    let bitmap = try #require(NSBitmapImageRep(data: try PhoneSnapshot.png(of: .chatRetry)))
    #expect(bitmap.pixelsWide == 1206 && bitmap.pixelsHigh == 2622)
    var lit = 0
    for y in stride(from: bitmap.pixelsHigh / 2, to: bitmap.pixelsHigh, by: 3) {
        for x in stride(from: 0, to: bitmap.pixelsWide / 2, by: 2) {
            guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            if phoneNear((Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255)), amber, 12) { lit += 1 }
        }
    }
    #expect(lit > 20, "the line is amber: \(lit)")
    #expect(PhoneChatSample.retry.tries.count == 3)
    #expect(RetryLineBar.text(PhoneChatSample.retry, at: PhoneChatSample.retryNow) == "Retrying (3/15) · Anthropic is overloaded · next try in 8 s")
}
#endif
