import BastionKit
import SwiftUI

/// The drawer follows the first Mac’s verified login. The rail follows
/// the selected project, even on a different Mac.
struct PhoneDrawerUsage: Identifiable {
    struct ID: Hashable {
        let project: PhoneRailProject.ID?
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
    let organizationName: String
    private let offset: TimeInterval

    @MainActor init?(
        shown: Bool, hosts: [PhoneHost], now: Date = Date(), source: @MainActor (String) -> PhoneUsageSource?
    ) {
        guard shown, let host = hosts.first, let organization = host.work.organizations.first,
              let account = organization.accounts.first, !account.agent.isEmpty else { return nil }
        self.init(hosts: hosts, host: host, organization: organization, account: account,
                  project: nil, now: now, source: source)
    }

    @MainActor init?(shown: Bool, model: PhoneModel) {
        let hosts = model.hosts
        guard shown, let host = hosts.first,
              let live = PhoneUsageSource.live(recordID: host.id, model: model, home: true) else { return nil }
        guard let active = live.activeClaude else {
            self.init(shown: shown, hosts: hosts) { _ in live }
            return
        }
        guard let owner = live.organizations.first(where: { Self.claude(active, in: $0) != nil }) else { return nil }
        self.init(model: model, host: host, owner: owner, live: live, project: nil)
    }

    private static func claude(_ alias: String, in owner: BNOrganization) -> BNAgentAccount? {
        owner.accounts.first {
            AgentKinds.orClaude($0.agent) == AgentKinds.claude.id && $0.name.utf8.elementsEqual(alias.utf8)
        }
    }

    @MainActor init?(project: PhoneRailProject, model: PhoneModel) {
        let record = project.id.record
        let hosts = model.hosts
        guard project.current(model), !project.id.organization.isEmpty,
              let host = hosts.first(where: { $0.id == record }),
              let owner = host.work.organizations.first(where: { $0.organizationID == project.id.organization }),
              owner.organizationID.utf8.elementsEqual(project.id.organization.utf8),
              let live = PhoneUsageSource.live(recordID: record, model: model, home: true),
              let limit = live.homeLimits, limit.id.machine.connection == project.id.connection,
              limit.id.machine.hostID == project.id.host, limit.id.epoch == project.id.epoch,
              project.source.deviceID.utf8.elementsEqual(host.record.deviceID.utf8),
              project.source.commandGeneration == host.commandGeneration,
              project.source.recordGeneration == limit.id.machine.generation
        else { return nil }
        self.init(model: model, host: host, owner: owner, live: live, project: project)
    }

    @MainActor private init?(
        model: PhoneModel, host: PhoneHost, owner: BNOrganization, live: PhoneUsageSource, project: PhoneRailProject?
    ) {
        var live = live
        let record = host.id
        let device = host.record.deviceID
        let generation = host.commandGeneration
        guard !device.isEmpty, let limit = live.homeLimits,
              OrganizationAccounts.display(owner.name) == owner.name else { return nil }
        let active = project?.selected == false ? nil : live.activeClaude
        let account: BNAgentAccount
        if let active {
            guard let match = Self.claude(active, in: owner) else { return nil }
            account = match
        } else {
            guard owner.accounts.count == 1, let only = owner.accounts.first else { return nil }
            account = only
        }
        if account.agent.isEmpty {
            // Older accounts omit the provider. Only a verified active chat can
            // identify one for display. Keep the host record unchanged.
            guard let active, BastionID.isValid(account.accountID), BastionID.isValid(owner.organizationID),
                  PhoneUsageSource.uniquelyOwnedClaude(active, in: host.work, organization: owner.organizationID)
            else { return nil }
        } else {
            guard let kind = AgentKinds.of(id: account.agent), OrganizationAccounts.display(account.name) == account.name,
                  OrganizationAccounts.names(owner, in: host.work).contains("\(kind.name) · \(account.name)")
            else { return nil }
        }
        let organizations = live.organizations
        live.homeLimits = (limit.id, { [weak model] in
            guard let model, limit.current(), project?.current(model) != false,
                  project != nil || model.hosts.first?.id == record,
                  model.hosts.count(where: { $0.record.firstHostID == limit.id.machine.hostID }) == 1,
                  let latest = model.hosts.first(where: { $0.id == record }),
                  latest.commandGeneration == generation, latest.record.deviceID.utf8.elementsEqual(device.utf8)
            else { return false }
            if let active {
                guard model.chatRecordID == record, !model.chatCatchingUp, let chat = model.chat?.chatID,
                      let confirmed = PhoneUsageSource.activeClaude(in: latest.work, chatID: chat),
                      confirmed.utf8.elementsEqual(active.utf8) else { return false }
            }
            return latest.work.organizations == organizations
        })
        self.init(hosts: model.hosts, host: host, organization: owner, account: account,
                  project: project?.id, now: Date(), source: { _ in live })
    }

