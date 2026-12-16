import BastionKit
import SwiftUI

@MainActor struct PhoneAgentBranchSource {
    struct Member: Equatable {
        let target: PhoneAgentDetails.Target
        let model: [UInt8]
        let sequence: UInt64
        let active: UInt64
    }

    struct Request: Equatable {
        let id = UUID()
        let machine: PhoneMachineLink.ID
        let agent: PhoneAgentFamily.ID
        let members: [String: Member]
        let calendar: Calendar
        let query: AgentBranchReport.Request
    }

    private let turns: PhoneAgentTurnsSource
    private let route: PhoneAgentApproval.Route
    private let members: [String: Member]
    var query: @MainActor (AgentBranchReport.Request) async throws -> AgentBranchReport

    init?(_ turns: PhoneAgentTurnsSource, family: PhoneAgentFamily, access: PhoneToolAccess.Source,
          route: PhoneAgentApproval.Route) {
        guard family.id == turns.agent, access.id == .agent(turns.agent),
              turns.agent.target.start == nil, turns.agent.target.exitedFailure == nil,
              ObjectIdentifier(access.connection) == turns.machine.source.connection else { return nil }
        var members: [String: Member] = [:]
        for agent in family.members {
            guard members[agent.chat.id] == nil else { return nil }
            members[agent.chat.id] = Member(target: agent.target, model: Array(agent.modelID.utf8),
                                            sequence: agent.chat.replySequence, active: agent.chat.activeMs)
        }
        self.members = members
        self.turns = turns
        self.route = route
        let machine = turns.machine
        query = { [connection = access.connection] request in
            try await connection.agentBranch(request, generation: machine.commandGeneration, expectedHostID: machine.source.hostID)
        }
    }

    private func live() -> (root: BNChat, chats: [BNChat], workspace: BNWorkspace, now: Date)? {
        let model = route.notifier.model
        let target = turns.agent.target
        let key = target.id
        var identity = turns.machine.source
        identity.epoch = turns.machine.epoch
        guard route.visible(), let (root, _) = turns.current(),
              let clock = model.turnClock(on: identity),
              let (host, source, generation) = model.agentSource(on: key.recordID),
              source.commandGeneration == turns.machine.commandGeneration, generation == target.generation,
              source.deviceID == turns.machine.device, source.connectionID == target.connection,
              source.epoch == target.epoch, source.hostID?.utf8.elementsEqual(target.pairing.utf8) == true,
              host.work.workspaces.count(where: { $0.workspaceID == key.workspaceID }) == 1,
              let space = host.work.workspaces.first(where: { $0.workspaceID == key.workspaceID }),
              space.createdMs == target.workspaceCreated, space.projectID == key.projectID,
              space.branch.utf8.elementsEqual(target.branch.utf8), !host.work.isChiefWorkspace(key.workspaceID)
        else { return nil }

        // A selected child's lineage alone cannot detect a new sibling or a
        // newer turn in another tab. Compare the family shown at the tap.
        var seen = Set<String>()
        for chat in host.work.chats where members[chat.chatID] != nil || members[chat.parentChatID] != nil {
            guard let member = members[chat.chatID], seen.insert(chat.chatID).inserted,
                  chat.workspaceID == key.workspaceID, chat.createdMs == member.target.chat.created,
                  chat.parentChatID == member.target.chat.parent, chat.model.utf8.elementsEqual(member.model),
                  chat.nativeSessionID.utf8.elementsEqual(member.target.chat.native.utf8),
                  chat.agent.utf8.elementsEqual(member.target.chat.agent.utf8),
                  chat.lastSeq == member.sequence, chat.activeMs == member.active else { return nil }
            if let watch = model.chat, watch.chatID == chat.chatID {
                guard model.chatRecordID == key.recordID, !model.chatCatchingUp,
                      let connection = model.connection(ofRecord: key.recordID), watch.holdsCurrentTranscript(on: connection),
                      watch.state.lastSeq == chat.lastSeq, watch.state.chat.createdMs == chat.createdMs,
                      watch.state.chat.workspaceID == key.workspaceID else { return nil }
            }
        }
        guard seen.count == members.count, seen.contains(root.chatID), root.chatID == key.chatID else { return nil }
        return (root, host.work.chats, space, clock.host.now())
    }

    func request(in zone: TimeZone) -> Request? {
        request(in: zone, through: nil)
    }

    /// All branches sharing a usage query must end at the same instant on this Mac.
    func request(in zone: TimeZone, through instant: Date?) -> Request? {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = zone
        guard let current = live() else { return nil }
        let end = instant ?? current.now
        guard end <= current.now, calendar.isDate(end, inSameDayAs: current.now),
              let query = AgentBranchReport.Request(root: current.root, chats: current.chats, workspace: current.workspace,
                                                     now: end, calendar: calendar) else { return nil }
        return Request(machine: turns.machine, agent: turns.agent, members: members, calendar: calendar, query: query)
    }

