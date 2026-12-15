import BastionKit
import SwiftUI

extension EnvironmentValues {
    @Entry var phoneMachineAgents: PhoneMachineAgents?
}

@MainActor struct PhoneMachineAgents {
    let controls: PhoneAgentControls
    let approval: PhoneAgentApproval.Route
    let open: @MainActor (PhoneDrawerRow, String) -> Bool
}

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

    struct Activity: Identifiable, Equatable {
        let id: String
        let title: String
        let agent: String
        let state: PhoneAgentState
        let target: PhoneAgentDetails.Target?

        var line: String { agent + " · " + state.spoken }
    }

    // Inspection compares Activity across updates. A label or clock change must not retire it.
    typealias Reading = (model: String?, turnStarted: Date?)
    let readings: [PhoneAgentDetails.Target: Reading]
    let name: String
    let recordID: String
    let activity: [Activity]
    let terminals: [Terminal]
    let storage: String?
    let home: PhoneHomeValues
    var inspect: (@MainActor (Activity) -> Void)?
    var artifacts: (@MainActor () -> Void)?

    init?(_ mac: PhoneMachineRow, selection: Selection, store: PhoneMachineHealth, controls: PhoneAgentControls? = nil) {
        guard let live = store.detailsLink(mac), selection.link == live.id,
              mac.machine == selection.machine, mac.address == selection.address else { return nil }
        name = mac.machine.name
        recordID = mac.id
        terminals = Terminal.running(on: live)
        // Working turns and approvals come from the selected host, independent of local read history.
        let rows = PhoneRoot.drawerRows(hosts: [live.host], facts: [:], now: store.clock())
        let available = Set(live.host.work.workspaces.filter {
            $0.archivedMs == 0 && $0.movedMs == 0 && $0.moveID.isEmpty && $0.movedToHostID.isEmpty
        }.map(\.workspaceID))
        var scoped = PhoneHomeValues.of(rows: rows.filter { available.contains($0.workspace.id) }, needsYou: mac.needsYou, machines: [mac])
        scoped.projects = PhoneRoot.dashboardProjects([live.host])
        scoped.organizations = PhoneHomeOrganizations([live.host], rows: rows)
        home = scoped
        let agents = controls?.details(in: scoped)
        let models = agents.flatMap { controls?.treeModels(in: scoped, details: $0) } ?? [:]
        var readings: [PhoneAgentDetails.Target: Reading] = [:]
        activity = rows.flatMap { row -> [Activity] in
            guard row.menu?.ready == true else { return [] }
            let candidates = agents?.agents(row) ?? []
            return row.chats.compactMap { chat in
                guard chat.state == .working || chat.state == .needsYou,
                      PhoneRoot.canOpenAgent(row, chatID: chat.id, in: [live.host]) else { return nil }
                let space = row.workspace.name
                let title = space == chat.title ? space : space + " · " + chat.title
                let agent = candidates.first {
                    $0.chat.id.utf8.elementsEqual(chat.id.utf8) && $0.chat.state == chat.state
                        && $0.target.connection == live.id.source.connection && $0.target.generation == live.id.source.generation
                        && $0.target.epoch == live.id.epoch && $0.target.pairing.utf8.elementsEqual(live.id.source.hostID.utf8)
                }
                if let agent {
                    let model = models[agent.id].flatMap { $0 == "Unavailable" ? nil : $0 }
                    let start = chat.state == .working && agent.isWorking ? agent.turnStarted : nil
                    if model != nil || start != nil { readings[agent.target] = (model, start) }
                }
                return Activity(id: chat.id, title: title, agent: chat.agent, state: chat.state, target: agent?.target)
            }
        }
        self.readings = readings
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
                let id = "machines.details.\(recordID).chat.\(item.id)"
                if item.target != nil, let inspect {
                    Button { inspect(item) } label: {
                        HStack {
                            line(item)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").foregroundStyle(C.accent).accessibilityHidden(true)
                        }
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityHint("Shows this agent’s details")
                    .accessibilityIdentifier(id)
                } else {
                    line(item).accessibilityIdentifier(id)
                }
            }
            ForEach(terminals) { terminal in
                Label {
                    Text(verbatim: terminal.line).foregroundStyle(C.body)
                } icon: {
                    Image(systemName: "terminal").foregroundStyle(C.soft)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: terminal.line))
                .accessibilityIdentifier("machines.details.\(recordID).terminal.\(terminal.id)")
            }
            if let artifacts {
                Button(action: artifacts) {
                    HStack {
                        Label("Artifacts", systemImage: "doc.richtext")
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .foregroundStyle(C.accent)
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel(Text(verbatim: "Artifacts on " + name))
                .accessibilityHint("Browse saved copies and archived pages")
                .accessibilityIdentifier("machines.details.\(recordID).artifacts")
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

    @ViewBuilder private func line(_ item: Activity) -> some View {
        let reading = item.target.flatMap { readings[$0] }
        let content = HStack(alignment: .firstTextBaseline, spacing: W.machineGap) {
            AgentMark.machine(item.id)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
            VStack(alignment: .leading, spacing: W.rowLineGap) {
                Text(verbatim: item.title).foregroundStyle(C.body)
                HStack(spacing: W.machineGap) {
                    PhoneDot(color: item.state.color, size: W.machineDot)
                        .accessibilityHidden(true)
                    Text(verbatim: item.line).foregroundStyle(C.soft)
                }
                if let model = reading?.model {
                    Text(verbatim: "Selected model · " + model).foregroundStyle(C.soft)
                }
                if let start = reading?.turnStarted {
                    PhoneAgentElapsed(start: start).foregroundStyle(C.soft)
                }
            }
        }
        if reading != nil {
            content.accessibilityElement(children: .combine)
        } else {
            content.accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: item.title + ", " + item.line))
        }
    }
}
