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

    struct Agents {
        var running = 0
        var waiting = 0
        var marks: [String] = []

        var overflow: Int { running + waiting - marks.count }

        var line: String {
            let count = running == 0 ? "No agent at work" : running == 1 ? "1 agent at work" : "\(running) agents at work"
            return waiting == 0 ? count : count + " · \(waiting) waiting"
        }
    }

    /// Sleep includes every running turn, including work outside the visible workspace list.
    var running: Int? { activity(forCard: false)?.running }
    var cardAgents: Agents? { activity(forCard: true) }

    private func activity(forCard: Bool) -> Agents? {
        guard id.epoch != nil else { return nil }
        let work = host.work
        let chats = Dictionary(grouping: work.chats, by: \.chatID)
        let spaces = Dictionary(grouping: work.workspaces, by: \.workspaceID)
        let projects = forCard ? Dictionary(grouping: work.projects, by: \.projectID) : [:]
        let agents = forCard ? Dictionary(grouping: work.agents, by: \.agentID) : [:]
        var result = Agents()
        for chat in work.chats {
            if case .UNRECOGNIZED = chat.state { return nil }
            if forCard && chat.state == .unspecified { return nil }
            let dot = AgentDot.of(chat: chat, seenSeq: chat.lastSeq, lastTurnFailed: false)
            guard dot == .working || (forCard && dot == .needsYou) else { continue }
            guard !chat.chatID.isEmpty, chats[chat.chatID]?.count == 1, !chat.workspaceID.isEmpty,
                  let matches = spaces[chat.workspaceID], matches.count == 1, let space = matches.first,
                  space.state == .ready, space.workspaceID.utf8.elementsEqual(chat.workspaceID.utf8) else { return nil }
            if forCard {
                guard !space.projectID.isEmpty, let records = projects[space.projectID], records.count == 1,
                      let project = records.first, project.projectID.utf8.elementsEqual(space.projectID.utf8) else { return nil }
                if project.chief || work.chief.home?.workspaceID == space.workspaceID { continue }
                guard project.kind == .git || project.kind == .folder,
                      space.archivedMs == 0, space.movedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty,
                      agents[AgentKinds.orClaude(chat.agent), default: []].count <= 1 else { return nil }
                if result.marks.count < AgentMark.machineLimit { result.marks.append(chat.chatID) }
            }
            if dot == .working { result.running += 1 } else { result.waiting += 1 }
        }
        return result
    }
}
