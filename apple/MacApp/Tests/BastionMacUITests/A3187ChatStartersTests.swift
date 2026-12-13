import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private let git = A3002Place.seoul
private let chatID = A3002Place.seoulChat

@MainActor private func starters(_ scene: A3002Chat) -> [ChatStarterButton] {
    scene.pane.list.subviews.compactMap { $0 as? ChatStarterButton }.filter { !$0.isHiddenOrHasHiddenAncestor }
}

@MainActor @Test func a3187_startersFillTheRealComposerOnceAndNeverSubmit() throws {
    let labels = ["Review the changes", "Run the tests", "Explain this branch"]
    let prompts = [
        "Review the diff before I open the PR. Only real bugs.",
        "Run the tests and tell me what fails.",
        "Explain what this branch changes, in a few lines.",
    ]
    for index in labels.indices {
        let scene = A3002Chat(git, chatID)
        let buttons = starters(scene)
        try #require(buttons.count == 3)
        #expect(buttons.map { $0.accessibilityLabel() } == labels)
        #expect(buttons.map { $0.starter.symbol } == ["doc.text.magnifyingglass", "flask", "book"])
        let button = buttons[index]
        #expect(button.accessibilityRole() == .button)
        #expect(button.accessibilityHelp()?.contains(prompts[index]) == true)
        #expect(button.subviews.compactMap { ($0 as? NSImageView)?.image }.count == 1)
        let editor = try #require(scene.pane.composerText)
        let send = scene.pane.composer.onAction
        var actions: [ComposerAction] = []
        scene.pane.composer.onAction = { actions.append($0); send?($0) }
        button.performClick(nil)
        scene.layout()
        #expect(scene.box == prompts[index] && scene.chat.draft(of: chatID) == prompts[index])
        #expect(scene.shell.window?.firstResponder === editor)
        #expect(editor.selectedRange() == NSRange(location: prompts[index].utf16.count, length: 0))
        #expect(starters(scene).isEmpty)
        button.performClick(nil)
        #expect(actions == [.draftChanged(prompts[index])])
        #expect(scene.host.sent.isEmpty && scene.chat.state.queue.isEmpty)
        scene.type("")
        scene.layout()
        #expect(starters(scene).count == 3)
    }
}

@MainActor @Test func a3187_buttonsStayWithTheirOriginalChatAndRespectFoldersAndChief() throws {
    let scene = A3002Chat(git, chatID)
    let stale = try #require(starters(scene).first)
    scene.show(A3002Place.notesFolder, A3002Place.notesChat)
    #expect(starters(scene).map(\.starter) == [.tests])
    stale.performClick(nil)
    #expect(scene.box.isEmpty && scene.chat.draft(of: chatID).isEmpty)
    let tests = try #require(starters(scene).first)
    tests.performClick(nil)
    #expect(scene.box == "Run the tests and tell me what fails.")
    scene.show(git, chatID)
    stale.performClick(nil)
    #expect(scene.box.isEmpty && scene.chat.draft(of: A3002Place.notesChat) == "Run the tests and tell me what fails.")
    let thread = try #require(scene.host.work.chiefThreads.first)
    scene.show(thread.workspaceID, thread.chatID)
    #expect(starters(scene).isEmpty)
}

@MainActor @Test func a3187_refusesChangedEditorFilesMarkedTextOrDisabledState() throws {
    let scene = A3002Chat(git, chatID)
    let editor = try #require(scene.pane.composerText)
    let button = try #require(starters(scene).first)
    var model = scene.pane.composer.model
    let chip = ComposerAttachment(id: "photo", name: "photo.png", bytes: 42, isImage: true, state: .uploading(0))
    model.attachments = [chip]
    scene.pane.composer.model = model
    button.performClick(nil)
    #expect(scene.box.isEmpty && scene.pane.composer.model.attachments == [chip])
    model.attachments = []
    scene.pane.composer.model = model
    editor.isEditable = false
    button.performClick(nil)
    #expect(scene.box.isEmpty)
    editor.isEditable = true
    editor.string = " "
    button.performClick(nil)
    #expect(scene.box == " ")
    editor.string = ""
    scene.shell.window?.makeFirstResponder(editor)
    editor.setMarkedText("字", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 0, length: 0))
    try #require(editor.hasMarkedText())
    button.performClick(nil)
    #expect(editor.hasMarkedText() && scene.box == "字")
    editor.unmarkText()
    scene.type("existing draft")
    scene.render()
    #expect(starters(scene).isEmpty && scene.chat.draft(of: chatID) == "existing draft")
}

@MainActor @Test func a3187_neverOffersStartersWhileBusyOfflineLoadingOrWithHistory() throws {
    let scene = A3002Chat(git, chatID)
    let empty = scene.chat.state
    let original = try #require(starters(scene).first)
    scene.chat.isReady = { _ in false }
    original.performClick(nil)
    #expect(scene.box.isEmpty)
    scene.render()
    #expect(starters(scene).isEmpty)
    scene.chat.isReady = { _ in true }
    let changes: [(inout ChatState) -> Void] = [
        { $0.chat.state = .running }, { $0.chat.state = .starting }, { $0.chat.state = .requiresAction },
        { $0.chat.queued = 1 }, { $0.chat.pendingApprovals = 1 }, { $0.lastSeq = 1 }, { $0.oldestSeq = 2 },
        { $0.chat.chatID = "" }, { $0.startSteps = BNStartSteps() }, { $0.chat.nativeSessionID = "previous" },
    ]
    for change in changes {
        var state = empty
        change(&state)
        scene.states[chatID] = state
        scene.render()
        #expect(starters(scene).isEmpty)
    }
    scene.states[chatID] = empty
    scene.render()
    let button = try #require(starters(scene).first)
    scene.states[chatID]?.lastSeq = 1
    button.performClick(nil)
    #expect(scene.box.isEmpty)
    let workspace = try #require(scene.host.work.workspaces.firstIndex { $0.workspaceID == git })
    scene.states[chatID] = empty
    scene.host.work.workspaces[workspace].state = .creating
    scene.render()
    #expect(starters(scene).isEmpty)
}

@MainActor @Test func a3187_emptyTitleContextAndStartersFitAfterResizeAndReplay() throws {
    let scene = A3002Chat(git, chatID)
    let list = scene.pane.list
    let title = try #require(find(list, ChatListID.emptyTitle) as? NSTextField)
    let context = try #require(find(list, ChatListID.empty) as? NSTextField)
    #expect(title.stringValue == "What should we change?" && context.stringValue.contains("seoul"))
    for size in [NSSize(width: 720, height: 480), NSSize(width: 160, height: 190), NSSize(width: 160, height: 80), NSSize(width: 860, height: 560)] {
        list.frame.size = size
        list.layoutSubtreeIfNeeded()
        #expect(title.frame.maxY <= context.frame.minY)
        let buttons = starters(scene)
        #expect(buttons.count == (size.height == 80 ? 0 : 3))
        var previous = context.frame
        for button in buttons {
            #expect(previous.maxY <= button.frame.minY && list.bounds.contains(button.frame))
            previous = button.frame
        }
    }
    list.isCatchingUp = true
    list.layoutSubtreeIfNeeded()
    #expect(starters(scene).isEmpty && title.isHidden)
    list.isCatchingUp = false
    list.setRows(chatRows(ChatSamples.reference()), hasOlder: false)
    list.applyPending()
    #expect(starters(scene).isEmpty && title.isHidden)
}
