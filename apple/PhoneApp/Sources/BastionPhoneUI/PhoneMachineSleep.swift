import BastionKit
import Foundation

/// Keep just the identity with a health response. The live host supplies current activity.
struct PhoneMachineLink {
    struct ID: Equatable, Sendable {
        let source: PhoneToolActivity.Identity
        let commandGeneration: Int
        let device: String
        let epoch: UInt32?
    }

    let id: ID
    let host: PhoneHost
    let connection: Connection

    init?(_ recordID: String, hosts: [PhoneHost], connection: Connection, generation: Int) {
        guard !recordID.isEmpty, hosts.count(where: { $0.id == recordID }) == 1,
              let host = hosts.first(where: { $0.id == recordID }), host.id.utf8.elementsEqual(recordID.utf8),
              PhoneMachineRow.link(of: host) == .connected,
              let pairing = host.record.firstHostID, !pairing.isEmpty, !host.record.deviceID.isEmpty,
              hosts.count(where: { $0.record.firstHostID == pairing }) == 1 else { return nil }
        let source = PhoneToolActivity.Identity(recordID: host.id, hostID: pairing,
                                                connection: ObjectIdentifier(connection), generation: generation)
        id = ID(source: source, commandGeneration: host.commandGeneration,
                device: host.record.deviceID, epoch: host.catchingUp ? nil : host.host.epoch)
        self.host = host
        self.connection = connection
    }

    @MainActor func matches(_ row: PhoneMachineRow) -> Bool {
        row.link == .connected && id.epoch != nil && row.recordID == host.id
            && row.machine == PhoneRoot.machine(of: host.record)
            && row.address == PairingAddress.text(of: host.record.endpoint)
    }

    /// One workspace can have several active chats, even when its leading dot is an approval.
    var running: Int? {
        guard id.epoch != nil else { return nil }
        let work = host.work
        let chats = Dictionary(grouping: work.chats, by: \.chatID)
        let spaces = Dictionary(grouping: work.workspaces, by: \.workspaceID)
        var count = 0
        for chat in work.chats {
            if case .UNRECOGNIZED = chat.state { return nil }
            guard AgentDot.of(chat: chat, seenSeq: chat.lastSeq, lastTurnFailed: false) == .working else { continue }
            guard !chat.chatID.isEmpty, chats[chat.chatID]?.count == 1, !chat.workspaceID.isEmpty,
                  let matches = spaces[chat.workspaceID], matches.count == 1, let space = matches.first,
                  space.state == .ready, space.workspaceID.utf8.elementsEqual(chat.workspaceID.utf8) else { return nil }
            count += 1
        }
        return count
    }
}
