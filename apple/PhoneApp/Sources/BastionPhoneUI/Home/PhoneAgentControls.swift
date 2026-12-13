import BastionKit
import SwiftUI

/// The host compares the complete snapshot with the live chat under its turn lock.
struct PhoneAgentTurn: Equatable {
    let source: PhoneDrawerGroups
    let generation: Int
    let expected: BNChat
    let workspace: String
    private let project: String
    private let branch: String
    private let workspaceCreated: UInt64

    var ref: PhoneChatRef { PhoneChatRef(recordID: source.recordID, chatID: expected.chatID) }

    var request: BNCheckedChatAction {
        var request = BNCheckedChatAction()
        request.expected = expected
        request.interrupt.chatID = expected.chatID
        request.interrupt.cancelQueued = false
        return request
    }

    @MainActor
    init?(_ row: PhoneDrawerRow, chat: PhoneDrawerChat, host: PhoneHost, source: PhoneDrawerGroups, generation: Int) {
        guard row.fromSyncedHost, !row.recordID.isEmpty, !row.workspace.id.isEmpty, !row.projectID.isEmpty,
              host.id == row.recordID, host.state == .ready, host.row == nil, !host.catchingUp,
              source.current, source.connectionID != nil, source.recordID == host.id,
              source.hostID?.isEmpty == false, source.hostID == host.record.firstHostID, source.epoch == host.host.epoch,
              chat.state == .working, chat.parentID.isEmpty, !chat.id.isEmpty else { return nil }
        let spaces = host.work.workspaces.filter { $0.workspaceID == row.workspace.id }
        let projects = host.work.projects.filter { $0.projectID == row.projectID }
        let chats = host.work.chats.filter { $0.chatID == chat.id }
        guard spaces.count == 1, let space = spaces.first, space.state == .ready, space.projectID == row.projectID,
              space.createdMs == UInt64(exactly: row.workspace.created), space.label == row.workspace.name,
              space.branch == row.workspace.branch, !host.work.isChiefWorkspace(space.workspaceID),
              projects.count == 1, let project = projects.first, !project.chief,
              chats.count == 1, let record = chats.first, record.workspaceID == space.workspaceID, record.parentChatID.isEmpty,
              record.createdMs == chat.createdMs, record.activeMs == chat.activeMs,
              (record.title.isEmpty ? "New chat" : record.title) == chat.title,
              record.state == .running, record.lastSeq > 0, record.pendingApprovals == 0 else { return nil }
        self.source = source
        self.generation = generation
        self.expected = record
        self.workspace = space.label
        self.project = space.projectID
        self.branch = space.branch
        self.workspaceCreated = space.createdMs
    }
}

@MainActor @Observable
final class PhoneAgentControls {
    private let model: PhoneModel
    private var calls: [PhoneChatRef: Call] = [:]

    private struct Call {
        let expected: BNChat
        var waiting: Bool
        var message: String
    }

    struct Confirmation: Identifiable {
        let turn: PhoneAgentTurn
        let generation: Int
        var id: PhoneChatRef { turn.ref }
    }

    init(_ model: PhoneModel) { self.model = model }

    func target(_ item: PhoneAgentsTreeRow) -> PhoneAgentTurn? {
        let row = item.workspace
        guard item.parent == nil, item.chat.state == .working, item.chat.parentID.isEmpty,
              let connection = model.connection(ofRecord: row.recordID) else { return nil }
        let hosts = model.hosts.filter { $0.id == row.recordID }
        guard hosts.count == 1, let host = hosts.first else { return nil }
        let source = PhoneDrawerGroups(host, machine: PhoneRoot.machine(of: host.record).name, connection: connection)
        return PhoneAgentTurn(row, chat: item.chat, host: host, source: source,
                              generation: model.modelListsConnection[host.id, default: 0])
    }

    func status(_ turn: PhoneAgentTurn) -> String? {
        guard let call = calls[turn.ref], call.waiting || call.expected == turn.expected else { return nil }
        return call.message
    }

