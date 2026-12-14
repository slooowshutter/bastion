import BastionKit
import Foundation

/// A row can reuse a reading only for the same pairing, device and host stream.
struct PhoneMachineLatency: Equatable {
    private let link: PhoneMachineLink.ID
    var source: PhoneToolActivity.Identity { link.source }
    private let milliseconds: Int

    @MainActor init?(_ row: PhoneMachineRow, hosts: [PhoneHost], connection: Connection, generation: Int) {
        guard let link = PhoneMachineLink(row.recordID, hosts: hosts, connection: connection, generation: generation),
              link.matches(row), let ms = connection.roundTripMilliseconds, ms >= 0 else { return nil }
        self.link = link.id
        milliseconds = ms
    }

    static func label(_ ms: Int) -> String { ms == 0 ? "Round trip <1 ms" : "Round trip \(ms) ms" }
    static func voice(_ ms: Int) -> String {
        ms == 0 ? "Round trip less than one millisecond" : ms == 1 ? "Round trip 1 millisecond" : "Round trip \(ms) milliseconds"
    }

    var title: String { Self.label(milliseconds) }
    var spoken: String { Self.voice(milliseconds) }
}
