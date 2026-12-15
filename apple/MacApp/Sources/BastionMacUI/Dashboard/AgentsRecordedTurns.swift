import BastionKit
import Combine
import SwiftUI

/// The monitor can show a chat before the Mac that owns its usage is verified.
struct AgentsTurnsTarget: Equatable {
    let access: AgentsAccessTarget
    let mac: LiveMachineTarget
    let epoch: UInt32
    let welcomeGeneration: Int
    let day: UInt64
    let zone: TimeZone
    private let appID: ObjectIdentifier

    var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = zone
        return value
    }

    @MainActor init?(_ agent: DashboardAgent, in model: DashboardModel, link: AgentsLink) {
        guard !model.isFixture, let app = model.registeredApp(), model.owner?.work === app.work, link.chat === app.chat,
              let access = AgentsAccessTarget(agent, in: model, link: link),
              let mac = LiveMachineTarget.resolve(agent.hostID, in: app),
              !mac.welcome.isEmpty, !mac.welcome.contains(where: \.isWhitespace),
              ObjectIdentifier(mac.connection) == access.identity.connection,
              let host = app.hosts[agent.hostID], let epoch = host.state.epoch,
              let welcomeGeneration = app.dashboardGeneration(agent.hostID),
              access.identity.projectCreated > 0, access.identity.workspaceCreated > 0,
              access.identity.chatCreated > 0, BastionID.isValid(agent.id), BastionID.isValid(agent.workspaceID),
              BastionID.isValid(access.identity.project.projectID)
        else { return nil }
        self.access = access
        self.mac = mac
        self.epoch = epoch
        self.welcomeGeneration = welcomeGeneration
        self.appID = ObjectIdentifier(app)
        zone = model.timeZone
        day = DashboardUsage.startOfDay(model.clock(), timeZone: zone)
    }

    @MainActor func connected(in model: DashboardModel) -> Bool {
        guard let app = model.registeredApp(), ObjectIdentifier(app) == appID,
              app.hosts[mac.record.id]?.state.epoch == epoch,
              app.dashboardGeneration(mac.record.id) == welcomeGeneration else { return false }
        return LiveMachineTarget.resolve(mac.record.id, in: app) == mac
    }

    /// Only call from an action or a reply. Hit-testing in body would reenter SwiftUI layout.
    @MainActor func request(_ agent: DashboardAgent, in model: DashboardModel, link: AgentsLink) -> AgentTurnReport.Request? {
        guard Self(agent, in: model, link: link) == self,
              access.current(in: model, link: link) === mac.connection,
              let work = model.registeredApp()?.hosts[agent.hostID]?.work,
              let chat = work.chats.first(where: { $0.chatID == agent.id }), access.identity.matches(chat)
        else { return nil }
        let now = model.clock()
        guard day == DashboardUsage.startOfDay(now, timeZone: zone) else { return nil }
        return AgentTurnReport.Request(chat: chat, fromMs: day, toMs: UInt64(max(0, now.timeIntervalSince1970 * 1000)))
    }
}

