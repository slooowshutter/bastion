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

struct PhoneAgentDetailView: View {
    let agent: PhoneAgentDetails.Agent
    let family: PhoneAgentFamily?
    let access: PhoneToolAccess.Source?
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
            if let access {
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
    }

    private var information: some View {
        let team = family?.members ?? []
        let parent = team.first { $0.target.chat == agent.target.parent }
        let children = team.filter { $0.target.parent == agent.target.chat }
        return List {
            Section {
                Text(verbatim: agent.chat.title).font(.headline)
                    .accessibilityIdentifier("inspect.title")
                field("Agent", agent.chat.agent)
                if let controls {
                    field("Model", controls.modelLabel(agent))
                        .accessibilityIdentifier("inspect.model")
                }
                field("State", agent.state)
                    .accessibilityIdentifier("inspect.state")
                if let start = agent.turnStarted {
                    PhoneAgentElapsed(start: start).accessibilityIdentifier("inspect.elapsed")
                }
                Text(verbatim: agent.pending)
                    .font(.subheadline)
                    .foregroundStyle(agent.approvals > 0 ? Color.accentColor : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("inspect.pending")
                if agent.approvals == 1, let approvalRoute, let access,
                   let review = PhoneAgentApproval(approvalRoute, access: access), review.id.agent.target == agent.target {
                    PhoneAgentApprovalButton(review: review)
                        .id(agent.target)
                }
                field("Workspace", agent.row.workspace.name)
                field("Project", agent.project)
                field("Mac", agent.machine)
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
            if let access, let source = controls?.recordedTurns(access),
               source.agent == family?.id, source.agent.target == agent.target {
                Section { PhoneAgentTurns(source: source).id(source.agent) }
                if let target = source.recentTarget() {
                    Section {
                        PhoneAgentRecentCalls(source: source, target: target, showsReply: true)
                            .id(family?.members.map(\.target))
                    }
                }
            }
        }
    }

    private func field(_ title: String, _ detail: String) -> some View {
        LabeledContent { Text(verbatim: detail) } label: { Text(verbatim: title) }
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
