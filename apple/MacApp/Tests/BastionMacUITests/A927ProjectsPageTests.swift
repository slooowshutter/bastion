import AppKit
import Foundation
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A927: the Settings window's Projects page, which replaces
// the project's settings sheet. The page reads a `WorkController` whose
// hosts the test gives (`A927Support.swift`); its commands go to a host in
// memory that the test scripts, so each change is checked by what the host
// got. One test runs on a real Local engine (as `a917_`): it needs `cargo
// build -p bastion-cli` in `engine/`.

// MARK: - The picker

@MainActor @Test func a927_thePickerListsTheProjectsTheWorkspacesFirstAndChoosingOneShowsItsValues() throws {
    let rig = A927Rig.web()
    // The workspace's project first, then each machine's in its order; the machine's name tells two machines apart.
    #expect(rig.content.choices.map(\.label) == ["fitfight", "bastion", "voice-agent", "pitlane"])
    #expect(rig.content.choices.map(\.note) == ["This workspace", "Home Mac", "Home Mac", "MacBook Air"])
    #expect(rig.content.ref == ProjectSettingsRef(hostID: "home", projectID: "p-fitfight"))
    // The web's values of fitfight, each row's; a list one item for each line.
    let values = ProjectsRow.allCases.map { rig.content.value(of: $0) }
    #expect(values == ["develop", "bern/", ".env*", "FitFight/Pods", "pnpm install", "true", "node_modules\n.next", "fitfight", "o2"])

    // The menu of the picker, as its click opens it: each project, its note at its right, the one shown ticked.
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let menu = try a927Menu(window.root, ProjectSettingsID.picker)
    #expect(menu.items.map { $0.attributedTitle?.string } == ["fitfight\tThis workspace", "bastion\tHome Mac", "voice-agent\tHome Mac", "pitlane\tMacBook Air"])
    #expect(menu.items.map(\.state) == [.on, .off, .off, .off])
    #expect(text(try window.root, ProjectsRow.baseBranch.id) == "develop")

    // Chosen in the menu, another project shows its values in the rows.
    menu.performActionForItem(at: 3)
    #expect(rig.actions == [.choose(hostID: "air", projectID: "p-pitlane")])
    #expect(rig.content.ref == ProjectSettingsRef(hostID: "air", projectID: "p-pitlane"))
    window.layout()
    try a927Menu(window.root, ProjectSettingsID.picker).performActionForItem(at: 2)
    window.layout()
    #expect(rig.content.ref?.projectID == "p-voice" && rig.content.machine == "Home Mac")
    #expect(try a927Menu(window.root, ProjectSettingsID.picker).items.map(\.state) == [.off, .off, .on, .off])
    #expect(text(try window.root, ProjectsRow.baseBranch.id) == "main")
    #expect(text(try window.root, ProjectsRow.branchPrefix.id) == "amman-v2/")
    #expect(text(try window.root, ProjectsRow.setupCommand.id) == "uv sync")
    #expect(text(try window.root, ProjectsRow.rebuildable.id) == ".venv")
    #expect(text(try window.root, ProjectsRow.sharedFolders.id)?.isEmpty == true)
    #expect(try a927Field(window.root, .sharedFolders).placeholderAttributedString?.string == "None")
    #expect(try a927Field(window.root, .name).stringValue == "voice-agent")

    // Another workspace selected: the page starts again at its project, as the web's does.
    rig.work.show(workspaceID: "w-f1", onHost: "home")
    #expect(rig.content.ref?.projectID == "p-bastion")
    #expect(rig.content.choices.first?.label == "bastion" && rig.content.choices.first?.note == "This workspace")
    rig.work.render()
    window.layout()
    #expect(text(try window.root, ProjectsRow.copyList.id) == ".env*\nconfig/local.json\nassets/logo,v2.png")
}

// MARK: - What a row writes