    func valid(_ request: Request, in zone: TimeZone) -> Bool {
        guard request.machine == turns.machine, request.agent == turns.agent, request.members == members,
              request.calendar.timeZone == zone, let current = live() else { return false }
        return request.query.matches(root: current.root, chats: current.chats, workspace: current.workspace,
                                     now: current.now, calendar: request.calendar)
    }

    func read(_ request: Request, visible: @MainActor () -> Bool) async -> Result<AgentBranchReport, PhoneCreateError>? {
        func current() -> Bool { !Task.isCancelled && visible() && valid(request, in: request.calendar.timeZone) }
        guard current() else { return nil }
        let result: Result<AgentBranchReport, PhoneCreateError>
        do {
            let report = try await query(request.query)
            guard report.request == request.query, report.hostID.utf8.elementsEqual(turns.machine.source.hostID.utf8)
            else { return nil }
            result = .success(report)
        } catch {
            let message = (error as? CommandError)?.code == .invalidArgument
                ? "Update this Mac to check recorded agent usage." : "This Mac couldn’t provide a verified usage report."
            result = .failure(.init(message: message))
        }
        return current() ? result : nil
    }
}

struct PhoneAgentBranchUsage: View {
    let source: PhoneAgentBranchSource
    let family: PhoneAgentFamily
    @Environment(\.timeZone) private var zone
    @Environment(\.scenePhase) private var phase
    @State private var visit: UUID?
    @State private var asked: PhoneAgentBranchSource.Request?
    @State private var response: Result<AgentBranchReport, PhoneCreateError>?

    var body: some View {
        let shown = visit
        let current = phase == .active && (asked.map { source.valid($0, in: zone) } ?? true)
        let loading = asked != nil && response == nil
        VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
            Button {
                guard let shown, visit == shown, phase == .active, asked == nil || response != nil else { return }
                response = nil
                asked = source.request(in: zone)
                if asked == nil { response = .failure(.init(message: "Usage is unavailable for this agent.")) }
            } label: {
                HStack {
                    Text(response == nil ? "Check usage" : "Check again")
                    Spacer()
                    Text("Today").foregroundStyle(.secondary)
                }
                .frame(minHeight: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
            }
            .accessibilityHint("Checks recorded turns, agent time and reported costs for this agent and its sub-agents.")
            .accessibilityIdentifier("inspect.usage")
            .disabled(shown == nil || !current || loading)
            if current {
                switch response {
                case .success(let report):
                    summaries(report)
                case .failure(let issue):
                    Text(verbatim: issue.message).foregroundStyle(.secondary)
                        .accessibilityIdentifier("inspect.usage.error")
                case nil:
                    if loading { ProgressView("Checking recorded usage…") }
                }
            }
        }
        .buttonStyle(.borderless)
        .onAppear { if phase == .active { visit = UUID() } }
        .onDisappear { visit = nil; clear() }
        .onChange(of: phase) { visit = phase == .active ? UUID() : nil; clear() }
        .onChange(of: current) { if !current { clear() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            if let asked, !source.valid(asked, in: zone) { clear() }
        }
        .task(id: asked?.id) {
            guard let shown, let request = asked, response == nil else { return }
            let result = await source.read(request) {
                shown == visit && phase == .active && asked == request && zone == request.calendar.timeZone
            }
            guard !Task.isCancelled, asked == request, shown == visit else { return }
            guard let result, source.valid(request, in: zone) else { clear(); return }
            response = result
        }
    }

    private func clear() {
        asked = nil
        response = nil
    }

    @ViewBuilder private func summaries(_ report: AgentBranchReport) -> some View {
        let root = report.request.rootID
        let ids = Set(report.request.chatIDs)
        line("This agent", report.summary(for: root, includingChildren: false), id: "agent")
        if ids.count > 1 {
            let children = family.members.filter { $0.chat.id != root && ids.contains($0.chat.id) }
            let parents = Set(children.map(\.chat.parentID))
            line("This agent and all sub-agents", report.summary(for: root, includingChildren: true), id: "branch")
            ForEach(children) { member in
                let chat = member.chat
                line("Sub-agent · " + chat.title, report.summary(for: chat.id, includingChildren: false),
                     id: "member." + chat.id)
                if parents.contains(chat.id) {
                    line(chat.title + " and all sub-agents", report.summary(for: chat.id, includingChildren: true),
                         id: "member." + chat.id + ".branch")
                }
            }
        }
        Text("Recorded through this check. Agent time can overlap.")
            .font(.footnote).foregroundStyle(.secondary)
    }

    private func line(_ title: String, _ detail: String?, id: String) -> some View {
        let value = detail ?? "Usage unavailable"
        return VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
            Text(verbatim: title).font(.subheadline.weight(.medium))
            Text(verbatim: value).font(.subheadline).monospacedDigit()
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title + ", " + value))
        .accessibilityIdentifier("inspect.usage." + id)
    }
}
