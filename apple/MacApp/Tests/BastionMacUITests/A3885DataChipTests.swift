import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a3885Backspace(_ flags: NSEvent.ModifierFlags = [], repeating: Bool = false) throws -> NSEvent {
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
        windowNumber: 0, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}",
        isARepeat: repeating, keyCode: 51)
    return try #require(event)
}

@MainActor @Test func a3885_onlyADatabaseChipOffersTheSafeDetailsAndRemovesWithBackspace() throws {
    let file = try DataAgentFile(definition: "CREATE TABLE example (category TEXT)", kind: .table)
    let database = ComposerAttachment(id: "database", database: file)
    let ordinary = ComposerAttachment(id: "ordinary", name: database.name, bytes: database.bytes, isImage: false, state: .uploading(0))
    var model = ComposerModel()
    model.attachments = [ordinary, database]
    let box = ComposerView(model: model)
    let seen = Seen<ComposerAction>()
    box.onAction = { seen.actions.append($0) }
    let window = host(box, size: NSSize(width: 720, height: box.preferredHeight))
    defer { window.close() }
    let editor = try #require(find(box, ComposerID.text) as? NSTextView)
    let chip = try #require(find(box, ComposerID.attachment(database.id)))
    let other = try #require(find(box, ComposerID.attachment(ordinary.id)))
    let remove = try #require(find(chip, ComposerID.removeAttachment(database.id)))
    #expect(chip.toolTip?.contains(file.disclosure) == true && chip.toolTip?.contains("example") == false)
    #expect(chip.accessibilityLabel() == chip.toolTip && remove.accessibilityLabel()?.contains(file.label) == true)
    #expect(other.toolTip == nil)
    let key = try a3885Backspace()
    window.makeFirstResponder(nil)
    #expect(!box.handleKey(key))
    try #require(window.makeFirstResponder(editor))
    for flag in [NSEvent.ModifierFlags.command, .shift, .control, .option, .function] {
        let chord = try a3885Backspace(flag)
        #expect(!box.handleKey(chord))
    }
    let held = try a3885Backspace(repeating: true)
    #expect(!box.handleKey(held) && seen.actions.isEmpty)
    #expect(box.handleKey(key))
    #expect(seen.actions == [.removeAttachment(database.id)])
    model.attachments = [ordinary]
    box.model = model
    #expect(!box.handleKey(key))
    #expect(seen.actions == [.removeAttachment(database.id)])
}

@MainActor @Test func a3885_dataKeepsDraftAndMarkedTextAndCanSendOnItsOwn() throws {
    let file = try DataAgentFile(definition: "CREATE VIEW example AS SELECT 1", kind: .view)
    var database = ComposerAttachment(id: "definition", database: file)
    database.state = .ready(path: "definition.sql")
    var model = ComposerModel()
    model.attachments = [database]
    let box = ComposerView(model: model)
    let seen = Seen<ComposerAction>()
    box.onAction = { seen.actions.append($0) }
    let window = host(box, size: NSSize(width: 480, height: box.preferredHeight))
    defer { window.close() }
    let editor = try #require(find(box, ComposerID.text) as? NSTextView)
    try #require(window.makeFirstResponder(editor))
    let send = try #require(find(box, ComposerID.send) as? NSButton)
    #expect(send.isEnabled)
    send.performClick(nil)
    #expect(seen.actions.contains(.send("")))
    let key = try a3885Backspace()
    editor.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 0, length: 0))
    #expect(editor.hasMarkedText() && !box.handleKey(key))
    editor.unmarkText()
    #expect(!editor.string.isEmpty && !box.handleKey(key))
    #expect(!seen.actions.contains(.removeAttachment(database.id)))
}
