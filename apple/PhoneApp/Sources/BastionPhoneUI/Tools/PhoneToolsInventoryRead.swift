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
    private(set) var revision = UUID()
    private(set) var servers: [BNAgentServer]?
    private(set) var problem: String?
    private(set) var review: Review?
    private(set) var confirmation: String?
    private var task: Task<Void, Never>?
    var busy: Bool { task != nil }

    struct Review: Equatable {
        let id = UUID()
        let choice: Choice
        let server: BNAgentServer
        let mac: String
        let visit: UUID
        let revision: UUID

        var action: String { server.off ? "Turn on" : "Turn off" }
        var agent: String { AgentKinds.name(ofAgent: choice.keys.agent, in: []) }
        var question: String { "\(action) \(server.name) for \(agent) on \(mac)?" }
        var detail: String {
            "This applies to all accounts and folders for \(agent) in Bastion on \(mac). "
                + "The agent restarts on the next prompt. Hub settings stay the same."
        }
        var receipt: String {
            "\(server.name) is \(server.off ? "on" : "off") for \(agent) on \(mac) from the next prompt."
        }
    }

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
        replace(nil)
    }

    func select(_ target: Choice, visit: UUID) {
        guard self.visit == visit, choices.contains(target), choice != target else { return }
        reset(choices)
        choice = target
    }

    private func replace(_ rows: [BNAgentServer]?) {
        // A refresh can return identical names and states. Retire every old control anyway.
        revision = UUID()
        servers = rows
        review = nil
        confirmation = nil
        problem = nil
    }

    private func current(_ shown: Choice, visit: UUID, on machine: PhoneMachineRow, model: PhoneModel) -> Bool {
        self.visit == visit && choice == shown && choices == Self.options(machine, model: model)
    }

    func read(_ shown: Choice, visit: UUID, on machine: PhoneMachineRow, model: PhoneModel,
              selected: @escaping @MainActor () -> Bool) {
        guard !busy, selected(), current(shown, visit: visit, on: machine, model: model),
              let connection = model.connection(ofRecord: machine.recordID) else { return }
        replace(nil)
        task = Task {
            defer { if self.visit == visit { self.task = nil } }
            guard !Task.isCancelled, selected(), current(shown, visit: visit, on: machine, model: model) else { return }
            let rows: [BNAgentServer]?
            do {
                rows = try await connection.listAgentServers(
                    shown.keys, generation: shown.link.commandGeneration, expectedHostID: shown.link.source.hostID)
            } catch {
                rows = nil
            }
            // A dropped request can resume before the model sees the disconnected host.
            guard await connection.chatActionGeneration == shown.link.commandGeneration,
                  !Task.isCancelled, selected(), current(shown, visit: visit, on: machine, model: model) else { return }
            if let rows {
                replace(rows)
            } else {
                self.problem = "Couldn’t read these servers. Check the Mac and try again."
            }
        }
    }

    private func matches(_ target: Review, on machine: PhoneMachineRow, model: PhoneModel) -> Bool {
        revision == target.revision && machine.machine.name.utf8.elementsEqual(target.mac.utf8)
            && current(target.choice, visit: target.visit, on: machine, model: model)
            && servers?.contains(where: {
                $0.name.utf8.elementsEqual(target.server.name.utf8) && $0 == target.server
            }) == true
    }

    func prepare(_ server: BNAgentServer, choice: Choice, visit: UUID, revision: UUID,
                 on machine: PhoneMachineRow, model: PhoneModel, selected: Bool) -> Bool {
        let target = Review(choice: choice, server: server, mac: machine.machine.name, visit: visit, revision: revision)
        guard !busy, review == nil, selected, server.status != "unknown",
              matches(target, on: machine, model: model) else { return false }
        confirmation = nil
        review = target
        return true
    }

    func cancel(_ target: Review) {
        if review == target { review = nil }
    }

    func confirm(_ target: Review, on machine: PhoneMachineRow, model: PhoneModel,
                 selected: @escaping @MainActor () -> Bool) {
        guard !busy, review == target else { return }
        review = nil
        guard selected(), matches(target, on: machine, model: model),
              let connection = model.connection(ofRecord: machine.recordID) else { return }
        let link = target.choice.link
        task = Task {
            defer { if self.visit == target.visit { self.task = nil } }
            guard !Task.isCancelled, selected(), matches(target, on: machine, model: model) else { return }
            let rows: [BNAgentServer]?
            do {
                rows = try await connection.setAgentServer(
                    target.choice.keys, server: target.server, off: !target.server.off,
                    generation: link.commandGeneration, expectedHostID: link.source.hostID)
            } catch {
                rows = nil
            }
            let generation = await connection.chatActionGeneration
            guard !Task.isCancelled, revision == target.revision, visit == target.visit else { return }
            guard let rows, generation == link.commandGeneration, selected(),
                  matches(target, on: machine, model: model) else {
                replace(nil)
                problem = "Couldn’t confirm the change. Read again to check the server on this Mac."
                return
            }
            replace(rows)
            confirmation = target.receipt
        }
    }
}