@MainActor @Test func a927_aChangeOfTheBaseBranchSendsWhatTheSheetSentWhenItsEditEnds() async throws {
    let rig = A927Rig.web()
    let host = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root
    let project = try #require(rig.content.project)

    // Typing sends nothing; Return sends the sheet's command for the form with the new value.
    try a927Typing(window, .baseBranch, "release")
    #expect(rig.actions.isEmpty, "nothing goes out while the owner types")
    #expect(type(root, ProjectsRow.baseBranch.id, "release"))
    var form = ProjectSettingsForm(project: project)
    form.baseBranch = "release"
    let expected = try form.update().get()
    #expect(rig.actions == [.change(form, row: ProjectSettingsID.baseBranch)])
    try await waitUntil("the host got the change", seconds: 30) { await host.updates.count == 1 }
    #expect(await host.updates == [expected])
    #expect(expected.hasSettings && expected.settings.baseBranch == "release" && expected.approveSetup, "the tick as it stands goes with the settings")
    // Return, then leaving the field, sends it once.
    #expect(try window.controller.window?.makeFirstResponder(nil) == true)
    #expect(rig.actions.count == 1)
    // The host's update comes.
    rig.apply(expected)

    // Leaving the field ends its edit as Return does.
    try a927Typing(window, .branchPrefix, "marc/")
    #expect(rig.actions.count == 1, "still typing")
    #expect(try window.controller.window?.makeFirstResponder(nil) == true)
    try await waitUntil("the host got the prefix", seconds: 30) { await host.updates.count == 2 }
    let renamed = try #require(await host.updates.last)
    #expect(renamed.branchPrefix == "marc/" && !renamed.hasSettings, "a setting of the engine alone writes no bastion.json")
    rig.apply(renamed)

    // A list: one item for each line, as the sheet's.
    #expect(type(root, ProjectsRow.copyList.id, ".env*\nconfig/local.json"))
    try await waitUntil("the host got the list", seconds: 30) { await host.updates.count == 3 }
    let list = try #require(await host.updates.last)
    #expect(list.settings.copyList == [".env*", "config/local.json"])
    rig.apply(list)

    // The same values written another way change nothing, and the row shows its own text again.
    #expect(type(root, ProjectsRow.rebuildable.id, " node_modules\n.next\n"))
    #expect(text(root, ProjectsRow.rebuildable.id) == "node_modules\n.next")

    // The switch and the menu send at once, as their click does.
    window.layout()
    #expect(try a927Switch(root, .approveSetup).accessibilityPerformPress())
    try await waitUntil("the host got the tick", seconds: 30) { await host.updates.count == 4 }
    let untick = try #require(await host.updates.last)
    #expect(untick.hasSettings && !untick.approveSetup && untick.settings.setupCommand == "pnpm install", "the tick off takes the approval back")
    rig.apply(untick)
    window.layout()
    let organizations = try a927Menu(root, ProjectSettingsID.organization)
    #expect(organizations.items.map(\.title) == ["Personal", "Fitfight"] && organizations.items.map(\.state) == [.off, .on])
    organizations.performActionForItem(at: 0)
    try await waitUntil("the host got the organization", seconds: 30) { await host.updates.count == 5 }
    // Each in its order, and nothing between: the same values written another way sent nothing.
    #expect(await host.updates.map(\.organizationID) == ["o2", "o2", "o2", "o2", "o1"])
    #expect(rig.content.notes.isEmpty, "the host took each one")
    await rig.stop()
}

