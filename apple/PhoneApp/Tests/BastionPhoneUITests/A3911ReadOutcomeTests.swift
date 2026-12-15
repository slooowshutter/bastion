import BastionKit
import SwiftUI
import Testing

@testable import BastionPhoneUI

#if os(macOS)
import AppKit

@MainActor @Test func a3911_phoneAnnouncesTheReportedRangeAndTheFullResultStillOpens() async throws {
    let item = BNItem.with {
        $0.itemID = "read"
        $0.kind = .toolCall
        $0.toolKind = .read
        $0.name = "Read"
        $0.status = .completed
        $0.title = "path/to/SceneModel.swift"
        $0.inputJson = #"{"file_path":"path/to/SceneModel.swift"}"#
        $0.output = "17→start\n18→end"
    }
    var state = ChatState()
    state.entries = [ChatEntry(id: item.itemID, turnID: "turn", tsMs: 1, body: .item(item))]
    let rows = ChatRows.make(state, timeZone: .gmt, locale: .current)
    let blocks = PhoneRoot.chatBlocks(rows, state: state, chatID: "chat", machine: .home, answers: [:], failed: [])
    let steps = blocks.flatMap { entry -> [PhoneStep] in
        if case .tool(_, _, let steps) = entry.block { return steps }
        return []
    }
    let step = try #require(steps.first)
    #expect(step.recordedResult == "lines 17–18" && step.spokenLabel.contains("lines 17–18"))
    #expect(!step.spokenLabel.contains("start"))
    let screen = PhoneStepsView(title: "1 tool", status: "done", steps: steps, open: true)
        .frame(width: 284)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(PhoneTheme.Color.bg)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: .xLarge)
    defer { withExtendedLifetime(window) {} }
    let row = try #require(a3012Nodes(root).first { $0.id == "chat.step.read" })
    #expect(row.object.accessibilityLabel?() == step.spokenLabel)
    Attachment.record(try PhoneSnapshot.png(drawing: screen, dynamicTypeSize: .xLarge), named: "a3911-read.png")
    #expect(row.press())
    await phoneEventually("numbered read expands") {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).contains { $0.id == "chat.step.read.output" }
    }
}
#endif
