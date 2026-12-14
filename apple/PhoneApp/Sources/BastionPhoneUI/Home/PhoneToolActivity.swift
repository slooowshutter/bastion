import BastionKit
import SwiftUI

enum PhoneToolActivity {
    struct Window: Sendable {
        let fromMs: UInt64
        let toMs: UInt64
        let offsetMinutes: Int
        let starts: [Date]
        let keys: [String]
        let now: Date

        /// DAY_HOUR can describe whole clock hours only. Include the current
        /// partial hour, ending at now, and the preceding complete hours.
        init?(now: Date, zone: TimeZone) {
            let hour = PhoneActivity.hourMs
            guard now < .distantFuture, let end = UInt64(exactly: (now.timeIntervalSince1970 * 1000).rounded(.down)),
                end >= UInt64(PhoneActivity.hourCount) * hour
            else { return nil }
            let offset = zone.secondsFromGMT(for: now) / 60
            let local = Int64(end) + Int64(offset) * 60 * 1000
            let partial = UInt64(local % Int64(hour))
            let start = end - (partial == 0 ? hour : partial) - UInt64(PhoneActivity.hourCount - 1) * hour
            self.now = now
            fromMs = start
            toMs = end
            offsetMinutes = offset
            starts = (0..<PhoneActivity.hourCount).map { index in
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

    struct Identity: Equatable, Sendable {
        let recordID: String
        let hostID: String
        let connection: ObjectIdentifier
        let generation: Int
        var epoch: UInt32?
    }

    struct Source: Sendable {
        let identity: Identity
        let query: @Sendable (Window) async throws -> BNUsageReport
        var today: (@Sendable (PhoneToday.Window) async throws -> BNUsageReport)?
    }

    struct Host: Identifiable {
        let id: String
        let name: String
        let source: Source?
        let unavailable: String
    }

    @MainActor static func hosts(
        _ home: PhoneHomeValues, shown: Bool, source: @MainActor (String) -> PhoneUsageSource?
    ) -> [Host]? {
        guard shown else { return nil }
        let machines = home.machines
        var paired: Set<String> = []
        var connections: Set<ObjectIdentifier> = []
        var records: Set<String> = []
        var result: [Host] = []
        for (index, machine) in machines.enumerated() where records.insert(machine.id).inserted {
            let name = machine.machine.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = machines.count(where: { $0.machine.name == name }) > 1 ? "\(name) (\(index + 1))" : name
            func unavailable(_ note: String) {
                result.append(Host(id: machine.id, name: name.isEmpty ? "Unnamed Mac" : title, source: nil, unavailable: note))
            }
            guard !machine.id.isEmpty, !name.isEmpty, machines.count(where: { $0.id == machine.id }) == 1
            else { unavailable("Unclear Mac identity"); continue }
            guard machine.link == .connected else { unavailable(machine.stateWord); continue }
            guard home.syncedRecordIDs?.contains(machine.id) != false else { unavailable("Catching up…"); continue }
            guard let usage = source(machine.id), usage.now.timeIntervalSince1970 > 0, usage.now < .distantFuture,
                let tools = usage.tools, tools.identity.recordID == machine.id,
                usage.connectionID == tools.identity.connection, !tools.identity.hostID.isEmpty
            else { unavailable("Not available"); continue }
            guard paired.insert(tools.identity.hostID).inserted, connections.insert(tools.identity.connection).inserted
            else { unavailable("Already listed"); continue }
            result.append(Host(id: machine.id, name: title, source: tools, unavailable: ""))
        }
        return result
    }

    struct Counts: Equatable, Sendable {
        private(set) var hours = [UInt64](repeating: 0, count: PhoneActivity.hourCount)
        private(set) var total: UInt64 = 0

        private init() {}

        init?(_ report: BNUsageReport, window: Window) {
            guard !report.cut else { return nil }
            var seen: Set<[String]> = []
            for row in report.rows {
                guard row.keys.count == 2, !row.keys[1].allSatisfy(\.isWhitespace),
                    let index = window.keys.firstIndex(of: row.keys[0]), seen.insert(row.keys).inserted,
                    row.turns == 0, row.tsMs == 0, row.failures <= row.calls, add(row.calls, at: index)
                else { return nil }
            }
        }

        static func sum(_ results: [Self]) -> Self? {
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

        static func text(_ count: UInt64) -> String {
            count == 1 ? "1 tool call" : "\(count.formatted()) tool calls"
        }
    }
}
