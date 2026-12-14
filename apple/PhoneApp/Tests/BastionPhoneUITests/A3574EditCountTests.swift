import BastionKit
import Foundation
import SwiftUI
import Testing

@testable import BastionPhoneUI

@MainActor private func a3574Step(_ status: BNToolStatus) throws -> PhoneStep {
    let item = BNItem.with {
        $0.itemID = "edit"
        $0.kind = .toolCall
        $0.toolKind = .edit
        $0.name = "apply_patch"
        $0.status = status
        $0.title = "ReallyLongFileNameForThePhoneLayout.swift"
        $0.inputJson = #"{"changes":[{"kind":"update","path":"src/file.swift","diff":"@@ -1 +1,2 @@\n-previous\n+first\n+second"}]}"#
    }
    var state = ChatState()
    state.entries = [ChatEntry(id: item.itemID, turnID: "turn", tsMs: 1, body: .item(item))]
    let rows = ChatRows.make(state, timeZone: .gmt, locale: .current)
    let blocks = PhoneRoot.chatBlocks(rows, state: state, chatID: "chat", machine: .home, answers: [:], failed: [])
    let steps = blocks.flatMap { entry -> [PhoneStep] in
        if case .tool(_, _, let steps) = entry.block { return steps }
        return []
    }
    return try #require(steps.first)
}

@MainActor @Test func a3574_phoneAnnouncesOnlyTheCompletedEditsOwnCounts() throws {
    let step = try a3574Step(.completed)
    #expect(step.editCount?.added == 2 && step.editCount?.removed == 1)
    #expect(step.spokenLabel == "Edited, \(step.preview), done, Changes in this edit, 2 lines added, 1 line removed")
    let failed = try a3574Step(.failed)
    #expect(failed.editCount == nil)
    #expect(failed.spokenLabel == "Edited, \(failed.preview), failed")
}

#if os(macOS)
import AppKit

@MainActor @Test func a3574_narrowPhoneEditRendersAndStillExpandsOnPress() async throws {
    let step = try a3574Step(.completed)
    let screen = PhoneStepsView(title: "1 tool", status: "done", steps: [step], open: true)
        .frame(width: 284)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(PhoneTheme.Color.bg)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: .xLarge)
    defer { withExtendedLifetime(window) {} }
    let row = try #require(a3012Nodes(root).first { $0.id == "chat.step.edit" })
    #expect(row.object.accessibilityLabel?() == step.spokenLabel)
    #expect(!a3012Nodes(root).contains { $0.id == "chat.step.edit.input" })
    Attachment.record(try PhoneSnapshot.png(drawing: screen, dynamicTypeSize: .xLarge), named: "a3574-narrow-phone.png")
    #expect(row.press())
    await phoneEventually("the counted edit expands to show its input") {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).contains { $0.id == "chat.step.edit.input" }
    }
}
#endif
