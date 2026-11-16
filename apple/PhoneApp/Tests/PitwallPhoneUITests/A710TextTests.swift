import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A710: what a local notification shows and which buttons it has
// (CONTRACTS-7.md 7.2, 7.6, 9.4): the texts cleaned and cut at their limits,
// the body of an approval with its command, and the categories.

func a710_request(
    _ id: String = "req-1", tool: String = "Bash", input: String = #"{"command":"rm -rf build"}"#, title: String = "Run a command",
    description: String = "", options: [PWApprovalOption] = [.allowOnce, .deny], choices: [(String, PWApprovalOption)] = [], cut: Bool = false
) -> PWApprovalRequested {
    var request = PWApprovalRequested()
    request.requestID = id
    request.toolName = tool
    request.inputJson = input
    request.title = title
    request.description_p = description
    request.options = options
    request.inputCut = cut
    request.choices = choices.map { id, kind in
        var choice = PWApprovalChoice()
        choice.id = id
        choice.label = id
        choice.kind = kind
        return choice
    }
    return request
}

private func a710t_note(_ kind: ChatNotification.Kind, title: String = "caracas · Tie-break rule needs you", body: String = "") -> ChatNotification {
    ChatNotification(chatID: "chat-1", workspaceID: "ws-1", kind: kind, title: title, body: body)
}

