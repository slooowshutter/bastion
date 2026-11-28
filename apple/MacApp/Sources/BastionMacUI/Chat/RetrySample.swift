import AppKit
import BastionKit

// Card A1901. The retries on the fixture's dock window, for the pictures
// (`BastionApp --fixture --retry <state>`, CONTRACTS-3.md 5.11): "Review
// before merge" comes in front, its agent on its third try at an Anthropic
// that is overloaded. Sample texts only: no host, no token.

extension DockWindowController {
    /// The states of `showRetrySample`.
    public static let retrySamples = ["one", "many", "open"]

    /// "one": only the chat in front retries: its line and the mark of its
    /// workspace. "many" (the default when `nil`): two more chats of other
    /// workspaces retry too, so the window shows its line at the top.
    /// "open": "many" with the tries of the line open.
    public func showRetrySample(_ state: String?) {
        guard let chat else { return }
        let word = state ?? "many"
        guard Self.retrySamples.contains(word) else {
            NSLog("Bastion: no retry sample %@: %@", word, Self.retrySamples.joined(separator: ", "))
            return
        }
        let chatID = Fixture.chatIDs[1]
        let nowMs = UInt64(chat.now().timeIntervalSince1970 * 1000)
        RetryLineView.now = { [weak chat] in chat?.now() ?? Date() }

        // Claude's waits grow at each try; the third came 0.4 s ago.
        let samples = chat.sampleState
        var sample = samples(chatID) ?? ChatState()
        let third = nowMs - 400
        for (attempt, wait, at) in [(UInt32(1), UInt64(2_150), third - 7_300), (2, 4_400, third - 4_700), (3, 8_000, third)] {
            var event = BNAgentEvent()
            event.seq = sample.lastSeq + 1
            event.tsMs = at
            event.turnID = "t1"
            event.body = .apiRetry(Self.sampleRetry(attempt, wait: wait))
            ChatStore.apply(&sample, event)
        }
        chat.sampleState = { $0 == chatID ? sample : samples($0) }

        // Two chats of other workspaces, known by their records only.
        if word != "one" {
            let others: [String: BNApiRetry] = [
                "chat-ws-ide-rebuild": Self.sampleRetry(5, wait: 16_000), "chat-ws-strava": Self.sampleRetry(2, wait: 4_000),
            ]
            let hosts = chat.hosts
            chat.hosts = {
                hosts().map { host in
                    var work = host.work
                    for index in work.chats.indices {
                        if let retry = others[work.chats[index].chatID] { work.chats[index].retry = retry }
                    }
                    return WorkHost(chip: host.chip, work: work)
                }
            }
        }

        dock.change { $0.activate(DockChatHost.panelID(chatID)) }
        chat.render()
        if word == "open", let slot = chat.slots[chatID], let retry = sample.retry {
            chat.send(ChatListAction.toggle(RetryLine.row(retry, timeZone: chat.timeZone, locale: chat.locale).key), in: slot)
        }
        root.setRetryBanner(RetryLine.banner(retrying: chat.retryingChats())) {}
        root.needsLayout = true
    }

    private static func sampleRetry(_ attempt: UInt32, wait: UInt64) -> BNApiRetry {
        var retry = BNApiRetry()
        retry.attempt = attempt
        // Bastion starts Claude with CLAUDE_CODE_MAX_RETRIES=15.
        retry.maxRetries = 15
        retry.retryDelayMs = wait
        retry.errorStatus = 529
        retry.error = "overloaded"
        return retry
    }
}
