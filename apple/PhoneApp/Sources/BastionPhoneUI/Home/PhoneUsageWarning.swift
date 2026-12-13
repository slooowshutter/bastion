import BastionKit
import Foundation

/// A reset describes one reported window, never the state of a subscription.
enum PhoneUsageWarning: Equatable {
    case remaining(Double)
    case low(Double)
    case reached

    init?(_ window: PhoneUsageReport.Limit, now: Date) {
        guard !window.expired, let reset = window.reset, reset > now, reset < .distantFuture,
              let used = window.percent, used.isFinite, used >= 0 else { return nil }
        if used >= 100 { self = .reached }
        else if used >= Double(UsageMeterThresholds.redFrom) { self = .low(100 - used) }
        else { self = .remaining(100 - used) }
    }

    var text: String {
        switch self {
        case .remaining(let left): "\(left.formatted())% left"
        case .low(let left): "Running low · \(left.formatted())% left"
        case .reached: "Limit reached · 0% left"
        }
    }

    /// History is keyed by kind and alias. It has no organization or account ID.
    static func accounts(_ report: PhoneUsageReport, host: PhoneUsageSource) -> [PhoneHomeUsageAccount] {
        typealias ID = PhoneHomeUsageAccount.ID
        func alias(_ id: ID) -> ID {
            ID(kind: id.kind, name: id.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        var rows = PhoneHomeUsageAccount.rows(report, organizations: [])
        var seen = Set(rows.map(\.id))
        var owners: [ID: [(name: String, organization: String)]] = [:]
        for org in host.organizations {
            for account in org.accounts {
                let id = ID(kind: AgentKinds.orClaude(account.agent), name: account.name)
                owners[alias(id), default: []].append((account.name, org.name))
                if seen.insert(id).inserted {
                    let title = PhoneUsageReport.Window(kind: id.kind, account: id.name, name: "").title
                    rows.append(.init(id: id, title: title, organization: nil, windows: []))
                }
            }
        }
        let aliases = Dictionary(grouping: rows, by: { alias($0.id) })
        let current = report.limitOwners?.elementsEqual(host.organizations) {
            $0.organizationID == $1.organizationID && $0.createdMs == $1.createdMs && $0.accounts == $1.accounts
        }
        let stale = current == false || report.limitSource != host.models?.id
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
                organization: unique ? candidates.first.flatMap { OrganizationAccounts.display($0.organization) } : nil,
                windows: windows, usageNote: note)
        }
    }

    /// Count an account at most once, even if several of its windows ran out.
    static func summary(_ accounts: [PhoneHomeUsageAccount], now: Date) -> String {
        guard !accounts.isEmpty else { return "No limit readings." }
        var low = 0, reached = 0
        var incomplete = false
        for account in accounts {
            let known = account.windows.compactMap { Self($0, now: now) }
            if known.count != account.windows.count || known.isEmpty || account.usageNote != nil { incomplete = true }
            if known.contains(.reached) { reached += 1 }
            else if known.contains(where: { if case .low = $0 { true } else { false } }) { low += 1 }
        }
        var parts: [String] = []
        if reached > 0 { parts.append(reached == 1 ? "1 account at its limit." : "\(reached) accounts at their limit.") }
        if low > 0 { parts.append(low == 1 ? "1 account running low." : "\(low) accounts running low.") }
        if incomplete { parts.append("Some limits are unknown.") }
        return parts.isEmpty ? "No low or exhausted limits reported." : parts.joined(separator: " ")
    }
}
