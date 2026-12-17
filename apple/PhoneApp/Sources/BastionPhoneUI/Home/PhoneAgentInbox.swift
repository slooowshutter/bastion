import BastionKit
import SwiftUI

/// The tree can hide matching children. The inbox follows the same filter before any branches fold.
struct PhoneAgentInbox: View {
    struct Scope: Hashable {
        private let project: String?
        private let owner: PhoneHomeOrganizations.ID?
        private let repository: PhoneHomeOrganizations.Repository?
        private let state: PhoneAgentState?
        private let query: [UInt8]

        init(_ filter: PhoneAgentsFilter) {
            project = filter.projectID
            owner = filter.organization
            repository = filter.repository
            state = filter.state
            query = Array(filter.query.utf8)
        }
    }

    struct Reading: Equatable {
        let target: PhoneAgentDetails.Target
        let machine: PhoneMachineLink.ID
        let chat: BNChat
    }

    struct Item: Identifiable {
        let agent: PhoneAgentDetails.Agent
        let reading: Reading
        var id: PhoneAgentDetails.Target { agent.target }
        var context: String { [agent.chat.agent, agent.row.workspace.name, agent.machine].joined(separator: " · ") }

        var reason: String {
            if agent.target.start != nil { return "Couldn’t start" }
            if agent.chat.displayState == .needsYou {
                if agent.approvals > 0 { return PhoneHomeNeedsChat.Status.approval(agent.approvals).label }
                return agent.state
            }
            return agent.chat.outcomeLine ?? agent.chat.displayState.spoken
        }
    }

    let home: PhoneHomeValues
    let groups: [PhoneAgentsFilter.Group]
    let details: PhoneAgentDetails
    let controls: PhoneAgentControls
    let route: PhoneAgentApproval.Route
    let visible: @MainActor () -> Bool
    let inspect: @MainActor (PhoneAgentDetails.Agent) -> Void
    @State private var expanded = false
    @State private var selection: Reading?
    @State private var visit = UUID()

    var items: [Item] {
        let model = route.notifier.model
        let rows = groups.flatMap(\.rows)
        let owners = Set(rows.map(\.recordID))
        let links: [String: PhoneMachineLink] = Dictionary(uniqueKeysWithValues: owners.compactMap { id in
            NeedsYouChiefReceipt.link(id, in: model).map { (id, $0) }
        })
        let published = links.mapValues { Dictionary(grouping: $0.host.work.chats, by: \.chatID) }
        var unique = Set<PhoneChatRef>()
        var result: [Item] = []
        for row in rows {
            guard let link = links[row.recordID], let chats = published[row.recordID] else { continue }
            let agents = Dictionary(grouping: details.agents(row), by: \.chat.id)
            for chat in row.chats {
                guard let matches = agents[chat.id], matches.count == 1, let agent = matches.first,
                      agent.id.projectID == row.projectID, agent.chat.createdMs == chat.createdMs,
                      agent.chat.displayState == chat.displayState, chat.failureSetAside != true,
                      chat.displayState == .needsYou || chat.displayState == .failed || agent.target.start != nil
                        || (chat.displayState == .unread && chat.outcome?.status == .interrupted),
                      let records = chats[chat.id], records.count == 1, let record = records.first,
                      record.lastSeq == chat.replySequence, record.activeMs == chat.activeMs,
                      link.id.source.connection == agent.target.connection, link.id.epoch == agent.target.epoch,
                      link.id.source.generation == agent.target.generation,
                      link.id.source.hostID.utf8.elementsEqual(agent.target.pairing.utf8),
                      unique.insert(PhoneChatRef(recordID: row.recordID, chatID: chat.id)).inserted else { continue }
                result.append(Item(agent: agent, reading: Reading(target: agent.target, machine: link.id, chat: record)))
            }
        }
        return result
    }

