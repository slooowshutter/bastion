import BastionKit
import Foundation
import Observation

@MainActor @Observable
final class PhoneToolsInventoryRead {
    struct Choice: Equatable, Identifiable {
        let link: PhoneMachineLink.ID
        let keys: AgentInventoryKeys
        let label: String
        // Changes to an agent's command or environment invalidate a read.
        // Never keep the command, environment or git identity with these rows.
        let agentRevision: Int
        let organizationRevision: Int
        var id: AgentInventoryKeys { keys }
    }

    private(set) var choices: [Choice] = []
    private(set) var choice: Choice?
    private(set) var visit = UUID()
    private(set) var servers: [BNAgentServer]?
    private(set) var problem: String?
    private var task: Task<Void, Never>?
    var busy: Bool { task != nil }

    static func options(_ machine: PhoneMachineRow, model: PhoneModel) -> [Choice] {
        let id = machine.recordID
        guard let connection = model.connection(ofRecord: id),
              let link = PhoneMachineLink(id, hosts: model.hosts, connection: connection,
                                          generation: model.modelListsConnection[id, default: 0]),
              link.matches(machine), link.id.epoch != nil, BastionID.isValid(link.id.source.hostID),
              link.host.toolServers != nil else { return [] }
        let work = link.host.work
        var result: [Choice] = []
        for owner in work.organizations {
            guard BastionID.isValid(owner.organizationID), owner.createdMs > 0, owner.unknownFields.data.isEmpty,
                  OrganizationAccounts.display(owner.name) == owner.name,
                  work.organizations.count(where: { $0.organizationID == owner.organizationID }) == 1,
                  work.organizations.count(where: { $0.name.lowercased() == owner.name.lowercased() }) == 1 else { continue }
            let names = OrganizationAccounts.names(owner, in: work)
            for agent in work.agents {
                guard agent.builtIn, !agent.hasModelProvider, agent.unknownFields.data.isEmpty,
                      let kind = AgentKinds.of(agent), kind.builtInID == agent.agentID, kind.flavor == agent.flavor,
                      kind.kind == .claude || kind.kind == .codex || kind.flavor == "opencode",
                      work.agents.count(where: { $0.agentID == agent.agentID }) == 1 else { continue }
                let accounts = owner.accounts.filter { $0.agent == kind.id }
                let slots = accounts.compactMap { account -> String? in
                    guard BastionID.isValid(account.accountID), account.unknownFields.data.isEmpty,
                          OrganizationAccounts.display(account.name) == account.name,
                          names.contains("\(AgentKinds.name(ofKind: account.agent)) · \(account.name)") else { return nil }
                    return account.name
                }
                // OpenCode always reads account a. A conflicting assignment is not a choice.
                if kind.kind == .acp, !accounts.isEmpty, accounts.count != 1 || slots != ["a"] { continue }
                for account in kind.kind == .acp ? ["a"] : slots {
                    let keys = AgentInventoryKeys(agent: agent.agentID, account: account,
                                                  organizationID: owner.organizationID, workspaceID: "")
                    result.append(Choice(link: link.id, keys: keys, label: "\(owner.name) · \(kind.name) · \(account)",
                                         agentRevision: agent.hashValue, organizationRevision: owner.hashValue))
                }
            }
        }
        return result
    }

    func reset(_ options: [Choice]) {
        task?.cancel()
        task = nil
        visit = UUID()
        choices = options
        choice = options.count == 1 ? options.first : nil
        servers = nil
        problem = nil
    }

    func select(_ target: Choice, visit: UUID) {
        guard self.visit == visit, choices.contains(target), choice != target else { return }
        reset(choices)
        choice = target
    }

    func read(_ shown: Choice, visit: UUID, on machine: PhoneMachineRow, model: PhoneModel,
              selected: @escaping @MainActor () -> Bool) {
        @MainActor func current() -> Bool {
            self.visit == visit && self.choice == shown && selected() && self.choices == Self.options(machine, model: model)
        }
        guard !busy, current(), let connection = model.connection(ofRecord: machine.recordID) else { return }
        servers = nil
        problem = nil
        task = Task {
            defer { if self.visit == visit { self.task = nil } }
            guard !Task.isCancelled, current() else { return }
            let rows: [BNAgentServer]?
            do {
                rows = try await connection.listAgentServers(
                    shown.keys, generation: shown.link.commandGeneration, expectedHostID: shown.link.source.hostID)
            } catch {
                rows = nil
            }
            // A dropped request can resume before the model sees the disconnected host.
            guard await connection.chatActionGeneration == shown.link.commandGeneration,
                  !Task.isCancelled, current() else { return }
            if let rows {
                self.servers = rows
            } else {
                self.problem = "Couldn’t read these servers. Check the Mac and try again."
            }
        }
    }
}
