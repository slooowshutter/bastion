import BastionKit
import Foundation
import Observation

/// One sheet, bound to the connected Mac that was selected when it opened.
@MainActor @Observable final class PhoneKeyPrioritiesRead: Identifiable {
    struct Target: Equatable {
        let link: PhoneMachineLink.ID
        let name: String

        @MainActor init?(_ row: PhoneMachineRow, on model: PhoneModel) {
            guard let live = Self.current(row.id, on: model), live.matches(row),
                  OrganizationAccounts.display(row.machine.name) == row.machine.name,
                  !PhoneKeyPriorities.containsIdentifier(row.machine.name),
                  !ToolCallText.hasPrivateContent(row.machine.name) else { return nil }
            link = live.id
            name = row.machine.name
        }

        @MainActor func connection(on model: PhoneModel) -> Connection? {
            guard let live = Self.current(link.source.recordID, on: model), live.id == link,
                  live.host.record.name.utf8.elementsEqual(name.utf8) else { return nil }
            return live.connection
        }

        @MainActor private static func current(_ id: String, on model: PhoneModel) -> PhoneMachineLink? {
            guard model.presence.active, let connection = model.connection(ofRecord: id),
                  let generation = model.modelListsConnection[id], generation > 0,
                  let live = PhoneMachineLink(id, hosts: model.hosts, connection: connection, generation: generation),
                  live.id.epoch != nil, live.id.commandGeneration > 0, BastionID.isValid(live.id.source.hostID),
                  live.host.record.hostKey?.isEmpty == false else { return nil }
            return live
        }
    }

    enum State: Equatable {
        case fresh, reading, ready, older, failed, closed
    }

    let id = UUID()
    let target: Target
    private(set) var state: State = .fresh
    private(set) var report: PhoneKeyPriorities?
    private var task: Task<Void, Never>?

    init(_ target: Target) { self.target = target }

    func open(on model: PhoneModel, visible: @escaping @MainActor () -> Bool) {
        guard state == .fresh else { return }
        read(on: model, visible: visible)
    }

    func refresh(on model: PhoneModel, visible: @escaping @MainActor () -> Bool) {
        guard state == .ready || state == .failed else { return }
        read(on: model, visible: visible)
    }

    func close() {
        task?.cancel()
        task = nil
        report = nil
        state = .closed
    }

    private func read(on model: PhoneModel, visible: @escaping @MainActor () -> Bool) {
        guard visible(), let connection = target.connection(on: model) else { return close() }
        report = nil
        state = .reading
        task = Task { @MainActor in
            defer { task = nil }
            @MainActor func current() -> Bool {
                !Task.isCancelled && state == .reading && visible() && target.connection(on: model) === connection
            }
            let generation = target.link.commandGeneration
            let version = await connection.connectionVersion
            guard await connection.chatActionGeneration == generation, current() else { return close() }
            guard version == Limits.protocolVersion else {
                state = .older
                return
            }
            do {
                let reply = try await connection.runVaultCommand(
                    .listVault(BNListVault()), generation: generation, expectedHostID: target.link.source.hostID)
                guard current() else { return close() }
                guard case .vault(let vault)? = reply.result, let checked = PhoneKeyPriorities(vault) else {
                    state = .failed
                    return
                }
                if checked.legacy {
                    state = .older
                } else {
                    report = checked
                    state = .ready
                }
            } catch {
                guard await connection.chatActionGeneration == generation, current() else { return close() }
                // Provider and transport errors may contain private details.
                state = .failed
            }
        }
    }
}