    func prepare(_ turn: PhoneAgentTurn, item: PhoneAgentsTreeRow) async -> Confirmation? {
        guard let connection = model.connection(ofRecord: turn.ref.recordID),
              let generation = await connection.chatActionGeneration,
              !Task.isCancelled, target(item) == turn, status(turn) == nil else { return nil }
        return Confirmation(turn: turn, generation: generation)
    }

    @discardableResult
    func stop(_ confirmation: Confirmation, item: PhoneAgentsTreeRow) async -> Bool {
        let turn = confirmation.turn
        guard status(turn) == nil, target(item) == turn, !Task.isCancelled,
              let connection = model.connection(ofRecord: turn.ref.recordID) else { return false }
        calls = calls.filter { ref, call in
            call.waiting || model.hosts.first(where: { $0.id == ref.recordID })?.work.chats.contains(call.expected) == true
        }
        calls[turn.ref] = Call(expected: turn.expected, waiting: true, message: "Requesting stop…")
        let message: String
        do {
            try await connection.checkedChatAction(turn.request, generation: confirmation.generation)
            message = "Stop requested. Waiting for the Mac."
        } catch {
            // Host messages can contain command text. A lost reply must never cause a replay.
            message = Self.failure(error)
        }
        calls[turn.ref] = Call(expected: turn.expected, waiting: false, message: message)
        return true
    }

    static func failure(_ error: any Error) -> String {
        switch (error as? CommandError)?.code {
        case .invalidArgument, .unspecified, .badFrame: "Update Bastion on the Mac to stop agents here."
        case .failedPrecondition, .notFound, .staleEpoch: "This turn changed. Open the chat to check it."
        default: "Stop unconfirmed. Open the chat to check whether the agent is still running."
        }
    }
}

struct PhoneAgentStop: View {
    let controls: PhoneAgentControls
    let item: PhoneAgentsTreeRow
    let turn: PhoneAgentTurn
    @Environment(\.scenePhase) private var phase
    @State private var confirmation: PhoneAgentControls.Confirmation?
    @State private var preparing = false
    @State private var stale = false

    var body: some View {
        Group {
            if let message = controls.status(turn) {
                Text(verbatim: message)
            } else {
                Button("Stop current turn", role: .destructive) {
                    preparing = true
                }
                .disabled(preparing || phase != .active)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .accessibilityLabel(Text(verbatim: "Stop current turn in \(item.chat.title) on \(turn.source.machine)"))
                .accessibilityIdentifier("agent.stop." + item.workspace.id + "." + item.chat.id)
                .task(id: preparing) {
                    guard preparing else { return }
                    let ready = await controls.prepare(turn, item: item)
                    guard !Task.isCancelled, phase == .active else { return }
                    preparing = false
                    confirmation = ready
                    stale = ready == nil
                }
                .alert("Stop the current turn?", isPresented: Binding(
                    get: { confirmation != nil },
                    set: { if !$0 { confirmation = nil } }
                ), presenting: confirmation) { action in
                    Button("Stop", role: .destructive) {
                        guard phase == .active, action.turn == turn else { stale = true; return }
                        Task { stale = !(await controls.stop(action, item: item)) }
                    }
                    .accessibilityIdentifier("agent.stop.confirm")
                    Button("Cancel", role: .cancel) {}
                } message: { action in
                    Text(verbatim: "\(item.chat.title) · \(action.turn.workspace) on \(action.turn.source.machine). Queued messages will stay in the chat.")
                }
                if stale { Text("The turn or connection changed. Open the chat to check it.").foregroundStyle(.secondary) }
            }
        }
        .phoneFont(PhoneTheme.Home.detailSize, .medium)
        .onChange(of: turn) { clear() }
        .onChange(of: phase) { if phase != .active { clear() } }
        .onDisappear { clear() }
    }

    private func clear() {
        preparing = false
        confirmation = nil
        stale = false
    }
}