@MainActor @Test func a710_textCutAndClean() {
    // Every control character goes, and the marks that turn the direction of text.
    #expect(PhoneNotificationText.clean("a\u{0}b\u{7}c\u{1b}[31md\ne\tf\u{7f}g\u{9b}h").text == "abc[31mdefgh")
    #expect(PhoneNotificationText.clean("rm\u{202e}txt.exe").text == "rmtxt.exe")
    #expect(PhoneNotificationText.clean("plain *not* `markdown`") == ("plain *not* `markdown`", false))
    // Cut at the limit, "…" included; at the limit exactly, no cut.
    let max = Limits.notifyApprovalTextMax
    let at = String(repeating: "a", count: max)
    #expect(PhoneNotificationText.cut(at, max: max) == (at, false))
    let past = PhoneNotificationText.cut(at + "b", max: max)
    #expect(past.cut && past.text.unicodeScalars.count == max && past.text.hasSuffix("\u{2026}"))
    // A character is never split: a flag is two scalars.
    let flags = String(repeating: "\u{1F1EB}\u{1F1F7}", count: max)
    let cutFlags = PhoneNotificationText.cut(flags, max: max)
    #expect(cutFlags.text.unicodeScalars.count <= max)
    #expect(cutFlags.text.dropLast().allSatisfy { $0 == "\u{1F1EB}\u{1F1F7}" })

    // Each kind of notification: the title and the body cleaned and cut.
    let long = String(repeating: "w", count: 3 * max)
    for kind in [ChatNotification.Kind.needsYou, .finished, .failed] {
        let local = LocalNotifier.local(a710t_note(kind, title: "\(long)\u{0}\n", body: "Approve or deny: \u{1b}Bash\(long)"), hostID: "host-1", approval: nil)
        #expect(local.title.unicodeScalars.count == max && !local.title.unicodeScalars.contains { $0.properties.generalCategory == .control })
        #expect(local.body.unicodeScalars.count == max && local.body.hasPrefix("Approve or deny: Bash"))
        #expect(local.identifier == "chat-1:\(kind.rawValue)" && local.threadID == "chat-1")
        #expect(local.userInfo == ["h": "host-1", "c": "chat-1"])
        #expect(local.category == nil)
    }
    // The approval body is cut too.
    let request = a710_request(input: #"{"command":"\#(long)"}"#)
    let body = PhoneNotificationText.approvalBody(request)
    #expect(body.body.unicodeScalars.count == max && !body.showsCommand)
}

@MainActor @Test func a710_bodyShowsCommand() {
    #expect(PhoneNotificationText.approvalBody(a710_request()) == ("Bash: rm -rf build", true))
    let local = LocalNotifier.local(a710t_note(.needsYou, body: "Approve or deny: Bash"), hostID: "host-1", approval: a710_request())
    #expect(local.body == "Bash: rm -rf build")
    #expect(local.title == "caracas · Tie-break rule needs you")
    #expect(local.identifier == "chat-1:needsYou" && local.threadID == "chat-1")
    #expect(local.userInfo == ["h": "host-1", "c": "chat-1", "r": "req-1"])
    #expect(local.category == .approval)
    // No command: the description, else the title.
    #expect(PhoneNotificationText.approvalBody(a710_request(tool: "Edit", input: #"{"path":"a.swift"}"#, description: "Edit a.swift")).body == "Edit: Edit a.swift")
    #expect(PhoneNotificationText.approvalBody(a710_request(tool: "Edit", input: "not json", title: "Edit a file")).body == "Edit: Edit a file")
    #expect(PhoneNotificationText.approvalBody(a710_request(input: #"{"command":7}"#, title: "Run")) == ("Bash: Run", false))
}

@MainActor @Test func a710_denyOnlyWhenCut() {
    let max = Limits.notifyApprovalTextMax
    // The body at its limit exactly shows the whole command: both buttons.
    let fits = String(repeating: "x", count: max - "Bash: ".count)
    #expect(PhoneNotificationText.category(of: a710_request(input: #"{"command":"\#(fits)"}"#)) == .approval)
    // One more character: cut, "Deny" alone.
    #expect(PhoneNotificationText.category(of: a710_request(input: #"{"command":"\#(fits)x"}"#)) == .denyOnly)
    // Cut by the engine, no command, or a command that lost a character.
    #expect(PhoneNotificationText.category(of: a710_request(cut: true)) == .denyOnly)
    #expect(PhoneNotificationText.category(of: a710_request(input: #"{"path":"a"}"#, description: "Edit a")) == .denyOnly)
    #expect(PhoneNotificationText.category(of: a710_request(input: #"{"command":"echo hi\nrm -rf ~"}"#)) == .denyOnly)
    #expect(PhoneNotificationText.category(of: a710_request(input: #"{"command":"rm ‮~"}"#)) == .denyOnly)
    // No "Allow once": "Deny" alone; no "Deny": no button.
    #expect(PhoneNotificationText.category(of: a710_request(options: [.allowSession, .deny])) == .denyOnly)
    #expect(PhoneNotificationText.category(of: a710_request(options: [.allowOnce, .denyAndStop])) == nil)
    // Choices of each kind count as the options do.
    let choices = a710_request(options: [], choices: [("yes", .allowOnce), ("no", .deny)])
    #expect(PhoneNotificationText.category(of: choices) == .denyOnly, "the labels of choices are not shown: Deny alone")
    #expect(PhoneNotificationText.answer(for: .allow, of: choices) == PhoneApprovalAnswer(decision: .allowOnce, choiceID: "yes"))
    #expect(PhoneNotificationText.answer(for: .deny, of: choices) == PhoneApprovalAnswer(decision: .deny, choiceID: "no"))
    #expect(PhoneNotificationText.answer(for: .allow, of: a710_request()) == PhoneApprovalAnswer(decision: .allowOnce, choiceID: ""))
    #expect(PhoneNotificationText.answer(for: .allow, of: a710_request(options: [.deny])) == nil)
}

@MainActor @Test func a710_noButtonsWhenNotKnown() {
    // Not known within the wait: the body of `ChatNotification`, no button, no `r`.
    let local = LocalNotifier.local(a710t_note(.needsYou, body: "Approve or deny: Bash"), hostID: "host-1", approval: nil)
    #expect(local.body == "Approve or deny: Bash" && local.category == nil && local.userInfo["r"] == nil)
    // A request that the card of the chat cannot answer has no button here either.
    for request in [
        a710_request(options: [.allowOnce, .deny, .UNRECOGNIZED(9)]), a710_request(options: [.allowOnce, .deny, .deny]),
        a710_request(options: [], choices: [("", .deny)]), a710_request(options: []),
    ] {
        #expect(PhoneNotificationText.category(of: request) == nil, "\(request.options)")
        #expect(LocalNotifier.local(a710t_note(.needsYou), hostID: "h", approval: request).category == nil)
    }
    // A request with no ID is not known.
    let noID = LocalNotifier.local(a710t_note(.needsYou), hostID: "h", approval: a710_request(""))
    #expect(noID.category == nil && noID.userInfo["r"] == nil)
    // A "finished" never has buttons.
    #expect(LocalNotifier.local(a710t_note(.finished), hostID: "h", approval: a710_request()).category == nil)
}
