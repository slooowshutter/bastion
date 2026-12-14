import BastionKit
import SwiftUI

extension EnvironmentValues {
    @Entry var phoneAgentApproval: PhoneAgentApproval.Route?
}

/// Review only the agent currently selected in the verified family. The Home
/// preview is capped, so resolve the question from the entire Needs you queue.
@MainActor struct PhoneAgentApproval {
    struct Route {
        let notifier: LocalNotifier
        let visible: @MainActor () -> Bool
    }

    struct Identity: Equatable {
        let agent: PhoneAgentFamily.ID
        let command: NeedsYouCommandTarget
        let machine: PhoneMachineLink.ID
        let published: BNChat
        let watching: ObjectIdentifier?
        let watchingRecord: String?
        let watchedRequest: BNApprovalRequested?
    }

    let id: Identity
    let ask: NeedsYouAsk
    let route: Route
    private let access: PhoneToolAccess.Source

    init?(_ route: Route, access: PhoneToolAccess.Source) {
        let model = route.notifier.model
        guard route.visible(), access.current(), case .agent(let agent) = access.id, agent.target.start == nil else { return nil }
        let target = agent.target
        let key = target.id
        guard model.connection(ofRecord: key.recordID) === access.connection,
              let link = PhoneMachineLink(key.recordID, hosts: model.hosts, connection: access.connection,
                                          generation: model.modelListsConnection[key.recordID, default: 0]),
              link.id.source.connection == target.connection, link.id.source.generation == target.generation,
              link.id.source.hostID.utf8.elementsEqual(target.pairing.utf8), link.id.epoch == target.epoch,
              link.host.work.chats.count(where: { $0.chatID == key.chatID }) == 1,
              let row = link.host.work.chats.first(where: { $0.chatID.utf8.elementsEqual(key.chatID.utf8) }),
              row.state == .requiresAction, row.pendingApprovals == 1, row.lastSeq > 0,
              row.workspaceID.utf8.elementsEqual(key.workspaceID.utf8), row.createdMs == target.chat.created,
              row.nativeSessionID.utf8.elementsEqual(target.chat.native.utf8),
              row.parentChatID.utf8.elementsEqual(target.chat.parent.utf8),
              row.agent.utf8.elementsEqual(target.chat.agent.utf8), row.model.utf8.elementsEqual(agent.model) else { return nil }
        let queue = NeedsYouValues.of(hosts: model.hosts, facts: model.chatFacts, answers: NeedsYouAnswerState(), now: Date())
        let matches = queue.asks.filter { $0.recordID == key.recordID && $0.chatID == key.chatID }
        guard !queue.stale, matches.count == 1, let ask = matches.first, ask.stoppedAtLimit == nil,
              ask.workspaceID == key.workspaceID, let command = NeedsYouCommandTarget.current(ask, model: model),
              command.projectID == key.projectID else { return nil }
        var watchedRequest: BNApprovalRequested?
        if let watched = model.chat, watched.chatID == key.chatID {
            guard model.chatRecordID == key.recordID, !model.chatCatchingUp, watched.holdsCurrentTranscript(on: access.connection),
                  watched.state.lastSeq == row.lastSeq, watched.state.approvals.count == 1 else { return nil }
            watchedRequest = watched.state.approvals.first?.request
        }
        id = Identity(agent: agent, command: command, machine: link.id, published: row,
                      watching: model.chat.map(ObjectIdentifier.init), watchingRecord: model.chatRecordID, watchedRequest: watchedRequest)
        self.ask = ask
        self.route = route
        self.access = access
    }

    var current: Bool { Self(route, access: access)?.id == id }

    @MainActor final class Visit: Identifiable {
        let id = UUID()
        let review: PhoneAgentApproval
        private var closed = false
        private var submitted = false
        private var shown: BNApprovalRequested?

        init(_ review: PhoneAgentApproval) { self.review = review }
        func close() {
            closed = true
            shown = nil
        }

