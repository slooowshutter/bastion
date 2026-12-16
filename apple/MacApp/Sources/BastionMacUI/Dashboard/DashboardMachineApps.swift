import BastionKit
import SwiftUI

/// One snapshot for an explicit tap in this Mac's details. The host reports
/// connections over Tailscale, not which screen anyone has open.
struct DashboardMachineApps: View {
    let visit: DashboardMachineLoad.AppsVisit
    let look: DashboardLook
    @ObservedObject var load: DashboardMachineLoad

    private struct Snapshot: Equatable {
        let apps: TailnetApps
        let checked: Date
    }
    @State private var state: DashboardMachineLoad.Reading<Snapshot> = .closed
    @State private var request: UUID?

    var body: some View {
        let pending = request
        let title = switch state {
        case .reading: "Checking connected apps…"
        case .report: "Refresh connected apps"
        case .failed: "Retry connected apps"
        default: "Check connected apps"
        }
        VStack(alignment: .leading, spacing: DashboardMachinesMetrics.cardGap) {
            DashboardSmallButton(title: title, look: look) {
                guard request == nil, load.appsVisit(for: visit.id) == visit else { return }
                state = .reading
                request = UUID()
            }
            .disabled(pending != nil)
            .opacity(pending == nil ? 1 : 0.6)
            .accessibilityLabel(Text(verbatim: "\(title) on \(visit.name) over Tailscale"))
            .accessibilityIdentifier("dashboard.machines.apps")
            switch state {
            case .report(let snapshot):
                let stamp = snapshot.checked.formatted(date: .abbreviated, time: .shortened)
                Text(verbatim: "\(visit.name) · Tailscale · Checked \(stamp) local time")
                    .accessibilityIdentifier("dashboard.machines.apps.time")
                if snapshot.apps.names.isEmpty {
                    Text("No apps reported over Tailscale.")
                        .accessibilityIdentifier("dashboard.machines.apps.empty")
                } else {
                    Text(verbatim: snapshot.apps.names.joined(separator: "\n"))
                        .foregroundStyle(look.ink)
                        .accessibilityIdentifier("dashboard.machines.apps.names")
                }
            case .failed(let reason):
                Text(verbatim: reason).foregroundStyle(look.amber)
                    .accessibilityIdentifier("dashboard.machines.apps.error")
            default:
                Text("Bastion apps connected over Tailscale.")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .task(id: pending) {
            guard let pending, request == pending else { return }
            let result: DashboardMachineLoad.Reading<Snapshot>
            do {
                result = .report(Snapshot(apps: try await load.connectedApps(visit), checked: Date()))
            } catch is CancellationError {
                result = .closed
            } catch {
                result = .failed("Couldn’t verify connected apps over Tailscale.")
            }
            guard !Task.isCancelled, request == pending else { return }
            request = nil
            state = load.appsVisit(for: visit.id) == visit ? result : .closed
        }
        .onDisappear {
            request = nil
            state = .closed
        }
    }
}
