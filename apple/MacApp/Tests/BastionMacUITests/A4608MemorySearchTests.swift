import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func node4608(_ view: NSView, _ id: String) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var candidates: [AnyObject] = [view]
    var seen = Set<ObjectIdentifier>()
    while let node = candidates.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == "memory." + id { return node }
        candidates += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4608_compactSearchKeepsSelectionAndOnlyIdentifiesTheCurrentMac() async throws {
    let appKit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let was = appKit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = appKit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = appKit.perform(set, with: NSNumber(value: was), with: key) }

    let list = BNOwnerMemories.with {
        $0.revision = BastionID.make()
        $0.entries = [
            .with { $0.memoryID = BastionID.make(); $0.kind = .rule; $0.words = "Read first"; $0.learnedMs = a959NowMs },
            .with { $0.memoryID = BastionID.make(); $0.kind = .idea; $0.words = "Try next"; $0.learnedMs = a959NowMs }
        ]
    }
    let commands = Shared(0)
    try await withFixApp(answer: { command in
        switch command.body {
        case .listOwnerMemories:
            commands.change { $0 += 1 }
            return .ownerMemories(list)
        case .changeOwnerMemory:
            commands.change { $0 += 1 }
            return .error(.with { $0.code = .failedPrecondition })
        default: return nil
        }
    }) { app, dock in
        try await a35Until("the paired Mac snapshot") { app.hosts["rec-box"]?.state.epoch != nil }
        let board = try #require(dock.controller.dashboard)
        let source = DashboardMemory.of(board.model)
        defer { board.model.page = .overview; source.close() }
        board.model.registeredApp = { [weak app] in app }
        dock.controller.home.show(page: .memory)
        let view = board.view
        view.frame = NSRect(x: 0, y: 0, width: 1100, height: 720)
        try await a35Until("verified note details") { node4608(view, "source") != nil && node4608(view, "learned") != nil }
        let reading = try #require(source.reading)
        let original = reading.book.selectedID
        let count = commands.value
        #expect(reading.machineName == "Box")
        #expect(original == list.entries[0].memoryID)

        reading.pick(.group(.rule), compact: false)
        reading.query = "   "
        #expect(reading.collapsed(.rule))
        #expect(reading.enterList())
        #expect(reading.cursor == .note(list.entries[1].memoryID))
        reading.query = "  YOU said it "
        #expect(!reading.collapsed(.rule))
        #expect(reading.enterList())
        #expect(reading.cursor == .note(list.entries[0].memoryID))
        #expect(reading.groups.map(\.kind) == [.rule, .idea])
        reading.query = ""
        view.frame.size.width = 380
        try await a35Until("compact control") { node4608(view, "openSearch") != nil }
        #expect(node4608(view, "openSearch")?.accessibilityPerformPress?() == true)
        try await a35Until("compact field") { node4608(view, "search") != nil }
        reading.query = "nothing here"
        #expect(!reading.enterList())
        try await a35Until("show all") { node4608(view, "showAll") != nil }
        #expect(node4608(view, "showAll")?.accessibilityPerformPress?() == true)
        try await a35Until("restored groups") { reading.query.isEmpty && node4608(view, "row") != nil }
        #expect(reading.book.selectedID == original && reading.collapsed(.rule))
        #expect(commands.value == count)
        app.hosts["rec-box"]?.welcomeHostID = "replacement"
        source.refresh()
        #expect(source.reading == nil && reading.book.entries.isEmpty && reading.machineName == nil)
        #expect(commands.value == count)
    }
}
