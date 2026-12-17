import BastionKit
import Foundation

/// The only information about an approved upload that follows it into a bubble.
struct SentDataChip: Equatable {
    let display: AttachmentChip
    let symbol: String
    let description: String

    init?(_ draft: ComposerAttachment, uploaded: BNAttachment?) {
        guard let uploaded, case .ready(let path) = draft.state, path.utf8.elementsEqual(uploaded.path.utf8),
              draft.dataMediaType?.utf8.elementsEqual(uploaded.mediaType.utf8) == true,
              let description = draft.dataDescription, let symbol = draft.dataSymbol else { return nil }
        display = AttachmentChip(name: draft.name, path: path, mediaType: uploaded.mediaType)
        self.symbol = symbol
        self.description = description
    }

    func matches(_ item: BNItem) -> Bool {
        guard item.kind == .userMessage, !item.synthetic, !item.redacted, !item.textCut else { return false }
        var found = false
        for block in item.blocks {
            guard case .attachment(let file)? = block.block, file.path.utf8.elementsEqual(display.path.utf8) else { continue }
            guard !found, file.mediaType.utf8.elementsEqual(display.mediaType.utf8) else { return false }
            found = true
        }
        return found
    }
}

/// The protocol identifies files, not their source. A new visit always starts with ordinary file chips.
@MainActor
final class SentDataChips {
    private let visit: UUID
    private weak var link: Connection?
    private let generation: Int
    private let welcome: Int?
    private let workspaceCreated: UInt64
    private let chatCreated: UInt64
    private let session: String
    private var pending: String?
    private var accepted: [String: SentDataChip] = [:]

    init?(slot: ChatPaneSlot, in controller: ChatController, link: Connection, generation: Int) {
        guard let model = slot.model, let selection = controller.selection() else { return nil }
        visit = slot.approvalVisit
        self.link = link
        self.generation = generation
        welcome = controller.fileReview?.feedApp?.dashboardGeneration(slot.chat.hostID)
        workspaceCreated = selection.workspace.createdMs
        chatCreated = model.state.chat.createdMs
        session = model.state.chat.nativeSessionID
        guard current(slot, in: controller) else { return nil }
    }

    func current(_ slot: ChatPaneSlot, in controller: ChatController) -> Bool {
        let chat = slot.chat
        guard slot.approvalVisit == visit, controller.slots[chat.chatID] === slot,
              let model = slot.model, let link, controller.connection(chat.hostID) === link,
              model.holdsCurrentTranscript(on: link), controller.sampleState(chat.chatID) == nil,
              controller.fileReview?.feedApp?.dashboardGeneration(chat.hostID) == welcome,
              controller.isReady(chat.hostID), !controller.isBehind(ofChat: chat.chatID, onHost: chat.hostID),
              let selection = controller.selection(), selection.hostID == chat.hostID,
              selection.workspace.workspaceID == chat.workspaceID, selection.workspace.createdMs == workspaceCreated,
              selection.workspace.state == .ready, controller.movedReason(of: chat) == nil,
              let record = controller.record(of: chat) else { return false }
        return [record, model.state.chat].allSatisfy {
            $0.createdMs == chatCreated && $0.nativeSessionID.utf8.elementsEqual(session.utf8)
                && $0.chatID.utf8.elementsEqual(chat.chatID.utf8) && $0.workspaceID.utf8.elementsEqual(chat.workspaceID.utf8)
        }
    }

    static func begin(_ promptID: String, in controller: ChatController, slot: ChatPaneSlot, link: Connection,
                      generation: Int) -> SentDataChips? {
        if slot.sentData?.generation != generation || slot.sentData?.current(slot, in: controller) != true {
            slot.forgetDataChips()
            slot.sentData = Self(slot: slot, in: controller, link: link, generation: generation)
        }
        slot.sentData?.pending = promptID
        return slot.sentData
    }

    func confirm(_ chip: SentDataChip, promptID: String) async {
        guard await link?.chatActionGeneration == generation, pending == promptID else { return }
        accepted["prompt-" + promptID] = chip
    }

    func finish(_ promptID: String) {
        if pending == promptID { pending = nil }
    }

    func cancel(_ promptID: String) {
        finish(promptID)
        accepted.removeValue(forKey: "prompt-" + promptID)
    }

    /// A positive acknowledgement and the stored owner row may arrive in either order.
    func displayed(in state: ChatState) -> [String: SentDataChip] {
        guard !accepted.isEmpty else { return [:] }
        var visible: [String: SentDataChip] = [:]
        for entry in state.entries {
            guard let chip = accepted[entry.id], !entry.isStreaming else { continue }
            guard visible[entry.id] == nil, entry.author == .owner, case .item(let item) = entry.body,
                  item.itemID.utf8.elementsEqual(entry.id.utf8), chip.matches(item) else {
                accepted[entry.id] = nil
                visible[entry.id] = nil
                continue
            }
            visible[entry.id] = chip
        }
        return visible
    }
}
