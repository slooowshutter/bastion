import SwiftUI

extension HomeDashboard {
    @ViewBuilder var briefing: some View {
        let review = HomeNeeds(model: model, work: work)
        if wide {
            columns(0.52) {
                review
            } right: {
                activeAgents
            }
        } else {
            review
            activeAgents
        }
        HomeWorkspaces(model: model, work: work, workspaces: workspaces)
        if wide {
            columns(0.52) { agenda } right: { operations }
        } else {
            agenda
            operations
        }
    }

    private var activeAgents: some View {
        let running = model.state.all.filter { $0.status == .running }
        return VStack(alignment: .leading, spacing: 0) {
            HomeOverviewHead(title: "Agents at work", count: running.count,
                             button: ("All agents", "home.agents.all", { model.page = .agents })) { EmptyView() }
            if running.isEmpty {
                Text("No agents are running.")
                    .font(tokens.ui(NotionMetrics.bodyFont)).foregroundStyle(Color(tokens.soft))
                    .padding(QuietHomeMetrics.inset)
            } else {
                HomeOverviewList {
                    ForEach(Array(running.prefix(HomeOverviewMetrics.needRows).enumerated()), id: \.offset) { _, agent in
                        StudioAgentRow(model: model, agent: agent, projectID: workspaces.first {
                            $0.hostID == agent.hostID && $0.workspaceID == agent.workspaceID
                        }?.projectID)
                    }
                }
                .padding(.top, HomeOverviewMetrics.listTop)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StudioAgentRow: View {
    @ObservedObject var model: DashboardModel
    let agent: DashboardAgent
    let projectID: String?
    @Environment(\.notionTokens) private var tokens
    @State private var hovering = false

    var body: some View {
        Button { [visit = model.overviewVisit] in
            guard model.acceptsOverviewAction(visit), let live = model.state.all.first(where: {
                $0.id == agent.id && $0.hostID == agent.hostID && $0.workspaceID == agent.workspaceID && $0.status == .running
            }) else { return }
            model.openChat(live)
        } label: {
            HStack(spacing: 14) {
                HomeProjectIcon(projectID: projectID, state: .working)
                    .frame(width: SidebarMetrics.iconBox, height: SidebarMetrics.iconBox)
                VStack(alignment: .leading, spacing: 4) {
                    Text(agent.name).font(tokens.ui(15, .medium)).foregroundStyle(Color(tokens.text))
                    Text(agent.task.isEmpty ? agent.model : agent.task).foregroundStyle(Color(tokens.soft))
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Text(HomeOverviewData.ago(agent.changedMs, nowMs: model.nowMs, timeZone: model.timeZone))
                    .foregroundStyle(Color(tokens.soft)).monospacedDigit().fixedSize()
            }
            .font(tokens.ui(13.5))
            .padding(.horizontal, QuietHomeMetrics.inset)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Quiet.radius).fill(hovering ? tokens.tintShade : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .homeOverviewDivider(tokens, first: false)
        .accessibilityIdentifier("home.agent.\(agent.hostID).\(agent.id)")
    }
}
