import Testing

@testable import BastionPhoneUI

@Test func a3143_changesOnlyForThisMachineAndWorkspace() {
    let chat = PhoneAttachmentTarget.Route(recordID: "first", workspaceID: "workspace", chatID: "chat")
    let key = PhoneGitKey(recordID: "first", workspaceID: "workspace")
    let action = PhoneAttachmentAction.changes
    #expect(action.available(on: chat, thread: false, changes: key))
    #expect(!action.available(on: chat, thread: true, changes: key))
    #expect(!action.available(on: chat, thread: false, changes: nil))
    #expect(!action.available(on: chat, thread: false, changes: PhoneGitKey(recordID: "second", workspaceID: "workspace")))
    #expect(!action.available(on: chat, thread: false, changes: PhoneGitKey(recordID: "first", workspaceID: "other")))
}

@Test func a3143_terminalInPlainFolderButNotChief() {
    let chat = PhoneAttachmentTarget.Route(recordID: "host", workspaceID: "folder", chatID: "chat")
    #expect(PhoneAttachmentAction.terminal.available(on: chat, thread: false, changes: nil))
    #expect(!PhoneAttachmentAction.terminal.available(on: chat, thread: true, changes: nil))
    for action in [PhoneAttachmentAction.files, .camera, .photos] {
        #expect(action.available(on: chat, thread: true, changes: nil))
    }
}
