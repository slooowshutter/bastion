import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class A3518Content {
    let scene: A905Scene
    let hosts = A1802Hosts()
    let ideas: DashboardIdeas
    let posts: DashboardX
    let dashboard: DashboardController
    let defaults: UserDefaults
    var palette: PaletteController { scene.controller.palette }
    var connection = NSObject()
    var idea = a1802Idea("one", "Smarter leaderboards", minutesAgo: 1, body: "UnlistedBodyExample")
    let post = a1802Post(
        #"{"data":{"id":"3","author_id":"5","text":"Score a win\nSecondLineExample"},"includes":{"users":[{"id":"5","name":"Jules Doe","username":"julie"}]}}"#,
        savedMinutesAgo: 2, seq: 1)

    init() throws {
        let scene = try A905Scene(theme: "graphite")
        self.scene = scene
        defaults = try #require(UserDefaults(suiteName: scene.suite))
        let owner = scene.controller
        owner.palette = PaletteController(owner: owner, style: scene.style, defaults: defaults)
        owner.attachDashboardSample()
        dashboard = try #require(owner.dashboard)
        ideas = DashboardIdeas.of(dashboard.model)
        posts = DashboardX.of(dashboard.model)
        let work = try #require(owner.work)
        hosts.chips = work.hosts().map(\.chip)
        hosts.ready = [Fixture.workHostID]
        var commands = hosts.commands
        commands.connectionID = { [weak self] _ in self.map { ObjectIdentifier($0.connection) } }
        DashboardCommands.register(commands, for: dashboard.model)
        idea.summary = "Score the race"
        idea.transcript = "TranscriptExample"
        try loadIdeas([idea])
        posts.refresh(again: true)
        try hosts.answerLast(Fixture.workHostID, a1802Page([post], account: a1802Account(signedIn: false))) {
            if case .listXPosts = $0 { return true }
            return false
        }
    }

    func loadIdeas(_ values: [BNIdea]) throws {
        ideas.refresh(again: true)
        try hosts.answerLast(Fixture.workHostID, a1802Ideas(values)) {
            if case .listIdeas = $0 { return true }
            return false
        }
    }

    func finish() {
        palette.close()
        scene.finish()
    }
}

@MainActor @Test func a3518_plainSearchKeepsFilesFirstAndUsesOnlyLoadedDisplayFields() throws {
    let sample = try A3518Content()
    defer { sample.finish() }
    let palette = sample.palette
    sample.ideas.show(kind: .ideas)
    sample.ideas.search("original filter")
    let before = sample.hosts.sent.count
    palette.open("sCoRe", animated: false)
    let card = try #require(palette.card)
    #expect(palette.items.first?.key == Fixture.reviewFile)
    Attachment.record(try Snapshotter.png(of: card, size: card.frame.size), named: "a3518-palette.png")
    let others = palette.items.drop { $0.group == "Files" }
    #expect(others.count == 2 && others.allSatisfy { $0.group == "Ideas" })
    #expect(others.contains { $0.label == sample.idea.title && $0.detail == sample.idea.summary && !$0.detailHits.isEmpty })
    #expect(others.contains { $0.label == "Score a win" && $0.detail == "Jules Doe @julie" })
    #expect(!card.ideaButton.isHidden)
    for value in ["", "  ", ">score", "?score", ":score", "@julie", " >score", "  @julie", " \n?score",
                  "UnlistedBodyExample", "TranscriptExample", "SecondLineExample"] {
        palette.setText(value)
        #expect(!palette.items.contains { $0.contentAvailable != nil })
    }
    palette.setText("JULIE")
    #expect(palette.items.last?.glyph == .content(.post))
    let selected = try #require(card.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
    #expect(selected.accessibilityLabel()?.contains("Bookmark, Score a win, Jules Doe @julie") == true)
    #expect(card.field.accessibilityValue() == "JULIE")
    let editor = try #require(card.field.currentEditor() as? NSTextView)
    editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    #expect(!palette.isOpen && !selected.accessibilityPerformPress())
    #expect(sample.hosts.sent.count == before && sample.posts.rows.first?.post.readMs == 0)
    #expect(sample.ideas.selection == nil && sample.ideas.kind == .ideas && sample.ideas.query == "original filter")
    #expect(palette.recentFiles.isEmpty && palette.recentCommands.isEmpty)
    let saved = sample.defaults.persistentDomain(forName: sample.scene.suite) ?? [:]
    #expect(!String(describing: saved).contains("JULIE"))
}

@MainActor @Test func a3518_keyboardOpensTheMatchedIdeaAndAccessiblePressOpensTheSavedPostInHome() throws {
    let sample = try A3518Content()
    defer { sample.finish() }
    let palette = sample.palette
    let key = DashboardRowKey(hostID: Fixture.workHostID, id: sample.idea.ideaID)
    palette.open("smarter", animated: false)
    let field = try #require(palette.card?.field)
    let editor = try #require(field.currentEditor() as? NSTextView)
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    #expect(!palette.isOpen && sample.dashboard.isInFront && sample.dashboard.model.page == .ideas)
    #expect(sample.ideas.selection == .idea(key) && sample.ideas.frontItem?.id == .idea(key))
    sample.scene.controller.home.show(page: .overview)
    palette.open("julie", animated: false)
    let list = try #require(palette.card?.list)
    let row = try #require(list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
    #expect(row.accessibilityPerformPress() && !palette.isOpen)
    let post = DashboardRowKey(hostID: Fixture.workHostID, id: sample.post.postID)
    #expect(sample.dashboard.isInHome && sample.dashboard.model.page == .ideas)
    #expect(sample.ideas.selection == .post(post) && sample.ideas.frontItem?.id == .post(post))
    #expect(!row.accessibilityPerformPress() && palette.recentCommands.isEmpty)
}

