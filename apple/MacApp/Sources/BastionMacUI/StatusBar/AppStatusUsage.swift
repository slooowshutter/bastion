import BastionKit
import Foundation

extension AppStatusState.Usage {
    var alias: String? { account.contains("@") ? nil : OrganizationAccounts.display(account) }
    var title: String { alias.map(ChatAccounts.label) ?? "This account" }

    func menu(_ actions: AppStatusActions) -> StatusBarMenu? {
        // Format only when the status bar changes, not on every cursor move.
        guard let reported else { return nil }
        func row(_ window: String, _ reading: Double?, _ reset: UInt64) -> StatusBarMenu.Row {
            let label = UsageSummary.label(of: window)
            guard let reading, reading.isFinite, (0...100).contains(reading) else {
                return .init(id: window, text: label, detail: "No reading yet")
            }
            let detail = reset == 0 ? "Reset not known" : UsageSummary.resetText(reset, window: window, now: reported, timeZone: timeZone)
            return .init(id: window, text: "\(label)  \(Int(reading.rounded()))%", detail: detail)
        }
        let rows = [
            row(UsageSummary.session, fiveHour, resetsAtMs),
            row(UsageSummary.week, week, weekReset),
            row(UsageSummary.fable, fable.map { Double($0.percent) }, fable?.reset ?? 0),
        ]
        return StatusBarMenu(title: title, rows: rows, footer: .init(text: "Open Usage", run: actions.openUsage))
    }

    /// Check the newest reading first. An unknown, expired or ambiguous update
    /// must never make the preceding reading current again.
    static func latest(_ window: String, account: String, points: [LimitPoint], interval: Range<UInt64>,
                       now: Date, held: ChatState? = nil) -> LimitPoint? {
        let current = WorkspaceStages.ms(now)
        guard !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              interval.upperBound <= current else { return nil }
        let span = window == UsageSummary.session
            ? UInt64(Measurement(value: Double(UsageSplitCosts.Request.sessionHours), unit: UnitDuration.hours)
                .converted(to: .milliseconds).value) : UsageSummary.span
        let samples = points.lazy.filter {
            $0.window == window && AgentKinds.orClaude($0.kind) == AgentKinds.claude.id
                && $0.account.utf8.elementsEqual(account.utf8)
        }
        guard var point = samples.max(by: { $0.tsMs < $1.tsMs }),
              samples.count(where: { $0.tsMs == point.tsMs }) == 1, point.tsMs > 0,
              interval.contains(point.tsMs), current - point.tsMs < span,
              let used = point.usedPercent, used.isFinite, (0...100).contains(used),
              point.resetsAtMs == 0 || (point.resetsAtMs > current && point.resetsAtMs - point.tsMs <= span)
        else { return nil }

        // Native windows lack timestamps and account IDs. Only allow progress
        // on this same chat, account and known reset from the verified history.
        guard let held, held.lastSeq > 0, point.resetsAtMs > 0, !point.chatID.isEmpty,
              point.chatID.utf8.elementsEqual(held.chat.chatID.utf8),
              account.utf8.elementsEqual(held.chat.account.utf8) else { return point }
        let names: [String]
        switch window {
        case UsageSummary.session: names = ["five_hour", "Current session"]
        case UsageSummary.week: names = ["seven_day", "Current week (all models)"]
        case UsageSummary.fable: names = ["seven_day_fable", "Current week (Fable)"]
        default: return point
        }
        let matches = held.limitWindows.filter { names.contains($0.id) }
        if matches.count == 1, let live = matches.first, live.resetsAtMs == point.resetsAtMs,
           live.hasUsedPercent, live.usedPercent.isFinite, (used...100).contains(live.usedPercent) {
            point.usedPercent = live.usedPercent
        }
        return point
    }

    static func verified(account: String, points: [LimitPoint], interval: Range<UInt64>, now: Date,
                         timeZone: TimeZone, held: ChatState, fable: StatusFable?) -> Self? {
        guard let session = latest(UsageSummary.session, account: account, points: points,
                                   interval: interval, now: now, held: held),
              let fiveHour = session.usedPercent else { return nil }
        let week = latest(UsageSummary.week, account: account, points: points, interval: interval, now: now, held: held)
        return Self(account: account, fiveHour: fiveHour, week: week?.usedPercent, resetsAtMs: session.resetsAtMs,
                    reported: Date(timeIntervalSince1970: Double(interval.upperBound) / 1000), timeZone: timeZone,
                    weekReset: week?.resetsAtMs ?? 0, fable: fable)
    }
}
