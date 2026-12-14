import BastionKit
import SwiftUI

/// A tick is local to the already watched sequence. It never loads history
/// or holds on to a session after the owner has switched chats.
@MainActor struct PhoneToolClock {
    struct ID: Hashable {
        let owner: PhoneAgentCalls.ID
        let sequence: UInt64
        let generation: Int
    }

    let id: ID
    private weak var model: PhoneModel?

    init?(_ model: PhoneModel, owner: PhoneAgentCalls.ID, sequence: UInt64, generation: Int) {
        id = ID(owner: owner, sequence: sequence, generation: generation)
        self.model = model
        guard current() != nil else { return nil }
    }

    private func current() -> Connection? {
        let owner = id.owner
        let record = owner.ref.recordID
        guard let model, model.chatRecordID == record, !model.chatCatchingUp,
              let chat = model.chat, ObjectIdentifier(chat) == owner.watch,
              chat.chatID.utf8.elementsEqual(owner.ref.chatID.utf8), chat.state.lastSeq == id.sequence,
              chat.state.sessionState == .running, chat.state.approvals.isEmpty, !chat.state.chat.hasRetry,
              let connection = model.connection(ofRecord: record), ObjectIdentifier(connection) == owner.connection,
              chat.holdsCurrentTranscript(on: connection),
              let link = PhoneMachineLink(record, hosts: model.hosts, connection: connection,
                                          generation: model.modelListsConnection[record, default: 0]),
              link.id.source.generation == owner.generation, link.id.source.hostID == owner.host,
              link.id.commandGeneration == id.generation, owner.epoch != nil, link.id.epoch == owner.epoch,
              let row = link.host.work.chats.first(where: { $0.chatID == chat.chatID }),
              row.workspaceID.utf8.elementsEqual(owner.workspace.utf8), row.createdMs == owner.chatCreated,
              row.agent.utf8.elementsEqual(owner.agent.utf8), row.nativeSessionID.utf8.elementsEqual(owner.session.utf8),
              row.state == .running, row.lastSeq <= id.sequence, row.pendingApprovals == 0, !row.hasRetry
        else { return nil }
        return connection
    }

    func read() async -> UInt64? {
        guard !Task.isCancelled, let connection = current() else { return nil }
        let now = await connection.liveChatTimeMs(id.owner.ref.chatID, sequence: id.sequence,
                                                  generation: id.generation, expectedHostID: id.owner.host)
        guard !Task.isCancelled, current() === connection else { return nil }
        return now
    }

    /// Only running row labels observe the time, leaving the measured strip
    /// and the rest of the sheet untouched on each tick.
    @MainActor @Observable final class Reading {
        private var value: (ID, UInt64)?

        func sample(_ clock: PhoneToolClock) async {
            let time = await clock.read()
            guard !Task.isCancelled else { return }
            value = time.map { (clock.id, $0) }
        }

        func clear(_ id: ID) {
            if value?.0 == id { value = nil }
        }

        func status(_ call: LoadedToolCall, on clock: PhoneToolClock?) -> String {
            if call.pending { return "Pending" }
            guard call.line.status == .running, let clock, let value, value.0 == clock.id, clock.current() != nil,
                  let elapsed = call.liveDuration(atHostMs: value.1) else { return call.statusWithDuration }
            return call.status + " · " + elapsed + " elapsed"
        }
    }

    struct Ticker: View {
        let clock: PhoneToolClock
        let reading: Reading
        @State private var start = Date()

        var body: some View {
            TimelineView(.periodic(from: start, by: 1)) { pulse in
                Color.clear.task(id: pulse.date) { await reading.sample(clock) }
            }
            .onDisappear { reading.clear(clock.id) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
