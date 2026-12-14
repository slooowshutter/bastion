import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4032_countsAreLimitedToTheDisplayedHistory() throws {
    let model = DashboardModel(style: StyleModel(defaults: MemoryDefaults()), defaults: MemoryDefaults())
    var state = ChatState()
    state.entries = (1...3).map { index in
        let item = BNItem.with {
            $0.itemID = "item-\(index)"
            $0.kind = .toolCall
            $0.toolKind = .read
            $0.status = .completed
            $0.title = "note-\(index).swift"
        }
        return ChatEntry(id: item.itemID, turnID: "turn", tsMs: DashboardState.knownFrom + UInt64(index), body: .item(item))
    }
    let history = AgentsToolSource.loaded(in: state, rows: ChatRows.make(state, timeZone: model.timeZone, locale: model.locale))
    try #require(history.count == 3)
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }

    for (count, recorded, width, expected) in [(0, true, 280, "0 calls, Recorded only"),
                                                (1, false, 300, "1 call, Loaded history only"),
                                                (3, true, 660, "3 calls, Recorded only")] {
        let calls = Array(history.prefix(count))
        let view = NSHostingView(rootView: AgentsToolCalls(
            model: model, kind: .other("Read project documentation"), calls: calls, recorded: recorded, back: {}
        ).background(model.look.card))
        let size = NSSize(width: CGFloat(width), height: 490)
        let window = host(view, size: size)
        defer { window.close() }
        view.layoutSubtreeIfNeeded()
        var nodes = [view as AnyObject]
        var seen = Set<ObjectIdentifier>()
        var heading: String?
        while let node = nodes.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == "dashboard.agents.calls.heading" {
                heading = node.accessibilityLabel?()
            }
            nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        #expect(heading == "Read project documentation, \(expected)")
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4032-\(count).png")
    }
}
