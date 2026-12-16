import BastionKit
import SwiftUI

struct PhoneHomeRunning: View {
    private typealias C = PhoneTheme.Color
    private typealias H = PhoneTheme.Home

    struct Mac: Identifiable {
        let machine: PhoneMachineRow
        let source: PhoneMachineLink.ID
        let title: String
        let rows: [PhoneRunningServers.Workspace]

        var id: String { machine.id }
        // Two workspaces can report the same port. Another Mac's port is distinct.
        var ports: Int { Set(rows.lazy.flatMap(\.listeners).map(\.id)).count }
    }

    let machines: [PhoneMachineRow]
    let link: @MainActor (PhoneMachineRow) -> PhoneMachineLink?
    @Environment(\.scenePhase) private var phase
    @State private var expanded: [PhoneMachineLink.ID]?

    var groups: [Mac] {
        let records = Dictionary(grouping: machines, by: \.id)
        let names = machines.map { OrganizationAccounts.display($0.machine.name) ?? "Mac" }
        let titles = Dictionary(grouping: names, by: { $0.lowercased() })
        return machines.enumerated().compactMap { index, machine in
            guard records[machine.id]?.count == 1, let live = link(machine),
                  let rows = live.host.runningServers?.rows(on: live), !rows.isEmpty else { return nil }
            let name = names[index]
            let title = titles[name.lowercased()]?.count == 1 ? name : "\(name) · \(index + 1)"
            return Mac(machine: machine, source: live.id, title: title, rows: rows)
        }
    }

    var body: some View {
        let macs = phase == .active ? groups : []
        if !macs.isEmpty {
            let sources = macs.map(\.source)
            let open = expanded == sources
            let count = macs.reduce(0) { $0 + $1.ports }
            let summary = "\(count) listening \(count == 1 ? "port" : "ports") on \(macs.count) \(macs.count == 1 ? "Mac" : "Macs")"
            VStack(alignment: .leading, spacing: H.gap) {
                Button {
                    guard phase == .active, macs.allSatisfy({ link($0.machine)?.id == $0.source }) else {
                        expanded = nil
                        return
                    }
                    expanded = open ? nil : sources
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("Running").phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                            Text(verbatim: summary).phoneFont(H.detailSize).foregroundStyle(C.soft)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: open ? "chevron.up" : "chevron.down").foregroundStyle(C.accent)
                    }
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel(Text(verbatim: "Running, " + summary))
                .accessibilityValue(open ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("home.running")
                if open {
                    ForEach(macs) { mac in
                        Text(verbatim: mac.title).phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("home.running.mac." + mac.id)
                        ForEach(mac.rows) { workspace in
                            PhoneRunningPanel.card(workspace, on: mac.id)
                        }
                    }
                }
            }
            .padding(H.gap)
            .background(C.surface, in: RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous))
            .padding(.top, H.sectionTop)
            .onChange(of: sources) { expanded = nil }
            .onDisappear { expanded = nil }
        }
    }
}
