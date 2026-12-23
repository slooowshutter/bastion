import AppKit
import BastionKit
import SwiftUI

// Card A964. The parts of the page "Agents" (DashboardAgentsPage.swift): its head with the counts, the tree of
// cards joined by the line (affectUI's Agent Tree), the agent in front with its request and its last calls (Agent
// Monitor), and the tools of its calls (Tool Access Map), each from what `AgentsData` reads of the app.

// MARK: - The head

/// "Agents", how many and how many run, and the ones that wait or failed, each a menu that puts one in front.
struct AgentsHead: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink
    let state: DashboardState
    let select: @MainActor (DashboardAgent) -> Void

    var body: some View {
        let look = model.look
        let all = state.all
        let projects = AgentsProject.choices(in: model.state)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                title(look)
                Spacer(minLength: 0)
                HStack(spacing: 12) { counts(all, look: look) }
                if !projects.isEmpty { AgentsProjectPicker(projects: projects, link: link, look: look) }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    title(look)
                    Spacer(minLength: 0)
                    if !projects.isEmpty { AgentsProjectPicker(projects: projects, link: link, look: look) }
                }
                DashboardFlow { counts(all, look: look) }
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .monospacedDigit()
        .frame(minHeight: DashboardMetrics.filterHeight)
    }

    private func title(_ look: DashboardLook) -> some View {
        HStack(spacing: 8) {
            DashboardGlyph(icon: .sparkle, size: 14, color: look.strong)
            Text("Agents").font(look.ui(DashboardMetrics.blockTitleFont, .medium)).foregroundStyle(look.strong)
        }
        .fixedSize()
    }

    @ViewBuilder
    private func counts(_ all: [DashboardAgent], look: DashboardLook) -> some View {
        let total = all.count == 1 ? "1 agent" : "\(all.count) agents"
        if model.layout() == .notion, state.leads.contains(where: { !$0.isChief }) {
            Menu {
                AgentsFamilyChoices(state: state) { lead, group in
                    guard model.layout() == .notion,
                          let current = group.current(lead, in: model.state) else { return }
                    select(current)
                }
            } label: {
                Text(total).foregroundStyle(look.muted)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("\(total), show leads by status")
            .accessibilityIdentifier("agents.families")
        } else {
            Text(total).foregroundStyle(look.muted)
        }
        if let count = AgentsProject.workspaceCount(for: link.projectID, in: state) {
            let label = count == 1 ? "1 workspace" : "\(count) workspaces"
            Text(verbatim: label)
                .foregroundStyle(look.muted)
                .accessibilityLabel("\(label) with agents")
                .accessibilityIdentifier("dashboard.agents.workspaceCount")
        }
        Text("\(all.filter { $0.status == .running }.count) running").foregroundStyle(look.body)
        let waiting = all.filter { $0.status == .needsYou }
        chip(waiting, word: waiting.count == 1 ? "needs you" : "need you", status: .needsYou, look: look)
        chip(all.filter { $0.status == .failed }, word: "failed", status: .failed, look: look)
    }

    @ViewBuilder
    private func chip(_ agents: [DashboardAgent], word: String, status: DashboardAgent.Status, look: DashboardLook) -> some View {
        if !agents.isEmpty {
            let tone = look.tone(status)
            Menu {
                ForEach(agents) { agent in
                    Button("\(agent.name): \(agent.ask.isEmpty ? agent.task : agent.ask)") { select(agent) }
                }
            } label: {
                HStack(spacing: 5) {
                    // The quiet design: the state is a dot before the count, and the words are plain.
                    if Quiet.on, let dot = look.dot(status) { Circle().fill(dot).frame(width: Quiet.dot, height: Quiet.dot) }
                    Text("\(agents.count) \(word)")
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
                .font(look.ui(DashboardMetrics.bodyFont))
                .foregroundStyle(Quiet.on ? look.body : tone.text)
                .padding(.horizontal, Quiet.on ? 4 : 9)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Quiet.on ? .clear : tone.wash))
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("\(agents.count) \(word)")
        }
    }
}

struct AgentsFamilyChoices: View {
    let state: DashboardState
    let select: @MainActor (DashboardAgent, AgentsData.FamilyGroup) -> Void

    var body: some View {
        let groups = Dictionary(grouping: AgentsChief.ordinary(state).leads, by: AgentsData.FamilyGroup.init)
        ForEach(AgentsData.FamilyGroup.allCases, id: \.self) { group in
            if let leads = groups[group] {
                Section("\(group.rawValue) · \(leads.count) \(leads.count == 1 ? "lead" : "leads")") {
                    ForEach(leads) { lead in
                        Button {
                            select(lead, group)
                        } label: {
                            Text(verbatim: [lead.name, lead.project?.title].compactMap { $0 }.joined(separator: " · "))
                        }
                        .accessibilityIdentifier("agents.family." + lead.id)
                    }
                }
            }
        }
    }
}

// MARK: - The tree

