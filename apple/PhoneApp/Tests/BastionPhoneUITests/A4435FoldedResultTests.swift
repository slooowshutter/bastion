import BastionKit
import SwiftUI
import Testing
@testable import BastionPhoneUI

@MainActor private func a4435Command(chat: String = "current", duplicate: Bool = false) throws -> PhoneStep {
    let item = BNItem.with {
        $0.itemID = "run"
        $0.kind = .toolCall
        $0.toolKind = .execute
        $0.name = "Bash"
        $0.inputJson = #"{"command":"npm test"}"#
        $0.output = "14 passed"
        $0.status = .completed
    }
    var state = ChatState()
    state.chat.chatID = "current"
    let entry = ChatEntry(id: item.itemID, turnID: "turn", tsMs: 1, body: .item(item))
    state.entries = duplicate ? [entry, entry] : [entry]
    let rows = ChatRows.make(state, timeZone: .gmt, locale: .current)
    let blocks = PhoneRoot.chatBlocks(rows, state: state, chatID: chat, machine: .home, answers: [:], failed: [])
    let calls = blocks.flatMap { block -> [PhoneStep] in
        if case .tool(_, _, let calls) = block.block { return calls }
        return []
    }
    return try #require(calls.first)
}

@MainActor @Test func a4435_onlyOneVerifiedSuccessfulCallDescribesTheGroup() throws {
    let call = try a4435Command()
    let result = PhoneStepGroup.foldedResult
    #expect(result([call], "done") == "14 passed")
    #expect(result([call], "running") == nil)
    #expect(result([call], "failed") == nil)
    #expect(result([], "done") == nil)
    #expect(result([call, call], "done") == nil)
    let stale = try a4435Command(chat: "other")
    let ambiguous = try a4435Command(duplicate: true)
    #expect(result([stale], "done") == nil)
    #expect(result([ambiguous], "done") == nil)
    for status in [ToolLineStatus.waiting, .running, .failed, .cancelled, .declined] {
        var pending = call
        pending.status = status
        #expect(result([pending], "done") == nil)
    }
    var hidden = call
    hidden.redacted = true
    #expect(result([hidden], "done") == nil)
    hidden = call
    hidden.kind = .thought
    #expect(result([hidden], "done") == nil)
    hidden = call
    hidden.recordedResult = nil
    #expect(result([hidden], "done") == nil)
}

#if os(macOS)
import AppKit

@MainActor @Test func a4435_narrowPillSpeaksTheResultOnceAndStillDisclosesTheCall() async throws {
    let call = try a4435Command()
    let screen = PhoneStepsView(title: "Ran tests", status: "done", steps: [call])
        .frame(width: 284)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let pill = try #require(a3012Nodes(root).first { $0.id == "chat.steps" })
    #expect(pill.object.accessibilityLabel?() == "Ran tests, done, 14 passed")
    #expect(pill.press())
    await phoneEventually("The result moves to the disclosed row") {
        root.layoutSubtreeIfNeeded()
        let nodes = a3012Nodes(root)
        return nodes.first { $0.id == "chat.steps" }?.object.accessibilityLabel?() == "Ran tests"
            && nodes.first { $0.id == "chat.step.run" }?.object.accessibilityLabel?() == call.spokenLabel
    }
}
#endif
