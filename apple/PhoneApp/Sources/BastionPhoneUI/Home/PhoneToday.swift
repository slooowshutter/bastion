import BastionKit
import Foundation

enum PhoneToday {
    /// Only a complete daily report from this connection may sit above
    /// the selected Mac's limits. Its price covers the entire Mac.
    struct Spend: Equatable {
        let id: PhoneToolActivity.Identity
        let through: Date
        let zone: TimeZone
        private let cost: String

        init(id: PhoneToolActivity.Identity, window: Window, totals: Totals) {
            self.id = id
            through = window.now
            zone = window.zone
            if totals.partialSpend { cost = "Partial cost report" }
            else if totals.spend != nil { cost = totals.spendText + " reported" }
            else { cost = "No cost reported" }
        }

        @MainActor func line(on host: PhoneUsageSource, now: Date, zone: TimeZone) -> String? {
            guard zone == self.zone, through <= now, host.tools?.identity == id, id.epoch != nil,
                  host.homeLimits?.id.machine == id, host.homeLimits?.current() == true,
                  host.connectionID == id.connection else { return nil }
            var calendar = Calendar(identifier: .iso8601)
            calendar.timeZone = zone
            guard calendar.isDate(through, inSameDayAs: now), calendar.isDate(through, inSameDayAs: host.now) else { return nil }
            var style = Date.FormatStyle(date: .omitted, time: .shortened)
            style.timeZone = zone
            return "Today on this Mac · \(cost) through \(through.formatted(style))"
        }
    }

    struct Window: Sendable {
        let fromMs: UInt64
        let toMs: UInt64
        let offsetMinutes: Int
        let start: Date
        let now: Date
        let zone: TimeZone
        let today: Set<String>
        let yesterday: Set<String>

        init?(now: Date, zone: TimeZone) {
            guard now > .init(timeIntervalSince1970: 0), now < .distantFuture else { return nil }
            var local = Calendar(identifier: .iso8601)
            local.timeZone = zone
            let start = local.startOfDay(for: now)
            let previous = local.startOfDay(for: start.addingTimeInterval(-1))
            var utc = Calendar(identifier: .iso8601)
            utc.timeZone = .gmt
            guard let midnight = utc.date(from: local.dateComponents([.year, .month, .day], from: start)),
                let offset = Int(exactly: midnight.timeIntervalSince(start) / 60),
                let fixed = TimeZone(secondsFromGMT: offset * 60),
                let begin = UInt64(exactly: (previous.timeIntervalSince1970 * 1000).rounded(.down)),
                let end = UInt64(exactly: (now.timeIntervalSince1970 * 1000).rounded(.down)),
                begin < end
            else { return nil }

            // The host applies one fixed offset. Make its day boundary fall
            // exactly at today's local start. A 25-hour day can span two keys.
            let format = ISO8601DateFormatter()
            format.formatOptions = [.withFullDate]
            format.timeZone = fixed
            let last = Date(timeIntervalSince1970: Double(end - 1) / 1000)
            today = last < start ? [] : [format.string(from: start), format.string(from: last)]
            yesterday = [format.string(from: previous), format.string(from: start.addingTimeInterval(-1))]
            guard today.isDisjoint(with: yesterday) else { return nil }
            self.start = start
            self.now = now
            self.zone = zone
            fromMs = begin
            toMs = end
            offsetMinutes = offset
        }
    }

    struct Totals: Equatable, Sendable {
        private(set) var turns: UInt64 = 0
        private(set) var durationMs: UInt64 = 0
        private(set) var tokens: UInt64?
        private(set) var spend: Double?
        private(set) var yesterday: Double?
        private var unpricedToday = false
        var partialSpend: Bool { spend != nil && unpricedToday }
        private var timed = false
        private var untimed = false
        var partialTime: Bool { timed && untimed }
        var timeText: String {
            guard timed || turns == 0 else { return "Not reported" }
            return WorkspaceBreakdown.groupedDuration(durationMs, exact: false) ?? ChatRows.duration(0)
        }
        private var comparable = true

        private init() {}