    @MainActor private init?(
        hosts: [PhoneHost], host: PhoneHost, organization: BNOrganization, account: BNAgentAccount,
        project: PhoneRailProject.ID?, now: Date, source: @MainActor (String) -> PhoneUsageSource?
    ) {
        let kind = AgentKinds.orClaude(account.agent)
        guard PhoneMachineRow.link(of: host) == .connected, !host.catchingUp,
              !account.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              kind == AgentKinds.id(.claude) || kind == AgentKinds.id(.codex)
        else { return nil }
        // The wire reports a vendor and account name, without their organization.
        let owners = host.work.organizations.flatMap(\.accounts).filter {
            AgentKinds.orClaude($0.agent) == kind && $0.name == account.name
        }
        guard owners.count == 1, hosts.count(where: { $0.id == host.id }) == 1,
              let live = source(host.id), live.organizations == host.work.organizations,
              live.currentLimits(on: host.id) else { return nil }
        let identity = live.homeLimits?.id
        if let identity {
            guard identity.machine.hostID == host.record.firstHostID, identity.epoch == host.host.epoch,
                  hosts.count(where: { $0.record.firstHostID == identity.machine.hostID }) == 1 else { return nil }
        }
        id = ID(
            project: project, recordID: host.id, connectionID: live.connectionID, hostID: identity?.machine.hostID,
            generation: identity?.machine.generation, epoch: identity?.epoch,
            organizationID: organization.organizationID, createdMs: organization.createdMs,
            accountID: account.accountID, window: .init(kind: kind, account: account.name, name: "session"))
        self.source = live
        organizationName = organization.name
        offset = live.now.timeIntervalSince(now)
    }

    var request: PhoneUsageLoader.Request {
        .init(recordID: id.recordID, period: nil, connectionID: id.connectionID, identity: source.homeLimits?.id)
    }

    @MainActor func checkedAccount(_ report: PhoneUsageReport?) -> PhoneHomeUsageAccount? {
        guard let report, source.currentLimits(on: id.recordID) else { return nil }
        return PhoneUsageWarning.homeAccounts(report, host: source).first {
            $0.id.kind == id.window.kind && $0.id.name.utf8.elementsEqual(id.window.account.utf8)
        }
    }

    /// Convert the reported reset to the phone's clock. A window without
    /// a reset cannot establish that its reading still applies.
    @MainActor func reading(_ report: PhoneUsageReport?, now: Date, window: PhoneAccountWindow = .five)
        -> (used: Double, reset: Date)? {
        guard let account = checkedAccount(report), id.project == nil || account.usageNote == nil,
              let limit = account.windows.first(where: { $0.id.name == window.rawValue }), !limit.expired,
              let percent = limit.percent, let reset = limit.reset?.addingTimeInterval(-offset), reset > now
        else { return nil }
        return (percent / 100, reset)
    }
}
