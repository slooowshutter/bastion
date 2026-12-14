import BastionKit
import SwiftUI

/// One expanded workspace. Resolve its chat identities locally, and only
/// open the checked agent inspection source for the owner's chosen row.
struct PhoneDrawerReply {
    struct Target: Equatable {
        let row: String
        let agent: PhoneAgentDetails.Target
        let machine: PhoneMachineLink.ID
        let branch: [UInt8]
        let chat: BNChat
        let place: PhoneDrawerPlace
        let panel: PhoneRailProject.ID?
        let watch: ObjectIdentifier?
    }

    struct Visit: Identifiable {
        let id = UUID()
        let target: Target
        var response: Result<String?, PhoneCreateError>?
    }

    let targets: [String: Target]
    private let inspection: @MainActor (Target) -> PhoneAgentTurnsSource?

    @MainActor init?(_ row: PhoneDrawerRow, owner: PhoneDrawerGroups, place: PhoneDrawerPlace,
                     project: PhoneRailProject?, model: PhoneModel, controls: PhoneAgentControls) {
        guard row.fromSyncedHost, row.chats.count > 1, row.menu?.ready == true,
              BastionID.isValid(row.workspace.id), let host = row.currentHost(owner, in: model),
              let connection = model.connection(ofRecord: row.recordID),
              let machine = PhoneMachineLink(row.recordID, hosts: model.hosts, connection: connection,
                                            generation: model.modelListsConnection[row.recordID, default: 0]),
              machine.id.epoch != nil, machine.id.epoch == owner.epoch,
              let space = host.work.workspaces.first(where: { $0.workspaceID == row.workspace.id }),
              space.branch.utf8.elementsEqual(row.workspace.branch.utf8) else { return nil }
        if let project {
            guard project.source == owner, project.id.project == row.projectID, project.current(model) else { return nil }
        }
        let home = PhoneHomeValues.of(rows: [row], needsYou: 0, machines: [])
        let details = controls.details(in: home)
        // Agent details allow only unique projects, workspaces and chat IDs.
        let records = Dictionary(grouping: host.work.chats, by: \.chatID)
        var available: [String: Target] = [:]
        for agent in details.agents(row) {
            let id = agent.chat.id
            guard agent.target.start == nil, agent.target.projectCreated > 0, BastionID.isValid(id),
                  agent.target.pairing.utf8.elementsEqual(machine.id.source.hostID.utf8),
                  agent.target.generation == machine.id.source.generation, agent.target.connection == owner.connectionID,
                  !(model.chatRecordID == row.recordID && model.chat?.chatID == id),
                  records[id]?.count == 1, let chat = records[id]?.first,
                  chat.activeMs == agent.chat.activeMs, chat.lastSeq == agent.chat.replySequence,
                  chat.lastSeq > 0, chat.lastSeq < UInt64.max, chat.pendingApprovals == 0, chat.state != .requiresAction
            else { continue }
            available[id] = Target(row: row.id, agent: agent.target, machine: machine.id, branch: Array(space.branch.utf8),
                                   chat: chat, place: place,
                                   panel: project?.id, watch: model.chat.map(ObjectIdentifier.init))
        }
        guard !available.isEmpty else { return nil }
        targets = available
        inspection = { [weak controls, weak model] target in
            guard let controls, let model,
                  let family = PhoneAgentFamily(target.agent, in: controls.details(in: home)),
                  let access = controls.toolAccess(family.id, in: home, selected: { [weak model] in
                      guard let model, model.chat.map(ObjectIdentifier.init) == target.watch,
                            let host = row.currentHost(owner, in: model),
                            let current = host.work.workspaces.first(where: { $0.workspaceID == row.workspace.id }),
                            current.branch.utf8.elementsEqual(target.branch) else { return false }
                      return project?.current(model) ?? true
                  }) else { return nil }
            return controls.recordedTurns(access)
        }
    }

    @MainActor func read(_ target: Target, visible: @MainActor () -> Bool) async -> Result<String?, PhoneCreateError>? {
        guard visible(), targets[target.chat.chatID] == target,
              let source = inspection(target), let cursor = source.recentTarget(),
              cursor.agent.target == target.agent, cursor.machine == target.machine, cursor.chat == target.chat
        else { return nil }
        return await source.recordedReply(cursor, visible: visible)
    }
}

struct PhoneDrawerReplyLine: View {
    let visit: PhoneDrawerReply.Visit

    var body: some View {
        Group {
            switch visit.response {
            case .success(let line?):
                Text(verbatim: "Recorded · " + line)
                    .privacySensitive()
                    .accessibilityLabel(Text(verbatim: "Latest recorded reply, first line. " + line))
                    .accessibilityIdentifier("drawer.reply.line")
            case .success(nil):
                Text("No reply to preview in the latest recorded events.")
                    .accessibilityIdentifier("drawer.reply.empty")
            case .failure(let issue):
                Text(verbatim: issue.message).accessibilityIdentifier("drawer.reply.error")
            case nil:
                Text("Checking recorded reply…").accessibilityIdentifier("drawer.reply.loading")
            }
        }
        .phoneFont(PhoneTheme.Drawer.detailSize)
        .foregroundStyle(PhoneTheme.Color.soft)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
