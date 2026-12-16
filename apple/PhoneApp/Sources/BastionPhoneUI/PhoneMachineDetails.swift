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
        // The same idle session can fail again while its inspector is open.
        let failure: BNChatTurnOutcome?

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
            let candidates = Dictionary(grouping: agents?.agents(row) ?? [], by: \.chat.id)
            func current(_ id: String) -> PhoneAgentDetails.Agent? {
                guard let matches = candidates[id], matches.count == 1, let agent = matches.first,
                      agent.chat.id.utf8.elementsEqual(id.utf8), agent.target.connection == live.id.source.connection,
                      agent.target.generation == live.id.source.generation, agent.target.epoch == live.id.epoch,
                      agent.target.pairing.utf8.elementsEqual(live.id.source.hostID.utf8) else { return nil }
                return agent
            }
            return row.chats.compactMap { chat in
                let state = chat.displayState
                guard state == .working || state == .needsYou || state == .failed,
                      PhoneRoot.canOpenAgent(row, chatID: chat.id, in: [live.host]) else { return nil }
                let space = row.workspace.name
                var title = space == chat.title ? space : space + " · " + chat.title
                var agent = current(chat.id)
                if agent?.chat.state != chat.state { agent = nil }
                if !chat.parentID.isEmpty {
                    if let parent = current(chat.parentID), parent.target.chat == agent?.target.parent {
                        title += " · Started by " + parent.chat.title
                    } else {
                        agent = nil
                    }
                }
                let failure = state == .failed ? chat.outcome : nil
                if state == .failed {
                    guard let agent, let failure, failure.status == .failed, agent.lastTurn == failure,
                          agent.target.start == nil, chat.failureSetAside != true else { return nil }
                }
                if let agent {
                    let model = models[agent.id].flatMap { $0 == "Unavailable" ? nil : $0 }
                    let start = state == .working && agent.isWorking ? agent.turnStarted : nil
                    if model != nil || start != nil { readings[agent.target] = (model, start) }
                }
                return Activity(id: chat.id, title: title, agent: chat.agent, state: state,
                                target: agent?.target, failure: failure)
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
                Text("No working, waiting or failed chats to show.")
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
