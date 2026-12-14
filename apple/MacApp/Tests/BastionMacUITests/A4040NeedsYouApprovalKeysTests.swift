import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor
private struct A4040Command {
    let window: NSWindow
    let icon: NSView
    let key: String

    init(_ scene: A3725Scene) async throws {
        let model = scene.model
        let group = try #require(scene.dock.view.model.group(holding: DashboardController.panelID))
        scene.dock.view.change { $0.maximize(group.id) }
        model.needsYou.uptime = { ProcessInfo.processInfo.systemUptime }
        model.page = .needsYou
        model.refresh()
        let id = NeedsYouKey.item(scene.hostID, "c-ask")
        model.pickNeedsYou(id)
        let mark = NeedsYouID.field("approval.keys")
        try await a923Until("the live command and its focus target are visible and armed") {
            scene.dock.root.layoutSubtreeIfNeeded()
            guard let item = model.needsYouFront, item.id == id, item.follow != nil, let key = item.frontKey,
                  let icon = find(scene.dock.root, mark), !icon.visibleRect.isEmpty else { return false }
            return model.needsYouArmed(key, card: item.frontCard)
        }
        window = try #require(scene.dashboard.presentationWindow)
        icon = try #require(find(scene.dock.root, mark))
        key = try #require(model.needsYouFront?.frontKey)
    }

    func focus() throws {
        try #require(window.makeFirstResponder(nil))
        try #require(window.makeFirstResponder(icon))
        try #require(window.firstResponder === icon)
    }

    func event(_ text: String = "\r", _ flags: NSEvent.ModifierFlags = [], repeating: Bool = false) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil,
            characters: text, charactersIgnoringModifiers: text, isARepeat: repeating,
            keyCode: text == "\r" ? returnKeyCode : escapeKey))
    }
}

@MainActor @Test(arguments: [true, false])
func a4040_onlyDeliberateFocusSendsTheOfferedDecisionOnce(allow: Bool) async throws {
    try await a3725Scene { scene in
        let card = try await A4040Command(scene)
        let event = try card.event(allow ? "\r" : "\u{1B}")
        #expect(card.window.firstResponder !== card.icon)
        #expect(!card.icon.performKeyEquivalent(with: event))
        try card.focus()
        if allow { #expect(card.window.performKeyEquivalent(with: event)) }
        else { card.icon.keyDown(with: event) }
        #expect(scene.model.needsYouAnswer(card.key).sending)
        #expect(!card.icon.performKeyEquivalent(with: event))
        try await a923Until("the single approval reached its own host") { await scene.wire.requests() == ["ask"] }
        let sent = await scene.wire.host.commands
        #expect(sent.count == 1)
        #expect(sent.first?.answerApproval == BNAnswerApproval.with {
            $0.chatID = "c-ask"
            $0.requestID = "ask"
            $0.decision = allow ? .allowOnce : .deny
        })
    }
}

@MainActor @Test
func a4040_otherEventsFocusAndCoverLeaveTheRequestAlone() async throws {
    try await a3725Scene { scene in
        let card = try await A4040Command(scene)
        try card.focus()
        for text in ["\r", "\u{1B}"] {
            for flags: NSEvent.ModifierFlags in [.shift, .command, .option, .control] {
                #expect(try !card.icon.performKeyEquivalent(with: card.event(text, flags)))
            }
            #expect(try !card.icon.performKeyEquivalent(with: card.event(text, repeating: true)))
        }
        let editor = NSTextView()
        scene.dock.root.addSubview(editor)
        try #require(card.window.makeFirstResponder(editor))
        #expect(try !card.icon.performKeyEquivalent(with: card.event()))
        #expect(try !card.icon.performKeyEquivalent(with: card.event("\u{1B}")))
        editor.removeFromSuperview()
        try card.focus()
        let cover = NSView(frame: scene.dock.root.bounds)
        scene.dock.root.addSubview(cover)
        #expect(try !card.icon.performKeyEquivalent(with: card.event()))
        cover.removeFromSuperview()
        #expect(scene.model.needsYou.answers.isEmpty)
        #expect(await scene.wire.requests().isEmpty)
    }
}

@MainActor @Test
func a4040_disabledUnarmedStaleOrDepartedCommandCannotAnswer() async throws {
    try await a3725Scene { scene in
        let card = try await A4040Command(scene)
        let model = scene.model
        let event = try card.event()
        try card.focus()
        model.needsYou.tooTall.insert(card.key)
        #expect(!card.icon.performKeyEquivalent(with: event))
        model.needsYou.tooTall.remove(card.key)
        try card.focus()
        model.needsYou.inView.remove(card.key)
        #expect(!card.icon.performKeyEquivalent(with: event))
        model.needsYou.inView.insert(card.key)
        let project = model.needsYou.projectID
        try card.focus()
        model.needsYou.projectID = AgentsProject.ID(hostID: scene.hostID, projectID: "different")
        #expect(!card.icon.performKeyEquivalent(with: event))
        model.needsYou.projectID = project
        let layout = model.layout
        try card.focus()
        model.layout = { layout() == .classic ? .notion : .classic }
        #expect(!card.icon.performKeyEquivalent(with: event))
        model.layout = layout
        let shown = try #require(model.needsYou.shown[card.key])
        try card.focus()
        model.needsYou.shown[card.key]?.token = UUID()
        #expect(!card.icon.performKeyEquivalent(with: event))
        model.needsYou.shown[card.key] = shown
        try card.focus()
        model.page = .overview
        model.page = .needsYou
        #expect(!card.icon.performKeyEquivalent(with: event))
        try card.focus()
        model.restartNeedsYouDelays()
        #expect(!card.icon.performKeyEquivalent(with: event))
        try await a923Until("the original card rearmed") { model.needsYouArmed(card.key) }
        try card.focus()
        model.cameForward()
        #expect(!card.icon.performKeyEquivalent(with: event))
        #expect(model.needsYou.answers.isEmpty)
        #expect(await scene.wire.requests().isEmpty)
    }
}

@MainActor @Test
func a4040_replacementWithTheSameIDCannotInheritConsentAndAmbiguousOrCutPromptsStayManual() async throws {
    try await a3725Scene { scene in
        let card = try await A4040Command(scene)
        try card.focus()
        let changed = a959Request("ask", input: #"{"command":"swift build"}"#, options: [.allowOnce, .deny])
        try await scene.send(changed, seq: 2)
        #expect(try !card.icon.performKeyEquivalent(with: card.event()))
        let ambiguous = a959Request("ask", options: [.allowOnce, .deny],
                                    choices: [("a", "Allow", .allowOnce), ("b", "Deny", .allowOnce), ("c", "Allow", .deny)])
        let cut = a959Request("ask", options: [.allowOnce, .deny], cut: true)
        for (index, request) in [ambiguous, cut].enumerated() {
            try await scene.send(request, seq: UInt64(index + 3))
            scene.model.refresh()
            try await a923Until("the changed prompt is live and manual") {
                scene.dock.root.layoutSubtreeIfNeeded()
                guard let item = scene.model.needsYouFront, item.follow != nil, let row = item.approval,
                      request.inputCut ? row.summary.inputCut : row.buttons.count == request.choices.count else { return false }
                return item.commandKeys == nil && find(scene.dock.root, NeedsYouID.field("approval.keys")) == nil
            }
        }
        #expect(try !card.icon.performKeyEquivalent(with: card.event("\u{1B}")))
        #expect(await scene.wire.requests().isEmpty)
    }
}
