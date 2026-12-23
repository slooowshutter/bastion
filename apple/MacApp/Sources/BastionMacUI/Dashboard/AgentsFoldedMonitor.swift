import BastionKit
import SwiftUI

/// Remember only which monitor was folded. The bar uses the current detail, never a snapshot of the steps.
struct AgentsMonitorFold: Equatable {
    private let visit: UUID
    private let access: AgentsAccessTarget?
    private let source: AgentsToolSource.ID?
    private let watch: ObjectIdentifier?
    private let generation: Int?
    private let epoch: UInt32?
    private let start: UInt64

    @MainActor init?(_ detail: AgentsDetail, model: DashboardModel, link: AgentsLink) {
        let agent = detail.agent
        guard model.page == .agents, link.arming.onScreen, !link.showsChief, !agent.isChief,
              !model.needsYou.windowHidden, !model.needsYou.cover.covered, link.accessCover?.covered != true,
              detail.request == nil, !agent.status.needsOwner, agent.lastTurn?.outcome.status != .failed,
              detail.steps.last?.activity.failed != true,
              link.front(in: link.visible(in: model.state)) == agent, let chat = link.chat else { return nil }
        let live = link.toolSource(agent)
        if detail.known || live != nil {
            guard let live, detail.known, live.state.approvals.isEmpty, live.state.retry == nil,
                  live.state.sessionState != .requiresAction, live.state.sessionState != .limitWait,
                  live.state.chat.pendingApprovals == 0 else { return nil }
        }
        visit = link.accessVisit
        source = live?.id
        watch = live?.watch
        if let sample = chat.sampleState(agent.id) {
            guard live != nil, sample.chat.state == .running, agent.status == .running else { return nil }
            access = nil
            generation = nil
            epoch = nil
            start = sample.chat.turnStartedMs
        } else {
            guard let target = AgentsAccessTarget(agent, in: model, link: link),
                  let connection = target.displayedConnection(in: model, link: link),
                  let app = model.registeredApp(), app.chat === chat, !app.stopping,
                  let host = app.hosts[agent.hostID], host.connection === connection,
                  let welcome = app.dashboardGeneration(agent.hostID), let currentEpoch = host.state.epoch,
                  let record = chat.record(of: target.identity.shown), target.identity.matches(record),
                  record.pendingApprovals == 0, record.state != .requiresAction, record.state != .limitWait,
                  !record.hasRetry, DashboardAgent.Status(chat.dot(of: record, onHost: agent.hostID)) == agent.status
            else { return nil }
            access = target
            generation = welcome
            epoch = currentEpoch
            start = record.turnStartedMs
        }
    }
}

struct AgentsFoldedMonitor: View {
    let agent: DashboardAgent
    let kinds: [AgentsToolKind]
    let turn: DashboardRunningTurn?
    let look: DashboardLook

    var body: some View {
        HStack(spacing: 8) {
            DashboardAgentMark(id: agent.id, look: look)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    name.fixedSize()
                    Spacer(minLength: 0)
                    marks
                }
                VStack(alignment: .leading, spacing: 4) {
                    name
                    marks
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let turn {
                Text(verbatim: turn.elapsed).font(look.ui(DashboardMetrics.smallFont)).monospacedDigit()
                    .foregroundStyle(look.body).fixedSize().help(turn.label)
            } else {
                DashboardBadge(status: agent.status, look: look)
            }
            Image(systemName: "chevron.down").foregroundStyle(look.muted)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: summary))
    }

    private var name: some View {
        Text(verbatim: agent.name).font(look.ui(DashboardMetrics.nameFont, .medium))
            .foregroundStyle(look.strong).lineLimit(1).truncationMode(.middle)
    }

    private var marks: some View {
        HStack(spacing: 4) {
            ForEach(kinds, id: \.self) { kind in
                Image(systemName: kind.symbol).font(look.ui(12))
                    .foregroundStyle(kind == kinds.last ? look.accent : look.muted)
                    .frame(width: 20, height: 20)
                    .background(RoundedRectangle(cornerRadius: 5).fill(look.wash))
                    .help(kind.name)
            }
        }
        .fixedSize()
    }

    private var summary: String {
        var words = ["Expand agent monitor", agent.name, agent.status.word]
        if let turn { words.append(turn.label) }
        if !kinds.isEmpty { words.append("Recent tools " + kinds.map(\.name).joined(separator: ", ")) }
        return words.joined(separator: ", ")
    }
}
