import AppKit
import BastionKit
import Combine
import SwiftUI

/// A snapshot belongs to one member of the exact family shown, at the cursor
/// advertised by its host. It cannot supply any of the live monitor's state.
struct AgentsRecentTarget: Equatable {
    let source: AgentsTurnsTarget
    let family: [DashboardAgentTarget]
    let through: UInt64

    @MainActor init?(_ agent: DashboardAgent, in model: DashboardModel, link: AgentsLink) {
        guard agent.status != .needsYou, let source = AgentsTurnsTarget(agent, in: model, link: link),
              source.access.displayedConnection(in: model, link: link) === source.mac.connection,
              let lead = AgentsData.lead(of: agent.id, in: model.state),
              let chat = link.chat, chat.heldState(ofChat: agent.id, onHost: agent.hostID) == nil,
              let work = model.registeredApp()?.hosts[agent.hostID]?.work,
              let record = work.chats.first(where: { $0.chatID == agent.id }),
              source.access.identity.matches(record), record.pendingApprovals == 0, record.state != .requiresAction,
              record.lastSeq > 0, record.lastSeq < UInt64.max else { return nil }

        let team = AgentsFamily(lead: lead, front: agent, model: model, link: link)
        let members = team.members.compactMap { model.destination(for: $0) }
        guard members.count == team.members.count, team.canSelect(agent, model: model, link: link) else { return nil }
        self.source = source
        family = members
        through = record.lastSeq
    }

    /// The actual window hit test is reserved for actions and replies.
    @MainActor func current(_ agent: DashboardAgent, in model: DashboardModel, link: AgentsLink) -> BNChat? {
        guard Self(agent, in: model, link: link) == self,
              source.access.current(in: model, link: link) === source.mac.connection,
              let record = link.chat?.record(of: source.access.identity.shown), source.access.identity.matches(record),
              record.lastSeq == through, record.pendingApprovals == 0, record.state != .requiresAction else { return nil }
        return record
    }
}

struct AgentsRecentCalls: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink
    let agent: DashboardAgent
    let updates: ObservableObjectPublisher

    private struct Visit: Equatable {
        let target: AgentsRecentTarget?
        let revision: UUID
    }

    @State private var revision = UUID()
    @State private var ready: (visit: Visit, generation: Int)?
    @State private var reading: UUID?
    @State private var history: RecentToolHistory?
    @State private var failure: String?
    @State private var visible = false
    @State private var background = false

    var body: some View {
        let visit = Visit(target: background ? nil : AgentsRecentTarget(agent, in: model, link: link), revision: revision)
        let look = model.look
        VStack(alignment: .leading, spacing: DashboardAgentsMetrics.toolGap) {
            if let target = visit.target, let ready, ready.visit == visit {
                if let history {
                    if history.hasEarlierEvents {
                        Text("Earlier events aren’t included.")
                            .accessibilityIdentifier("dashboard.agents.recent.earlier")
                    }
                    if history.calls.isEmpty {
                        Text("No finished calls in the latest recorded events.")
                            .accessibilityIdentifier("dashboard.agents.recent.empty")
                        dismiss("Back to tools", visit: visit)
                    } else {
                        AgentsToolCalls(model: model, kind: .other("Recent calls"), calls: history.calls, recorded: true) {
                            if visit == self.ready?.visit { retire() }
                        }
                        .id(visit.revision)
                    }
                } else if reading != nil {
                    HStack {
                        Text("Checking recorded calls…")
                        dismiss("Cancel", visit: visit)
                    }
                } else {
                    DashboardSmallButton(title: failure == nil ? "Check recent calls" : "Retry recent calls", look: look) {
                        guard visible, self.ready?.visit == visit, reading == nil, history == nil,
                              target.current(agent, in: model, link: link) != nil else { return }
                        failure = nil
                        reading = UUID()
                    }
                    .accessibilityIdentifier("dashboard.agents.recent.check")
                    if let failure {
                        Text(verbatim: failure).foregroundStyle(look.amber)
                            .accessibilityIdentifier("dashboard.agents.recent.failure")
                    }
                }
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .foregroundStyle(look.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { visible = true }
        .onDisappear { visible = false; retire() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            background = true
            retire()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            background = false
        }
        .onReceive(updates) {
            // A new cursor or a re-pairing need not change the Dashboard card.
            if !background, visit.target != AgentsRecentTarget(agent, in: model, link: link) { retire() }
        }
        .onReceive(model.$agentTargets) { targets in
            if let family = ready?.visit.target?.family,
               family.contains(where: { targets[$0.shown.chatID] != $0 }) { retire() }
        }
        .task(id: visit) {
            clear()
            // Local readiness only. A host read requires an explicit press.
            guard let target = visit.target, let generation = await target.source.mac.connection.chatActionGeneration,
                  !Task.isCancelled, revision == visit.revision, target == AgentsRecentTarget(agent, in: model, link: link)
            else { return }
            ready = (visit, generation)
        }
        .task(id: reading) { [reading] in
            guard let reading, let ready, let target = visit.target, ready.visit == visit else { return }
            await read(target, id: reading, generation: ready.generation)
        }
    }

    private func dismiss(_ title: String, visit: Visit) -> some View {
        DashboardSmallButton(title: title, look: model.look) {
            if visit == ready?.visit { retire() }
        }
        .accessibilityIdentifier("dashboard.agents.recent.dismiss")
    }

    private func clear() {
        ready = nil
        reading = nil
        history = nil
        failure = nil
    }

    private func retire() {
        clear()
        revision = UUID()
    }

    private func read(_ target: AgentsRecentTarget, id: UUID, generation: Int) async {
        let mac = target.source.mac
        func current() async -> BNChat? {
            guard await mac.connection.chatActionGeneration == generation, !Task.isCancelled,
                  visible, !background, reading == id, ready?.visit.target == target else { return nil }
            return target.current(agent, in: model, link: link)
        }
        defer {
            if reading == id { reading = nil }
        }
        guard let chat = await current() else { return }
        do {
            let value = try await mac.connection.recentToolHistory(chat, generation: generation, expectedHostID: mac.welcome)
            guard await current() != nil else { return }
            history = value
        } catch {
            guard await current() != nil else { return }
            failure = (error as? CommandError)?.code == .invalidArgument
                ? "This Mac does not support recent calls."
                : "This Mac could not verify recent calls."
        }
    }
}
