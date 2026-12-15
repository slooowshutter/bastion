import BastionKit
import SwiftUI

/// Only the chat already held behind Needs you can supply its run. A
/// notification watch knows pending requests, but not their preceding tools.
struct NeedsYouSteps: Equatable {
    typealias Review = @MainActor (PhoneChatRef, String) -> Void
    typealias Inspector = @MainActor (Self) -> Review?

    let ref: PhoneChatRef
    let workspaceID: String
    let projectID: String
    let context: String
    let steps: [ChatBeforeStep]
    private let requestID: String?
    private let session: ObjectIdentifier
    private let connection: ObjectIdentifier
    private let generation: Int
    private let pairing: String
    private let epoch: UInt32?
    private let created: UInt64
    private let published: BNChat
    private let sequence: UInt64

    var title: String { requestID == nil ? "Before it stopped" : "Before it asked" }

    func matches(_ filter: NeedsYouFilter) -> Bool {
        let project = NeedsYouProject.ID(recordID: ref.recordID, projectID: projectID)
        return (filter.kind == .all || filter.kind == .do)
            && (filter.recordID == nil || filter.recordID == ref.recordID)
            && (filter.projectID == nil || filter.projectID == project)
    }

    @MainActor static func current(in model: PhoneModel, approval: (NeedsYouAsk, NeedsYouApproval)? = nil) -> Self? {
        guard !model.chatCatchingUp, let chat = model.chat, let record = model.chatRecordID,
              !record.isEmpty, !chat.chatID.isEmpty, let connection = model.connection(ofRecord: record) else { return nil }
        let hosts = model.hosts.filter { $0.id == record }
        guard hosts.count == 1, let host = hosts.first, host.state == .ready, host.row == nil, !host.catchingUp,
              let pairing = host.record.firstHostID, !pairing.isEmpty else { return nil }
        let matches = host.work.chats.filter { $0.chatID == chat.chatID }
        let state = chat.state
        guard matches.count == 1, let row = matches.first, !row.workspaceID.isEmpty, row.lastSeq > 0,
              state.lastSeq >= row.lastSeq, state.approvals.count == Int(row.pendingApprovals) else { return nil }
        var seen = state.chat
        seen.lastSeq = row.lastSeq
        seen.activeMs = row.activeMs
        let spaces = host.work.workspaces.filter { $0.workspaceID == row.workspaceID }
        guard seen == row, spaces.count == 1, let space = spaces.first, space.state == .ready,
              !space.projectID.isEmpty, !host.work.isChiefWorkspace(space.workspaceID),
              host.work.projects.count(where: { $0.projectID == space.projectID }) == 1 else { return nil }
        if !row.parentChatID.isEmpty {
            let parents = host.work.chats.filter { $0.chatID == row.parentChatID }
            guard row.parentChatID != row.chatID, parents.count == 1, parents.first?.workspaceID == row.workspaceID else { return nil }
        }
        let ref = PhoneChatRef(recordID: record, chatID: row.chatID)
        if let (ask, card) = approval {
            guard card.target.chat == ref, card.target.workspaceID == row.workspaceID,
                  NeedsYouCommandTarget.current(ask, model: model) == card.target,
                  state.approvals.first?.request == card.request else { return nil }
        } else {
            guard row.state == .idle || row.state == .exited, row.pendingApprovals == 0,
                  row.queued == 0, !row.hasRetry, state.retry == nil,
                  state.entries.contains(where: { if case .turn(let turn) = $0.body { turn.status == .failed } else { false } })
            else { return nil }
        }
        let rows = ChatRows.make(state, nestedRuns: [], timeZone: .current, locale: .current, agents: host.work.agents)
        let steps: [ChatBeforeStep]
        if let (_, card) = approval {
            guard let first = rows.first(where: { if case .approval(let ask) = $0 { ask.isFirst } else { false } }),
                  case .approval(let ask) = first, ask.requestID == card.request.requestID else { return nil }
            steps = ChatBeforeStep.beforeApproval(ask, in: state, rows: rows)
        } else {
            steps = ChatBeforeStep.beforeFailure(in: state, rows: rows)
        }
        guard !steps.isEmpty else { return nil }
        let context = [space.label, row.title == space.label ? "" : row.title, host.record.name]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return Self(
            ref: ref, workspaceID: space.workspaceID, projectID: space.projectID, context: context,
            steps: steps, requestID: approval?.1.request.requestID, session: ObjectIdentifier(chat),
            connection: ObjectIdentifier(connection), generation: model.modelListsConnection[record, default: 0],
            pairing: pairing, epoch: host.host.epoch, created: space.createdMs, published: row, sequence: state.lastSeq)
    }

    @MainActor func open(in model: PhoneModel, approval: (NeedsYouAsk, NeedsYouApproval)? = nil, review: Review) {
        guard !Task.isCancelled, self == Self.current(in: model, approval: approval) else { return }
        review(ref, workspaceID)
    }

