import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias D = PhoneTheme.Drawer
private typealias M = PhoneTheme.Metric

struct PhoneRailHome: View {
    /// An action captured by an earlier panel cannot act on a reopened chat or a replaced Mac.
    struct Visit: Equatable {
        let id = UUID()
        private let project: PhoneRailProject.ID
        private let place: PhoneDrawerPlace
        private let generation: Int?
        let scope: PhoneRailProject.ID
        private let scopeGeneration: Int?

        @MainActor init(_ origin: PhoneRailProject, place: PhoneDrawerPlace, model: PhoneModel, selected: PhoneRailProject? = nil) {
            project = origin.id
            self.place = place
            generation = model.modelListsConnection[origin.id.record]
            scope = selected?.id ?? origin.id
            scopeGeneration = model.modelListsConnection[scope.record]
        }

        @MainActor func current(_ origin: PhoneRailProject, place: PhoneDrawerPlace, model: PhoneModel) -> Bool {
            origin.selected && origin.id == project && self.place == place
                && model.modelListsConnection[project.record] == generation && origin.current(model)
                && model.modelListsConnection[scope.record] == scopeGeneration
        }
    }

    struct MergeCheck {
        let model: PhoneModel
        let visit: Visit
        let active: @MainActor () -> Bool

        @MainActor func allows(_ project: PhoneProject, in model: PhoneModel) -> Bool {
            self.model === model && visit.scope.record.utf8.elementsEqual(project.recordID.utf8)
                && visit.scope.project.utf8.elementsEqual(project.projectID.utf8) && active()
        }
    }

    let values: PhoneHomeValues
    let details: PhoneAgentDetails
    var usage: PhoneDrawerUsage?
    var meter: PhoneUsageLoader?
    var spending: [String: PhoneToday.Spend] = [:]
    var merges: MergeCheck?
    let pick: @MainActor (PhoneRail.Pick) -> Void
    @Environment(\.timeZone) private var zone
    @Environment(\.phoneDrawerVisible) private var visible
    @Environment(\.scenePhase) private var phase

    var working: [PhoneAgentDetails.Agent] {
        let rows = Dictionary(grouping: values.rows, by: \.id)
        let machines = Dictionary(grouping: values.machines, by: \.id)
        return values.machines.flatMap { mac -> [PhoneAgentDetails.Agent] in
            guard mac.link == .connected, machines[mac.id]?.count == 1, values.syncedRecordIDs?.contains(mac.id) == true
            else { return [] }
            return (details.working[mac.id] ?? []).filter { agent in
                let target = agent.target
                let key = PhoneGitKey(recordID: mac.id, workspaceID: agent.id.workspaceID)
                guard agent.id.recordID.utf8.elementsEqual(mac.id.utf8), agent.chat.state == .working,
                      agent.approvals == 0, rows[agent.row.id] == [agent.row],
                      let source = details.activeWorkspaces[key]?.source else { return false }
                return source.hostID == target.pairing && source.connection == target.connection
                    && source.generation == target.generation && source.epoch == target.epoch
            }
        }
    }