/// Each lead, and under it the agents it started, joined by the line; a lead whose sub-agents none runs is folded
/// at first, as on the web.
struct AgentsTree: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink
    let state: DashboardState
    let front: String?
    let folded: Set<String>
    var fleet: [String: AgentFleetReport] = [:]
    let select: @MainActor (DashboardAgent) -> Void
    let fold: @MainActor (String) -> Void
    @State private var width: CGFloat = 0

    var body: some View {
        let rows = AgentsData.tree(state, folded: folded)
        let agents = rows.map(\.agent)
        let turns = DashboardRunningTurn.readings(agents, in: model)
        let stopped = DashboardLastTurn.stopped(agents, in: model, link: link)
        let report = model.branchUsage.flatMap {
            $0.request.rootID == front && $0.matches(in: model, link: link) ? $0.report : nil
        }
        let depth = max(1, rows.map { $0.branches.count }.max() ?? 0)
        // The summary can wrap, so the card determines the height of its branch lines.
        let indent = min(DashboardAgentsMetrics.indent, width / CGFloat(depth) / 3)
        VStack(alignment: .leading, spacing: DashboardAgentsMetrics.cardGap) {
            ForEach(rows) { row in
                HStack(spacing: 0) {
                    if !row.branches.isEmpty {
                        GeometryReader { proxy in
                            AgentsLines(branches: row.branches, indent: indent, height: proxy.size.height, look: model.look)
                        }
                        .frame(width: CGFloat(row.branches.count) * indent)
                    }
                    AgentsCard(model: model, agent: row.agent, turn: turns[row.id], stopped: stopped.contains(row.id),
                               usage: fleet[row.agent.hostID]?.cardSummary(for: row.id, branch: row.childCount > 0)
                                   ?? report?.summary(for: row.id, includingChildren: row.childCount > 0),
                               isFront: row.id == front, children: row.childCount, open: !folded.contains(row.id),
                               waitingBelow: row.waitingBelow, keys: AgentsTreeKeys(row.agent, in: model, link: link),
                               select: select) { fold(row.id) }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// A row carries the lines of its ancestors and the elbow into its own card.
private struct AgentsLines: View {
    let branches: [Bool]
    let indent: CGFloat
    let height: CGFloat
    let look: DashboardLook

    var body: some View {
        let inset = indent * DashboardAgentsMetrics.lineInset / DashboardAgentsMetrics.indent
        let radius = min(8, indent - inset)
        Path { path in
            for (depth, continues) in branches.enumerated() {
                let x = CGFloat(depth) * indent + inset
                let top = CGPoint(x: x, y: -DashboardAgentsMetrics.cardGap)
                if continues {
                    path.move(to: top)
                    path.addLine(to: CGPoint(x: x, y: height))
                }
                if depth == branches.count - 1 {
                    let y = DashboardAgentsMetrics.elbowY
                    path.move(to: top)
                    path.addLine(to: CGPoint(x: x, y: y - radius))
                    path.addQuadCurve(to: CGPoint(x: x + radius, y: y), control: CGPoint(x: x, y: y))
                    path.addLine(to: CGPoint(x: x + indent - inset, y: y))
                }
            }
        }
        .stroke(Color(look.tokens.accent, alpha: 0.55), lineWidth: 1.5)
        .allowsHitTesting(false)
    }
}

/// A card of the tree: the agent's mark, name and model, its state, what it works on, and when it last changed;
/// a lead with sub-agents folds them. A click puts it in front; a double click opens its chat.
struct AgentsCard: View {
    @ObservedObject var model: DashboardModel
    let agent: DashboardAgent
    let turn: DashboardRunningTurn?
    let stopped: Bool
    let usage: String?
    let isFront: Bool
    let children: Int
    let open: Bool
    let waitingBelow: Bool
    let keys: AgentsTreeKeys
    let select: @MainActor (DashboardAgent) -> Void
    let fold: @MainActor () -> Void
    @State private var hovering = false
    @State private var visible = false
    @FocusState private var focus: AgentsTreeKeys.Focus?

    var body: some View {
        let look = model.look
        let status = stopped ? "Stopped" : agent.status.word
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                DashboardAgentMark(id: agent.id, look: look)
                VStack(alignment: .leading, spacing: 0) {
                    Text(agent.name).font(look.ui(DashboardMetrics.nameFont, .medium)).foregroundStyle(look.strong).lineLimit(1).truncationMode(.tail)
                    Text(agent.model).font(look.ui(12)).foregroundStyle(look.muted).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if stopped {
                    Text(verbatim: status)
                        .font(look.ui(DashboardMetrics.badgeFont)).foregroundStyle(look.body)
                        .padding(.horizontal, DashboardAgentsMetrics.cardGap)
                        .frame(height: DashboardMetrics.badgeHeight)
                        .background(look.wash, in: RoundedRectangle(cornerRadius: look.innerRadius, style: .continuous))
                        .fixedSize()
                        .accessibilityHidden(true)
                } else {
                    DashboardBadge(status: agent.status, look: look)
                }
            }
            Text(agent.task)
                .font(agent.taskIsCode ? look.mono(12) : look.ui(DashboardMetrics.bodyFont))
                .foregroundStyle(look.body)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.top, 12)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if let at = agent.changedMs {
                    Text(model.ago(at)).font(look.ui(12.5)).monospacedDigit().foregroundStyle(look.muted).lineLimit(1)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: model.ago(at)))
                        .accessibilityIdentifier("\(AgentsID.card(agent.id)).activity")
                }
                Spacer(minLength: 0)
                if let turn {
                    Text(verbatim: "Turn \(turn.elapsed)")
                        .font(look.ui(12.5)).monospacedDigit().foregroundStyle(look.body).lineLimit(1)
                        .help(turn.label)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: turn.label))
                        .accessibilityIdentifier("\(AgentsID.card(agent.id)).elapsed")
                }
                if children > 0 {
                    Button(action: fold) {
                        HStack(spacing: 3) {
                            Text(open ? "\(children)" : "+\(children)")
                            Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                        }
                        .font(look.ui(12))
                        .foregroundStyle(look.muted)
                        .padding(.horizontal, 6)
                        .frame(height: 22)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focused($focus, equals: .fold)
                    .help(open ? "Fold its sub-agents" : "Show its sub-agents")
                    .accessibilityIdentifier("\(AgentsID.card(agent.id)).fold")
                }
            }
            if waitingBelow {
                Text("A sub-agent needs you")
                    .font(look.ui(12.5)).foregroundStyle(look.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, DashboardAgentsMetrics.toolGap)
                    .accessibilityIdentifier("\(AgentsID.card(agent.id)).waitingBelow")
            }
            if let usage {
                Text(verbatim: children > 0 ? "Branch · \(usage)" : usage)
                    .font(look.ui(12.5)).monospacedDigit().foregroundStyle(look.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, DashboardAgentsMetrics.toolGap)
                    .accessibilityIdentifier("\(AgentsID.card(agent.id)).usage")
            }
        }
        .padding(DashboardAgentsMetrics.cardPadding)
        .frame(minHeight: DashboardAgentsMetrics.cardHeight)
        .dashboardCard(look, radius: look.innerRadius, lifted: hovering)
        .overlay {
            if isFront || focus == .card {
                RoundedRectangle(cornerRadius: look.innerRadius, style: .continuous)
                    .strokeBorder(look.ring, lineWidth: focus == .card ? SettingsMetrics.cardOutlineOn : DashboardAgentsMetrics.ring)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        // The first click puts it in front at once (no wait for a second); a second opens its chat.
        .gesture(TapGesture(count: 2).onEnded { model.openChat(agent) }.simultaneously(with: TapGesture().onEnded { select(agent) }))
        .onHover { hovering = $0 }
        .focusable()
        .focusEffectDisabled()
        .focused($focus, equals: .card)
        .onKeyPress(keys: [.return, .space], phases: .down) { event in
            keys.handle(event.key, modifiers: event.modifiers, phase: event.phase, focus: focus,
                        visible: visible, select: select) ? .handled : .ignored
        }
        .onAppear { visible = true }
        .onChange(of: keys.target) { focus = nil }
        .onDisappear {
            visible = false
            focus = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "\(agent.name), \(status)"))
        .accessibilityAddTraits(isFront ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default) { keys.press(visible: visible, select: select) }
        .accessibilityIdentifier(AgentsID.card(agent.id))
    }
}

