import Foundation

/// A copy has its own login. Only the public identity of the original leaves the Mac.
public enum CheckedServerCopy {
    public struct Review: Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
        public let request: BNCheckAgentServerCopy
        public let revision: String
        public let hubName: String
        let visit: UUID

        public var debugDescription: String { "CheckedServerCopy.Review(<redacted>)" }
        public var customMirror: Mirror { Mirror(self, children: ["review": "<redacted>"], displayStyle: .struct) }
    }

    public static func request(
        _ keys: AgentInventoryKeys, server: BNAgentServer, organization: BNOrganization
    ) -> BNCheckAgentServerCopy? {
        guard keys.workspaceID.isEmpty, server.plugins.isEmpty, server.errorCode.isEmpty,
              let row = AgentInventoryKeys.projectedServer(server),
              row.transport == "http", row.copyable, !row.off, !row.inBastion else { return nil }
        var request = BNCheckAgentServerCopy()
        request.agent = keys.agent
        request.account = keys.account
        request.organizationID = keys.organizationID
        request.organizationCreatedMs = organization.createdMs
        request.name = row.name
        request.urlHost = row.urlHost
        request.status = row.status
        return valid(request, for: organization) ? request : nil
    }

    private static func valid(_ request: BNCheckAgentServerCopy, for owner: BNOrganization) -> Bool {
        let keys = AgentInventoryKeys(agent: request.agent, account: request.account,
                                      organizationID: request.organizationID, workspaceID: "")
        guard request.unknownFields.data.isEmpty, keys.homeServerRequest != nil, keys.canSwitch(request.name),
              !request.name.contains("@"), OrganizationAccounts.display(request.name) == request.name,
              AgentInventoryReply.copyName(request.name) != nil, publicHost(request.urlHost),
              request.status == "connected" || request.status == "configured",
              owner.unknownFields.data.isEmpty, OrganizationAccounts.verified(owner, in: [owner]),
              owner.organizationID.utf8.elementsEqual(request.organizationID.utf8),
              BranchHistory.validTime(owner.createdMs), owner.createdMs == request.organizationCreatedMs,
              let kind = AgentKinds.all.first(where: { $0.builtInID.utf8.elementsEqual(request.agent.utf8) })
        else { return false }
        let accounts = owner.accounts.filter { $0.agent == kind.id }
        if kind.kind == .acp {
            guard accounts.count <= 1 else { return false }
            if accounts.isEmpty { return true } // OpenCode's only inventory account is a.
        }
        return accounts.contains { $0.name.utf8.elementsEqual(request.account.utf8) && $0.unknownFields.data.isEmpty }
    }

    private static func publicHost(_ host: String) -> Bool {
        guard host.utf8.count <= Limits.mcpUrlMaxBytes, OrganizationAccounts.display(host) == host,
              host.wholeMatch(of: /[a-z0-9-]+(?:\.[a-z0-9-]+)+/) != nil else { return false }
        let labels = host.split(separator: ".")
        guard labels.allSatisfy({ !$0.hasPrefix("-") && !$0.hasSuffix("-") }),
              let last = labels.last, last.first?.isLetter == true,
              !["localhost", "local", "internal", "lan", "home", "corp"].contains(String(last))
        else { return false }
        return host != "home.arpa" && !host.hasSuffix(".home.arpa")
    }

    // Swift string equality would also accept a different Unicode spelling.
    static func matches(_ target: BNCheckAgentServerCopy, _ request: BNCheckAgentServerCopy) -> Bool {
        target.unknownFields.data.isEmpty && target.organizationCreatedMs == request.organizationCreatedMs
            && target.organizationID.utf8.elementsEqual(request.organizationID.utf8)
            && target.agent.utf8.elementsEqual(request.agent.utf8)
            && target.account.utf8.elementsEqual(request.account.utf8)
            && target.name.utf8.elementsEqual(request.name.utf8)
            && target.urlHost.utf8.elementsEqual(request.urlHost.utf8)
            && target.status.utf8.elementsEqual(request.status.utf8)
            && target.expectedRevision.utf8.elementsEqual(request.expectedRevision.utf8)
    }

    /// A fresh snapshot, even with the same IDs, ends the visit used for a review.
    struct Source {
        private var owner: BNOrganization?
        private var agents: Set<String>
        var visit = UUID()

        init?(_ snapshot: BNHostSnapshot) {
            guard snapshot.supportsCheckedServerCopy, snapshot.organizations.count == 1,
                  let first = snapshot.organizations.first else { return nil }
            owner = first
            let rows = Dictionary(grouping: snapshot.agents, by: \.agentID)
            agents = Set(rows.values.compactMap { group in
                guard group.count == 1, let entry = group.first, Self.eligible(entry) else { return nil }
                return entry.agentID
            })
        }

        func accepts(_ request: BNCheckAgentServerCopy) -> Bool {
            guard let owner, agents.contains(request.agent) else { return false }
            return CheckedServerCopy.valid(request, for: owner)
        }

        private static func eligible(_ entry: BNAgent) -> Bool {
            guard entry.builtIn, !entry.hasModelProvider, entry.unknownFields.data.isEmpty,
                  let kind = AgentKinds.of(entry) else { return false }
            return kind.builtInID == entry.agentID && kind.flavor == entry.flavor
        }

        mutating func apply(_ update: BNHostEvent) {
            switch update.event {
            case .organizationUpserted(let next)?:
                // A second organization makes a global hub copy ineligible.
                owner = next.organizationID == owner?.organizationID ? next : nil
            case .agentUpserted(let entry)?:
                agents.remove(entry.agentID)
                if Self.eligible(entry) { agents.insert(entry.agentID) }
            case .agentRemoved(let row)?:
                agents.remove(row.id)
            default: return
            }
            visit = UUID()
        }
    }
}
