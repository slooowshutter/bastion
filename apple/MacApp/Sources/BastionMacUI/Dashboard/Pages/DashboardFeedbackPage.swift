import BastionKit
import SwiftUI

// Card A1002. The Dashboard's page "Feedback" (CONTRACTS-10.md 7.2): what the
// agents told the owner with `send_feedback`, a tool they missed, a screen or
// flow that got in their way, an error. Over the page, the filter by kind and
// the filter by state (New first) and Refresh. On the left the rows, newest
// first, the reports of one kind and title as one row with their count. On
// the right the row in front: its kind, title and state, Accept and Drop
// for all of its reports, then each report whole: its details, the agent, the
// model, the project and the workspace, its date, and "Open chat" while the
// chat can be shown. Its data and actions: `DashboardFeedbackData.swift`.

extension DashboardPage {
    static let feedback = DashboardPage(id: .feedback, title: "Feedback") { model in AnyView(DashboardFeedbackPage(model: model)) }
}

/// The ids that the tests and the pictures find the parts by.
enum DashboardFeedbackID {
    static let page = "dashboard.page.feedback"
    static let list = "feedback-list"
    static let front = "feedback-item"
    static let empty = "feedback-empty"
    static let refresh = "feedback.refresh"
    static let accept = "feedback.accept"
    static let drop = "feedback.drop"
    static let status = "feedback.status"
    static func kind(_ filter: DashboardFeedbackKindFilter) -> String { "feedback.kind.\(filter)" }
    static func state(_ filter: DashboardFeedbackStateFilter) -> String { "feedback.state.\(filter)" }
    static func row(_ key: DashboardFeedbackGroup.Key) -> String { "feedback.row.\(key.kind.rawValue).\(key.title)" }
    static func openChat(_ key: DashboardRowKey) -> String { "feedback.openChat.\(key.hostID).\(key.id)" }
}

/// The names the page shows for the IDs of a report, from what the app holds of its host.
@MainActor
struct DashboardFeedbackNames {
    let hosts: [String: WorkHost]
    /// The last model lists of each host.
    let lists: ModelLists

    init(_ hosts: [WorkHost], lists: ModelLists = ModelLists()) {
        self.hosts = Dictionary(hosts.map { ($0.chip.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.lists = lists
    }

    /// More than one Mac: each report says on which.
    var manyMacs: Bool { hosts.count > 1 }

    func mac(_ report: DashboardFeedbackReport) -> String { hosts[report.id.hostID]?.chip.name ?? "A Mac Bastion no longer knows" }

    /// The registry's name of the agent, else the kinds table's.
    func agent(_ report: DashboardFeedbackReport) -> String {
        let id = report.feedback.agent
        return id.isEmpty ? "An agent" : PairSheetModel.shown(AgentKinds.name(ofAgent: id, in: hosts[report.id.hostID]?.work.agents ?? []))
    }

    /// The model as the picker names it ("Opus 5.5"); a chat with none ran the agent's default.
    func model(_ report: DashboardFeedbackReport) -> String {
        PairSheetModel.shown(lists.name(of: report.feedback.model, agent: report.feedback.agent, host: report.id.hostID))
    }

    func project(_ report: DashboardFeedbackReport) -> String? {
        let id = report.feedback.projectID
        return hosts[report.id.hostID]?.work.projects.first { $0.projectID == id }.map { PairSheetModel.shown($0.name) }
    }

    /// The workspace's name, "archived" after it when it is; nil when the host no longer has it.
    func workspace(_ report: DashboardFeedbackReport) -> String? {
        let id = report.feedback.workspaceID
        guard let workspace = hosts[report.id.hostID]?.work.workspaces.first(where: { $0.workspaceID == id }) else { return nil }
        let name = PairSheetModel.shown(workspace.label)
        return WorkController.isArchived(workspace) ? "\(name), archived" : name
    }

    /// True while the host still lists the chat (its workspace may be archived).
    func chatExists(_ report: DashboardFeedbackReport) -> Bool {
        hosts[report.id.hostID]?.work.chats.contains { $0.chatID == report.feedback.chatID } ?? false
    }

    /// Under a row's title: its kind, then its workspace, or how many it came from.
    func origin(_ group: DashboardFeedbackGroup) -> String {
        let kind = DashboardFeedbackWords.kind(group.id.kind)
        let places = Set(group.reports.map { workspace($0) ?? project($0) ?? "" })
        if group.count > 1, places.count > 1 { return "\(kind), from \(places.count) workspaces" }
        guard let first = group.reports.first, let place = workspace(first) ?? project(first) else { return kind }
        return "\(kind), \(place)"
    }
}

struct DashboardFeedbackPage: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        Group {
            if let commands = DashboardCommands.of(model) {
                DashboardFeedbackBody(model: model, feedback: DashboardFeedback.of(model), names: DashboardFeedbackNames(commands.hosts(), lists: commands.modelLists()))
            } else {
                // No app yet, and not the fixture: nothing made up (card A974).
                DashboardNotConnected(look: model.look)
            }
        }
        .accessibilityIdentifier(DashboardFeedbackID.page)
    }
}

private struct DashboardFeedbackBody: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var feedback: DashboardFeedback
    let names: DashboardFeedbackNames