    /// Names can repeat across Macs, workspaces and even siblings. Only a
    /// complete chain of verified sessions can lead into the Agents browser.
    @MainActor func agent(in home: PhoneHomeValues, model: PhoneModel, controls: PhoneAgentControls) -> PhoneAgentFamily.ID? {
        let rows = home.rows.filter { $0.recordID == ref.recordID && $0.workspace.id == workspaceID }
        guard rows.count == 1, let row = rows.first, row.recordID.utf8.elementsEqual(ref.recordID.utf8),
              row.workspace.id.utf8.elementsEqual(workspaceID.utf8), row.projectID.utf8.elementsEqual(projectID.utf8),
              PhoneRoot.canOpenAgent(row, chatID: ref.chatID, in: model.hosts),
              home.organizations.current(row, in: model.hosts),
              let link = model.connection(ofRecord: ref.recordID), ObjectIdentifier(link) == connection,
              !model.chatCatchingUp, model.chatRecordID == ref.recordID, let chat = model.chat,
              ObjectIdentifier(chat) == session, chat.holdsCurrentTranscript(on: link),
              chat.state.lastSeq == sequence,
              model.hosts.first(where: { $0.id == ref.recordID })?.work.chats.first(where: { $0.chatID == ref.chatID }) == published
        else { return nil }
        let details = controls.details(in: home)
        let matches = details.agents(row).filter { $0.chat.id == ref.chatID }
        guard matches.count == 1, let target = matches.first?.target, target.start == nil,
              target.generation == generation, target.connection == connection, target.epoch == epoch,
              target.pairing.utf8.elementsEqual(pairing.utf8), target.workspaceCreated == created,
              target.chat.created == published.createdMs, target.chat.native.utf8.elementsEqual(published.nativeSessionID.utf8),
              target.chat.parent.utf8.elementsEqual(published.parentChatID.utf8),
              target.chat.agent.utf8.elementsEqual(published.agent.utf8) else { return nil }
        return PhoneAgentFamily(target, in: details)?.id
    }
}

private typealias C = PhoneTheme.Color
private typealias N = PhoneTheme.NeedsYou

/// A separate selection for this sheet. Dismissing it restores Needs you
/// without touching Home's filters, the watched chat or its composer.
struct NeedsYouStepsBrowser: View {
    let home: PhoneHomeValues
    let open: @MainActor (PhoneDrawerRow, String?) -> Bool
    @State private var selected: PhoneAgentDetails.Target?

    init(target: PhoneAgentDetails.Target, home: PhoneHomeValues, open: @escaping @MainActor (PhoneDrawerRow, String?) -> Bool) {
        self.home = home
        self.open = open
        _selected = State(initialValue: target)
    }

    var body: some View {
        PhoneAgentsScreen(home: home, page: .agents, selection: $selected, open: open)
    }
}

struct NeedsYouStepsView: View {
    let run: NeedsYouSteps
    let open: @MainActor () -> Void
    private let inspect: (@MainActor () -> Void)?

    init(run: NeedsYouSteps, open: @escaping @MainActor () -> Void) {
        self.run = run
        self.open = open
        inspect = nil
    }

    init(run: NeedsYouSteps, review: @escaping NeedsYouSteps.Review, inspector: NeedsYouSteps.Inspector?,
         perform: @escaping @MainActor (NeedsYouSteps.Review) -> Void) {
        self.run = run
        open = { perform(review) }
        if let agent = inspector?(run) { inspect = { perform(agent) } }
        else { inspect = nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: N.stepGap) {
            Text(verbatim: run.title)
                .phoneFont(N.stepSize, .semibold)
                .foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("needsYou.before")
            ForEach(Array(run.steps.enumerated()), id: \.offset) { index, step in
                let failed = step.status == .failed
                let status = [step.status.label, step.preview].filter { !$0.isEmpty }.joined(separator: " · ")
                HStack(alignment: .firstTextBaseline, spacing: N.buttonGap) {
                    Image(systemName: failed ? "exclamationmark.circle" : "checkmark.circle")
                        .foregroundStyle(failed ? C.del : C.soft)
                    Text(verbatim: step.name).foregroundStyle(C.text)
                    Spacer(minLength: 0)
                    Text(verbatim: status)
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(failed ? C.del : C.soft)
                }
                .phoneFont(N.stepSize)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(step.name), \(status)"))
                .accessibilityIdentifier("needsYou.before.step.\(index)")
            }
            if let inspect {
                link("See its whole run", symbol: "person.crop.circle", action: inspect)
                    .accessibilityIdentifier("needsYou.before.agent")
            }
            link("Open chat", symbol: "text.bubble", action: open)
                .accessibilityIdentifier("needsYou.before.open")
        }
    }

    private func link(_ title: String, symbol: String, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .phoneFont(N.stepSize, .medium)
                .foregroundStyle(C.accent)
                .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityHint(Text(verbatim: "Opens " + run.context))
    }
}