@MainActor @Test func a927_anInvalidValueIsRefusedAsTheSheetRefusedItAndTheHostsErrorShowsOnItsRow() async throws {
    let rig = A927Rig.web()
    let host = try await rig.connect()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root

    // Refused as the sheet refused it: the problem on the row, the text kept, nothing sent.
    #expect(type(root, ProjectsRow.baseBranch.id, "my branch"))
    #expect(rig.content.note(of: .baseBranch) == ProjectSettingsForm.Problem.baseBranch.message)
    #expect(text(root, ProjectsRow.baseBranch.id) == "my branch")
    #expect(type(root, ProjectsRow.sharedFolders.id, "FitFight/Pods\n/abs"))
    #expect(rig.content.note(of: .sharedFolders)?.contains("/abs") == true)
    #expect(type(root, ProjectsRow.name.id, "a/b"))
    #expect(rig.content.note(of: .name) == ProjectSettingsForm.Problem.name.message)
    try window.shot("a927-refused-graphite.png")
    // Back to a value it takes: the problem goes.
    #expect(type(root, ProjectsRow.name.id, "fitfight"))
    #expect(rig.content.note(of: .name) == nil)

    // The host refuses: its error shows on the row whose value the command changes.
    await host.set { command in
        guard case .updateProject? = command.body else { return nil }
        var error = BNError()
        error.code = .invalidArgument
        error.message = "the branch name \"a..b\" is not a valid branch name"
        return .error(error)
    }
    #expect(type(root, ProjectsRow.baseBranch.id, "a..b"))
    try await waitUntil("the error of the host is on its row", seconds: 30) { rig.content.note(of: .baseBranch)?.contains("a..b") == true }
    #expect(rig.content.note(of: .baseBranch) == "Home Mac did not save it: the branch name \"a..b\" is not a valid branch name.")
    #expect(rig.content.notes[ProjectSettingsID.problem] == nil)
    // The first command the host got is this one: no refused value went before it.
    #expect(await host.updates.map(\.settings.baseBranch) == ["a..b"])
    // A command that changes several rows: its error shows under the page's title, and once.
    let project = try #require(rig.content.project)
    var both = ProjectSettingsForm(project: project)
    both.baseBranch = "a..b"
    both.branchPrefix = "x/"
    rig.work.send(ProjectSettingsAction.save(try both.update().get()))
    #expect(rig.content.note(of: .baseBranch) == nil, "the rows it changes start again")
    try await waitUntil("the error of the host is under the title", seconds: 30) { rig.content.notes[ProjectSettingsID.problem] != nil }
    #expect(rig.content.note(of: .baseBranch) == nil && rig.content.note(of: .branchPrefix) == nil)
    window.layout()
    try window.shot("a927-host-error-graphite.png")
    // A new visit of the page starts from the host's values.
    rig.work.send(ProjectSettingsAction.cancel)
    #expect(rig.content.notes.isEmpty)
    await rig.stop()
}

@MainActor @Test func a927_aProjectWithNoBastionJsonSaysSoAndOneWhoseHostIsOffHasItsRowsOff() async throws {
    let rig = A927Rig.web()
    #expect(rig.content.sourceNote == nil, "a project read from its bastion.json: the line says so already")
    rig.source.choose(ProjectSettingsRef(hostID: "home", projectID: "p-voice"))
    #expect(rig.content.sourceNote == "No bastion.json yet. Saving makes it." && !rig.content.sourceIsProblem)
    rig.source.choose(ProjectSettingsRef(hostID: "home", projectID: "p-bastion"))
    #expect(rig.content.sourceNote == "From bastion.json, with changes that are not committed.")
    // A file that cannot be read: its settings are off, the engine's stay on.
    rig.update("home", "p-bastion") {
        $0.settingsSource = .fileBroken
        $0.settingsError = "not JSON"
    }
    #expect(rig.content.sourceNote == "bastion.json cannot be read: not JSON. Fix the file to change these settings." && rig.content.sourceIsProblem)
    #expect(ProjectsRow.allCases.filter { rig.content.isEnabled($0) } == [.branchPrefix, .name, .organization])

    // The MacBook Air is not connected: the line says so, and every row of its project is off.
    let host = try await rig.connect()
    rig.connected = ["home"]
    rig.source.choose(ProjectSettingsRef(hostID: "air", projectID: "p-pitlane"))
    rig.actions = []
    #expect(rig.content.sourceNote == "MacBook Air is not connected, so these settings cannot change now." && rig.content.sourceIsProblem)
    #expect(ProjectsRow.allCases.allSatisfy { !rig.content.isEnabled($0) })
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root
    #expect(try !a927Field(root, .baseBranch).isEnabled)
    #expect(!type(root, ProjectsRow.baseBranch.id, "develop"), "a field that is off takes no text")
    #expect(!press(root, ProjectsRow.approveSetup.id), "a switch that is off takes no click")
    #expect(!rig.source.set(.baseBranch, to: "develop"))
    #expect(rig.actions.isEmpty, "nothing sent")
    try window.shot("a927-offline-graphite.png")

    // Connected again: the rows are on, and the first command the host gets is the one typed then.
    rig.connected = ["home", "air"]
    rig.work.render()
    window.layout()
    #expect(type(root, ProjectsRow.baseBranch.id, "develop"))
    try await waitUntil("the host got the change", seconds: 30) { await host.updates.count == 1 }
    #expect(await host.updates.map(\.projectID) == ["p-pitlane"])

    // A project with no setup command has no tick to give, as the sheet had none.
    rig.update("air", "p-pitlane") { $0.settings.setupCommand = "" }
    #expect(!rig.content.isEnabled(.approveSetup) && rig.content.value(of: .approveSetup) == "false")
    #expect(rig.content.description(of: .approveSetup) == "There is no setup command to run.")
    await rig.stop()
}

