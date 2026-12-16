import SwiftUI

struct PhoneAgentDetailButton: View {
    let agents: [PhoneAgentDetails.Agent]
    let id: String
    let context: String
    var title = "Open in Agents"
    let choose: @MainActor (PhoneAgentDetails.Agent) -> Void

    var body: some View {
        Group {
            if let first = agents.first {
                if agents.count == 1 {
                    Button { choose(first) } label: { label }
                } else {
                    Menu {
                        ForEach(agents) { agent in
                            Button { choose(agent) } label: {
                                Text(verbatim: "\(agent.chat.title) · \(agent.row.workspace.name) · \(agent.chat.agent)")
                            }
                            .accessibilityIdentifier("inspect.choice.\(agent.row.id).\(agent.chat.id)")
                        }
                    } label: { label }
                }
            }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(verbatim: "\(title), \(context)"))
        .accessibilityIdentifier("inspect." + id)
    }

    private var label: some View {
        Text(verbatim: title).font(.subheadline.weight(.medium))
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: PhoneTheme.Metric.tap)
            .contentShape(Rectangle())
    }
}

struct PhoneAgentElapsed: View {
    let start: Date

    var body: some View {
        Text("Current turn \(Text(start, style: .timer)) · Includes waits")
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Keep related facts together so the team and actions stay near the title.
struct PhoneAgentContext: View {
    let agent: PhoneAgentDetails.Agent
    let model: String?
    var access: PhoneToolAccess.Source?
    var openProject: (@MainActor () -> Void)?
    @Environment(\.phoneAgentApproval) private var approvalRoute

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
            Text(verbatim: agent.chat.title).font(.headline)
                .accessibilityIdentifier("inspect.title")
            field("Agent", agent.chat.agent)
            if let model {
                field("Model", model).accessibilityIdentifier("inspect.model")
            }
            field("State", agent.state).accessibilityIdentifier("inspect.state")
            if let outcome = agent.lastTurn?.outcomeLine {
                field("Last turn", outcome).accessibilityIdentifier("inspect.lastTurn")
                if let access, let approvalRoute, let changes = agent.workspaceChanges(access, route: approvalRoute) {
                    field("Workspace changes", changes).accessibilityIdentifier("inspect.workspaceChanges")
                }
            }
            if let start = agent.turnStarted {
                field("Turn started", start.formatted(date: .abbreviated, time: .shortened))
                    .accessibilityIdentifier("inspect.started")
                PhoneAgentElapsed(start: start).accessibilityIdentifier("inspect.elapsed")
            }
            Divider()
            field("Workspace", agent.row.workspace.name)
            if let openProject {
                Button(action: openProject) {
                    HStack(spacing: PhoneTheme.Home.gap) {
                        field("Project", agent.project)
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Project")
                .accessibilityValue(Text(verbatim: agent.project))
                .accessibilityHint(Text(verbatim: "Shows this project on " + agent.machine))
                .accessibilityIdentifier("inspect.project.open")
            } else {
                field("Project", agent.project)
            }
            field("Mac", agent.machine)
            Text(verbatim: agent.pending)
                .foregroundStyle(agent.approvals > 0 ? Color.accentColor : Color.secondary)
                .accessibilityIdentifier("inspect.pending")
        }
        .font(.subheadline)
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }

    private func field(_ title: String, _ detail: String) -> some View {
        let label = Text(verbatim: title).foregroundStyle(.secondary)
        let value = Text(verbatim: detail)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                label
                Spacer(minLength: PhoneTheme.Home.gap)
                value
            }
            VStack(alignment: .leading, spacing: 0) { label; value }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(value)
    }
}

struct PhoneAgentDetailView: View {
    let agent: PhoneAgentDetails.Agent
    let family: PhoneAgentFamily?
    let access: PhoneToolAccess.Source?
    var openProject: (@MainActor () -> Void)?
    var openProjectTools: (@MainActor () -> Void)?
    let inspect: @MainActor (PhoneAgentDetails.Agent) -> Void
    let open: @MainActor () -> Void
    @Environment(PhoneAgentControls.self) private var controls: PhoneAgentControls?
    @Environment(\.phoneAgentApproval) private var approvalRoute
    @State private var showing: PhoneToolAccess.Source.ID?

