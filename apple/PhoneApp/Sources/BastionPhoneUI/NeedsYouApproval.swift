import BastionKit
import SwiftUI

/// A host update, new pairing or reconnect invalidates buttons already on screen.
struct NeedsYouCommandTarget: Hashable {
    let chat: PhoneChatRef
    let workspaceID: String
    let workspace: String
    let branch: String
    let projectID: String
    let createdMs: UInt64
    let lastSeq: UInt64
    let pending: UInt32
    let hostID: String
    let connection: ObjectIdentifier
    private let epoch: UInt32?
    private let generation: Int
    private let workspaceCreated: UInt64
    private let account: String
    private let agent: String
    private let title: String
    private let state: Int

    @MainActor static func current(_ ask: NeedsYouAsk, model: PhoneModel) -> Self? {
        let hosts = model.hosts.filter { $0.id == ask.recordID }
        guard hosts.count == 1, let host = hosts.first,
            let connection = model.connection(ofRecord: ask.recordID),
            let target = Self(ask, on: host, connection: ObjectIdentifier(connection),
                              generation: model.modelListsConnection[host.id, default: 0]),
            let state = BNSessionState(rawValue: target.state)
        else { return nil }
        switch state {
        case .unspecified, .UNRECOGNIZED: return nil
        default: return target
        }
    }

    @MainActor init?(_ ask: NeedsYouAsk, on host: PhoneHost, connection: ObjectIdentifier, generation: Int = 0) {
        let spaces = host.work.workspaces.filter { $0.workspaceID == ask.workspaceID }
        let chats = host.work.chats.filter { $0.chatID == ask.chatID }
        guard host.id == ask.recordID, !ask.recordID.isEmpty, !ask.chatID.isEmpty, !ask.workspaceID.isEmpty,
            host.state == .ready, host.row == nil, !host.catchingUp, let paired = host.record.firstHostID, !paired.isEmpty,
            spaces.count == 1, let space = spaces.first,
            space.state == .ready, space.label == ask.workspace, !host.work.isChiefWorkspace(ask.workspaceID),
            chats.count == 1, let row = chats.first,
            row.workspaceID == ask.workspaceID, row.pendingApprovals > 0
        else { return nil }
        self.connection = connection
        epoch = host.host.epoch
        self.generation = generation
        workspaceCreated = space.createdMs
        account = row.account
        agent = row.agent
        title = row.title
        state = row.state.rawValue
        hostID = paired
        workspaceID = space.workspaceID
        workspace = space.label
        branch = space.branch
        projectID = space.projectID
        chat = PhoneChatRef(recordID: ask.recordID, chatID: ask.chatID)
        createdMs = row.createdMs
        lastSeq = row.lastSeq
        pending = row.pendingApprovals
    }
}

struct NeedsYouApproval: Equatable {
    let target: NeedsYouCommandTarget
    let request: BNApprovalRequested
    let command: String

    @MainActor init?(_ request: BNApprovalRequested, for target: NeedsYouCommandTarget) {
        guard !request.requestID.isEmpty, request.server.isEmpty, PhoneNotificationText.category(of: request) == .approval else { return nil }
        let text = PhoneNotificationText.requestText(request).text
        guard !text.allSatisfy(\.isWhitespace) else { return nil }
        self.target = target
        self.request = request
        command = text
    }

    /// Borrow the notifier's short watch so the visible chat and its read position never move.
    @MainActor static func read(_ ask: NeedsYouAsk, target: NeedsYouCommandTarget, from source: LocalNotifier) async -> Self? {
        guard !Task.isCancelled, NeedsYouCommandTarget.current(ask, model: source.model) == target,
            let first = await source.watch.approvals(of: target.chat, wait: source.approvalWait)?.first,
            !Task.isCancelled, NeedsYouCommandTarget.current(ask, model: source.model) == target
        else { return nil }
        return Self(first, for: target)
    }
}

private typealias C = PhoneTheme.Color
private typealias N = PhoneTheme.NeedsYou

struct NeedsYouCommandCard: View {
    let source: LocalNotifier
    let ask: NeedsYouAsk
    let target: NeedsYouCommandTarget
    let report: @MainActor (String) -> Void
    var review: NeedsYouSteps.Review?
    var inspector: NeedsYouSteps.Inspector?
    var recent: NeedsYouApproval.Recent?
    var agentVisit: PhoneAgentApproval.Visit?