// MARK: - The way in

@MainActor @Test func a927_theHeadingsButtonOpensProjectsWithThatProjectAndTheSearchFindsItsRows() throws {
    let rig = A927Rig.web()
    // The button of a project's heading in the list: the Settings window at Projects, with that project.
    let list = WorkspaceListView(sections: rig.work.sections, selectedWorkspaceID: rig.work.selectedWorkspaceID)
    _ = host(list, size: NSSize(width: 320, height: 700))
    list.onAction = { rig.work.send($0) }
    #expect(press(list, WorkID.projectSettings("p-voice")))
    #expect(rig.opened == [.projects])
    #expect(rig.work.sheet == nil, "no sheet over the window")
    #expect(rig.work.settingsProject == ProjectSettingsRef(hostID: "home", projectID: "p-voice"))
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    #expect(window.model.current.id == .projects)
    #expect(text(try window.root, ProjectsRow.setupCommand.id) == "uv sync")

    // The window's search finds a row by its words, under the page, drawn with its field for that project.
    window.model.query = "base branch"
    let found = try #require(window.model.results?.first { $0.page.id == .projects })
    #expect(found.rows.map(\.label) == ["Base branch"])
    window.layout()
    #expect(text(try window.root, ProjectsRow.baseBranch.id) == "main")
    try window.shot("a927-search-graphite.png")
    for row in ProjectsRow.allCases {
        window.model.query = row.label
        #expect(window.model.results?.first { $0.page.id == .projects }?.rows.contains { $0.id == row.id } == true, "\(row.label)")
    }
    window.model.query = "node_modules"
    #expect(window.model.results?.first { $0.page.id == .projects }?.rows.map(\.label) == ["Rebuildable folders"])
    window.model.query = ""

    // The rows the command bar lists, as "Project: Base branch"; its gear opens the window searched for the row.
    let titles = window.model.pageRows.filter { $0.page.id == .projects }.map { "\($0.page.category): \($0.row.label)" }
    #expect(titles == [
        "Project: Base branch", "Project: Branch prefix", "Project: Files to copy", "Project: Shared folders", "Project: Setup command",
        "Project: Run it by itself", "Project: Rebuildable folders", "Project: Name", "Project: Organization",
    ])
    window.model.query = "Base branch"
    window.layout()
    #expect(try a927Field(window.root, .baseBranch).stringValue == "main")

    // No project on any host: no row to find.
    rig.hosts = []
    #expect(window.model.pageRows.filter { $0.page.id == .projects }.isEmpty)
}

// MARK: - The pictures

