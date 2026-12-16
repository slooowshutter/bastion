import AppKit
import BastionKit
import SwiftUI

/// The axis clips the drawing only. The reader always gets both original endpoints.
struct OverviewTurnInterval: Identifiable {
    let id: UInt64
    let start: Date
    let end: Date
    let left: CGFloat
    let right: CGFloat
    let status: String
    let elapsed: UInt64
    let reported: UInt64?

    static func visible(_ turns: [BNRecordedTurn], now: Date, offset: TimeInterval) -> [Self]? {
        let hostNow = now.addingTimeInterval(offset)
        guard offset.isFinite, now.timeIntervalSince1970 > 0, now <= .distantFuture,
              hostNow.timeIntervalSince1970 > 0, hostNow <= .distantFuture else { return nil }
        let span = DashboardMetrics.laneSpan
        let first = now.addingTimeInterval(-span)
        var intervals: [Self] = []
        for turn in turns {
            var outcome = turn.outcome
            let reported = outcome.hasDurationMs ? outcome.durationMs : nil
            outcome.clearDurationMs()
            let start = Date(timeIntervalSince1970: Double(turn.startedMs) / 1000).addingTimeInterval(-offset)
            let end = Date(timeIntervalSince1970: Double(outcome.completedMs) / 1000).addingTimeInterval(-offset)
            guard let status = outcome.outcomeLine, turn.startedMs > 0, outcome.completedMs >= turn.startedMs,
                  start.timeIntervalSince1970 > 0, end <= now else { return nil }
            guard end >= first else { continue }
            intervals.append(Self(id: turn.startedSeq, start: start, end: end,
                                  left: max(0, start.timeIntervalSince(first) / span), right: min(1, end.timeIntervalSince(first) / span),
                                  status: status, elapsed: outcome.completedMs - turn.startedMs, reported: reported))
        }
        return intervals
    }

    func detail(zone: TimeZone, locale: Locale) -> String {
        let stamp = Date.FormatStyle(date: .abbreviated, time: .standard, locale: locale, timeZone: zone)
        func duration(_ ms: UInt64) -> String { WorkspaceBreakdown.groupedDuration(ms, exact: true) ?? "0 ms" }
        var text = "\(status) · \(start.formatted(stamp)) – \(end.formatted(stamp))"
        text += " · Elapsed \(duration(elapsed)) including waits"
        if let reported { text += " · Reported \(duration(reported))" }
        return text
    }
}

/// A press may outlive the drawn row, even when only the host cursor changed.
struct OverviewTurnTarget: Equatable {
    let identity: DashboardAgentTarget
    let visit: UUID
    let placement: UUID
    let machine: LiveMachineTarget
    let generation: Int
    let epoch: UInt32
    let offset: TimeInterval
    let through: UInt64
    let status: DashboardAgent.Status
    let changed: UInt64?

    @MainActor static func targets(_ leads: [DashboardAgent], in model: DashboardModel) -> [String: Self] {
        guard !model.isFixture, model.artifacts == nil, model.page == .overview, model.layout() == .classic, !model.showingProjects,
              let owner = model.owner, let board = owner.dashboard, board.belongs(to: owner), board.model === model,
              !model.needsYou.windowHidden, board.isInHome || board.isInFront, !board.view.isHiddenOrHasHiddenAncestor,
              board.presentationWindow != nil, let app = model.registeredApp(), owner.chat === app.chat, owner.work === app.work else { return [:] }
        var targets: [String: Self] = [:]
        for (id, agents) in Dictionary(grouping: leads, by: \.hostID) {
            guard let machine = LiveMachineTarget.resolve(id, in: app), !machine.welcome.isEmpty,
                  let generation = app.dashboardGeneration(id), let host = app.hosts[id], let epoch = host.state.epoch,
                  let offset = host.verifiedClockOffset, offset.isFinite else { continue }
            let records = Dictionary(grouping: host.work.chats, by: \.chatID)
            let spaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            for agent in agents {
                guard !agent.isChief, agent.parentID == nil, let identity = model.destination(for: agent),
                      identity.connection == ObjectIdentifier(machine.connection),
                      let space = spaces[agent.workspaceID]?.first, spaces[agent.workspaceID]?.count == 1,
                      space.state == .ready, space.archivedMs == 0, space.createdMs > 0, space.createdMs == identity.workspaceCreated,
                      space.moveID.isEmpty, space.movedMs == 0, space.movedToHostID.isEmpty,
                      let chat = records[agent.id]?.first, records[agent.id]?.count == 1, identity.matches(chat),
                      chat.createdMs >= space.createdMs, chat.lastSeq > 0, chat.lastSeq < UInt64.max,
                      app.chat.sampleState(agent.id) == nil, !app.chat.isBehind(ofChat: agent.id, onHost: id) else { continue }
                let key = ChatKey(hostID: id, chatID: agent.id)
                guard !app.chat.follows.failed.contains(key) else { continue }
                let held: ChatState?
                if let slot = app.chat.slots[agent.id] {
                    guard slot.chat == identity.shown, let pane = slot.model, pane.holdsCurrentTranscript(on: machine.connection),
                          app.chat.follows.chats[key] == nil else { continue }
                    held = pane.state
                } else if let watch = app.chat.follows.chats[key] {
                    guard watch.chat == identity.shown, watch.connection === machine.connection,
                          watch.model.holdsCurrentTranscript(on: machine.connection) else { continue }
                    held = watch.model.state
                } else {
                    held = nil
                }
                if let held {
                    guard identity.matches(held.chat), held.lastSeq == chat.lastSeq, held.sessionState == chat.state else { continue }
                }
                targets[agent.id] = Self(identity: identity, visit: model.overviewVisit, placement: board.placement,
                                         machine: machine, generation: generation, epoch: epoch, offset: offset, through: chat.lastSeq,
                                         status: agent.status, changed: agent.changedMs)
            }
        }
        return targets
    }

