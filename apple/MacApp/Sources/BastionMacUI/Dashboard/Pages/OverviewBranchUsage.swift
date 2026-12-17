import AppKit
import BastionKit
import SwiftUI

/// The lead's cursor alone cannot detect a later turn in a child, including one
/// hidden by a filter. Verify the whole family against the original interval.
struct OverviewBranchTarget: Equatable {
    let row: OverviewTurnTarget
    let request: AgentBranchReport.Request
    private let members: [String: DashboardAgentTarget]
    private let branch: Data
    private let appID: ObjectIdentifier
    private let registration: Int
    private let forward: Int

    @MainActor init?(in model: DashboardModel, matching previous: Self? = nil) {
        guard let lead = model.openLead, !model.needsYou.cover.covered,
              let row = OverviewTurnTarget.targets([lead], in: model)[lead.id],
              row.identity.parent.isEmpty, row.identity.projectCreated > 0,
              BastionID.isValid(row.identity.project.projectID),
              let app = model.registeredApp(), let work = app.hosts[lead.hostID]?.work,
              let space = work.workspaces.first(where: { $0.workspaceID == lead.workspaceID }),
              let root = work.chats.first(where: { $0.chatID == lead.id }) else { return nil }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = model.timeZone
        let now = model.clock()
        if let previous {
            guard previous.request.matches(root: root, chats: work.chats, workspace: space, now: now, calendar: calendar)
            else { return nil }
            request = previous.request
        } else {
            guard let query = AgentBranchReport.Request(root: root, chats: work.chats, workspace: space, now: now, calendar: calendar)
            else { return nil }
            request = query
        }
        let ids = Set(request.chatIDs)
        let drawn = [lead] + lead.children
        guard drawn.count == ids.count, Set(drawn.map(\.id)) == ids else { return nil }
        let live = DashboardAgentTarget.targets(app.chat.hosts(), chat: app.chat, fixture: false)
        let members = model.agentTargets.filter { ids.contains($0.key) }
        for chat in work.chats where ids.contains(chat.chatID) {
            guard let target = members[chat.chatID], live[chat.chatID] == target, target.matches(chat),
                  target.project == row.identity.project, target.connection == row.identity.connection,
                  target.session.utf8.elementsEqual(chat.nativeSessionID.utf8), target.kind.utf8.elementsEqual(chat.agent.utf8),
                  app.chat.sampleState(chat.chatID) == nil,
                  !app.chat.follows.failed.contains(ChatKey(hostID: lead.hostID, chatID: chat.chatID)),
                  !app.chat.isBehind(ofChat: chat.chatID, onHost: lead.hostID) else { return nil }
            if let held = app.chat.heldState(ofChat: chat.chatID, onHost: lead.hostID) {
                guard target.matches(held.chat), held.lastSeq == chat.lastSeq, held.sessionState == chat.state else { return nil }
            }
        }
        self.row = row
        self.members = members
        branch = Data(space.branch.utf8)
        appID = ObjectIdentifier(app)
        registration = model.appGeneration
        forward = model.forward
        if let previous, self != previous { return nil }
    }

    /// Hit testing is safe at an action or reply, never in SwiftUI layout.
    @MainActor func current(in model: DashboardModel) -> Bool {
        guard let lead = model.openLead, row.current(lead, in: model) != nil else { return false }
        return Self(in: model, matching: self) != nil
    }
}

@MainActor @Observable
final class OverviewBranchUsage {
    private(set) var target: OverviewBranchTarget?
    private(set) var report: AgentBranchReport?
    private(set) var failure: String?
    private(set) var revision = UUID()
    private var background = false
    private var task: Task<Void, Never>?
    var pending: Bool { target != nil && report == nil && failure == nil }

    func clear() {
        task?.cancel()
        task = nil
        target = nil
        report = nil
        failure = nil
        revision = UUID()
    }

    func setBackground(_ value: Bool) {
        background = value
        if value { clear() }
    }

