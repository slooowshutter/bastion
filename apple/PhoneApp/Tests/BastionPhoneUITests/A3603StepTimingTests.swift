import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3603Steps(_ selected: String) throws -> (title: String, status: String, steps: [PhoneStep]) {
    var state = ChatState()
    state.chat.chatID = "active"
    func add(_ ms: UInt64, _ item: BNItem) {
        var event = BNAgentEvent()
        event.turnID = "turn"
        event.seq = state.lastSeq + 1
        event.tsMs = ms
        event.itemID = item.itemID
        event.itemCompleted.item = item
        ChatStore.apply(&state, event)
    }
    var read = BNItem.with {
        $0.itemID = "read"
        $0.kind = .toolCall
        $0.toolKind = .read
        $0.name = "Read"
        $0.title = "README"
        $0.status = .running
        $0.inputCut = true
    }
    add(100, read)
    add(125, .with { $0.itemID = "thought"; $0.kind = .reasoning; $0.redacted = true; $0.text = "Hidden text" })
    var edit = BNItem.with {
        $0.itemID = "edit"
        $0.kind = .toolCall
        $0.toolKind = .edit
        $0.name = "Edit"
        $0.title = "AFileWithAVeryLongDisplayName.swift"
        $0.status = .running
        $0.inputJson = #"{"file_path":"file.swift","old_string":"before","new_string":"after"}"#
    }
    add(200, edit)
    edit.inputJson = ""
    edit.status = .completed
    add(250, edit)
    read.status = .failed
    add(3_100, read)
    let rows = ChatRows.make(state, timeZone: .gmt, locale: .current)
    let blocks = PhoneRoot.chatBlocks(rows, state: state, chatID: selected, machine: .home, answers: [:], failed: [])
    let group = try #require(blocks.first)
    guard case .tool(let title, let status, let steps) = group.block else {
        throw A3603Error.noSteps
    }
    return (title, status, steps)
}

private enum A3603Error: Error { case noSteps }

@MainActor @Test func a3603_timingsStayWithTheirOwnStepAndNeverCrossChatsOrRevealAThought() throws {
    let group = try a3603Steps("active")
    #expect(group.title == "2 tools, 1 thought" && group.status == "failed")
    #expect(group.steps.map(\.duration) == ["3s", nil, "50 ms"])
    let thought = try #require(group.steps.first { $0.kind == .thought })
    #expect(thought.text.isEmpty && thought.redacted && !thought.spokenLabel.contains("Hidden text"))
    let edit = try #require(group.steps.first { $0.kind == .edit })
    #expect(edit.spokenLabel.hasSuffix("Changes in this edit, 1 line added, 1 line removed, Duration 50 ms"))
    let stale = try a3603Steps("another")
    #expect(stale.steps.allSatisfy { $0.duration == nil && !$0.observed })
}

#if os(macOS)
import AppKit

@MainActor @Test func a3603_mixedPillAnnouncesTheKindsAndExpandsToSeparateMeasuredSteps() async throws {
    let group = try a3603Steps("active")
    let screen = PhoneStepsView(title: group.title, status: group.status, steps: group.steps)
        .frame(width: 284)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let pill = try #require(a3012Nodes(root).first { $0.id == "chat.steps" })
    #expect(pill.object.accessibilityLabel?() == "2 tools, 1 thought, failed, 1 read call · 1 edit call")
    #expect(pill.press())
    await phoneEventually("the rail opens on the same calls") {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).contains { $0.id == "chat.step.edit" }
    }
    let nodes = a3012Nodes(root)
    let failed = try #require(nodes.first { $0.id == "chat.step.read" })
    #expect(failed.object.accessibilityLabel?() == "Read, README, failed, Duration 3s")
    let row = try #require(nodes.first { $0.id == "chat.step.edit" })
    #expect(row.object.accessibilityLabel?() == group.steps.last?.spokenLabel)
    #expect(row.press())
    await phoneEventually("the timed edit still expands") {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).contains { $0.id == "chat.step.edit.input" }
    }
}
#endif
