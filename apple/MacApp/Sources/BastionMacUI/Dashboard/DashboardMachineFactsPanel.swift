import BastionKit
import SwiftUI

struct DashboardMachineFactsPanel: View {
    let hostID: String
    let name: String
    let look: DashboardLook
    @ObservedObject var load: DashboardMachineLoad

    var body: some View {
        VStack(alignment: .leading, spacing: DashboardMachinesMetrics.cardGap) {
            button
            result
            if let visit = load.appsVisit(for: hostID), visit.name == name {
                DashboardMachineApps(visit: visit, look: look, load: load)
                    .id(visit)
            }
        }
        .font(look.ui(DashboardMetrics.smallFont))
        .foregroundStyle(look.soft)
        .fixedSize(horizontal: false, vertical: true)
    }

    var button: some View {
        let state = load.detailsState(for: hostID)
        let visit = load.detailsVisit
        let enabled = state != .unavailable && state != .unsupported && state != .reading
        let title: String = switch state {
        case .reading: "Checking Mac details…"
        case .report: "Refresh Mac details"
        case .failed: "Retry Mac details"
        default: "Check Mac details"
        }
        return DashboardSmallButton(title: title, look: look) { load.readDetails(hostID, visit: visit) }
            .disabled(!enabled)
            .focusable(enabled)
            .opacity(enabled ? 1 : 0.6)
            .accessibilityLabel("\(title) for \(name)")
            .accessibilityIdentifier("dashboard.machines.details")
    }

    @ViewBuilder var result: some View {
        switch load.detailsState(for: hostID) {
        case .unavailable:
            Text("Connect to a verified Mac to check its details.")
        case .unsupported:
            Text("Mac details need a Mac with a recent Bastion engine.")
        case .failed(let reason):
            Text(verbatim: reason).foregroundStyle(look.amber)
        case .report(let facts):
            DashboardMachineFactsReport(name: name, facts: facts, look: look)
        case .closed, .reading:
            EmptyView()
        }
    }
}

extension DashboardMachineFactsPanel {
    init(machine: DashboardMachine, look: DashboardLook, load: DashboardMachineLoad) {
        self.init(hostID: machine.id, name: machine.name, look: look, load: load)
    }
}

struct DashboardMachineFactsReport: View {
    let name: String
    let facts: MachineFacts
    let look: DashboardLook

    var body: some View {
        let measured = facts.measured.formatted(date: .abbreviated, time: .shortened)
        let system = [facts.system ?? "System version unknown", facts.engine.map { "Engine \($0)" }]
            .compactMap { $0 }.joined(separator: " · ")
        let symbol = switch facts.onBattery {
        case .some(true): "bolt.trianglebadge.exclamationmark"
        case .some(false): "powerplug"
        case nil: "questionmark.circle"
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: facts.hardware ?? "Hardware unknown")
                .font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong)
                .accessibilityIdentifier("dashboard.machines.details.hardware")
            Text(verbatim: system).foregroundStyle(look.ink)
                .accessibilityIdentifier("dashboard.machines.details.system")
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: symbol).accessibilityHidden(true)
                Text(verbatim: facts.power ?? "Power source unknown")
                    .accessibilityIdentifier("dashboard.machines.details.power")
            }
            .foregroundStyle(facts.onBattery == true ? look.amber : look.ink)
            Text(verbatim: "\(name) · Measured \(measured) local time")
                .accessibilityIdentifier("dashboard.machines.details.time")
        }
        .font(look.ui(DashboardMetrics.smallFont))
        .foregroundStyle(look.soft)
        .fixedSize(horizontal: false, vertical: true)
    }
}