// MARK: - The agent in front

/// A tree flattens every descendant under its root. Only the chat record
/// identifies who actually started a nested agent.
struct AgentsDetailFacts {
    let harness: String
    let workspace: String
    let parent: String?
    let changes: DashboardLastTurn.WorkspaceSource?

    @MainActor init?(_ agent: DashboardAgent, in model: DashboardModel, link: AgentsLink) {
        guard !agent.isChief, agent.status != .needsYou, !link.showsChief,
              let access = AgentsAccessTarget(agent, in: model, link: link),
              let connection = access.displayedConnection(in: model, link: link),
              let app = model.registeredApp(), !app.stopping, model.owner?.work === app.work, link.chat === app.chat,
              let machine = app.machineFacts.first(where: { $0.id == agent.hostID }),
              let host = DashboardMachinesSource.readyHost(machine, in: app), host.state.epoch != nil,
              host.connection === connection, let project = agent.project, project.machine == machine.name,
              project.machine != agent.hostID, Self.readable(project.machine), Self.readable(agent.model),
              AgentsData.agent(agent.id, in: model.state) == agent else { return nil }

        let target = access.identity
        let work = host.work
        guard target.projectCreated > 0, target.workspaceCreated >= target.projectCreated,
              target.chatCreated >= target.workspaceCreated, !work.isChiefWorkspace(agent.workspaceID),
              let space = work.workspaces.first(where: { $0.workspaceID == agent.workspaceID }),
              space.createdMs == target.workspaceCreated, space.projectID == project.id.projectID,
              !space.hasError, space.movedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty,
              let owner = work.projects.first(where: { $0.projectID == space.projectID }),
              owner.createdMs == target.projectCreated, owner.name.utf8.elementsEqual(project.name.utf8),
              let record = work.chats.first(where: { $0.chatID == agent.id }), target.matches(record),
              record.pendingApprovals == 0, record.state != .requiresAction, record.state != .limitWait,
              DashboardState.model(of: record, agents: work.agents, lists: app.chat.part5.agentLists,
                                   hostID: agent.hostID).utf8.elementsEqual(agent.model.utf8),
              !space.name.isEmpty || !space.title.isEmpty,
              Self.readable(space.label), space.label != space.workspaceID else { return nil }

        let key = AgentKinds.orClaude(record.agent)
        let entries = work.agents.filter { $0.agentID == key }
        guard entries.count <= 1 else { return nil }
        if let entry = entries.first {
            guard let registered = AgentKinds.of(entry) else { return nil }
            harness = registered.name
        } else {
            guard let builtIn = AgentKinds.all.first(where: { $0.builtInID == key }) else { return nil }
            harness = builtIn.name
        }
        workspace = space.label
        if owner.kind == .git, let generation = app.dashboardGeneration(agent.hostID), let epoch = host.state.epoch {
            changes = .init(branch: space.branch, generation: generation, epoch: epoch)
        } else {
            changes = nil
        }
        if let id = agent.parentID {
            guard id != agent.id, let starter = AgentsData.agent(id, in: model.state),
                  starter.hostID == agent.hostID, starter.workspaceID == agent.workspaceID,
                  let original = model.destination(for: starter), model.agentDestinations()[id] == original,
                  original.project == target.project, original.workspaceCreated == target.workspaceCreated,
                  original.chatCreated >= space.createdMs, original.chatCreated <= record.createdMs,
                  let chat = work.chats.first(where: { $0.chatID == id }), original.matches(chat),
                  Self.readable(chat.title), chat.title != id,
                  agent.task.utf8.elementsEqual("Started by \(chat.title)".utf8) else { return nil }
            parent = chat.title
        } else {
            parent = nil
        }
    }

    private static func readable(_ label: String) -> Bool {
        label.utf8.count <= Limits.titleMaxBytes && !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && UUID(uuidString: label) == nil && !ToolCallText.sensitive(label)
            && !label.unicodeScalars.contains {
                $0.properties.generalCategory == .control || $0.properties.isBidiControl
            }
    }
}

private struct AgentsWorkspaceCounts: View {
    let model: DashboardModel
    let link: AgentsLink
    let agent: DashboardAgent
    @ObservedObject var work: WorkController
    // Progress can change while the pinned turn stays the same. Keep its original branch.
    @State var source: DashboardLastTurn.WorkspaceSource

    var body: some View {
        if let counts = agent.lastTurn?.workspaceCounts(for: agent, in: model, link: link, work: work, source: source) {
            let look = model.look
            let added = Text(verbatim: DiffCount.addedText(counts.added)).foregroundStyle(look.green)
            let removed = Text(verbatim: DiffCount.removedText(counts.removed)).foregroundStyle(look.red)
            Text("Current workspace changes  \(added) \(removed)")
                .font(look.ui(DashboardMetrics.smallFont)).monospacedDigit()
                .foregroundStyle(look.body)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(Text(verbatim: "Current workspace changes, \(counts.added) lines added, \(counts.removed) lines removed"))
                .accessibilityIdentifier("agents.turn.workspaceChanges")
        }
    }
}

