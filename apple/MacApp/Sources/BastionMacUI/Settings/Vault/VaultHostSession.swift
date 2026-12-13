import BastionKit

/// One visit to a live Vault. A saved record ID can be reused, and a
/// Connection can dial again without changing its object identity.
@MainActor
final class VaultHostSession {
    private struct Target: Equatable {
        let record: HostRecord
        let connection: Connection
        let welcome: String

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.connection === rhs.connection && lhs.record == rhs.record
                && lhs.record.id.utf8.elementsEqual(rhs.record.id.utf8)
                && lhs.welcome.utf8.elementsEqual(rhs.welcome.utf8)
        }
    }

    private weak var app: AppModel?
    weak var feed: VaultFeed?
    private var selected: Target?
    private var visit = 0
    private var generation: Int?

    init(_ app: AppModel) { self.app = app }

    private func target(_ id: String) -> Target? {
        guard let app, !app.stopping, !id.isEmpty,
              app.order.filter({ $0 == id }).count == 1,
              let host = app.hosts[id], host.record.id.utf8.elementsEqual(id.utf8),
              host.connectionState == .ready, host.failure == nil, !host.listener.isCancelled,
              !app.keychainWaits.contains(where: { $0.id == id }),
              host.connection === app.work.connection(id), host.connection === app.chat.connection(id),
              !app.hosts.contains(where: { $0.key != id && $0.value.connection === host.connection })
        else { return nil }
        if !host.record.isLocal {
            guard let pin = host.record.firstHostID, !pin.isEmpty, !pin.contains(where: \.isWhitespace),
                  pin.utf8.elementsEqual(host.welcomeHostID.utf8),
                  !app.hosts.contains(where: { $0.key != id && $0.value.record.firstHostID == pin })
            else { return nil }
        }
        return Target(record: host.record, connection: host.connection, welcome: host.welcomeHostID)
    }

    func hosts() -> [VaultHost] {
        guard let app else { return [] }
        var seen = Set<String>()
        let ids = app.order.filter { seen.insert($0).inserted && app.hosts[$0] != nil }
        let local = ids.filter { app.hosts[$0]?.record.isLocal == true }
        let remote = ids.filter { app.hosts[$0]?.record.isLocal == false }
        return (local + remote).compactMap { id in
            guard let record = app.hosts[id]?.record else { return nil }
            let current = target(id)
            var host = VaultHost(id: id, name: record.name, isReady: current != nil)
            if let current, record.isLocal, app.pairing.protocolVersion(ofHost: record.id) == Limits.protocolVersion {
                host.localConnection = ObjectIdentifier(current.connection)
            }
            host.needsReview = current == nil && app.hosts[id]?.connectionState == .ready
            return host
        }
    }

    func select(_ id: String?) {
        visit += 1
        selected = id.flatMap(target)
        generation = nil
    }

    func changed(_ id: String?) -> Bool { selected != id.flatMap(target) }

    func accepts(_ id: String) -> Bool {
        guard let selected, selected.record.id.utf8.elementsEqual(id.utf8) else { return false }
        return selected == target(id)
    }

    func send(_ id: String, _ command: BNCommand.OneOf_Body, done: @escaping @MainActor (DashboardCommands.Answer) -> Void) {
        let visit = visit
        @MainActor func expired() {
            if visit == self.visit { feed?.lostSession(id) }
            // Even a discarded X sign-in must resume its continuation.
            done(.failure(DashboardCommandFailure("Review this machine before changing its Vault.")))
        }
        guard let selected, accepts(id) else { return expired() }
        Task { @MainActor in
            let connection = selected.connection
            guard let ready = await connection.chatActionGeneration,
                  visit == self.visit, self.accepts(id), generation == nil || generation == ready else { return expired() }
            generation = ready
            let answer: DashboardCommands.Answer
            do {
                let reply = try await connection.runVaultCommand(
                    command, generation: ready, expectedHostID: selected.record.isLocal ? nil : selected.record.firstHostID)
                switch reply.result {
                case .error(let error): answer = .failure(DashboardCommandFailure(error.message))
                case let result?: answer = .success(result)
                case nil: answer = .failure(.unexpected)
                }
            } catch ConnectionError.stopped {
                return expired()
            } catch let error as CommandError {
                answer = .failure(DashboardCommandFailure(error.message))
            } catch {
                answer = .failure(DashboardCommandFailure(AppModel.text(of: error)))
            }
            guard await connection.chatActionGeneration == ready, visit == self.visit, self.accepts(id) else { return expired() }
            done(answer)
        }
    }
}
