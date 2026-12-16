import SwiftUI

/// A host's server list is separate from the tools an agent has actually called.
struct AgentsProjectTools: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink
    @ObservedObject var work: WorkController
    let agent: DashboardAgent
    @State private var mounted = false
    @State private var opened: AgentsProjectAction.ToolVisit?

    var body: some View {
        let action = AgentsProjectAction(agent, in: model, link: link)
        let report = action?.toolReport(agent, work: work)
        let look = model.look
        let gap = DashboardAgentsMetrics.toolGap
        Group {
            if let action, let report {
                let expanded = opened == report.visit
                VStack(alignment: .leading, spacing: gap) {
                    Button {
                        action.withCurrentProject(visible: mounted) { _ in
                            guard action.toolReport(agent, work: work)?.visit == report.visit else { return }
                            link.pageMoved()
                            opened = expanded ? nil : report.visit
                        }
                    } label: {
                        HStack(spacing: gap) {
                            Image(systemName: expanded ? "chevron.down" : "chevron.right").accessibilityHidden(true)
                            Text("Tool servers on this agent’s Mac").fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(look.accent)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusable()
                    .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                    .accessibilityIdentifier("dashboard.agents.servers")
                    if expanded {
                        if report.rows.isEmpty {
                            Text("This Mac reports no MCP servers.")
                                .accessibilityIdentifier("dashboard.agents.servers.empty")
                        } else {
                            Text("Mac-wide status. Access can differ by project and workspace.")
                            ForEach(report.rows) { server in
                                let status = server.status
                                HStack(alignment: .firstTextBaseline, spacing: gap) {
                                    Text(verbatim: server.name).foregroundStyle(look.strong)
                                    Text(verbatim: status.word).foregroundStyle(status.tone.color(look))
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel(Text(verbatim: "\(server.name), \(status.word)"))
                                .accessibilityIdentifier("dashboard.agents.servers.row." + server.name)
                            }
                        }
                    }
                }
                .font(look.ui(DashboardMetrics.bodyFont))
                .foregroundStyle(look.body)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onAppear { mounted = true }
                .onDisappear { mounted = false; opened = nil }
            }
        }
        .onChange(of: report?.visit) { _, visit in
            if opened != nil, opened != visit { opened = nil }
        }
    }
}
