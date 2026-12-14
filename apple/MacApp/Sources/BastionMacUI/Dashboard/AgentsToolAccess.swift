import BastionKit
import SwiftUI

/// Access belongs to this selection on this Mac. A tool history is neither
/// required to read the profile nor sufficient to identify the chat.
struct AgentsAccessTarget: Equatable {
    let identity: DashboardAgentTarget
    let filter: AgentsProject.ID?
    let visit: UUID
    let app: Int
    let forward: Int
    // A replacement under the same agent ID must not reinterpret a checked profile.
    private struct Family: Equatable {
        let kind: BNAgentKind
        let flavor: String
    }
    private let families: [Family]

    @MainActor init?(_ agent: DashboardAgent, in model: DashboardModel, link: AgentsLink) {
        guard model.page == .agents, let identity = model.destination(for: agent), link.isPinned(identity.shown),
              identity.connection != nil, let chat = link.chat, ObjectIdentifier(chat) == identity.controller,
              link.projectID == nil || link.projectID == identity.project,
              chat.isReady(agent.hostID), !chat.isBehind(ofChat: agent.id, onHost: agent.hostID) else { return nil }
        if let held = chat.heldState(ofChat: agent.id, onHost: agent.hostID), !identity.matches(held.chat) { return nil }
        let hosts = chat.hosts().filter { $0.chip.id == agent.hostID }
        guard hosts.count == 1, let host = hosts.first else { return nil }
        families = host.work.agents.filter { $0.agentID == AgentKinds.orClaude(identity.kind) }
            .map { Family(kind: $0.kind, flavor: $0.flavor) }
        self.identity = identity
        filter = link.projectID
        visit = link.accessVisit
        app = model.appGeneration
        forward = model.forward
    }

    /// Actions and their replies must check the window even before the watcher updates.
    @MainActor func current(in model: DashboardModel, link: AgentsLink) -> Connection? {
        guard let dashboard = model.owner?.dashboard, !PageCover.isCovered(dashboard.view) else { return nil }
        return matchingConnection(in: model, link: link)
    }

    /// Hit testing while SwiftUI builds the detail would lay out this same view recursively.
    @MainActor func displayedConnection(in model: DashboardModel, link: AgentsLink) -> Connection? {
        guard link.accessCover?.covered == false else { return nil }
        return matchingConnection(in: model, link: link)
    }

    @MainActor private func matchingConnection(in model: DashboardModel, link: AgentsLink) -> Connection? {
        let address = identity.shown
        guard let owner = model.owner, let dashboard = owner.dashboard,
              dashboard.isInFront || dashboard.isInHome, link.arming.onScreen,
              !model.needsYou.windowHidden, owner.window?.attachedSheet == nil,
              let chat = owner.chat, chat === link.chat, chat.movedReason(of: address) == nil,
              let connection = chat.connection(address.hostID), ObjectIdentifier(connection) == identity.connection,
              model.agentDestinations()[address.chatID] == identity,
              DashboardAgentTarget.targets(chat.hosts(), chat: chat, fixture: model.isFixture)[address.chatID] == identity
        else { return nil }
        for state in [model.state, model.read()] {
            let matches = state.all.filter { $0.id == address.chatID }
            guard matches.count == 1, let agent = matches.first, Self(agent, in: model, link: link) == self,
                  AgentsData.lead(of: agent.id, in: state)?.project?.id == identity.project else { return nil }
        }
        return connection
    }
}

