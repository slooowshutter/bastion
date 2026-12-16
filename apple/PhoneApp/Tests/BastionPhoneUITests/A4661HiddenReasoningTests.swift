import BastionKit
import SwiftUI
import Testing
@testable import BastionPhoneUI

private func a4661Thought(hidden: Bool) -> ReasoningRow {
    ReasoningRow(id: "thought", gapAbove: .none, text: "Earlier detail", redacted: hidden, isStreaming: !hidden,
                 title: hidden ? "Thought, hidden" : "Thinking", preview: "Earlier preview")
}

@MainActor @Test func a4661_hiddenStepsDropBothFieldsAndRetireTheOpenDetail() throws {
    var original = PhoneStepGroup()
    original.add(a4661Thought(hidden: false))
    let route = PhoneAttachmentTarget.Route(recordID: "mac", workspaceID: "space", chatID: "chat")
    let opened = PhoneStepDetail(title: "Thought", step: "Thinking", text: "", thoughtID: "thought", route: route)
    let live = try #require(opened.current(in: [original.entry], on: route, hidesThoughts: false))
    #expect(live.text == "Earlier detail")
    #expect(original.steps.first?.preview == "Earlier preview")
    #expect(opened.current(in: [original.entry], on: route, hidesThoughts: true) == nil)
    #expect(opened.current(in: [original.entry, original.entry], on: route, hidesThoughts: false) == nil)
    #expect(opened.current(in: [], on: route, hidesThoughts: false) == nil)
    let other = PhoneAttachmentTarget.Route(recordID: "other", workspaceID: "space", chatID: "chat")
    #expect(opened.current(in: [original.entry], on: other, hidesThoughts: false) == nil)
    let otherChat = PhoneAttachmentTarget.Route(recordID: "mac", workspaceID: "space", chatID: "other")
    #expect(opened.current(in: [original.entry], on: otherChat, hidesThoughts: false) == nil)
    let composed = PhoneAttachmentTarget.Route(recordID: "mac", workspaceID: "caf\u{e9}", chatID: "chat")
    let decomposed = PhoneAttachmentTarget.Route(recordID: "mac", workspaceID: "cafe\u{301}", chatID: "chat")
    var moved = opened
    moved.route = composed
    #expect(moved.current(in: [original.entry], on: decomposed, hidesThoughts: false) == nil)

    var hidden = PhoneStepGroup()
    hidden.add(a4661Thought(hidden: true))
    let step = try #require(hidden.steps.first)
    #expect(step.redacted && step.text.isEmpty && step.preview.isEmpty)
    #expect(step.label == "Thought, hidden" && !step.spokenLabel.contains("Earlier"))
    #expect(opened.current(in: [hidden.entry], on: route, hidesThoughts: false) == nil)
    let tool = PhoneStepDetail(title: "Output", step: "Read", text: "Completed")
    #expect(tool.current(in: [], on: route, hidesThoughts: true) == tool)
}

#if os(macOS)
import AppKit

@MainActor @Observable private final class A4661Update {
    var hidden = false
    var selection: PhoneStepDetail?
}

private struct A4661Steps: View {
    let update: A4661Update
    var body: some View {
        let thought = PhoneStep(a4661Thought(hidden: update.hidden))
        PhoneStepsView(title: thought.label, status: thought.status.label, steps: [thought],
                       open: true, shown: [thought.id])
            .environment(\.phoneOpenStep, { update.selection = $0 })
    }
}

@MainActor @Test func a4661_anExpandedLiveThoughtDropsTextAndTheActionOnRedaction() async throws {
    let update = A4661Update()
    let (window, root) = PhoneSnapshot.laidOutView(of: A4661Steps(update: update), dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func nodes() -> [A3012Node] {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root)
    }
    let id = "chat.step.thought.thought"
    await phoneEventually("The live thought is open") { nodes().contains { $0.id == id } }
    let button = try #require(nodes().first { $0.id == id })
    #expect(button.press())
    await phoneEventually("The pushed selection carries only the item identity") {
        update.selection?.thoughtID == "thought" && update.selection?.text == ""
    }
    update.hidden = true
    await phoneEventually("Redaction removes the prior text, preview and disclosure action") {
        let current = nodes()
        return current.contains { $0.id == "chat.step.thought" && $0.object.accessibilityLabel?()?.contains("Thought, hidden") == true }
            && !current.contains { $0.id == id || $0.object.accessibilityLabel?()?.contains("Earlier") == true }
    }
}
#endif
