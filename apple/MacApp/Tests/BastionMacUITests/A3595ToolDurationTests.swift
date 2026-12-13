import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3595_agentToolListAndDetailsIncludeAnObservedDuration() throws {
    let dock = try FixtureDock.chat()
    let model = DashboardModel(style: dock.style, defaults: MemoryDefaults())
    var state = ChatState()
    for seq in 1...2 {
        var event = BNAgentEvent()
        event.seq = UInt64(seq)
        event.turnID = "turn"
        event.itemID = "call"
        event.tsMs = DashboardState.knownFrom + UInt64(seq) * 2_000
        event.itemCompleted.item = .with {
            $0.itemID = "call"
            $0.kind = .toolCall
            $0.toolKind = .read
            $0.title = "README"
            $0.status = seq == 1 ? .running : .completed
            $0.output = seq == 1 ? "" : "Contents"
        }
        ChatStore.apply(&state, event)
    }
    let calls = AgentsToolSource.loaded(in: state, rows: ChatRows.make(state, timeZone: model.timeZone, locale: model.locale))
    let newest = try #require(calls.first)
    #expect(newest.statusWithDuration == "done · 2s")
    #expect(newest.resultTitle == "Output · 2s")
    let root = NSHostingView(rootView: AgentsToolCalls(model: model, kind: .read, calls: calls, back: {}).padding())
    let window = host(root, size: NSSize(width: 340, height: 520))
    defer { window.close() }
    root.layoutSubtreeIfNeeded()
    Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a3595-duration.png")
}
