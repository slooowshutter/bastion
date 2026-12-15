import BastionKit
import Foundation

/// A visible path is a suggestion. The sheet still has to list and verify it.
struct ChatArtifactReference: Equatable {
    private let itemID: String
    private let turnID: String
    private let timestamp: UInt64
    private let reply: Data
    private let created: UInt64
    private let visit: UUID
    private let target: WorkspaceArtifactsSheet.Target
    let paths: [Data]

    typealias Groups = [String: ChatArtifactReference]

    // A streaming reply can have several blocks, only the last of which has
    // the streaming flag. Check the original entry and its final host status.
    private static func completed(_ id: String, in entries: [String: [ChatEntry]]) -> (ChatEntry, BNItem)? {
        guard !id.isEmpty, let items = entries[id], items.count == 1, let entry = items.first,
              entry.id.utf8.elementsEqual(id.utf8), !entry.isStreaming, !entry.turnID.isEmpty,
              case .item(let item) = entry.body, item.itemID.utf8.elementsEqual(id.utf8),
              item.kind == .assistantText, !item.synthetic, !item.redacted, !item.textCut else { return nil }
        let end = "turn-" + entry.turnID
        guard let turns = entries[end], turns.count == 1, let row = turns.first, !row.isStreaming,
              row.id.utf8.elementsEqual(end.utf8), row.turnID.utf8.elementsEqual(entry.turnID.utf8),
              case .turn(let turn) = row.body, turn.status == .completed else { return nil }
        return (entry, item)
    }

    private static func matches(_ record: BNChat, _ shown: ShownChat) -> Bool {
        record.createdMs > 0 && record.chatID.utf8.elementsEqual(shown.chatID.utf8)
            && record.workspaceID.utf8.elementsEqual(shown.workspaceID.utf8)
    }

    @MainActor static func groups(_ rows: [ChatRow], state: ChatState, slot: ChatPaneSlot, in controller: ChatController) -> Groups {
        let shown = slot.chat
        guard matches(state.chat, shown) else { return [:] }
        lazy var entries = Dictionary(grouping: state.entries, by: \.id)
        lazy var target = controller.fileReview?.feedApp.flatMap { WorkspaceArtifactsSheet.Target($0) }
        var result = Groups()
        var replies = [String: Data]()
        for case .text(let text) in rows where !text.isStreaming {
            let paths = WorkspaceArtifact.references(in: text.block)
            guard !paths.isEmpty, let split = text.id.lastIndex(of: "#"),
                  let (entry, item) = completed(String(text.id[..<split]), in: entries),
                  let target, target.owner.host.elementsEqual(shown.hostID.utf8),
                  target.owner.workspace.elementsEqual(shown.workspaceID.utf8) else { continue }
            let bytes = replies[entry.id] ?? Data(item.text.utf8)
            replies[entry.id] = bytes
            result[text.id] = Self(
                itemID: entry.id, turnID: entry.turnID, timestamp: entry.tsMs, reply: bytes,
                created: state.chat.createdMs, visit: slot.approvalVisit, target: target,
                paths: paths.map { Data($0.utf8) }
            )
        }
        return result
    }

    @MainActor func open(_ path: String, from slot: ChatPaneSlot, in controller: ChatController) {
        let shown = slot.chat
        guard paths.contains(Data(path.utf8)), let app = controller.fileReview?.feedApp,
              app.chat === controller, let origin = ReviewChatReturn(shown, in: app.review),
              origin.owner == target.owner, WorkspaceArtifact.references(in: String(decoding: reply, as: UTF8.self))
                .contains(where: { $0.utf8.elementsEqual(path.utf8) }) else { return }
        let source = WorkspaceArtifactsSheet.ChatSource(path: path) { [weak app, weak slot] in
            guard let app, let slot, app.chat.frontSlot === slot, !app.chat.frontIsStale, slot.approvalVisit == visit,
                  origin.presented(slot, in: app.review), !app.chat.replays(slot),
                  app.chat.isReady(shown.hostID), !app.chat.isBehind(ofChat: shown.chatID, onHost: shown.hostID),
                  app.chat.record(of: shown)?.createdMs == created else { return false }
            let state = app.chat.state(in: shown)
            let end = "turn-" + turnID
            let rows = state.entries.filter { $0.id == itemID || $0.id == end }
            guard Self.matches(state.chat, shown), state.chat.createdMs == created,
                  let (entry, item) = Self.completed(itemID, in: Dictionary(grouping: rows, by: \.id)),
                  entry.tsMs == timestamp, entry.turnID.utf8.elementsEqual(turnID.utf8),
                  reply.elementsEqual(item.text.utf8) else { return false }
            return true
        }
        WorkspaceArtifactsSheet.present(target, in: app, chat: source)
    }
}