struct AgentsRecordedTurns: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink
    let agent: DashboardAgent
    let updates: ObservableObjectPublisher

    private struct Visit: Equatable {
        let target: AgentsTurnsTarget?
        let revision: UUID
    }

    private struct Read {
        let id = UUID()
        let visit: Visit
        let generation: Int
        let request: AgentTurnReport.Request
    }

    @State private var revision = UUID()
    @State private var ready: (visit: Visit, generation: Int)?
    @State private var reading: Read?
    @State private var result: (read: Read, report: AgentTurnReport)?
    @State private var failure: String?
    @State private var visible = false

    var body: some View {
        let visit = Visit(target: AgentsTurnsTarget(agent, in: model, link: link), revision: revision)
        let look = model.look
        VStack(alignment: .leading, spacing: DashboardAgentsMetrics.toolGap) {
            if let target = visit.target, let ready, ready.visit == visit,
               target.access.displayedConnection(in: model, link: link) === target.mac.connection {
                DashboardFlow(spacing: DashboardAgentsMetrics.toolGap) {
                    DashboardSmallButton(title: title, look: look) {
                        guard visible, self.ready?.visit == visit, reading == nil,
                              let query = target.request(agent, in: model, link: link) else { return }
                        link.pageMoved()
                        result = nil
                        failure = nil
                        reading = Read(visit: visit, generation: ready.generation, request: query)
                    }
                    .disabled(reading != nil)
                    .accessibilityIdentifier("dashboard.agents.turns.read")
                    if reading != nil {
                        Text("Reading…")
                    } else if result != nil || failure != nil {
                        DashboardSmallButton(title: "Hide", look: look) {
                            link.pageMoved()
                            result = nil
                            failure = nil
                        }
                        .accessibilityLabel("Hide recorded turns")
                    }
                    Text("Today on \(target.mac.record.name)")
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !agent.isChief {
                    AgentsBranchUsage(model: model, link: link, agent: agent, target: target, generation: ready.generation)
                }
                if let result {
                    AgentTurnChart(report: result.report, readCalls: { request in
                        try await inspect(request, for: result.read, from: target) { connection, generation, host in
                            try await connection.agentTurnCalls(request, generation: generation, expectedHostID: host)
                        }
                    }, readPreview: { request in
                        try await inspect(request, for: result.read, from: target) { connection, generation, host in
                            try await connection.agentTurnPreview(request, generation: generation, expectedHostID: host)
                        }
                    })
                    .id(result.read.id)
                    .environment(\.timeZone, target.zone)
                    .foregroundStyle(look.ink)
                    .padding(DashboardAgentsMetrics.cardPadding)
                    .dashboardCard(look)
                } else if let failure {
                    Text(verbatim: failure).foregroundStyle(look.amber)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("dashboard.agents.turns.failure")
                }
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .foregroundStyle(look.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            clear()
        }
        .onReceive(updates) {
            if let read = model.branchUsage, !read.matches(in: model, link: link) {
                model.branchUsage = nil
            }
            // A re-pairing can leave the same project and chat on screen.
            if let target = visit.target {
                guard !target.connected(in: model) else { return }
            } else if AgentsTurnsTarget(agent, in: model, link: link) == nil {
                return
            }
            clear()
            revision = UUID()
        }
        .onReceive(model.$agentTargets) { targets in
            // A disconnect and reconnect can reach the model before SwiftUI redraws.
            if let target = ready?.visit.target, targets[target.access.identity.shown.chatID] != target.access.identity {
                clear()
                revision = UUID()
            }
        }
        .task(id: visit) {
            clear()
            // Local readiness only. A host read requires a fresh click.
            guard let target = visit.target, let generation = await target.mac.connection.chatActionGeneration,
                  !Task.isCancelled, revision == visit.revision, target == AgentsTurnsTarget(agent, in: model, link: link)
            else { return }
            ready = (visit, generation)
        }
        .task(id: reading?.id) {
            if let reading, let target = reading.visit.target { await read(reading, from: target) }
        }
    }

    private var title: String {
        if result != nil { return "Refresh recorded turns" }
        return failure == nil ? "Recorded turns" : "Retry recorded turns"
    }

    private func clear() {
        ready = nil
        reading = nil
        result = nil
        failure = nil
    }

    // A refresh can return an identical report. Only controls from the
    // current read may act, even when the time window hasn't changed.
    private func current(_ read: Read, from target: AgentsTurnsTarget) async -> Bool {
        let generation = await target.mac.connection.chatActionGeneration
        guard !Task.isCancelled, visible, ready?.visit == read.visit, revision == read.visit.revision,
              reading?.id == read.id || result?.read.id == read.id,
              let latest = target.request(agent, in: model, link: link),
              latest.fromMs == read.request.fromMs, latest.toMs >= read.request.toMs else { return false }
        guard generation == read.generation else {
            clear()
            revision = UUID()
            return false
        }
        return true
    }

    private func inspect<Value: Sendable>(
        _ request: AgentTurnCalls.Request, for read: Read, from target: AgentsTurnsTarget,
        fetch: @MainActor (Connection, Int, String) async throws -> Value
    ) async throws -> Value {
        guard await current(read, from: target), let result, result.read.id == read.id,
              AgentTurnCalls.Request(turn: request.turn, in: result.report) == request else { throw CancellationError() }
        link.pageMoved()
        let value: Value
        do {
            value = try await fetch(target.mac.connection, read.generation, target.mac.welcome)
        } catch {
            guard await current(read, from: target) else { throw CancellationError() }
            throw error
        }
        guard await current(read, from: target) else { throw CancellationError() }
        link.pageMoved()
        return value
    }

    private func read(_ read: Read, from target: AgentsTurnsTarget) async {
        defer {
            if reading?.id == read.id {
                reading = nil
                link.pageMoved()
            }
        }
        let mac = target.mac
        guard await current(read, from: target) else { return }
        do {
            let report = try await mac.connection.agentTurns(read.request, generation: read.generation, expectedHostID: mac.welcome)
            guard await current(read, from: target) else { return }
            result = (read, report)
        } catch {
            guard await current(read, from: target) else { return }
            failure = (error as? CommandError)?.code == .invalidArgument
                ? "This Mac does not support detailed turn reports."
                : "This Mac could not provide a complete turn report."
        }
    }
}
