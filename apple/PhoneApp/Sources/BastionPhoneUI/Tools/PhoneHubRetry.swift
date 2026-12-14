import BastionKit
import Foundation
import Observation

/// Keep a receipt for the displayed failure, never an address, command or credential.
/// The next server event replaces it, even when both failures look exactly the same.
@MainActor @Observable
final class PhoneHubRetry {
    struct Target: Equatable {
        let link: PhoneMachineLink.ID
        let server: PhoneToolServer
    }

    private weak var model: PhoneModel?
    private(set) var sending: Target?
    private(set) var waiting: Target?
    private(set) var refused: Target?

    init(_ model: PhoneModel) { self.model = model }

    private func live(_ machine: PhoneMachineRow, _ server: PhoneToolServer) -> PhoneMachineLink? {
        guard server.retryID != nil, let model,
              let connection = model.connection(ofRecord: machine.recordID),
              let link = PhoneMachineLink(machine.recordID, hosts: model.hosts, connection: connection,
                                          generation: model.modelListsConnection[machine.recordID, default: 0]),
              link.matches(machine), let servers = link.host.toolServers, servers[server.id] == server,
              servers.values.count(where: { $0.name == server.name }) == 1 else { return nil }
        return link
    }

    func target(_ machine: PhoneMachineRow, _ server: PhoneToolServer) -> Target? {
        live(machine, server).map { Target(link: $0.id, server: server) }
    }

    func retry(_ shown: Target, on machine: PhoneMachineRow) {
        guard sending == nil, waiting != shown,
              let link = live(machine, shown.server), link.id == shown.link else { return }
        sending = shown
        refused = nil
        let source = shown.link.source
        Task { [weak self, connection = link.connection] in
            guard let self else { return }
            defer { self.sending = nil }
            guard self.target(machine, shown.server) == shown else { return }
            do {
                var request = BNReconnectMcpServer()
                request.serverID = shown.server.id
                let body = BNCommand.OneOf_Body.reconnectMcpServer(request)
                let result = try await connection.runHubCommand(
                    body, generation: shown.link.commandGeneration, expectedHostID: source.hostID)
                guard self.target(machine, shown.server) == shown else { return }
                // A reply may precede the host event. Only that event can supply the new state and count.
                guard case .mcpServer(let server) = result, server.name == shown.server.name,
                      server.enabled, server.state == .connecting || server.state == .ready else {
                    self.refused = shown
                    return
                }
                self.waiting = shown
            } catch {
                if self.target(machine, shown.server) == shown { self.refused = shown }
            }
        }
    }
}
