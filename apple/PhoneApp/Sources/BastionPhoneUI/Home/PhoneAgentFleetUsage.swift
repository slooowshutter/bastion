import BastionKit
import SwiftUI

/// Search can promote a child to depth zero. Only a matching real lead
/// authorizes reading its whole family, regardless of which rows are folded.
@MainActor struct PhoneAgentFleetSource {
    struct Family: Identifiable {
        let source: PhoneAgentBranchSource
        let request: PhoneAgentBranchSource.Request
        let project: PhoneHomeOrganizations.Repository
        let lead: PhoneAgentDetails.Agent
        let members: [PhoneAgentDetails.Agent]
        var id: String { request.query.rootID }
    }

    struct Machine: Identifiable {
        let target: PhoneMachineLink.ID
        let name: String
        let families: [Family]
        let query: AgentFleetReport.Request
        var id: String { target.source.recordID }
    }

    struct Request: Identifiable {
        let id = UUID()
        let scope: PhoneAgentInbox.Scope
        let matches: Set<PhoneAgentsTreeRow.ID>
        let zone: TimeZone
        let machines: [Machine]
        let incomplete: Bool
    }

    let home: PhoneHomeValues
    let filter: PhoneAgentsFilter
    let groups: [PhoneAgentsFilter.Group]
    let details: PhoneAgentDetails
    let controls: PhoneAgentControls
    let route: PhoneAgentApproval.Route
    let visible: @MainActor () -> Bool

    private func matches(_ groups: [PhoneAgentsFilter.Group]) -> Set<PhoneAgentsTreeRow.ID> {
        var ids = Set<PhoneAgentsTreeRow.ID>()
        for row in groups.flatMap(\.rows) {
            for chat in row.chats {
                ids.insert(.init(recordID: row.recordID, projectID: row.projectID, workspaceID: row.workspace.id, chatID: chat.id))
            }
        }
        return ids
    }

    /// The view can still have the previous set of rows while a new host event is being drawn.
    private func currentMatches() -> Set<PhoneAgentsTreeRow.ID> {
        let model = route.notifier.model
        let hosts = model.hosts
        var latest = home
        latest.rows = PhoneRoot.drawerRows(hosts: hosts, facts: model.chatFacts, now: Date())
        latest.projects = PhoneRoot.dashboardProjects(hosts)
        latest.organizations = PhoneHomeOrganizations(hosts, rows: latest.rows)
        let models = filter.query.isEmpty ? [:] : controls.treeModels(in: latest, details: controls.details(in: latest))
        return matches(filter.groups(rows: latest.rows, projects: latest.projects, page: .agents,
                                     organizations: latest.organizations, models: models))
    }

    func request(in zone: TimeZone) -> Request? {
        let model = route.notifier.model
        guard visible(), route.visible(), model.presence.active else { return nil }
        let matched = matches(groups)
        guard !matched.isEmpty, matched == currentMatches() else { return nil }

        var machines = [Machine]()
        var included = Set<PhoneAgentsTreeRow.ID>()
        let leads = groups.flatMap(\.agents).filter { $0.depth == 0 && $0.chat.parentID.isEmpty }
        var seen = Set<String>()
        let byHost = Dictionary(grouping: leads, by: \.id.recordID)
        for item in leads where seen.insert(item.id.recordID).inserted {
            let record = item.id.recordID
            guard let link = NeedsYouChiefReceipt.link(record, in: model),
                  let rows = byHost[record], let project = groups.first(where: { $0.project.recordID == record })?.project,
                  let name = home.organizations[project]?.machine else { continue }
            let now = model.hostNow(of: record)
            var families = [Family]()
            for row in rows {
                guard BastionID.isValid(row.id.projectID),
                      let agent = details.agents(row.workspace).first(where: { $0.id == row.id }),
                      let repo = filter.currentProject(for: agent.target, in: home, details: details, controls: controls),
                      let family = PhoneAgentFamily(agent.target, in: details), family.id.lineage.count == 1,
                      family.members.allSatisfy({ $0.target.start == nil && $0.target.exitedFailure == nil }),
                      let access = controls.toolAccess(family.id, in: home, selected: visible),
                      let turns = controls.recordedTurns(access), turns.machine == link.id,
                      let source = PhoneAgentBranchSource(turns, family: family, access: access, route: route),
                      let branch = source.request(in: zone, through: now),
                      Set(branch.query.chatIDs) == Set(family.members.map(\.chat.id)) else { continue }
                families.append(Family(source: source, request: branch, project: repo, lead: agent, members: family.members))
            }
            guard !families.isEmpty, let query = AgentFleetReport.Request(branches: families.map(\.request.query)) else { continue }
            machines.append(Machine(target: link.id, name: name, families: families, query: query))
            for family in families { included.formUnion(family.members.map(\.id)) }
        }
        return Request(scope: PhoneAgentInbox.Scope(filter), matches: matched, zone: zone, machines: machines,
                       incomplete: !matched.isSubset(of: included))
    }

