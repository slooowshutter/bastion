#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4386_callMarksKeepOneSpokenButtonAndTheRightDetails() async throws {
    for (verb, symbol, snapshot) in [("Searched", "magnifyingglass", false), ("Used", "wrench.adjustable", true)] {
        let line = ToolLine(id: "step", verb: verb, name: "pencil", isPath: false, status: .failed,
                            command: "", output: "No results", outputCut: false, inputJSON: "")
        let loaded = LoadedToolCall(line: line, when: 0, inputCut: false)
        let call = snapshot ? loaded.recorded(at: 1, hideInput: true) : loaded
        let mark = PhoneStep.Kind.of(verb: call.line.verb).symbol
        #expect(mark == symbol)
        #expect(NSImage(systemSymbolName: mark, accessibilityDescription: nil) != nil)

        let (window, root) = PhoneSnapshot.laidOutView(
            of: PhoneAgentCallsSheet(calls: [call], hasEarlierEvents: snapshot ? false : nil)
                .frame(width: PhoneTheme.Drawer.width),
            dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let rows = a3012Nodes(root).filter { $0.id == "calls.row.0" }
        try #require(rows.count == 1)
        let label = try #require(rows.first?.object.accessibilityLabel?())
        #expect(label.contains(call.title) && label.contains("failed") && !label.contains(symbol))
        try #require(rows.first?.press() == true)
        await phoneEventually("selected call reveals its error") {
            root.layoutSubtreeIfNeeded()
            return a3012Nodes(root).contains { $0.id == "calls.output" }
        }
        #expect(!window.isVisible)
    }
}
#endif
