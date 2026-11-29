import Foundation
import os

// Card A1201 (CONTRACTS-12.md 8.9, docs/TODO.md section 48). Two intervals
// of each prompt that the owner sends, for Instruments and the log of the
// OS: `send`, from the click on Send to the `prompt` event of that prompt,
// and `firstRow`, from the click to the first row of its reply in the list.
// They hold no text of the chat.

enum ChatSignposts {
    /// Subsystem: the app's bundle ID (`swift run` has none: the one of the bundle).
    static let signposter = OSSignposter(subsystem: Bundle.main.bundleIdentifier ?? "com.marclamy.bastion.mac", category: "chat")

    /// The intervals of one prompt that did not end yet.
    struct Prompt {
        let chatID: String
        var send: OSSignpostIntervalState?
        var firstRow: OSSignpostIntervalState?

        /// Both intervals ended.
        var isOver: Bool { send == nil && firstRow == nil }

        mutating func endSend() {
            if let send { signposter.endInterval("send", send) }
            send = nil
        }

        mutating func endFirstRow() {
            if let firstRow { signposter.endInterval("firstRow", firstRow) }
            firstRow = nil
        }

        /// The prompt was not sent: what is open ends, marked so.
        func endFailed() {
            if let send { signposter.endInterval("send", send, "failed") }
            if let firstRow { signposter.endInterval("firstRow", firstRow, "failed") }
        }
    }

    /// The click on Send of a prompt to `chatID`: both intervals begin.
    static func begin(chatID: String) -> Prompt {
        let send = signposter.beginInterval("send", id: signposter.makeSignpostID())
        let firstRow = signposter.beginInterval("firstRow", id: signposter.makeSignpostID())
        return Prompt(chatID: chatID, send: send, firstRow: firstRow)
    }
}
