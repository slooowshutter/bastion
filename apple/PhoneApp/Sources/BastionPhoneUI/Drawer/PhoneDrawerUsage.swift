import BastionKit
import SwiftUI

/// A3163. The drawer shows the first account of the first organization on
/// the first Mac. A connected Mac further down the list cannot stand in for it.
struct PhoneDrawerUsage: Identifiable {
    struct ID: Hashable {
        let recordID: String
        let connectionID: ObjectIdentifier?
        let hostID: String?
        let generation: Int?
        let epoch: UInt32?
        let organizationID: String
        let createdMs: UInt64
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
        guard owners.count == 1, hosts.count(where: { $0.id == host.id }) == 1,
              let live = source(host.id), live.organizations == host.work.organizations,
              live.currentLimits(on: host.id) else { return nil }
        let identity = live.homeLimits?.id
        if let identity {
            guard identity.machine.hostID == host.record.firstHostID, identity.epoch == host.host.epoch,
                  hosts.count(where: { $0.record.firstHostID == identity.machine.hostID }) == 1 else { return nil }
        }
        id = ID(
            recordID: host.id, connectionID: live.connectionID, hostID: identity?.machine.hostID,
            generation: identity?.machine.generation, epoch: identity?.epoch,
            organizationID: organization.organizationID, createdMs: organization.createdMs,
            accountID: account.accountID, window: .init(kind: account.agent, account: account.name, name: "session"))
        self.source = live
        offset = live.now.timeIntervalSince(now)
    }

    var request: PhoneUsageLoader.Request {
        .init(recordID: id.recordID, period: nil, connectionID: id.connectionID, identity: source.homeLimits?.id)
    }

    /// Convert the reported reset to the phone's clock. Without a reset the
    /// drawer can't tell whether the five-hour window still applies.
    @MainActor func reading(_ report: PhoneUsageReport?, now: Date) -> (used: Double, reset: Date)? {
        guard let report, source.currentLimits(on: id.recordID),
            let account = PhoneUsageWarning.homeAccounts(report, host: source).first(where: {
                $0.id.kind == id.window.kind && $0.id.name.utf8.elementsEqual(id.window.account.utf8)
            }),
            let limit = account.windows.first(where: { $0.id == id.window }), !limit.expired,
            let percent = limit.percent, let reset = limit.reset?.addingTimeInterval(-offset), reset > now
        else { return nil }
        return (percent / 100, reset)
    }
}
