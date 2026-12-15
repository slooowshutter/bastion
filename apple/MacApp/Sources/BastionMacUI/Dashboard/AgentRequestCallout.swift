import BastionKit

extension AgentsRequest {
    /// A role line can use a cached chip or a raw ID. An approval must name only
    /// the live machine that supplied the displayed question.
    @MainActor func verifiedMachine(for agent: DashboardAgent, in model: DashboardModel, link: AgentsLink) -> String? {
        guard let chat = link.chat, let project = agent.project,
              let target = AgentsAccessTarget(agent, in: model, link: link),
              let connection = target.displayedConnection(in: model, link: link),
              let bound = AgentsProject.ordered(chat.hosts()).first(where: { $0.id == target.identity.project }),
              bound.machine.utf8.elementsEqual(project.machine.utf8) else { return nil }

        if let follow {
            guard follow.target == target, AgentsFollow(agent, in: chat) == follow.source else { return nil }
        } else {
            guard chat.sampleState(agent.id) == nil,
                  let pane = chat.slots[agent.id], pane.chat == target.identity.shown,
                  let held = pane.model, held.holdsCurrentApproval(on: connection),
                  target.identity.matches(held.state.chat),
                  held.state.approvals.contains(where: { $0.id.utf8.elementsEqual(requestID.utf8) }) else { return nil }
        }
        return bound.machine
    }
}
