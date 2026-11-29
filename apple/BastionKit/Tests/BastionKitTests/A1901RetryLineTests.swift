import Foundation
import Testing

@testable import BastionKit

// Tests of card A1901 (to-do 24, CONTRACTS-3.md 5.11): the retry of a chat
// as the reducer keeps it, and the words of its line.

private let utc = TimeZone(identifier: "UTC") ?? .gmt
private let posix = Locale(identifier: "en_US_POSIX")
private let at: UInt64 = 1_794_493_380_000

private func retry(_ attempt: UInt32, of max: UInt32 = 10, wait: UInt64 = 8_000, status: UInt32 = 529, error: String = "overloaded", message: String = "")
    -> BNApiRetry
{
    var retry = BNApiRetry()
    retry.attempt = attempt
    retry.maxRetries = max
    retry.retryDelayMs = wait
    retry.errorStatus = status
    retry.error = error
    retry.message = message
    return retry
}

private func event(_ body: BNAgentEvent.OneOf_Body, seq: UInt64, ts: UInt64 = at) -> BNAgentEvent {
    var event = BNAgentEvent()
    event.seq = seq
    event.tsMs = ts
    event.turnID = "t1"
    event.body = body
    return event
}

private func attempt(_ retry: BNApiRetry, ts: UInt64 = at) -> ChatRetry.Try {
    ChatRetry.Try(retry: retry, tsMs: ts)
}

@Test func a1901_the_line_says_the_try_why_and_the_wait() {
    #expect(RetryLine.text(attempt(retry(3)), nowMs: at) == "Retrying (3/10) · Anthropic is overloaded · next try in 8 s")
    #expect(RetryLine.text(attempt(retry(3)), nowMs: at + 2_500) == "Retrying (3/10) · Anthropic is overloaded · next try in 6 s")
    #expect(RetryLine.text(attempt(retry(3)), nowMs: at + 7_001) == "Retrying (3/10) · Anthropic is overloaded · next try in 1 s")
    #expect(RetryLine.text(attempt(retry(3)), nowMs: at + 8_000) == "Retrying (3/10) · Anthropic is overloaded · trying now")
    #expect(RetryLine.text(attempt(retry(3)), nowMs: at + 60_000) == "Retrying (3/10) · Anthropic is overloaded · trying now")
    // Codex says no wait: no countdown.
    #expect(RetryLine.text(attempt(retry(2, of: 5, wait: 0, status: 0, message: "Reconnecting... 2/5")), nowMs: at) == "Retrying (2/5) · Reconnecting")
    #expect(RetryLine.count(retry(4, of: 0)) == "Retrying (4)")
    #expect(RetryLine.count(retry(0, of: 0)) == "Retrying")
}

@Test func a1901_the_reason_comes_from_the_status_or_the_words_of_the_agent() {
    #expect(RetryLine.reason(retry(2, status: 529)) == "Anthropic is overloaded")
    #expect(RetryLine.reason(retry(2, status: 429)) == "Too many requests")
    #expect(RetryLine.reason(retry(2, status: 500)) == "Anthropic's server error")
    #expect(RetryLine.reason(retry(2, status: 503)) == "Anthropic's server error")
    #expect(RetryLine.reason(retry(2, status: 599)) == "Anthropic's server error")
    #expect(RetryLine.reason(retry(2, status: 0)) == "Connection lost")
    #expect(RetryLine.reason(retry(2, status: 401)) == "Error 401")
    // Codex: its message, with the count that the line already says taken out.
    #expect(RetryLine.reason(retry(2, of: 5, status: 502, message: "Reconnecting... 2/5")) == "Reconnecting")
    #expect(RetryLine.reason(retry(0, of: 0, status: 0, message: "Reconnecting... waiting for network")) == "Reconnecting... waiting for network")
    #expect(RetryLine.reason(retry(3, of: 5, status: 0, message: "Stream lost, 2/5 left")) == "Stream lost, 2/5 left", "another count stays")
}