    @Environment(\.dynamicTypeSize) private var size
    @State private var displayed: NeedsYouApproval?
    @State private var sending: PhoneNotificationAction?
    @State private var submission: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: N.buttonGap) {
            if let card = displayed, card.target == target {
                if !card.request.description_p.isEmpty {
                    Text(verbatim: card.request.description_p)
                        .phoneFont(N.stepSize).foregroundStyle(C.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(verbatim: "$ " + card.command)
                    .phoneFont(N.stepSize, mono: true)
                    .foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(N.buttonGap)
                    .background(C.sunk, in: RoundedRectangle(cornerRadius: PhoneTheme.Approval.boxRadius))
                    .accessibilityIdentifier("needsYou.command")
                let buttons = size >= .xLarge ? AnyLayout(VStackLayout(spacing: N.buttonGap)) : AnyLayout(HStackLayout(spacing: N.buttonGap))
                buttons {
                    action(.deny, card: card)
                    action(.allow, card: card)
                }
                .padding(.bottom, N.cardVertical)
                if let review, let run = NeedsYouSteps.current(in: source.model, approval: (ask, card)) {
                    NeedsYouStepsView(run: run, review: review, inspector: inspector) { route in
                        guard sending == nil, displayed == card else { return }
                        run.open(in: source.model, approval: (ask, card), review: route)
                    }
                    .disabled(sending != nil)
                } else if let source = recent?(ask, card, { displayed == card && sending == nil }),
                          let cursor = source.recentTarget() {
                    PhoneAgentRecentCalls(source: source, target: cursor)
                }
            }
        }
        .task(id: target) {
            if let agentVisit {
                let card = await agentVisit.read()
                guard agentVisit.current else { return }
                displayed = card
                if card == nil { report("Open the chat to check the latest request.") }
            } else {
                let card = await NeedsYouApproval.read(ask, target: target, from: source)
                if !Task.isCancelled { displayed = card }
            }
        }
        .onDisappear {
            submission?.cancel()
            submission = nil
            sending = nil
            displayed = nil
        }
    }

    private func action(_ action: PhoneNotificationAction, card: NeedsYouApproval) -> some View {
        AnswerButton(
            title: action == .allow ? "Allow once" : "Deny", filled: action == .allow,
            sending: sending == action, off: sending != nil
        ) {
            guard sending == nil, displayed == card else { return }
            sending = action
            submission = Task { await submit(action, card: card) }
        }
        .accessibilityIdentifier(action == .allow ? "needsYou.allow" : "needsYou.deny")
    }

    private func submit(_ action: PhoneNotificationAction, card: NeedsYouApproval) async {
        defer {
            if !Task.isCancelled {
                sending = nil
                submission = nil
            }
        }
        let result: PhoneNotifyAnswerEnd
        if let agentVisit {
            guard displayed == card, let end = await agentVisit.answer(action, card: card) else {
                if agentVisit.current { report("Open the chat to check the latest request.") }
                return
            }
            result = end
        } else {
            let fresh = await NeedsYouApproval.read(ask, target: target, from: source)
            guard !Task.isCancelled else { return }
            guard fresh == card, displayed == card, NeedsYouCommandTarget.current(ask, model: source.model) == target,
                let answer = PhoneNotificationText.answer(for: action, of: card.request)
            else {
                displayed = nil
                report("Open \(ask.workspace) to check the latest request.")
                return
            }
            result = await source.model.answer(
                answer, chatID: target.chat.chatID, requestID: card.request.requestID, onRecord: target.chat.recordID)
        }
        // The host can remove the row before the reply arrives. The message belongs to the page.
        switch result {
        case .done:
            if !Task.isCancelled { displayed = nil }
            report(action == .allow ? "Allowed once in \(ask.workspace)." : "Denied in \(ask.workspace).")
        case .onItsWay:
            report("An answer is already on its way to \(ask.machine.name).")
        case .noConnection, .failed:
            report("Couldn’t confirm the answer in \(ask.workspace). Check the chat.")
        }
    }
}
