import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3884Step(
    _ name: String, kind: BNToolKind = .mcp, status: BNToolStatus = .completed, title: String = "", hidden: Bool = false
) throws -> PhoneStep {
    var state = ChatState()
    state.chat.chatID = "active"
    var item = BNItem.with {
        $0.itemID = "recorded"
        $0.kind = .toolCall
        $0.toolKind = kind
        $0.name = name
        $0.title = title
        $0.redacted = hidden
        $0.inputJson = #"{"section":"standings"}"#
    }
    for (time, phase) in [(UInt64(100), BNToolStatus.running), (UInt64(475), status)] {
        var event = BNAgentEvent()
        event.itemID = item.itemID
        event.turnID = "turn"
        event.seq = state.lastSeq + 1
        event.tsMs = time
        item.status = phase
        if phase != .running { item.output = "Report available" }
        event.itemCompleted.item = item
        ChatStore.apply(&state, event)
    }
    let rows = ChatRows.make(state, timeZone: .gmt, locale: .current)
    let blocks = PhoneRoot.chatBlocks(rows, state: state, chatID: "active", machine: .home, answers: [:], failed: [])
    let steps = blocks.flatMap { entry -> [PhoneStep] in
        if case .tool(_, _, let steps) = entry.block { return steps }
        return []
    }
    return try #require(steps.first)
}

@MainActor @Test func a3884_recordedHubNameSpokenWithoutChangingTheOriginalTitleOrDetails() throws {
    let step = try a3884Step("mcp__bastion__scores-2__query__table")
    #expect(step.hubCall?.server == "scores-2" && step.hubCall?.tool == "query__table")
    #expect(step.preview == "scores-2__query__table (bastion)")
    #expect(step.spokenLabel == "Used, Server scores-2, tool query__table, done, Duration 375 ms")
    #expect(step.id == "recorded" && step.kind == .tool && step.input.contains("standings"))
    #expect(step.output == "Report available" && !step.outputCut)
    let failed = try a3884Step("bastion_scores__query", status: .failed, title: "Check standings")
    #expect(failed.preview == "Check standings")
    #expect(failed.spokenLabel == "Used, Server scores, tool query, failed, Duration 375 ms")
}

@MainActor @Test func a3884_neverLabelsUnverifiedCallsOrReadsAsAService() throws {
    let hidden = try a3884Step("mcp__bastion__scores__query", title: "Hidden", hidden: true)
    #expect(hidden.hubCall == nil && !hidden.spokenLabel.contains("scores"))
    let malformed = try a3884Step("mcp__bastion__not_valid__query", title: "Check standings")
    #expect(malformed.hubCall == nil && malformed.spokenLabel == "Used, Check standings, done, Duration 375 ms")
    let read = try a3884Step("bastion_scores__query", kind: .read, title: "src/standings.swift")
    #expect(read.hubCall == nil && read.spokenLabel == "Read, src/standings.swift, done, Duration 375 ms")
}

#if os(macOS)
import AppKit

@MainActor @Test func a3884_narrowHubStepKeepsBothNamesAndOpensItsDetails() async throws {
    let step = try a3884Step("bastion_regional-scores__query_series_standings", status: .failed, title: "Check standings")
    let screen = PhoneStepsView(title: "Used Check standings", status: "failed", steps: [step], open: true)
        .frame(width: 284)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(PhoneTheme.Color.bg)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let row = try #require(a3012Nodes(root).first { $0.id == "chat.step.recorded" })
    #expect(row.object.accessibilityLabel?() == "Used, Server regional-scores, tool query_series_standings, failed, Duration 375 ms")
    #expect(!a3012Nodes(root).contains { $0.id == "chat.step.recorded.input" })
    Attachment.record(try PhoneSnapshot.png(drawing: screen, dynamicTypeSize: PhoneTheme.largestTextSize),
                      named: "a3884-narrow-phone.png")
    #expect(row.press())
    await phoneEventually("input and output of the selected service step") {
        root.layoutSubtreeIfNeeded()
        let nodes = a3012Nodes(root)
        return nodes.contains { $0.id == "chat.step.recorded.input" } && nodes.contains { $0.id == "chat.step.recorded.output" }
    }
}
#endif
