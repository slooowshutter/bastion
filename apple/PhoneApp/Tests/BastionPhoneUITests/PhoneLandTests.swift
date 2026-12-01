import BastionKit
import Testing

@testable import BastionPhoneUI

// The history of a chat lands whole: while the chat on screen catches up,
// the screen keeps what it drew of this watch, and takes the replay at its end.

@MainActor @Test func phoneLand_aReplayIsDrawnWholeAtItsEnd() {
    let connection = Connection(dialer: PhoneTestDialer(host: PhoneTestHost()), credentials: Credentials(deviceID: "d", token: "t", build: "b"))
    let chat = ChatModel(chatID: "chat-1", connection: connection)

    // A chat that opens: nothing is drawn while its replay comes.
    chat.receive(.reset(chatID: "chat-1", phoneSession()))
    chat.receive(.event(chatID: "chat-1", phoneApproval("req-1", tool: "Bash", seq: 1)))
    #expect(PhoneRoot.drawnState(of: chat, catchingUp: true) == ChatState())

    // Current: the whole chat at once.
    let whole = PhoneRoot.drawnState(of: chat, catchingUp: false)
    #expect(whole.approvals.count == 1 && whole.lastSeq == 1)

    // Behind again (a lost connection, then a replay): what was drawn stays until its end.
    chat.receive(.event(chatID: "chat-1", phoneApproval("req-2", tool: "Bash", seq: 2)))
    #expect(PhoneRoot.drawnState(of: chat, catchingUp: true) == whole)
    #expect(PhoneRoot.drawnState(of: chat, catchingUp: false).approvals.count == 2)

    // A new watch makes a new model: the chat drawn for the old one is not shown.
    let again = ChatModel(chatID: "chat-1", connection: connection)
    #expect(PhoneRoot.drawnState(of: again, catchingUp: true) == ChatState())
}
