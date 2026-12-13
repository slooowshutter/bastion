import BastionKit
import SwiftUI

/// Only the chat already held behind Needs you can supply its run. A
/// notification watch knows pending requests, but not their preceding tools.
struct NeedsYouSteps: Equatable {
    typealias Review = @MainActor (PhoneChatRef, String) -> Void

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
}

private typealias C = PhoneTheme.Color
private typealias N = PhoneTheme.NeedsYou

struct NeedsYouStepsView: View {
    let run: NeedsYouSteps
    let open: @MainActor () -> Void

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
            Button(action: open) {
                Label("See its whole run", systemImage: "text.bubble")
                    .phoneFont(N.stepSize, .medium)
                    .foregroundStyle(C.accent)
                    .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityHint(Text(verbatim: "Opens " + run.context))
            .accessibilityIdentifier("needsYou.before.open")
        }
    }
}