    var body: some View {
        VStack(spacing: 0) {
            if let family, family.members.count > 1 {
                PhoneAgentFamilyTabs(family: family, inspect: inspect)
            } else if let access, showing == access.id {
                Text(verbatim: agent.chat.title).font(.headline)
            }
            if let access, agent.target.exitedFailure == nil {
                PhoneToolAccess(source: access, showing: Binding(
                    get: { showing == access.id },
                    set: { presented in
                        if presented { showing = access.id }
                        else if showing == access.id { showing = nil }
                    }), agentName: agent.chat.agent, detail: controls?.modelLabel(agent) ?? agent.state)
                    .id(access.id)
                    .padding(.horizontal, PhoneTheme.Home.gap)
            }
            if showing == nil || showing != access?.id { information }
        }
        .navigationTitle("Agent details")
        .toolbar {
            if let openProject, let openProjectTools, showing == nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Open project", action: openProject)
                        Button(action: openProjectTools) {
                            Label("Tools on \(agent.machine)", systemImage: "wrench.and.screwdriver")
                        }
                        .accessibilityHint("Shows this Mac’s server status without changing access")
                        .accessibilityIdentifier("inspect.project.tools")
                    } label: {
                        Label("Project actions", systemImage: "ellipsis.circle")
                    }
                    .accessibilityValue(Text(verbatim: agent.project))
                    .accessibilityIdentifier("inspect.project.actions")
                }
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var information: some View {
        let team = family?.members ?? []
        let parent = team.first { $0.target.chat == agent.target.parent }
        let children = team.filter { $0.target.parent == agent.target.chat }
        return List {
            Section {
                PhoneAgentContext(agent: agent, model: controls?.modelLabel(agent), access: access, openProject: openProject)
                if agent.approvals == 1, let approvalRoute, let access,
                   let review = PhoneAgentApproval(approvalRoute, access: access), review.id.agent.target == agent.target {
                    PhoneAgentApprovalButton(review: review)
                        .id(agent.target)
                }
                if let failure = agent.failure, let controls, let access, let approvalRoute {
                    PhoneAgentSetAsideButton(failure: failure, controls: controls, access: access, route: approvalRoute)
                        .id(failure.id)
                }
                Button("Open chat", action: open)
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .accessibilityIdentifier("inspect.chat")
            }
            if parent != nil || !children.isEmpty {
                Section("Team") {
                    if let parent { relative(parent, role: "Started by") }
                    ForEach(children) { child in relative(child, role: "Sub-agent") }
                }
            }
            if let controls, let action = controls.action(agent) {
                Section {
                    PhoneAgentControl(controls: controls, item: action.item, turn: action.turn)
                        .id(agent.target)
                }
            }
            if agent.target.exitedFailure == nil, let access, let source = controls?.recordedTurns(access),
               source.agent == family?.id, source.agent.target == agent.target {
                if let family, let approvalRoute,
                   let usage = PhoneAgentBranchSource(source, family: family, access: access, route: approvalRoute) {
                    Section { PhoneAgentBranchUsage(source: usage, family: family).id(source.agent) }
                }
                Section { PhoneAgentTurns(source: source).id(source.agent) }
                if let target = source.recentTarget() {
                    Section {
                        PhoneAgentRecentCalls(source: source, target: target, inAgentDetails: true)
                            .id(family?.members.map(\.target))
                    }
                }
            }
        }
    }

    private func relative(_ member: PhoneAgentDetails.Agent, role: String) -> some View {
        Button { inspect(member) } label: {
            VStack(alignment: .leading) {
                Text(verbatim: "\(role) · \(member.state)").font(.footnote).foregroundStyle(.secondary)
                Text(verbatim: member.chat.title)
            }
            .frame(minHeight: PhoneTheme.Metric.tap)
        }
        .accessibilityIdentifier("inspect.team.\(member.chat.id)")
    }
}