struct AgentsToolAccess: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink
    let agent: DashboardAgent

    private struct Preparation: Equatable {
        let target: AgentsAccessTarget?
        let revision: UUID
    }

    private struct Display {
        let target: AgentsAccessTarget
        let connection: Connection
        let generation: Int
    }

    @State private var revision = UUID()
    @State private var displayed: Display?
    @State private var request: UUID?
    @State private var result: ChatToolAccess?
    @State private var reportID = UUID()
    @State private var failure: String?
    @State private var visible = false

    var body: some View {
        let target = AgentsAccessTarget(agent, in: model, link: link)
        let ready = displayed?.target == target ? displayed : nil
        let look = model.look
        VStack(alignment: .leading, spacing: DashboardAgentsMetrics.toolGap) {
            DashboardFlow(spacing: DashboardAgentsMetrics.toolGap) {
                DashboardSmallButton(title: result == nil ? "Check tool access" : "Refresh tool access", look: look) {
                    guard visible, request == nil, let ready, ready.target.current(in: model, link: link) === ready.connection else { return }
                    link.pageMoved()
                    result = nil
                    failure = nil
                    request = UUID()
                }
                .opacity(ready == nil || request != nil ? 0.5 : 1)
                .disabled(ready == nil || request != nil)
                .accessibilityIdentifier("dashboard.agents.access.check")
                if request != nil {
                    Text("Checking…").foregroundStyle(look.muted)
                } else if ready != nil, result != nil {
                    DashboardSmallButton(title: "Hide", look: look) {
                        link.pageMoved()
                        result = nil
                    }
                    .accessibilityLabel("Hide tool access")
                }
            }
            if ready == nil {
                Text("A connected Mac and a verified chat are required.").foregroundStyle(look.muted)
            } else if let failure {
                Text(verbatim: failure).foregroundStyle(look.amber)
            } else if let result, let ready {
                report(result, source: ready, ticket: reportID, look: look)
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboard.agents.access")
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            clear()
        }
        .onReceive(model.$agentTargets) { targets in
            // A disconnect and a reconnect can arrive in one SwiftUI update.
            if let displayed, targets[agent.id] != displayed.target.identity {
                clear()
                revision = UUID()
            }
        }
        .task(id: Preparation(target: target, revision: revision)) {
            // This only reads a local connection property. The button starts the host request.
            clear()
            guard let target, let connection = link.chat?.connection(agent.hostID),
                  ObjectIdentifier(connection) == target.identity.connection,
                  let generation = await connection.chatActionGeneration, !Task.isCancelled,
                  target == AgentsAccessTarget(agent, in: model, link: link) else { return }
            displayed = Display(target: target, connection: connection, generation: generation)
        }
        .task(id: request) {
            guard let request, let ready else { return }
            await read(request, from: ready)
        }
    }

    private func clear() {
        request = nil
        displayed = nil
        result = nil
        failure = nil
    }

    private func read(_ ticket: UUID, from source: Display) async {
        defer {
            if request == ticket {
                request = nil
                link.pageMoved()
            }
        }
        @MainActor func current() async -> Bool {
            let generation = await source.connection.chatActionGeneration
            guard !Task.isCancelled, visible, ticket == request,
                  source.target.current(in: model, link: link) === source.connection else { return false }
            guard generation == source.generation else {
                if let generation {
                    displayed = Display(target: source.target, connection: source.connection, generation: generation)
                    failure = "The Mac reconnected. Check tool access again."
                } else {
                    clear()
                }
                return false
            }
            return true
        }
        guard await current() else { return }
        let outcome: Result<ChatToolAccess, any Error>
        do {
            outcome = .success(try await source.connection.checkToolAccess(
                chatID: source.target.identity.shown.chatID, generation: source.generation
            ))
        } catch {
            outcome = .failure(error)
        }
        guard await current() else { return }
        switch outcome {
        case .success(let status):
            reportID = ticket
            result = status
        case .failure(let error):
            failure = error is CommandError
                ? "The Mac couldn’t verify tool access for this chat."
                : "No reply from this Mac. Check the connection and try again."
        }
    }

    private func report(_ access: ChatToolAccess, source: Display, ticket: UUID, look: DashboardLook) -> some View {
        VStack(alignment: .leading, spacing: DashboardAgentsMetrics.toolGap) {
            Text(verbatim: "Reported by \(agent.project?.machine ?? "the connected Mac")")
                .font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong)
            Text(verbatim: access.summary)
                .foregroundStyle(access.incomplete ? look.amber : look.body)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("dashboard.agents.access.summary")
            if !access.rows.isEmpty {
                AgentsAccessMap(model: model, link: link, agent: agent, access: access, target: source.target) {
                    let generation = await source.connection.chatActionGeneration
                    guard !Task.isCancelled, visible, reportID == ticket, request == nil, result != nil,
                          displayed?.target == source.target, source.target.current(in: model, link: link) === source.connection
                    else { return false }
                    guard generation == source.generation else {
                        clear()
                        revision = UUID()
                        return false
                    }
                    return true
                }
                .id(ticket)
            }
        }
        .padding(DashboardAgentsMetrics.cardPadding)
        .dashboardCard(look)
    }
}
