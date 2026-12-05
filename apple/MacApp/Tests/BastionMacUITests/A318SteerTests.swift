import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A318: steering on the Mac (CONTRACTS-3.md 18.8). The row
// "While the agent works" of the Chat page, the send key and the send button,
// the placeholder, the Steer button of a queued prompt, the Shortcuts page,
// and the chat that sends them to its host. Every store is on defaults of its
// own. Pictures go to `shotsDir`.

/// A Chat page store on defaults of its own. `finish()` removes them.
@MainActor
private final class A318Store {
    let suite = "a318-\(UUID().uuidString)"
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

/// A composer in a window that is never shown, with a store of its own.
@MainActor
private final class A318Composer {
    let store: A318Store
    let composer: ComposerView
    let seen = Seen<ComposerAction>()
    private var window: NSWindow?

    init(running: Bool, capabilities: [String]?, queue: [ChatQueueRow] = []) throws {
        store = try A318Store()
        var model = ComposerModel()
        model.modelID = "opus"
        model.hostName = "Home Mac"
        model.isRunning = running
        model.capabilities = capabilities
        model.queue = queue
        composer = ComposerView(model: model)
        composer.settings = store.settings
        composer.onAction = { [seen] in seen.actions.append($0) }
        window = host(composer, size: NSSize(width: 900, height: composer.preferredHeight))
        layout()
    }

    func finish() { store.finish() }

    func layout() {
        composer.frame = NSRect(x: 0, y: 0, width: 900, height: composer.preferredHeight)
        composer.layoutSubtreeIfNeeded()
    }

    func set(_ change: (inout ComposerModel) -> Void) {
        var model = composer.model
        change(&model)
        composer.model = model
        layout()
    }

    var textView: NSTextView? { find(composer, ComposerID.text) as? NSTextView }

    func type(_ words: String) {
        guard let view = textView else { return }
        view.insertText(words, replacementRange: NSRange(location: (view.string as NSString).length, length: 0))
    }

    /// Return (or the Enter of the number pad) with `flags`, as the text view passes it on.
    func key(_ flags: NSEvent.ModifierFlags = [], code: UInt16 = returnKeyCode) throws -> Bool {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: code))
        return composer.handleKey(event)
    }

    /// The prompts that went, as "steer <text>" or "send <text>".
    var sent: [String] {
        seen.actions.compactMap { action in
            switch action {
            case .send(let words): "send \(words)"
            case .steer(let words): "steer \(words)"
            default: nil
            }
        }
    }

    var placeholder: String? { text(composer, ComposerID.placeholder) }
}

private let claudeCapabilities = ["images", "model_list", "effort", "deny_message", "account", "limits", "steer"]

private func queueRow(_ id: String, sending: Bool = false) -> ChatQueueRow {
    ChatQueueRow(id: id, text: "Keep the old order for teams that never met", attachments: 0, sending: sending, cut: false)
}

// MARK: - The Chat page

@MainActor @Test func a318_theChatPageHasWhileTheAgentWorksAfterSendWith() throws {
    let row = ChatSetting.whileWorking
    #expect(row.id == "chat.whileWorking" && row.key == "settings.chat.whileWorking")
    #expect(row.group == "New messages" && row.label == "While the agent works")
    #expect(row.description == "Steer: the agent reads your message at its next step. Queue: it waits until the agent is done.")
    #expect(row.keywords == "steer queue running working busy follow-up")
    #expect(row.control == .segmented && row.choices.map(\.value) == ["steer", "queue"] && row.choices.map(\.label) == ["Steer", "Queue"])
    #expect(row.initial == "steer")
    let ids = ChatSetting.all.map(\.id)
    #expect(ids.firstIndex(of: "chat.whileWorking") == ids.firstIndex(of: "chat.send").map { $0 + 1 }, "right after Send with")

    let store = try A318Store()
    defer { store.finish() }
    let settings = store.settings
    // Nothing saved: Steer.
    #expect(settings.value(of: row) == "steer" && settings.steersWhileWorking)
    #expect(settings.set(row, to: "queue") && !settings.steersWhileWorking)
    #expect(store.defaults.string(forKey: row.key) == "queue")
    #expect(!settings.set(row, to: "both") && settings.value(of: row) == "queue", "a value the row cannot hold is refused")
    #expect(ChatSettings(defaults: store.defaults).value(of: row) == "queue", "a new store reads it")
    store.defaults.set("sometimes", forKey: row.key)
    #expect(ChatSettings(defaults: store.defaults).steersWhileWorking, "a saved value the row cannot hold is Steer")
    // "Restore the defaults" puts Steer back.
    #expect(settings.isChanged)
    settings.restore()
    #expect(settings.steersWhileWorking && !settings.isChanged)
}

