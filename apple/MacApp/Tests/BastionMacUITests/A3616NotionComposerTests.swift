import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a3616_switchingLayoutsRepaintsSendInPlaceWithoutEditingTheDraft() throws {
    let name = "a3616." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    let original = Theme.style
    defer {
        defaults.removePersistentDomain(forName: name)
        Theme.style = original
    }
    Theme.style = StyleTokens.of("notion")
    var model = ComposerModel()
    model.draft = "Send the draft"
    model.hostName = "Home Mac"
    let composer = ComposerView(model: model)
    let settings = AppearanceSettings(defaults: defaults)
    composer.appearanceSettings = settings
    let window = host(composer, size: NSSize(width: 720, height: composer.preferredHeight))
    defer { window.orderOut(nil) }
    var actions = [ComposerAction]()
    composer.onAction = { actions.append($0) }
    let text = try #require(find(composer, ComposerID.text) as? NSTextView)
    let box = try #require(find(composer, ComposerID.box))
    let send = try #require(find(composer, ComposerID.send) as? NSButton)
    #expect(send.layer?.backgroundColor == Theme.Color.text.cgColor)
    #expect(window.makeFirstResponder(text))
    let selection = NSRange(location: 5, length: 3)
    text.setSelectedRange(selection)
    let frame = send.frame
    settings.layout = .notion
    composer.layoutSubtreeIfNeeded()
    #expect(find(composer, ComposerID.send) === send && send.frame == frame)
    #expect(box.layer?.cornerRadius == NotionMetrics.composerRadius)
    #expect(box.layer?.borderColor == Theme.style.text.color(NotionMetrics.composerFocusAlpha).cgColor)
    #expect(send.layer?.backgroundColor == Theme.style.accent.color().cgColor)
    #expect(send.contentTintColor == NotionMetrics.white.color())
    #expect(text.string == model.draft && text.selectedRange() == selection)
    #expect(window.firstResponder === text && actions.isEmpty)
    Attachment.record(try Snapshotter.png(of: composer, size: composer.frame.size), named: "a3616-ready.png")

    Theme.style = StyleTokens.of("graphite")
    composer.applyColors()
    composer.layoutSubtreeIfNeeded()
    let light = try #require(find(composer, ComposerID.send) as? NSButton)
    #expect(light.layer?.backgroundColor == Theme.style.accent.color().cgColor)
    #expect(light.contentTintColor == Theme.style.window.color())
    settings.layout = .classic
    #expect(box.layer?.cornerRadius == Theme.Chat.composerRadius)
    #expect(light.layer?.backgroundColor == Theme.Color.text.cgColor)
    #expect(text.string == model.draft && text.selectedRange() == selection)
    #expect(window.firstResponder === text && actions.isEmpty)
    settings.layout = .notion
    #expect(press(composer, ComposerID.send))
    #expect(actions == [.send(model.draft), .draftChanged("")])
}

@MainActor @Test func a3616_narrowDisabledAndRunningKeepTheOriginalActions() throws {
    let name = "a3616." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let settings = AppearanceSettings(defaults: defaults)
    settings.layout = .notion
    var model = ComposerModel()
    model.draft = "   "
    let composer = ComposerView(model: model)
    composer.appearanceSettings = settings
    let window = host(composer, size: NSSize(width: 336, height: composer.preferredHeight))
    defer { window.orderOut(nil) }
    var actions = [ComposerAction]()
    composer.onAction = { actions.append($0) }
    let send = try #require(find(composer, ComposerID.send) as? NSButton)
    #expect(!send.isEnabled && send.contentTintColor == Theme.Color.mute)
    #expect(send.layer?.backgroundColor == Theme.style.text.color(Theme.style.pressAlpha).cgColor)
    model.isRunning = true
    composer.model = model
    composer.layoutSubtreeIfNeeded()
    let stop = try #require(find(composer, ComposerID.stop) as? NSButton)
    settings.layout = .classic
    settings.layout = .notion
    #expect(find(composer, ComposerID.stop) === stop)
    #expect(stop.layer?.backgroundColor == Theme.Color.text.cgColor)
    #expect(stop.isEnabled && actions.isEmpty)
    #expect(press(composer, ComposerID.stop))
    #expect(actions == [.stop])
}
