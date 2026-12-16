import AppKit
import BastionKit
import SwiftUI

/// The only data retained between Feed views is the last checked report
/// for this visible workspace, from this session on its own host.
@MainActor
final class FeedFigures: ObservableObject {
    struct Display {
        let revision = UUID()
        var report: WorkspaceTurnReport?
        var message: String?
        var busy = false
        var check: (@MainActor () -> Void)?
        var chats = [String: DashboardAgentTarget]()
        var open: (@MainActor (WorkspaceFeed.Event, DashboardAgentTarget, @MainActor () -> Bool) -> Void)?

        func daily(in feed: WorkspaceFeed, layout: WorkspaceFeed.Layout, filter: WorkspaceFeed.Filter) -> Self? {
            guard let report, report.workspaceID == feed.key.workspaceID, report.fromMs == feed.createdMs,
                  layout != .byChat, filter == .all || filter == .agents else { return nil }
            return self
        }

        func figures(on day: Date?, calendar: Calendar) -> WorkspaceTurnReport.Figures? {
            guard let day, let report, let interval = calendar.dateInterval(of: .day, for: day),
                  interval.start < Date(timeIntervalSince1970: Double(report.toMs) / 1_000),
                  interval.end > Date(timeIntervalSince1970: Double(report.fromMs) / 1_000) else { return nil }
            return report.figures(on: day, calendar: calendar)
        }

        @MainActor func chatAction(
            for event: WorkspaceFeed.Event, current: @escaping @MainActor () -> Bool = { true }
        ) -> (@MainActor () -> Void)? {
            guard let open, let record = event.turn, let destination = chats[record.chatID],
                  let agent = event.agent, destination.shown == AgentsLink.shown(agent),
                  destination.project == agent.project?.id, destination.parent == (agent.parentID ?? ""),
                  destination.chatCreated >= destination.workspaceCreated, destination.chatCreated <= record.endMs else { return nil }
            return { open(event, destination, current) }
        }
    }

    private struct Target: Equatable {
        let view: ObjectIdentifier
        let host: HostRecord
        let connection: ObjectIdentifier
        let connectionGeneration: Int
        let welcome: String
        let epoch: UInt32
        let workspace: String
        let from: UInt64
        let project: String
        let projectCreated: UInt64
        let organization: String
    }

    @Published private(set) var display: Display?
    private weak var app: AppModel?
    private weak var owner: DockWindowController?
    private var target: Target?
    private var layout: WorkspaceFeed.Layout?
    private var visit = UUID()
    private var reportGeneration: Int?
    private var task: Task<Void, Never>?

    func attach(_ app: AppModel, owner: DockWindowController) {
        guard self.app !== app else { return }
        self.app = app
        self.owner = owner
        app.followChanges { [weak self] in self?.follow() }
    }

    private func live() -> Target? {
        let id = WorkspaceFeedPanel.id
        guard let owner, let panel = owner.root.feed, panel.figures === self, panel.visible,
              let feed = panel.feed, let window = owner.window, panel.windowIsVisible,
              !owner.root.isHome, owner.root.chiefHost == nil,
              let group = owner.dock.model.group(holding: id), group.active == id,
              owner.dock.model.maximized == nil || owner.dock.model.maximized == group.id,
              let view = owner.dock.panel(id)?.view, view.window === window, !view.isHiddenOrHasHiddenAncestor,
              let app, !app.stopping, (app.host as? DockAppHost)?.controller === owner,
              owner.work === app.work, owner.chat === app.chat, owner.review === app.review,
              let selected = app.work.selected, selected.hostID.utf8.elementsEqual(feed.key.hostID.utf8),
              selected.workspace.workspaceID == feed.key.workspaceID, selected.workspace.state == .ready,
              selected.workspace.createdMs == feed.createdMs, feed.createdMs >= DashboardState.knownFrom,
              BastionID.isValid(feed.key.workspaceID), let project = selected.project, !project.chief,
              BastionID.isValid(project.projectID), project.projectID == selected.workspace.projectID,
              app.review.key == feed.key, app.review.movedReason(feed.key) == nil else { return nil }

        let facts = app.machineFacts.filter { $0.id == selected.hostID }
        guard facts.count == 1, let fact = facts.first, fact.id.utf8.elementsEqual(selected.hostID.utf8),
              LiveMachineTarget.resolve(selected.hostID, in: app) != nil,
              let connectionGeneration = app.dashboardGeneration(selected.hostID),
              let host = DashboardMachinesSource.readyHost(fact, in: app), let epoch = host.state.epoch,
              !host.welcomeHostID.isEmpty, !host.welcomeHostID.contains(where: \.isWhitespace),
              host.connection === app.work.connection(selected.hostID),
              host.connection === app.review.connection(selected.hostID),
              !host.work.isChiefWorkspace(feed.key.workspaceID),
              host.work.workspaces.filter({ $0.workspaceID == feed.key.workspaceID }) == [selected.workspace],
              host.work.projects.filter({ $0.projectID == project.projectID }) == [project] else { return nil }
        return Target(view: ObjectIdentifier(view), host: host.record, connection: ObjectIdentifier(host.connection),
                      connectionGeneration: connectionGeneration,
                      welcome: host.welcomeHostID, epoch: epoch, workspace: feed.key.workspaceID, from: feed.createdMs,
                      project: project.projectID, projectCreated: project.createdMs, organization: project.organizationID)
    }

