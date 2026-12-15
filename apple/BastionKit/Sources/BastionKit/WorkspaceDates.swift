import Foundation

/// Earlier values are startup or sample timestamps, not reported workspace activity.
public let workspaceDateStartMs: UInt64 = 1_577_836_800_000

public protocol WorkspaceDatedRow: Identifiable {
    var createdMs: UInt64? { get }
    var touchedMs: UInt64? { get }
}

/// Uses local calendar days so a change of UTC offset never moves a workspace to an adjacent day.
public struct WorkspaceDates<Row: WorkspaceDatedRow> {
    public struct Month {
        public let start: Date
        public let days: [Date]
        public let weekdays: [String]
        public let workspaces: [Date: [Row]]
        public let undated: [Row]
        public var missing: Int { undated.count }
    }

    public struct Span: Identifiable {
        public let row: Row
        public let start: Date
        public let end: Date
        public var id: Row.ID { row.id }
    }

    public let calendar: Calendar
    public let now: Date
    public let rows: [Row]

    public init(timeZone: TimeZone, nowMs: UInt64, rows: [Row]) {
        var calendar = Calendar(identifier: .iso8601)
        calendar.locale = Locale.current
        calendar.timeZone = timeZone
        self.calendar = calendar
        self.rows = rows
        self.now = Date(timeIntervalSince1970: Double(nowMs) / 1000)
    }

    public func reported(_ ms: UInt64?) -> Date? {
        guard let ms, ms >= workspaceDateStartMs else { return nil }
        let date = Date(timeIntervalSince1970: Double(ms) / 1000)
        return date <= now && date < .distantFuture ? date : nil
    }

    public func month(_ shown: Date?) -> Month? {
        guard (shown ?? now) < .distantFuture, (shown ?? now) > .distantPast,
              let range = calendar.dateInterval(of: .month, for: shown ?? now),
              let first = calendar.dateInterval(of: .weekOfYear, for: range.start)?.start,
              let last = calendar.date(byAdding: .day, value: -1, to: range.end),
              let end = calendar.dateInterval(of: .weekOfYear, for: last)?.end else { return nil }
        var days: [Date] = []
        var day = first
        while day < end {
            days.append(calendar.startOfDay(for: day))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { return nil }
            day = next
        }
        let names = calendar.shortStandaloneWeekdaySymbols
        let leading = calendar.firstWeekday - 1
        let ordered = Array(names.dropFirst(leading)) + Array(names.prefix(leading))
        var groups: [Date: [Row]] = [:]
        var undated = [Row]()
        for row in rows {
            guard let date = reported(row.createdMs) else { undated.append(row); continue }
            groups[calendar.startOfDay(for: date), default: []].append(row)
        }
        return Month(start: range.start, days: days, weekdays: ordered, workspaces: groups, undated: undated)
    }

    public var spans: [Span] {
        rows.compactMap { row in
            guard let start = reported(row.createdMs), let end = reported(row.touchedMs),
                  start <= end else { return nil }
            return Span(row: row, start: start, end: end)
        }
    }

    public func range(for spans: [Span]) -> DateInterval? {
        guard now < .distantFuture, let earliest = spans.map(\.start).min(),
              let start = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: earliest)),
              let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else { return nil }
        return DateInterval(start: start, end: end)
    }
}
