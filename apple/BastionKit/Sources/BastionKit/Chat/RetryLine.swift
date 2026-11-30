import Foundation

// Card A1901 (to-do 24). A model request that the agent retries by itself,
// as the apps show it: the tries of a chat, the one line under its last
// message, the threshold that keeps a quick retry from flashing, the mark of
// a chat that retries, and the line of many chats at the top of the window.
// Pure: the caller gives the clock. CONTRACTS-3.md 5.11.

/// The retry that runs in a chat: each try, oldest first. A chat holds one
/// until the next frame of the model ends it (`RetryLine.ends`).
public struct ChatRetry: Equatable, Sendable {
    /// One try: the event, and when its record came, on the host's clock.
    public struct Try: Equatable, Sendable {
        public var retry: BNApiRetry
        public var tsMs: UInt64

        public init(retry: BNApiRetry, tsMs: UInt64) {
            self.retry = retry
            self.tsMs = tsMs
        }
    }

    /// The newest try: the one the line shows.
    public private(set) var newest: Try
    /// Every try, oldest first; the last one is `newest`.
    public private(set) var tries: [Try]

    public init(_ first: Try) {
        newest = first
        tries = [first]
    }

    mutating func add(_ next: Try) {
        newest = next
        tries.append(next)
    }
}

/// One try in the detail of the line: its time, what it was, and why.
public struct RetryTryRow: Equatable, Sendable {
    /// "3:41:07 PM".
    public var time: String
    /// "Try 2 of 10", "Try 2", or "Try" with no count.
    public var title: String
    /// "529 · overloaded · wait 8 s": the status, the error of the agent
    /// and the wait, each when known.
    public var detail: String

    public init(time: String, title: String, detail: String) {
        self.time = time
        self.title = title
        self.detail = detail
    }
}

/// The retry line as the row at the end of a chat shows it.
public struct RetryRow: Equatable, Sendable {
    /// The newest try: the line, and its countdown (`RetryLine.text`).
    public var newest: ChatRetry.Try
    /// The detail that a click opens: each try, oldest first.
    public var tries: [RetryTryRow]
    /// The key of the list's open parts that opens the detail:
    /// "working#<ts_ms of the first try>", so each retry starts closed.
    public var key: String

    public init(newest: ChatRetry.Try, tries: [RetryTryRow], key: String) {
        self.newest = newest
        self.tries = tries
        self.key = key
    }
}

public enum RetryLine {
    /// Under the tries of a line that a click opened.
    public static let note = "The agent tries again by itself. This line goes when it answers."

    /// The page of Anthropic's status, which the line of many chats links to.
    public static let statusPage = "https://status.anthropic.com"

    /// True for an event that ends the retry of its chat: an item event
    /// (also a transient one, the first text that streams),
    /// `turn_completed` or `session_exited`.
    public static func ends(_ body: BNAgentEvent.OneOf_Body?) -> Bool {
        switch body {
        case .itemStarted?, .itemDelta?, .itemUpdated?, .itemCompleted?, .turnCompleted?, .sessionExited?: true
        default: false
        }
    }

    /// True when the line shows for this try: its wait is at least
    /// `Limits.retryShowDelay`, or it is try `Limits.retryShowAttempt` or
    /// later. A first retry that works in a second does not flash.
    public static func shows(_ retry: BNApiRetry) -> Bool {
        Double(retry.retryDelayMs) >= Limits.retryShowDelay * 1000 || retry.attempt >= Limits.retryShowAttempt
    }

    /// The retry that a chat shows now, or `nil`. A state of the chat's
    /// stream is newer than the record of the host list, so it wins once
    /// the stream gave its first reset.
    public static func shown(record: BNChat, held: ChatState?) -> BNApiRetry? {
        if let held, !held.chat.chatID.isEmpty {
            return held.retry.map(\.newest.retry).flatMap { shows($0) ? $0 : nil }
        }
        return record.hasRetry && shows(record.retry) ? record.retry : nil
    }

    /// "Retrying (3/10)"; "Retrying (3)" with no total; "Retrying" with no count.
    public static func count(_ retry: BNApiRetry) -> String {
        guard retry.attempt > 0 else { return "Retrying" }
        guard retry.maxRetries > 0 else { return "Retrying (\(retry.attempt))" }
        return "Retrying (\(retry.attempt)/\(retry.maxRetries))"
    }

    /// Why the agent retries, in plain words: the agent's own words
    /// (`message`, Codex) with the count that `count` says taken out; else
    /// from `error_status`: 529 "Anthropic is overloaded", 429 "Too many
    /// requests", 500 to 599 "Anthropic's server error", 0 "Connection
    /// lost", another "Error <status>".
    public static func reason(_ retry: BNApiRetry) -> String {
        let words = withoutCount(retry.message, retry)
        if !words.isEmpty { return words }
        switch retry.errorStatus {
        case 0: return "Connection lost"
        case 529: return "Anthropic is overloaded"
        case 429: return "Too many requests"
        case 500...599: return "Anthropic's server error"
        default: return "Error \(retry.errorStatus)"
        }
    }