    private var uncovered: Bool {
        guard let owner, let app else { return false }
        return !app.anySheetOpen() && !owner.root.hasSheet && !owner.palette.isOpen &&
            owner.window?.attachedSheet == nil && NSApp.modalWindow == nil &&
            owner.dock.draggedPanel == nil && owner.dock.renaming == nil
    }

    func follow() {
        guard let panel = owner?.root.feed, panel.figures === self else { return }
        let next = live()
        guard target != next || layout != panel.layout else {
            // A re-created or newly ambiguous chat may still have the same title in the Feed.
            if let next, let display, let report = display.report, let generation = reportGeneration,
               !display.chats.isEmpty, layout == .log || layout == .cards || layout == .byChat || layout == .lanes {
                let current = destinations(in: next)
                let retained = display.chats.filter { current[$0.key] == $0.value }
                if retained.count != display.chats.count { present(generation, report: report, chats: retained) }
            }
            return
        }
        // Switching presentations keeps a completed report, never a pending read or old button.
        let report = next == target ? display?.report : nil
        let chats = display?.chats ?? [:]
        target = next
        layout = panel.layout
        task?.cancel()
        task = nil
        visit = UUID()
        display = nil
        guard let next, let connection = app?.hosts[next.host.id]?.connection else { return }
        let ticket = visit
        // Local readiness only. A network read always requires a fresh press.
        task = Task { [weak self] in
            let version = await connection.connectionVersion
            let generation = await connection.chatActionGeneration
            guard let self, !Task.isCancelled, visit == ticket, live() == next else { return }
            task = nil
            guard let generation else { return }
            guard version == Limits.protocolVersion else {
                display = Display(message: "Update Bastion on this machine to check usage.")
                return
            }
            present(generation, report: reportGeneration == generation ? report : nil, chats: chats)
        }
    }

    private func present(_ generation: Int, report: WorkspaceTurnReport? = nil, message: String? = nil,
                         chats: [String: DashboardAgentTarget] = [:]) {
        visit = UUID()
        let ticket = visit
        reportGeneration = report == nil ? nil : generation
        display = Display(report: report, message: message, check: { [weak self] in
            self?.read(ticket, generation: generation)
        }, chats: report == nil ? [:] : chats, open: { [weak self] event, destination, current in
            self?.open(event, destination: destination, ticket: ticket, current: current)
        })
    }

    private func destinations(in target: Target) -> [String: DashboardAgentTarget] {
        guard let app else { return [:] }
        return DashboardAgentTarget.targets(app.work.hosts(), chat: app.chat, fixture: false).filter { _, item in
            item.connection == target.connection && item.shown.hostID == target.host.id && item.shown.workspaceID == target.workspace
                && item.workspaceCreated == target.from && item.project.projectID == target.project && item.projectCreated == target.projectCreated
        }
    }

