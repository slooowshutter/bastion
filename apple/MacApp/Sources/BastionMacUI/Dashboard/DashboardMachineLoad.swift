import AppKit
import BastionKit
import SwiftUI

/// A visit can outlive a reconnect or a trip to another page. The old
/// chart and the one-time Mac details each belong only to that visit.
@MainActor
final class DashboardMachineLoad: ObservableObject {
    typealias Phase = Reading<MachineLoadSeries>
    typealias Details = Reading<MachineFacts>

    enum Reading<Report: Equatable>: Equatable {
        case unavailable, unsupported, closed, reading, report(Report), failed(String)

        var expanded: Bool {
            switch self {
            case .reading, .report, .failed: true
            default: false
            }
        }
    }

    private struct Target: Equatable {
        let record: HostRecord
        let welcome: String
        let system: String
        let build: String
        let epoch: UInt32
        let connection: ObjectIdentifier
        let connectionGeneration: Int
        let clockOffset: TimeInterval
        enum Page: Equatable {
            case dashboard(ObjectIdentifier, appGeneration: Int, forward: Int, home: Bool)
            case settings(ObjectIdentifier, app: ObjectIdentifier)
            case setup(ObjectIdentifier, app: ObjectIdentifier)
        }
        let page: Page
    }

    private weak var source: DashboardMachinesSource?
    private weak var settings: SettingsModel?
    private weak var setup: GetStartedController?
    private var app: AppModel? { settings?.app ?? source?.app ?? setup?.app }
    private var selected: String?
    private var target: Target?
    private var generation: Int?
    private var request: Task<Void, Never>?
    private(set) var visit = UUID()
    private var reading: MachineMeterReading?
    @Published private(set) var phase: Phase = .unavailable {
        didSet {
            // Reduce the history once per report. Starting a refresh retires its sample immediately.
            if case .report(let series) = phase { reading = MachineMeterReading(series) } else { reading = nil }
        }
    }
    // Both checks share a verified host but have independent buttons and replies.
    private var detailsRequest: Task<Void, Never>?
    private(set) var detailsVisit = UUID()
    @Published private(set) var details: Details = .unavailable {
        didSet { setup?.view.updateMachineDetails() }
    }

    func showDetails(in setup: GetStartedController) {
        guard setup.machineDetails === self, source == nil, settings == nil else { return }
        self.setup = setup
        selected = setup.model.chosen?.id
        refresh()
    }

    func show(_ id: String?, from source: DashboardMachinesSource) {
        guard source.load === self else { return }
        self.source = source
        selected = id
        refresh()
    }

    func show(_ id: String?, in settings: SettingsModel) {
        guard source == nil else { return }
        self.settings = id == nil ? nil : settings
        selected = id
        refresh()
    }

    private func live() -> Target? {
        guard let selected, let app, let connectionGeneration = app.dashboardGeneration(selected) else { return nil }
        let host: AppModel.Host
        let page: Target.Page
        if let setup {
            guard setup.machineDetails === self, let current = setup.selectedMachineHost,
                  current.record.id.utf8.elementsEqual(selected.utf8) else { return nil }
            host = current
            page = .setup(ObjectIdentifier(setup), app: ObjectIdentifier(app))
        } else if let settings {
            guard settings.page == .machines, settings.query.isEmpty,
                  let verified = LiveMachineTarget.resolve(selected, in: app),
                  let current = app.hosts[selected], verified.connection === current.connection else { return nil }
            host = current
            page = .settings(ObjectIdentifier(settings), app: ObjectIdentifier(app))
        } else {
            guard let source, let current = source.verifiedHost(selected),
                  let controller = (app.host as? DockAppHost)?.controller,
                  let dashboard = controller.dashboard, dashboard.model === source.owner,
                  dashboard.isInHome || dashboard.isInFront else { return nil }
            host = current
            page = .dashboard(ObjectIdentifier(dashboard), appGeneration: dashboard.model.appGeneration,
                              forward: dashboard.model.forward, home: dashboard.isInHome)
        }
        guard let epoch = host.state.epoch, !host.welcomeHostID.isEmpty,
              !host.welcomeHostID.contains(where: \.isWhitespace) else { return nil }
        return Target(record: host.record, welcome: host.welcomeHostID, system: host.welcomeOS,
                      build: host.welcomeBuild, epoch: epoch,
                      connection: ObjectIdentifier(host.connection), connectionGeneration: connectionGeneration,
                      clockOffset: host.clockOffset, page: page)
    }

