import BastionKit
import SwiftUI

/// A choice belongs to the paired Mac and the exact organization the owner saw.
struct PhoneAccountOrder: Equatable {
    let identity: PhoneToolActivity.Identity
    let epoch: UInt32?
    let machine: String
    let preference: ClaudePreference
    var owner: BNOrganization { preference.owner }
    var account: BNAgentAccount { preference.account }
    var first: Bool { preference.first }
    var request: BNPreferClaudeAccount { preference.request }
    var explanation: String { preference.confirmation(on: machine) }

    /// Only Claude slots move. Keep all other agents in their original positions.
    static func preferred(_ request: BNPreferClaudeAccount, in owner: BNOrganization) -> BNOrganization? {
        ClaudePreference.preferred(request, in: owner)
    }
}

@MainActor @Observable
final class PhoneAccountPicker {
    struct Confirmation: Equatable {
        let id = UUID()
        let order: PhoneAccountOrder
    }

    private let model: PhoneModel
    private var prepared: Confirmation?
    private var selection: PhoneAccountOrder?
    private let change = UsageChange<ClaudePreference>()

    init(_ model: PhoneModel) { self.model = model }

    func option(_ name: String, on record: String) -> PhoneAccountOrder? {
        let machines = model.hosts.filter { $0.id == record }
        guard !record.isEmpty, machines.count == 1, let host = machines.first, host.state == .ready,
              host.row == nil, !host.catchingUp, let paired = host.record.firstHostID, !paired.isEmpty,
              let connection = model.connection(ofRecord: record),
              let machine = OrganizationAccounts.display(host.record.name),
              model.hosts.count(where: { OrganizationAccounts.display($0.record.name)?.lowercased() == machine.lowercased() }) == 1,
              let preference = ClaudePreference(name, in: host.work.organizations)
        else { return nil }
        return PhoneAccountOrder(
            identity: .init(recordID: record, hostID: paired, connection: ObjectIdentifier(connection),
                            generation: model.modelListsConnection[record, default: 0]),
            epoch: host.host.epoch, machine: machine, preference: preference)
    }

    var live: PhoneAccountOrder? {
        guard let selection else { return nil }
        return option(selection.account.name, on: selection.identity.recordID)
    }

    private func current() -> UsageChange<ClaudePreference>.Target? {
        guard let selection, let order = live, order.identity == selection.identity,
              let connection = model.connection(ofRecord: selection.identity.recordID) else { return nil }
        return .init(hostID: order.identity.hostID, machine: order.machine, connection: connection,
                     policy: order.preference, revision: order.identity.generation, epoch: order.epoch)
    }

    var busy: Bool { change.busy }

    func message(on record: String) -> String? {
        guard let selection, selection.identity.recordID == record,
              let message = change.message, current() == change.target else { return nil }
        if change.busy { return "Waiting for \(selection.machine) to confirm the new order." }
        if change.failureCode == .invalidArgument {
            return "The Mac refused this choice. Check its accounts and update Bastion on the Mac."
        }
        return message
    }

    func success(for order: PhoneAccountOrder) -> String? {
        guard let confirmed = change.confirmed, order.first, live == order, current() == confirmed else { return nil }
        return order.preference.success(on: order.machine)
    }

    func prepare(_ order: PhoneAccountOrder) async -> Confirmation? {
        guard !busy, !change.prepared, !order.first,
              option(order.account.name, on: order.identity.recordID) == order else { return nil }
        selection = order
        guard let target = current(), await change.prepare(target, current: current) else { return nil }
        let choice = Confirmation(order: order)
        prepared = choice
        return choice
    }

    func cancel() {
        prepared = nil
        selection = nil
        change.updated(nil)
    }

    func updated() {
        if prepared != nil, live != selection { cancel(); return }
        change.updated(current())
    }

    func confirm(_ selection: Confirmation) async {
        guard prepared == selection, !busy else { return }
        prepared = nil
        await change.confirm(current: current)
    }
}