    func current(_ item: Item) -> PhoneAgentDetails.Agent? {
        let model = route.notifier.model
        let id = item.id.id
        guard visible(), route.visible(), groups.contains(where: { group in
            group.rows.contains { row in
                row.recordID == id.recordID && row.projectID == id.projectID && row.workspace.id == id.workspaceID
                    && row.chats.contains { $0.id == id.chatID }
            }
        }),
              let link = NeedsYouChiefReceipt.link(id.recordID, in: model), link.id == item.reading.machine,
              let live = controls.details(in: home).current(item.id),
              controls.currentDashboardRow(live.row, in: home), live.lastTurn == item.agent.lastTurn,
              live.project.utf8.elementsEqual(item.agent.project.utf8), live.machine.utf8.elementsEqual(item.agent.machine.utf8),
              live.target.organization.utf8.elementsEqual(item.id.organization.utf8),
              let space = link.host.work.workspaces.first(where: { $0.workspaceID == id.workspaceID }),
              space.archivedMs == 0, space.movedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty,
              space.branch.utf8.elementsEqual(item.id.branch.utf8), space.label.utf8.elementsEqual(item.agent.row.workspace.name.utf8),
              let record = link.host.work.chats.first(where: { $0.chatID == id.chatID }), record == item.reading.chat,
              PhoneAgentState(PhoneRoot.dot(of: record, facts: model.chatFacts, on: link.host)) == live.chat.state,
              record.title.utf8.elementsEqual(item.reading.chat.title.utf8),
              record.nativeSessionID.utf8.elementsEqual(item.id.chat.native.utf8), record.model.utf8.elementsEqual(item.agent.modelID.utf8)
        else { return nil }
        return live
    }

    var body: some View {
        let matches = items
        let shown = visit
        VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
            Button {
                guard visible(), route.visible(), visit == shown else { return }
                select(nil)
                expanded.toggle()
            } label: {
                HStack {
                    Label("Needs you", systemImage: "tray")
                    Spacer()
                    Text(String(matches.count)).monospacedDigit()
                    Image(systemName: expanded ? "chevron.down" : "chevron.forward").accessibilityHidden(true)
                }
                .frame(minHeight: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text("\(matches.count) · \(expanded ? "Expanded" : "Collapsed")"))
            .accessibilityIdentifier("agents.inbox")
            if expanded {
                if matches.isEmpty {
                    Text("No matching online agents need you right now.")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("agents.inbox.empty")
                }
                ForEach(matches) { item in
                    Divider()
                    VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
                        let open = selection == item.reading
                        Button {
                            guard visit == shown, expanded, current(item) != nil else { return }
                            select(open ? nil : item.reading)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(verbatim: item.agent.chat.title).font(.headline)
                                Text(verbatim: item.context).foregroundStyle(.secondary)
                                Text(verbatim: item.reason + " · " + item.agent.chat.age)
                            }
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(open ? "Expanded" : "Collapsed")
                        .accessibilityIdentifier("agents.inbox.row." + item.agent.row.id + "." + item.agent.chat.id)
                        if open { actions(item, shown: shown) }
                    }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                }
            }
        }
        .onChange(of: selection.map { selected in matches.contains { $0.reading == selected } }) { _, found in
            if found == false { select(nil) }
        }
        .onChange(of: visible() && route.visible()) { _, active in if !active { close() } }
        .onDisappear { close() }
    }

    @ViewBuilder private func actions(_ item: Item, shown: UUID) -> some View {
        let presented: @MainActor () -> Bool = {
            expanded && visit == shown && selection == item.reading && current(item) != nil
        }
        if item.id.start != nil, let action = controls.action(item.agent), action.turn.retry != nil {
            PhoneAgentControl(controls: controls, item: action.item, turn: action.turn, presented: presented)
        } else if let family = PhoneAgentFamily(item.id, in: details),
                  let access = controls.toolAccess(family.id, in: home, selected: presented) {
            if item.agent.approvals == 1, let review = PhoneAgentApproval(route, access: access) {
                PhoneAgentApprovalButton(review: review)
            } else if let failure = item.agent.failure {
                PhoneAgentSetAsideButton(failure: failure, controls: controls, access: access, route: route)
            }
        }
        Button("Agent details") {
            guard presented(), let live = current(item) else { return }
            close()
            inspect(live)
        }
        .frame(minHeight: PhoneTheme.Metric.tap)
        .accessibilityIdentifier("agents.inbox.inspect")
    }

    private func select(_ reading: Reading?) {
        visit = UUID()
        selection = reading
    }

    private func close() {
        select(nil)
        expanded = false
    }
}