    private var uncovered: Bool {
        if let settings {
            guard let app, !settings.confirmingRestore, !app.anySheetOpen(), NSApp.modalWindow == nil else { return false }
            return !NSApp.windows.contains { window in
                (window.windowController as? SettingsWindowController)?.model === settings && window.attachedSheet != nil
            }
        }
        guard let app, let controller = (app.host as? DockAppHost)?.controller,
              controller.window != nil else { return false }
        return !app.anySheetOpen() && !controller.root.hasSheet && !controller.palette.isOpen &&
            controller.window?.attachedSheet == nil && NSApp.modalWindow == nil &&
            controller.dock.draggedPanel == nil && controller.dock.renaming == nil
    }

    /// Check readiness locally. Sampling must never start on a page visit.
    func refresh() {
        let next = live()
        guard target != next else { return }
        prepare(next)
    }

    private func prepare(_ next: Target?) {
        detailsRequest?.cancel()
        detailsRequest = nil
        detailsVisit = UUID()
        details = .unavailable
        request?.cancel()
        request = nil
        target = next
        generation = nil
        visit = UUID()
        phase = .unavailable
        guard let next, let connection = app?.hosts[next.record.id]?.connection else { return }
        let ticket = visit
        request = Task { [weak self] in
            let version = await connection.connectionVersion
            let current = await connection.chatActionGeneration
            guard let self, !Task.isCancelled, ticket == visit, live() == next else { return }
            request = nil
            guard let current else { return }
            generation = current
            phase = version == Limits.protocolVersion ? .closed : .unsupported
            details = version == Limits.protocolVersion && next.system == "macos" ? .closed : .unsupported
        }
    }

    func close(_ ticket: UUID) {
        guard ticket == visit, phase.expanded else { return }
        request?.cancel()
        request = nil
        visit = UUID()
        phase = .closed
    }

    private func checked(_ id: String) -> (Target, Int, Connection)? {
        guard let generation, let target, target.record.id.utf8.elementsEqual(id.utf8),
              live() == target, uncovered, let connection = app?.hosts[id]?.connection else { return nil }
        return (target, generation, connection)
    }

    func read(_ id: String, visit ticket: UUID) {
        guard setup == nil, ticket == visit, request == nil, let (target, generation, connection) = checked(id) else { return }
        switch phase {
        case .closed, .report, .failed: break
        default: return
        }
        let action = UUID()
        visit = action
        phase = .reading
        request = Task { [weak self] in
            guard let self, !Task.isCancelled, action == visit else { return }
            guard live() == target, uncovered else { return close(action) }
            let result: Phase
            do {
                result = .report(try await connection.machineLoad(generation: generation, expectedHostID: target.welcome))
            } catch {
                switch (error as? CommandError)?.code {
                case .invalidArgument, .unspecified, .badFrame:
                    result = .failed("Update Bastion on this machine to read load history.")
                default:
                    result = .failed("Couldn’t read load history. Check the connection and refresh.")
                }
            }
            let active = await connection.chatActionGeneration
            guard !Task.isCancelled, action == visit else { return }
            let current = live()
            guard current == target, active == generation else { return prepare(current) }
            guard uncovered else { return close(action) }
            request = nil
            visit = UUID()
            phase = result
        }
    }

    func state(for id: String) -> Phase {
        guard selected?.utf8.elementsEqual(id.utf8) == true, target != nil, live() == target else { return .unavailable }
        return phase
    }

    func meter(for id: String, at now: Date) -> (reading: MachineMeterReading, localDate: Date, dates: [Date])? {
        guard let reading, let (target, _, _) = checked(id),
              let host = LiveMachineTarget.resolve(id, in: app),
              host.welcome.utf8.elementsEqual(target.welcome.utf8) else { return nil }
        let dates = reading.schedule(from: now, offset: target.clockOffset)
        guard !dates.isEmpty else { return nil }
        return (reading, reading.at.addingTimeInterval(-target.clockOffset), dates)
    }

    func powerReport(for id: String) -> MachineFacts? {
        guard case .report(let facts) = details, let (target, _, _) = checked(id),
              let model = source?.owner, !model.showingProjects, !model.needsYou.windowHidden,
              !model.needsYou.cover.covered, model.owner?.chief.isOn == false,
              let board = model.owner?.dashboard, board.canOpenWindow, board.allowsPresentationAction,
              board.presentationWindow != nil, !board.view.isHiddenOrHasHiddenAncestor,
              let host = LiveMachineTarget.resolve(id, in: app),
              host.welcome.utf8.elementsEqual(target.welcome.utf8) else { return nil }
        return facts
    }

    func detailsState(for id: String) -> Details {
        state(for: id) == .unavailable ? .unavailable : details
    }

    struct AppsVisit: Hashable {
        let id: String
        let name: String
        let details: UUID
        let placement: UUID
    }

