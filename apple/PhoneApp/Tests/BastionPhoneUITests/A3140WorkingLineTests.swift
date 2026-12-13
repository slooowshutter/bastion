import BastionKit
import Testing

@testable import BastionPhoneUI

@MainActor
private func a3140Running() -> ChatValues {
    var values = ChatValues.sample
    values.tabs = []
    values.running = true
    values.blocks = [PhoneChatEntry(id: "prompt", block: .owner(time: "", text: "Read this"))]
    return values
}

@MainActor @Test func a3140_onlyLiveRunningTurnsShowActivity() {
    var chat = a3140Running()
    #expect(PhoneWorkingLine.label(for: chat) == "Working…")
    chat.connected = false
    #expect(PhoneWorkingLine.label(for: chat) == nil)
    chat.connected = true
    chat.catchingUp = true
    #expect(PhoneWorkingLine.label(for: chat) == nil)
    chat.catchingUp = false
    chat.running = false
    #expect(PhoneWorkingLine.label(for: chat) == nil)
}

@MainActor @Test func a3140_latestActiveStepUsesOnlyItsKind() {
    var chat = a3140Running()
    let steps = [
        PhoneStep(id: "search", kind: .search, label: "", preview: "", status: .running),
        PhoneStep(id: "read", kind: .read, label: "", preview: "file", status: .running),
        PhoneStep(id: "edit", kind: .edit, label: "", preview: "old file", status: .done),
    ]
    chat.blocks.append(PhoneChatEntry(id: "steps", block: .tool(title: "", status: "running", steps: steps)))
    #expect(PhoneWorkingLine.label(for: chat) == "Reading the code…")
    chat.blocks.append(PhoneChatEntry(id: "answer", block: .agentText([])))
    #expect(PhoneWorkingLine.label(for: chat) == nil)
}

@MainActor @Test func a3140_approvalOrCompletedTurnSuppressesActivity() {
    var chat = a3140Running()
    chat.tabs = ChatValues.sample.tabs
    #expect(PhoneWorkingLine.label(for: chat) == nil)
    chat.tabs = []
    chat.blocks = [PhoneChatEntry(id: "end", block: .turnEnd([]))]
    #expect(PhoneWorkingLine.label(for: chat) == nil)
}
