import BastionKit
import SwiftUI
import os

/// A choice belongs to the paired Mac and the exact organization the owner saw.
struct PhoneAccountOrder: Equatable {
    let identity: PhoneToolActivity.Identity
    let epoch: UInt32?
    let machine: String
    let owner: BNOrganization
    let account: BNAgentAccount

    var first: Bool { owner.accounts.first { $0.agent == AgentKinds.claude.id } == account }

    var request: BNPreferClaudeAccount {
        var request = BNPreferClaudeAccount()
        request.organizationID = owner.organizationID
        request.organizationName = owner.name
        request.expectedAccounts = owner.accounts
        request.accountID = account.accountID
        return request
    }

    var explanation: String {
        "On \(machine), new Claude chats in \(owner.name) will try \(account.name) first when it has room. "
            + "Automatic switching also uses this order at a limit or when the agent process restarts. Running chats stay on their current account."
    }

    /// Only Claude slots move. Keep all other agents in their original positions.
    static func preferred(_ request: BNPreferClaudeAccount, in owner: BNOrganization) -> BNOrganization? {
        guard owner.organizationID == request.organizationID, owner.name.utf8.elementsEqual(request.organizationName.utf8),
              owner.accounts == request.expectedAccounts, let accounts = request.preferredOrder,
              accounts != request.expectedAccounts else { return nil }
        var result = owner
        result.accounts = accounts
        return result
    }
}

@MainActor @Observable
final class PhoneAccountPicker {
    struct Confirmation: Equatable {
        let id = UUID()
        let order: PhoneAccountOrder
        let generation: Int
    }

    private let model: PhoneModel
    private var prepared: Confirmation?
    private var waiting: PhoneAccountOrder?
    private var failure: (order: PhoneAccountOrder, message: String)?
    private var sending = false

    init(_ model: PhoneModel) { self.model = model }

    func option(_ name: String, on record: String) -> PhoneAccountOrder? {
        let machines = model.hosts.filter { $0.id == record }
        guard !record.isEmpty, machines.count == 1, let host = machines.first, host.state == .ready,
              host.row == nil, !host.catchingUp, let paired = host.record.firstHostID, !paired.isEmpty,
              let connection = model.connection(ofRecord: record),
              let machine = OrganizationAccounts.display(host.record.name),
              model.hosts.count(where: { OrganizationAccounts.display($0.record.name)?.lowercased() == machine.lowercased() }) == 1,
              let owner = OrganizationAccounts.claudeOwner(of: name, in: host.work.organizations),
              let account = owner.accounts.first(where: { $0.agent == AgentKinds.claude.id && $0.name == name })
        else { return nil }
        let order = PhoneAccountOrder(
            identity: .init(recordID: record, hostID: paired, connection: ObjectIdentifier(connection),
                            generation: model.modelListsConnection[record, default: 0]),
            epoch: host.host.epoch, machine: machine, owner: owner, account: account)
        guard let preferred = order.request.preferredOrder, order.first || preferred != owner.accounts else { return nil }
        return order
    }

    private func current(_ order: PhoneAccountOrder) -> PhoneAccountOrder? {
        option(order.account.name, on: order.identity.recordID)
    }

    var busy: Bool { sending || waiting.map { current($0) == $0 } == true }

    func message(on record: String) -> String? {
        if let waiting, waiting.identity.recordID == record, waiting == current(waiting) {
            return "Waiting for \(waiting.machine) to confirm the new order."
        }
        if let failure, failure.order.identity.recordID == record, current(failure.order) == failure.order {
            return failure.message
        }
        return nil
    }

    func prepare(_ order: PhoneAccountOrder) async -> Confirmation? {
        guard !busy, !order.first, current(order) == order,
              let connection = model.connection(ofRecord: order.identity.recordID) else { return nil }
        sending = true
        defer { sending = false }
        failure = nil
        waiting = nil
        prepared = nil
        guard await connection.connectionVersion == Limits.protocolVersion,
              let generation = await connection.chatActionGeneration else {
            failure = (order, "Connect to an up-to-date Mac to change the account order.")
            return nil
        }
        guard !Task.isCancelled, current(order) == order else { return nil }
        let choice = Confirmation(order: order, generation: generation)
        prepared = choice
        return choice
    }

    func cancel() { prepared = nil }

    func updated() {
        cancel()
        if let waiting, current(waiting) != waiting { self.waiting = nil }
        if let failure, current(failure.order) != failure.order { self.failure = nil }
    }

    func confirm(_ selection: Confirmation) async {
        let order = selection.order
        guard prepared == selection, !busy else { return }
        prepared = nil
        guard !Task.isCancelled, current(order) == order,
              let expected = PhoneAccountOrder.preferred(order.request, in: order.owner),
              let connection = model.connection(ofRecord: order.identity.recordID) else { return }
        sending = true
        defer { sending = false }
        do {
            let reply = try await connection.preferClaudeAccount(order.request, generation: selection.generation)
            guard !Task.isCancelled, let latest = current(order), latest.identity == order.identity,
                  latest.epoch == order.epoch, latest.machine == order.machine else { return }
            guard reply == expected, latest.owner == expected || latest.owner == order.owner else {
                failure = (order, "The Mac did not confirm the requested order. Check the accounts before trying again.")
                return
            }
            // Only the host stream can move the checkmark, even when the reply arrives first.
            if latest.owner == order.owner { waiting = order }
        } catch {
            Logger(subsystem: "com.marclamy.bastion", category: "phone-accounts")
                .error("Changing Claude account priority failed: \(String(describing: error), privacy: .private)")
            guard !Task.isCancelled else { return }
            if let command = error as? CommandError, command.code == .invalidArgument {
                failure = (order, "The Mac refused this choice. Check its accounts and update Bastion on the Mac.")
            } else {
                failure = (order, "Couldn’t confirm the new order on \(order.machine). Check the accounts before trying again.")
            }
        }
    }
}