    /// Keep window hit testing and the live agent lookup out of the drawing pass.
    @MainActor func current(_ agent: DashboardAgent, in model: DashboardModel) -> BNChat? {
        guard model.acceptsOverviewAction(visit), model.owner?.dashboard?.canOpenWindow == true,
              model.shownLeads.contains(agent), Self.targets([agent], in: model)[agent.id] == self,
              let (_, drawn, live, chat) = model.currentAgent(agent, target: identity), drawn == agent, live == agent,
              let record = chat.record(of: identity.shown), identity.matches(record), record.lastSeq == through else { return nil }
        let now = model.clock()
        let hostNow = now.addingTimeInterval(offset)
        guard now.timeIntervalSince1970 > 0, now <= .distantFuture, hostNow <= .distantFuture,
              Date(timeIntervalSince1970: Double(record.createdMs) / 1000) <= hostNow else { return nil }
        return record
    }
}

@MainActor @Observable
final class OverviewTurnHistory {
    enum Phase {
        case loading
        case unavailable
        case recorded(RecentTurnHistory)
    }

    private(set) var target: OverviewTurnTarget?
    private(set) var phase: Phase = .loading
    private(set) var revision = UUID()
    private var reading: Task<Void, Never>?
    private var background = false

    func setBackground(_ value: Bool) {
        background = value
        if value { clear() }
    }

    func clear() {
        reading?.cancel()
        reading = nil
        target = nil
        phase = .loading
        revision = UUID()
    }

    func refresh(_ targets: [String: OverviewTurnTarget]) {
        if let target {
            if targets[target.identity.shown.chatID] != target { clear() }
        } else {
            // A cursor-only update may leave all the dashboard labels unchanged.
            revision = UUID()
        }
    }

    func toggle(_ row: OverviewTurnTarget, agent: DashboardAgent, revision: UUID, in model: DashboardModel) {
        guard !background, revision == self.revision, row.current(agent, in: model) != nil else { return }
        let closing = target == row
        clear()
        guard !closing else { return }
        target = row
        reading = Task { [weak self, weak model, ticket = self.revision] in
            let connection = row.machine.connection
            let generation = await connection.chatActionGeneration
            guard let self, let model, self.revision == ticket else { return }
            guard let record = row.current(agent, in: model) else { return self.clear() }
            guard let generation else {
                self.phase = .unavailable
                return
            }
            let result: Phase
            do {
                let page = try await connection.recentTurnHistory(record, generation: generation, expectedHostID: row.machine.welcome)
                result = .recorded(page)
            } catch {
                result = .unavailable
            }
            let latest = await connection.chatActionGeneration
            guard self.revision == ticket else { return }
            guard latest == generation, row.current(agent, in: model) != nil else { return self.clear() }
            self.phase = result
        }
    }
}

struct OverviewHistoryButton: View {
    @Environment(OverviewTurnHistory.self) private var history
    let model: DashboardModel
    let agent: DashboardAgent
    let target: OverviewTurnTarget?
    let revision: UUID
    @State private var visible = false

