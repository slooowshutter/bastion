import AppKit
import SwiftUI

/// The settings window can be closed and reopened without rebuilding its content.
struct MachinesLoad: View {
    @ObservedObject var model: SettingsModel
    let feed: MachinesFeed
    let line: MachineEntry
    @StateObject private var load = DashboardMachineLoad()

    var body: some View {
        let look = DashboardLook(model.tokens)
        let indent = MachinesMetrics.glyphBox + MachinesMetrics.rowSpacing
        VStack(alignment: .leading, spacing: DashboardMachinesMetrics.cardGap) {
            let state = load.state(for: line.id)
            let details = load.detailsState(for: line.id)
            let supportsDetails = details != .unavailable && details != .unsupported
            let facts = DashboardMachineFactsPanel(hostID: line.id, name: line.name, look: look, load: load)
            if state == .closed {
                let ticket = load.visit
                let history = HStack(spacing: DashboardMachinesMetrics.cardGap) {
                    DashboardSmallButton(title: "Load history", look: look) {
                        load.read(line.id, visit: ticket)
                    }
                    .fixedSize()
                    .accessibilityLabel("Load history for \(line.name)")
                    .accessibilityIdentifier("dashboard.machines.load")
                    Text("Starts sampling until the engine stops.")
                        .font(look.ui(DashboardMetrics.smallFont))
                        .foregroundStyle(look.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DashboardMachinesMetrics.cardGap) {
                        history
                        if supportsDetails { facts.button }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: DashboardMachinesMetrics.cardGap) {
                        history
                        if supportsDetails { facts.button }
                    }
                }
                .padding(.leading, indent)
            } else if state.expanded && supportsDetails {
                facts.button.padding(.leading, indent)
            }
            if details.expanded && details != .reading {
                facts.result
                    .font(look.ui(DashboardMetrics.smallFont))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, indent)
            }
            if state.expanded {
                DashboardMachineMeters(hostID: line.id, name: line.name, look: look, load: load)
                DashboardMachineLoadPanel(hostID: line.id, name: line.name, look: look, load: load)
                    .padding(.bottom, SettingsMetrics.rowPadding)
            }
        }
        .onAppear { watch(true) }
        .onDisappear { watch(false) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if belongsToPage(note) { watch(false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if belongsToPage(note) { watch(true) }
        }
    }

    private func belongsToPage(_ note: Notification) -> Bool {
        guard let window = note.object as? NSWindow else { return false }
        return (window.windowController as? SettingsWindowController)?.model === model
    }

    private func watch(_ active: Bool) {
        if active {
            feed.loadVisits.add(load)
        } else {
            feed.loadVisits.remove(load)
        }
        load.show(active ? line.id : nil, in: model)
    }
}
