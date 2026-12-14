import BastionKit
import Foundation

typealias PhoneUsageWarning = UsageAllowance

extension UsageAllowance {
    init?(_ window: PhoneUsageReport.Limit, now: Date) {
        guard !window.expired else { return nil }
        self.init(percent: window.percent, reset: window.reset, now: now)
    }

    /// History is keyed by kind and alias. It has no organization or account ID.
    static func accounts(_ report: PhoneUsageReport, host: PhoneUsageSource) -> [PhoneHomeUsageAccount] {
        checkedAccounts(report, organizations: host.organizations, source: host)
    }

    static func checkedAccounts(_ report: PhoneUsageReport, organizations: [BNOrganization], source: PhoneUsageSource?) -> [PhoneHomeUsageAccount] {
        typealias ID = PhoneHomeUsageAccount.ID
        func alias(_ id: ID) -> ID {
            ID(kind: id.kind, name: id.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        var rows = PhoneHomeUsageAccount.rows(report, organizations: [])
        var seen = Set(rows.map(\.id))
        var owners: [ID: [(name: String, organization: String?)]] = [:]
        let groups = Dictionary(grouping: organizations, by: \.organizationID)
        let assignments = Dictionary(grouping: organizations.flatMap(\.accounts), by: \.accountID)
        for org in organizations {
            for account in org.accounts {
                let id = ID(kind: AgentKinds.orClaude(account.agent), name: account.name)
                let clear = groups[org.organizationID]?.count == 1
                    && (account.accountID.isEmpty || assignments[account.accountID]?.count == 1)
                    && (source?.connectionID == nil || (!account.accountID.isEmpty && !org.organizationID.isEmpty))
                owners[alias(id), default: []].append((account.name, clear ? OrganizationAccounts.display(org.name) : nil))
                if seen.insert(id).inserted {
                    let title = PhoneUsageReport.Window(kind: id.kind, account: id.name, name: "").title
                    rows.append(.init(id: id, title: title, organization: nil, windows: []))
                }
            }
        }
        let aliases = Dictionary(grouping: rows, by: { alias($0.id) })
        let current = report.limitOwners?.elementsEqual(organizations) {
            $0.organizationID == $1.organizationID && $0.createdMs == $1.createdMs && $0.accounts == $1.accounts
        }
        let stale = current == false || (source?.homeLimits != nil && current == nil)
            || report.limitSource != (source?.models?.id ?? source?.homeLimits?.id)
        return rows.map { row in
            let key = alias(row.id)
            let candidates = owners[key] ?? []
            let valid = OrganizationAccounts.display(row.id.name) == row.id.name && AgentKinds.of(id: row.id.kind) != nil
            let unique = valid && candidates.count <= 1 && aliases[key]?.count == 1
                && candidates.allSatisfy { $0.name.utf8.elementsEqual(row.id.name.utf8) }
            var windows = row.windows.compactMap { window -> PhoneUsageReport.Limit? in
                guard !report.uncertainWindows.contains(window.id),
                      !window.id.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !window.id.name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || $0.properties.isBidiControl })
                else { return nil }
                // Static, precomputed rows have no history sample. Never use
                // their display value as evidence for a connected reading.
                guard let point = window.point else {
                    guard source == nil, report.limitOwners == nil, report.limitSource == nil,
                          let value = window.percent, value.isFinite, value >= 0 else { return nil }
                    return window
                }
                if let source, point.tsMs == 0 || Date(timeIntervalSince1970: Double(point.tsMs) / 1000) > source.now {
                    return nil
                }
                guard let reset = window.reset, reset < .distantFuture else {
                    return .init(id: window.id, percent: nil, reset: nil, expired: false)
                }
                return window
            }
            let note: String?
            if !unique || stale || report.limitsCut || report.limitsError != nil {
                windows = []
                if !valid { note = "The account couldn’t be verified." }
                else if !unique { note = "Several accounts share this name. Limits can’t be matched." }
                else if stale { note = "The account data changed. Refresh usage." }
                else { note = "Current limits unavailable." }
            } else if windows.count != row.windows.count {
                note = "Some readings are incomplete or conflicting."
            } else if windows.isEmpty {
                note = "No limit readings for this account."
            } else {
                note = nil
            }
            return PhoneHomeUsageAccount(
                id: row.id, title: valid ? row.title : "Unverified account",
                organization: unique ? candidates.first?.organization : nil,
                windows: windows, usageNote: note)
        }
    }

