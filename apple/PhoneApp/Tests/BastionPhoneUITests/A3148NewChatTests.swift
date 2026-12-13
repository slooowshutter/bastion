import Testing

@testable import BastionPhoneUI

@MainActor private func a3148Chat() -> ChatValues {
    var chat = ChatValues.sample
    chat.blocks = []
    chat.tabs = [PhoneChatTab(id: chat.chatID, title: "New chat", state: .idle, selected: true)]
    return chat
}

@MainActor @Test func a3148_onlyAnEmptySyncedChatHasQuickStarts() {
    var chat = a3148Chat()
    #expect(PhoneChatStarter.shows(chat))
    for flag in [\ChatValues.hasOlder, \.running, \.thread, \.catchingUp, \.loadingOlder] {
        chat[keyPath: flag] = true
        #expect(!PhoneChatStarter.shows(chat))
        chat[keyPath: flag] = false
    }
    chat.connected = false
    #expect(!PhoneChatStarter.shows(chat))
    chat.connected = true
    chat.tabs[0].state = .needsYou
    #expect(!PhoneChatStarter.shows(chat))
    chat.tabs[0].state = .idle
    chat.blocks = ChatValues.sample.blocks
    #expect(!PhoneChatStarter.shows(chat))
}

@MainActor @Test func a3148_noBranchActionsInFolders() {
    var chat = a3148Chat()
    #expect(PhoneChatStarter.choices(chat) == [.review, .tests, .description])
    chat.workspace.branch = ""
    #expect(PhoneChatStarter.choices(chat) == [.tests])
}

@MainActor @Test func a3148_existingDraftFilesAndDoubleTapNeverStartAnotherPrompt() throws {
    let chat = a3148Chat()
    var composer = ChatComposer()
    var route = PhoneAttachmentTarget.Route(recordID: "host", workspaceID: chat.workspace.id, chatID: "other")
    func allowed(files: Bool = false) -> Bool {
        PhoneChatStarter.canSend(chat, route: route, composer: composer, hasFiles: files)
    }
    #expect(!allowed())
    route = PhoneAttachmentTarget.Route(recordID: "host", workspaceID: chat.workspace.id, chatID: chat.chatID)
    #expect(!allowed(files: true))
    #expect(allowed())
    composer.edit(PhoneChatStarter.review.rawValue, chat: chat.chatID)
    #expect(!allowed())
    let started = composer.begin(chat: chat.chatID, values: chat)
    let sent = try #require(started)
    composer.edit("", chat: chat.chatID)
    #expect(!allowed())
    composer.finish(chat: chat.chatID, sent: sent, delivered: false)
    #expect(composer.showsError(chat: chat.chatID))
}
