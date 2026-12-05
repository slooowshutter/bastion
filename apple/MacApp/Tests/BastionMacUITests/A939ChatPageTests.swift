import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A939: the Chat page of the Settings window, and what its
// settings do to an open chat and to its composer. Every store here is on
// defaults of its own. Pictures go to `shotsDir` and to /tmp/a939-shots/.

private let a939Shots: URL = {
    let url = URL(fileURLWithPath: "/tmp/a939-shots")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}()

/// Keeps a picture for the lead, in both places.
private func keep(_ png: Data, as name: String) throws {
    try png.write(to: shotsDir.appendingPathComponent(name))
    try png.write(to: a939Shots.appendingPathComponent(name))
}

/// A Chat page store on defaults of its own. `finish()` removes them.
@MainActor
private final class A939Store {
    let suite = "a939-\(UUID().uuidString)"
    let defaults: UserDefaults
    let settings: ChatSettings

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        settings = ChatSettings(defaults: defaults)
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}

/// Counts the changes that a store posts.
@MainActor
private final class Posts: NSObject {
    var count = 0

    init(_ settings: ChatSettings) {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(posted(_:)), name: ChatSettings.didChange, object: settings)
    }

    @objc private func posted(_ note: Notification) {
        count += 1
    }
}

/// The Settings window, never on the screen, with the Chat page on a store of its own.
@MainActor
private final class A939Window {
    let suite = "a939-window-\(UUID().uuidString)"
    let style: StyleModel
    let store: A939Store
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(theme: String = "graphite") throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        store = try A939Store()
        let settings = store.settings
        let groups = SettingsPage.groups.map { group in group.map { $0.id == .chat ? SettingsPage.chatPage(settings: settings) : $0 } }
        controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        store.finish()
    }

    /// The window as a PNG once SwiftUI took in the changes, kept as `name`.
    @discardableResult
    func shot(_ name: String) throws -> Data {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
        let png = try controller.picture()
        try keep(png, as: name)
        return png
    }
}

/// An open chat: its pane (the list over the composer) in a window that is never shown, on a store of its own.
@MainActor
private final class A939Chat {
    let pane = ChatPaneView()
    let seen = Seen<ChatListAction>()
    let rows: [ChatRow]
    let size = NSSize(width: 900, height: 1500)
    private var window: NSWindow?
    var list: ChatListView { pane.list }

    init(_ rows: [ChatRow], settings: ChatSettings) {
        self.rows = rows
        pane.list.settings = settings
        pane.composer.settings = settings
        pane.list.host = homeMac
        pane.list.onAction = { [seen] in seen.actions.append($0) }
        var composer = ComposerModel()
        composer.modelID = "opus"
        composer.effort = "xhigh"
        composer.hostName = "Home Mac"
        pane.composer.model = composer
        window = host(pane, size: size)
        list.setRows(rows, hasOlder: false)
        pane.applyOffScreen()
    }

    /// The IDs of the rows in the table, in order.
    var shownIDs: [String] {
        let table = list.tableView
        return (0..<table.numberOfRows).compactMap { index in
            table.view(atColumn: 0, row: index, makeIfNecessary: true)?.identifier?.rawValue.replacingOccurrences(of: "chat.row.", with: "")
        }
    }

    /// The cell view of a row in the table.
    func cell(_ id: String) -> NSView? {
        guard let index = shownIDs.firstIndex(of: id) else { return nil }
        return list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true)
    }

    func height(_ id: String) -> CGFloat {
        guard let index = shownIDs.firstIndex(of: id) else { return -1 }
        return list.tableView.rect(ofRow: index).height
    }

    /// The top of a row's content in its cell: the gap above it.
    func gap(_ id: String) -> CGFloat? {
        guard let cell = cell(id) else { return nil }
        cell.layoutSubtreeIfNeeded()
        return cell.subviews.first?.frame.minY
    }

    /// The pane as the app draws it off the screen, kept as `name`.
    func shot(_ name: String) throws {
        pane.applyOffScreen()
        try keep(try Snapshotter.png(of: pane, size: size), as: name)
    }
}