@MainActor @Test func a318_theSettingsSearchFindsTheRowBySteer() throws {
    let suite = "a318-window-\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    _ = NSApplication.shared
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
    style.select("graphite")
    let store = try A318Store()
    defer { store.finish() }
    let settings = store.settings
    let groups = SettingsPage.groups.map { group in group.map { $0.id == .chat ? SettingsPage.chatPage(settings: settings) : $0 } }
    let controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
    let model = controller.model
    try #require(controller.window?.contentView).layoutSubtreeIfNeeded()

    // The owner searched "steer" and found nothing (CONTRACTS-3.md 18.8): now the row, and its key.
    for words in ["steer", "Steer", "queue", "busy", "follow-up", "while the agent works"] {
        model.query = words
        #expect(model.results?.first { $0.page.id == .chat }?.rows.map(\.id) == ["chat.whileWorking"], "\(words)")
    }
    model.query = "steer"
    #expect(model.results?.first { $0.page.id == .shortcuts }?.rows.map(\.label) == ["Steer or queue, the other way"])
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    try controller.picture().write(to: shotsDir.appendingPathComponent("a318-settings-search-steer.png"))

    model.query = ""
    model.page = .chat
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    try controller.picture().write(to: shotsDir.appendingPathComponent("a318-settings-chat.png"))
}

// MARK: - The key and the button

@MainActor @Test func a318_theSendKeySteersOrQueuesAndOptionDoesTheOtherWay() throws {
    let bench = try A318Composer(running: true, capabilities: claudeCapabilities)
    defer { bench.finish() }
    let settings = bench.store.settings

    // "Steer": Return steers, ⌥ Return queues; Enter of the number pad as Return.
    bench.type("one")
    #expect(try bench.key())
    bench.type("two")
    #expect(try bench.key(.option))
    bench.type("three")
    #expect(try bench.key([.option], code: 76))
    #expect(bench.sent == ["steer one", "send two", "send three"] && bench.textView?.string.isEmpty == true)
    // Shift and Control still add nothing and send nothing, with ⌥ or not.
    bench.type("four")
    #expect(try !bench.key([.option, .shift]) && !bench.key([.option, .control]) && !bench.key(.shift))
    #expect(bench.sent.count == 3)
    bench.textView?.string = ""

    // "Queue": the other way round.
    #expect(settings.set(.whileWorking, to: "queue"))
    bench.type("five")
    #expect(try bench.key())
    bench.type("six")
    #expect(try bench.key(.option))
    #expect(bench.sent.suffix(2) == ["send five", "steer six"])

    // "⌘ Return" sends: ⌘ Return goes the setting's way, ⌥ ⌘ Return the other; ⌥ Return alone sends nothing.
    #expect(settings.set(.send, to: "cmd") && settings.set(.whileWorking, to: "steer"))
    bench.type("seven")
    #expect(try !bench.key() && !bench.key(.option))
    #expect(try bench.key(.command))
    bench.type("eight")
    #expect(try bench.key([.command, .option]))
    #expect(bench.sent.suffix(2) == ["steer seven", "send eight"])

    // The send button goes the setting's way.
    #expect(settings.set(.send, to: "enter"))
    bench.type("nine")
    bench.layout()
    #expect(press(bench.composer, ComposerID.send))
    #expect(settings.set(.whileWorking, to: "queue"))
    bench.type("ten")
    bench.layout()
    #expect(press(bench.composer, ComposerID.send))
    #expect(bench.sent.suffix(2) == ["steer nine", "send ten"])
}

@MainActor @Test func a318_withNoTurnOrNoSteerTheKeysAreAsBefore() throws {
    // No turn runs; a turn runs in a chat without `steer` (ACP); a chat of a host of an older part (no capabilities).
    for (running, capabilities) in [(false, claudeCapabilities), (true, ["model_list", "effort"]), (true, nil)] as [(Bool, [String]?)] {
        let bench = try A318Composer(running: running, capabilities: capabilities)
        defer { bench.finish() }
        #expect(bench.store.settings.steersWhileWorking)
        bench.type("one")
        // ⌥ Return is the text view's, as before: it adds a line.
        #expect(try !bench.key(.option))
        #expect(try bench.key())
        bench.type("two")
        bench.layout()
        #expect(press(bench.composer, ComposerID.send))
        #expect(bench.sent == ["send one", "send two"], "\(running) \(capabilities ?? [])")
        #expect(bench.placeholder == "Ask for a change")
    }
}

