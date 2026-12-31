import AppKit
import BastionKit

// Card A924. Two chats (or more) side by side: each chat tab in front of a
// group of the dock has a pane of its own (its list, its blocks, its
// approval cards, its composer and its notice line), bound to that chat,
// with its own model watched on its host. A chat that goes behind every
// other tab gives its pane up and is let go at once; its draft and its seen
// position stay with the controller, as when the owner switches chats. The
// pane of a chat that moves between groups is the same view, moved. A pane
// given up waits for the next chat that comes in front, with a new list.

/// One chat with a pane: the chat, its pane, its model, and what the
/// controller keeps of the rows that the pane shows.
@MainActor
final class ChatPaneSlot {
    let chat: ShownChat
    let pane: ChatPaneView
    /// The chat from its stream. `nil` with no connection to its host.
    var model: ChatModel?
    /// Even an identical request must be reviewed again after a replay or handoff.
    var approvalVisit = UUID()
    var sentData: SentDataChips?

    func forgetDataChips() {
        guard sentData != nil else { return }
        sentData = nil
        pane.list.clearDataChips()
    }

    /// The rows of the list are older than the state.
    var rowsAreStale = true
    /// The nested runs from the records that the rows of the list were made with.
    var nested: [BNAgentEvent] = []
    /// The turns that had a tool call of the kind `EDIT` (CONTRACTS-6.md 3.5).
    var editTurns: Set<String> = []
    /// One of those turns ended in the history that replays: the files and the diff are read again at its end.
    var editedInHistory = false
    /// Waits for the next event of that history (`ChatController.drawIfStalled`).
    var stall: Task<Void, Never>?
    /// The last error of a command of this chat: the line above its composer.
    var lastError: String?
    /// Card A1704b. The notice of a machine that does not answer that this
    /// line showed: while `lastError` is still its text, the line has the
    /// button "Connect again".
    var unanswered: UnansweredNotice?

    init(chat: ShownChat, pane: ChatPaneView) {
        self.chat = chat
        self.pane = pane
    }
}

extension ChatController {
    /// The pane of the chat in front.
    var frontSlot: ChatPaneSlot? {
        shown.flatMap { slots[$0.chatID] }
    }

    /// The chats with a pane on the screen, the chat in front first: each
    /// counts as seen while the window is key, and posts no notification.
    public var chatsOnScreen: [String] {
        let front = frontSlot.map { [$0.chat.chatID] } ?? []
        return front + slots.keys.filter { $0 != shown?.chatID }.sorted()
    }

    /// Card A924. The panes of every chat in front, and the spare ones: the
    /// colors of `Theme.Color` again after a change of the theme.
    func applyColors() {
        for slot in slots.values { slot.pane.applyColors() }
        for pane in spares { pane.applyColors() }
    }

    // MARK: Which chats have a pane

    /// The chats that have a pane: the chats of the workspace of the chat
    /// in front whose tab is in front of a group (or comes in front: the
    /// window says so), the chat in front first, then in the order of the
    /// window. The chat in front behind another tab (a terminal, a file)
    /// has none: it is let go too.
    func wantedChats() -> [ShownChat] {
        guard let shown else { return [] }
        let ids = Set(chats(ofWorkspace: shown.workspaceID, onHost: shown.hostID).map(\.chatID))
        let front = shell.frontChats.filter(ids.contains)
        let ordered = front.contains(shown.chatID) ? [shown.chatID] + front.filter { $0 != shown.chatID } : front
        return ordered.map { ShownChat(hostID: shown.hostID, workspaceID: shown.workspaceID, chatID: $0) }
    }

    /// Gives a pane to each chat that `wantedChats` names and has none, and
    /// takes it from each chat that it does not name any more: that one is
    /// let go on its host at once. A chat whose host is connected is watched
    /// there; its connection can come after its pane.
    func syncSlots() {
        // Card A966: a chat that leaves the front while it waits stays watched, and so do the last ones looked at.
        keepLeavingChats()
        let wanted = wantedChats()
        for (chatID, slot) in slots where !wanted.contains(slot.chat) {
            slot.forgetDataChips()
            slot.pane.composer.retireAttachmentControls()
            slots[chatID] = nil
            if slot.model != nil, let connection = connection(slot.chat.hostID) {
                inOrder { await connection.unwatchChat(chatID) }
            }
            // A new list for the next chat: the old rows go now.
            slot.pane.replaceList()
            wireList(of: slot.pane)
            slot.pane.notice = nil
            slot.pane.limit = nil
            slot.pane.parent = nil
            spares.append(slot.pane)
        }
        for chat in wanted where slots[chat.chatID] == nil {
            let pane = spares.popLast() ?? makePane()
            let slot = ChatPaneSlot(chat: chat, pane: pane)
            slots[chat.chatID] = slot
            // A retained action belongs to this chat, even after another Mac takes the pane.
            pane.composer.onAction = { [weak self, weak slot] action in
                guard let self, let slot else { return }
                self.send(action, in: slot)
            }
            pane.onDrop = { [weak self, weak slot] files in
                guard let self, let slot, self.slots[slot.chat.chatID] === slot else { return }
                for file in files { self.attach(file: file, to: slot.chat) }
            }
        }
        for slot in slots.values where slot.model == nil {
            guard let connection = connection(slot.chat.hostID) else { continue }
            let chatID = slot.chat.chatID
            slot.model = ChatModel(chatID: chatID, connection: connection)
            inOrder { await connection.watchChat(chatID) }
        }
    }

