import BastionKit
import SwiftUI

/// A selection remembers the pairing, never a copy of the Mac's work or measurements.
struct PhoneMachineDetails: View {
    private typealias C = PhoneTheme.Color
    private typealias W = PhoneTheme.Workspaces

    struct Selection: Equatable {
        let link: PhoneMachineLink.ID
        let machine: PhoneMachine
        let address: String

        @MainActor init?(_ mac: PhoneMachineRow, store: PhoneMachineHealth) {
            guard let live = store.detailsLink(mac) else { return nil }
            link = live.id
            machine = mac.machine
            address = mac.address
        }
    }

    struct Activity: Identifiable {
        let id: String
        let title: String
        let agent: String
        let state: PhoneAgentState

        var line: String { agent + " · " + state.spoken }
    }

    let name: String
    let recordID: String
    let activity: [Activity]
    let storage: String?

    init?(_ mac: PhoneMachineRow, selection: Selection, store: PhoneMachineHealth) {
        guard let live = store.detailsLink(mac), selection.link == live.id,
              mac.machine == selection.machine, mac.address == selection.address else { return nil }
        name = mac.machine.name
        recordID = mac.id
        // Working turns and approvals come from the selected host, independent of local read history.
        let rows = PhoneRoot.drawerRows(hosts: [live.host], facts: [:], now: store.clock())
        activity = rows.flatMap { row -> [Activity] in
            guard row.menu?.ready == true else { return [] }
            return row.chats.compactMap { chat in
                guard chat.state == .working || chat.state == .needsYou,
                      PhoneRoot.canOpenAgent(row, chatID: chat.id, in: [live.host]) else { return nil }
                let space = row.workspace.name
                let title = space == chat.title ? space : space + " · " + chat.title
                return Activity(id: chat.id, title: title, agent: chat.agent, state: chat.state)
            }
        }
        if store.loadTarget(mac)?.link == live.id, let health = store.entry(mac.id).health {
            storage = Self.storage(health)
        } else {
            storage = nil
        }
    }

    static func storage(_ health: BNMachineHealth) -> String? {
        guard health.nowMs > 0, health.diskTotalBytes > 0, health.diskFreeBytes <= health.diskTotalBytes else { return nil }
        let total = MachineHealthWords.gigabytes(health.diskTotalBytes)
        let used = MachineHealthWords.gigabytes(health.diskTotalBytes - health.diskFreeBytes)
        let measured = Date(timeIntervalSince1970: Double(health.nowMs) / 1_000)
        return "Disk · \(used) of \(total) used\nMeasured \(measured.formatted(date: .abbreviated, time: .standard))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
            Text("Activity on \(name)")
                .phoneFont(W.nameSize, .medium)
                .foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("machines.details.\(recordID).title")
            if activity.isEmpty {
                Text("No working or waiting chats to show.")
                    .foregroundStyle(C.soft)
            }
            ForEach(activity) { item in
                HStack(alignment: .firstTextBaseline, spacing: W.machineGap) {
                    PhoneDot(color: item.state.color, size: W.machineDot)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
                    VStack(alignment: .leading, spacing: W.rowLineGap) {
                        Text(verbatim: item.title).foregroundStyle(C.body)
                        Text(verbatim: item.line).foregroundStyle(C.soft)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: item.title + ", " + item.line))
                .accessibilityIdentifier("machines.details.\(recordID).chat.\(item.id)")
            }
            if let storage {
                Text(verbatim: storage)
                    .foregroundStyle(C.soft)
                    .monospacedDigit()
                    .accessibilityIdentifier("machines.details.\(recordID).storage")
            }
        }
        .phoneFont(W.detailSize)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.vertical, W.rowVertical)
    }
}