/// The colors of a picture down a line of points, the picture decoded once.
@MainActor
private func column(_ png: Data, x: CGFloat, from top: CGFloat, to bottom: CGFloat) throws -> [NSColor] {
    let bitmap = try #require(NSBitmapImageRep(data: png))
    return stride(from: top, to: bottom, by: 1).compactMap { y in bitmap.colorAt(x: Int(x * 2), y: Int(y * 2))?.usingColorSpace(.sRGB) }
}

/// How many runs of the switches' blue a line of colors holds. A picture is in the device's RGB
/// (`Snapshotter`), which moves a saturated color: `SettingsMetrics.blue` reads lighter there, so this looks
/// for a clear blue, far from the grey of a switch that is off, its white knob and the page.
private func blueRuns(in colors: [NSColor]) -> Int {
    var count = 0
    var inside = false
    for each in colors {
        let hit = each.blueComponent > 0.8 && each.blueComponent - each.redComponent > 0.4 && each.alphaComponent > 0.99
        if hit, !inside { count += 1 }
        inside = hit
    }
    return count
}

/// The reference chat, and after it a message with no restore point, an answer, and a turn that was stopped.
private func referenceRows() -> [ChatRow] {
    chatRows(ChatSamples.reference()) + [
        .user(
            UserRow(
                id: "prompt-x", gapAbove: .message, time: "2:30 PM", blocks: [.paragraph([InlineRun("And on the phone?")])], attachments: [],
                restorePoint: nil)),
        .text(TextRow(id: "text-x", gapAbove: .message, block: .paragraph([InlineRun("I stopped there.")]), isStreaming: false)),
        .turnEnd(TurnEndRow(id: "turn-x", gapAbove: .block, model: "Opus 5.5", time: "2:31 PM", duration: "3s", status: "Stopped", isError: false)),
    ]
}

@MainActor @Test func a939_theStoreHoldsTheWebsRowsWithTheirInitialValuesAndSavesEachChange() throws {
    // The web's rows of `chat` that the Mac has, in its order, with its words, groups and controls.
    // Card A318 (CONTRACTS-3.md 18.8 rule 1): "While the agent works" after "Send with".
    #expect(
        ChatSetting.all.map(\.id) == ["chat.model", "chat.effort", "chat.send", "chat.whileWorking", "chat.thinking", "chat.toolsOpen", "chat.times"])
    #expect(
        ChatSetting.all.map(\.label) == [
            "Model", "Effort", "Send with", "While the agent works", "What the agent thought", "Open tool groups", "Times and durations",
        ])
    #expect(
        ChatSetting.all.map(\.group) == [
            "New messages", "New messages", "New messages", "New messages", "What a chat shows", "What a chat shows", "What a chat shows",
        ])
    #expect(
        ChatSetting.all.map(\.key) == [
            "settings.chat.model", "settings.chat.effort", "settings.chat.send", "settings.chat.whileWorking", "settings.chat.thinking",
            "settings.chat.toolsOpen", "settings.chat.times",
        ])
    #expect(ChatSetting.send.control == .segmented && ChatSetting.send.choices.map(\.label) == ["Return", "⌘ Return"])
    #expect(ChatSetting.all.dropFirst(4).allSatisfy { $0.control == .toggle })
    #expect(ChatSetting.toolsOpen.description == "Show each file read, search and command without a click.")

    let store = try A939Store()
    defer { store.finish() }
    let settings = store.settings
    // Nothing saved: the web's initial values.
    #expect(ChatSetting.all.map { settings.value(of: $0) } == ["", "", "enter", "steer", "true", "false", "true"])
    #expect(!settings.sendsWithCommand && settings.showsThinking && !settings.opensTools && settings.showsTimes)

    let posts = Posts(settings)
    #expect(settings.set(.thinking, to: "false"))
    #expect(posts.count == 1 && !settings.showsThinking)
    #expect(store.defaults.object(forKey: "settings.chat.thinking") as? Bool == false)
    #expect(settings.set(.thinking, to: "false") && posts.count == 1, "the same value again changes nothing")
    #expect(settings.set(.send, to: "cmd") && settings.sendsWithCommand && posts.count == 2)
    #expect(store.defaults.string(forKey: "settings.chat.send") == "cmd")
    // A value that the row cannot hold is refused.
    #expect(!settings.set(.send, to: "shift") && !settings.set(.times, to: "yes"))
    #expect(settings.value(of: .send) == "cmd" && settings.showsTimes && posts.count == 2)

    // A new store on the same defaults reads them; a saved value that the row cannot hold is its initial one.
    store.defaults.set("open", forKey: ChatSetting.toolsOpen.key)
    store.defaults.set(false, forKey: ChatSetting.times.key)
    let again = ChatSettings(defaults: store.defaults)
    #expect(ChatSetting.all.map { again.value(of: $0) } == ["", "", "cmd", "steer", "false", "false", "false"])
    store.defaults.set("both", forKey: ChatSetting.send.key)
    #expect(ChatSettings(defaults: store.defaults).value(of: .send) == "enter")
}

