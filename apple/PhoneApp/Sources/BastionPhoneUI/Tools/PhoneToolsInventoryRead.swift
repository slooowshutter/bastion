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
        let canReviewCopy: Bool
        var id: AgentInventoryKeys { keys }
    }

    private(set) var choices: [Choice] = []
    private(set) var choice: Choice?
    private(set) var visit = UUID()
    private(set) var revision = UUID()
    private(set) var servers: [BNAgentServer]?
    private(set) var problem: String?
    private(set) var review: Review?
    private(set) var shareable: Set<String> = []
    private(set) var copyReview: CopyReview?
    private(set) var copyProgress: String?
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
                                         agentRevision: agent.hashValue, organizationRevision: owner.hashValue,
                                         canReviewCopy: work.supportsCheckedServerCopy && work.organizations.count == 1))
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
        shareable = []
        copyReview = nil
        copyProgress = nil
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
                install(rows, for: shown, model: model)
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
        guard !busy, review == nil, copyReview == nil, selected, server.status != "unknown",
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
            install(rows, for: target.choice, model: model)
            confirmation = target.receipt
        }
    }
}

extension PhoneToolsInventoryRead {
    struct CopyReview: Equatable, CustomDebugStringConvertible, CustomReflectable {
        let target: Review
        let checked: CheckedServerCopy.Review

        var debugDescription: String { "CopyReview(<redacted>)" }
        var customMirror: Mirror { Mirror(self, children: ["review": "<redacted>"], displayStyle: .struct) }

        var question: String { "Add \(checked.hubName) to the hub on \(target.mac)?" }
        var detail: String {
            "\(target.choice.label)\n\(target.server.name) · \(target.server.urlHost)\n\n"
                + "The original stays with \(target.agent). Sign in separately on your Mac. "
                + "Agents in this organization can then use the copy."
        }
        var receipt: String {
            "Added \(checked.hubName) to the hub on \(target.mac). Sign in on your Mac. Read again to check the listing."
        }
    }

    private func install(_ rows: [BNAgentServer], for choice: Choice, model: PhoneModel) {
        replace(rows)
        guard let owner = copyOwner(for: choice, model: model) else { return }
        shareable = Set(rows.compactMap { CheckedServerCopy.request(choice.keys, server: $0, organization: owner)?.name })
    }

    private func copyOwner(for choice: Choice, model: PhoneModel) -> BNOrganization? {
        guard choice.canReviewCopy,
              let work = model.hosts.first(where: { $0.id == choice.link.source.recordID })?.work,
              work.supportsCheckedServerCopy, work.organizations.count == 1,
              let owner = work.organizations.first, owner.hashValue == choice.organizationRevision else { return nil }
        return owner
    }

    func reviewCopy(_ server: BNAgentServer, choice: Choice, visit: UUID, revision: UUID,
                    on machine: PhoneMachineRow, model: PhoneModel, selected: @escaping @MainActor () -> Bool) {
        let target = Review(choice: choice, server: server, mac: machine.machine.name, visit: visit, revision: revision)
        sendCopy(target, approval: nil, on: machine, model: model, selected: selected)
    }

    func cancelCopy(_ proposed: CopyReview) {
        if copyReview == proposed { copyReview = nil }
    }

    func confirmCopy(_ proposed: CopyReview, on machine: PhoneMachineRow, model: PhoneModel,
                     selected: @escaping @MainActor () -> Bool) {
        guard copyReview == proposed else { return }
        copyReview = nil
        sendCopy(proposed.target, approval: proposed, on: machine, model: model, selected: selected)
    }

    private func sendCopy(_ target: Review, approval: CopyReview?, on machine: PhoneMachineRow,
                          model: PhoneModel, selected: @escaping @MainActor () -> Bool) {
        guard !busy, review == nil, copyReview == nil, visit == target.visit, revision == target.revision else { return }
        guard selected(), matches(target, on: machine, model: model), shareable.contains(target.server.name),
              let owner = copyOwner(for: target.choice, model: model),
              let request = CheckedServerCopy.request(target.choice.keys, server: target.server, organization: owner),
              let connection = model.connection(ofRecord: machine.recordID) else {
            if approval != nil { copyFailed(nil, submitted: false) }
            return
        }
        confirmation = nil
        copyProgress = approval == nil ? "Reviewing…" : "Adding to hub…"
        let link = target.choice.link
        task = Task {
            defer {
                if self.visit == target.visit {
                    self.task = nil
                    self.copyProgress = nil
                }
            }
            guard !Task.isCancelled, selected(), matches(target, on: machine, model: model) else { return }
            let checked: CheckedServerCopy.Review?
            do {
                if let approval {
                    _ = try await connection.confirmServerCopy(
                        approval.checked, generation: link.commandGeneration, expectedHostID: link.source.hostID)
                    checked = nil
                } else {
                    checked = try await connection.reviewServerCopy(
                        request, generation: link.commandGeneration, expectedHostID: link.source.hostID)
                }
            } catch {
                guard !Task.isCancelled, visit == target.visit, revision == target.revision else { return }
                copyFailed((error as? CommandError)?.code, submitted: approval != nil)
                return
            }
            let generation = await connection.chatActionGeneration
            guard !Task.isCancelled, visit == target.visit, revision == target.revision else { return }
            guard generation == link.commandGeneration, selected(), matches(target, on: machine, model: model) else {
                copyFailed(nil, submitted: approval != nil)
                return
            }
            if let checked {
                copyReview = CopyReview(target: target, checked: checked)
            } else if let approval {
                // A copy receipt verifies creation only. The next inventory owns the badge.
                replace(nil)
                confirmation = approval.receipt
            }
        }
    }

    private func copyFailed(_ code: BNErrorCode?, submitted: Bool) {
        replace(nil)
        switch code {
        case .alreadyExists:
            problem = "A server already matches this copy. Check the hub and Read again."
        case .failedPrecondition, .invalidArgument, .notFound:
            problem = "The Mac couldn’t approve this copy. Check the server on your Mac and Read again."
        default:
            problem = submitted
                ? "Couldn’t confirm the copy. Check the hub on your Mac. Read again before trying another copy."
                : "Couldn’t review this server. Check the Mac connection and Read again."
        }
    }
}
