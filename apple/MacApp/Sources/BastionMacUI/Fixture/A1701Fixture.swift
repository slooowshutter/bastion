import AppKit
import BastionKit

// Card A1701. Waits that say what they wait for, on the fixture's dock window,
// for the pictures (`BastionApp --fixture --quiet-waits <state>`,
// CONTRACTS-17.md 2.3): the Changes drawer in front, and the chat in front,
// "Tie-break rule", with a prompt in its queue. Sample texts only: no host.
//
//   slow     (the default) bug 7 of 20 Nov: git does not answer on Home Mac.
//            The drawer and the queued first prompt have waited 12 s.
//   reading  the same, 1 s in: what the drawer reads, and "Queued".
//   error    the read failed with the engine's message, and "Try again"; a
//            turn of the chat runs, so its queued prompt waits for its end.
//   setup    the workspace is not ready: its setup runs.

extension DockWindowController {
    /// The states of `showQuietWaitsSample`, the default first.
    static let quietWaitsStates = ["slow", "reading", "error", "setup"]

    /// `--quiet-waits [state]` in `arguments` shows that state; without the
    /// flag nothing changes.
    func showQuietWaitsSample(arguments: [String]) {
        guard let index = arguments.firstIndex(of: "--quiet-waits") else { return }
        let next = arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
        showQuietWaitsSample(next.flatMap { $0.hasPrefix("--") ? nil : $0 })
    }

    /// The window in the state `state` of `quietWaitsStates` ("slow" when `nil`).
    func showQuietWaitsSample(_ state: String?) {
        let word = state ?? "slow"
        guard Self.quietWaitsStates.contains(word), let chat, let review, let work else {
            NSLog("Bastion: no quiet waits sample %@: %@", word, Self.quietWaitsStates.joined(separator: ", "))
            return
        }
        let chatID = Fixture.chatIDs[0]
        let samples = chat.sampleState
        guard let reference = samples(chatID), let selection = chat.selection() else { return }

        // The chat in front: a new chat whose first prompt waits, or (error)
        // the sample's turn that runs, with a prompt after it.
        var shown = reference
        if word != "error" {
            shown = ChatState()
            shown.chat = reference.chat
            shown.chat.state = .idle
            shown.chat.pendingApprovals = 0
        }
        var prompt = BNPromptBlock()
        prompt.block = .text("Rank tied fighters by head-to-head result first, then by points difference.")
        shown.queue = [ChatQueuedPrompt(id: "prompt-quiet-1", blocks: [prompt], cut: false, state: .accepted)]
        let quiet = shown
        chat.sampleState = { $0 == chatID ? quiet : samples($0) }

        // Its record, the tab's mark and the list say the same; in "setup"
        // the workspace is not ready yet.
        let setup = word == "setup"
        let workHosts = work.hosts, chatHosts = chat.hosts, reviewHosts = review.hosts
        work.hosts = { Self.quietHosts(workHosts(), selection, record: quiet.chat, setup: setup) }
        chat.hosts = { Self.quietHosts(chatHosts(), selection, record: quiet.chat, setup: setup) }
        review.hosts = { Self.quietHosts(reviewHosts(), selection, record: quiet.chat, setup: setup) }
        if setup {
            var waiting = selection
            waiting.workspace.state = .creating
            waiting.workspace.step = .setup
            let settingUp = waiting
            chat.selection = { settingUp }
            review.selection = { settingUp }
        }

        // The Changes drawer in front.
        reviewHost?.show(.changes)
        switch word {
        case "slow": review.showSampleRead(asked: Date().addingTimeInterval(-12))
        case "reading": review.showSampleRead(asked: Date().addingTimeInterval(-1))
        case "error":
            review.showSampleRead(
                asked: nil,
                error: "macOS may ask on the screen of the host for access to the Documents folder: click Allow there. "
                    + "If it asks nothing, allow bastiond on the host in System Settings > Privacy & Security > Files and Folders "
                    + "(or Full Disk Access). Then try again")
        default: review.changed()
        }
        work.changed()

        guard let slot = chat.slots[chatID] else { return }
        slot.rowsAreStale = true
        chat.render()
        chat.renderPane(slot)
        // `ChatController` gives the composer neither the session nor the
        // workspace's step yet (the report of card A1701): the picture sets
        // them as it would.
        var model = slot.pane.composer.model
        model.sessionState = quiet.sessionState
        if setup { model.workspaceStep = WorkspaceList.stepText(.setup) }
        if word == "slow" { slot.pane.composer.waitStarts = ["prompt-quiet-1": Date().addingTimeInterval(-12)] }
        slot.pane.composer.model = model
    }

    /// The hosts with the chat's `record` in place of the sample's and, with
    /// `setup`, the selected workspace still at its step SETUP.
    private static func quietHosts(_ hosts: [WorkHost], _ selection: WorkSelection, record: BNChat, setup: Bool) -> [WorkHost] {
        hosts.map { host in
            guard host.chip.id == selection.hostID else { return host }
            var host = host
            if let at = host.work.chats.firstIndex(where: { $0.chatID == record.chatID }) { host.work.chats[at] = record }
            if setup, let at = host.work.workspaces.firstIndex(where: { $0.workspaceID == selection.workspace.workspaceID }) {
                host.work.workspaces[at].state = .creating
                host.work.workspaces[at].step = .setup
            }
            return host
        }
    }
}