    func valid(_ request: Request, in zone: TimeZone) -> Bool {
        let model = route.notifier.model
        guard visible(), route.visible(), model.presence.active, request.zone == zone,
              request.scope == PhoneAgentInbox.Scope(filter), request.matches == matches(groups),
              request.matches == currentMatches() else { return false }
        for machine in request.machines {
            guard let link = NeedsYouChiefReceipt.link(machine.id, in: model), link.id == machine.target,
                  let group = groups.first(where: { $0.project.recordID == machine.id }),
                  home.organizations[group.project]?.machine == machine.name,
                  PhoneHomeOrganizations(model.hosts)[group.project]?.machine == machine.name else { return false }
            for family in machine.families {
                guard filter.currentProject(for: family.lead.target, in: home, details: details, controls: controls) == family.project,
                      family.source.valid(family.request, in: zone)
                else { return false }
            }
        }
        return true
    }

    func read(_ record: String, request: Request, current: @MainActor () -> Bool) async -> Result<AgentFleetReport, PhoneCreateError>? {
        func live() -> Bool { !Task.isCancelled && current() && valid(request, in: request.zone) }
        guard live(), let machine = request.machines.first(where: { $0.id == record }),
              let link = NeedsYouChiefReceipt.link(record, in: route.notifier.model), link.id == machine.target else { return nil }
        let result: Result<AgentFleetReport, PhoneCreateError>
        do {
            let report = try await link.connection.agentFleet(machine.query, generation: link.id.commandGeneration,
                                                              expectedHostID: link.id.source.hostID)
            guard report.request == machine.query, report.hostID.utf8.elementsEqual(link.id.source.hostID.utf8) else { return nil }
            result = .success(report)
        } catch {
            let message = (error as? CommandError)?.code == .invalidArgument
                ? "Update this Mac to check usage." : "This Mac couldn’t provide a complete usage report."
            result = .failure(.init(message: message))
        }
        return live() ? result : nil
    }
}

struct PhoneAgentFleetUsage: View {
    let source: PhoneAgentFleetSource
    @Environment(\.scenePhase) private var phase
    @Environment(\.timeZone) private var zone
    @State private var visit: UUID?
    @State private var asked: PhoneAgentFleetSource.Request?

