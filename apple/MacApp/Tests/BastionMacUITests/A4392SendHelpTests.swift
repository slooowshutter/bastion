import AppKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a4392_sendHelpFollowsTheKeysAndTheCurrentStore() throws {
    let settings = ChatSettings(defaults: MemoryDefaults())
    let composer = ComposerView(model: ComposerModel())
    composer.settings = settings
    let seen = Seen<ComposerAction>()
    composer.onAction = { seen.actions.append($0) }
    let window = host(composer, size: NSSize(width: 900, height: composer.preferredHeight))
    defer { window.close() }
    let text = try #require(find(composer, ComposerID.text) as? NSTextView)
    window.makeFirstResponder(text)
    func type(_ words: String) {
        text.insertText(words, replacementRange: NSRange(location: text.string.utf16.count, length: 0))
    }
    func key(_ flags: NSEvent.ModifierFlags = []) throws {
        text.keyDown(with: try #require(keyEvent("\r", flags, code: returnKeyCode)))
    }
    func check(_ help: String, enabled: Bool) throws {
        composer.layoutSubtreeIfNeeded()
        let send = try #require(find(composer, ComposerID.send) as? NSButton)
        #expect(send.isEnabled == enabled)
        #expect(send.toolTip == help)
        #expect(send.accessibilityHelp() == help)
    }

    let ordinary = "Return sends. Shift-Return adds a new line."
    let command = "Command-Return sends. Return adds a new line."
    try check(ordinary, enabled: false)
    type("One")
    try key(.shift)
    type("more")
    try check(ordinary, enabled: true)
    try key()
    #expect(seen.actions.contains(.send("One\nmore")))

    type("Two")
    #expect(settings.set(.send, to: "cmd"))
    try check(command, enabled: true)
    try key()
    #expect(text.string == "Two\n")
    type("lines")
    try key(.command)
    #expect(seen.actions.contains(.send("Two\nlines")))

    let replacement = ChatSettings(defaults: MemoryDefaults())
    composer.settings = replacement
    try check(ordinary, enabled: false)
    #expect(replacement.set(.send, to: "cmd"))
    #expect(settings.set(.send, to: "enter"))
    try check(command, enabled: false)
}

@MainActor @Test func a4392_sendHelpStaysOffStopAndDone() throws {
    var model = ComposerModel()
    model.isRunning = true
    let composer = ComposerView(model: model)
    composer.settings = ChatSettings(defaults: MemoryDefaults())
    let window = host(composer, size: NSSize(width: 900, height: composer.preferredHeight))
    defer { window.close() }
    #expect(composer.settings.set(.send, to: "cmd"))
    let stop = try #require(find(composer, ComposerID.stop) as? NSButton)
    #expect(stop.toolTip == nil)
    #expect(stop.accessibilityHelp()?.contains("Return") != true)

    model.dictation = ComposerDictation(startedAt: Date())
    composer.model = model
    composer.layoutSubtreeIfNeeded()
    #expect(composer.settings.set(.send, to: "enter"))
    let done = try #require(find(composer, ComposerID.dictateDone) as? NSButton)
    #expect(done.toolTip == "Done: the words stay in the text")
    #expect(done.accessibilityHelp()?.contains("Return") != true)
    #expect(done.accessibilityLabel() == "Done dictating")
}
