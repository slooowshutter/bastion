import BastionKit
import SwiftUI

/// One workspace. Resolve its chat identities locally, and only
/// open the checked agent inspection source for the owner's chosen row.
struct PhoneDrawerReply {
    struct Target: Equatable {
        let row: String
        let agent: PhoneAgentDetails.Target
        let machine: PhoneMachineLink.ID
        let branch: [UInt8]
        let project: BNProject
        let chatCount: Int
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
        let values = PhoneDrawerValues(rows: [row], place: place, groupHosts: [owner])
        guard let source = Self.projected([row], in: values, project: project, model: model, controls: controls)[row.id]
        else { return nil }
        self = source
    }

    /// Share the host and chat indexes across the visible rows. A tap and a
    /// pending response rebuild this same projection for the chosen row.
    @MainActor static func projected(_ rows: [PhoneDrawerRow], in values: PhoneDrawerValues,
                                     project: PhoneRailProject?, model: PhoneModel,
                                     controls: PhoneAgentControls) -> [String: Self] {
        guard !rows.isEmpty, project?.current(model) ?? true else { return [:] }
        let listed = Dictionary(grouping: values.rows, by: \.id)
        let owners = Dictionary(grouping: values.groupHosts, by: \.recordID)
        let details = controls.details(in: .of(rows: rows, needsYou: 0, machines: []))
        var sources: [String: Self] = [:]
        for (record, candidates) in Dictionary(grouping: rows, by: \.recordID) {
            guard owners[record]?.count == 1, let owner = owners[record]?.first,
                  let connection = model.connection(ofRecord: record),
                  let machine = PhoneMachineLink(record, hosts: model.hosts, connection: connection,
                                                generation: model.modelListsConnection[record, default: 0]),
                  owner.isLive(on: machine.host, connection: connection), machine.id.epoch != nil,
                  machine.id.commandGeneration == owner.commandGeneration, machine.id.device == owner.deviceID,
                  machine.id.source.generation == owner.recordGeneration else { continue }
            if let project, project.source != owner { continue }
            let work = machine.host.work
            let projects = Dictionary(grouping: work.projects, by: \.projectID)
            let records = Dictionary(grouping: work.chats, by: \.chatID)
            let counts = Dictionary(grouping: work.chats, by: \.workspaceID).mapValues(\.count)
            for row in candidates {
                guard listed[row.id]?.count == 1, row.fromSyncedHost, row.menu?.ready == true,
                      row.recordID.utf8.elementsEqual(record.utf8), BastionID.isValid(row.workspace.id),
                      counts[row.workspace.id] == row.chats.count, let repository = projects[row.projectID]?.first,
                      project == nil || project?.id.project == row.projectID else { continue }
                sources[row.id] = Self(row, owner: owner, place: values.place, project: project, model: model,
                                       controls: controls, machine: machine.id, repository: repository,
                                       records: records, agents: details.agents(row))
            }
        }
        return sources
    }

    @MainActor private init?(_ row: PhoneDrawerRow, owner: PhoneDrawerGroups, place: PhoneDrawerPlace,
                             project: PhoneRailProject?, model: PhoneModel, controls: PhoneAgentControls,
                             machine: PhoneMachineLink.ID, repository: BNProject, records: [String: [BNChat]],
                             agents: [PhoneAgentDetails.Agent]) {
        if row.chats.count == 1 {
            guard row.workspace.state != .needsYou, row.chats.first?.state != .needsYou else { return nil }
            if case .workspace(let record, let workspace, _) = place,
               record == row.recordID, workspace == row.workspace.id { return nil }
        }
        // Agent details already require a unique, ready workspace and its project.
        var available: [String: Target] = [:]
        for agent in agents {
            let id = agent.chat.id
            guard agent.target.start == nil, agent.target.projectCreated > 0, BastionID.isValid(id),
                  agent.target.branch.utf8.elementsEqual(row.workspace.branch.utf8),
                  agent.target.pairing.utf8.elementsEqual(machine.source.hostID.utf8),
                  agent.target.generation == machine.source.generation, agent.target.connection == owner.connectionID,
                  !(model.chatRecordID == row.recordID && model.chat?.chatID == id),
                  records[id]?.count == 1, let chat = records[id]?.first,
                  chat.activeMs == agent.chat.activeMs, chat.lastSeq == agent.chat.replySequence,
                  chat.lastSeq > 0, chat.lastSeq < UInt64.max, chat.pendingApprovals == 0, chat.state != .requiresAction
            else { continue }
            available[id] = Target(row: row.id, agent: agent.target, machine: machine, branch: Array(agent.target.branch.utf8),
                                   project: repository, chatCount: row.chats.count, chat: chat, place: place,
                                   panel: project?.id, watch: model.chat.map(ObjectIdentifier.init))
        }
        guard !available.isEmpty else { return nil }
        targets = available
        inspection = { [weak controls, weak model] target in
            let home = PhoneHomeValues.of(rows: [row], needsYou: 0, machines: [])
            guard let controls, let model,
                  let family = PhoneAgentFamily(target.agent, in: controls.details(in: home)),
                  let access = controls.toolAccess(family.id, in: home, selected: { [weak model] in
                      guard let model, model.chat.map(ObjectIdentifier.init) == target.watch,
                            let host = row.currentHost(owner, in: model),
                            host.work.projects.first(where: { $0.projectID == row.projectID }) == target.project,
                            host.work.chats.count(where: { $0.workspaceID == row.workspace.id }) == target.chatCount,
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
