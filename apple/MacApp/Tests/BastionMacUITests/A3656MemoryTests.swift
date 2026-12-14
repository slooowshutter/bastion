import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private struct MemoryHost56: Sendable {
    let list = Shared(BNOwnerMemories.with {
        $0.revision = BastionID.make()
        $0.entries = [
            .with { $0.memoryID = BastionID.make(); $0.words = "Check the layout at both widths."; $0.kind = .rule; $0.learnedMs = a959NowMs },
            .with { $0.memoryID = BastionID.make(); $0.words = "Review the café menu."; $0.kind = .idea; $0.learnedMs = a959NowMs }
        ]
    })
    let writes = Shared(0)
    let refuse = Shared(false)

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .listOwnerMemories: return .ownerMemories(list.value)
        case .changeOwnerMemory(let request):
            writes.change { $0 += 1 }
            var next = list.value
            guard !refuse.value, request.expectedRevision == next.revision else {
                return .error(.with { $0.code = .failedPrecondition; $0.message = "Private server detail" })
            }
            switch request.action {
            case .remember(var entry):
                entry.learnedMs = a959NowMs + 1
                let before = next.entries.firstIndex { $0.memoryID == request.afterID }
                next.entries.insert(entry, at: before.map { $0 + 1 } ?? 0)
            case .revise(var entry):
                guard let index = next.entries.firstIndex(where: { $0.memoryID == entry.memoryID }) else { return nil }
                entry.learnedMs = next.entries[index].learnedMs
                next.entries[index] = entry
            case .forgetID(let id): next.entries.removeAll { $0.memoryID == id }
            case nil: return nil
            }
            next.revision = BastionID.make()
            list.value = next
            return .done(BNDone())
        default: return nil
        }
    }
}

@MainActor private func memory56(
    _ test: @MainActor (MemoryHost56, AppModel, DashboardController, DashboardMemory, DashboardMemoryReading) async throws -> Void
) async throws {
    let server = MemoryHost56()
    try await withFixApp(answer: { server.answer($0) }) { app, dock in
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        let source = DashboardMemory.of(model)
        dock.controller.home.show(page: .memory)
        board.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 780)
        board.view.layoutSubtreeIfNeeded()
        try await a35Until("the verified owner list") {
            board.view.layoutSubtreeIfNeeded()
            return source.reading?.book.loaded == true
        }
        let reading = try #require(source.reading)
        defer { model.page = .overview; source.close() }
        try await test(server, app, board, source, reading)
    }
}

@MainActor @Test func a3656_savedSearchKindsAndListNavigationNeverRunWhileEditing() async throws {
    try await memory56 { host, _, _, _, reading in
        #expect(reading.groups.map(\.kind) == [.rule, .idea])
        reading.query = "CAFE"
        #expect(reading.groups.map(\.kind) == [.idea])
        reading.query = "You said"
        #expect(reading.groups.count == 2)
        reading.query = ""
        #expect(reading.navigate(.home, compact: false))
        #expect(reading.navigate(.leftArrow, compact: false))
        #expect(reading.collapsed(.rule))
        reading.query = "layout"
        #expect(!reading.collapsed(.rule))
        reading.query = ""
        #expect(reading.navigate(.home, compact: false))
        #expect(reading.navigate(.rightArrow, compact: false))
        #expect(!reading.collapsed(.rule))
        #expect(reading.navigate(.downArrow, compact: false))
        #expect(reading.navigate(.space, compact: false))
        #expect(reading.selected?.kind == .rule)
        #expect(reading.navigate("j", compact: false))
        #expect(reading.selected?.kind == .idea)
        #expect(reading.navigate("k", compact: false))
        #expect(reading.selected?.kind == .rule)
        #expect(reading.navigate(.end, compact: false))
        #expect(reading.navigate(.return, compact: false))
        reading.begin()
        #expect(reading.draft?.kind == .idea)
        reading.draft?.words = "  "
        reading.save()
        #expect(!reading.navigate(.delete, compact: false))
        #expect(!reading.navigate("j", compact: false))
        #expect(host.writes.value == 0)
    }
}