@Test func a1901_the_line_shows_from_a_wait_of_3_s_or_the_second_try() {
    #expect(Limits.retryShowDelay == 3)
    #expect(Limits.retryShowAttempt == 2)
    #expect(!RetryLine.shows(retry(1, wait: 509)), "a first quick retry does not flash")
    #expect(!RetryLine.shows(retry(1, wait: 2_999)))
    #expect(RetryLine.shows(retry(1, wait: 3_000)))
    #expect(RetryLine.shows(retry(2, wait: 0)))
    #expect(RetryLine.shows(retry(7, wait: 100)))
    #expect(!RetryLine.shows(retry(0, of: 0, wait: 0)), "Codex with no count and no wait")
}

@Test func a1901_the_reducer_keeps_each_stored_try_and_the_next_frame_of_the_model_ends_them() {
    let ends: [BNAgentEvent.OneOf_Body] = [
        .itemStarted(BNItemStarted()), .itemDelta(BNItemDelta()), .itemUpdated(BNItemUpdated()), .itemCompleted(BNItemCompleted()),
        .turnCompleted(BNTurnCompleted()), .sessionExited(BNSessionExited()),
    ]
    for end in ends {
        for transient in [false, true] {
            var state = ChatState()
            ChatStore.apply(&state, event(.apiRetry(retry(1, wait: 509)), seq: 1, ts: at))
            ChatStore.apply(&state, event(.apiRetry(retry(2)), seq: 2, ts: at + 600))
            // Other events leave it.
            var notice = BNNotice()
            notice.text = "a notice"
            ChatStore.apply(&state, event(.notice(notice), seq: 3))
            ChatStore.apply(&state, event(.ratelimitUpdated(BNRateLimitUpdated()), seq: 4))
            ChatStore.apply(&state, event(.apiRetry(retry(9)), seq: 0))
            #expect(state.retry?.tries.map(\.retry.attempt) == [1, 2], "a transient api_retry is no try")
            #expect(state.retry?.newest == ChatRetry.Try(retry: retry(2), tsMs: at + 600))
            ChatStore.apply(&state, event(end, seq: transient ? 0 : 5))
            #expect(state.retry == nil, "\(end) transient: \(transient)")
        }
    }
}

@Test func a1901_a_reset_forgets_the_retry_and_the_replay_brings_it_back() {
    var state = ChatState()
    ChatStore.apply(&state, event(.apiRetry(retry(3)), seq: 4))
    var reset = BNSessionReset()
    reset.seq = 3
    reset.chat.chatID = "c"
    ChatStore.reset(&state, reset)
    #expect(state.retry == nil)
    ChatStore.apply(&state, event(.apiRetry(retry(3)), seq: 4))
    #expect(state.retry?.newest.retry.attempt == 3)
}

@Test func a1901_the_chat_shows_its_stream_else_its_record() {
    var record = BNChat()
    record.chatID = "c"
    #expect(RetryLine.shown(record: record, held: nil) == nil)
    record.retry = retry(3)
    #expect(RetryLine.shown(record: record, held: nil) == retry(3))
    record.retry = retry(1, wait: 509)
    #expect(RetryLine.shown(record: record, held: nil) == nil, "under the threshold")
    // A stream that started is newer than the record.
    record.retry = retry(3)
    var held = ChatState()
    held.chat.chatID = "c"
    #expect(RetryLine.shown(record: record, held: held) == nil, "the stream saw the next frame")
    ChatStore.apply(&held, event(.apiRetry(retry(4)), seq: 1))
    #expect(RetryLine.shown(record: BNChat(), held: held) == retry(4))
    // A state with no stream yet does not count.
    #expect(RetryLine.shown(record: record, held: ChatState()) == retry(3))
}

