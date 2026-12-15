import BastionKit
import Foundation

/// Keep the dashboard's account states separate from the history chart.
/// A point in history may describe an old owner or a window that already reset.
struct DashboardUsageWarning {
    struct Reading {
        let percent: Double
        let allowance: UsageAllowance
    }

    struct Report {
        private let owners: [BNOrganization]
        private(set) var latest: [LimitPoint] = []
        private(set) var incomplete = false
        let cut: Bool
        var generation: Int?
        struct WaitOrigin: Equatable {
            let host: String
            let welcome: String
            let stream: Int
            let epoch: UInt32
        }
        var waitOrigin: WaitOrigin?
        private(set) var waitWindows: [LimitPoint] = []

        private static func consistent(_ sample: BNLimitSample) -> Bool {
            sample.usedPercent >= 100 || (sample.status != "limited" && sample.status != "rejected")
        }

        init(owners: [BNOrganization], samples: [BNLimitSample], range: Range<UInt64>, cut: Bool) {
            self.owners = owners
            self.cut = cut
            guard !cut else { return }
            // The account cards below cover Claude. Waiting chats can also be
            // on Codex. Keep ties so a conflicting window cannot win by order.
            let groups = Dictionary(grouping: samples) {
                [AgentKinds.orClaude($0.agent), $0.account, LimitPoint($0).window]
            }
            for values in groups.values {
                guard let last = values.map(\.tsMs).max() else { continue }
                for sample in values where sample.tsMs == last {
                    var point = LimitPoint(sample)
                    if !range.contains(last) || !Self.consistent(sample) {
                        point.usedPercent = nil
                    }
                    waitWindows.append(point)
                }
            }
            let claude = samples.filter { $0.agent.isEmpty || $0.agent == AgentKinds.claude.id }
            let byAccount = Dictionary(grouping: claude) { $0.account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            for samples in byAccount.values {
                guard let name = samples.first?.account,
                      OrganizationAccounts.claudeOwner(of: name, in: owners) != nil,
                      samples.allSatisfy({ $0.account.utf8.elementsEqual(name.utf8) }) else {
                    incomplete = true
                    continue
                }
                let windows = Dictionary(grouping: samples, by: { UsageSummary.label(of: LimitPoint($0).window) })
                for values in windows.values {
                    guard let last = values.max(by: { $0.tsMs < $1.tsMs }) else { continue }
                    let point = LimitPoint(last)
                    // A missing value at a newer timestamp supersedes the older number too.
                    guard point.tsMs > 0, range.contains(point.tsMs),
                          point.window == UsageSummary.session || point.window.hasPrefix("weekly_"),
                          OrganizationAccounts.display(point.window) == point.window,
                          let used = point.usedPercent, used.isFinite, used >= 0,
                          values.allSatisfy({ sample in
                              if sample.tsMs != point.tsMs { return true }
                              return sample.hasUsedPercent && sample.usedPercent == used && sample.resetsAtMs == point.resetsAtMs
                                  && LimitPoint(sample).window.utf8.elementsEqual(point.window.utf8)
                                  && Self.consistent(sample)
                          }) else {
                        incomplete = true
                        continue
                    }
                    latest.append(point)
                }
            }
        }

        func matches(_ current: [BNOrganization]) -> Bool {
            owners.elementsEqual(current) { old, new in
                old.organizationID == new.organizationID && old.createdMs == new.createdMs
                    && old.name.utf8.elementsEqual(new.name.utf8) && old.accounts == new.accounts
                    && zip(old.accounts, new.accounts).allSatisfy { $0.name.utf8.elementsEqual($1.name.utf8) }
            }
        }
    }

    let sections: [UsageAccountSection]
    let line: String
    private(set) var readings: [String: [String: Reading]] = [:]

    init(owners: [BNOrganization]?, report: Report?, now: Date, zone: TimeZone, error: String = "") {
        guard let owners else {
            sections = []
            line = error.isEmpty ? "Current limits unavailable." : error
            return
        }
        let known = owners.flatMap(\.accounts).filter { $0.agent == AgentKinds.claude.id }
        let accounts = known.compactMap { account -> UsageAccount? in
            guard OrganizationAccounts.display(account.name) == account.name else { return nil }
            let owner = OrganizationAccounts.claudeOwner(of: account.name, in: owners)
            return UsageAccount(name: account.name, organization: owner?.name ?? "")
        }
        guard let report, report.matches(owners), !report.cut, error.isEmpty else {
            sections = UsageSummary().sections(accounts: accounts, now: now, timeZone: zone)
            line = error.isEmpty ? "Current limits unavailable. Refresh usage on this Mac." : error
            return
        }
        var summary = UsageSummary()
        var incomplete = report.incomplete || known.count != accounts.count
        for point in report.latest {
            let reset = Date(timeIntervalSince1970: Double(point.resetsAtMs) / 1000)
            let age = now.timeIntervalSince1970 * 1000 - Double(point.tsMs)
            guard age >= 0, age <= Double(UsageSummary.span), let used = point.usedPercent,
                  let allowance = UsageAllowance(percent: used, reset: reset, now: now) else {
                incomplete = true
                continue
            }
            let label = UsageSummary.label(of: point.window)
            readings[point.account, default: [:]][label] = Reading(percent: used, allowance: allowance)
            summary.points.append(point)
        }
        sections = summary.sections(accounts: accounts, now: now, timeZone: zone)
        var states: [[UsageAllowance]] = []
        for section in sections {
            states.append(readings[section.account.name]?.values.map(\.allowance) ?? [])
        }
        let status = UsageAllowance.summary(states, incomplete: incomplete)
        if summary.points.contains(where: { $0.window == UsageSummary.week }) {
            line = "Weekly pace · " + summary.weekLine(accounts: accounts, now: now, timeZone: zone) + " " + status
        } else {
            line = status
        }
    }
}