    private func currentChat(for event: WorkspaceFeed.Event, destination: DashboardAgentTarget, in target: Target) -> BNChat? {
        guard let app, let agent = event.agent, let feed = owner?.root.feed?.feed,
              includingRecords(in: feed).history.contains(event), destinations(in: target)[agent.id] == destination,
              DashboardAgentTarget.targets(app.chat.hosts(), chat: app.chat, fixture: false)[agent.id] == destination,
              app.chat.movedReason(of: destination.shown) == nil,
              let record = app.chat.record(of: destination.shown), destination.matches(record) else { return nil }
        if let held = app.chat.heldState(ofChat: agent.id, onHost: agent.hostID), !destination.matches(held.chat) { return nil }
        return record
    }

    func chatAction(current: @escaping @MainActor () -> Bool) -> (DashboardAgent) -> Void {
        { [weak self, target, visit] agent in
            guard let self, let target, self.visit == visit, current(), live() == target, uncovered,
                  let owner, let panel = owner.root.feed, let feed = panel.feed,
                  let destination = feed.chatTargets[agent.id], destination.shown == AgentsLink.shown(agent),
                  destination.project == agent.project?.id, destination.parent == (agent.parentID ?? ""),
                  destination.projectCreated > 0, destination.workspaceCreated >= destination.projectCreated,
                  destination.chatCreated >= destination.workspaceCreated,
                  let start = feed.history.first(where: { $0.agent == agent && $0.ms == destination.chatCreated }),
                  panel.activity.includes(start) else { return }
            panel.follow()
            guard self.visit == visit, current(), currentChat(for: start, destination: destination, in: target) != nil else { return }
            DashboardController.openChat(agent, in: owner)
        }
    }

    private func open(_ event: WorkspaceFeed.Event, destination: DashboardAgentTarget, ticket: UUID, current: @MainActor () -> Bool) {
        guard current(), visit == ticket, layout == .log || layout == .cards || layout == .byChat || layout == .lanes,
              let owner, let panel = owner.root.feed,
              let target, live() == target, uncovered, let agent = event.agent else { return }
        panel.follow()
        guard current(), visit == ticket, panel.layout == layout,
              currentChat(for: event, destination: destination, in: target) != nil else { return }
        DashboardController.openChat(agent, in: owner)
    }

    func inspect<Value: Sendable>(
        _ event: WorkspaceFeed.Event, id: FeedTurnInspection.Source.ID, current: @MainActor () -> Bool,
        read: @MainActor (Connection, Int, String, WorkspaceTurnReport.Inspection) async throws -> Value
    ) async throws -> Value {
        // SwiftUI can begin the action inside the press. Validate after that event
        // finishes so a refresh or dismissal can retire even an identical report.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
        guard current(), display?.revision == id.report, let panel = owner?.root.feed, panel.turnVisit == id.feed,
              let target, let generation = reportGeneration,
              let connection = app?.hosts[target.host.id]?.connection, let record = event.turn,
              let display, let report = display.report, let destination = display.chats[record.chatID]
        else { throw CancellationError() }

        func checkedChat() -> BNChat? {
            guard !Task.isCancelled, current(), self.display?.revision == id.report, panel.turnVisit == id.feed,
                  layout == panel.layout, id.allows(event, in: panel.layout),
                  live() == target, uncovered, display.chatAction(for: event) != nil else { return nil }
            return currentChat(for: event, destination: destination, in: target)
        }

        panel.follow()
        guard let chat = checkedChat(), let inspection = WorkspaceTurnReport.Inspection(record: record, report: report, chat: chat)
        else { throw CancellationError() }
        let value = try await read(connection, generation, target.welcome, inspection)
        guard await connection.chatActionGeneration == generation, checkedChat() != nil else { throw CancellationError() }
        return value
    }

