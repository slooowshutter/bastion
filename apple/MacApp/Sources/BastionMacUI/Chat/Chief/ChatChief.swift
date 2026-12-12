import AppKit
import BastionKit

// Card A3002 (CONTRACTS-30.md 10.3). What the chat controller does for
// Chief: the rows of each pane's strip and its level chip, the owner's
// clicks on them, and his edit of a draft in the message box.
//
// - A row is keyed by host and action. A click on Undo, Send or Drop counts
//   once: the row says "Sending…" with its buttons off from the click until
//   the host answers, and stays so after a yes until the store drops the
//   action. A no shows on the row with the host's words. An answer for a
//   row that is gone is dropped.
// - Edit puts the draft's text in the message box of the chat where it was
//   clicked, after what the owner had typed is kept aside. Send (of the row,
//   or of the box) then sends the draft with the box's text and the box
//   gets back what it had. A change of chat or of host, Cancel, or the
//   draft leaving the store ends the edit the same way; the draft stays.
// - A pick in the level chip's menu sends `set_workspace_level`; the chip is
//   off until the host answers, and shows the answered level until the
//   store has it. A no goes to the line above the box, in the host's words.

/// An edit of a draft of Chief in a message box.
struct ChiefEdit: Equatable {
    var key: ChiefStripKey
    /// The chat whose box holds the draft's text.
    var chat: ShownChat
    /// What the owner had typed in that box before.
    var before: String
}

/// What a controller keeps for Chief, beside the store of each host.
@MainActor
final class ChatChiefState {
    var marks = ChiefStripMarks()
    /// The edits, by the chat whose box holds the text.
    var edits: [String: ChiefEdit] = [:]
    /// The workspaces whose level a pick changes now, by "host/workspace".
    var levelSending: Set<String> = []
    /// The level that the host answered, until its store has it.
    var levelAnswered: [String: BNWorkspaceLevel] = [:]
    /// When a failed row of a thread leaves its strip, by chat.
    var expiries: [String: Timer] = [:]
}

extension ChatController {
    /// The clock of a host now, in milliseconds since 1970: this Mac's clock (pinned by the fixture) and the
    /// host's offset.
    func hostNowMs(_ hostID: String) -> UInt64 {
        let milliseconds = (now().timeIntervalSince1970 + hostClockOffset(hostID)) * 1000
        return UInt64(exactly: milliseconds.rounded(.down)) ?? 0
    }

    /// Sends a command of part 30 to a host, as `sendChief` says.
    func chiefCommand(_ command: BNCommand.OneOf_Body, hostID: String, done: @escaping @MainActor (DashboardCommands.Answer) -> Void) {
        if let sendChief { return sendChief(command, hostID, done) }
        if let window = shell.window?.windowController as? DockWindowController { return window.sendChief(command, toHost: hostID, done: done) }
        DashboardCommands.send(command, on: connection(hostID), done: done)
    }

    // MARK: - Drawing

    /// The strip and the chip of a pane, from the store of its host and the owner's clicks.
    func renderChief(_ slot: ChatPaneSlot, work: WorkState?) {
        let chat = slot.chat
        let pane = slot.pane
        let now = hostNowMs(chat.hostID)
        pane.chiefStrip.nowMs = { [weak self] in self?.hostNowMs(chat.hostID) ?? now }
        pane.chiefStrip.onAction = { [weak self, weak pane] action in
            guard let self, let pane, let slot = self.slots[chat.chatID], slot.pane === pane, slot.chat == chat else { return }
            self.send(action, in: slot)
        }
        pane.onPickLevel = { [weak self, weak pane] level in
            guard let self, let pane, let slot = self.slots[chat.chatID], slot.pane === pane, slot.chat == chat else { return }
            self.pickLevel(level, in: slot)
        }
        guard let work else {
            pane.chiefRows = []
            pane.level = nil
            return
        }
        pane.chiefRows = ChiefStripRows.rows(in: work, hostID: chat.hostID, chatID: chat.chatID, nowMs: now, marks: chief.marks)
        pane.level = levelModel(of: chat, in: work)
        scheduleExpiry(of: chat, in: work, nowMs: now)
    }