@MainActor @Test func a3656_rememberReviseMoveRefuseForgetAndUndoUseTheVerifiedList() async throws {
    try await memory56 { host, _, view, _, reading in
        let book = reading.book
        @MainActor func settle() async throws {
            try await a35Until("the read after the write") {
                view.view.layoutSubtreeIfNeeded()
                return !book.busy
            }
            reading.finished()
        }
        reading.begin()
        reading.draft?.words = "Check\nspacing"
        reading.draft?.kind = .fact
        reading.folded.insert(.fact)
        reading.save()
        try await settle()
        #expect(reading.draft == nil && reading.selected?.words == "Check spacing")
        let fact = try #require(reading.selected)
        #expect(!reading.collapsed(.fact) && host.list.value.entries.first == fact)
        reading.begin(fact)
        reading.draft?.words = "Use the existing margins"
        host.refuse.value = true
        reading.save()
        try await settle()
        #expect(reading.draft?.words == "Use the existing margins" && reading.selected == fact)
        #expect(book.problem?.contains("Private server detail") == false)
        host.refuse.value = false
        reading.save()
        try await settle()
        let edited = try #require(reading.selected)
        #expect(edited.words == "Use the existing margins")
        book.revise(edited, words: edited.words, kind: .decision)
        try await settle()
        #expect(reading.selected?.kind == .decision && reading.selected?.learnedMs == fact.learnedMs)
        #expect(reading.navigate(.delete, compact: false))
        try await settle()
        #expect(book.canUndo && !book.entries.contains { $0.memoryID == fact.memoryID })
        book.undo()
        try await settle()
        #expect(!book.canUndo && reading.selected?.memoryID == fact.memoryID)
        #expect(host.writes.value == 6)
    }
}

@MainActor @Test func a3656_pairedEditCannotKeepAnObsoleteDraftOrTrapTheSearch() async throws {
    try await memory56 { host, _, board, _, reading in
        reading.query = "layout"
        let entry = try #require(reading.selected)
        reading.begin(entry)
        reading.draft?.words = "Revisit the spacing"
        host.list.change {
            $0.revision = BastionID.make()
            $0.entries[0].words = "Check on the phone"
        }
        reading.save()
        try await a35Until("the authoritative list after the refusal") {
            board.view.layoutSubtreeIfNeeded()
            return !reading.book.busy && reading.book.problem != nil && reading.draft == nil
        }
        #expect(reading.groups.isEmpty && reading.query == "layout")
        reading.query = ""
        reading.begin(entry)
        #expect(reading.draft == nil && host.writes.value == 1)
        #expect(reading.selected?.words == "Check on the phone")
    }
}

@MainActor @Test func a3656_switchOrLeaveErasesWordsDraftAndUndoBeforeAnyLateAction() async throws {
    try await memory56 { host, app, board, source, reading in
        let box = try #require(app.hosts["rec-box"])
        let order = app.order
        defer { app.hosts["other"] = nil; app.hosts["rec-box"] = box; app.order = order }
        let entry = try #require(reading.selected)
        reading.book.forget(entry)
        try await a35Until("the short Undo offer") { reading.book.canUndo && !reading.book.busy }
        reading.begin()
        reading.draft?.words = "Do not move this draft"
        // A second record for the same socket isn't an independent trusted Mac.
        var alias = box
        alias.record.id = "other"
        app.hosts["other"] = alias
        app.order.append("other")
        source.refresh()
        source.choose("other")
        #expect(reading.book.entries.isEmpty && !reading.book.canUndo && reading.draft == nil)
        #expect(source.reading == nil)
        reading.book.undo()
        reading.save()
        app.hosts["other"] = nil
        app.order = order
        app.hosts["rec-box"]?.welcomeHostID = "another"
        source.choose("rec-box")
        #expect(source.reading == nil)
        app.hosts["rec-box"] = box
        source.refresh()
        try await a35Until("a clean new visit") { source.reading?.book.loaded == true }
        let visit = try #require(source.reading)
        #expect(visit !== reading && visit.draft == nil && !visit.book.canUndo)
        board.model.page = .ideas
        source.refresh()
        #expect(visit.book.entries.isEmpty && source.reading == nil)
        #expect(host.writes.value == 1)
    }
}

@MainActor private func memoryNode56(_ view: NSView, _ id: String) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [view]
    var seen = Set<ObjectIdentifier>()
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == "memory." + id { return node }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3656_realHeaderGroupsEditorAndNarrowList() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let original = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: original), with: key) }
    try await memory56 { host, _, board, _, reading in
        let view = board.view
        #expect(DashboardPage.memory.isBuilt)
        for (width, layout) in [(380, PageLayout.classic), (1160, .notion)] {
            board.model.layout = { layout }
            board.model.objectWillChange.send()
            view.frame = NSRect(x: 0, y: 0, width: width, height: 720)
            try await a35Until("the grouped notes and native controls") {
                memoryNode56(view, "row") != nil && memoryNode56(view, "remember") != nil
                    && (memoryNode56(view, "edit") != nil) == (layout == .notion)
            }
            Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3656-\(width).png")
        }
        try #require(memoryNode56(view, "remember")?.accessibilityPerformPress?() == true)
        try await a35Until("the editable draft") { memoryNode56(view, "words") != nil }
        #expect(reading.draft != nil && host.writes.value == 0)
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3656-editor.png")
    }
}