@MainActor @Test func a939_eachSettingChangedShowsOnAnOpenChatAtOnce() throws {
    let store = try A939Store()
    defer { store.finish() }
    let settings = store.settings
    let rows = referenceRows()
    let chat = A939Chat(rows, settings: settings)
    let list = chat.list
    #expect(chat.shownIDs == rows.map(\.id))
    try chat.shot("a939-chat-as-made.png")

    let thoughts = rows.compactMap { row -> ReasoningRow? in if case .reasoning(let value) = row { value } else { nil } }
    let reasoning = try #require(thoughts.first)
    let tools = try #require(rows.compactMap { row -> ToolsRow? in if case .tools(let value) = row { value } else { nil } }.first)
    let ends = rows.compactMap { row -> TurnEndRow? in if case .turnEnd(let value) = row { value } else { nil } }
    let users = rows.compactMap { row -> UserRow? in if case .user(let value) = row { value } else { nil } }
    let restorable = try #require(users.first { $0.restorePoint != nil })
    let plain = try #require(users.first { $0.restorePoint == nil })
    let afterReasoning = try #require(rows.firstIndex { $0.id == reasoning.id }.map { rows[$0 + 1] })
    #expect(chat.gap(reasoning.id) == Theme.Chat.gapMessage && afterReasoning.gapAbove == .block)
    #expect(chat.gap(afterReasoning.id) == Theme.Chat.gapBlock)
    let restorableHeight = chat.height(restorable.id)
    let plainHeight = chat.height(plain.id)
    let toolsHeight = chat.height(tools.id)

    // "What the agent thought" off: the line is gone at once, with no frame and no new rows; the row after it
    // takes its space, the first after the message.
    list.applyPending()
    #expect(list.lastChange == ChatListChange())
    #expect(settings.set(.thinking, to: "false"))
    #expect(chat.shownIDs == rows.map(\.id).filter { id in !thoughts.contains { $0.id == id } })
    #expect(list.lastChange.removed == thoughts.map(\.id))
    #expect(Set(list.lastChange.reloaded) == Set(chat.shownIDs), "every row is drawn again once")
    list.layoutSubtreeIfNeeded()
    #expect(chat.gap(afterReasoning.id) == Theme.Chat.gapMessage)
    // A stream that sends the same rows again reloads nothing: nothing is measured at each frame.
    list.setRows(rows, hasOlder: false)
    list.applyPending()
    #expect(list.lastChange == ChatListChange())
    try chat.shot("a939-chat-no-thought.png")

    // "Open tool groups" on: the group shows its lines with no click; a click closes it, and the list
    // asks its owner to turn the same key as before.
    #expect(findAll(try #require(chat.cell(tools.id)), prefix: "chat.toolLine.").isEmpty)
    let closedHeight = chat.height(tools.id)
    #expect(settings.set(.toolsOpen, to: "true"))
    let open = try #require(chat.cell(tools.id))
    #expect(findAll(open, prefix: "chat.toolLine.").count == tools.lines.count)
    #expect(chat.height(tools.id) > closedHeight)
    #expect(press(open, ChatBlockID.toolsToggle(tools.id)))
    #expect(chat.seen.actions.last == .toggle(tools.id))
    list.expanded = [tools.id]
    list.applyPending()
    #expect(findAll(try #require(chat.cell(tools.id)), prefix: "chat.toolLine.").isEmpty)
    #expect(chat.height(tools.id) == closedHeight)
    list.expanded = []
    list.applyPending()
    try chat.shot("a939-chat-tools-open.png")

    // "Times and durations" off: no time under a message, no line of model, time and duration under an
    // answer; a stopped turn keeps its status alone, and "Restore to here" takes the time's place.
    #expect(shownText(chat.cell(restorable.id)).contains(restorable.time))
    #expect(settings.set(.times, to: "false"))
    let gone = ends.filter { $0.status == nil }.map(\.id)
    #expect(!gone.isEmpty && gone.allSatisfy { !chat.shownIDs.contains($0) })
    #expect(shownText(chat.cell("turn-x")) == "Stopped")
    for user in users {
        #expect(!shownText(chat.cell(user.id)).contains(user.time))
    }
    #expect(chat.height(restorable.id) == restorableHeight, "the line stays for Restore to here")
    #expect(chat.height(plain.id) == plainHeight - Theme.Chat.userTimeTop - Theme.Chat.userTimeLineHeight)
    let restoreCell = try #require(chat.cell(restorable.id))
    restoreCell.layoutSubtreeIfNeeded()
    let restore = try #require(find(restoreCell, ChatListID.restore(restorable.id)))
    let content = try #require(restore.superview)
    #expect(abs(restore.frame.maxX - (content.bounds.width - Theme.Chat.userTimeRight)) < 0.5)
    try chat.shot("a939-chat-no-times.png")

    // A setting that the rows do not read ("Send with") draws nothing again.
    list.applyPending()
    #expect(settings.set(.send, to: "cmd"))
    #expect(list.lastChange == ChatListChange())

    // Everything back: the chat as it was.
    #expect(settings.set(.thinking, to: "true") && settings.set(.toolsOpen, to: "false") && settings.set(.times, to: "true"))
    #expect(chat.shownIDs == rows.map(\.id))
    #expect(chat.height(restorable.id) == restorableHeight && chat.height(plain.id) == plainHeight && chat.height(tools.id) == toolsHeight)
    #expect(shownText(chat.cell(ends[0].id)).contains("worked for"))
    list.layoutSubtreeIfNeeded()
    #expect(chat.gap(afterReasoning.id) == Theme.Chat.gapBlock)
}

