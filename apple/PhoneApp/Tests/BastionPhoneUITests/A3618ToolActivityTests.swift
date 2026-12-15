import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private func a3618History() -> [LoadedToolCall] {
    var state = ChatState()
    func add(_ id: String, _ kind: BNToolKind, _ status: BNToolStatus) {
        var event = BNAgentEvent()
        event.turnID = "turn"
        event.seq = state.lastSeq + 1
        event.tsMs = event.seq * 500
        event.itemID = id
        event.itemCompleted.item = .with {
            $0.itemID = id
            $0.kind = .toolCall
            $0.toolKind = kind
            $0.status = status
            if status == .pending {
                $0.title = "partial input"
                $0.inputJson = "unfinished"
            }
        }
        ChatStore.apply(&state, event)
    }
    add("one", .read, .running)
    add("two", .read, .running)
    add("three", .read, .failed)
    add("old", .execute, .failed)
    add("last", .execute, .running)
    add("last", .execute, .completed)
    add("search", .search, .running)
    add("search", .search, .failed)
    add("edit", .edit, .pending)
    add("approval", .edit, .awaitingApproval)
    return PhoneAgentCalls.loaded(in: state)
}

@Test func a3618_activeCountsAndLatestMeasuredCallsComeFromNewToOldHistory() {
    let calls = a3618History()
    let all = PhoneToolActivitySummary(calls)
    #expect(all.total == 7 && all.pending == 1 && all.running == 2)
    #expect(all.heading.hasPrefix("2 running · 1 pending"))
    #expect(all.summary == "2 running · 1 pending")
    func activity(_ key: String) -> PhoneToolActivitySummary { PhoneToolActivitySummary(calls.filter { $0.category == key }) }
    #expect(activity("Edit").summary == "Pending" && !activity("Edit").heading.contains("running"))
    #expect(activity("Read").spoken("Read") == "Read, 3 calls, 2 running")
    #expect(activity("Terminal").summary == "Last call 500 ms")
    #expect(activity("Search").summary == "Failed · 500 ms")
    #expect(PhoneToolActivitySummary([]).summary.isEmpty)
}

#if os(macOS)
import AppKit

private struct A3618Sheet: View {
    @State private var calls = a3618History()
    var body: some View {
        VStack {
            Button("Remove edits") { calls.removeAll { $0.category == "Edit" } }
                .accessibilityIdentifier("remove.edits")
            PhoneAgentCallsSheet(calls: calls)
        }
    }
}

@MainActor @Test func a3618_filtersAndDetailsKeepPendingPrivateAtLargeText() async throws {
    let sheet = A3618Sheet().frame(width: 284)
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    let edit = try #require(node("calls.filter.Edit"))
    #expect(edit.object.accessibilityLabel?() == "Edit, 1 call, Pending")
    #expect(edit.press())
    await phoneEventually("the single pending edit") {
        node("calls.row.0")?.object.accessibilityLabel?()?.contains("Pending") == true && node("calls.row.1") == nil
    }
    let row = try #require(node("calls.row.0"))
    #expect(row.object.accessibilityLabel?()?.contains("partial input") == false)
    #expect(row.press())
    await phoneEventually("pending details") { node("calls.input") != nil }
    let labels = a3012Nodes(root).compactMap { $0.object.accessibilityLabel?() ?? nil }
    #expect(!labels.joined().contains("unfinished"))
    let remove = try #require(node("remove.edits"))
    #expect(remove.press())
    await phoneEventually("a vanished category returns to all calls and dismisses its details") {
        node("calls.input") == nil && node("calls.filter.Edit") == nil && node("calls.row.1") != nil
    }
}
#endif
