import BastionKit
import SwiftUI

/// The button belongs to the exact failure drawn in this visit. Only the
/// host stream can mark it handled, including after a lost command result.
struct PhoneAgentSetAside {
    struct ID: Hashable {
        let target: PhoneAgentDetails.Target
        let commandGeneration: Int
        let turn: BNChatTurnOutcome
    }

    let target: PhoneAgentDetails.Target
    let source: PhoneDrawerGroups
    let expected: BNChat
    let workspace: BNWorkspace

    var id: ID { ID(target: target, commandGeneration: source.commandGeneration, turn: expected.lastTurn) }
    var ref: PhoneChatRef { PhoneChatRef(recordID: target.id.recordID, chatID: target.id.chatID) }

    @MainActor func current(in model: PhoneModel, access: PhoneToolAccess.Source, route: PhoneAgentApproval.Route) -> Bool {
        guard route.notifier.model === model, route.visible(), access.current(),
              case .agent(let family) = access.id, family.target == target,
              target.start == nil, target.parent == nil, target.chat.parent.isEmpty,
              let (host, live, generation) = model.agentSource(on: ref.recordID),
              generation == target.generation, live == source, live.epoch == target.epoch, !live.deviceID.isEmpty,
              model.connection(ofRecord: ref.recordID) === access.connection,
              ObjectIdentifier(access.connection) == target.connection,
              let pairing = live.hostID, pairing.utf8.elementsEqual(target.pairing.utf8),
              model.hosts.count(where: { $0.record.firstHostID == pairing }) == 1,
              host.work.workspaces.count(where: { $0.workspaceID == target.id.workspaceID }) == 1,
              let space = host.work.workspaces.first(where: { $0.workspaceID == target.id.workspaceID }),
              space == workspace, space.branch.utf8.elementsEqual(target.branch.utf8),
              space.label.utf8.elementsEqual(workspace.label.utf8),
              space.createdMs == target.workspaceCreated, space.projectID.utf8.elementsEqual(target.id.projectID.utf8),
              !host.work.isChiefWorkspace(space.workspaceID),
              host.work.chats.count(where: { $0.chatID == ref.chatID }) == 1,
              let chat = host.work.chats.first(where: { $0.chatID == ref.chatID }),
              chat == expected, chat.nativeSessionID.utf8.elementsEqual(target.chat.native.utf8),
              chat.agent.utf8.elementsEqual(target.chat.agent.utf8), chat.model.utf8.elementsEqual(family.model),
              chat.title.utf8.elementsEqual(expected.title.utf8), chat.account.utf8.elementsEqual(expected.account.utf8),
              chat.effort.utf8.elementsEqual(expected.effort.utf8),
              chat.createdMs == target.chat.created, chat.canSetFailureAside,
              chat.failureFlag(for: host.displayTurn(chat, in: space), in: space) == false else { return false }

        if let watched = model.chat, watched.chatID == ref.chatID {
            let state = watched.state
            guard model.chatRecordID == ref.recordID, !model.chatCatchingUp,
                  watched.holdsCurrentTranscript(on: access.connection), state.lastSeq == chat.lastSeq,
                  state.chat.createdMs == chat.createdMs, state.chat.workspaceID == chat.workspaceID,
                  state.approvals.isEmpty, state.queue.isEmpty, state.retry == nil, state.startSteps == nil else { return false }
        }
        return true
    }

    static func failure(_ error: any Error) -> String {
        switch (error as? CommandError)?.code {
        case .failedPrecondition, .notFound, .staleEpoch:
            "This turn changed. Check the latest failure on the Mac."
        case .invalidArgument, .badFrame:
            "The Mac rejected this request. Check the failure on the Mac."
        default:
            "Set aside unconfirmed. Check the failure on the Mac."
        }
    }
}

struct PhoneAgentSetAsideButton: View {
    let failure: PhoneAgentSetAside
    let controls: PhoneAgentControls
    let access: PhoneToolAccess.Source
    let route: PhoneAgentApproval.Route
    @Environment(\.scenePhase) private var phase
    @State private var visit: UUID?
    @State private var stale = false

    var body: some View {
        Group {
            if let message = controls.status(failure) {
                Text(verbatim: message)
                    .accessibilityIdentifier("inspect.setAside.status")
            } else if stale {
                Text("This failure changed. Check the latest turn.")
            } else if controls.canSetAside(failure, access: access, route: route) {
                let shown = visit
                Button("Set aside") {
                    Task {
                        guard let shown, visit == shown, phase == .active else { return }
                        let sent = await controls.setAside(failure, access: access, route: route)
                        if !sent, visit == shown, controls.status(failure) == nil { stale = true }
                    }
                }
                .disabled(shown == nil || phase != .active)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .accessibilityHint("Removes this failure from Needs you and keeps the failed turn in history.")
                .accessibilityIdentifier("inspect.setAside")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { if phase == .active { visit = UUID() } }
        .onChange(of: phase) { visit = phase == .active ? UUID() : nil }
        .onDisappear { visit = nil }
    }
}