@Test func a1901_the_detail_lists_each_try_with_its_time() {
    var state = ChatState()
    ChatStore.apply(&state, event(.apiRetry(retry(1, wait: 1_500, status: 0, error: "")), seq: 1, ts: at + 7_000))
    ChatStore.apply(&state, event(.apiRetry(retry(2, wait: 8_000)), seq: 2, ts: at + 9_000))
    ChatStore.apply(&state, event(.apiRetry(retry(3, of: 0, wait: 125_000, status: 500, error: "server_error")), seq: 3, ts: at + 18_000))
    guard let held = state.retry else {
        Issue.record("no retry")
        return
    }
    #expect(
        RetryLine.rows(held, timeZone: utc, locale: posix) == [
            RetryTryRow(time: "2:23:07 PM", title: "Try 1 of 10", detail: "wait 1.5 s"),
            RetryTryRow(time: "2:23:09 PM", title: "Try 2 of 10", detail: "529 · overloaded · wait 8 s"),
            RetryTryRow(time: "2:23:18 PM", title: "Try 3", detail: "500 · server_error · wait 2 min 5 s"),
        ])
}

@Test func a1901_many_chats_retrying_make_one_line_at_the_top() {
    #expect(Limits.retryBannerChats == 2)
    #expect(RetryLine.banner(retrying: 0) == nil)
    #expect(RetryLine.banner(retrying: 1) == nil, "one chat has its own line")
    #expect(RetryLine.banner(retrying: 2) == "Anthropic is having trouble · 2 chats are retrying")
    #expect(RetryLine.banner(retrying: 4) == "Anthropic is having trouble · 4 chats are retrying")
    #expect(URL(string: RetryLine.statusPage)?.host() == "status.anthropic.com")
}

@Test func a1901_the_countdown_ticks_at_each_whole_second() {
    #expect(RetryLine.nextTick(attempt(retry(3)), nowMs: at) == 1_000)
    #expect(RetryLine.nextTick(attempt(retry(3)), nowMs: at + 2_300) == 700)
    #expect(RetryLine.nextTick(attempt(retry(3)), nowMs: at + 8_000) == nil, "trying now: nothing more to count")
    #expect(RetryLine.nextTick(attempt(retry(2, wait: 0)), nowMs: at) == nil)
}

@Test func a1901_a_mac_clock_behind_the_host_never_counts_more_than_the_wait() {
    #expect(RetryLine.text(attempt(retry(3)), nowMs: at - 30_000) == "Retrying (3/10) · Anthropic is overloaded · next try in 8 s")
    #expect(RetryLine.nextTick(attempt(retry(3)), nowMs: at - 30_000) == 1_000)
    #expect(RetryLine.wait(attempt(retry(3), ts: UInt64.max - 10), nowMs: at) == "trying now", "a bad time never traps")
}

@Test func a1901_the_working_row_carries_the_retry_while_it_shows() {
    var state = ChatState()
    var running = BNSessionStateChanged()
    running.state = .running
    ChatStore.apply(&state, event(.sessionState(running), seq: 1))
    ChatStore.apply(&state, event(.apiRetry(retry(1, wait: 509)), seq: 2, ts: at - 1_000))
    func working(_ state: ChatState) -> WorkingRow? {
        for row in ChatRows.make(state, timeZone: utc, locale: posix) {
            if case .working(let working) = row { return working }
        }
        return nil
    }
    #expect(working(state)?.retry == nil, "under the threshold: Working")
    #expect(working(state)?.text == "Working")
    ChatStore.apply(&state, event(.apiRetry(retry(2, wait: 4_000)), seq: 3, ts: at))
    let row = working(state)?.retry
    #expect(row?.newest == ChatRetry.Try(retry: retry(2, wait: 4_000), tsMs: at))
    #expect(row?.tries.map(\.title) == ["Try 1 of 10", "Try 2 of 10"])
    #expect(row?.key == "working#\(at - 1_000)", "one key for each retry, from its first try")
    // An idle chat has no working row, and so no line.
    var idle = BNSessionStateChanged()
    idle.state = .idle
    ChatStore.apply(&state, event(.sessionState(idle), seq: 4))
    #expect(working(state) == nil)
}