    func displayed(in model: DashboardModel) -> OverviewBranchTarget? {
        guard !background else { return nil }
        return OverviewBranchTarget(in: model, matching: target)
    }

    func refresh(_ shown: OverviewBranchTarget?, in model: DashboardModel) {
        guard !background else { return }
        if shown != OverviewBranchTarget(in: model, matching: shown) { clear() }
    }

    func toggle(_ shown: OverviewBranchTarget, revision: UUID, in model: DashboardModel) {
        guard !background, self.revision == revision, !pending, shown.current(in: model) else { return }
        if target != nil {
            clear()
            return
        }
        // The card may have stood open for hours. End the query at the click.
        guard let read = OverviewBranchTarget(in: model) else { return }
        self.revision = UUID()
        target = read
        task = Task { [weak self, weak model, ticket = self.revision] in
            let mac = read.row.machine
            let generation = await mac.connection.chatActionGeneration
            guard let self, let model, ticket == self.revision else { return }
            guard read.current(in: model) else { return self.clear() }
            guard let generation else {
                self.failure = "Reconnect to check branch usage."
                return
            }
            let result: Result<AgentBranchReport, Error>
            do {
                result = .success(try await mac.connection.agentBranch(read.request, generation: generation, expectedHostID: mac.welcome))
            } catch {
                result = .failure(error)
            }
            let latest = await mac.connection.chatActionGeneration
            guard ticket == self.revision else { return }
            guard latest == generation, read.current(in: model) else { return self.clear() }
            switch result {
            case .success(let report) where report.request == read.request && report.hostID.utf8.elementsEqual(mac.welcome.utf8):
                self.report = report
            case .failure(let error as CommandError) where error.code == .invalidArgument:
                self.failure = "This Mac does not support branch usage."
            default:
                self.failure = "This Mac could not verify a complete usage report."
            }
        }
    }
}

struct OverviewBranchButton: View {
    @Environment(OverviewBranchUsage.self) private var usage
    let model: DashboardModel
    let target: OverviewBranchTarget
    let agent: DashboardAgent
    @State private var visible = false

    var body: some View {
        let revision = usage.revision
        let label = usage.pending ? "Reading…" : usage.target == nil ? "Check branch usage" : "Hide usage"
        let viewport = NeedsYouScroll<EmptyView>.viewport
        VStack(alignment: .leading, spacing: DashboardMetrics.tileRadius) {
            DashboardSmallButton(title: label, look: model.look) {
                if visible { usage.toggle(target, revision: revision, in: model) }
            }
            .disabled(!visible || usage.pending)
            .focusable()
            .accessibilityLabel("\(label) for \(agent.name) today")
            .accessibilityIdentifier("overview.branch.check." + agent.id)
            .onGeometryChange(for: Bool.self) { proxy in
                guard let page = proxy.bounds(of: .named(viewport)) else { return false }
                return page.intersects(CGRect(origin: .zero, size: proxy.size))
            } action: { visible = $0 }
            .onDisappear { visible = false }
            if let failure = usage.failure {
                Text(verbatim: failure)
                    .font(model.look.ui(DashboardMetrics.smallFont)).foregroundStyle(model.look.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("overview.branch.unavailable")
            }
        }
        .padding(.horizontal, DashboardMetrics.pageItemPadding)
        .padding(.bottom, DashboardMetrics.pageItemPadding)
    }
}

struct OverviewBranchAmount: View {
    let agent: DashboardAgent
    let report: AgentBranchReport
    let look: DashboardLook

    var body: some View {
        if let amount = report.summary(for: agent.id, includingChildren: true) {
            let label = agent.parentID == nil ? "Whole branch" : "This branch"
            Text(verbatim: "\(label) · \(amount)")
                .font(look.ui(DashboardMetrics.smallFont)).monospacedDigit().foregroundStyle(look.body)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, DashboardMetrics.pageItemPadding)
                .padding(.bottom, DashboardMetrics.pageItemPadding)
                .accessibilityIdentifier("overview.branch.total." + agent.id)
        }
    }
}