    func appsVisit(for id: String) -> AppsVisit? {
        guard let source, let app, let board = source.owner?.owner?.dashboard,
              let (host, _, _) = checked(id), host.system == "macos", BastionID.isValid(host.welcome),
              details != .unsupported, details != .unavailable,
              let choice = DashboardWorkspaceChoice(id, preference: WorkspaceMachineDefault(app), source: source),
              choice.currentApp(in: source) === app else { return nil }
        let name = host.record.name
        guard TailnetApps.safeName(name), name.utf8.elementsEqual(choice.label.utf8),
              name != id, name != host.record.deviceID else { return nil }
        return AppsVisit(id: id, name: name, details: detailsVisit, placement: board.placement)
    }

    func connectedApps(_ shown: AppsVisit) async throws -> TailnetApps {
        guard !Task.isCancelled, appsVisit(for: shown.id) == shown,
              let (host, generation, connection) = checked(shown.id) else { throw CancellationError() }
        let report = try await connection.tailnetApps(generation: generation, expectedHostID: host.welcome)
        guard await connection.chatActionGeneration == generation, !Task.isCancelled,
              appsVisit(for: shown.id) == shown else { throw CancellationError() }
        return report
    }

    func readDetails(_ id: String, visit ticket: UUID) {
        guard ticket == detailsVisit, detailsRequest == nil,
              let (target, generation, connection) = checked(id) else { return }
        switch details {
        case .closed, .report, .failed: break
        default: return
        }
        let action = UUID()
        detailsVisit = action
        details = .reading
        detailsRequest = Task { [weak self] in
            guard let self, !Task.isCancelled, action == detailsVisit else { return }
            defer {
                if action == detailsVisit {
                    detailsRequest = nil
                    detailsVisit = UUID()
                }
            }
            guard live() == target, uncovered else {
                details = .closed
                return
            }
            let result: Details
            do {
                result = .report(try await connection.machineFacts(generation: generation, expectedHostID: target.welcome))
            } catch {
                switch (error as? CommandError)?.code {
                case .invalidArgument, .unspecified, .badFrame:
                    result = .failed("Update Bastion on this Mac to check its details.")
                case .failedPrecondition:
                    result = .failed("This Mac couldn’t report hardware or power details.")
                default:
                    result = .failed("Couldn’t read Mac details. Check the connection and try again.")
                }
            }
            let active = await connection.chatActionGeneration
            guard !Task.isCancelled, action == detailsVisit else { return }
            let current = live()
            guard current == target, active == generation else { return prepare(current) }
            details = uncovered ? result : .closed
        }
    }
}

struct DashboardMachineLoadPanel: View {
    let hostID: String
    let name: String
    let look: DashboardLook
    @ObservedObject var load: DashboardMachineLoad

    var body: some View {
        let state = load.state(for: hostID)
        let visit = load.visit
        let enabled = state != .unavailable && state != .unsupported
        let title = state.expanded ? "Close history" : "Load history"
        VStack(alignment: .leading, spacing: DashboardMachinesMetrics.cardGap) {
            HStack {
                DashboardSmallButton(title: title, look: look) {
                    if state.expanded { load.close(visit) } else { load.read(hostID, visit: visit) }
                }
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.6)
                .accessibilityLabel("\(title) for \(name)")
                .accessibilityIdentifier("dashboard.machines.load")
                if state.expanded {
                    DashboardSmallButton(title: "Refresh", look: look) { load.read(hostID, visit: visit) }
                        .disabled(state == .reading)
                        .accessibilityLabel("Refresh load history for \(name)")
                        .accessibilityIdentifier("dashboard.machines.load.refresh")
                }
            }
            if state.expanded {
                Text("Load history for \(name)")
                    .font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong)
                    .accessibilityAddTraits(.isHeader)
            }
            switch state {
            case .unavailable: note("Connect to a verified machine to read its load history.")
            case .unsupported: note("Update Bastion on this machine to read load history.")
            case .closed: note("The first read starts sampling on \(name). Samples stay in memory until its engine stops.")
            case .reading: note("Reading load history…")
            case .failed(let reason): note(reason)
            case .report(let series):
                MachineLoadChart(series: series, processor: look.accent, memory: look.amber)
                    .foregroundStyle(look.ink)
            }
        }
        .padding(DashboardMachinesMetrics.pad)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCard(look)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(look.ui(DashboardMetrics.smallFont))
            .foregroundStyle(look.soft)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("dashboard.machines.load.status")
    }
}

extension DashboardMachineLoadPanel {
    init(machine: DashboardMachine, look: DashboardLook, load: DashboardMachineLoad) {
        self.init(hostID: machine.id, name: machine.name, look: look, load: load)
    }
}