@MainActor @Test func a3518_replacementsCoveredRowsAndStaleQueriesCannotNavigate() throws {
    let sample = try A3518Content()
    defer { sample.finish() }
    let palette = sample.palette
    palette.open("smarter", animated: false)
    let card = try #require(palette.card)
    let item = try #require(palette.items.first)
    let sheet = NSView(frame: sample.scene.controller.root.bounds)
    sample.scene.controller.root.addSubview(sheet)
    item.run()
    #expect(palette.isOpen)
    sheet.removeFromSuperview()
    card.field.stringValue = "different"
    item.run()
    #expect(palette.isOpen)
    palette.setText("smarter")
    item.run()
    #expect(palette.isOpen)
    let row = try #require(card.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
    var replacement = sample.idea
    replacement.createdMs += 1
    try sample.loadIdeas([replacement])
    #expect(!row.accessibilityPerformPress())
    palette.runSelected()
    #expect(palette.isOpen && sample.ideas.selection == nil)
    try sample.loadIdeas([])
    palette.setText("smarter")
    #expect(!palette.items.contains { $0.contentAvailable != nil })
    palette.setText("julie")
    let post = try #require(palette.items.first)
    sample.connection = NSObject()
    post.run()
    #expect(palette.isOpen && sample.ideas.selection == nil)
    palette.update()
    #expect(!palette.items.contains { $0.contentAvailable != nil })
}

@MainActor @Test func a3518_identicalChatAndMachineNamesRouteToTheChosenHostAndWorkspace() throws {
    let model = try Fixture.shellModel()
    let window = FixtureDock(model: model, state: WorkState())
    let owner = window.dock.controller
    owner.dashboard?.model.isFixture = true
    let palette = owner.palette
    defer { palette.close() }
    let hosts = A1802Hosts()
    hosts.chips = Array(model.hosts.prefix(2))
    for index in hosts.chips.indices {
        hosts.chips[index].name = "Studio"
        let id = hosts.chips[index].id
        let workspace = "work-\(index)"
        var work = WorkState()
        work.workspaces = [BNWorkspace.with {
            $0.workspaceID = workspace
            $0.name = "Valley"
            $0.state = .ready
            $0.createdMs = 1
        }]
        work.chats = ["First", "Second"].map { title in
            BNChat.with {
                $0.chatID = title
                $0.workspaceID = workspace
                $0.title = "\(title) trail"
                $0.createdMs = 1
            }
        }
        hosts.works[id] = work
    }
    window.work.hosts = hosts.commands.hosts
    window.chat.hosts = hosts.commands.hosts
    window.review.hosts = hosts.commands.hosts
    window.refresh()
    palette.open("second trail", animated: false)
    try #require(palette.items.count == 2)
    #expect(palette.items.map(\.detail) == ["Valley", "Valley"])
    #expect(palette.items.map(\.aside) == [.text("Studio (1)"), .text("Studio (2)")])
    let old = palette.items[0]
    palette.move(1)
    old.run()
    #expect(palette.isOpen)
    let second = hosts.chips[1].id
    hosts.works[second]?.chats[1].title = "Renamed"
    palette.runSelected()
    #expect(palette.isOpen)
    hosts.works[second]?.chats[1].title = "Second trail"
    hosts.works[second]?.chats[1].createdMs += 1
    palette.runSelected()
    #expect(palette.isOpen)
    palette.update()
    palette.runSelected()
    window.root.layoutSubtreeIfNeeded()
    #expect(!palette.isOpen && window.work.selected?.hostID == second)
    #expect(window.chat.shown?.hostID == second && window.chat.shown?.chatID == "Second")
    #expect(window.chat.shown?.workspaceID == "work-1")
    hosts.works[second]?.chats.removeFirst()
    hosts.works[hosts.chips[0].id]?.workspaces[0].state = .moved
    palette.open("second trail", animated: false)
    #expect(!palette.items.contains { $0.contentAvailable != nil })
}

@MainActor @Test func a3518_missingCurrentAndListedConnectionsCannotMatchInTheApp() throws {
    let sample = try A3518Content()
    defer { sample.finish() }
    DashboardCommands.register(sample.hosts.commands, for: sample.dashboard.model)
    try sample.loadIdeas([sample.idea])
    let palette = sample.palette
    palette.open("smarter", animated: false)
    #expect(palette.items.first?.glyph == .content(.idea))
    sample.dashboard.model.isFixture = false
    palette.runSelected()
    #expect(palette.isOpen && sample.ideas.selection == nil)
    palette.update()
    #expect(!palette.items.contains { $0.contentAvailable != nil })
}

@MainActor @Test func a3518_matchingFilesKeepTheirRankAndContentFillsOnlyTheRemainingRows() throws {
    let sample = try A3518Content()
    defer { sample.finish() }
    let values = (0...PaletteController.fileLimit).map { a1802Idea("idea-\($0)", "Score result \($0)", minutesAgo: Int64($0)) }
    try sample.loadIdeas(values)
    let palette = sample.palette
    palette.open("score", animated: false)
    #expect(palette.items.count == PaletteController.fileLimit)
    let files = palette.items.prefix { $0.group == "Files" }
    #expect(files.first?.key == Fixture.reviewFile)
    #expect(palette.items.dropFirst(files.count).allSatisfy { $0.group == "Ideas" })
    #expect(Set(palette.items.map(\.key)).count == palette.items.count)
}
