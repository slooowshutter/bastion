import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor
private struct A4078Review {
    static let id = "\(AgentsID.monitor).approval.keys"
    let window: NSWindow
    let mark: NSView

    init(_ scene: A3725Scene) async throws {
        let agent = try scene.agent
        let request = try scene.current()
        try await a923Until("the live command's keyboard control is ready") {
            scene.dock.root.layoutSubtreeIfNeeded()
            guard let mark = find(scene.dock.root, Self.id),
                  !mark.visibleRect.isEmpty, request.commandKeys != nil else { return false }
            return scene.link.isArmed(request, of: agent)
        }
        window = try #require(scene.dashboard.presentationWindow)
        mark = try #require(find(scene.dock.root, Self.id))
    }

    func focus() throws {
        try #require(window.makeFirstResponder(nil))
        try #require(window.makeFirstResponder(mark))
        try #require(window.firstResponder === mark)
    }

    func key(_ value: String = "\r", flags: NSEvent.ModifierFlags = [], repeating: Bool = false) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                    windowNumber: window.windowNumber, context: nil,
                                    characters: value, charactersIgnoringModifiers: value, isARepeat: repeating,
                                    keyCode: value == "\r" ? returnKeyCode : escapeKey))
    }
}

@MainActor @Test(arguments: [true, false])
func a4078_exactCommandRequiresFocusAndOnlySendsOnce(allow: Bool) async throws {
    try await a3725Scene { scene in
        let review = try await A4078Review(scene)
        let event = try review.key(allow ? "\r" : "\u{1B}")
        #expect(review.window.firstResponder !== review.mark)
        #expect(!review.mark.performKeyEquivalent(with: event))
        try review.focus()
        #expect(try !review.mark.performKeyEquivalent(with: review.key(flags: .command)))
        #expect(try !review.mark.performKeyEquivalent(with: review.key(repeating: true)))
        #expect(await scene.wire.requests().isEmpty)
        if allow { #expect(review.window.performKeyEquivalent(with: event)) }
        else { review.mark.keyDown(with: event) }
        #expect(!review.mark.performKeyEquivalent(with: event))
        try await a923Until("this chat received exactly one answer") { await scene.wire.requests() == ["ask"] }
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
func a4078_disarmingCoverAndLeavingThePageInvalidateFocus() async throws {
    try await a3725Scene { scene in
        let review = try await A4078Review(scene)
        let event = try review.key()
        let agent = try scene.agent
        let request = try scene.current()
        try review.focus()
        let cover = NSView(frame: scene.dock.root.bounds)
        scene.dock.root.addSubview(cover)
        #expect(!review.mark.performKeyEquivalent(with: event))
        cover.removeFromSuperview()
        scene.link.accessCover?.look()
        try await a923Until("uncovered") { scene.link.isArmed(request, of: agent) }
        try review.focus()
        scene.link.pageMoved()
        try await a923Until("the original request armed again") { scene.link.isArmed(request, of: agent) }
        #expect(!review.mark.performKeyEquivalent(with: event))
        try review.focus()
        scene.link.scrolled()
        #expect(!review.mark.performKeyEquivalent(with: event))
        try await a923Until("the scroll settled") { scene.link.isArmed(request, of: agent) }
        try review.focus()
        scene.model.page = .overview
        scene.model.page = .agents
        #expect(!review.mark.performKeyEquivalent(with: event))
        #expect(await scene.wire.requests().isEmpty)
    }
}

@MainActor @Test
func a4078_sameIDReplacementCustomOptionsAndCutInputsNeverInheritFocus() async throws {
    try await a3725Scene { scene in
        let review = try await A4078Review(scene)
        try review.focus()
        let replacement = a959Request("ask", input: #"{"command":"swift build"}"#, options: [.allowOnce, .deny])
        try await scene.send(replacement, seq: 2)
        #expect(try !review.mark.performKeyEquivalent(with: review.key()))
        let choices = a959Request("ask", options: [.allowOnce, .deny],
                                  choices: [("a", "Allow", .allowOnce), ("b", "Deny", .deny)])
        let cut = a959Request("ask", options: [.allowOnce, .deny], cut: true)
        for (index, prompt) in [choices, cut].enumerated() {
            try await scene.send(prompt, seq: UInt64(index + 3))
            scene.model.refresh()
            try await a923Until("there is no keyboard action for this question") {
                scene.dock.root.layoutSubtreeIfNeeded()
                return find(scene.dock.root, A4078Review.id) == nil
            }
            let request = try scene.current()
            #expect(request.commandKeys == nil)
        }
        #expect(try !review.mark.performKeyEquivalent(with: review.key("\u{1B}")))
        #expect(await scene.wire.requests().isEmpty)
    }
}
