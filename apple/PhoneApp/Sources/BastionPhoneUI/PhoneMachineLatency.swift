import BastionKit
import Foundation

/// A row can reuse a reading only for the same pairing, device and host stream.
struct PhoneMachineLatency: Equatable {
    let source: PhoneToolActivity.Identity
    private let epoch: UInt32
    private let device: String
    private let milliseconds: Int

    @MainActor init?(_ row: PhoneMachineRow, hosts: [PhoneHost], connection: Connection, generation: Int) {
        guard row.link == .connected, !row.recordID.isEmpty,
              hosts.count(where: { $0.id == row.recordID }) == 1, let host = hosts.first(where: { $0.id == row.recordID }),
              host.id.utf8.elementsEqual(row.recordID.utf8), PhoneMachineRow.link(of: host) == .connected, !host.catchingUp,
              let pairing = host.record.firstHostID, !pairing.isEmpty, !host.record.deviceID.isEmpty,
              hosts.count(where: { $0.record.firstHostID == pairing }) == 1,
              let epoch = host.host.epoch, row.machine == PhoneRoot.machine(of: host.record),
              row.address == PairingAddress.text(of: host.record.endpoint),
              let ms = connection.roundTripMilliseconds, ms >= 0 else { return nil }
        source = .init(recordID: host.id, hostID: pairing, connection: ObjectIdentifier(connection), generation: generation)
        self.epoch = epoch
        device = host.record.deviceID
        milliseconds = ms
    }

    static func label(_ ms: Int) -> String { ms == 0 ? "Round trip <1 ms" : "Round trip \(ms) ms" }
    static func voice(_ ms: Int) -> String {
        ms == 0 ? "Round trip less than one millisecond" : ms == 1 ? "Round trip 1 millisecond" : "Round trip \(ms) milliseconds"
    }

    var title: String { Self.label(milliseconds) }
    var spoken: String { Self.voice(milliseconds) }
}
