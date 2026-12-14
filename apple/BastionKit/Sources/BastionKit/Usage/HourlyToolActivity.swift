import Foundation

/// Verified, fixed-offset host tool call totals for the activity chart.
public enum HourlyToolActivity {
    public static let hourMs: UInt64 = 60 * 60 * 1000
    public static let hourCount = 24

    public struct Window: Sendable {
        public let fromMs: UInt64
        public let toMs: UInt64
        public let offsetMinutes: Int
        public let starts: [Date]
        public let keys: [String]
        public let now: Date

        /// DAY_HOUR can describe whole clock hours only. Include the current
        /// partial hour, ending at now, and the preceding complete hours.
        public init?(now: Date, zone: TimeZone) {
            let hour = HourlyToolActivity.hourMs
            guard now < .distantFuture, let end = UInt64(exactly: (now.timeIntervalSince1970 * 1000).rounded(.down)),
                end >= UInt64(HourlyToolActivity.hourCount) * hour
            else { return nil }
            let offset = zone.secondsFromGMT(for: now) / 60
            let local = Int64(end) + Int64(offset) * 60 * 1000
            let partial = UInt64(local % Int64(hour))
            let start = end - (partial == 0 ? hour : partial) - UInt64(HourlyToolActivity.hourCount - 1) * hour
            self.now = now
            fromMs = start
            toMs = end
            offsetMinutes = offset
            starts = (0..<HourlyToolActivity.hourCount).map { index in
                Date(timeIntervalSince1970: Double(start + UInt64(index) * hour) / 1000)
            }
            // The Mac uses one offset for the entire query. Keep distinct keys
            // through a repeated local hour and convert to local time only for display.
            let format = DateFormatter()
            format.calendar = Calendar(identifier: .iso8601)
            format.locale = Locale(identifier: "en_US_POSIX")
            format.timeZone = TimeZone(secondsFromGMT: offset * 60)
            format.dateFormat = "yyyy-MM-dd HH"
            keys = starts.map(format.string(from:))
        }
    }

    public struct Counts: Equatable, Sendable {
        public private(set) var hours = [UInt64](repeating: 0, count: HourlyToolActivity.hourCount)
        public private(set) var total: UInt64 = 0

        private init() {}

        public init?(_ report: BNUsageReport, window: Window) {
            guard !report.cut else { return nil }
            var seen: Set<[String]> = []
            for row in report.rows {
                guard row.keys.count == 2, !row.keys[1].allSatisfy(\.isWhitespace),
                    let index = window.keys.firstIndex(of: row.keys[0]), seen.insert(row.keys).inserted,
                    row.turns == 0, row.tsMs == 0, row.failures <= row.calls, add(row.calls, at: index)
                else { return nil }
            }
        }

        public static func sum(_ results: [Self]) -> Self? {
            guard !results.isEmpty else { return nil }
            var result = Self()
            for item in results {
                for (index, count) in item.hours.enumerated() {
                    guard result.add(count, at: index) else { return nil }
                }
            }
            return result
        }

        private mutating func add(_ count: UInt64, at index: Int) -> Bool {
            let (next, overflow) = total.addingReportingOverflow(count)
            guard !overflow else { return false }
            total = next
            hours[index] += count
            return true
        }

        public static func text(_ count: UInt64) -> String {
            count == 1 ? "1 tool call" : "\(count.formatted()) tool calls"
        }
    }
}
