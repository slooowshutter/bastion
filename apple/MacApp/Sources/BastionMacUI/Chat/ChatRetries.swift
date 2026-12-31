import AppKit
import BastionKit

// Card A1901 (to-do 24). Which chats retry a request now, for the marks of
// the list of workspaces and the line at the top of the window. A chat whose
// stream this app holds says it by its events; another by its record
// (`Chat.retry`). CONTRACTS-3.md 5.11.

extension ChatController {
    /// True while `chat` shows the retry line (`RetryLine.shown`).
    func isRetrying(_ chat: BNChat, onHost hostID: String) -> Bool {
        let held = replays(ofChat: chat.chatID, onHost: hostID) ? nil : heldState(ofChat: chat.chatID, onHost: hostID)
        return RetryLine.shown(record: chat, held: held) != nil
    }

    /// The workspaces of `hostID` with a chat that retries.
    func retryingWorkspaces(onHost hostID: String) -> Set<String> {
        guard let work = hosts().first(where: { $0.chip.id == hostID })?.work else { return [] }
        return Set(work.chats.filter { isRetrying($0, onHost: hostID) }.map(\.workspaceID))
    }

    /// How many chats of every host retry now.
    public func retryingChats() -> Int {
        hosts().reduce(0) { count, host in
            count + host.work.chats.filter { isRetrying($0, onHost: host.chip.id) }.count
        }
    }
}