        var current: Bool { !closed && !Task.isCancelled && review.current }

        private func matches(_ card: NeedsYouApproval) -> Bool {
            guard current, card.target == review.id.command else { return false }
            let model = review.route.notifier.model
            if let chat = model.chat, chat.chatID == card.target.chat.chatID {
                guard let waiting = chat.state.approvals.first?.request,
                      Self.same(waiting, card.request) else { return false }
            }
            return true
        }

        // Protobuf String equality alone can equate different UTF-8 byte sequences.
        private static func same(_ lhs: BNApprovalRequested, _ rhs: BNApprovalRequested) -> Bool {
            lhs == rhs && lhs.requestID.utf8.elementsEqual(rhs.requestID.utf8)
                && lhs.inputJson.utf8.elementsEqual(rhs.inputJson.utf8)
                && lhs.description_p.utf8.elementsEqual(rhs.description_p.utf8)
        }

        func read() async -> NeedsYouApproval? {
            let target = review.id.command
            let source = review.route.notifier
            guard current, let follow = await source.watch.checkedFollow(of: target.chat, wait: source.approvalWait),
                  follow.usable, follow.seq == target.lastSeq, follow.approvals.count == 1,
                  let request = follow.approvals.first, let card = NeedsYouApproval(request, for: target), matches(card),
                  source.model.answersOnTheirWay[PhoneApprovalKey(chatID: target.chat.chatID, requestID: request.requestID)] == nil
            else { return nil }
            if !submitted { shown = card.request }
            return card
        }

        func answer(_ action: PhoneNotificationAction, card: NeedsYouApproval) async -> PhoneNotifyAnswerEnd? {
            guard !submitted, let shown, Self.same(shown, card.request), matches(card) else { return nil }
            submitted = true
            guard let fresh = await read(), Self.same(fresh.request, card.request),
                  fresh.command.utf8.elementsEqual(card.command.utf8),
                  let answer = PhoneNotificationText.answer(for: action, of: card.request) else { return nil }
            let ref = card.target.chat
            let result = await review.route.notifier.model.answer(
                answer, chatID: ref.chatID, requestID: card.request.requestID, onRecord: ref.recordID,
                verifiedGeneration: { [weak self] in
                    guard let self, self.matches(card) else { return nil }
                    return self.review.id.machine.commandGeneration
                })
            return current ? result : nil
        }
    }
}

struct PhoneAgentApprovalButton: View {
    let review: PhoneAgentApproval
    @Environment(\.scenePhase) private var phase
    @State private var visit: PhoneAgentApproval.Visit?
    @State private var response: String?

    var body: some View {
        Button("Review command…") {
            guard visit == nil, phase == .active, review.current else { return }
            response = nil
            visit = PhoneAgentApproval.Visit(review)
        }
        .frame(minHeight: PhoneTheme.Metric.tap)
        .accessibilityIdentifier("inspect.approval")
        .sheet(item: Binding(get: { visit }, set: { if $0 == nil { close() } })) { shown in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
                        let ask = shown.review.ask
                        Text(verbatim: [ask.workspace, ask.chat, ask.machine.name].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                        if let response {
                            Text(verbatim: response)
                                .accessibilityIdentifier("inspect.approval.response")
                        } else if shown.current {
                            NeedsYouChatActions(ask: ask, source: shown.review.route.notifier, open: close, report: { result in
                                guard visit?.id == shown.id, shown.current else { return }
                                response = result
                            }, agentVisit: shown)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(PhoneTheme.Metric.side)
                }
                .navigationTitle("Review command")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { if visit?.id == shown.id { close() } }
                            .accessibilityIdentifier("inspect.approval.close")
                    }
                }
            }
            .onDisappear { shown.close() }
        }
        .onChange(of: phase) { if phase != .active { close() } }
        .onChange(of: review.id) { close() }
        .onDisappear { close() }
    }

    private func close() {
        visit?.close()
        visit = nil
        response = nil
    }
}
