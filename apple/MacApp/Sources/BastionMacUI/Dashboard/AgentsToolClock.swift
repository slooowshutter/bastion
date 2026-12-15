import BastionKit
import SwiftUI

/// The host, pane and stored cursor that supplied this list. No transcript or
/// tool contents are kept by a clock.
struct AgentsToolClock: Equatable {
    private let access: AgentsAccessTarget
    private let machine: LiveMachineTarget
    private let epoch: UInt32
    private let application: ObjectIdentifier
    private let watch: ObjectIdentifier
    private let sequence: UInt64
    private let oldest: UInt64

    @MainActor init?(_ source: AgentsToolSource, in model: DashboardModel) {
        let id = source.id
        let link = AgentsLink.of(model)
        guard !model.isFixture, model.page == .agents, !model.needsYou.windowHidden,
              let owner = model.owner, let board = owner.dashboard, board.isInHome || board.isInFront,
              owner.window?.attachedSheet == nil, link.arming.onScreen, link.accessCover?.covered == false,
              let app = model.registeredApp(), owner.work === app.work, link.chat === app.chat,
              let agent = AgentsData.agent(id.chat, in: model.state), agent.status == .running,
              let access = AgentsAccessTarget(agent, in: model, link: link),
              id.filter == access.filter, id.project == access.identity.project,
              id.owner == access.identity.controller, id.link == access.identity.connection,
              let machine = LiveMachineTarget.resolve(id.host, in: app), !machine.welcome.isEmpty,
              ObjectIdentifier(machine.connection) == id.link, let epoch = app.hosts[id.host]?.state.epoch,
              app.chat.sampleState(id.chat) == nil,
              let pane = app.chat.slots[id.chat], pane.chat == access.identity.shown,
              let held = pane.model, let watch = source.watch, ObjectIdentifier(held) == watch,
              held.holdsCurrentTranscript(on: machine.connection),
              let record = app.chat.record(of: pane.chat), access.identity.matches(record),
              record.state == .running, record.pendingApprovals == 0, !record.hasRetry,
              source.state.lastSeq > 0, record.lastSeq <= source.state.lastSeq,
              held.state.lastSeq == source.state.lastSeq, held.state.oldestSeq == source.state.oldestSeq,
              access.identity.matches(held.state.chat), held.state.sessionState == .running,
              held.state.approvals.isEmpty, held.state.retry == nil else { return nil }
        self.access = access
        self.machine = machine
        self.epoch = epoch
        self.application = ObjectIdentifier(app)
        self.watch = watch
        sequence = source.state.lastSeq
        oldest = source.state.oldestSeq
    }

    struct Reading {
        let clock: AgentsToolClock
        let generation: Int
        let time: UInt64
    }

    @MainActor private func current(in model: DashboardModel) -> Bool {
        guard let agent = AgentsData.agent(access.identity.shown.chatID, in: model.state),
              let source = AgentsLink.of(model).toolSource(agent) else { return false }
        return Self(source, in: model) == self
    }

    /// The actor checks its local watch and Welcome. A later stored event may
    /// already have reached the connection even if the UI has not drawn it.
    @MainActor func read(in model: DashboardModel, generation: Int? = nil) async -> Reading? {
        guard current(in: model), let live = await machine.connection.chatActionGeneration,
              generation == nil || generation == live, !Task.isCancelled,
              let time = await machine.connection.liveChatTimeMs(
                access.identity.shown.chatID, sequence: sequence, generation: live, expectedHostID: machine.welcome
              ), !Task.isCancelled, current(in: model) else { return nil }
        return Reading(clock: self, generation: live, time: time)
    }
}

/// One cadence shared by the visible rows. Its date only schedules a refresh,
/// never supplies a tool's elapsed time.
struct AgentsToolTicker: View {
    let model: DashboardModel
    let clock: AgentsToolClock
    let calls: [AgentsToolCall]
    let visible: Set<String>
    @Binding var reading: AgentsToolClock.Reading?
    @State private var start = Date()

    var body: some View {
        Color.clear
            .task(id: clock) { await update() }
            .background {
                if let reading, reading.clock == clock,
                   calls.contains(where: { visible.contains($0.id) && $0.liveDuration(atHostMs: reading.time) != nil }) {
                    TimelineView(.periodic(from: start, by: 1)) { tick in
                        Color.clear.task(id: tick.date) {
                            if tick.date > start { await update(generation: reading.generation) }
                        }
                    }
                }
            }
            .onDisappear { reading = nil }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func update(generation: Int? = nil) async {
        let next = await clock.read(in: model, generation: generation)
        if !Task.isCancelled { reading = next }
    }
}

/// Keep timeline updates local. Verifying a changed transcript builds the
/// displayed calls once, not again for each clock tick.
struct AgentsStepTimes<Content: View>: View {
    let model: DashboardModel
    let clock: AgentsToolClock?
    let calls: [AgentsToolCall]
    let content: ([String: String]) -> Content
    @State private var reading: AgentsToolClock.Reading?

    private var elapsed: [String: String] {
        guard let reading, reading.clock == clock else { return [:] }
        var values: [String: String] = [:]
        for call in calls { values[call.id] = call.liveDuration(atHostMs: reading.time) }
        return values
    }

    var body: some View {
        content(elapsed)
            .background {
                if let clock, !calls.isEmpty {
                    AgentsToolTicker(model: model, clock: clock, calls: calls,
                                     visible: Set(calls.map(\.id)), reading: $reading)
                }
            }
    }
}
