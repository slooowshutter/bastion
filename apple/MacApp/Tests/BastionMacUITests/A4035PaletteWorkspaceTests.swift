import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class A4035Search {
    let scene: A905Scene
    let hosts = A1802Hosts()
    let dashboard: DashboardModel
    let work: WorkController
    let defaults: UserDefaults
    var palette: PaletteController { scene.controller.palette }

    init() throws {
        let scene = try A905Scene(theme: "graphite")
        self.scene = scene
        defaults = try #require(UserDefaults(suiteName: scene.suite))
        let owner = scene.controller
        owner.palette = PaletteController(owner: owner, style: scene.style, defaults: defaults)
        owner.attachDashboardSample()
        dashboard = try #require(owner.dashboard?.model)
        work = try #require(owner.work)
        for index in hosts.chips.indices {
            hosts.chips[index].name = "Studio"
            var data = WorkState()
            data.projects = [BNProject.with {
                $0.projectID = "ski"
                $0.createdMs = 7
                $0.name = "Alpine"
            }]
            data.workspaces = [BNWorkspace.with {
                $0.workspaceID = "same"
                $0.projectID = "ski"
                $0.createdMs = 12
                $0.name = "trail"
                $0.title = "Summit score"
                $0.branch = "feature/powder"
                $0.state = .ready
            }]
            hosts.works[hosts.chips[index].id] = data
        }
        let commands = hosts.commands
        work.hosts = commands.hosts
        work.isConnected = commands.isReady
        owner.chat?.hosts = commands.hosts
        DashboardCommands.register(commands, for: dashboard)
    }

    func finish() {
        palette.close()
        scene.finish()
    }
}

@MainActor @Test func a4035_combinedNameAndBranchReturnOpensOnlyTheChosenMachineFromHome() throws {
    let search = try A4035Search()
    defer { search.finish() }
    let owner = search.scene.controller
    owner.home.show(page: .overview)
    let palette = search.palette
    palette.open("powd summ", animated: false)
    let card = try #require(palette.card)
    try #require(palette.items.count == 2)
    #expect(palette.items.map(\.group) == ["Workspaces", "Workspaces"])
    #expect(palette.items.map(\.aside) == [.text("Studio (1)"), .text("Studio (2)")])
    let first = palette.items[0]
    #expect(first.label == "Summit score" && first.detail == "feature/powder")
    #expect(!first.hits.isEmpty && !first.detailHits.isEmpty)
    palette.move(1)
    first.run()
    #expect(palette.isOpen && owner.home.isOn)
    let row = try #require(card.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
    #expect(row.accessibilityLabel()?.contains("Workspace, Summit score, feature/powder, Studio (2)") == true)
    let editor = try #require(card.field.currentEditor() as? NSTextView)
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    #expect(!palette.isOpen && !owner.home.isOn)
    #expect(search.work.selected?.hostID == "work" && search.work.selected?.workspace.workspaceID == "same")
    #expect(!row.accessibilityPerformPress() && palette.recentCommands.isEmpty)
}

@MainActor @Test func a4035_searchIsLocalAfterFilesChatsAndIdeasAndKeepsTheDraftButton() throws {
    let search = try A4035Search()
    defer { search.finish() }
    search.hosts.works["home"]?.chats = ["Score the race", "Invite team"].map { name in
        BNChat.with {
            $0.chatID = name
            $0.title = name
            $0.workspaceID = "same"
        }
    }
    let ideas = DashboardIdeas.of(search.dashboard)
    ideas.refresh(again: true)
    let idea = a1802Idea("points", "Score points", minutesAgo: 1)
    try search.hosts.answerLast("home", a1802Ideas([idea])) {
        if case .listIdeas = $0 { return true }
        return false
    }
    let sent = search.hosts.sent.count
    let palette = search.palette
    palette.open("score", animated: false)
    let card = try #require(palette.card)
    #expect(palette.items.first?.key == Fixture.reviewFile)
    #expect(palette.items.drop { $0.group == "Files" }.map(\.group) == ["Chats", "Ideas", "Workspaces", "Workspaces"])
    #expect(!card.ideaButton.isHidden && ideas.newIdea == nil)
    for value in ["", "  ", ">summit", "  >summit", "?summit", "@summit", ":summit"] {
        palette.setText(value)
        #expect(!palette.items.contains { $0.glyph == .content(.workspace) })
    }
    palette.setText("powder")
    #expect(palette.items.count == 2 && palette.items.allSatisfy { !$0.detailHits.isEmpty })
    palette.enter(.pick(PalettePick(title: "Choice", placeholder: "", items: { _ in [] })), text: "powder")
    #expect(palette.items.isEmpty && card.ideaButton.isHidden)
    #expect(search.hosts.sent.count == sent && palette.recentCommands.isEmpty && palette.recentFiles.isEmpty)
    let saved = search.defaults.persistentDomain(forName: search.scene.suite) ?? [:]
    #expect(!String(describing: saved).contains("powder"))
}

@MainActor @Test func a4035_replacementsLostFocusAndRegistrationRetireTheVisibleRow() throws {
    let search = try A4035Search()
    defer { search.finish() }
    let palette = search.palette
    palette.open("summit", animated: false)
    let card = try #require(palette.card)
    let row = try #require(card.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
    search.hosts.works["home"]?.workspaces[0].createdMs += 1
    #expect(!row.accessibilityPerformPress())
    palette.runSelected()
    #expect(palette.isOpen)
    palette.update()
    search.hosts.works["home"]?.projects[0].createdMs += 1
    palette.runSelected()
    #expect(palette.isOpen)
    palette.update()
    search.dashboard.appRegistered()
    palette.runSelected()
    #expect(palette.isOpen)
    palette.update()
    search.scene.window.makeFirstResponder(nil)
    palette.runSelected()
    #expect(palette.isOpen)
    search.scene.window.makeFirstResponder(card.field)
    search.hosts.ready.remove("home")
    palette.runSelected()
    #expect(palette.isOpen)
    palette.update()
    try #require(palette.items.count == 1)
    let current = try #require(card.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
    #expect(current.accessibilityPerformPress())
    #expect(!palette.isOpen && search.work.selected?.hostID == "work")
}

@MainActor @Test func a4035_ambiguousChiefMissingAndUnavailableRecordsAreAbsent() throws {
    let search = try A4035Search()
    defer { search.finish() }
    let hosts = search.hosts
    let palette = search.palette
    hosts.ready.remove("work")
    let original = try #require(hosts.works["home"])
    let space = try #require(original.workspaces.first)
    let project = try #require(original.projects.first)
    palette.open("summit", animated: false)
    try #require(palette.items.count == 1)
    func excluded(_ change: (inout WorkState) -> Void) {
        var state = original
        change(&state)
        hosts.works["home"] = state
        palette.update()
        #expect(!palette.items.contains { $0.glyph == .content(.workspace) })
    }
    excluded { $0.workspaces.append(space) }
    excluded { $0.projects.append(project) }
    excluded { $0.projects.removeAll() }
    excluded { $0.projects[0].chief = true }
    for state: BNWorkspaceState in [.archived, .restoring, .moving, .moved, .creating, .failed] {
        excluded { $0.workspaces[0].state = state }
    }
    hosts.works["home"] = original
    hosts.chips.append(hosts.chips[0])
    palette.update()
    #expect(!palette.items.contains { $0.glyph == .content(.workspace) })
}
