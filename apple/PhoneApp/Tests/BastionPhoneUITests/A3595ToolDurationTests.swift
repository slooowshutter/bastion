#if os(macOS)
import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionPhoneUI

@MainActor @Test func a3595_durationAndFailureAreAnnouncedTogetherOnNarrowPhones() async throws {
    var state = ChatState()
    for seq in 1...2 {
        var event = BNAgentEvent()
        event.seq = UInt64(seq)
        event.turnID = "turn"
        event.itemID = "edit"
        event.tsMs = UInt64(seq) * 750
        event.itemCompleted.item = .with {
            $0.itemID = "edit"
            $0.kind = .toolCall
            $0.toolKind = .edit
            $0.status = seq == 1 ? .running : .failed
            $0.title = "README"
            $0.output = seq == 1 ? "" : "Fixture error"
        }
        ChatStore.apply(&state, event)
    }
    let calls = PhoneAgentCalls.loaded(in: state)
    let (window, view) = PhoneSnapshot.laidOutView(
        of: PhoneAgentCallsSheet(calls: calls).frame(width: PhoneTheme.Drawer.width),
        dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let row = try #require(a3012Nodes(view).first { $0.id == "calls.row.0" })
    let label = row.object.accessibilityLabel?() ?? ""
    #expect(label.contains("failed") && label.contains("750 ms"))
    #expect(row.press())
    await phoneEventually("failed call details") {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).contains { $0.id == "calls.output" }
    }
}
#endif
