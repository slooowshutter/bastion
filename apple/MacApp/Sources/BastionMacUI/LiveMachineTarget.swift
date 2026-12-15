import BastionKit

/// Settings and Dashboard actions require one live record, socket and verified welcome.
struct LiveMachineTarget: Equatable {
    let record: HostRecord
    let connection: Connection
    let welcome: String

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.connection === rhs.connection && lhs.record == rhs.record
            && lhs.record.id.utf8.elementsEqual(rhs.record.id.utf8)
            && lhs.welcome.utf8.elementsEqual(rhs.welcome.utf8)
    }

    @MainActor static func resolve(_ id: String, in app: AppModel?) -> Self? {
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
        return Self(record: host.record, connection: host.connection, welcome: host.welcomeHostID)
    }
}
