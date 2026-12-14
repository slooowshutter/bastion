import AppKit
import Combine
import Testing
@testable import BastionMacUI

@MainActor private func a4036Window() throws -> DockWindowController {
    _ = NSApplication.shared
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    owner.root.layoutSubtreeIfNeeded()
    return owner
}

@MainActor @Test func a4036_theTwoCommandsUseTheRegisteredChatChoicesAndKeepTheirSettingsLinks() throws {
    let owner = try a4036Window()
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    let defaults = MemoryDefaults()
    let chat = ChatSettings(defaults: defaults)
    palette.settingsGroups = [[.chatPage(settings: chat)]]
    var messages = [String](), opened = [String]()
    palette.announceConfirmation = { text, _ in messages.append(text) }
    palette.openSettingsPage = { page, row in opened.append("\(page.rawValue)/\(row)") }
    var changes = 0
    let observer = NotificationCenter.default.publisher(for: ChatSettings.didChange, object: chat).sink { _ in changes += 1 }
    defer { observer.cancel() }

    let actions = [(ChatSetting.send, "Chat: Change send key…"), (ChatSetting.whileWorking, "Chat: Change steering or queueing…")]
    for (field, title) in actions {
        palette.open(">", animated: false)
        let links = palette.items.filter { $0.label == "Chat: \(field.label)" }
        try #require(links.count == 1 && links.first?.aside == nil)
        links.first?.run()
        #expect(!palette.isOpen && opened.last == "chat/" + field.id)

        let choices = chat.choices(of: field)
        for choice in choices.reversed() {
            palette.open(">" + title, animated: false)
            let item = try #require(palette.items.first)
            let before = chat.value(of: field)
            let shown = try #require(choices.first { $0.value == before })
            #expect(item.label == title && item.aside == .text(shown.label))
            let card = try #require(palette.card)
            let selected = try #require(card.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
            #expect(selected.accessibilityLabel() == "\(title), \(shown.label)")
            let editor = try #require(card.field.currentEditor() as? NSTextView)
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            #expect(palette.items.map(\.label) == choices.map(\.label))
            #expect(palette.items.filter(\.checked).map(\.key) == [before])
            editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
            #expect(chat.value(of: field) == before && messages.count == changes)
            try #require(palette.items.indices.contains(palette.selected))
            try #require(palette.items[palette.selected].key == choice.value)
            let previous = changes
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            #expect(!palette.isOpen && defaults.string(forKey: field.key) == choice.value)
            #expect(changes == previous + 1 && messages.count == changes)
            #expect(messages.last == "\(title), \(choice.label)" && palette.shownToast == messages.last)
            #expect(palette.recentCommands.first == item.key)
        }
        palette.open(">" + title, animated: false)
        let gear = try #require(palette.items.first?.gear)
        gear()
        #expect(!palette.isOpen && opened.last == "chat/" + field.id)
    }
    #expect(changes == 4 && opened.count == 4 && !chat.isChanged)
    for field in ChatSetting.all where field != .send && field != .whileWorking {
        #expect(defaults.object(forKey: field.key) == nil)
    }
}

@MainActor @Test func a4036_filterEscapeAndChangingStepsDoNotSendOrKeepAStatusPreview() throws {
    let owner = try a4036Window()
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    let defaults = MemoryDefaults()
    let chat = ChatSettings(defaults: defaults)
    let status = StatusBarSettings(defaults: defaults)
    palette.settingsGroups = [[.chatPage(settings: chat), .statusBarPage(settings: status)]]
    palette.open(">status bar style", animated: false)
    let style = try #require(palette.items.first { $0.key == "set:statusBar.style" })
    style.run()
    palette.setText("Quiet")
    #expect(status.stylePreview?.style == "quiet")
    palette.open(">change steering", animated: false)
    #expect(status.stylePreview == nil && !status.isChanged)
    palette.runSelected()
    palette.setText("Queue")
    let stale = try #require(palette.items.first)
    #expect(stale.label == "Queue" && !stale.checked)
    palette.setText("no such choice")
    stale.run()
    #expect(palette.items.isEmpty && palette.isOpen)
    palette.setText("")
    let editor = try #require(palette.card?.field.currentEditor() as? NSTextView)
    editor.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
    #expect(palette.step.isRoot)
    palette.setText(">change send key")
    palette.runSelected()
    palette.move(1)
    let send = try #require(palette.items.last)
    editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    #expect(!palette.isOpen)
    palette.open(">change send key", animated: false)
    send.run()
    #expect(palette.isOpen && palette.step.isRoot)
    #expect(!chat.isChanged && palette.recentCommands.isEmpty && palette.shownToast == nil)
    #expect(defaults.object(forKey: ChatSetting.send.key) == nil && defaults.object(forKey: ChatSetting.whileWorking.key) == nil)
}

@MainActor @Test func a4036_outsideEditsAndReplacementRetireTheOriginalPicker() throws {
    let owner = try a4036Window()
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    let chat = ChatSettings(defaults: MemoryDefaults())
    let other = ChatSettings(defaults: MemoryDefaults())
    palette.settingsGroups = []
    palette.open(">change send key", animated: false)
    #expect(palette.items.isEmpty)
    palette.settingsGroups = [[.chatPage(settings: chat)]]
    palette.open(">change send key", animated: false)
    let command = try #require(palette.items.first)
    chat.set(.send, to: "cmd")
    command.run()
    #expect(palette.step.isRoot && chat.sendsWithCommand)
    palette.open(">change send key", animated: false)
    palette.runSelected()
    let stale = try #require(palette.items.first { $0.key == "enter" })
    chat.restore()
    chat.set(.send, to: "cmd")
    stale.run()
    #expect(palette.isOpen && chat.sendsWithCommand)
    palette.open(">change steering", animated: false)
    palette.runSelected()
    let queue = try #require(palette.items.first { $0.key == "queue" })
    palette.settingsGroups = [[.chatPage(settings: other)]]
    queue.run()
    #expect(palette.isOpen && chat.steersWhileWorking && other.steersWhileWorking)
    #expect(palette.recentCommands.isEmpty && palette.shownToast == nil)
}
