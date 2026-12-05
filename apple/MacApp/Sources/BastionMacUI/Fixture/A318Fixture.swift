import AppKit
import BastionKit

// Card A318. Steering on the fixture's dock window, for its pictures
// (`BastionApp --fixture --steer [state]`, CONTRACTS-3.md 18.8): the chat in
// front, "Tie-break rule", while its turn runs (`ChatSamples.streaming`), with
// one prompt in its queue and the capability `steer`. Sample texts only: no
// host.
//
//   steer    (the default) "While the agent works" is "Steer".
//   queue    it is "Queue": the placeholder says so.

extension DockWindowController {
    /// The states of `showSteerSample`, the default first.
    static let steerStates = ["steer", "queue"]

    /// `--steer [state]` in `arguments` shows that state; without the flag
    /// nothing changes.
    func showSteerSample(arguments: [String]) {
        guard let index = arguments.firstIndex(of: "--steer") else { return }
        let next = arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
        showSteerSample(next.flatMap { $0.hasPrefix("--") ? nil : $0 })
    }

    /// The window in the state `state` of `steerStates` ("steer" when `nil`).
    func showSteerSample(_ state: String?) {
        let word = state ?? "steer"
        guard Self.steerStates.contains(word), let chat, let work, let review else {
            NSLog("Bastion: no steer sample %@: %@", word, Self.steerStates.joined(separator: ", "))
            return
        }
        let chatID = Fixture.chatIDs[0]
        let samples = chat.sampleState
        var shown = ChatSamples.streaming()
        // Claude Code's capabilities (CONTRACTS-5.md 3.6).
        shown.chat.capabilities = ["images", "model_list", "effort", "deny_message", "account", "limits", "steer"]
        var prompt = BNPromptBlock()
        prompt.text = "Keep the old order for teams that never met, and say so in the table's footnote."
        shown.queue = [ChatQueuedPrompt(id: "prompt-steer-1", blocks: [prompt], cut: false, state: .accepted)]
        let steering = shown
        chat.sampleState = { $0 == chatID ? steering : samples($0) }

        // Its record, the tab's mark and the list say the same.
        let workHosts = work.hosts, chatHosts = chat.hosts, reviewHosts = review.hosts
        work.hosts = { Self.steerHosts(workHosts(), record: steering.chat) }
        chat.hosts = { Self.steerHosts(chatHosts(), record: steering.chat) }
        review.hosts = { Self.steerHosts(reviewHosts(), record: steering.chat) }
        chat.chatSettings.set(.whileWorking, to: word)
        work.changed()

        guard let slot = chat.slots[chatID] else { return }
        slot.rowsAreStale = true
        chat.render()
        chat.renderPane(slot)
    }

    /// The hosts with the chat's `record` in place of the sample's.
    private static func steerHosts(_ hosts: [WorkHost], record: BNChat) -> [WorkHost] {
        hosts.map { host in
            guard let at = host.work.chats.firstIndex(where: { $0.chatID == record.chatID }) else { return host }
            var host = host
            host.work.chats[at] = record
            return host
        }
    }
}