    static func homeAccounts(_ report: PhoneUsageReport, host: PhoneUsageSource) -> [PhoneHomeUsageAccount] {
        accounts(report, host: host).map { account in
            guard account.organization == nil else { return account }
            var unknown = account
            unknown.windows = []
            unknown.usageNote = unknown.usageNote ?? "This account couldn’t be matched to an organization."
            return unknown
        }
    }

    /// Highlight the most used verified all-model week. A model-specific
    /// ceiling and a five-hour sample say nothing about the weekly balance.
    @MainActor static func weekly(_ accounts: [PhoneHomeUsageAccount], now: Date) -> String? {
        let readings = accounts.compactMap { account -> (used: Double, text: String)? in
            guard let organization = account.organization, account.usageNote == nil,
                  let week = account.windows.first(where: { $0.id.name == PhoneAccountWindow.week.rawValue }),
                  let point = week.point, point.tsMs > 0, Date(timeIntervalSince1970: Double(point.tsMs) / 1000) <= now,
                  point.kind == account.id.kind,
                  point.account.utf8.elementsEqual(account.id.name.utf8), point.window == week.id.name,
                  let used = week.percent, let allowance = Self(week, now: now) else { return nil }
            let reset = PhoneHomeUsageMeter(limit: week, now: now).reset
            return (used, "\(account.title) · \(organization) · This week · \(allowance.text) · \(reset)")
        }
        return readings.max { $0.used < $1.used }?.text
    }

    @MainActor static func waitingAccounts(
        _ rows: [UsageWaitAction.Target], on host: PhoneUsageSource, selected: PhoneMachineRow?,
        report: PhoneUsageReport?, zone: TimeZone, locale: Locale
    ) -> String? {
        guard let selected, let source = host.models, source.current(), let epoch = source.id.epoch,
              let live = host.turns, live.link.source == source.id.machine, live.link.epoch == epoch,
              live.link.source.connection == host.connectionID, live.link.source.recordID == selected.id,
              let current = live.current(selected), let clock = live.turnClock?(), clock.host.recordID == selected.id,
              current.work.organizations == host.organizations, host.waiting?() == rows else { return nil }
        let now = clock.host.now()
        guard now.timeIntervalSince1970 > 0, now < .distantFuture else { return nil }
        var latest: [LimitPoint] = []
        if let report, report.splitRevision(on: host, selected: selected.id) != nil {
            let since = PhoneUsageRange(.week, now: now, timeZone: zone).limitsFromMs
            for account in accounts(report, host: host) where account.organization != nil && account.usageNote == nil {
                let windows = account.windows.compactMap { window -> LimitPoint? in
                    guard let point = window.point, point.kind == account.id.kind,
                          point.account.utf8.elementsEqual(account.id.name.utf8), point.tsMs >= since,
                          point.window.utf8.elementsEqual(window.id.name.utf8),
                          window.reset == Date(timeIntervalSince1970: Double(point.resetsAtMs) / 1000),
                          window.percent == point.usedPercent || window.expired else { return nil }
                    return point
                }
                if windows.count == account.windows.count { latest.append(contentsOf: windows) }
            }
        }
        return UsageWait.accountSummary(rows.map(\.policy), in: current.work, latest: latest,
                                        now: now, timeZone: zone, locale: locale)
    }

    static func summary(_ accounts: [PhoneHomeUsageAccount], now: Date) -> String {
        var incomplete = false
        let readings = accounts.map { account in
            let known = account.windows.compactMap { Self($0, now: now) }
            if known.count != account.windows.count || account.usageNote != nil { incomplete = true }
            return known
        }
        return summary(readings, incomplete: incomplete)
    }
}