    /// The chip of a chat's workspace. `nil` in Chief's own workspace, in a plain folder, in a workspace that is
    /// archived or moves, and on a host that knows no level (older than part 30).
    func levelModel(of chat: ShownChat, in work: WorkState) -> LevelChipModel? {
        guard Self.knowsLevels(work), !work.isChiefWorkspace(chat.workspaceID),
            let workspace = work.workspaces.first(where: { $0.workspaceID == chat.workspaceID }),
            ![.archiving, .archived, .restoring, .moved, .moving].contains(workspace.state),
            let project = work.projects.first(where: { $0.projectID == workspace.projectID }), project.kind != .folder
        else { return nil }
        let key = Self.levelKey(chat)
        var level = WorkspaceLevels.level(workspace.level)
        if let answered = chief.levelAnswered[key] {
            if answered == level { chief.levelAnswered[key] = nil } else { level = answered }
        }
        return LevelChipModel(level: level, sending: chief.levelSending.contains(key))
    }

    /// A host of part 30: it says a level for its workspaces (an engine older than part 30 sends none), or it
    /// holds something of Chief.
    static func knowsLevels(_ work: WorkState) -> Bool {
        work.chief != ChiefState() || work.workspaces.contains { $0.level != .unspecified }
    }

    private static func levelKey(_ chat: ShownChat) -> String { chat.hostID + "/" + chat.workspaceID }

    /// Each pane of a host drawn again: a row of one strip can show in another (a draft in its chat and in its thread).
    func renderChiefPanes(onHost hostID: String) {
        for slot in slots.values where slot.chat.hostID == hostID { renderPane(slot) }
    }

