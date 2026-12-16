import AppKit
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
        let watch: ObjectIdentifier?
        let row: Int
        let layout: PageLayout
        let chip: Bool
    }

    @State private var opening: Choice?
    @State private var opened: Choice?
    @State private var visible = false
    @State private var expanded = true
    @State private var returning: Choice?
    @State private var diagramHeight = DashboardAgentsMetrics.side

    private var source: AgentsToolSource? {
        guard let source = link.toolSource(agent), source.id.link == target.identity.connection,
              source.id.owner == target.identity.controller, target.identity.matches(source.state.chat)
        else { return nil }
        return source
    }

    private func toolMap(_ held: AgentsToolSource?) -> AgentToolMap {
        let agents = link.chat?.hosts().first { $0.chip.id == agent.hostID }?.work.agents ?? []
        return AgentToolMap(access: access, state: held?.state, agents: agents)
    }

    var body: some View {
        let layout = model.layout()
        let held = source
        let map = toolMap(held)
        let tool: AgentToolMap.Tool? = (opened ?? returning).flatMap { choice in
            guard choice.source == held?.id, choice.watch == held?.watch, choice.layout == layout,
                  target.displayedConnection(in: model, link: link) != nil else { return nil }
            return map.rows.first {
                $0.id == choice.row && $0.access.available && $0.calls != nil && (!choice.chip || $0.calls?.isEmpty == false)
            }
        }
        VStack(alignment: .leading, spacing: 0) {
            if let selection = opened, let tool, let calls = tool.calls, let held {
                AgentsToolCalls(model: model, kind: .other(tool.access.name), calls: calls,
                                clock: AgentsToolClock(held, in: model), activityDescription: tool.activityDescription) {
                    guard visible, opened == selection else { return }
                    returning = selection
                    opened = nil
                    link.pageMoved()
                }
            } else {
                // Give lazy rows their own viewport even when the report starts
                // below the fold of the enclosing Dashboard.
                ScrollViewReader { reader in
                    ScrollView {
                        tools(map, id: held?.id, watch: held?.watch, layout: layout,
                              restore: tool == nil ? nil : returning, reader: reader)
                            .onGeometryChange(for: CGFloat.self) { min(DashboardAgentsMetrics.side, $0.size.height.rounded(.up)) } action: {
                                diagramHeight = $0
                            }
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
            returning = nil
        }
        .onChange(of: opened != nil && tool == nil) { _, expired in
            if expired {
                opened = nil
                link.pageMoved()
            }
        }
        .onChange(of: returning != nil && tool == nil) { _, expired in
            if expired { returning = nil }
        }
        .task(id: opening) {
            guard let choice = opening else { return }
            defer { if opening == choice { opening = nil } }
            guard await canOpen(), !Task.isCancelled, visible, opening == choice,
                  choice.layout == model.layout(), link.showsTools(choice.source, in: model),
                  let source, source.id == choice.source, source.watch == choice.watch else { return }
            opened = choice
            link.pageMoved()
        }
    }

    @ViewBuilder private func tools(_ map: AgentToolMap, id: AgentsToolSource.ID?, watch: ObjectIdentifier?,
                                    layout: PageLayout, restore: Choice?, reader: ScrollViewProxy) -> some View {
        if layout == .notion {
            let focus = restore.map { AgentsCalledTools.identifier($0.row, chip: $0.chip) }
            AgentsCalledTools(map: map, look: model.look, expanded: expanded, restore: focus, restored: {
                returning = nil
            }, acceptsKey: {
                guard model.activeAtWorkMenu == nil, let owner = model.owner,
                      !owner.root.hasSheet, !owner.palette.isOpen, !owner.chief.isOn,
                      let dashboard = owner.dashboard, dashboard.model === model, !dashboard.view.isHiddenOrHasHiddenAncestor,
                      let window = dashboard.presentationWindow, dashboard.view.window === window,
                      window.attachedSheet == nil, !(window.firstResponder is NSTextView) else { return false }
                return true
            }, toggle: { [shown = expanded] restoreFocus in
                guard visible, opened == nil, opening == nil, model.layout() == layout, expanded == shown,
                      target.current(in: model, link: link) != nil else { return false }
                let current = source
                guard current?.id == id, current?.watch == watch else { return false }
                returning = nil
                link.pageMoved()
                expanded.toggle()
                if restoreFocus { reader.scrollTo(AgentsCalledTools.profile) }
                return true
            }, open: { row, chip in
                choose(row, id: id, watch: watch, layout: layout, chip: chip)
            })
            .onAppear { if let focus { reader.scrollTo(focus) } }
        } else {
            let prefix = "dashboard.agents.access.tool"
            AgentToolDiagram(
                map: map, agentName: ToolCallText.safe(agent.name),
                detail: [agent.model, agent.status.word, agent.task].filter { !$0.isEmpty }.map(ToolCallText.safe).joined(separator: " · "),
                accent: model.look.accent, rowPrefix: prefix, restore: restore?.row,
                acceptRestore: { row in
                    guard let restore, restore.row == row, returning == restore else { return false }
                    let current = await canOpen()
                    guard !Task.isCancelled, returning == restore else { return false }
                    returning = nil
                    guard current, visible, opened == nil, opening == nil, model.layout() == restore.layout,
                          link.showsTools(restore.source, in: model), let source,
                          source.id == restore.source, source.watch == restore.watch else { return false }
                    return toolMap(source).rows.contains { $0.id == row && $0.access.available && $0.calls != nil }
                }
            ) { row in
                _ = choose(row, id: id, watch: watch, layout: layout, chip: false)
            }
            .toolMotion(Motion.moves)
            .onAppear { if let restore { reader.scrollTo("\(prefix).\(restore.row)") } }
        }
    }

    private func choose(_ row: AgentToolMap.Tool, id: AgentsToolSource.ID?, watch: ObjectIdentifier?,
                        layout: PageLayout, chip: Bool) -> Bool {
        guard visible, opened == nil, opening == nil, let id, row.access.available, let calls = row.calls,
              layout == model.layout(), layout != .notion || (chip ? !calls.isEmpty : expanded),
              link.showsTools(id, in: model), source?.watch == watch,
              target.current(in: model, link: link) != nil else { return false }
        link.pageMoved()
        returning = nil
        opening = Choice(source: id, watch: watch, row: row.id, layout: layout, chip: chip)
        return true
    }
}