    func status(_ machine: PhoneMachineRow) -> String {
        guard machine.link == .connected else { return machine.stateWord }
        guard values.syncedRecordIDs?.contains(machine.id) == true else { return "Updating…" }
        let rows = values.rows.filter { $0.recordID == machine.id }
        let count = rows.reduce(0) { $0 + details.agents($1).count }
        guard count == rows.reduce(0, { $0 + $1.chats.count }) else { return machine.stateWord }
        return count == 1 ? "1 agent" : "\(count) agents"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: D.rowInset) {
                Button { pick(.reveal) } label: {
                    Image(systemName: "chevron.left")
                        .foregroundStyle(C.soft)
                        .frame(width: M.tap, height: M.tap)
                        .contentShape(Rectangle())
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Back to project rail")
                .accessibilityIdentifier("rail.back")
                heading("Home")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: D.placeGap) {
                    VStack(alignment: .leading, spacing: D.rowInset) {
                        Button { pick(.dashboard) } label: {
                            HStack {
                                Text("Dashboard").phoneFont(D.nameSize, .medium)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").phoneFont(D.chevron)
                            }
                            .foregroundStyle(C.accent)
                            .frame(maxWidth: .infinity, minHeight: M.tap)
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Open Dashboard")
                        .accessibilityIdentifier("rail.home.dashboard")
                        readings
                        if visible, phase == .active, let merges {
                            TimelineView(.explicit([captured] + [midnight].compactMap { $0 })) { time in
                                PhoneProjectMergesMenu(home: values, model: merges.model, now: time.date, rail: merges)
                            }
                            .id(merges.visit.id)
                        }
                    }
                    .padding(.horizontal, D.placeGap)
                    .padding(.bottom, D.placeGap)
                    .background(C.surface, in: RoundedRectangle(cornerRadius: D.rowRadius))
                    heading("Ready to ship")
                    let ready = values.ship
                    if ready.isEmpty { note("Nothing ready to ship") }
                    ForEach(ready) { row in
                        if let stage = row.stage, let word = PhoneStageChip.word(stage) {
                            entry(row, name: row.workspace.name) {
                                StageChipView(chip: .init(word: word, tone: stage == .readyToMerge ? .ready : .plain))
                            }
                            .accessibilityLabel(Text(verbatim: "\(row.workspace.name), \(word)"))
                            .accessibilityIdentifier("rail.home.ready.\(row.id)")
                        }
                    }
                    heading("Working now")
                    let agents = working
                    if agents.isEmpty { note("No agents working on connected Macs") }
                    ForEach(agents) { agent in
                        let workspace = agent.row.workspace.name
                        let location = workspace == agent.chat.title ? agent.machine : "\(workspace) · \(agent.machine)"
                        let status = "\(agent.chat.agent) · \(agent.state)"
                        let running = visible && phase == .active ? agent.turnStarted : nil
                        entry(agent.row, name: agent.chat.title) {
                            note(location)
                            note(status)
                            if let start = running {
                                PhoneAgentElapsed(start: start).phoneFont(D.detailSize).foregroundStyle(C.soft)
                            }
                        }
                        .accessibilityLabel(Text(verbatim: "\(agent.chat.title), \(location), \(status)"))
                        .accessibilityValue(running.map { Text("Current turn \(Text($0, style: .timer)) · Includes waits") } ?? Text(""))
                        .accessibilityIdentifier("rail.home.agent.\(agent.row.recordID).\(agent.chat.id)")
                    }
                    heading("Machines")
                    if values.machines.isEmpty { note("No paired Macs") }
                    ForEach(values.machines) { machine in machineRow(machine) }
                }
                .padding(.horizontal, D.placeGap)
                .padding(.bottom, D.sectionTop)
            }
        }
        .buttonStyle(PhonePlainStyle())
    }

    private func heading(_ title: String) -> some View {
        Text(verbatim: title).phoneFont(D.nameSize, .semibold).foregroundStyle(C.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).phoneFont(D.detailSize).foregroundStyle(C.soft)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func entry(_ row: PhoneDrawerRow, name: String, @ViewBuilder detail: () -> some View) -> some View {
        HStack(spacing: D.rowInset) {
            PhoneProjectBadge(face: row.face, size: D.project, state: row.workspace.state)
            VStack(alignment: .leading, spacing: D.sectionBottom) {
                Text(verbatim: name).phoneFont(D.chatSize, .medium).foregroundStyle(C.text).lineLimit(2)
                detail()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func machineRow(_ machine: PhoneMachineRow) -> some View {
        let detail = status(machine)
        return Button { pick(.machines) } label: {
            HStack(spacing: D.rowInset) {
                Circle().fill(machine.link == .connected ? machine.machine.color : machine.stateColor)
                    .frame(width: D.chatDot, height: D.chatDot)
                VStack(alignment: .leading, spacing: D.sectionBottom) {
                    Text(verbatim: machine.machine.name).phoneFont(D.chatSize, .medium).foregroundStyle(C.text)
                    note(detail)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").phoneFont(D.chevron).foregroundStyle(C.soft)
            }
            .frame(minHeight: M.tap)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(verbatim: "\(machine.machine.name), \(detail)"))
        .accessibilityHint("Opens Machines")
        .accessibilityIdentifier("rail.home.machine.\(machine.id)")
    }

    private var account: PhoneHomeUsageAccount? {
        guard let usage, let meter, meter.request == usage.request else { return nil }
        return usage.checkedAccount(meter.report)
    }

    private let captured = Date()

    private var midnight: Date? {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = zone
        return calendar.dateInterval(of: .day, for: captured)?.end
    }

    @ViewBuilder private var readings: some View {
        if let usage {
            let account = account
            let offset = usage.source.now.timeIntervalSince(captured)
            let resets = account?.windows.compactMap { $0.reset?.addingTimeInterval(-offset) } ?? []
            TimelineView(.explicit(([captured] + resets + [midnight].compactMap { $0 }).sorted())) { time in
                let now = time.date.addingTimeInterval(offset)
                if let account, account.organization != nil {
                    VStack(alignment: .leading, spacing: D.sectionBottom) {
                        if let project = usage.id.project, let mac = values.machines.first(where: { $0.id == project.record }) {
                            note("\(project.name) · \(mac.machine.name)")
                        }
                        note(account.title)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("rail.home.account")
                    ForEach(PhoneAccountWindow.allCases, id: \.rawValue) { window in
                        if let allowance = account.matchedAllowance(for: window.rawValue, now: now),
                           let limit = account.windows.first(where: { $0.id.name == window.rawValue }) {
                            PhoneHomeUsageMeter(limit: limit, now: now, scope: "rail.home." + window.rawValue, allowance: allowance)
                        } else {
                            note(window.title + " · Not reported")
                        }
                    }
                } else {
                    note("Usage unavailable")
                }
                if let line = spending[usage.id.recordID]?.line(on: usage.source, now: time.date, zone: zone) {
                    note(line).accessibilityIdentifier("rail.home.spend")
                }
            }
        } else {
            note("Usage unavailable")
        }
    }
}
