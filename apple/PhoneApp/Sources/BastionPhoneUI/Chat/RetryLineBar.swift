import BastionKit
import SwiftUI

// Card A1901 (to-do 24). The retry line of a chat on the phone, as on the
// Mac: while the agent retries a model request, one line above the
// composer, in the warning color, "Retrying (3/15) · Anthropic is
// overloaded · next try in 8 s", the seconds counting down. A tap opens the
// time, the status and the error of each try. It goes by itself with the
// next frame of the model, and nothing of it is in "Needs you"
// (CONTRACTS-3.md 5.11).

private typealias C = PhoneTheme.Color
private typealias R = PhoneTheme.Retry

struct RetryLineBar: View {
    var retry: RetryRow
    /// The clock of the countdown: a picture gives a fixed one.
    var now: @Sendable () -> Date = { Date() }

    @State private var open: Bool

    init(retry: RetryRow, now: @escaping @Sendable () -> Date = { Date() }, open: Bool = false) {
        self.retry = retry
        self.now = now
        _open = State(initialValue: open)
    }

    /// The words of the line at `date`.
    static func text(_ retry: RetryRow, at date: Date) -> String {
        RetryLine.text(retry.newest, nowMs: RetryTicks.ms(date))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                // One move: the tries open under the line as the bar grows.
                withAnimation(.snappy(duration: R.open)) { open.toggle() }
            } label: {
                TimelineView(RetryTicks(attempt: retry.newest)) { _ in
                    line(Self.text(retry, at: now()))
                }
                // A new try starts its own countdown.
                .id(retry.newest.tsMs)
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityHint(open ? "Hides the tries" : "Shows each try")
            .accessibilityIdentifier("chat.retry")
            if open { tries.transition(.opacity) }
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.vertical, R.vertical)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(C.bg)
        .clipped()
    }

    /// The sign of a retry, the count in `amber`, the rest a step quieter,
    /// and the chevron of a part that opens.
    private func line(_ words: String) -> some View {
        let count = RetryLine.count(retry.newest.retry)
        // The wait never breaks in two: "next try in 8 s" goes to the next
        // line whole on a narrow screen.
        let rest = words.hasPrefix(count) ? String(words.dropFirst(count.count)) : words
        let parts = rest.components(separatedBy: " · ")
        let kept = parts.enumerated().map { index, part in
            index == parts.count - 1 && part.hasPrefix("next try") ? part.replacingOccurrences(of: " ", with: "\u{00A0}") : part
        }
        let head = words.hasPrefix(count) ? Text(count).fontWeight(.semibold).foregroundStyle(C.amber) : Text("")
        return HStack(alignment: .center, spacing: R.gap) {
            HStack(alignment: .firstTextBaseline, spacing: R.gap) {
                Image(systemName: "arrow.clockwise")
                    .phoneFont(R.icon, .semibold)
                    .foregroundStyle(C.amber)
                (head + Text(kept.joined(separator: " · ")).foregroundStyle(C.amber.opacity(R.quiet)))
                    .phoneFont(R.size, lineHeight: R.line)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .phoneFont(R.chevron, .semibold)
                .rotationEffect(.degrees(open ? 90 : 0))
                .foregroundStyle(C.amber.opacity(R.quiet))
        }
        .frame(minHeight: PhoneTheme.Metric.tap / 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(words))
    }

    /// Each try, oldest first, then what the line is.
    private var tries: some View {
        VStack(alignment: .leading, spacing: R.rowGap) {
            ForEach(Array(retry.tries.enumerated()), id: \.offset) { index, row in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(row.time).monospacedDigit().foregroundStyle(C.mute).frame(width: R.timeWidth, alignment: .leading)
                    Text(row.title).foregroundStyle(C.text).frame(width: R.titleWidth, alignment: .leading)
                    Text(row.detail).foregroundStyle(C.soft).lineLimit(1).truncationMode(.tail)
                }
                .phoneFont(R.rowSize)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("chat.retry.try.\(index)")
            }
            Text(RetryLine.note)
                .phoneFont(R.rowSize)
                .foregroundStyle(C.mute)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, R.rowGap)
        }
        .padding(.leading, R.icon + R.gap)
        .padding(.top, R.rowTop)
    }

}

/// The times at which the countdown of the line changes, as the Mac's timer
/// takes them: each whole second of the wait, and none after "trying now"
/// or with no wait (`RetryLine.nextTick`).
struct RetryTicks: TimelineSchedule {
    var attempt: ChatRetry.Try

    func entries(from start: Date, mode: TimelineScheduleMode) -> UnfoldFirstSequence<Date> {
        let attempt = attempt
        return sequence(first: start) { date in
            RetryLine.nextTick(attempt, nowMs: Self.ms(date)).map { date.addingTimeInterval(Double($0) / 1000 + Limits.retryTickSlack) }
        }
    }

    /// `date` in milliseconds, as the host's times are.
    static func ms(_ date: Date) -> UInt64 {
        let seconds = date.timeIntervalSince1970
        return seconds > 0 ? UInt64(seconds * 1000) : 0
    }
}

extension PhoneChatSample {
    /// Card A1901. The chat of the pictures while its agent retries: no
    /// approval waits, and its tab works.
    static let retryTabs: [PhoneChatTab] = tabs.map { tab in
        var tab = tab
        if tab.selected { tab.state = .working }
        return tab
    }
    static let retryBlocks = blocks.filter { if case .approval = $0.block { false } else { true } }
    /// The clock of the pictures: 12 Nov 2026, 2:23 PM in UTC.
    static let retryNow = Date(timeIntervalSince1970: 1_794_493_380)
    /// The third try came 0.4 s ago, with 8 s to wait.
    static let retry: RetryRow = {
        let now = UInt64(retryNow.timeIntervalSince1970 * 1000)
        var state = ChatState()
        for (seq, (attempt, wait, at)) in [(UInt32(1), UInt64(2_150), now - 7_700), (2, 4_400, now - 5_100), (3, 8_000, now - 400)].enumerated() {
            var retry = BNApiRetry()
            retry.attempt = attempt
            retry.maxRetries = 15
            retry.retryDelayMs = wait
            retry.errorStatus = 529
            retry.error = "overloaded"
            var event = BNAgentEvent()
            event.seq = UInt64(seq + 1)
            event.tsMs = at
            event.body = .apiRetry(retry)
            ChatStore.apply(&state, event)
        }
        let utc = TimeZone(identifier: "UTC") ?? .gmt
        return state.retry.map { RetryLine.row($0, timeZone: utc, locale: Locale(identifier: "en_US_POSIX")) }
            ?? RetryRow(newest: ChatRetry.Try(retry: BNApiRetry(), tsMs: now), tries: [], key: "")
    }()
}