    /// Draws the pane of each chat in front and gives them to the window.
    /// The window can put other chats in front while it places them (the
    /// tab of the chat in front comes forward): the panes follow, a few
    /// times at most.
    func placePanes() {
        for _ in 0..<3 {
            frontIsStale = false
            let outer = rendering
            rendering = true
            for slot in slots.values { renderPane(slot) }
            shell.setPanes(slots.mapValues { $0.pane }, near: bringNear)
            rendering = outer
            bringNear = nil
            guard frontIsStale, Set(wantedChats().map(\.chatID)) != Set(slots.keys) else { return }
            syncSlots()
            markSeen()
        }
    }

    /// Card A924. The window placed its groups again: another chat may be
    /// in front of a group now. While the panes are placed, they follow at
    /// the end; else the owner draws everything again.
    func frontChanged() {
        if rendering {
            frontIsStale = true
            return
        }
        guard Set(wantedChats().map(\.chatID)) != Set(slots.keys) else { return }
        changed()
    }

    /// The keyboard went somewhere in the window. In the pane of another
    /// chat on the screen (a click in its composer, Tab), that chat is the
    /// chat in front now: the commands act on it.
    func keyboardMoved(to responder: NSResponder?) {
        guard let view = responder as? NSView, let slot = slots.values.first(where: { view.isDescendant(of: $0.pane) }) else { return }
        bringInFront(slot)
    }

    /// A press of the mouse in the window, at `point` (in its coordinates),
    /// before any view gets it. In the pane of a chat, a button included,
    /// that chat is the chat in front, as a click in an editor group is in
    /// VS Code and in the web's dock.
    func mousePressed(at point: NSPoint) {
        guard let frame = shell.window?.contentView?.superview, let hit = frame.hitTest(point),
            let slot = slots.values.first(where: { hit.isDescendant(of: $0.pane) })
        else { return }
        bringInFront(slot)
    }

    /// The owner used the pane of a chat (the keyboard, the mouse, one of
    /// its buttons): that chat is the chat in front.
    func bringInFront(_ slot: ChatPaneSlot) {
        guard !rendering, slots[slot.chat.chatID] === slot, slot.chat != shown else { return }
        select(slot.chat.chatID, inWorkspace: slot.chat.workspaceID)
        changed()
    }

    /// True when the keyboard is in the pane of `chat`.
    func paneHasKeyboard(_ chat: ShownChat?) -> Bool {
        guard let pane = chat.flatMap({ slots[$0.chatID]?.pane }), let responder = pane.window?.firstResponder as? NSView else { return false }
        return responder.isDescendant(of: pane)
    }

    // MARK: The panes

    /// A new pane. Its actions go to the chat that holds it when they come:
    /// a pane given up and taken by another chat acts for that one.
    func makePane() -> ChatPaneView {
        let pane = ChatPaneView()
        wire(pane)
        return pane
    }

    func wire(_ pane: ChatPaneView) {
        pane.composer.slashChoices = { [weak self, weak pane] text in
            guard let self, let slot = self.slot(holding: pane) else { return nil }
            return self.slashTarget(slot, text: text)
        }
        pane.composer.onSlash = { [weak self, weak pane] command, target, text in
            guard let self, let slot = self.slot(holding: pane) else { return }
            self.chooseSlash(command, target: target, text: text, slot: slot)
        }
        pane.onCloseNotice = { [weak self, weak pane] in
            guard let self, let slot = self.slot(holding: pane) else { return }
            self.bringInFront(slot)
            slot.lastError = nil
            self.renderPane(slot)
        }
        // Card A1704b: "Connect again" of the line of a machine that does not answer.
        pane.onConnectAgain = { [weak self] hostID in self?.connectAgain(hostID) }
        pane.onLimitAction = { [weak self, weak pane] action in
            guard let self, let slot = self.slot(holding: pane) else { return }
            self.send(action, in: slot)
        }
        pane.onOpenParent = { [weak self, weak pane] chatID in
            guard let self, let slot = self.slot(holding: pane) else { return }
            self.open(chatID, from: slot.chat)
        }
        // A press that reaches no view of its own (A905Pointer's, and a
        // view's press passed on): the window's monitor sees the others.
        pane.onPress = { [weak self, weak pane] in
            guard let self, let slot = self.slot(holding: pane) else { return }
            self.bringInFront(slot)
        }
        wireList(of: pane)
    }

    /// The list of a pane is new for each chat: its actions are set again.
    func wireList(of pane: ChatPaneView) {
        pane.list.onAction = { [weak self, weak pane] action in
            guard let self, let slot = self.slot(holding: pane) else { return }
            self.send(action, in: slot)
        }
        // Card A1201: the first row of a reply ends the signpost `firstRow`.
        pane.list.onRowsApplied = { [weak self, weak pane] rows in
            guard let self, !self.signposts.isEmpty, let slot = self.slot(holding: pane) else { return }
            self.rowsDrawn(rows, chatID: slot.chat.chatID)
        }
    }

    private func slot(holding pane: ChatPaneView?) -> ChatPaneSlot? {
        guard let pane else { return nil }
        return slots.values.first { $0.pane === pane }
    }

    /// The pane of a chat drawn again, when it has one.
    func renderPane(of chat: ShownChat) {
        guard let slot = slots[chat.chatID], slot.chat == chat else { return }
        renderPane(slot)
    }
}
