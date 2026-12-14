import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4063Answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    guard case .listHabits = command.body else { return nil }
    return .habitBook(.with { $0.checkedMs = a959NowMs })
}

@MainActor private func a4063Open(_ app: AppModel, _ dock: DockAppHost) async throws -> DashboardController {
    let board = try #require(dock.controller.dashboard)
    board.model.registeredApp = { [weak app] in app }
    dock.controller.home.show(page: .habits)
    board.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 780)
    try await a35Until("the verified habits page") {
        board.view.layoutSubtreeIfNeeded()
        return board.model.habits.book?.snapshot?.checkedMs == a959NowMs
    }
    return board
}

@MainActor private func a4063Node(_ view: NSView, _ id: String) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = [view]
    var seen = Set<ObjectIdentifier>()
    while let next = pending.popLast() {
        guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
        if next.accessibilityIdentifier?() == id { return next }
        pending += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4063_realBoardRefreshAndProjectReplacementStayOnTheSelectedMac() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(selector, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(selector, with: NSNumber(value: before), with: key) }
    let project = BNProject.with {
        $0.projectID = BastionID.make()
        $0.name = "Store"
        $0.kind = .git
        $0.createdMs = 321
    }
    let habit = BNHabit.with {
        $0.task.habitID = BastionID.make()
        $0.task.name = "Review project activity"
        $0.task.projectID = project.projectID
        $0.task.projectName = project.name
        $0.task.projectCreatedMs = project.createdMs
        $0.createdMs = a959NowMs
    }
    let receipt = Shared(BNHabitBook.with {
        $0.checkedMs = a959NowMs
        $0.revision = BastionID.make()
        $0.habits = [habit]
    })
    let writes = Shared(0)
    try await withFixApp(snapshot: .with { $0.projects = [project] }, answer: { command in
        if case .listHabits = command.body { return .habitBook(receipt.value) }
        if case .changeHabit = command.body { writes.change { $0 += 1 } }
        return nil
    }) { app, dock in
        let board = try await a4063Open(app, dock)
        let source = board.model.habits
        let first = try #require(source.book)
        #expect(DashboardPage.habits.isBuilt && DashboardPage.habits.building == nil)
        #expect(source.current(first)?.recordID == "rec-box" && source.visit?.projects == [project])
        for (width, layout) in [(380, PageLayout.classic), (1160, .notion)] {
            board.model.layout = { layout }
            board.model.objectWillChange.send()
            board.view.frame = NSRect(x: 0, y: 0, width: width, height: 720)
            try await a35Until("the Mac picker and shared board") {
                a4063Node(board.view, "habits.mac") != nil && a4063Node(board.view, "habits.new") != nil
                    && a4063Node(board.view, "habits.row." + habit.task.habitID) != nil
            }
            Attachment.record(try Snapshotter.png(of: board.view, size: board.view.bounds.size, scale: 1), named: "a4063-\(width).png")
        }
        receipt.change {
            $0.revision = BastionID.make()
            $0.habits[0].task.note = "Review the weekly totals."
        }
        try #require(a4063Node(board.view, "habits.refresh")?.accessibilityPerformPress?() == true)
        try await a35Until("a fresh receipt from the same host") { first.snapshot == receipt.value && !first.loading }
        app.hosts["rec-box"]?.work.projects[0].createdMs += 1
        #expect(source.current(first) == nil)
        app.render()
        try await a35Until("a fresh board for the replaced project") {
            source.book !== first && source.book?.snapshot != nil && source.visit?.projects.first?.createdMs == 322
        }
        #expect(first.snapshot == nil)
        let current = try #require(source.book)
        board.model.noteNeedsYouWindow(visible: false)
        try await a35Until("the hidden page discards its book") { source.book == nil && current.snapshot == nil }
        board.model.noteNeedsYouWindow(visible: true)
        try await a35Until("fresh data on return") { source.book !== current && source.book?.snapshot != nil }
        app.hosts["rec-box"]?.welcomeHostID = "replaced"
        app.render()
        try await a35Until("an untrusted host has no usable controls") {
            source.book == nil && a4063Node(board.view, "habits.new") == nil && a4063Node(board.view, "habits.unavailable") != nil
        }
        #expect(writes.value == 0)
    }
}

// Give the held A35 transport a distinct pinned identity and the current app protocol.
private struct A4063Dialer: TransportDialer {
    let peer = A35Host()
    let welcome = BastionID.make()

    func dial() async throws -> any Transport {
        Link(base: try await A962bDialer(host: peer).dial(), welcome: welcome)
    }

    struct Link: Transport {
        let base: any Transport
        let welcome: String
        func send(_ frame: Data) async throws { try await base.send(frame) }
        func close() async { await base.close() }
        func receive() async throws -> Data? {
            guard let frame = try await base.receive() else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(frame),
                  case .welcome = message.body else { return frame }
            message.welcome.protocol = Limits.protocolVersion
            message.welcome.hostID = welcome
            return try FrameCodec.encode(message)
        }
    }
}

@MainActor @Test func a4063_aLateReplyCannotCrossSelectionOrReviveAClosedPage() async throws {
    try await withFixApp(answer: a4063Answer) { app, dock in
        let board = try await a4063Open(app, dock)
        let source = board.model.habits
        let box = try #require(source.macs.first { $0.id == "rec-box" })
        let second = A4063Dialer()
        await second.peer.set { command in
            guard case .listHabits = command.body else { return nil }
            return .habitBook(.with { $0.checkedMs = a959NowMs + 1 })
        }
        await second.peer.hold { if case .listHabits = $0.body { true } else { false } }
        app.dialer = { _ in second }
        var record = try #require(app.hosts[box.id]?.record)
        record.id = "studio"
        record.name = "Studio"
        record.firstHostID = second.welcome
        try await app.addHost(record)
        try await a35Until("the second verified Mac") {
            app.hosts["studio"]?.state.epoch != nil && source.macs.count == 2
        }
        let studio = try #require(source.macs.first { $0.id == "studio" })
        source.choose(studio)
        try await a35Until("the pending second read") {
            await second.peer.commands.contains { if case .listHabits = $0.body { true } else { false } }
        }
        let pending = try #require(source.book)
        source.choose(box)
        #expect(source.current(pending) == nil)
        await second.peer.release()
        try await a35Until("the original Mac is visible again") { source.book?.snapshot?.checkedMs == a959NowMs }
        source.choose(studio)
        try await a35Until("a new visit to Studio") { source.book?.snapshot?.checkedMs == a959NowMs + 1 }
        let final = try #require(source.book)
        #expect(final !== pending && pending.snapshot == nil)
        board.model.page = .usage
        #expect(source.book == nil && source.selected == nil && source.current(final) == nil && final.snapshot == nil)
    }
}