@MainActor @Test func a939_theComposerSendsWithTheKeyOfTheSetting() throws {
    let store = try A939Store()
    defer { store.finish() }
    let composer = ComposerView(model: ComposerModel())
    composer.settings = store.settings
    let seen = Seen<ComposerAction>()
    composer.onAction = { [seen] in seen.actions.append($0) }
    let window = host(composer, size: NSSize(width: 900, height: composer.preferredHeight))
    let text = try #require(find(composer, ComposerID.text) as? NSTextView)
    window.makeFirstResponder(text)
    func type(_ words: String) {
        text.insertText(words, replacementRange: NSRange(location: (text.string as NSString).length, length: 0))
    }
    func key(_ flags: NSEvent.ModifierFlags = []) throws {
        text.keyDown(
            with: try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: "\r",
                    charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: returnKeyCode)))
    }
    func sent() -> [String] {
        seen.actions.compactMap { if case .send(let words) = $0 { words } else { nil } }
    }

    // Return sends, as before; Shift Return is a new line.
    type("One")
    try key(.shift)
    type("more")
    try key()
    #expect(sent() == ["One\nmore"] && text.string.isEmpty)

    // "⌘ Return": Return is a new line, and ⌘ Return sends, at once.
    #expect(store.settings.set(.send, to: "cmd"))
    type("Two")
    try key()
    #expect(text.string == "Two\n" && sent() == ["One\nmore"])
    type("lines")
    try key(.shift)
    #expect(text.string == "Two\nlines\n")
    try key(.command)
    #expect(sent() == ["One\nmore", "Two\nlines"] && text.string.isEmpty)

    // Back to Return.
    #expect(store.settings.set(.send, to: "enter"))
    type("Three")
    try key()
    #expect(sent().last == "Three")
    withExtendedLifetime(window) {}
}

