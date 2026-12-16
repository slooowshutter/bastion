import BastionKit

/// One visit to a live Vault. A saved record ID can be reused, and a
/// Connection can dial again without changing its object identity.
@MainActor
final class VaultHostSession {
    private weak var app: AppModel?
    weak var feed: VaultFeed?
    private var selected: LiveMachineTarget?
    private var visit = 0
    private var generation: Int?
    private(set) var reviewsEdits = false
    private var reviewedAt: [String: Int] = [:]

    init(_ app: AppModel) { self.app = app }

    private func target(_ id: String) -> LiveMachineTarget? {
        guard let machine = LiveMachineTarget.resolve(id, in: app), let app, let host = app.hosts[id] else { return nil }
        // A missing capability on this same connection must never turn a checked edit into a legacy one.
        if host.work.supportsReviewedVaultEdits {
            guard hasSnapshot(id) else { return nil }
            reviewedAt[id] = app.dashboardGeneration(id)
        } else if let seen = reviewedAt[id], seen == app.dashboardGeneration(id) {
            return nil
        }
        return machine
    }

    func hasSnapshot(_ id: String) -> Bool {
        guard let app, let host = app.hosts[id], let welcome = app.dashboardGeneration(id) else { return false }
        return app.pairing.protocolVersion(ofHost: id) == Limits.protocolVersion
            && host.toolSnapshotGeneration == welcome && host.state.epoch != nil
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
        reviewsEdits = selected.flatMap { app?.hosts[$0.record.id]?.work.supportsReviewedVaultEdits } == true
        generation = nil
    }

    func changed(_ id: String?) -> Bool {
        guard selected == id.flatMap(target) else { return true }
        return selected.map { app?.hosts[$0.record.id]?.work.supportsReviewedVaultEdits != reviewsEdits } ?? false
    }

    func accepts(_ id: String, command: BNCommand.OneOf_Body? = nil) -> Bool {
        guard let selected, selected.record.id.utf8.elementsEqual(id.utf8), !changed(id) else { return false }
        guard case .changeVaultPool(let change) = command else { return true }
        switch change.action {
        case .reviewedEdit: return reviewsEdits
        case .save, .removeID, .removeInactiveID, .checked: return !reviewsEdits && hasSnapshot(id)
        default: return true
        }
    }

    func send(_ id: String, _ command: BNCommand.OneOf_Body, done: @escaping @MainActor (DashboardCommands.Answer) -> Void) {
        let visit = visit
        @MainActor func expired() {
            if visit == self.visit { feed?.lostSession(id) }
            // Even a discarded X sign-in must resume its continuation.
            done(.failure(DashboardCommandFailure("Review this machine before changing its Vault.")))
        }
        guard let selected, accepts(id, command: command) else { return expired() }
        Task { @MainActor in
            let connection = selected.connection
            guard let ready = await connection.chatActionGeneration,
                  visit == self.visit, self.accepts(id, command: command), generation == nil || generation == ready else { return expired() }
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
            guard await connection.chatActionGeneration == ready, visit == self.visit, self.accepts(id, command: command) else { return expired() }
            done(answer)
        }
    }
}