        init?(_ report: BNUsageReport, window: Window) {
            let days = report.dayCoverage
            guard !report.cut, report.rows.count <= Limits.usageRowsMax,
                  report.priceCoverage.isEmpty, report.workspaceModels.isEmpty,
                  days.isEmpty || days.count == report.rows.count else { return nil }
            var seen: Set<String> = []
            for (index, raw) in report.rows.enumerated() {
                guard raw.keys.count == 1, let key = raw.keys.first, seen.insert(key).inserted,
                    window.today.contains(key) || window.yesterday.contains(key),
                    raw.turns > 0, raw.sharedTurns <= raw.turns, raw.tsMs == 0, raw.chatID.isEmpty, raw.turnID.isEmpty,
                    raw.calls == 0, raw.failures == 0, raw.outputBytes == 0,
                    raw.costReportedUsd.isFinite, raw.costReportedUsd >= 0,
                    [raw.inputNew, raw.cacheRead, raw.cacheWrite, raw.output, raw.reasoning].allSatisfy({ $0.reported > 0 || $0.value == 0 })
                else { return nil }
                let row = UsageRowValue(raw)
                var part = Self()
                let day = days.isEmpty ? nil : days[index]
                if let day {
                    guard day.day.utf8.elementsEqual(key.utf8), day.unknownFields.data.isEmpty,
                          day.rows >= row.turns, day.reported <= day.rows, day.timedTurns <= row.turns,
                          day.reported > 0 || row.costUsd == 0, day.timedTurns > 0 || row.durationMs == 0,
                          [raw.inputNew, raw.cacheRead, raw.cacheWrite, raw.output, raw.reasoning]
                            .allSatisfy({ $0.reported <= day.rows }) else { return nil }
                }
                // Older hosts omit the counts, so a scalar zero alone cannot prove a measurement.
                let priced = day.map { $0.reported > 0 } ?? (row.costUsd > 0)
                let cost = priced ? row.costUsd : nil
                part.comparable = day.map { $0.reported == $0.rows } ?? priced
                if window.today.contains(key) {
                    part.turns = row.turns
                    part.durationMs = row.durationMs
                    part.timed = day.map { $0.timedTurns > 0 } ?? (row.durationMs > 0)
                    part.untimed = day.map { $0.timedTurns < row.turns } ?? !part.timed
                    part.spend = cost
                    part.unpricedToday = !part.comparable
                    // The host already disjoins cached input and reasoning.
                    for amount in row.buckets.compactMap({ $0 }) {
                        guard let sum = Self.plus(part.tokens ?? 0, amount) else { return nil }
                        part.tokens = sum
                    }
                } else {
                    part.yesterday = cost
                }
                guard include(part) else { return nil }
            }
        }

        static func sum(_ hosts: [Self]) -> Self? {
            guard !hosts.isEmpty else { return nil }
            var total = Self()
            for host in hosts {
                guard total.include(host) else { return nil }
            }
            return total
        }

        private static func plus(_ lhs: UInt64, _ rhs: UInt64) -> UInt64? {
            let (total, overflow) = lhs.addingReportingOverflow(rhs)
            return overflow ? nil : total
        }

        private mutating func include(_ other: Self) -> Bool {
            guard let turns = Self.plus(turns, other.turns), let duration = Self.plus(durationMs, other.durationMs) else { return false }
            self.turns = turns
            durationMs = duration
            timed = timed || other.timed
            untimed = untimed || other.untimed
            if let value = other.tokens {
                guard let sum = Self.plus(tokens ?? 0, value) else { return false }
                tokens = sum
            }
            if let amount = other.spend { spend = (spend ?? 0) + amount }
            unpricedToday = unpricedToday || other.unpricedToday
            if let amount = other.yesterday { yesterday = (yesterday ?? 0) + amount }
            comparable = comparable && other.comparable
            return spend?.isFinite != false && yesterday?.isFinite != false
        }

        var spendText: String {
            guard let spend else { return "Not reported" }
            let formatted = UsageBoard.costText(spend)
            return spend > 0 && formatted == UsageBoard.costText(0) ? "<$0.01" : formatted
        }

        var comparison: String? {
            guard comparable, let spend, let yesterday, yesterday > 0,
                let change = Int(exactly: ((spend / yesterday - 1) * 100).rounded())
            else { return nil }
            return (change > 0 ? "+" : "") + "\(change)% vs yesterday"
        }
    }
}
