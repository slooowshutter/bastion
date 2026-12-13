import BastionKit
import SwiftUI

/// The sequence and turn travel with the drawn steps. Two requests
/// from the same chat can have identical words and request IDs.
struct NeedsYouAgentSteps: Equatable, Sendable {
    let calls: [ChatBeforeStep]
    let turnID: String
    let sequence: UInt64
    let createdMs: UInt64
    let agentID: String

    @MainActor init?(item: NeedsYouItem, read: NeedsYouReader.Read, held: ChatState, record: BNChat,
                     host: WorkHost, hosts: [WorkHost], chat: ChatController) {
        let agent = item.agent
        guard !agent.hostID.isEmpty, !agent.workspaceID.isEmpty, !agent.id.isEmpty,
              hosts.count(where: { $0.chip.id == agent.hostID }) == 1,
              chat.isReady(agent.hostID), !chat.isBehind(ofChat: agent.id, onHost: agent.hostID),
              item.offReason == nil, !host.work.isChiefWorkspace(agent.workspaceID),
              host.work.workspaces.count(where: { $0.workspaceID == agent.workspaceID }) == 1,
              let workspace = host.work.workspaces.first(where: { $0.workspaceID == agent.workspaceID }),
              workspace.state == .ready, host.work.projects.count(where: { $0.projectID == workspace.projectID }) == 1,
              agent.project?.id == AgentsProject.ID(hostID: agent.hostID, projectID: workspace.projectID),
              host.work.chats.filter({ $0.chatID == agent.id }) == [record],
              held.chat.chatID == agent.id, held.chat.workspaceID == agent.workspaceID,
              record.workspaceID == agent.workspaceID, record.agent == held.chat.agent,
              record.createdMs == held.chat.createdMs, record.parentChatID == held.chat.parentChatID,
              held.lastSeq > 0, held.lastSeq >= record.lastSeq, held.lastSeq >= held.chat.lastSeq else { return nil }
        // Fixture samples have no host key. A repeated chat ID cannot identify one.
        if chat.sampleState(agent.id) != nil,
           hosts.count(where: { $0.work.chats.contains { $0.chatID == agent.id } }) != 1 { return nil }

        let turn: String?
        switch item.kind {
        case .asks(let rows):
            guard let first = rows.first else { return nil }
            turn = read.turnOf[first.itemID]
        case .failed:
            guard held.approvals.isEmpty else { return nil }
            turn = held.entries.last(where: { if case .turn = $0.body { true } else { false } })?.turnID
        default: return nil
        }
        guard let turn, !turn.isEmpty else { return nil }
        turnID = turn
        calls = read.steps
        sequence = held.lastSeq
        createdMs = record.createdMs
        agentID = record.agent
    }
}

extension DashboardModel {
    func showNeedsYouRun(_ item: NeedsYouItem) {
        let link = AgentsLink.of(self)
        guard page == .needsYou, !needsYou.windowHidden, !needsYou.cover.covered, needsYou.picked == item.id,
              let owner, let dashboard = owner.dashboard, dashboard.isInFront || dashboard.isInHome,
              item.before != nil, item.offReason == nil, let project = item.agent.project?.id,
              needsYou.projectID == nil || needsYou.projectID == project,
              link.projectID == nil || link.projectID == project,
              state.asks.first(where: { $0.id == item.id }) == item else { return }
        if let key = item.frontKey, needsYouAnswer(key).sending { return }
        let current = read()
        guard current.asks.first(where: { $0.id == item.id }) == item,
              let live = AgentsData.agent(item.agent.id, in: current),
              live == AgentsData.agent(item.agent.id, in: state),
              AgentsLink.shown(live) == AgentsLink.shown(item.agent), live.project?.id == project,
              link.pin(live, in: current) else { return }
        link.runToReveal = AgentsLink.shown(live)
        page = .agents
    }
}

struct NeedsYouStepsView: View {
    @ObservedObject var model: DashboardModel
    let item: NeedsYouItem
    let history: NeedsYouAgentSteps
    @State private var visible = false

    var body: some View {
        let look = model.look
        let filter = AgentsLink.of(model).projectID
        let matches = filter == nil || filter == item.agent.project?.id
        VStack(alignment: .leading, spacing: NeedsYouMetrics.top) {
            DashboardFlow(spacing: NeedsYouMetrics.gap, lineSpacing: NeedsYouMetrics.listInset) {
                Text(item.waits ? "Before it asked" : "Before it stopped")
                    .font(look.ui(DashboardMetrics.nameFont, .semibold)).foregroundStyle(look.strong)
                    .accessibilityAddTraits(.isHeader)
                Button("See its whole run") {
                    if visible { model.showNeedsYouRun(item) }
                }
                .buttonStyle(.plain)
                .foregroundStyle(look.accent)
                .disabled(!matches)
                .help(matches ? "Select this chat in Agents" : "This project is filtered out in Agents.")
                .accessibilityIdentifier(NeedsYouID.button("run"))
            }
            ForEach(history.calls.indices, id: \.self) { i in
                let call = history.calls[i]
                let failed = call.status == .failed
                let tool = AgentsToolKind(verb: call.verb, name: call.name)
                HStack(spacing: NeedsYouMetrics.top) {
                    Image(systemName: tool.symbol).foregroundStyle(look.soft)
                    Text(verbatim: call.name).foregroundStyle(look.strong)
                    Spacer(minLength: 0)
                    if !call.preview.isEmpty {
                        Text(verbatim: call.preview).foregroundStyle(look.soft).lineLimit(1)
                    }
                    Label(call.status.label, systemImage: failed ? "xmark.circle" : "checkmark.circle")
                        .foregroundStyle(failed ? look.red : look.body).fixedSize()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([call.name, call.status.label, call.preview].filter { !$0.isEmpty }.joined(separator: ", "))
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }
}