    private func read(_ ticket: UUID, generation: Int) {
        guard visit == ticket, task == nil, let target, live() == target, uncovered,
              layout == owner?.root.feed?.layout, let connection = app?.hosts[target.host.id]?.connection else { return }
        visit = UUID()
        let action = visit
        display = Display(busy: true)
        task = Task { [weak self] in
            guard let self, !Task.isCancelled, action == visit else { return }
            guard live() == target, uncovered, layout == owner?.root.feed?.layout else {
                return reset()
            }
            guard let to = app?.chat.hostNowMs(target.host.id), to > target.from else {
                task = nil
                return present(generation, message: "Check the machine clock and try again.")
            }
            let report: WorkspaceTurnReport?
            let message: String?
            let chats = destinations(in: target)
            do {
                report = try await connection.workspaceTurns(workspaceID: target.workspace, fromMs: target.from, toMs: to,
                                                             generation: generation, expectedHostID: target.welcome)
                message = nil
            } catch {
                report = nil
                message = (error as? CommandError)?.code == .failedPrecondition
                    ? "The host refused the check or returned incomplete usage. No totals shown."
                    : "Couldn’t verify usage. Check the connection and try again."
            }
            let active = await connection.chatActionGeneration
            guard !Task.isCancelled, visit == action else { return }
            guard live() == target, active == generation, uncovered, layout == owner?.root.feed?.layout else {
                return reset()
            }
            task = nil
            present(generation, report: report, message: message, chats: chats)
        }
    }

    func includingRecords(in feed: WorkspaceFeed) -> WorkspaceFeed {
        guard let report = display?.report, let target, live() == target,
              target.host.id == feed.key.hostID, target.workspace == feed.key.workspaceID,
              target.from == feed.createdMs else { return feed }
        return feed.recording(report, verifiedHost: target.welcome)
    }

    private func reset() {
        layout = nil
        follow()
    }
}

struct FeedFigureHeader: View {
    let figures: FeedFigures.Display
    let look: DashboardLook

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                let action = figures.report == nil ? "Check usage" : "Refresh usage"
                Button(action) { figures.check?() }
                    .controlSize(.small)
                    .disabled(figures.check == nil)
                    .fixedSize()
                    .accessibilityLabel(action)
                    .accessibilityHint("Check agent time, cost and tokens since this workspace was created")
                    .accessibilityIdentifier("feed.usage.check")
                if let report = figures.report {
                    let end = Date(timeIntervalSince1970: Double(report.toMs) / 1_000)
                    Text("Checked \(end.formatted(date: .abbreviated, time: .shortened)) local")
                } else if figures.busy {
                    Text("Checking…")
                } else if figures.message == nil {
                    Text("Since workspace creation")
                }
            }
            if let message = figures.message {
                Text(message).foregroundStyle(look.amber)
                    .accessibilityIdentifier("feed.usage.status")
            }
        }
        .font(look.ui(11)).foregroundStyle(look.soft)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct FeedFigureLine: View {
    let totals: WorkspaceTurnReport.Figures
    let look: DashboardLook

    static func words(_ totals: WorkspaceTurnReport.Figures) -> String {
        guard totals.turns > 0 else { return "No turns reported." }
        let words = values(totals)
        return "\(words.counts) · Agent time \(words.time)\nCost \(words.cost) · Tokens \(words.tokens)"
    }

    static func values(_ totals: WorkspaceTurnReport.Figures) -> (counts: String, time: String, cost: String, tokens: String) {
        func amount(_ value: String?, _ partial: Bool) -> String {
            guard let value else { return "not reported" }
            return value + (partial ? " (partial)" : "")
        }
        let duration = totals.durationMs.map { ms in
            let span = ChatRows.duration(ms)
            return span == ChatRows.duration(0) ? "\(ms) ms" : span
        }
        let time = amount(duration, totals.durationPartial)
        let cost = amount(totals.costUSD.map(WorkspaceSpend.dollars), totals.costPartial)
        let tokens = amount(totals.tokens.map { UsageBoard.tokensText($0) }, totals.tokensPartial)
        let chats = "\(totals.chats) \(totals.chats == 1 ? "chat" : "chats")"
        let turns = "\(totals.turns) \(totals.turns == 1 ? "turn" : "turns")"
        return ("\(turns) in \(chats)", time, cost, tokens)
    }

    var body: some View {
        Text(verbatim: Self.words(totals))
            .font(look.ui(12, .medium)).monospacedDigit().foregroundStyle(look.body)
            .fixedSize(horizontal: false, vertical: true)
            .help("Agent time adds reported turn durations. Parallel turns can overlap.")
    }
}
