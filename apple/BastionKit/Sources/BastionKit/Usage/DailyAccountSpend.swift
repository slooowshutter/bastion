import Foundation

/// Prices reported by agents, grouped using the host's fixed-offset day keys.
/// Account labels describe the recorded usage. They do not prove which login paid.
public struct DailyAccountSpend: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        public let interval: Range<UInt64>
        public let offsetMinutes: Int
        private let zoneID: String
        private let kinds: [String: String]
        private let owners: [String: Owner]

        private struct Owner: Equatable, Sendable {
            let name: String
            let createdMs: UInt64
            let accounts: [BNAgentAccount]

            static func == (lhs: Self, rhs: Self) -> Bool {
                // Usage rows identify an account by the exact spelling recorded for that turn.
                lhs.createdMs == rhs.createdMs && lhs.name.utf8.elementsEqual(rhs.name.utf8)
                    && lhs.accounts == rhs.accounts && zip(lhs.accounts, rhs.accounts).allSatisfy {
                        $0.name.utf8.elementsEqual($1.name.utf8)
                    }
            }
        }

        public init?(interval: Range<UInt64>, timeZone: TimeZone, work: WorkState) {
            guard !interval.isEmpty, let end = Double(exactly: interval.upperBound) else { return nil }
            let date = Date(timeIntervalSince1970: end / 1000)
            let seconds = timeZone.secondsFromGMT(for: date)
            guard seconds.isMultiple(of: 60) else { return nil }
            self.interval = interval
            offsetMinutes = seconds / 60
            zoneID = timeZone.identifier
            kinds = Dictionary(grouping: work.agents, by: \.agentID).compactMapValues { entries in
                guard entries.count == 1, let agent = entries.first, !agent.hasModelProvider,
                      agent.agentID.utf8.count <= Limits.agentIdMax,
                      agent.agentID.wholeMatch(of: /[a-z][a-z0-9-]*/) != nil else { return nil }
                return AgentKinds.of(agent)?.id
            }
            var known = [String: Owner]()
            for org in work.organizations where org.createdMs > 0
                && OrganizationAccounts.verified(org, in: work.organizations) {
                known[org.organizationID] = Owner(name: org.name, createdMs: org.createdMs, accounts: org.accounts)
            }
            owners = known
        }

        var query: BNUsageQuery {
            var query = BNUsageQuery()
            query.fromMs = interval.lowerBound
            query.toMs = interval.upperBound
            query.groupBy = [.day, .organization, .agent, .account]
            query.utcOffsetMinutes = Int32(offsetMinutes)
            return query
        }

        fileprivate func label(_ keys: [String], before end: UInt64) -> String {
            guard let owner = owners[keys[1]], owner.createdMs < end,
                  let kind = kinds[keys[2]], let agent = AgentKinds.of(id: kind),
                  let account = owner.accounts.first(where: { $0.agent == kind && $0.name.utf8.elementsEqual(keys[3].utf8) }),
                  OrganizationAccounts.display(account.name) == account.name else { return "Other" }
            return "\(owner.name) · \(agent.name) · \(account.name)"
        }
    }

    public struct Part: Equatable, Sendable {
        public let account: String
        public let usd: Double
    }

    public struct Day: Equatable, Sendable {
        public let key: String
        public let totalUSD: Double
        public let parts: [Part]
    }

    public let days: [Day]
    public let totalUSD: Double
    public let offsetMinutes: Int
    public let accounts: [String]
}

extension DailyAccountSpend {
    public init?(_ report: BNUsageReport, request: Request) {
        guard !report.cut, let zone = TimeZone(secondsFromGMT: request.offsetMinutes * 60) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.calendar = calendar
        date.timeZone = zone
        date.dateFormat = "yyyy-MM-dd"

        var seen = Set<[String]>()
        var grouped = [String: [String: Double]]()
        var ends = [String: UInt64]()
        var labels = Set<String>()
        for row in report.rows {
            let keys = row.keys
            let price = row.costReportedUsd
            guard keys.count == 4, seen.insert(keys).inserted, row.turns > 0,
                  price.isFinite, price >= 0 else { return nil }
            let key = keys[0]
            if ends[key] == nil {
                guard key.utf8.count == "yyyy-MM-dd".utf8.count,
                      let start = date.date(from: key), date.string(from: start) == key,
                      let next = calendar.date(byAdding: .day, value: 1, to: start),
                      let end = UInt64(exactly: next.timeIntervalSince1970 * 1000),
                      start.timeIntervalSince1970 * 1000 < Double(request.interval.upperBound),
                      end > request.interval.lowerBound else { return nil }
                ends[key] = min(end, request.interval.upperBound)
            }
            guard let end = ends[key] else { return nil }
            let name = request.label(keys, before: end)
            labels.insert(name)
            grouped[key, default: [:]][name, default: 0] += price
        }

        days = grouped.keys.sorted().map { key in
            let values = grouped[key] ?? [:]
            let parts = values.keys.sorted().map { Part(account: $0, usd: values[$0] ?? 0) }
            return Day(key: key, totalUSD: parts.reduce(0) { $0 + $1.usd }, parts: parts)
        }
        totalUSD = days.reduce(0) { $0 + $1.totalUSD }
        guard totalUSD.isFinite else { return nil }
        accounts = labels.sorted()
        offsetMinutes = request.offsetMinutes
    }
}
