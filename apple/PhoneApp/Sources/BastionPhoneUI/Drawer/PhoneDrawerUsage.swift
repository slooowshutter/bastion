import BastionKit
import SwiftUI

/// A3163. The drawer shows the first account of the first organization on
/// the first Mac. A connected Mac further down the list cannot stand in for it.
struct PhoneDrawerUsage: Identifiable {
    struct ID: Hashable {
        let recordID: String
        let connectionID: ObjectIdentifier?
        let organizationID: String
        let accountID: String
        let window: PhoneUsageReport.Window
    }

    let id: ID
    let source: PhoneUsageSource
    private let offset: TimeInterval

    @MainActor init?(
        shown: Bool, hosts: [PhoneHost], now: Date = Date(), source: @MainActor (String) -> PhoneUsageSource?
    ) {
        guard shown, let host = hosts.first, PhoneMachineRow.link(of: host) == .connected, !host.catchingUp,
            let organization = host.work.organizations.first, let account = organization.accounts.first,
            !account.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            account.agent == AgentKinds.id(.claude) || account.agent == AgentKinds.id(.codex)
        else { return nil }
        // The wire reports a vendor and account name, without their organization.
        let owners = host.work.organizations.flatMap(\.accounts).filter { $0.agent == account.agent && $0.name == account.name }
        guard owners.count == 1, let live = source(host.id), live.organizations == host.work.organizations else { return nil }
        id = ID(
            recordID: host.id, connectionID: live.connectionID, organizationID: organization.organizationID,
            accountID: account.accountID, window: .init(kind: account.agent, account: account.name, name: "session"))
        self.source = live
        offset = live.now.timeIntervalSince(now)
    }

    var request: PhoneUsageLoader.Request {
        .init(recordID: id.recordID, period: nil, connectionID: id.connectionID)
    }

    /// Convert the reported reset to the phone's clock. Without a reset the
    /// drawer can't tell whether the five-hour window still applies.
    func reading(_ report: PhoneUsageReport?, now: Date) -> (used: Double, reset: Date)? {
        guard let report, !report.limitsCut, report.limitsError == nil,
            let limit = report.limits.first(where: { $0.id == id.window }), !limit.expired,
            let percent = limit.percent, let reset = limit.reset?.addingTimeInterval(-offset), reset > now
        else { return nil }
        return (percent / 100, reset)
    }
}
