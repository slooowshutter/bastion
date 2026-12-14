import AppKit
import BastionKit
import SwiftUI

/// A visit can outlive a reconnect or a trip to another page. The old
/// chart, including its paging controls, belongs only to its original visit.
@MainActor
final class DashboardMachineLoad: ObservableObject {
    enum Phase: Equatable {
        case unavailable, unsupported, closed, reading, report(MachineLoadSeries), failed(String)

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
        let epoch: UInt32
        let connection: ObjectIdentifier
        let dashboard: ObjectIdentifier
        let appGeneration: Int
        let forward: Int
        let home: Bool
    }

    private weak var source: DashboardMachinesSource?
    private var selected: String?
    private var target: Target?
    private var generation: Int?
    private var request: Task<Void, Never>?
    private(set) var visit = UUID()
    @Published private(set) var phase: Phase = .unavailable

    func show(_ id: String?, from source: DashboardMachinesSource) {
        guard source.load === self else { return }
        self.source = source
        selected = id
        refresh()
    }

    private func live() -> Target? {
        guard let selected, let source, let host = source.verifiedHost(selected),
              let epoch = host.state.epoch, !host.welcomeHostID.isEmpty, !host.welcomeHostID.contains(where: \.isWhitespace),
              let controller = (source.app?.host as? DockAppHost)?.controller,
              let dashboard = controller.dashboard, dashboard.model === source.owner,
              dashboard.isInHome || dashboard.isInFront else { return nil }
        return Target(record: host.record, welcome: host.welcomeHostID, epoch: epoch,
                      connection: ObjectIdentifier(host.connection), dashboard: ObjectIdentifier(dashboard),
                      appGeneration: dashboard.model.appGeneration, forward: dashboard.model.forward, home: dashboard.isInHome)
    }

    private var uncovered: Bool {
        guard let app = source?.app, let controller = (app.host as? DockAppHost)?.controller,
              controller.window != nil else { return false }
        return !app.anySheetOpen() && !controller.root.hasSheet && !controller.palette.isOpen &&
            controller.window?.attachedSheet == nil && NSApp.modalWindow == nil &&
            controller.dock.draggedPanel == nil && controller.dock.renaming == nil
    }

    /// Check readiness locally. Sampling must never start on a page visit.
    func refresh() {
        let next = live()
        guard target != next else { return }
        request?.cancel()
        request = nil
        target = next
        generation = nil
        visit = UUID()
        phase = .unavailable
        guard let next, let connection = source?.app?.hosts[next.record.id]?.connection else { return }
        let ticket = visit
        request = Task { [weak self] in
            let version = await connection.connectionVersion
            let current = await connection.chatActionGeneration
            guard let self, !Task.isCancelled, ticket == visit, live() == next else { return }
            request = nil
            guard let current else { return }
            generation = current
            phase = version == Limits.protocolVersion ? .closed : .unsupported
        }
    }

    func close(_ ticket: UUID) {
        guard ticket == visit, phase.expanded else { return }
        request?.cancel()
        request = nil
        visit = UUID()
        phase = .closed
    }

    func read(_ id: String, visit ticket: UUID) {
        guard ticket == visit, request == nil, let generation, let target,
              target.record.id.utf8.elementsEqual(id.utf8), live() == target, uncovered,
              let connection = source?.app?.hosts[id]?.connection else { return }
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
            guard live() == target, active == generation, uncovered else {
                close(action)
                self.target = nil
                refresh()
                return
            }
            request = nil
            visit = UUID()
            phase = result
        }
    }

    func state(for id: String) -> Phase {
        guard selected?.utf8.elementsEqual(id.utf8) == true, target != nil, live() == target else { return .unavailable }
        return phase
    }
}

struct DashboardMachineLoadPanel: View {
    let machine: DashboardMachine
    let look: DashboardLook
    @ObservedObject var load: DashboardMachineLoad

    var body: some View {
        let state = load.state(for: machine.id)
        let visit = load.visit
        let enabled = state != .unavailable && state != .unsupported
        let title = state.expanded ? "Close history" : "Load history"
        VStack(alignment: .leading, spacing: DashboardMachinesMetrics.cardGap) {
            HStack {
                DashboardSmallButton(title: title, look: look) {
                    if state.expanded { load.close(visit) } else { load.read(machine.id, visit: visit) }
                }
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.6)
                .accessibilityLabel("\(title) for \(machine.name)")
                .accessibilityIdentifier("dashboard.machines.load")
                if state.expanded {
                    DashboardSmallButton(title: "Refresh", look: look) { load.read(machine.id, visit: visit) }
                        .disabled(state == .reading)
                        .accessibilityLabel("Refresh load history for \(machine.name)")
                        .accessibilityIdentifier("dashboard.machines.load.refresh")
                }
            }
            if state.expanded {
                Text("Load history for \(machine.name)")
                    .font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong)
                    .accessibilityAddTraits(.isHeader)
            }
            switch state {
            case .unavailable: note("Connect to a verified machine to read its load history.")
            case .unsupported: note("Update Bastion on this machine to read load history.")
            case .closed: note("The first read starts sampling on \(machine.name). Samples stay in memory until its engine stops.")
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