@MainActor @Test func a927_thePageDrawsInThreeThemes() throws {
    let rig = A927Rig.web()
    for theme in ["graphite", "cursor", "clay"] {
        let window = try A927Window(source: rig.source, theme: theme)
        defer { window.finish() }
        try window.shot("a927-projects-\(theme).png")
        // The page's title, the picker and the first rows are on the window's ground, as the theme draws it.
        let png = try window.controller.picture()
        #expect(inkShare(of: png, background: window.style.tokens.sheet.color()) > 0.02, "\(theme)")
        // The whole page, its last rows too, in a window tall enough for it.
        try window.controller.picture(size: NSSize(width: SettingsMetrics.width, height: 1240))
            .write(to: a927Shots.appendingPathComponent("a927-projects-\(theme)-whole.png"))
    }
    // A field with the keyboard: its ring, and its text where it was.
    let editing = try A927Window(source: rig.source)
    defer { editing.finish() }
    let base = try a927Field(editing.root, .baseBranch)
    #expect(try #require(editing.controller.window).makeFirstResponder(base))
    try editing.shot("a927-editing-graphite.png")
    // The page with no host: what adds a project.
    let empty = try A927Window(source: nil)
    defer { empty.finish() }
    try empty.shot("a927-no-project-graphite.png")
}

// MARK: - A real engine

/// A token store in memory, so that a test never touches the Keychain.
private final class A927Tokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

private func a927Run(_ program: String, _ arguments: [String], in folder: URL) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: program)
    process.arguments = arguments
    process.currentDirectoryURL = folder
    let output = Pipe()
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    process.waitUntilExit()
    try #require(process.terminationStatus == 0, "\(program) \(arguments.joined(separator: " ")): \(text)")
}

@MainActor @Test func a927_aBaseBranchChangedOnThePageLandsInTheBastionJsonOfARealEngine() async throws {
    let bin = repoRoot.appendingPathComponent("engine/target/debug")
    let engine = bin.appendingPathComponent("bastiond")
    let tool = bin.appendingPathComponent("bastion")
    try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build -p bastion-cli` in engine/ first")
    let scratch = URL(fileURLWithPath: "/private/tmp/pw-a927-\(UUID().uuidString.prefix(8).lowercased())")
    defer { try? FileManager.default.removeItem(at: scratch) }
    let repo = scratch.appendingPathComponent("repo")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    try Data("# repo\n".utf8).write(to: repo.appendingPathComponent("README.md"))
    try a927Run("/usr/bin/git", ["init", "-q", "-b", "main"], in: repo)
    try a927Run("/usr/bin/git", ["add", "."], in: repo)
    try a927Run(
        "/usr/bin/git", ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "one"], in: repo)
    setenv("SHELL", "/bin/sh", 1)
    // A short root: the path of a Unix socket is at most 103 bytes.
    let root = scratch.appendingPathComponent("e")
    let config = AppConfig(enginePath: engine, toolPath: tool, hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
    let app = AppModel(config: config, tokens: A927Tokens(), dock: dockHost())
    try await app.start()
    try await app.openProject(atPath: repo.path, newWorkspace: false)
    try await waitUntil("the project is in the list", seconds: 60) { app.work.settingsProject != nil }

    // The page on the app itself: the host is connected, the project has no bastion.json yet.
    let window = try A927Window(source: nil, app: app)
    defer { window.finish() }
    let content = ProjectsPageContent(ProjectsSource.of(app))
    #expect(content.connected && content.choices.map(\.label) == ["repo"])
    #expect(content.sourceNote == "No bastion.json yet. Saving makes it.")
    #expect(text(try window.root, ProjectsRow.baseBranch.id) == "main")

    // Typed, then Return: the file holds it, and the row shows what the host sent back.
    #expect(type(try window.root, ProjectsRow.baseBranch.id, "develop"))
    let file = repo.appendingPathComponent("bastion.json")
    try await waitUntil("bastion.json holds the new base branch", seconds: 60) {
        guard let data = try? Data(contentsOf: file), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return json["baseBranch"] as? String == "develop"
    }
    try await waitUntil("the page shows the host's value", seconds: 60) {
        ProjectsPageContent(ProjectsSource.of(app)).value(of: .baseBranch) == "develop"
    }
    // The file is there now: the line no longer says that saving makes it.
    #expect(ProjectsPageContent(ProjectsSource.of(app)).project?.settingsSource != .engine)
    #expect(ProjectsPageContent(ProjectsSource.of(app)).notes.isEmpty)
    await app.stop()
}
