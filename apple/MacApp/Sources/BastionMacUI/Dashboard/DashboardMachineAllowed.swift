import AppKit
import BastionKit
import SwiftUI

/// The requesting host never owns or reads this Mac's list. The same display
/// collision as in the command bar also hides a duplicate grant with a new date.
@MainActor
struct DashboardAllowedCommands {
    let rows: [LocalCommand]
    let count: Int
    let disabled: String?

    init?(_ app: AppModel, for record: HostRecord) {
        guard !record.isLocal, app.hosts[record.id]?.record == record,
              let hosts = app.alwaysAllow, let commands = LocalCommand.read(app) else { return nil }
        let matches = hosts.filter { $0.hostID.utf8.elementsEqual(record.id.utf8) }
        guard matches.count == 1, let host = matches.first else { return nil }
        let displays = Dictionary(grouping: commands, by: \.display)
        count = host.entries.count
        rows = commands.filter { item in
            guard item.entry.hostRecord.utf8.elementsEqual(record.id.utf8), let display = item.display,
                  !item.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return displays[display]?.count == 1
        }
        if !host.enabled {
            disabled = "The device tool is off for this machine. Saved commands stay inactive."
        } else if !host.allowAlways {
            disabled = "Always is off for this machine. Saved commands need approval."
        } else {
            disabled = nil
        }
    }

    static func remove(_ row: LocalCommand, for choice: DashboardWorkspaceChoice, in source: DashboardMachinesSource) -> Bool {
        guard let app = choice.currentApp(in: source), let display = row.display,
              let current = Self(app, for: choice.record),
              let command = current.rows.first(where: { $0.display == display && $0.matches(row) }),
              app.removeAllowed(command.entry) == nil, let remaining = LocalCommand.read(app) else { return false }
        return !remaining.contains { $0.sameRequest(command) }
    }
}

struct DashboardMachineAllowed: View {
    let choice: DashboardWorkspaceChoice
    let source: DashboardMachinesSource
    @ObservedObject var feed: ApprovalsFeed
    let look: DashboardLook
    @State private var list: DashboardAllowedCommands?
    @State private var message: String?
    @State private var revision = UUID()

    // Masking the full list on every latency sample would delay card updates.
    private func refresh() {
        list = feed.app.flatMap { DashboardAllowedCommands($0, for: choice.record) }
        revision = UUID()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DashboardMachinesMetrics.cardGap) {
            HStack {
                Text("Always allowed").font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let list, list.count > 0 { note(DashboardMachinesWords.count(list.count, "command")) }
            }
            note("This Mac stores approvals for agents on \(DeviceRequests.escaped(ToolCallText.safe(choice.record.name))) to run commands here.")
            if let list {
                if let disabled = list.disabled { note(disabled) }
                if list.count == 0 { note("No commands are saved for this machine.") }
                ForEach(Array(list.rows.enumerated()), id: \.offset) { index, row in
                    command(row, index: index)
                }
                .id(revision)
                if list.count > list.rows.count { note("Sensitive or similar commands are hidden. Review them in Settings → Approvals.") }
            } else {
                note("The allow list couldn’t be read on this Mac.")
            }
            if let message {
                note(message).accessibilityLabel(Text(verbatim: message)).accessibilityIdentifier("dashboard.machines.allowed.result")
            }
        }
        .padding(DashboardMachinesMetrics.pad)
        .dashboardCard(look)
        .onAppear {
            feed.appeared()
            refresh()
        }
        .onDisappear { feed.disappeared() }
        .onChange(of: feed.hosts) { refresh() }
    }

    private func command(_ row: LocalCommand, index: Int) -> some View {
        let folder = ApprovalsPageRows.folder(row.entry.cwd)
        let since = Date(timeIntervalSince1970: TimeInterval(row.entry.addedMs) / 1000)
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: row.label).font(look.mono(DashboardMetrics.bodyFont)).foregroundStyle(look.ink)
                    .fixedSize(horizontal: false, vertical: true)
                note("In \(folder), since \(since.formatted(date: .abbreviated, time: .omitted))")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            DashboardSmallButton(title: "Remove", look: look) { [revision] in
                guard revision == self.revision, choice.currentApp(in: source) != nil else { return }
                let removed = DashboardAllowedCommands.remove(row, for: choice, in: source)
                let result = removed ? "Removed from this Mac’s Always list." : "Couldn’t remove this entry. Check Settings → Approvals."
                message = result
                if let model = source.owner, let board = model.owner?.dashboard {
                    model.announcements.announce(result, board.view)
                }
            }
            .fixedSize()
            .accessibilityLabel(Text(verbatim: "Remove \(row.label) in \(folder) from this Mac’s Always list"))
            .accessibilityIdentifier("dashboard.machines.allowed.remove.\(index)")
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft)
            .fixedSize(horizontal: false, vertical: true)
    }
}
