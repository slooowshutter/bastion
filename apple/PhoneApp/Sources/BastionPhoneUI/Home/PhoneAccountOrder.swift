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
    let newChats = ClaudeModeEditor()
    private(set) var modeVisit = UUID()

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

    var busy: Bool { change.busy || newChats.busy }

    func modeTarget(_ order: PhoneAccountOrder) -> ClaudeModeEditor.Target? {
        let id = order.identity
        guard order.first, order.owner.createdMs > 0, order.epoch != nil,
              !change.busy, !change.prepared, prepared == nil, BastionID.isValid(id.hostID),
              let live = option(order.account.name, on: id.recordID), live == order,
              live.machine.utf8.elementsEqual(order.machine.utf8),
              let connection = model.connection(ofRecord: id.recordID),
              let link = PhoneMachineLink(id.recordID, hosts: model.hosts, connection: connection,
                                          generation: live.identity.generation),
              link.id.source == id, link.id.epoch == order.epoch else { return nil }
        return .init(hostID: id.hostID, machine: order.machine, connection: connection, policy: order.preference,
                     revision: link.id.commandGeneration, epoch: order.epoch)
    }

    func editMode(
        _ choice: ClaudeModeEditor.Mode?, order: PhoneAccountOrder, target: ClaudeModeEditor.Target,
        visit: UUID, visible: @escaping @MainActor () -> Bool
    ) async {
        let current: @MainActor () -> ClaudeModeEditor.Target? = { [weak self] in
            guard let self, self.modeVisit == visit, !Task.isCancelled, visible() else { return nil }
            return self.modeTarget(order)
        }
        guard !busy, current() == target else { return }
        // A retained button must not act on a revision read by a later check.
        defer { if modeVisit == visit { modeVisit = UUID() } }
        if let choice {
            await newChats.select(choice, for: target, current: current)
        } else {
            // A previous order confirmation might no longer describe this setting.
            change.cancel()
            selection = nil
            await newChats.check(target, current: current)
        }
    }

    func clearMode() {
        modeVisit = UUID()
        newChats.clear()
    }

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
        clearMode()
        selection = order
        guard let target = current(), await change.prepare(target, current: current) else { return nil }
        let choice = Confirmation(order: order)
        prepared = choice
        return choice
    }

    func cancel() {
        clearMode()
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
