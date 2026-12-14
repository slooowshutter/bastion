import BastionKit
import SwiftUI

/// The access report can exist without a loaded transcript. Only keep a row
/// selection here. Its calls and their contents always come from the live map.
struct AgentsAccessMap: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink
    let agent: DashboardAgent
    let access: ChatToolAccess
    let target: AgentsAccessTarget
    let canOpen: @MainActor () async -> Bool

    private struct Choice: Equatable {
        let source: AgentsToolSource.ID
        let row: Int
    }

    @State private var opening: Choice?
    @State private var opened: Choice?
    @State private var visible = false
    @State private var diagramHeight = DashboardAgentsMetrics.side

    private var source: AgentsToolSource? {
        guard let source = link.toolSource(agent), source.id.link == target.identity.connection,
              source.id.owner == target.identity.controller, target.identity.matches(source.state.chat)
        else { return nil }
        return source
    }

    var body: some View {
        let held = source
        let id = held?.id
        let agents = link.chat?.hosts().first { $0.chip.id == agent.hostID }?.work.agents ?? []
        let map = AgentToolMap(access: access, state: held?.state, agents: agents)
        let tool: AgentToolMap.Tool? = opened.flatMap { choice in
            guard choice.source == id, target.displayedConnection(in: model, link: link) != nil else { return nil }
            return map.rows.first { $0.id == choice.row && $0.access.available && $0.calls != nil }
        }
        VStack(alignment: .leading, spacing: 0) {
            if let tool, let calls = tool.calls, let held {
                AgentsToolCalls(model: model, kind: .other(tool.access.name), calls: calls,
                                clock: AgentsToolClock(held, in: model)) {
                    opened = nil
                    link.pageMoved()
                }
            } else {
                // Give lazy rows their own viewport even when the report starts
                // below the fold of the enclosing Dashboard.
                ScrollView {
                    AgentToolDiagram(
                        map: map, agentName: ToolCallText.safe(agent.name),
                        detail: [agent.model, agent.status.word, agent.task].filter { !$0.isEmpty }.map(ToolCallText.safe).joined(separator: " · "),
                        accent: model.look.accent, rowPrefix: "dashboard.agents.access.tool"
                    ) { row in
                        guard visible, opened == nil, opening == nil, let id, row.access.available, row.calls != nil,
                              link.showsTools(id, in: model), target.current(in: model, link: link) != nil else { return }
                        link.pageMoved()
                        opening = Choice(source: id, row: row.id)
                    }
                    .onGeometryChange(for: CGFloat.self) { min(DashboardAgentsMetrics.side, $0.size.height.rounded(.up)) } action: {
                        diagramHeight = $0
                    }
                }
                .frame(height: max(DashboardAgentsMetrics.toolTile, diagramHeight))
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            opening = nil
            opened = nil
        }
        .onChange(of: opened != nil && tool == nil) { _, expired in
            if expired {
                opened = nil
                link.pageMoved()
            }
        }
        .task(id: opening) {
            guard let choice = opening else { return }
            defer { if opening == choice { opening = nil } }
            guard await canOpen(), !Task.isCancelled, visible, opening == choice,
                  link.showsTools(choice.source, in: model), source?.id == choice.source else { return }
            opened = choice
            link.pageMoved()
        }
    }
}