    var body: some View {
        let look = model.look
        let groups = feedback.groups
        let front = feedback.front
        DashboardTwoPanes(look: look, isEmpty: groups.isEmpty) {
            FeedbackTop(model: model, feedback: feedback)
        } list: {
            FeedbackList(model: model, feedback: feedback, names: names, groups: groups, front: front?.id)
        } front: {
            if let front {
                FeedbackFront(model: model, feedback: feedback, names: names, group: front)
                    .id(front.id)
                    .accessibilityIdentifier(DashboardFeedbackID.front)
            }
        } empty: {
            FeedbackEmpty(model: model, feedback: feedback)
        }
        .onAppear { feedback.refresh() }
        .onChange(of: model.forward) { _, _ in feedback.refresh() }
        .onChange(of: model.appGeneration) { _, _ in feedback.refresh() }
    }
}

// MARK: - The bar: the filters and Refresh

private struct FeedbackTop: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var feedback: DashboardFeedback

    var body: some View {
        let look = model.look
        let refresh = DashboardRefreshButton(look: look, isLoading: feedback.lists.isLoading, id: DashboardFeedbackID.refresh) { feedback.refresh(again: true) }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                kinds(look)
                Spacer(minLength: 12)
                states(look)
                refresh
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    kinds(look)
                    Spacer(minLength: 12)
                    refresh
                }
                states(look)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Spacer(minLength: 0)
                    refresh
                }
                ScrollView(.horizontal, showsIndicators: false) { kinds(look) }
                ScrollView(.horizontal, showsIndicators: false) { states(look) }
            }
        }
        .frame(minHeight: 32)
    }

    private func kinds(_ look: DashboardLook) -> some View {
        DashboardSegments(
            look: look, values: DashboardFeedbackKindFilter.allCases, selection: feedback.kind, label: \.label, count: { feedback.count($0) },
            id: DashboardFeedbackID.kind
        ) { kind in
            feedback.kind = kind
            feedback.filtered()
        }
        .accessibilityLabel("Kind")
    }

    private func states(_ look: DashboardLook) -> some View {
        DashboardSegments(
            look: look, values: DashboardFeedbackStateFilter.allCases, selection: feedback.state, label: \.label, count: { feedback.count($0) },
            id: DashboardFeedbackID.state
        ) { state in
            feedback.state = state
            feedback.filtered()
        }
        .accessibilityLabel("State")
    }
}

// MARK: - The list

private struct FeedbackList: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var feedback: DashboardFeedback
    let names: DashboardFeedbackNames
    let groups: [DashboardFeedbackGroup]
    let front: DashboardFeedbackGroup.Key?

    var body: some View {
        let look = model.look
        let notes = feedback.lists.notes("feedback")
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                if !notes.isEmpty {
                    DashboardHostNotes(notes: notes, look: look).padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 6)
                }
                ForEach(groups) { group in
                    FeedbackRow(model: model, feedback: feedback, names: names, group: group, isOn: group.id == front)
                        .id(group.id)
                }
            }
            .padding(6)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            // A row that came in front by itself (the one before it left) is brought into view.
            .onChange(of: feedback.advanced) { _, key in
                if let key { withAnimation(Motion.moves ? .easeOut(duration: 0.2) : nil) { proxy.scrollTo(key) } }
            }
        }
        .accessibilityIdentifier(DashboardFeedbackID.list)
    }
}

