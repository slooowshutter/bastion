import BastionKit
import SwiftUI
import Testing
@testable import BastionPhoneUI

@MainActor private func a4480Entries() -> [PhoneChatEntry] {
    var state = ChatState()
    state.chat.chatID = "chat"
    func add(_ item: BNItem, streaming: Bool = false) {
        var entry = ChatEntry(id: item.itemID, turnID: "one", tsMs: 1, body: .item(item))
        entry.isStreaming = streaming
        state.entries.append(entry)
    }
    add(.with { $0.itemID = "first"; $0.kind = .reasoning; $0.text = "Earlier detail" })
    add(.with { $0.itemID = "text"; $0.kind = .assistantText; $0.text = "Answer" })
    add(.with { $0.itemID = "secret"; $0.kind = .reasoning; $0.redacted = true })
    add(.with {
        $0.itemID = "read"
        $0.kind = .toolCall
        $0.name = "Read"
        $0.toolKind = .read
        $0.title = "README"
        $0.status = .failed
        $0.output = "File unavailable"
    })
    add(.with { $0.itemID = "last"; $0.kind = .reasoning; $0.text = "Considering other files" }, streaming: true)
    return PhoneRoot.chatBlocks(of: .init(chatID: "chat", state: state, machine: .home, answers: [:],
                                          failed: [], timeZone: .gmt, locale: .current))
}

@MainActor @Test func a4480_onlyVisibleStepsCountWithoutChangingCachedAnswers() throws {
    let entries = a4480Entries()
    let visible = entries.compactMap(PhoneStepGroup.withoutThoughts)
    #expect(entries.count == 3)
    #expect(visible.count == 2)
    #expect(PhoneChatTab.preview(in: visible) == "Answer")
    let mixed = try #require(entries.last)
    let filtered = try #require(visible.last)
    #expect(mixed.id == filtered.id)
    guard case .tool(let title, let status, let steps) = filtered.block,
          case .tool(let originalTitle, let originalStatus, let original) = mixed.block else {
        Issue.record("Expected a mixed group and its filtered tool")
        return
    }
    #expect(originalTitle == "1 tool, 2 thoughts" && originalStatus == "running")
    #expect(title == "1 tool" && status == "failed")
    #expect(steps == original.filter { $0.kind == .read })
    #expect(steps.first?.output == "File unavailable")
    #expect(a4480Entries() == entries)
}

@MainActor @Test func a4480_hiddenActivityStaysGenericAndNeverOverridesAPendingApproval() throws {
    let entries = a4480Entries()
    var values = ChatValues.sample
    values.running = true
    values.tabs = []
    values.blocks = entries
    #expect(PhoneWorkingLine.label(for: values) == "Thinking…")
    #expect(PhoneWorkingLine.label(for: values, showsThoughts: false) == "Working…")
    let thought = PhoneStep(id: "idea", kind: .thought, label: "Thinking", preview: "Private", status: .running)
    let read = PhoneStep(id: "tool", kind: .read, label: "Read", preview: "README", status: .running)
    values.blocks = [.init(id: "only", block: .tool(title: "Thinking", status: "running", steps: [thought]))]
    #expect(values.blocks.compactMap(PhoneStepGroup.withoutThoughts).isEmpty)
    #expect(PhoneWorkingLine.label(for: values, showsThoughts: false) == "Working…")
    values.blocks = [.init(id: "both", block: .tool(title: "1 tool, 1 thought", status: "running", steps: [read, thought]))]
    #expect(PhoneWorkingLine.label(for: values, showsThoughts: false) == "Reading the code…")
    values.tabs = ChatValues.sample.tabs
    #expect(PhoneWorkingLine.label(for: values, showsThoughts: false) == nil)
}

#if os(macOS)
import AppKit

@MainActor @Test func a4480_liveToggleKeepsToolDisclosureAndRetiresThoughtDetails() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var values = ChatValues.sample
    values.chatID = "chat"
    values.blocks = [try #require(a4480Entries().last)]
    let screen = ChatScreen(values: values, actions: .none).defaultAppStorage(defaults)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func nodes() -> [A3012Node] {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root)
    }
    func node(_ id: String) -> A3012Node? { nodes().first { $0.id == id } }
    func press(_ id: String) async throws {
        await phoneEventually(id) { node(id) != nil }
        let button = try #require(node(id))
        #expect(button.press())
    }
    #expect(defaults.object(forKey: PhoneStepGroup.thoughtsKey) == nil)
    try await press("chat.steps")
    try await press("chat.step.read")
    try await press("chat.step.last")
    await phoneEventually("Both details are explicitly disclosed") {
        node("chat.step.read.output") != nil && node("chat.step.last.thought") != nil
    }
    defaults.set(false, forKey: PhoneStepGroup.thoughtsKey)
    await phoneEventually("Only the file read and its failure remain") {
        node("chat.steps")?.object.accessibilityLabel?() == "1 tool, failed"
            && node("chat.step.read.output") != nil
            && node("chat.step.secret") == nil && node("chat.step.last") == nil
            && node("chat.step.last.thought") == nil
            && !nodes().contains { $0.object.accessibilityLabel?()?.contains("Considering other files") == true }
    }
    defaults.removeObject(forKey: PhoneStepGroup.thoughtsKey)
    await phoneEventually("Thoughts return folded and the tool detail stays open") {
        node("chat.step.last") != nil && node("chat.step.last.thought") == nil && node("chat.step.read.output") != nil
    }
}
#endif