@MainActor @Test func a318_thePlaceholderSaysWhatTheKeyDoes() throws {
    let bench = try A318Composer(running: false, capabilities: claudeCapabilities)
    defer { bench.finish() }
    #expect(bench.placeholder == "Ask for a change")
    bench.set { $0.isRunning = true }
    #expect(bench.placeholder == "Steer the agent: it reads this at its next step")
    #expect(isShown(bench.composer, ComposerID.placeholder))
    // A change of the setting shows at once.
    #expect(bench.store.settings.set(.whileWorking, to: "queue"))
    #expect(bench.placeholder == "Queue a message for when the agent is done")
    // Hidden with text, as before.
    bench.type("Also")
    bench.layout()
    #expect(!isShown(bench.composer, ComposerID.placeholder))
    bench.textView?.string = ""
    bench.textView?.didChangeText()
    // The turn ended: the web's words again.
    bench.set { $0.isRunning = false }
    #expect(bench.placeholder == "Ask for a change")
    // A placeholder that says why the box is off (a workspace that moved) stays what it is.
    bench.set {
        $0.isRunning = true
        $0.placeholder = "This workspace moved to Home Mac"
    }
    #expect(bench.placeholder == "This workspace moved to Home Mac")

    // In a narrow chat the placeholder ends with "…" inside the box.
    bench.set { $0.placeholder = ComposerModel().placeholder }
    #expect(bench.store.settings.set(.whileWorking, to: "steer"))
    bench.composer.frame = NSRect(x: 0, y: 0, width: 300, height: bench.composer.preferredHeight)
    bench.composer.needsLayout = true
    bench.composer.layoutSubtreeIfNeeded()
    let label = try #require(find(bench.composer, ComposerID.placeholder))
    let box = try #require(find(bench.composer, ComposerID.box))
    #expect(label.frame.maxX <= box.bounds.width - Theme.Chat.composerPaddingX + 0.5)
}

// MARK: - The queue

@MainActor @Test func a318_aQueuedPromptHasItsSteerButtonWhileATurnRunsInAChatThatSteers() throws {
    let bench = try A318Composer(running: true, capabilities: claudeCapabilities, queue: [queueRow("q1"), queueRow("q2", sending: true)])
    defer { bench.finish() }
    let root = bench.composer
    let steer = try #require(find(root, ComposerID.steerQueued("q1")) as? NSButton)
    let cancel = try #require(find(root, ComposerID.cancelQueued("q1")) as? NSButton)
    #expect(steer.isEnabled && steer.toolTip == "Send into the turn that runs" && steer.accessibilityLabel() == "Steer")
    // The look of the "x": the same size, the same color, no border; just left of it.
    #expect(steer.frame.size == cancel.frame.size && steer.contentTintColor == cancel.contentTintColor && !steer.isBordered)
    #expect(abs(steer.frame.maxX - cancel.frame.minX) < 0.5 && abs(steer.frame.midY - cancel.frame.midY) < 0.5)
    // The text of the prompt stops before the buttons.
    let row = try #require(find(root, ComposerID.queueRow("q1")))
    let label = try #require(row.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue.hasPrefix("Keep the old order") })
    #expect(label.frame.maxX <= steer.frame.minX)
    // A prompt that this client still sends has none: the host does not hold it yet.
    #expect(find(root, ComposerID.steerQueued("q2")) == nil)

    #expect(press(root, ComposerID.steerQueued("q1")))
    #expect(bench.seen.actions == [.steerQueued("q1")])

    // No turn runs: no button; it comes back with the turn.
    bench.set { $0.isRunning = false }
    #expect(find(root, ComposerID.steerQueued("q1")) == nil && find(root, ComposerID.cancelQueued("q1")) != nil)
    bench.set { $0.isRunning = true }
    #expect(find(root, ComposerID.steerQueued("q1")) != nil)
    // A chat without `steer`, or with no capabilities: no button.
    bench.set { $0.capabilities = ["model_list", "effort"] }
    #expect(find(root, ComposerID.steerQueued("q1")) == nil)
    bench.set { $0.capabilities = nil }
    #expect(find(root, ComposerID.steerQueued("q1")) == nil)
}

// MARK: - The Shortcuts page

@MainActor @Test func a318_theShortcutsPageListsTheOtherWayAfterSendAMessage() throws {
    let store = try A318Store()
    defer { store.finish() }
    let titles = Shortcut.all(in: nil, chat: store.settings).map(\.title)
    #expect(titles.firstIndex(of: "Steer or queue, the other way") == titles.firstIndex(of: "Send a message").map { $0 + 1 })
    func keys() -> [String]? { Shortcut.all(in: nil, chat: store.settings).first { $0.title == "Steer or queue, the other way" }?.keys }
    #expect(keys() == ["⌥", "Return"])
    #expect(store.settings.set(.send, to: "cmd"))
    #expect(keys() == ["⌥", "⌘", "Return"])
}