/// One row: its kind's mark, its title, its kind and where it came from; its age, and its count when more than one
/// report makes it.
private struct FeedbackRow: View {
    @ObservedObject var model: DashboardModel
    let feedback: DashboardFeedback
    let names: DashboardFeedbackNames
    let group: DashboardFeedbackGroup
    let isOn: Bool
    @State private var hovering = false

    var body: some View {
        let look = model.look
        Button {
            feedback.pick(group.id)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                FeedbackKindMark(kind: group.id.kind, look: look, size: 22).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title)
                        .font(look.ui(13)).foregroundStyle(look.strong)
                        .lineLimit(2).lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(names.origin(group))
                        .font(look.ui(12)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 5) {
                    Text(DashboardDates.ago(group.newestMs, in: model)).font(look.ui(12)).monospacedDigit().foregroundStyle(look.soft).fixedSize()
                    if group.count > 1 {
                        Text("\(group.count)")
                            .font(look.ui(11.5, .medium)).monospacedDigit().foregroundStyle(look.ink)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 20, minHeight: 18)
                            .background(Capsule().fill(Color(look.tokens.text, alpha: 0.1)))
                            .help("\(group.count) reports with this title")
                    }
                }
                .padding(.top, 1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dashboardRow(look, isOn: isOn, hovering: hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(group.count > 1 ? "\(group.title), \(group.count) reports" : group.title)
        .accessibilityIdentifier(DashboardFeedbackID.row(group.id))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A kind's mark on its tile: an error in the color of what failed, the others quiet.
private struct FeedbackKindMark: View {
    let kind: BNFeedbackKind
    let look: DashboardLook
    let size: CGFloat

    var body: some View {
        Image(systemName: DashboardFeedbackWords.glyph(kind))
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(kind == .error ? look.red : look.body)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .fill(kind == .error ? Color(DashboardLook.red, alpha: 0.14) : look.wash))
            .accessibilityHidden(true)
    }
}

// MARK: - The row in front

private struct FeedbackFront: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var feedback: DashboardFeedback
    let names: DashboardFeedbackNames
    let group: DashboardFeedbackGroup
    /// A row that came in front by itself, as the one before it left: its buttons wait a moment.
    @State private var holding: Bool

    init(model: DashboardModel, feedback: DashboardFeedback, names: DashboardFeedbackNames, group: DashboardFeedbackGroup) {
        self.model = model
        self.feedback = feedback
        self.names = names
        self.group = group
        _holding = State(initialValue: feedback.advanced == group.id)
    }

    var body: some View {
        let look = model.look
        DashboardFrontColumn {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    FeedbackKindMark(kind: group.id.kind, look: look, size: 22)
                    Text(DashboardFeedbackWords.kind(group.id.kind)).font(look.ui(13, .medium)).foregroundStyle(look.strong)
                    FeedbackStateBadge(group: group, look: look)
                    Spacer(minLength: 0)
                }
                Text(group.title)
                    .font(look.ui(18, .medium)).foregroundStyle(look.strong)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.top, 12)
                Text(sent)
                    .font(look.ui(12.5)).foregroundStyle(look.soft)
                    .padding(.top, 4)
                FeedbackDecision(model: model, feedback: feedback, group: group, holding: holding).padding(.top, 16)
                if group.count > 1 {
                    DashboardListHead(title: "Reports", count: group.count, look: look).padding(.leading, -10).padding(.top, 18)
                }
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(group.reports) { report in
                        FeedbackReportCard(model: model, feedback: feedback, names: names, report: report, mixed: !group.all(report.feedback.state))
                    }
                }
                .padding(.top, group.count > 1 ? 2 : 20)
            }
        }
        .task(id: group.id) {
            guard holding else { return }
            try? await Task.sleep(for: .seconds(DashboardFeedback.armDelay))
            guard !Task.isCancelled else { return }
            holding = false
            feedback.settled(group.id)
        }
    }

    /// "Sent 18m ago", "Sent 3 times, the last 18m ago".
    private var sent: String {
        let ago = DashboardDates.ago(group.newestMs, in: model)
        let when = ago == "Yesterday" || ago == "Just now" ? ago.lowercased() : ago
        return group.count == 1 ? "Sent \(when)" : "Sent \(group.count) times, the last \(when)"
    }
}