    var body: some View {
        let shown = visit
        Button {
            guard let shown, visit == shown, phase == .active, asked == nil else { return }
            asked = source.request(in: zone)
        } label: {
            Label("Check today’s usage", systemImage: "chart.bar")
                .frame(minHeight: PhoneTheme.Metric.tap)
        }
        .accessibilityHint("Checks each matching lead and its whole family, including folded or filtered sub-agents.")
        .accessibilityIdentifier("agents.usage")
        .disabled(shown == nil || phase != .active || asked != nil)
        .sheet(item: $asked) { request in
            NavigationStack {
                PhoneAgentFleetReportView(source: source, request: request, current: {
                    shown == visit && asked?.id == request.id && phase == .active && zone == request.zone
                }, close: { if asked?.id == request.id { asked = nil } })
                .navigationTitle("Today’s usage")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { if asked?.id == request.id { asked = nil } }
                            .accessibilityIdentifier("agents.usage.close")
                    }
                }
            }
            .id(request.id)
        }
        .onAppear { if phase == .active { visit = UUID() } }
        .onDisappear { visit = nil; asked = nil }
        .onChange(of: phase) { visit = phase == .active ? UUID() : nil; asked = nil }
        .onChange(of: PhoneAgentInbox.Scope(source.filter)) { visit = UUID(); asked = nil }
    }
}

struct PhoneAgentFleetReportView: View {
    let source: PhoneAgentFleetSource
    let request: PhoneAgentFleetSource.Request
    let current: @MainActor () -> Bool
    let close: @MainActor () -> Void
    @Environment(\.timeZone) private var zone
    @Environment(\.scenePhase) private var phase
    @State private var started = false
    @State private var replies: [String: Result<AgentFleetReport, PhoneCreateError>] = [:]

    var body: some View {
        let valid = phase == .active && current() && source.valid(request, in: zone)
        ScrollView {
            if valid {
                VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
                    Text("Matching leads include all their sub-agents, even when folded or filtered. Chief is excluded.")
                    if request.machines.isEmpty {
                        Text("No matching lead has a verified family on a connected Mac.")
                            .accessibilityIdentifier("agents.usage.empty")
                    } else {
                        if request.incomplete { Text("Some matches are outside verified families and aren’t counted.") }
                        Text("Recorded through this check. Agent time can overlap.")
                    }
                    ForEach(request.machines) { machine in
                        Divider()
                        Text(verbatim: machine.name).font(.headline)
                        switch replies[machine.id] {
                        case .success(let report):
                            line("Verified families", report.summary, id: "machine." + machine.id)
                            forFamilies(machine, report)
                        case .failure(let issue):
                            Text(verbatim: issue.message).accessibilityIdentifier("agents.usage.error")
                        case nil:
                            ProgressView("Checking recorded usage…")
                        }
                    }
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(PhoneTheme.Metric.side)
            }
        }
        .onChange(of: valid, initial: true) { if !valid { replies = [:]; close() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            if !source.valid(request, in: zone) { replies = [:]; close() }
        }
        .task {
            guard valid, !started else { return }
            started = true
            for machine in request.machines {
                let result = await source.read(machine.id, request: request) {
                    current() && phase == .active && request.zone == zone
                }
                guard !Task.isCancelled else { return }
                guard let result, current(), source.valid(request, in: zone) else { replies = [:]; close(); return }
                replies[machine.id] = result
            }
        }
    }

    @ViewBuilder private func forFamilies(_ machine: PhoneAgentFleetSource.Machine, _ report: AgentFleetReport) -> some View {
        ForEach(machine.families) { family in
            let title = family.lead.chat.title + " · " + family.lead.row.workspace.name
            line(title, report.summary(for: family.id, includingChildren: true), id: "family." + family.id)
            if family.members.count > 1 {
                ForEach(family.members) { agent in
                    line(agent.chat.title + " only", report.summary(for: agent.chat.id, includingChildren: false),
                         id: "own." + agent.chat.id)
                        .padding(.leading, PhoneTheme.Home.gap)
                }
            }
        }
    }

    private func line(_ title: String, _ amount: String?, id: String) -> some View {
        let value = amount ?? "Usage unavailable"
        return VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
            Text(verbatim: title).fontWeight(.medium)
            Text(verbatim: value).monospacedDigit()
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title + ", " + value))
        .accessibilityIdentifier("agents.usage." + id)
    }
}