// MARK: - The chat and its host

private func promptStatus(_ id: String, _ state: BNPromptState) -> BNCommandResult.OneOf_Result {
    var status = BNPromptStatus()
    status.promptID = id
    status.state = state
    return .prompt(status)
}

@MainActor @Test func a318_theChatSendsSteerAndSteersAQueuedPrompt() async throws {
    try await withA35(answer: { command in
        switch command.body {
        case .sendPrompt(let send): return promptStatus(send.promptID, send.steer ? .delivered : .accepted)
        case .steerPrompt(let steer):
            if steer.promptID == "q2" { return a35Error(.failedPrecondition, "No turn runs that can take it: it waits in the queue.") }
            return promptStatus(steer.promptID, .delivered)
        default: return nil
        }
    }) { bench in
        let chatID = Fixture.chatIDs[0]
        var record = try #require(bench.review.hosts().flatMap(\.work.chats).first { $0.chatID == chatID })
        record.state = .running
        record.pendingApprovals = 0
        record.capabilities = claudeCapabilities
        let running = record
        a35ChangeWork(bench) { work in
            for index in work.chats.indices where work.chats[index].chatID == chatID { work.chats[index] = running }
        }
        try await a35Until("the chat is watched") { await bench.host.subscribed.contains("session:\(chatID)") }
        bench.chat.sampleState = { _ in nil }
        await bench.host.resetSession(record)
        try await a35Until("the stream started") { bench.chat.model?.state.sessionState == .running }
        let store = try A318Store()
        defer { store.finish() }
        let composer = try #require(bench.chat.slots[chatID]?.pane.composer)
        composer.settings = store.settings

        // Two prompts wait in the queue.
        for (seq, id) in [(UInt64(1), "q1"), (2, "q2")] {
            var prompt = BNPromptEvent()
            prompt.promptID = id
            prompt.state = .accepted
            var block = BNPromptBlock()
            block.text = "Then \(id)"
            prompt.blocks = [block]
            var event = BNAgentEvent()
            event.seq = seq
            event.body = .prompt(prompt)
            await bench.host.sendSession(event, of: chatID)
        }
        try await a35Until("the queue shows with its Steer buttons") {
            bench.layout()
            return find(bench.root, ComposerID.steerQueued("q2")) != nil
        }
        #expect(text(bench.root, ComposerID.placeholder) == "Steer the agent: it reads this at its next step")

        // Steer: `steer_prompt`, and the prompt given to the agent leaves the queue at the answer.
        #expect(press(bench.root, ComposerID.steerQueued("q1")))
        try await a35Until("q1 left the queue") {
            bench.layout()
            return find(bench.root, ComposerID.queueRow("q1")) == nil
        }
        // Refused: the line above the composer says why, and the prompt stays.
        #expect(press(bench.root, ComposerID.steerQueued("q2")))
        try await a35Until("the refusal shows") { bench.chat.lastError?.hasPrefix("The prompt was not steered") == true }
        #expect(bench.chat.lastError == "The prompt was not steered: No turn runs that can take it: it waits in the queue.")
        bench.layout()
        #expect(find(bench.root, ComposerID.queueRow("q2")) != nil)
        let steers = await bench.commands { if case .steerPrompt(let steer) = $0 { steer } else { nil } }
        #expect(steers.map(\.promptID) == ["q1", "q2"] && steers.allSatisfy { $0.chatID == chatID })

        // The key: Return steers, ⌥ Return queues.
        let view = try #require(find(bench.root, ComposerID.text) as? NSTextView)
        @MainActor func send(_ words: String, _ flags: NSEvent.ModifierFlags) throws {
            view.insertText(words, replacementRange: NSRange(location: (view.string as NSString).length, length: 0))
            #expect(composer.handleKey(try bench.key(returnKeyCode, "\r", flags)))
        }
        try send("Also the footnote", [])
        try send("Then the docs", .option)
        try await a35Until("both prompts are at the host") {
            await bench.commands { if case .sendPrompt(let send) = $0 { send } else { nil } }.count == 2
        }
        let sends = await bench.commands { if case .sendPrompt(let send) = $0 { send } else { nil } }
        #expect(sends.map(\.steer) == [true, false])
        #expect(sends.map { $0.blocks.first?.text ?? "" } == ["Also the footnote", "Then the docs"])
    }
}