    var body: some View {
        let open = target != nil && history.target == target
        let label = target == nil ? "Recorded turns unavailable" : open ? "Hide recent recorded turns" : "Show recent recorded turns"
        Button {
            if visible, let target {
                history.toggle(target, agent: agent, revision: revision, in: model)
            }
        } label: {
            Image(systemName: open ? "chevron.up" : "clock.arrow.circlepath")
                .font(model.look.ui(DashboardMetrics.bodyFont)).foregroundStyle(model.look.accent)
                .frame(width: DashboardMetrics.tile, height: DashboardMetrics.smallButtonHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .disabled(target == nil)
        .help(label)
        .accessibilityLabel("\(label) for \(agent.name)")
        .accessibilityIdentifier("overview.history." + agent.id)
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }
}

struct OverviewHistoryStrip: View {
    @Environment(OverviewTurnHistory.self) private var history
    @Environment(\.pixelLength) private var pixel
    let model: DashboardModel
    let agent: DashboardAgent
    let target: OverviewTurnTarget
    let revision: UUID
    let names: CGFloat
    let lane: CGFloat
    @State private var selection: UInt64?

    var body: some View {
        VStack(alignment: .leading, spacing: DashboardMetrics.tileRadius) {
            Text("Recent recorded turns").foregroundStyle(model.look.strong)
            switch history.phase {
            case .loading:
                Text("Reading recorded turns…").accessibilityIdentifier("overview.history.loading")
            case .unavailable:
                unavailable
            case .recorded(let page):
                if let intervals = OverviewTurnInterval.visible(page.turns, now: model.clock(), offset: target.offset) {
                    if intervals.isEmpty {
                        Text("No finished turns in the latest events for this three-hour window.")
                            .accessibilityIdentifier("overview.history.empty")
                    } else {
                        strip(intervals)
                    }
                    if page.hasEarlierEvents {
                        Text("Earlier events aren’t included.").accessibilityIdentifier("overview.history.earlier")
                    }
                } else {
                    unavailable
                }
            }
        }
        .font(model.look.ui(DashboardMetrics.smallFont))
        .foregroundStyle(model.look.body)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: names + lane, alignment: .leading)
        .padding(.vertical, DashboardMetrics.tileRadius)
    }

    private var unavailable: some View {
        Text("This Mac could not verify recent recorded turns.").accessibilityIdentifier("overview.history.unavailable")
    }

    @ViewBuilder private func strip(_ intervals: [OverviewTurnInterval]) -> some View {
        let index = intervals.firstIndex { $0.id == selection } ?? (intervals.count - 1)
        let selected = intervals[index]
        HStack(spacing: 0) {
            // Short turns can share a pixel. Every interval remains reachable.
            HStack(spacing: 0) {
                step("Earlier turn", icon: "chevron.left", index: index - 1, in: intervals)
                Text("\(index + 1) / \(intervals.count)").monospacedDigit()
                step("Later turn", icon: "chevron.right", index: index + 1, in: intervals)
            }
            .frame(width: names, alignment: .leading)
            ZStack(alignment: .leading) {
                Rectangle().fill(model.look.wash)
                ForEach(intervals) { interval in
                    let width = max(pixel, lane * (interval.right - interval.left))
                    let label = interval.detail(zone: model.timeZone, locale: model.locale)
                    Button { inspect(interval) } label: {
                        Rectangle().fill(interval.id == selected.id ? model.look.accent : model.look.muted)
                            .frame(width: width, height: DashboardMetrics.badgeHeight)
                    }
                    .buttonStyle(.plain)
                    .focusable()
                    .help(label)
                    .accessibilityLabel(label)
                    .accessibilityAddTraits(interval.id == selected.id ? .isSelected : [])
                    .accessibilityIdentifier("overview.history.turn.\(interval.id)")
                    .offset(x: min(lane - width, lane * interval.left))
                }
            }
            .frame(width: lane, height: DashboardMetrics.laneMark)
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
            guard key.modifiers.intersection([.command, .option, .shift, .control]).isEmpty else { return .ignored }
            let next = key.key == .leftArrow ? index - 1 : index + 1
            if intervals.indices.contains(next) { inspect(intervals[next]) }
            return .handled
        }
        Text(verbatim: selected.detail(zone: model.timeZone, locale: model.locale))
            .monospacedDigit()
            .accessibilityIdentifier("overview.history.detail")
    }

    private func step(_ label: String, icon: String, index: Int, in intervals: [OverviewTurnInterval]) -> some View {
        Button {
            if intervals.indices.contains(index) { inspect(intervals[index]) }
        } label: {
            Image(systemName: icon).frame(width: DashboardMetrics.tile, height: DashboardMetrics.tile).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .disabled(!intervals.indices.contains(index))
        .accessibilityLabel(label)
        .accessibilityIdentifier("overview.history." + icon)
        .help(label)
    }

    private func inspect(_ interval: OverviewTurnInterval) {
        let now = model.clock()
        guard history.revision == revision, history.target == target, target.current(agent, in: model) != nil,
              interval.end <= now, interval.end >= now.addingTimeInterval(-DashboardMetrics.laneSpan) else { return }
        selection = interval.id
    }
}
