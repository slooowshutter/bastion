import AppKit
import PitwallKit

// Card A1704b. The notice of a machine that does not answer, with its button
// "Connect again" (CONTRACTS-17.md 4.3 rule 3), on the fixture's dock window,
// for the pictures (`PitwallApp --fixture --not-answering [state]`). Work Mac,
// paired, does not answer; the status bar's Machines menu has it offline
// too. Sample texts only: no host, no tool, no token.
//
//   chat             (the default) above the composer of the chat in front,
//                    "Tie-break rule".
//   chat-connecting  the same while a connection attempt runs: "Connecting…".
//   list             a first run, no chat in front: This Mac with no project
//                    yet and Work Mac; the line at the top of the Workspaces
//                    list, Get started in the middle.
//   list-connecting  the same while a connection attempt runs.

extension DockWindowController {
    /// The states of `showNotAnsweringSample`, the default first.
    static let notAnsweringStates = ["chat", "chat-connecting", "list", "list-connecting"]

    /// `--not-answering [state]` in `arguments` shows that state; without
    /// the flag nothing changes.
    func showA1704bSamples(_ arguments: [String]) {
        guard let index = arguments.firstIndex(of: "--not-answering") else { return }
        let next = arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
        showNotAnsweringSample(next.flatMap { $0.hasPrefix("--") ? nil : $0 })
    }

    /// The window in the state `state` of `notAnsweringStates` ("chat" when `nil`).
    func showNotAnsweringSample(_ state: String?) {
        let word = state ?? "chat"
        guard Self.notAnsweringStates.contains(word), let chat, let work, let workShell else {
            NSLog("Pitwall: no sample of a machine that does not answer %@: %@", word, Self.notAnsweringStates.joined(separator: ", "))
            return
        }
        let notice = A1704bSample.notice(connecting: word.hasSuffix("-connecting"))
        if word.hasPrefix("chat") {
            chat.showUnanswered([notice.hostID: notice]) { _ in }
            if !chat.showNotice(notice) { NSLog("Pitwall: the sample has no chat in front for the notice") }
            chat.render()
            return
        }
        // A first run: nothing on This Mac yet, and Work Mac paired.
        work.hosts = { A1704bSample.firstRunHosts }
        workShell.render()
        showGetStartedSample(nil)
        dock.use(DockLayout.standard(left: [DockWorkShell.panelID], middle: [GetStartedController.panelID], right: [], bottom: []))
        statusBar = StatusBarSample(items: AppStatusWords.items(A1704bSample.firstRunStatus, actions: .none))
        guard let list = (workShell.view.list as? WorkPanelView)?.list else { return }
        list.unanswered = [notice]
    }
}

/// The sample of card A1704b.
enum A1704bSample {
    /// Work Mac: paired, and it does not answer.
    static let workMac = HostChip(id: "work", name: "Work Mac", shortName: "Work", colorHex: "#f59e0b")

    /// The notice of Work Mac, with the cause of a dial to a Mac whose
    /// engine does not listen (`Connection.describe`).
    static func notice(connecting: Bool) -> UnansweredNotice {
        UnansweredNotice(
            hostID: workMac.id,
            text: "Work Mac does not answer (Could not connect to the server. (NSURLErrorDomain -1004), from kCFErrorDomainCFNetwork -1004). "
                + "Check that Tailscale is connected on both Macs, and that the engine runs there (pitwall doctor).",
            connecting: connecting)
    }

    /// The machines of a first run: This Mac, with no project yet, then Work Mac.
    static var firstRunHosts: [WorkHost] {
        [
            WorkHost(chip: HostChip(id: "this", name: "This Mac", shortName: "This", colorHex: "#60a5fa"), work: WorkState()),
            WorkHost(chip: workMac, work: WorkState()),
        ]
    }

    /// What the status bar reads at that first run: This Mac, and Work Mac not connected.
    static var firstRunStatus: AppStatusState {
        var state = AppStatusState()
        state.machines = [
            AppStatusState.Machine(id: "this", name: "This Mac", isLocal: true),
            AppStatusState.Machine(id: workMac.id, name: workMac.name, state: .offline("Could not connect to the server.")),
        ]
        state.hostID = "this"
        return state
    }
}