    /// The wait before the next try at `nowMs`: "next try in 8 s", counting
    /// down from the time of the try plus its wait, then "trying now".
    /// `nil` when the agent gave no wait. The time of the try is on the
    /// host's clock: a Mac whose clock is behind never counts more than
    /// the wait.
    public static func wait(_ attempt: ChatRetry.Try, nowMs: UInt64) -> String? {
        guard let left = left(attempt, nowMs: nowMs) else { return nil }
        guard left > 0 else { return "trying now" }
        return "next try in \((left + 999) / 1000) s"
    }

    /// The milliseconds to the next try, at most its wait; `nil` with no wait.
    private static func left(_ attempt: ChatRetry.Try, nowMs: UInt64) -> UInt64? {
        let delay = attempt.retry.retryDelayMs
        guard delay > 0 else { return nil }
        let due = attempt.tsMs.addingReportingOverflow(delay)
        guard !due.overflow, due.partialValue > nowMs else { return 0 }
        return min(due.partialValue - nowMs, delay)
    }

    /// The whole line: "Retrying (3/10) · Anthropic is overloaded · next try in 8 s".
    public static func text(_ attempt: ChatRetry.Try, nowMs: UInt64) -> String {
        [count(attempt.retry), reason(attempt.retry), wait(attempt, nowMs: nowMs)].compactMap { $0 }.joined(separator: " · ")
    }

    /// The milliseconds until the countdown of `text` changes, or `nil` when
    /// it does not change any more: a view sets its timer with it.
    public static func nextTick(_ attempt: ChatRetry.Try, nowMs: UInt64) -> UInt64? {
        guard let left = left(attempt, nowMs: nowMs), left > 0 else { return nil }
        let part = left % 1000
        return part == 0 ? 1000 : part
    }

    /// The detail of the line, one row for each try, oldest first.
    public static func rows(_ retry: ChatRetry, timeZone: TimeZone, locale: Locale) -> [RetryTryRow] {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm:ss a"
        formatter.timeZone = timeZone
        formatter.locale = locale
        return retry.tries.map { attempt in
            let event = attempt.retry
            var title = "Try"
            if event.attempt > 0 { title += " \(event.attempt)" }
            if event.attempt > 0, event.maxRetries > 0 { title += " of \(event.maxRetries)" }
            var parts: [String] = []
            if event.errorStatus > 0 { parts.append("\(event.errorStatus)") }
            if !event.error.isEmpty { parts.append(event.error) }
            if event.retryDelayMs > 0 { parts.append("wait \(seconds(event.retryDelayMs))") }
            return RetryTryRow(
                time: formatter.string(from: Date(timeIntervalSince1970: Double(attempt.tsMs) / 1000)), title: title,
                detail: parts.joined(separator: " · "))
        }
    }

    /// The row of a retry, its times in `timeZone`.
    public static func row(_ retry: ChatRetry, timeZone: TimeZone, locale: Locale) -> RetryRow {
        RetryRow(newest: retry.newest, tries: rows(retry, timeZone: timeZone, locale: locale), key: "working#\(retry.tries.first?.tsMs ?? retry.newest.tsMs)")
    }

    /// The line at the top of the window, from `Limits.retryBannerChats`
    /// chats that retry at once: "Anthropic is having trouble · 4 chats are
    /// retrying". `nil` below that.
    public static func banner(retrying: Int) -> String? {
        guard retrying >= Limits.retryBannerChats else { return nil }
        return "Anthropic is having trouble · \(retrying) chats are retrying"
    }

    /// "8 s", "1.5 s", "2 min 5 s".
    static func seconds(_ ms: UInt64) -> String {
        if ms < 10_000, ms % 1000 != 0 {
            return String(format: "%.1f s", locale: Locale(identifier: "en_US_POSIX"), Double(ms) / 1000)
        }
        let whole = (ms + 500) / 1000
        return whole < 60 ? "\(whole) s" : "\(whole / 60) min \(whole % 60) s"
    }

    /// `text` with the count of `retry` ("2/5") taken out, and the dots
    /// and spaces that stood before it: "Reconnecting... 2/5" is
    /// "Reconnecting". A text with no such count stays as it is.
    static func withoutCount(_ text: String, _ retry: BNApiRetry) -> String {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let count = "\(retry.attempt)/\(retry.maxRetries)"
        guard retry.attempt > 0, retry.maxRetries > 0, let range = words.range(of: count, options: .backwards) else { return words }
        var kept = words
        kept.removeSubrange(range)
        return kept.trimmingCharacters(in: CharacterSet(charactersIn: " .…").union(.whitespacesAndNewlines))
    }
}
