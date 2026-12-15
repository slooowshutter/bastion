import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class A4311Rows {
    let hosts = A1802Hosts()
    let ideas: DashboardIdeas
    let posts: DashboardX
    let host: String
    let idea = a1802Idea("one", "Frost café", minutesAgo: 1)
    let post = a1802Post(
        #"{"data":{"id":"3","author_id":"5","text":"Glacier walk"},"includes":{"users":[{"id":"5","name":"Lark","username":"lark"}]}}"#,
        savedMinutesAgo: 2, seq: 1)

    init(_ owner: DockWindowController, host: String = Fixture.workHostID) throws {
        self.host = host
        let work = try #require(owner.work)
        let model = try #require(owner.dashboard?.model)
        hosts.chips = work.hosts().map(\.chip)
        hosts.ready = [host]
        var commands = hosts.commands
        commands.connectionID = { [weak work] id in work?.connection(id).map(ObjectIdentifier.init) }
        DashboardCommands.register(commands, for: model)
        ideas = DashboardIdeas.of(model)
        posts = DashboardX.of(model)
        try load([idea])
        try loadPosts([post])
    }

    func load(_ values: [BNIdea]) throws {
        ideas.refresh(again: true)
        try hosts.answerLast(host, a1802Ideas(values), isListIdeasA1802)
    }

    func loadPosts(_ values: [BNXPost]) throws {
        posts.refresh(again: true)
        try hosts.answerLast(host, a1802Page(values, account: a1802Account(signedIn: false)), isListXPosts)
    }
}

@MainActor private final class A4311Responder: NSView {
    var restored: (() throws -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool {
        let action = restored
        restored = nil
        do { try action?() } catch { Issue.record(error) }
        return true
    }
}

@MainActor @Test func a4311_restoringFocusCannotOpenAReplacedSavedRowOrAnotherOrigin() throws {
    let scene = try A905Scene(theme: "graphite")
    let owner = scene.controller
    owner.attachDashboardSample()
    let palette = owner.palette
    defer { palette.close(); scene.finish() }
    let rows = try A4311Rows(owner)
    let responder = A4311Responder(frame: .zero)
    scene.root.addSubview(responder)
    defer { responder.removeFromSuperview() }
    let work = try #require(owner.work)
    let original = work.hosts
    defer { work.hosts = original }

    func whileClosing(_ query: String, _ change: @escaping () throws -> Void) throws {
        try #require(!scene.window.isVisible && scene.window.makeFirstResponder(responder))
        palette.open(query, animated: false)
        try #require(palette.items.first?.contentAvailable?() == true)
        responder.restored = change
        palette.runSelected()
        #expect(!palette.isOpen && responder.restored == nil)
        #expect(rows.ideas.selection == nil && owner.dashboard?.model.page != .ideas)
        #expect(!scene.window.isVisible && !scene.window.isKeyWindow)
    }

    try whileClosing("frost") {
        var newer = rows.idea
        newer.editedMs += 1
        try rows.load([newer])
    }
    try whileClosing("glacier") {
        var newer = rows.post
        newer.seq += 1
        try rows.loadPosts([newer])
    }
    try whileClosing("glacier") { try rows.loadPosts([]) }
    try whileClosing("frost") { owner.dashboard?.model.appRegistered() }

    let selection = try #require(work.selected)
    var hosts = work.hosts()
    let host = try #require(hosts.firstIndex { $0.chip.id == selection.hostID })
    let index = try #require(hosts[host].work.workspaces.firstIndex { $0.workspaceID == selection.workspace.workspaceID })
    hosts[host].work.workspaces[index].createdMs += 1
    try whileClosing("frost") { work.hosts = { hosts } }
}

@MainActor @Test func a4311_byteDistinctOrAmbiguousSavedRowsCannotReplaceTheOriginalChoice() throws {
    let scene = try A905Scene(theme: "graphite")
    let owner = scene.controller
    owner.attachDashboardSample()
    let palette = owner.palette
    defer { palette.close(); scene.finish() }
    let rows = try A4311Rows(owner)
    palette.open("frost", animated: false)
    let row = try #require(palette.items.first)
    try #require(row.contentAvailable?() == true)
    var other = rows.idea
    other.title = "Frost cafe\u{301}"
    try #require(other.title == rows.idea.title && !other.title.utf8.elementsEqual(rows.idea.title.utf8))
    try rows.load([other])
    row.run()
    #expect(palette.isOpen && rows.ideas.selection == nil)
    try rows.load([rows.idea, rows.idea])
    row.run()
    #expect(palette.isOpen && rows.ideas.selection == nil)
    try rows.load([rows.idea])
    palette.update()
    palette.runSelected()
    #expect(!palette.isOpen && rows.ideas.selection == .idea(.init(hostID: rows.host, id: rows.idea.ideaID)))
    palette.open("glacier", animated: false)
    palette.runSelected()
    #expect(!palette.isOpen && rows.ideas.selection == .post(.init(hostID: rows.host, id: rows.post.postID)))
}

@MainActor @Test func a4311_anEpochChangeOnTheSameConnectionRetiresIdeasAndBookmarks() async throws {
    try await withFixApp { app, dock in
        let host = "rec-box"
        try await a35Until("the original Mac") { app.hosts[host]?.state.epoch != nil }
        let owner = dock.controller
        owner.attachDashboard()
        let model = try #require(owner.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        let original = try #require(app.hosts[host])
        let rows = try A4311Rows(owner, host: host)
        let palette = owner.palette
        defer { palette.close(); app.hosts[host] = original }
        let count = rows.hosts.sent.count
        for query in ["frost", "glacier"] {
            app.hosts[host] = original
            palette.open(query, animated: false)
            try #require(palette.items.first?.contentAvailable?() == true)
            app.hosts[host]?.state.epoch = try #require(original.state.epoch) + 1
            #expect(app.hosts[host]?.connection === original.connection)
            palette.runSelected()
            #expect(palette.isOpen && rows.ideas.selection == nil)
            palette.close()
        }
        #expect(rows.hosts.sent.count == count)
        #expect(owner.window?.isVisible == false && owner.window?.isKeyWindow == false)
    }
}