/// The agent in front: its request with the buttons of its chat's card, its last tool calls, and "Log" to its chat.
struct AgentsMonitor: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink
    let detail: AgentsDetail
    @State private var displayed: (follow: AgentsRequest.Follow, generation: Int)?
    @State private var folded: AgentsMonitorFold?
    @State private var handoff: AgentsMonitorFold?
    @FocusState private var toggleFocused: Bool
    /// The visible part of the page's scroll view, in its space: the request and its buttons must be in it.
    var visible: CGRect = .zero

    /// Where a part is, in the page's scroll view, and what of it shows.
    private struct Place: Equatable {
        let frame: CGRect
        let visible: CGRect
    }

    var body: some View {
        let look = model.look
        let agent = detail.agent
        let target = AgentsMonitorFold(detail, model: model, link: link)
        let compact = target != nil && folded == target
        let callout = detail.request != nil && model.layout() == .notion
        let facts = !compact && detail.request == nil ? AgentsDetailFacts(agent, in: model, link: link) : nil
        let turn = detail.request == nil ? DashboardRunningTurn.readings([agent], in: model)[agent.id] : nil
        let result = !compact && detail.request == nil ? agent.lastTurn?.line(for: agent, in: model, link: link) : nil
        VStack(alignment: .leading, spacing: compact ? 6 : 14) {
            if let target, compact {
                toggle(target, expanding: true) {
                    AgentsFoldedMonitor(agent: agent, kinds: AgentsStepChoice.foldedKinds(detail, model: model, link: link),
                                        turn: turn, look: look)
                }
            } else {
                header(look, agent: agent, facts: facts, callout: callout, result: result, target: target)
            }
            if let facts {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Workspace · \(facts.workspace)")
                        .accessibilityIdentifier("agents.facts.workspace")
                    if let parent = facts.parent {
                        Text(verbatim: "Started by \(parent)")
                            .accessibilityIdentifier("agents.facts.parent")
                    }
                    if let turn, turn.start > .distantPast, turn.start < .distantFuture {
                        Text(verbatim: "Started at \(model.clock(of: turn.start))")
                            .accessibilityIdentifier("agents.facts.start")
                    }
                }
                .font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.body)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let turn, !compact {
                Text(verbatim: turn.label)
                    .font(look.ui(DashboardMetrics.smallFont)).monospacedDigit()
                    .foregroundStyle(look.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("agents.turn.elapsed")
            }
            if let request = detail.request {
                let machine = callout ? request.verifiedMachine(for: agent, in: model, link: link) : nil
                AgentsRequestBox(model: model, request: request, machine: machine)
                    .onChange(of: machine) { link.pageMoved() }
                    .onGeometryChange(for: Place.self) { Place(frame: $0.frame(in: .named(AgentsID.scroll)), visible: visible) } action: { [link] in
                        link.saw(.request, $0.frame, in: $0.visible)
                    }
            } else if let result {
                Text(verbatim: result)
                    .font(look.ui(DashboardMetrics.bodyFont)).monospacedDigit()
                    .foregroundStyle(agent.status == .failed ? look.red : look.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("agents.turn.outcome")
                if let source = facts?.changes, let outcome = agent.lastTurn?.outcome, outcome.status == .completed,
                   let work = model.owner?.work {
                    AgentsWorkspaceCounts(model: model, link: link, agent: agent, work: work, source: source)
                        .id(link.accessVisit).id(outcome.seq)
                }
            } else if agent.status.needsOwner {
                Text(agent.ask)
                    .font(look.ui(DashboardMetrics.bodyFont))
                    .foregroundStyle(Quiet.on ? look.body : look.tone(agent.status).text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            steps(look, folded: compact)
            if detail.request == nil, let action = link.action(for: agent) {
                AgentsActionButton(model: model, link: link, action: action)
            } else if detail.request == nil, result != nil, agent.lastTurn?.eligibleFailure != nil {
                AgentsSetAside(model: model, agent: agent)
            }
            footer(look, agent)
                .onGeometryChange(for: Place.self) { Place(frame: $0.frame(in: .named(AgentsID.scroll)), visible: visible) } action: { [link] in
                    link.saw(.buttons, $0.frame, in: $0.visible)
                }
            if detail.request != nil {
                // Under the buttons, quiet: why they do not take a click yet. Its line is always there while a request
                // shows, so arming never changes the block's height (at the foot of a scrolled page, a shorter block
                // would move, start its delay again, and grow back).
                let note = waitNote()
                Text(note ?? " ").font(look.ui(12)).foregroundStyle(look.muted).padding(.top, -8)
                    .opacity(note == nil ? 0 : 1)
                    .accessibilityHidden(note == nil)
                    .accessibilityIdentifier("\(AgentsID.monitor).wait")
            }
        }
        .padding(14)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AgentsID.monitor)
        .onChange(of: target) {
            folded = nil
            handoff = nil
        }
        .onDisappear {
            folded = nil
            handoff = nil
        }
        .task(id: detail.request?.live) {
            displayed = nil
            guard let follow = detail.request?.live,
                  let connection = follow.target.displayedConnection(in: model, link: link),
                  let generation = await connection.chatActionGeneration, !Task.isCancelled,
                  follow.target.current(in: model, link: link) === connection else { return }
            displayed = (follow, generation)
            link.arming.restart()
        }
    }

    private func header(_ look: DashboardLook, agent: DashboardAgent, facts: AgentsDetailFacts?,
                        callout: Bool, result: String?, target: AgentsMonitorFold?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            DashboardAgentMark(id: agent.id, look: look)
                .overlay {
                    if let request = detail.request, let displayed, displayed.follow == request.live,
                       request.commandKeys != nil, !link.arming.tooTall,
                       !link.isSending(request.requestID, of: agent) {
                        AgentsApprovalKeys(model: model, link: link, agent: agent, request: request,
                                           generation: displayed.generation)
                            .frame(width: DashboardMetrics.tile, height: DashboardMetrics.tile)
                    }
                }
            VStack(alignment: .leading, spacing: 0) {
                Text(agent.name).font(look.ui(DashboardMetrics.nameFont, .medium)).foregroundStyle(look.strong).lineLimit(1)
                Text(verbatim: callout ? agent.model : role(agent, harness: facts?.harness))
                    .font(look.ui(12.5)).foregroundStyle(look.muted)
                    .lineLimit(facts == nil ? 1 : nil)
                    .accessibilityIdentifier("agents.facts.role")
                if let project = agent.project {
                    AgentsProjectLink(model: model, link: link, agent: agent, project: project,
                                      callout: callout, viewport: visible)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // A read/unread dot cannot distinguish a completed turn from a stopped one.
            if result == nil || agent.status == .failed {
                DashboardBadge(status: agent.status, look: look)
            }
            if let target {
                toggle(target, expanding: false) {
                    Image(systemName: "chevron.up").font(look.ui(12, .medium)).foregroundStyle(look.muted)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                        .accessibilityLabel("Collapse agent monitor")
                }
            }
        }
    }

    private func toggle<Label: View>(_ target: AgentsMonitorFold, expanding: Bool,
                                     @ViewBuilder label: () -> Label) -> some View {
        Button {
            guard expanding == (folded == target), target == AgentsMonitorFold(detail, model: model, link: link)
            else { return }
            toggleFocused = false
            handoff = target
            folded = expanding ? nil : target
        } label: { label() }
        .buttonStyle(.plain)
        .focusable()
        .focused($toggleFocused)
        .help(expanding ? "Expand agent monitor" : "Collapse agent monitor")
        .accessibilityIdentifier(AgentsID.monitor + (expanding ? ".expand" : ".collapse"))
        .onAppear {
            if handoff == target {
                toggleFocused = true
                handoff = nil
            }
        }
    }

    /// Why the request's buttons take no click yet, while they show; nil when they do, or do not show.
    private func waitNote() -> String? {
        guard let request = detail.request, !request.readOnly, request.why == nil, !request.buttons.isEmpty else { return nil }
        guard !link.isSending(request.requestID, of: detail.agent), !link.arming.tooTall, !link.isArmed(request, of: detail.agent) else { return nil }
        return link.arming.inView ? "Ready in a moment." : "Scroll so all of the request shows."
    }

    /// The buttons of the request (or "Sending…", or the way to its chat), what happened to the last click, and "Log".
    private func footer(_ look: DashboardLook, _ agent: DashboardAgent) -> some View {
            HStack(spacing: 8) {
                if let request = detail.request {
                    if link.isSending(request.requestID, of: agent) {
                        Text("Sending…").font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.muted)
                            .accessibilityIdentifier("\(AgentsID.monitor).sending")
                    } else if request.readOnly {
                        DashboardSmallButton(title: "Answer it in the chat", look: look, primary: true) { model.openChat(agent) }
                            .accessibilityIdentifier("\(AgentsID.monitor).answerInChat")
                    } else if link.arming.tooTall, request.why == nil {
                        // The tab is too short to show the request with its buttons: they could never be seen together.
                        DashboardSmallButton(title: "Answer it in the chat", look: look, primary: true) { model.openChat(agent) }
                            .accessibilityIdentifier("\(AgentsID.monitor).answerInChat")
                        Text("This tab is too short to show the request with its buttons.")
                            .font(look.ui(12.5)).foregroundStyle(look.muted).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("\(AgentsID.monitor).tooShort")
                    } else {
                        let generation = displayed?.follow == request.live ? displayed?.generation : nil
                        let armed = link.isArmed(request, of: agent) && (request.live == nil || generation != nil)
                        ForEach(request.buttons) { button in
                            AgentsAnswerButton(button: button, armed: armed, look: look) {
                                link.answer(button, request: request, of: agent, generation: generation)
                            }
                        }
                    }
                    if let why = request.why {
                        Text(why).font(look.ui(12.5)).foregroundStyle(look.amber).lineLimit(2)
                    } else if let failure = link.failure(of: request.requestID, of: agent) {
                        Text(failure).font(look.ui(12.5)).foregroundStyle(look.red).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("\(AgentsID.monitor).failure")
                    } else if let refusal = link.refusal(of: request.requestID, of: agent) {
                        Text(refusal).font(look.ui(12.5)).foregroundStyle(look.amber).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("\(AgentsID.monitor).refusal")
                    }
                } else if agent.status.needsOwner {
                    DashboardSmallButton(title: agent.status == .needsYou ? "Answer in its chat" : "Open its chat", look: look) { model.openChat(agent) }
                }
                Spacer(minLength: 0)
                Button {
                    model.openChat(agent)
                } label: {
                    HStack(spacing: 4) {
                        Text("Log")
                        Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
                    }
                    .font(look.ui(DashboardMetrics.bodyFont))
                    .foregroundStyle(look.body)
                    .padding(.horizontal, 6)
                    .frame(height: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open its chat")
                .accessibilityIdentifier("\(AgentsID.monitor).log")
            }
    }

    /// "Opus 5.5 on Home Mac", as the web's role line.
    private func role(_ agent: DashboardAgent, harness: String?) -> String {
        let host = agent.project?.machine ?? link.chat?.chip(ofHost: agent.hostID)?.name ?? agent.hostID
        guard !host.isEmpty else { return agent.model }
        if let harness, harness != agent.model { return "\(agent.model) · \(harness) on \(host)" }
        return "\(agent.model) on \(host)"
    }

    @ViewBuilder
    private func steps(_ look: DashboardLook, folded: Bool) -> some View {
        let source = link.toolSource(detail.agent)
        if folded && (source == nil || detail.steps.isEmpty) {
            EmptyView()
        } else if link.chat == nil {
            // Before the page finds its window's chats (its first drawing): no word that may not hold.
            EmptyView()
        } else if detail.request?.follow != nil {
            if model.layout() != .notion, let machine = detail.agent.project?.machine {
                // A narrow header can truncate the machine name just before the decision.
                Text("Waiting for your answer on \(machine).")
                    .font(look.ui(12.5))
                    .foregroundStyle(look.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("\(AgentsID.monitor).waitingHost")
            }
        } else if !detail.known || source == nil {
            Text("Open its chat beside this tab to follow its steps live.")
                .font(look.ui(12.5))
                .foregroundStyle(look.muted)
                .fixedSize(horizontal: false, vertical: true)
        } else if detail.steps.isEmpty {
            Text("No tool calls in the loaded history.").font(look.ui(12.5)).foregroundStyle(look.muted)
        } else if let source {
            AgentsSteps(model: model, link: link, detail: detail, choices: detail.steps.map {
                AgentsStepChoice(step: $0, source: source, visit: link.accessVisit)
            }, folded: folded)
                .id(source.id)
                .id(link.accessVisit)
        }
    }
}

/// A step's mark: its tool, or a turning arc while it runs.
struct AgentsStepMark: View {
    let step: AgentsStep
    let look: DashboardLook

    var body: some View {
        Group {
            if step.activity.running {
                DashboardGlyph(icon: .spinner, size: 13, color: look.accent, line: 1.5)
            } else {
                Image(systemName: step.tool.symbol).font(.system(size: 11, weight: .regular)).foregroundStyle(look.muted)
            }
        }
        .frame(width: 20, height: 20)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(look.wash))
    }
}

/// The request, whole, as the chat's card draws it: its title and when it came, the detail line, the input that runs
/// with the content or the change under it (wrapped, and scrolled past `DashboardAgentsMetrics.boxMost`; never cut), the
/// engine's server, and the card's notes. A short input of one line sits on the title's line, as the web's. An input
/// too long for the page is not drawn at all: the block sends to its chat.
struct AgentsRequestBox: View {
    @ObservedObject var model: DashboardModel
    let request: AgentsRequest
    var machine: String? = nil
    /// The height of the input's text laid out at the box's width.
    @State private var textHeight: CGFloat = 0

    var body: some View {
        let look = model.look
        if model.layout() == .notion {
            NotionCallout(tone: .orange) {
                Image(systemName: "hand.raised")
            } content: {
                contents(look, callout: true)
            }
            .notionTokens(look.tokens)
        } else {
            contents(look, callout: false)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(look.well))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
        }
    }

    private func contents(_ look: DashboardLook, callout: Bool) -> some View {
        let summary = request.summary
        return VStack(alignment: .leading, spacing: 6) {
            if callout || request.readOnly || summary.body != nil || summary.box.isEmpty || summary.box.contains("\n") {
                if callout {
                    if let machine {
                        Text(verbatim: "\(request.title) on \(machine)")
                            .fontWeight(.medium)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("\(AgentsID.monitor).waitingHost")
                    } else {
                        Text(verbatim: request.title).fontWeight(.medium)
                    }
                    timestamp(look)
                } else {
                    head(look, inline: false)
                }
                if let detail = summary.detail { detailLine(detail, look) }
                if request.readOnly {
                    Text("Its input is too long to show here (\(request.lineCount) lines): read it whole in its chat, and answer it there.")
                        .font(look.ui(12.5))
                        .foregroundStyle(look.amber)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("\(AgentsID.monitor).readOnly")
                } else if !summary.box.isEmpty || summary.body != nil {
                    input(look)
                }
            } else {
                // A short input of one line sits on the title's line when it fits there whole; else under it.
                ViewThatFits(in: .horizontal) {
                    VStack(alignment: .leading, spacing: 6) {
                        head(look, inline: true)
                        if let detail = summary.detail { detailLine(detail, look) }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        head(look, inline: false)
                        if let detail = summary.detail { detailLine(detail, look) }
                        input(look)
                    }
                }
            }
            if textHeight > DashboardAgentsMetrics.boxMost {
                Text("\(request.lineCount) lines: scroll to read all").font(look.ui(12)).foregroundStyle(look.muted)
            }
            if let server = request.server {
                Text(verbatim: server).font(look.ui(DashboardMetrics.bodyFont, .semibold)).foregroundStyle(look.strong)
            }
            ForEach(request.notes, id: \.self) { note in
                Text(note).font(look.ui(12)).foregroundStyle(look.amber).fixedSize(horizontal: false, vertical: true)
            }
            if let note = request.denyNote {
                Text(verbatim: note).font(look.ui(12)).foregroundStyle(look.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The agent's words about the call, under the title.
    private func detailLine(_ detail: String, _ look: DashboardLook) -> some View {
        Text(verbatim: detail)
            .font(look.ui(12.5))
            .foregroundStyle(look.muted)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("\(AgentsID.monitor).detail")
    }

    /// The title's line: the mark, the title, the input when `inline`, and when it came.
    private func head(_ look: DashboardLook, inline: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: request.boxIsCommand ? "terminal" : request.summary.body != nil ? "doc.text" : "questionmark.bubble")
                .font(.system(size: 11))
                .foregroundStyle(look.muted)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.wash))
            Text(verbatim: request.title)
                .font(look.ui(DashboardMetrics.bodyFont, .medium))
                .foregroundStyle(look.strong)
                .fixedSize(horizontal: inline, vertical: true)
            if inline {
                Text(Self.text(of: request.summary, look: look))
                    .font(look.mono(12))
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(look.wash))
                    .accessibilityIdentifier("\(AgentsID.monitor).input")
            } else {
                Spacer(minLength: 0)
            }
            timestamp(look)
        }
    }

    @ViewBuilder private func timestamp(_ look: DashboardLook) -> some View {
        if let at = request.atMs {
            Text(model.clock(of: Date(timeIntervalSince1970: Double(at) / 1000)))
                .font(look.ui(12.5)).monospacedDigit().foregroundStyle(look.muted)
        }
    }

    /// The input whole, wrapped, scrolled past `DashboardAgentsMetrics.boxMost`.
    private func input(_ look: DashboardLook) -> some View {
        ScrollView(.vertical) {
            Text(Self.text(of: request.summary, look: look))
                .font(look.mono(12))
                .lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
        }
        .scrollIndicators(.automatic)
        .frame(height: min(max(textHeight, 16), DashboardAgentsMetrics.boxMost))
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(look.wash))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.plain(of: request.summary)))
        .accessibilityIdentifier("\(AgentsID.monitor).input")
    }

    /// What the box says, as the chat's card writes it: "$ " before a command, then the input, then what is under it
    /// after an empty line.
    static func plain(of summary: ApprovalSummary) -> String {
        (summary.boxIsCommand ? "$ " : "") + summary.box + (summary.body.map { "\n\n" + $0 } ?? "")
    }

    /// The same in the card's colors: the prompt in the warm color, the input in the body's, what is under it softer.
    static func text(of summary: ApprovalSummary, look: DashboardLook) -> AttributedString {
        var result = AttributedString()
        if summary.boxIsCommand {
            var prompt = AttributedString("$ ")
            prompt.foregroundColor = look.amber.opacity(0.75)
            result += prompt
        }
        var box = AttributedString(summary.box)
        box.foregroundColor = look.body
        result += box
        if let body = summary.body {
            var under = AttributedString("\n\n" + body)
            under.foregroundColor = look.muted
            result += under
        }
        return result
    }
}