/// The state of a row: one word on its wash, or how its reports differ ("2 new, 1 accepted").
private struct FeedbackStateBadge: View {
    let group: DashboardFeedbackGroup
    let look: DashboardLook

    var body: some View {
        let states = Set(group.reports.map { DashboardFeedbackWords.state($0.feedback.state) })
        let accepted = group.all(.accepted)
        Text(states.count == 1 ? (states.first ?? "New") : DashboardFeedbackWords.states(group))
            .font(look.ui(DashboardMetrics.badgeFont))
            .foregroundStyle(accepted ? look.green : look.body)
            .padding(.horizontal, 7)
            .frame(height: DashboardMetrics.badgeHeight)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(accepted ? Color(DashboardLook.green, alpha: 0.14) : look.wash))
            .fixedSize()
    }
}

/// Accept and Drop, for every report of the row as it was drawn; under them what became of the last click.
private struct FeedbackDecision: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var feedback: DashboardFeedback
    let group: DashboardFeedbackGroup
    let holding: Bool

    var body: some View {
        let look = model.look
        let sending = feedback.sendingState(group)
        let failure = feedback.failure(group)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                FeedbackButton(
                    title: sending == .accepted ? "Sending…" : group.count > 1 ? "Accept all \(group.count)" : "Accept", solid: true,
                    isOn: sending == nil && !holding && !group.all(.accepted), isBusy: sending == .accepted, help: DashboardFeedbackWords.acceptHelp,
                    id: DashboardFeedbackID.accept, look: look
                ) { feedback.perform(.accepted, on: group) }
                FeedbackButton(
                    title: sending == .dropped ? "Sending…" : group.count > 1 ? "Drop all \(group.count)" : "Drop", solid: false,
                    isOn: sending == nil && !holding && !group.all(.dropped), isBusy: sending == .dropped, help: DashboardFeedbackWords.dropHelp,
                    id: DashboardFeedbackID.drop, look: look
                ) { feedback.perform(.dropped, on: group) }
                Spacer(minLength: 0)
            }
            if let failure {
                Text(failure)
                    .font(look.ui(12)).foregroundStyle(look.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(DashboardFeedbackID.status)
            }
        }
    }
}

/// A button of the decision: the light pill (Accept), or a word on the card with a hairline (Drop), 30 high, as the
/// buttons of "Needs you".
private struct FeedbackButton: View {
    let title: String
    let solid: Bool
    let isOn: Bool
    /// Its change is on its way: it says "Sending…", whole, and takes no click.
    let isBusy: Bool
    let help: String
    let id: String
    let look: DashboardLook
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let fill: Color = solid ? (hovering && isOn ? look.strong : look.ink) : look.card
        Button(action: action) {
            Text(title)
                .font(look.ui(13.5, .medium))
                .foregroundStyle(solid ? DashboardLook.mix(look.tokens.raised, 0.16, look.tokens.sheet) : look.strong)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(fill))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(solid ? Color.clear : (hovering && isOn ? look.hairlineStrong : look.hairline), lineWidth: 0.5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // A busy button keeps its look (a disabled one fades its words) and takes no click.
        .disabled(!isOn && !isBusy)
        .allowsHitTesting(isOn)
        .opacity(isOn || isBusy ? 1 : Theme.Chat.approvalOffOpacity)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityIdentifier(id)
    }
}

/// One report whole: what the agent wrote, then who sent it, from where and when, and the way to its chat.
private struct FeedbackReportCard: View {
    @ObservedObject var model: DashboardModel
    let feedback: DashboardFeedback
    let names: DashboardFeedbackNames
    let report: DashboardFeedbackReport
    /// The row's reports are not all in one state: this one says its own.
    let mixed: Bool

