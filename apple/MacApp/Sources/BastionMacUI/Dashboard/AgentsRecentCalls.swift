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
    let placement: UUID

    @MainActor init?(_ agent: DashboardAgent, in model: DashboardModel, link: AgentsLink) {
        guard agent.status != .needsYou, let board = model.owner?.dashboard,
              board.presentationWindow != nil, board.allowsPresentationAction,
              let source = AgentsTurnsTarget(agent, in: model, link: link),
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
        placement = board.placement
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

    private enum Check { case calls, reply }
    private struct Read {
        let id = UUID()
        let check: Check
        let visit: Visit
        let generation: Int
    }

    private enum Report {
        case calls(RecentToolHistory)
        case reply(String?)
    }

    @State private var revision = UUID()
    @State private var ready: (visit: Visit, generation: Int)?
    @State private var reading: Read?
    @State private var report: Report?
    @State private var failure: (check: Check, text: String)?
    @State private var visible = false
    @State private var background = false

    var body: some View {
        let visit = Visit(target: background ? nil : AgentsRecentTarget(agent, in: model, link: link), revision: revision)
        let look = model.look
        VStack(alignment: .leading, spacing: DashboardAgentsMetrics.toolGap) {
            if visit.target != nil, let ready, ready.visit == visit {
                if case .calls(let history) = report {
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
                } else if case .reply(let line) = report {
                    if let line {
                        Text("Latest recorded reply · First line")
                        Text(verbatim: line)
                            .foregroundStyle(look.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .privacySensitive()
                            .accessibilityIdentifier("dashboard.agents.reply.line")
                    } else {
                        Text("No reply to preview in the latest recorded events.")
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("dashboard.agents.reply.empty")
                    }
                    dismiss("Hide reply", visit: visit, reply: true)
                } else if let reading {
                    DashboardFlow(spacing: DashboardAgentsMetrics.toolGap) {
                        Text(reading.check == .reply ? "Reading recorded reply…" : "Checking recorded calls…")
                        dismiss("Cancel", visit: visit, reply: reading.check == .reply)
                    }
                } else {
                    DashboardFlow(spacing: DashboardAgentsMetrics.toolGap) {
                        check(.calls, visit: visit, generation: ready.generation)
                        check(.reply, visit: visit, generation: ready.generation)
                    }
                    if let failure {
                        Text(verbatim: failure.text).foregroundStyle(look.amber)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier(failure.check == .reply ? "dashboard.agents.reply.failure" : "dashboard.agents.recent.failure")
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
        .onReceive(link.objectWillChange) {
            if ready != nil, link.accessCover?.covered == true { retire() }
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
        .task(id: reading?.id) { [reading] in
            guard let reading, let target = reading.visit.target else { return }
            await read(reading, from: target)
        }
    }

    private func check(_ kind: Check, visit: Visit, generation: Int) -> some View {
        let retry = failure?.check == kind
        let title = kind == .reply
            ? (retry ? "Retry reply preview" : "Preview latest reply")
            : (retry ? "Retry recent calls" : "Check recent calls")
        return DashboardSmallButton(title: title, look: model.look) {
            guard visible, !background, ready?.visit == visit, ready?.generation == generation,
                  reading == nil, report == nil,
                  visit.target?.current(agent, in: model, link: link) != nil else { return }
            failure = nil
            reading = Read(check: kind, visit: visit, generation: generation)
        }
        .focusable()
        .accessibilityIdentifier(kind == .reply ? "dashboard.agents.reply.check" : "dashboard.agents.recent.check")
    }

    private func dismiss(_ title: String, visit: Visit, reply: Bool = false) -> some View {
        DashboardSmallButton(title: title, look: model.look) {
            if visit == ready?.visit { retire() }
        }
        .focusable()
        .accessibilityIdentifier(reply ? "dashboard.agents.reply.dismiss" : "dashboard.agents.recent.dismiss")
    }

    private func clear() {
        ready = nil
        reading = nil
        report = nil
        failure = nil
    }

    private func retire() {
        clear()
        revision = UUID()
    }

    private func read(_ read: Read, from target: AgentsRecentTarget) async {
        let mac = target.source.mac
        func current() async -> BNChat? {
            let generation = await mac.connection.chatActionGeneration
            guard !Task.isCancelled, visible, !background, reading?.id == read.id,
                  ready?.visit == read.visit, revision == read.visit.revision else { return nil }
            guard generation == read.generation else { retire(); return nil }
            return target.current(agent, in: model, link: link)
        }
        defer {
            if reading?.id == read.id { reading = nil }
        }
        guard let chat = await current() else { return }
        do {
            let value: Report
            switch read.check {
            case .calls:
                value = .calls(try await mac.connection.recentToolHistory(chat, generation: read.generation, expectedHostID: mac.welcome))
            case .reply:
                value = .reply(try await mac.connection.chatPreview(chat, generation: read.generation, expectedHostID: mac.welcome))
            }
            guard await current() != nil else { return }
            report = value
        } catch {
            guard await current() != nil else { return }
            let subject = read.check == .calls ? "recent calls" : "the recorded reply"
            let text = (error as? CommandError)?.code == .invalidArgument
                ? "This Mac does not support \(subject)."
                : "This Mac could not verify \(subject)."
            failure = (read.check, text)
        }
    }
}
