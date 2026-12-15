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
    fileprivate let commandGeneration: Int
    private let nativeSession: [UInt8]
    private let parent: String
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
        commandGeneration = host.commandGeneration
        nativeSession = Array(row.nativeSessionID.utf8)
        parent = row.parentChatID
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

    // A shell command or an opaque ID may differ in bytes despite Swift string equality.
    static func same(_ lhs: BNApprovalRequested, _ rhs: BNApprovalRequested) -> Bool {
        lhs == rhs && lhs.requestID.utf8.elementsEqual(rhs.requestID.utf8)
            && lhs.inputJson.utf8.elementsEqual(rhs.inputJson.utf8)
            && lhs.description_p.utf8.elementsEqual(rhs.description_p.utf8)
            && lhs.title.utf8.elementsEqual(rhs.title.utf8)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.target == rhs.target && same(lhs.request, rhs.request) && lhs.command.utf8.elementsEqual(rhs.command.utf8)
    }

    /// Borrow the notifier's short watch so the visible chat and its read position never move.
    @MainActor static func read(_ ask: NeedsYouAsk, target: NeedsYouCommandTarget, from source: LocalNotifier) async -> Self? {
        guard !Task.isCancelled, NeedsYouCommandTarget.current(ask, model: source.model) == target,
            let follow = await source.watch.checkedFollow(of: target.chat, wait: source.approvalWait),
            follow.usable, follow.seq == target.lastSeq, follow.approvals.count == target.pending,
            Set(follow.approvals.map(\.requestID)).count == follow.approvals.count, let first = follow.approvals.first,
            !Task.isCancelled, NeedsYouCommandTarget.current(ask, model: source.model) == target
        else { return nil }
        return Self(first, for: target)
    }

    /// The second short watch ends before the send. Check any still-open transcript
    /// and the host revision again inside the task that actually submits the answer.
    @MainActor private func current(_ ask: NeedsYouAsk, from source: LocalNotifier) -> Bool {
        let model = source.model
        let ref = target.chat
        guard !Task.isCancelled, source.sceneActive, target.commandGeneration > 0,
              NeedsYouCommandTarget.current(ask, model: model) == target,
              let connection = model.connection(ofRecord: ref.recordID),
              let link = PhoneMachineLink(ref.recordID, hosts: model.hosts, connection: connection,
                                          generation: model.modelListsConnection[ref.recordID, default: 0]),
              link.id.epoch != nil, link.id.source.hostID.utf8.elementsEqual(target.hostID.utf8),
              link.id.commandGeneration == target.commandGeneration else { return false }
        if let held = model.chat, held.chatID == ref.chatID {
            guard model.chatRecordID == ref.recordID, !model.chatCatchingUp, held.holdsCurrentTranscript(on: connection),
                  held.state.lastSeq == target.lastSeq, held.state.approvals.count == target.pending,
                  let first = held.state.approvals.first?.request, Self.same(first, request) else { return false }
        }
        if source.watch.isFollowed(ref) {
            guard let follow = source.watch.follow(of: ref), follow.seq == target.lastSeq,
                  follow.approvals.count == target.pending, let first = follow.approvals.first,
                  Self.same(first, request) else { return false }
        }
        return true
    }

    @MainActor func answer(_ action: PhoneNotificationAction, ask: NeedsYouAsk, from source: LocalNotifier,
                           visible: @escaping @MainActor () -> Bool, dispatched: @escaping @MainActor () -> Void)
        async -> PhoneNotifyAnswerEnd? {
        guard visible(), current(ask, from: source),
              let fresh = await Self.read(ask, target: target, from: source), fresh == self,
              visible(), current(ask, from: source),
              let choice = PhoneNotificationText.answer(for: action, of: request) else { return nil }
        return await source.model.answer(
            choice, chatID: target.chat.chatID, requestID: request.requestID, onRecord: target.chat.recordID,
            verifiedGeneration: {
                guard visible(), current(ask, from: source) else { return nil }
                dispatched()
                return target.commandGeneration
            })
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
    @State private var visit = UUID()
    @State private var dispatched = false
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
        .task(id: ObjectIdentifier(source)) {
            retire()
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
        .onDisappear { retire() }
    }

    private func retire() {
        // The host may remove the answered row before returning its receipt.
        if !dispatched { submission?.cancel() }
        visit = UUID()
        submission = nil
        sending = nil
        displayed = nil
        dispatched = false
    }

    private func action(_ action: PhoneNotificationAction, card: NeedsYouApproval) -> some View {
        let shown = visit
        return AnswerButton(
            title: action == .allow ? "Allow once" : "Deny", filled: action == .allow,
            sending: sending == action, off: sending != nil
        ) {
            guard visit == shown, sending == nil, displayed == card else { return }
            sending = action
            submission = Task { await submit(action, card: card, shown: shown) }
        }
        .accessibilityIdentifier(action == .allow ? "needsYou.allow" : "needsYou.deny")
    }

    private func submit(_ action: PhoneNotificationAction, card: NeedsYouApproval, shown: UUID) async {
        defer {
            if !Task.isCancelled, visit == shown {
                dispatched = false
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
            let end = await card.answer(action, ask: ask, from: source, visible: {
                visit == shown && sending == action && displayed == card
            }, dispatched: { dispatched = true })
            guard let end else {
                guard !Task.isCancelled, visit == shown else { return }
                displayed = nil
                report("Open \(ask.workspace) to check the latest request.")
                return
            }
            result = end
        }
        // The host can remove the row before the reply arrives. The message belongs to the page.
        switch result {
        case .done:
            if !Task.isCancelled, visit == shown { displayed = nil }
            report(action == .allow ? "Allowed once in \(ask.workspace)." : "Denied in \(ask.workspace).")
        case .onItsWay:
            report("An answer is already on its way to \(ask.machine.name).")
        case .noConnection, .failed:
            report("Couldn’t confirm the answer in \(ask.workspace). Check the chat.")
        }
    }
}