@MainActor @Test func a939_thePageIsInTheSidebarInTheWebsPlaceAndTheSearchFindsEachRow() throws {
    // Built: it is in the window's pages, as the web lists it, Chat after Theme in the second group.
    #expect(SettingsPage.chat.isBuilt)
    let scene = try A939Window()
    defer { scene.finish() }
    let model = scene.model
    let order = model.sidebar.joined().map(\.id)
    #expect(SettingsPageID.allCases.filter(order.contains) == order, "in the web's order")
    let group = try #require(model.sidebar.first { $0.contains { $0.id == .chat } })
    #expect(group.contains { $0.id == .theme }, "in the group of Theme")
    let chatIndex = try #require(order.firstIndex(of: .chat))
    let themeIndex = try #require(order.firstIndex(of: .theme))
    #expect(chatIndex > themeIndex)
    model.page = .chat
    #expect(model.current.id == .chat && model.current.label == "Chat" && model.current.category == "Chat")

    // The search finds each row by its label, under the page's name, and some by their other words.
    for setting in ChatSetting.all {
        model.query = setting.label
        let found = try #require(model.results?.first { $0.page.id == .chat })
        #expect(found.rows.map(\.id).contains(setting.id), "\(setting.label)")
    }
    model.query = "return"
    #expect(model.results?.first { $0.page.id == .chat }?.rows.map(\.id) == ["chat.send"])
    model.query = "reasoning"
    #expect(model.results?.first { $0.page.id == .chat }?.rows.map(\.id) == ["chat.thinking"])
    model.query = "thought"
    try scene.shot("a939-search-thought.png")
    model.query = ""
}

@MainActor @Test func a939_thePageInGraphiteCursorAndClayBesideTheThemePage() throws {
    // The switches sit at the right edge of the page: a column of points through their left part, blue only
    // while a switch is on (its knob is then at the right).
    let right = SettingsMetrics.side + SettingsMetrics.pageWidth - SettingsMetrics.pageInset - SettingsMetrics.switchWidth + 6
    for theme in ["graphite", "cursor", "clay"] {
        let scene = try A939Window(theme: theme)
        defer { scene.finish() }
        scene.model.page = .theme
        try scene.shot("a939-theme-\(theme).png")
        scene.model.page = .chat
        let png = try scene.shot("a939-chat-\(theme).png")
        let tokens = scene.style.tokens
        // The page's own background, under the side's line, and two switches on: the thought and the times.
        #expect(close(Snapshotter.color(in: png, at: NSPoint(x: SettingsMetrics.side + 40, y: SettingsMetrics.height - 20)), tokens.sheet.color()))
        #expect(blueRuns(in: try column(png, x: right, from: SettingsMetrics.header, to: SettingsMetrics.height)) == 2)
        // A change made elsewhere (the command bar, another window) shows on the page at once.
        #expect(scene.store.settings.set(.toolsOpen, to: "true"))
        let three = try scene.shot("a939-chat-\(theme)-tools-open.png")
        #expect(blueRuns(in: try column(three, x: right, from: SettingsMetrics.header, to: SettingsMetrics.height)) == 3)
    }
}