    var body: some View {
        let look = model.look
        let details = ChatRows.mark(report.feedback.details.trimmingCharacters(in: .whitespacesAndNewlines))
        VStack(alignment: .leading, spacing: 0) {
            Text(details.isEmpty ? "The agent wrote no details." : details)
                .font(look.ui(13)).foregroundStyle(details.isEmpty ? look.soft : look.ink)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            Rectangle().fill(look.line).frame(height: 0.5)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 7) {
                fact("Agent", names.agent(report), look)
                fact("Model", names.model(report), look)
                fact("Project", names.project(report), look)
                fact("Workspace", report.feedback.workspaceID.isEmpty ? "None: a chat with no workspace" : names.workspace(report), look)
                if names.manyMacs { fact("Mac", names.mac(report), look) }
                fact("Sent", DashboardDates.long(report.feedback.createdMs, in: model), look)
                if mixed { fact("State", DashboardFeedbackWords.state(report.feedback.state), look) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            HStack(spacing: 10) {
                if let agent = feedback.chat(of: report) {
                    DashboardGhostButton(title: "Open chat", glyph: "arrow.up.right", look: look, id: DashboardFeedbackID.openChat(report.id)) {
                        model.openChat(agent)
                    }
                } else {
                    Text(names.chatExists(report) ? "Its chat cannot be opened: its workspace is archived or moved." : "Its chat no longer exists.")
                        .font(look.ui(12)).foregroundStyle(look.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(look.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
        .shadow(color: look.shade(0.4), radius: 1, y: 1)
    }

    /// One line of facts: its label, quiet; its value, or "Not known on this Mac".
    private func fact(_ label: String, _ value: String?, _ look: DashboardLook) -> some View {
        GridRow {
            Text(label).font(look.ui(12.5)).foregroundStyle(look.soft)
            Text(value ?? "No longer on this Mac")
                .font(look.ui(13)).foregroundStyle(value == nil ? look.muted : look.strong)
                .lineLimit(1).truncationMode(.tail)
                .textSelection(.enabled)
                .gridColumnAlignment(.leading)
        }
    }
}

// MARK: - Nothing to list

private struct FeedbackEmpty: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var feedback: DashboardFeedback

    var body: some View {
        let look = model.look
        let loading = !feedback.lists.asked || (feedback.lists.isLoading && feedback.reports.isEmpty)
        let notes = feedback.lists.notes("feedback")
        let filtered = feedback.kind != .all || feedback.state != .new
        let words: (title: String, text: String) =
            loading
            ? ("Reading the feedback…", "Each connected Mac is asked for what its agents sent.")
            : feedback.reports.isEmpty
                ? ("No feedback yet", "When an agent misses a tool, trips over a screen or a flow, or hits an error, it tells you here.")
                : filtered
                    ? ("Nothing here", Self.nothing(kind: feedback.kind, state: feedback.state))
                    : ("No new feedback", "Every report of your agents was accepted or dropped. They show under Accepted and Dropped.")
        DashboardPaneEmpty(look: look, glyph: "tray", title: words.title, text: words.text, isLoading: loading) {
            VStack(spacing: 18) {
                if !loading, !feedback.reports.isEmpty, feedback.kind != .all || feedback.state != .all {
                    DashboardGhostButton(title: "Show all feedback", look: look, id: "feedback.showAll") {
                        feedback.kind = .all
                        feedback.state = .all
                        feedback.filtered()
                    }
                }
                if !notes.isEmpty && !loading {
                    DashboardHostNotes(notes: notes, look: look).frame(maxWidth: DashboardMetrics.emptyText)
                }
            }
            .padding(.top, 18)
        }
        .accessibilityIdentifier(DashboardFeedbackID.empty)
    }

    /// "No bad design feedback is accepted.", "No feedback is dropped.", "No error feedback."
    static func nothing(kind: DashboardFeedbackKindFilter, state: DashboardFeedbackStateFilter) -> String {
        let what = kind == .all ? "feedback" : "\(kind.label.lowercased()) feedback"
        return state == .all ? "No \(what)." : "No \(what) is \(state.label.lowercased())."
    }
}
