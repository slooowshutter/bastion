import BastionKit
import SwiftUI

/// A registration belongs to one Mac. A connected bridge means an active
/// subscription, which says nothing about the screen the phone is showing.
@MainActor
struct DashboardMachinePhones: Equatable {
    struct Row: Equatable {
        fileprivate let host: String
        fileprivate let device: String
        fileprivate let paired: UInt64
        fileprivate let seen: UInt64
        let mac: String
        let name: String
        let connected: Bool
        var description: String {
            "\(name) · \(mac) · \(connected ? "Bridge connected" : "Bridge disconnected")"
        }
    }

    private let macs: [WorkspaceMachineDefault.Machine]
    let rows: [Row]

    private static func safe(_ name: String) -> Bool {
        !name.isEmpty && name.trimmingCharacters(in: .whitespacesAndNewlines) == name &&
            !ToolCallText.sensitive(name) && !BastionID.isValid(name) &&
            DeviceRequests.escaped(name).utf8.elementsEqual(name.utf8)
    }

    init(in source: DashboardMachinesSource, preference: WorkspaceMachineDefault? = nil) {
        guard let app = source.app else {
            macs = []
            rows = []
            return
        }
        let current = preference ?? WorkspaceMachineDefault(app)
        let available = app.order.compactMap { id -> WorkspaceMachineDefault.Machine? in
            guard let machine = current.machine(for: id), app.hosts[id]?.welcomeOS == "macos",
                  DashboardWorkspaceChoice.verified(machine, in: source) else { return nil }
            return machine
        }
        macs = available
        rows = available.flatMap { machine -> [Row] in
            let record = machine.target.record
            guard Self.named(record, among: available), let phones = app.hosts[record.id]?.tools.phones else { return [] }
            return phones.compactMap { phone in
                guard BastionID.isValid(phone.deviceID), phone.pairedMs > 0,
                      Self.safe(phone.name), phone.name.count <= Limits.phoneNameMax,
                      phone.name != record.id, phone.name != record.deviceID,
                      phones.count(where: { $0.deviceID == phone.deviceID || $0.name.lowercased() == phone.name.lowercased() }) == 1
                else { return nil }
                return Row(host: record.id, device: phone.deviceID, paired: phone.pairedMs, seen: phone.seenMs,
                           mac: record.name, name: phone.name, connected: phone.connected)
            }
        }
    }

    private static func named(_ record: HostRecord, among macs: [WorkspaceMachineDefault.Machine]) -> Bool {
        safe(record.name) && record.name != record.id && record.name != record.deviceID &&
            macs.count(where: { $0.target.record.name.lowercased() == record.name.lowercased() }) == 1
    }

    func summary(_ machines: [DashboardMachine], preferred: String?) -> String? {
        let active = machines.filter { item in macs.contains { $0.target.record.id == item.id } }
        guard !active.isEmpty, active.count == macs.count else { return nil }
        let agents = active.reduce(0) { $0 + $1.atWork }
        var text = "\(DashboardMachinesWords.count(active.count, "Mac")) connected · \(DashboardMachinesWords.count(agents, "agent")) at work"
        if let record = macs.first(where: { $0.target.record.id == preferred })?.target.record, Self.named(record, among: macs) {
            text += " · Preferred for new workspaces: \(record.name)"
        }
        return text
    }

    func destination(_ row: Row, from choice: DashboardWorkspaceChoice, in source: DashboardMachinesSource, visit: UUID) -> String? {
        guard visit == source.phoneVisit, choice.currentApp(in: source) != nil,
              rows.contains(row), self == Self(in: source) else { return nil }
        return row.host
    }
}

struct DashboardPhoneBridges: View {
    let phones: DashboardMachinePhones
    let source: DashboardMachinesSource
    let visit: UUID
    let choice: DashboardWorkspaceChoice?
    let look: DashboardLook
    let select: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
            Text("Phone Bridge registrations").font(look.ui(DashboardMetrics.bodyFont, .medium))
                .foregroundStyle(look.strong).accessibilityAddTraits(.isHeader)
            ForEach(Array(phones.rows.enumerated()), id: \.offset) { index, row in
                HStack {
                    Text(verbatim: row.description)
                        .font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("dashboard.machines.phone.\(index)")
                    Spacer(minLength: 0)
                    if let choice, row.host != choice.record.id {
                        DashboardSmallButton(title: "Show Mac", look: look) {
                            if let id = phones.destination(row, from: choice, in: source, visit: visit) { select(id) }
                        }
                        .fixedSize()
                        .accessibilityLabel(Text(verbatim: "Show \(row.mac) for \(row.name)"))
                        .accessibilityIdentifier("dashboard.machines.phone.show.\(index)")
                    }
                }
            }
        }
        .padding(DashboardMachinesMetrics.pad)
        .dashboardCard(look)
    }
}