    /// A failed row leaves its strip `Limits.chiefFailedShown` after it ended: the pane is drawn again then.
    private func scheduleExpiry(of chat: ShownChat, in work: WorkState, nowMs: UInt64) {
        chief.expiries.removeValue(forKey: chat.chatID)?.invalidate()
        guard let at = ChiefStripRows.nextExpiry(in: work, chatID: chat.chatID, nowMs: nowMs), at > nowMs else { return }
        let timer = Timer(timeInterval: Double(at - nowMs) / 1000 + 0.05, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.chief.expiries[chat.chatID] = nil
                self.renderPane(of: chat)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        chief.expiries[chat.chatID] = timer
    }

    /// Forgets what the owner did on the rows that host `hostID` dropped (an action that ran, was undone, sent or
    /// dropped, from here or elsewhere), and ends an edit whose draft is gone. A click still on its way stays:
    /// its answer is dropped when it comes.
    func pruneChief(onHost hostID: String) {
        guard let work = workHost(hostID)?.work else { return }
        let open = Set(work.chief.actions.map(\.actionID))
        let keeps: (ChiefStripKey) -> Bool = { $0.hostID != hostID || open.contains($0.id) }
        chief.marks.answered = chief.marks.answered.filter(keeps)
        chief.marks.refused = chief.marks.refused.filter { keeps($0.key) }
        // An edit ends when its draft no longer shows in its chat: gone from the host, or its workspace left
        // "Chief drafts".
        for (chatID, edit) in chief.edits where edit.key.hostID == hostID {
            let shown = work.isChiefThread(chatID) ? work.chief.drafts(ofThread: chatID) : work.chiefDrafts(forChat: chatID)
            if !shown.contains(where: { $0.actionID == edit.key.id }) { endEdit(in: chatID, render: false) }
        }
    }

    // MARK: - The clicks of the strip

    func send(_ action: ChiefStripAction, in slot: ChatPaneSlot) {
        let chat = slot.chat
        bringInFront(slot)
        switch action {
        case .undo(let key):
            decide(key, .undo, text: nil)
        case .send(let key):
            if let edit = chief.edits[chat.chatID], edit.key == key {
                sendEdit(edit, text: draft(of: chat.chatID), fromBox: false)
            } else {
                decide(key, .send, text: nil)
            }
        case .drop(let key):
            decide(key, .drop, text: nil)
        case .edit(let key):
            beginEdit(key, in: slot)
        case .cancelEdit:
            endEdit(in: chat.chatID)
            focusComposer()
        case .openPlan(let key):
            ChiefAsk.showPlan(key.id, from: slot.pane)
        }
    }

    /// One decision on an action: Undo, Send (with the owner's text, when he changed it) or Drop. `then` gets
    /// how it ended once the host answered.
    func decide(_ key: ChiefStripKey, _ decision: BNChiefDecisionKind, text: String?, then: (@MainActor (ChiefDecided) -> Void)? = nil) {
        // A click counts once: a second one while the first is on its way, or after the host's yes, does nothing.
        guard !chief.marks.sending.contains(key), !chief.marks.answered.contains(key) else { return }
        chief.marks.sending.insert(key)
        chief.marks.refused[key] = nil
        renderChiefPanes(onHost: key.hostID)
        var body = BNDecideChiefAction()
        body.actionID = key.id
        body.decision = decision
        if let text { body.text = text }
        chiefCommand(.decideChiefAction(body), hostID: key.hostID) { [weak self] answer in
            guard let self else { return }
            self.chief.marks.sending.remove(key)
            // An answer for a row that is gone is dropped: the store said what became of it.
            let open = self.workHost(key.hostID)?.work.chief.action(key.id) != nil
            switch answer {
            // The host ran it, and it failed (5.2 step 4): a no in the host's words, on its row while it shows.
            case .success(.chiefAction(let action)) where action.state == .failed:
                if open { self.chief.marks.refused[key] = Self.refusal(decision, action.problem) }
                then?(.failed)
            case .success:
                if open { self.chief.marks.answered.insert(key) }
                then?(.done)
            case .failure(let failure) where open:
                self.chief.marks.refused[key] = Self.refusal(decision, failure.text)
                then?(.refused)
            case .failure:
                then?(.gone)
            }
            self.renderChiefPanes(onHost: key.hostID)
        }
    }

    static func refusal(_ decision: BNChiefDecisionKind, _ words: String) -> String {
        switch decision {
        case .undo: ChiefStripWords.notUndone(words)
        case .drop: ChiefStripWords.notDropped(words)
        default: ChiefStripWords.notSent(words)
        }
    }

    // MARK: - An edit of a draft

    /// Edit: the draft's text in the box of this chat, which keeps what the owner had typed aside. A draft is
    /// edited in one box at a time, and a box edits one draft.
    func beginEdit(_ key: ChiefStripKey, in slot: ChatPaneSlot) {
        let chat = slot.chat
        guard !chief.marks.sending.contains(key), !chief.marks.answered.contains(key),
            let action = workHost(key.hostID)?.work.chief.action(key.id), action.state == .draft
        else { return }
        if let current = chief.edits[chat.chatID] {
            guard current.key != key else { return focusComposer() }
            endEdit(in: chat.chatID, render: false)
        }
        for (chatID, edit) in chief.edits where edit.key == key { endEdit(in: chatID) }
        chief.edits[chat.chatID] = ChiefEdit(key: key, chat: chat, before: draft(of: chat.chatID))
        chief.marks.editing.insert(key)
        chief.marks.refused[key] = nil
        setDraft(action.text, of: chat.chatID)
        renderChiefPanes(onHost: key.hostID)
        focusComposer()
    }

    /// The edit of this chat's box ends: the draft stays, and the box gets back what the owner had typed.
    func endEdit(in chatID: String, render: Bool = true) {
        guard let edit = chief.edits.removeValue(forKey: chatID) else { return }
        chief.marks.editing.remove(edit.key)
        setDraft(edit.before, of: chatID)
        if render { renderChiefPanes(onHost: edit.chat.hostID) }
    }

    /// Every edit but the one of `chat`: a change of chat, or of host, ends them.
    func endChiefEdits(except chat: ShownChat?) {
        for (chatID, edit) in chief.edits where edit.chat != chat { endEdit(in: chatID) }
    }

    /// Send of an edited draft: the draft goes with `text`. After the host's yes the box gets back what the
    /// owner had typed before Edit; after a no from the box (which cleared itself at the click) the text comes
    /// back in it, and the edit goes on.
    func sendEdit(_ edit: ChiefEdit, text: String, fromBox: Bool) {
        let chatID = edit.chat.chatID
        guard chief.edits[chatID] == edit else { return }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else {
            chief.marks.refused[edit.key] = ChiefStripWords.notSent("the message box is empty.")
            renderChiefPanes(onHost: edit.key.hostID)
            return
        }
        // A click on this draft is on its way: its answer ends the edit and gives the box back.
        guard !chief.marks.sending.contains(edit.key), !chief.marks.answered.contains(edit.key) else { return }
        // When submitted from the composer box, the box is already cleared:
        // unbind `edits[chatID]` now so a follow-up message typed during flight
        // is neither dropped nor clobbered when this RPC finishes.
        if fromBox {
            chief.edits.removeValue(forKey: chatID)
        }
        // Chief's own text, but for white space at its ends: it goes as Chief's (5.2 step 5).
        let chiefs = workHost(edit.key.hostID)?.work.chief.action(edit.key.id)?.text.trimmingCharacters(in: .whitespacesAndNewlines)
        decide(edit.key, .send, text: chiefs == words ? nil : words) { [weak self] decided in
            guard let self else { return }
            if fromBox {
                switch decided {
                case .done, .gone:
                    self.chief.marks.editing.remove(edit.key)
                    if self.draft(of: chatID).isEmpty, !edit.before.isEmpty {
                        self.setDraft(edit.before, of: chatID)
                    }
                case .refused:
                    if self.chief.edits[chatID] == nil, self.draft(of: chatID).isEmpty {
                        self.chief.edits[chatID] = edit
                        self.setDraft(words, of: chatID)
                    } else {
                        self.chief.marks.editing.remove(edit.key)
                    }
                case .failed:
                    // The draft is over: its words come back as the owner's own.
                    self.chief.marks.editing.remove(edit.key)
                    if self.draft(of: chatID).isEmpty { self.setDraft(words, of: chatID) }
                }
                return
            }
            guard self.chief.edits[chatID] == edit else { return }
            switch decided {
            case .done, .gone:
                self.endEdit(in: chatID)
            case .refused:
                break
            case .failed:
                // The draft is over: the words in the box stay, as the owner's own.
                self.chief.edits.removeValue(forKey: chatID)
                self.chief.marks.editing.remove(edit.key)
            }
        }
    }

    // MARK: - The level

    /// A pick in the chip's menu. The level in use again does nothing.
    func pickLevel(_ level: BNWorkspaceLevel, in slot: ChatPaneSlot) {
        let chat = slot.chat
        let key = Self.levelKey(chat)
        bringInFront(slot)
        guard !chief.levelSending.contains(key), let work = workHost(chat.hostID)?.work, let shown = levelModel(of: chat, in: work),
            shown.level != WorkspaceLevels.level(level)
        else { return }
        chief.levelSending.insert(key)
        renderChiefPanes(onHost: chat.hostID)
        var body = BNSetWorkspaceLevel()
        body.workspaceID = chat.workspaceID
        body.level = level
        chiefCommand(.setWorkspaceLevel(body), hostID: chat.hostID) { [weak self] answer in
            guard let self else { return }
            self.chief.levelSending.remove(key)
            switch answer {
            case .success(.workspace(let workspace)):
                self.chief.levelAnswered[key] = WorkspaceLevels.level(workspace.level)
            case .success:
                break
            case .failure(let failure):
                self.chief.levelAnswered[key] = nil
                self.fail("The level did not change", failure.text, in: chat)
            }
            self.renderChiefPanes(onHost: chat.hostID)
        }
    }
}

/// How a decision ended.
enum ChiefDecided: Equatable {
    /// The host said yes.
    case done
    /// The host said no; the row shows its words.
    case refused
    /// The host said no for a row that was gone by then.
    case gone
    /// The host ran it, and it failed: the action is over.
    case failed
}
