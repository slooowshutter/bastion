import Testing
@testable import BastionPhoneUI

@MainActor @Test func a3643_onlyARealMachineOnAnEmptyChatIsNamed() {
    var chat = ChatValues.sample
    chat.blocks = []
    chat.tabs = [PhoneChatTab(id: chat.chatID, title: "New chat", state: .idle, selected: true)]
    func machine() -> String? { PhoneNewChat(values: chat, available: true, send: { _ in }).machineName }
    chat.workspace.machine = .work
    #expect(machine() == "Work Mac")
    chat.workspace.machine.name = "Misleading\nMac"
    #expect(machine() == nil)
    chat.workspace.machine.name = " "
    #expect(machine() == nil)
    chat.workspace.machine = .home
    chat.catchingUp = true
    #expect(machine() == nil)
    chat.catchingUp = false
    chat.thread = true
    #expect(machine() == nil)
    chat.thread = false
    #expect(machine() == "Home Mac")
}