/// A button of the request: the chat card's "Allow" look (the text behind) or its "Deny" look (the card's fill).
private struct AgentsAnswerButton: View {
    let button: AgentsRequestButton
    /// The request has been on the screen long enough to be read.
    let armed: Bool
    let look: DashboardLook
    let action: () -> Void

    var body: some View {
        DashboardSmallButton(title: button.title, look: look, primary: button.allows, action: action)
            .disabled(!button.enabled || !armed)
            .opacity(button.enabled ? 1 : 0.4)
            .accessibilityIdentifier("\(AgentsID.monitor).\(button.id)")
    }
}

// MARK: - The tools

/// The tools of the agent's known calls: how often, and when last; the agent and its family to switch between.
struct AgentsTools: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink
    let state: DashboardState
    let front: DashboardAgent
    let detail: AgentsDetail
    let select: @MainActor (DashboardAgent) -> Void
    @Environment(\.layoutDirection) private var layout
    @FocusState private var focused: String?
    @State private var visible = false

    var body: some View {
        let look = model.look
        let source = link.toolSource(front)
        let calls = detail.tools.reduce(0) { $0 + $1.calls }
        let running = detail.tools.reduce(0) { $0 + $1.running }
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                DashboardGlyph(icon: .sparkle, size: 14, color: look.strong)
                Text("Tools").font(look.ui(DashboardMetrics.blockTitleFont, .medium)).foregroundStyle(look.strong)
                Spacer(minLength: 8)
                if detail.known, source != nil {
                    Text("\(detail.tools.count == 1 ? "1 tool" : "\(detail.tools.count) tools") · \(calls == 1 ? "1 call" : "\(calls) calls")")
                        .font(look.ui(DashboardMetrics.bodyFont)).monospacedDigit().foregroundStyle(look.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if detail.known, source != nil {
                Text("\(running) running · Loaded history only. Current permissions may differ.")
                    .font(look.ui(DashboardMetrics.smallFont))
                    .foregroundStyle(running > 0 ? look.accent : look.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("\(running) running, \(calls == 1 ? "1 loaded call" : "\(calls) loaded calls"). Current permissions may differ.")
                    .accessibilityIdentifier("dashboard.agents.activity")
            }
            family(look)
            if link.chat == nil {
                EmptyView()
            } else if !detail.known {
                Text("Live tool activity appears here while the chat is open beside this tab.")
                    .font(look.ui(12.5)).foregroundStyle(look.muted)
                if !model.isFixture, detail.request == nil, front.status != .needsYou,
                   let work = model.registeredApp()?.work, model.owner?.work === work {
                    AgentsRecentCalls(model: model, link: link, agent: front, updates: work.objectWillChange)
                }
            } else if let source {
                AgentsGraph(model: model, agent: front, tools: detail.tools, source: source,
                            current: { link.showsTools(source.id, in: model) })
                    .id(source.id)
            } else {
                Text("No verified tool history is loaded.").font(look.ui(12.5)).foregroundStyle(look.muted)
            }
            AgentsToolAccess(model: model, link: link, agent: front)
            if !model.isFixture, detail.request == nil, front.status != .needsYou,
               let work = model.registeredApp()?.work, model.owner?.work === work {
                AgentsProjectTools(model: model, link: link, work: work, agent: front)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AgentsID.tools)
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            focused = nil
        }
    }

    /// The agent's lead and the agents it started, to switch the block between them.
    @ViewBuilder
    private func family(_ look: DashboardLook) -> some View {
        if let lead = AgentsData.lead(of: front.id, in: state), !lead.children.isEmpty {
            let team = AgentsFamily(lead: lead, front: front, model: model, link: link)
            DashboardFlow(spacing: 6) {
                ForEach(team.members) { member in
                    Button {
                        _ = choose(member, in: team)
                    } label: {
                        HStack(spacing: 7) {
                            DashboardAgentMark(id: member.id, look: look, size: 20)
                            Text(member.id == lead.id ? lead.name : member.name).font(look.ui(DashboardMetrics.bodyFont)).lineLimit(1)
                        }
                        .foregroundStyle(member.id == front.id ? look.strong : look.body)
                        .padding(.leading, 4)
                        .padding(.trailing, 9)
                        .frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(member.id == front.id ? look.control : look.card))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(focused == member.id ? look.accent : look.hairline, lineWidth: focused == member.id ? 1.5 : 0.5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.destination(for: member) == nil)
                    .focusable()
                    .focused($focused, equals: member.id)
                    .accessibilityLabel("Switch to \(member.name)")
                    .accessibilityAddTraits(member.id == front.id ? .isSelected : [])
                    .accessibilityIdentifier("dashboard.agents.member.\(member.id)")
                }
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { key in
                guard let member = team.neighbor(of: focused, key: key.key, modifiers: key.modifiers, rtl: layout == .rightToLeft),
                      choose(member, in: team) else { return .ignored }
                return .handled
            }
            .onDisappear { focused = nil }
        }
    }

    private func choose(_ member: DashboardAgent, in team: AgentsFamily) -> Bool {
        guard visible, team.canSelect(member, model: model, link: link) else { return false }
        select(member)
        focused = member.id
        return true
    }
}

/// The graph: the agent in the middle, its tools at both sides, each joined to it by the line.
private struct AgentsGraph: View {
    @ObservedObject var model: DashboardModel
    let agent: DashboardAgent
    let tools: [AgentsTool]
    let source: AgentsToolSource
    let current: () -> Bool
    @State private var opened: AgentsToolKind?
    @State private var returning: AgentsToolKind?
    @FocusState private var focused: AgentsToolKind?

    var body: some View {
        if let opened {
            AgentsToolCalls(model: model, kind: opened, calls: source.calls(of: opened, model: model),
                            clock: AgentsToolClock(source, in: model)) {
                returning = opened
                self.opened = nil
            }
        } else if tools.isEmpty {
            Text("No tool calls in the loaded history.").font(model.look.ui(12.5)).foregroundStyle(model.look.muted)
        } else {
            ViewThatFits(in: .horizontal) {
                graph.frame(minWidth: 2 * DashboardAgentsMetrics.toolWidth + DashboardAgentsMetrics.centerLeast + 2 * DashboardAgentsMetrics.toolBridge)
                VStack(spacing: DashboardAgentsMetrics.toolGap) {
                    middle(model.look)
                    column(tools, look: model.look)
                }
            }
        }
    }

    private var graph: some View {
        let look = model.look
        let left = Array(tools.prefix((tools.count + 1) / 2))
        let right = Array(tools.dropFirst((tools.count + 1) / 2))
        let rows = max(left.count, right.count, 1)
        let height = max(DashboardAgentsMetrics.cardHeight,
                         CGFloat(rows) * DashboardAgentsMetrics.toolTile + CGFloat(rows - 1) * DashboardAgentsMetrics.toolGap)
        return GeometryReader { room in
            let width = room.size.width
            let tile = DashboardAgentsMetrics.toolWidth
            let center = max(DashboardAgentsMetrics.centerLeast,
                             min(DashboardAgentsMetrics.toolCenter, width - 2 * (tile + DashboardAgentsMetrics.toolBridge)))
            let centerX = (width - center) / 2
            ZStack(alignment: .topLeading) {
                lines(left: left, right: right, width: width, center: center, tile: tile, height: height)
                    .stroke(look.hairline, lineWidth: 1.5)
                if tools.contains(where: { $0.running > 0 }) {
                    lines(left: left, right: right, width: width, center: center, tile: tile, height: height, running: true)
                        .stroke(look.accent, lineWidth: 1.5)
                }
                column(left, look: look).frame(width: tile).position(x: tile / 2, y: height / 2)
                if !right.isEmpty {
                    column(right, look: look).frame(width: tile).position(x: width - tile / 2, y: height / 2)
                }
                middle(look).frame(width: center).position(x: centerX + center / 2, y: height / 2)
            }
        }
        .frame(height: height)
    }

    private func column(_ tools: [AgentsTool], look: DashboardLook) -> some View {
        VStack(spacing: DashboardAgentsMetrics.toolGap) {
            ForEach(tools, id: \.kind) { tool in
                let name = AgentsToolCall.name(tool.kind)
                Button {
                    if current() { opened = tool.kind }
                } label: {
                    tile(tool, name: name, look: look)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show loaded calls for \(name), \(tool.calls)")
                .accessibilityValue(tool.summary)
                .accessibilityIdentifier("dashboard.agents.tool.\(self.tools.firstIndex(of: tool) ?? 0)")
                .focused($focused, equals: tool.kind)
                .onAppear {
                    if returning == tool.kind {
                        focused = tool.kind
                        returning = nil
                    }
                }
            }
        }
    }

    private func tile(_ tool: AgentsTool, name: String, look: DashboardLook) -> some View {
        HStack(spacing: 8) {
            Image(systemName: tool.kind.symbol).font(.system(size: 11)).foregroundStyle(look.muted).frame(width: 16)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(verbatim: name).font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.strong).lineLimit(1)
                    Spacer(minLength: 2)
                    Text("\(tool.calls)×").font(look.ui(11.5)).monospacedDigit().foregroundStyle(look.muted)
                }
                Text(verbatim: tool.summary).font(look.ui(11.5)).lineLimit(1)
                    .foregroundStyle(tool.running > 0 ? look.accent : tool.latest.failed ? look.red : look.muted)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: DashboardAgentsMetrics.toolTile)
        .dashboardCard(look, radius: 9)
        .contentShape(Rectangle())
    }

    private func middle(_ look: DashboardLook) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                DashboardAgentMark(id: agent.id, look: look, size: 22)
                VStack(alignment: .leading, spacing: 0) {
                    Text(agent.name).font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong).lineLimit(1)
                    Text(agent.model).font(look.ui(11.5)).foregroundStyle(look.muted).lineLimit(1)
                }
            }
            DashboardBadge(status: agent.status, look: look)
            Text(agent.task).font(look.ui(12.5)).foregroundStyle(look.body).lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCard(look, radius: 10)
    }

    /// From each tile to a bus beside the middle card, and the bus into it.
    private func lines(left: [AgentsTool], right: [AgentsTool], width: CGFloat, center: CGFloat, tile: CGFloat, height: CGFloat, running: Bool = false) -> Path {
        Path { path in
            let midY = height / 2
            let centerX = (width - center) / 2
            func y(_ index: Int, of count: Int) -> CGFloat {
                let column = CGFloat(count) * DashboardAgentsMetrics.toolTile + CGFloat(max(0, count - 1)) * DashboardAgentsMetrics.toolGap
                return (height - column) / 2 + CGFloat(index) * (DashboardAgentsMetrics.toolTile + DashboardAgentsMetrics.toolGap) + DashboardAgentsMetrics.toolTile / 2
            }
            let leftBus = (tile + centerX) / 2
            for index in left.indices where !running || left[index].running > 0 {
                path.move(to: CGPoint(x: tile, y: y(index, of: left.count)))
                path.addLine(to: CGPoint(x: leftBus, y: y(index, of: left.count)))
                path.addLine(to: CGPoint(x: leftBus, y: midY))
            }
            if left.contains(where: { !running || $0.running > 0 }) {
                path.move(to: CGPoint(x: leftBus, y: midY))
                path.addLine(to: CGPoint(x: centerX, y: midY))
            }
            let rightEdge = width - tile
            let rightBus = (centerX + center + rightEdge) / 2
            for index in right.indices where !running || right[index].running > 0 {
                path.move(to: CGPoint(x: rightEdge, y: y(index, of: right.count)))
                path.addLine(to: CGPoint(x: rightBus, y: y(index, of: right.count)))
                path.addLine(to: CGPoint(x: rightBus, y: midY))
            }
            if right.contains(where: { !running || $0.running > 0 }) {
                path.move(to: CGPoint(x: rightBus, y: midY))
                path.addLine(to: CGPoint(x: centerX + center, y: midY))
            }
        }
    }
}
