import Testing
@testable import BastionPhoneUI

@Suite("Bug RestoreLastChat")
struct BugRestoreLastChatTests {
    // The last chat opened over a Chief thread or another tab, and flipped the tab to Workspaces.
    @Test func bug_last_chat_does_not_open_over_another_place() {
        let chat = PhoneLiveRoute.chat(recordID: "r", workspaceID: "w")
        let thread = PhoneChiefRoute.thread(recordID: "r", chatID: "c")
        #expect(PhoneRoot.canRestoreLastChat(path: [], needsPath: [], chiefPath: [], tab: .workspaces))
        for tab in [PhoneTab.chief, .ideas, .needsYou] {
            #expect(!PhoneRoot.canRestoreLastChat(path: [], needsPath: [], chiefPath: [], tab: tab))
        }
        #expect(!PhoneRoot.canRestoreLastChat(path: [chat], needsPath: [], chiefPath: [], tab: .workspaces))
        #expect(!PhoneRoot.canRestoreLastChat(path: [], needsPath: [chat], chiefPath: [], tab: .workspaces))
        #expect(!PhoneRoot.canRestoreLastChat(path: [], needsPath: [], chiefPath: [thread], tab: .workspaces))
    }
}
