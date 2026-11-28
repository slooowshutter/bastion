import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A16 (lead): the views of part 2 joined to a real Local
// engine. They need the two engine programs: `cargo build` in `engine/`.
// Every test does what a person does: it clicks the views of the window, or
// sends the action that the view sends. Card A920: the window is the dock
// (design 15's shell is gone), whose list of workspaces is always open in
// its tab.

/// A token store in memory, so that a test never touches the Keychain.
private final class MemoryTokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? {
        lock.withLock { tokens[hostID] }
    }

    func setToken(_ token: String?, forHost hostID: String) throws {
        lock.withLock { tokens[hostID] = token }
    }
}

/// Runs a program and waits for it. Fails the test when it ends with an error.
private func run(_ program: String, _ arguments: [String], in folder: URL) throws {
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

/// One app on its own Local engine, and one git repository with one commit.
@MainActor
private final class Rig {
    let app: AppModel
    let dock: DockAppHost
    let config: AppConfig
    /// The folder of this test, with its real path: `/tmp` is a link.
    let scratch: URL
    let repo: URL
    /// Every status that a row of the list had, in the order of the changes.
    var seen: [String: [WorkspaceStatus]] = [:]

    /// `files`: more files of the first commit, by name.
    init(files: [String: String] = [:]) throws {
        let bin = repoRoot.appendingPathComponent("engine/target/debug")
        let engine = bin.appendingPathComponent("pitwalld")
        let tool = bin.appendingPathComponent("pitwall")
        try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build` in engine/ first")
        try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build` in engine/ first")
        let name = "pw-a16-\(UUID().uuidString.prefix(8).lowercased())"
        scratch = URL(fileURLWithPath: "/private/tmp/\(name)")
        repo = scratch.appendingPathComponent("repo")
        // A short root: the path of a Unix socket is at most 103 bytes.
        let root = scratch.appendingPathComponent("e")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try Data("# repo\n".utf8).write(to: repo.appendingPathComponent("README.md"))
        for (file, text) in files {
            try Data(text.utf8).write(to: repo.appendingPathComponent(file))
        }
        try run("/usr/bin/git", ["init", "-q", "-b", "main"], in: repo)
        try run("/usr/bin/git", ["add", "."], in: repo)
        try run(
            "/usr/bin/git", ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "one"],
            in: repo)
        // The terminals of the tests run a plain shell, not the login shell
        // of the person with all its settings.
        setenv("SHELL", "/bin/sh", 1)
        config = AppConfig(enginePath: engine, toolPath: tool, hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
        dock = dockHost()
        app = AppModel(config: config, tokens: MemoryTokens(), dock: dock)
        app.onChange = { [weak self] in
            guard let self else { return }
            for row in self.rows {
                if self.seen[row.id]?.last != row.status { self.seen[row.id, default: []].append(row.status) }
            }
        }
    }

    var work: WorkController { app.work }
    /// The dock window's title bar and dock, where its views are.
    var root: NSView { dock.rootView }
    /// What the window shows.
    var model: ShellModel { app.host.model }

    var projects: [ProjectSection] { work.sections.flatMap(\.projects) }
    var rows: [WorkspaceRow] { projects.flatMap(\.rows) }

    func start() async throws {
        try await app.start()
        try await eventually("the host sent its organizations") { !self.work.sections.isEmpty }
    }

    func stop() async {
        settings?.finish()
        await app.stop()
        try? FileManager.default.removeItem(at: scratch)
    }

    /// The model of the open sheet "Add a project".
    var adding: AddProjectModel? {
        if case .addProject(let model) = work.sheet { return model }
        return nil
    }

    /// The list is open in its tab; opens the sheet with "Add a project",
    /// then walks the folder picker as a person clicks: from the
    /// home folder up to the top of the disk, and down by the names of the
    /// path to `folder`. At the end the picker lists the parent of `folder`.
    func walkPicker(to folder: URL) async throws {
        #expect(work.isListOpen && find(root, WorkShellID.panel) != nil, "the list is open")
        #expect(press(root, WorkID.addProject))
        #expect(find(root, WorkShellID.sheet) != nil, "the sheet is over the window")
        try await eventually("the home folder is listed") { self.adding?.picker.folderToken.isEmpty == false }
        // Up, until the list is the top of the disk.
        while let picker = adding?.picker, !picker.crumbs.isEmpty {
            let above = picker.crumbs.dropLast()
            work.send(AddProjectAction.listFolder(token: picker.parentToken))
            try await eventually("the folder above is listed") { self.adding.map { Array($0.picker.crumbs) == Array(above) } == true }
        }
        // Down, one name at a time.
        let names = folder.pathComponents.dropFirst().dropLast()
        var walked: [String] = []
        for name in names {
            let entry = try #require(adding?.picker.entries.first { $0.name == name }, "\(name) is in the list of /\(walked.joined(separator: "/"))")
            walked.append(name)
            let now = walked
            work.send(AddProjectAction.listFolder(token: entry.folderToken))
            try await eventually("\(name) is listed") { self.adding?.picker.crumbs == now }
        }
        root.layoutSubtreeIfNeeded()
        #expect(text(root, AddProjectID.path) == folder.deletingLastPathComponent().path)
    }

    /// Adds the repository of this rig as a project, through the sheet.
    /// Returns its section of the list.
    @discardableResult
    func addProject() async throws -> ProjectSection {
        try await walkPicker(to: repo)
        let entry = try #require(adding?.picker.entries.first { $0.name == "repo" })
        #expect(entry.isGit && !entry.isProject)
        #expect(press(root, AddProjectID.folder(entry.folderToken)), "a click selects the folder")
        #expect(adding?.picker.selectedToken == entry.folderToken)
        #expect(press(root, AddProjectID.confirm))
        try await eventually("the sheet closed and the project is in the list") { self.work.sheet == nil && self.projects.count == 1 }
        #expect(find(root, WorkShellID.sheet) == nil)
        return try #require(projects.first)
    }

    /// Makes a workspace with the "+" of the project in the list, and waits
    /// until it is ready or failed. Returns its row.
    func newWorkspace(in project: ProjectSection, ends status: WorkspaceStatus = .ready) async throws -> WorkspaceRow {
        let before = Set(rows.map(\.id))
        #expect(work.isListOpen)
        #expect(press(root, WorkID.newWorkspace(project.id)))
        try await eventually("the new workspace is \(status)") {
            self.rows.contains { !before.contains($0.id) && $0.status == status }
        }
        return try #require(rows.first { !before.contains($0.id) })
    }

    /// Card A927. The Settings window at Projects, never on the screen, on this app.
    private(set) var settings: A927Window?

    /// Opens the settings of a project with its button in the list: the Settings window's Projects page, with
    /// that project (card A927).
    func openSettings(of project: ProjectSection) throws {
        #expect(work.isListOpen)
        var opened: [SettingsPageID] = []
        work.openSettings = { opened.append($0) }
        #expect(press(root, WorkID.projectSettings(project.id)))
        guard opened == [.projects], work.settingsProject?.projectID == project.id, work.sheet == nil else {
            Issue.record("the Projects page is not open on \(project.name): \(opened), \(String(describing: work.settingsProject))")
            throw CancellationError()
        }
        if settings == nil { settings = try A927Window(source: nil, app: app) }
        settings?.layout()
    }

    /// The Projects page of the Settings window, where the project's settings are.
    var page: NSView {
        get throws { try #require(settings).root }
    }

    /// What the Projects page shows.
    var shown: ProjectsPageContent { ProjectsPageContent(ProjectsSource.of(app)) }

    func screen(_ terminalID: String) -> String {
        app.surface(of: terminalID)?.screenLines().joined(separator: "\n") ?? ""
    }
}

/// Waits until `condition` holds. Fails after 30 seconds and 200 looks, with `what`.
@MainActor
private func eventually(_ what: String, _ condition: @MainActor () -> Bool) async throws {
    try await waitUntil(what, seconds: 30, every: .milliseconds(20), condition)
}

@MainActor
@Test func a16_aProjectByItsFolderAWorkspaceAndATerminalInIt() async throws {
    let rig = try Rig()
    try await rig.start()

    // No workspace yet: the window names the machine (card A921: design
    // 15's rail of machines went with `ShellModel.rail`).
    let hostID = try #require(rig.model.hosts.first?.id)
    #expect(rig.rows.isEmpty && rig.model.title == "Bastion")

    // Add the project by its folder.
    let project = try await rig.addProject()
    #expect(project.name == "repo" && project.isGit && project.rows.isEmpty)

    // A new workspace goes through "Setting up" to ready, and is selected.
    let row = try await rig.newWorkspace(in: project)
    #expect(rig.seen[row.id] == [.settingUp, .ready], "the row was \(String(describing: rig.seen[row.id]))")
    #expect(!row.name.isEmpty && row.name != "New workspace" && row.branch == row.name && row.portBase > 0)
    #expect(rig.work.selectedWorkspaceID == row.id, "a new workspace is the selected one")

    // The list has it. Its dot (design 15's rail, gone with card A920:
    // what its click called) lets go of it, a click in the list selects it
    // again; the dock's list stays open in its tab.
    #expect(rig.rows.map(\.id) == [row.id])
    rig.work.railClick(row.id)
    #expect(rig.work.selectedWorkspaceID == nil && rig.model.title == "Bastion")
    #expect(rig.work.isListOpen && press(rig.root, WorkID.row(row.id)))
    #expect(rig.work.selectedWorkspaceID == row.id && rig.work.isListOpen)
    #expect(find(rig.root, WorkShellID.panel) != nil)
    #expect(rig.rows.first?.status == .ready && rig.rows.first?.name == row.name)

    // The header names the workspace, its project, its branch and its port.
    #expect(rig.model.title == row.name)
    #expect(rig.model.subtitle == "repo · \(row.branch) · port \(row.portBase)")
    #expect(rig.model.headerHostID == hostID)
    #expect(find(rig.root, WorkspaceBarID.text) == nil, "a ready workspace has no bar")

    // New Terminal (design 15's "+", cmd-T) opens a terminal in the
    // workspace: no menu, and the environment of the workspace.
    // CONTRACTS-17.md 3.3 and 4.3 rule 4: the engine's "Setup" terminal of the new workspace is its one tab already.
    let setup = try #require(rig.model.tabs.first { $0.title == "Setup" }?.id, "the tabs are \(rig.model.tabs)")
    #expect(rig.model.tabs.map(\.id) == [setup])
    rig.app.addTab()
    // CONTRACTS-17.md 3.3: the new terminal is the second tab, after Setup, and the one in front.
    try await eventually("the tab of the terminal in the workspace is live") {
        rig.model.tabs.count == 2 && rig.model.tabs[1].id == rig.model.selectedTabID && rig.model.tabs[1].status == .live
    }
    let terminalID = try #require(rig.model.selectedTabID)
    let surface = try #require(rig.app.surface(of: terminalID))
    surface.onInput?(Data("echo port-$PITWALL_PORT-name-$PITWALL_WORKSPACE-end\r".utf8))
    try await eventually("the shell printed the port and the name of the workspace") {
        rig.screen(terminalID).contains("port-\(row.portBase)-name-\(row.name)-end")
    }

    // With no workspace selected, the tab of the workspace is not shown, and
    // a terminal of no workspace is not shown inside the workspace.
    rig.work.railClick(row.id)
    #expect(rig.model.tabs.isEmpty)
    let plain = try await rig.app.newTerminal(onHost: hostID, folder: "/tmp")
    try await eventually("the tab of the plain terminal") { rig.model.tabs.map(\.id) == [plain] }
    rig.work.railClick(row.id)
    // CONTRACTS-17.md 3.3: the workspace's Setup tab is there too, and the terminal of the test is still in front.
    #expect(rig.model.tabs.map(\.id) == [setup, terminalID] && rig.model.selectedTabID == terminalID)

    await rig.stop()
}

@MainActor
@Test func a16_theSettingsOfAProjectGoToPitwallJson() async throws {
    let rig = try Rig()
    try await rig.start()
    let project = try await rig.addProject()
    let file = rig.repo.appendingPathComponent("pitwall.json")

    // A new name alone: the host does not write the file. Card A927: on the Settings window's Projects page,
    // where a row saves when its edit ends (Return).
    try rig.openSettings(of: project)
    #expect(rig.shown.sourceNote == "No pitwall.json yet. Saving makes it.")
    #expect(!rig.shown.isEnabled(.approveSetup), "no setup command, no tick")
    #expect(type(try rig.page, ProjectSettingsID.name, "renamed"))
    try await eventually("the list has the new name") { rig.work.sheet == nil && rig.projects.first?.name == "renamed" }
    #expect(!FileManager.default.fileExists(atPath: file.path), "a rename alone writes no pitwall.json")

    // A new copy list: the file holds it.
    try rig.openSettings(of: try #require(rig.projects.first))
    #expect(type(try rig.page, ProjectSettingsID.copyList, ".env*\nconfig/local.json"))
    try await eventually("the host took it") { rig.shown.value(of: .copyList) == ".env*\nconfig/local.json" }
    let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    #expect(json["copyList"] as? [String] == [".env*", "config/local.json"])
    #expect(json["baseBranch"] as? String == "main")

    // A value that the host refuses: its error shows on its row, and the page keeps the host's value.
    try rig.openSettings(of: try #require(rig.projects.first))
    #expect(type(try rig.page, ProjectSettingsID.baseBranch, "a..b"))
    try await eventually("the error of the host is on its row") { rig.shown.note(of: .baseBranch)?.isEmpty == false }
    #expect(rig.shown.value(of: .baseBranch) == "main")
    rig.work.send(ProjectSettingsAction.cancel)
    #expect(rig.work.sheet == nil && find(rig.root, WorkShellID.sheet) == nil && rig.shown.notes.isEmpty)

    await rig.stop()
}

@MainActor
@Test func a16_aSetupCommandRunsByItselfOnlyAfterTheTick() async throws {
    // The command leaves one file for each workspace that ran it.
    let scratchName = "pw-a16-ran-\(UUID().uuidString.prefix(8).lowercased())"
    let marks = URL(fileURLWithPath: "/private/tmp/\(scratchName)")
    try FileManager.default.createDirectory(at: marks, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: marks) }
    let command = "touch \(marks.path)/ran-$PITWALL_WORKSPACE"
    let rig = try Rig(files: ["pitwall.json": "{\n  \"version\": 1,\n  \"setupCommand\": \"\(command)\"\n}\n"])
    try await rig.start()
    let project = try await rig.addProject()

    // The command came with the repository. The first workspace shows it in
    // its Setup tab and does not run it.
    let first = try await rig.newWorkspace(in: project)
    try await eventually("the Setup tab of the first workspace") { rig.model.tabs.map(\.title) == ["Setup"] }
    let setupTab = try #require(rig.model.tabs.first?.id)
    try await eventually("the command is typed into the Setup tab") { rig.screen(setupTab).contains("ran-$PITWALL_WORKSPACE") }
    try await Task.sleep(for: .milliseconds(500))
    #expect(try FileManager.default.contentsOfDirectory(atPath: marks.path).isEmpty, "the command waits for the Return of the owner")

    // The owner turns "Run it by itself" on: it saves at once (card A927, the Projects page).
    try rig.openSettings(of: project)
    #expect(text(try rig.page, ProjectSettingsID.setupCommand) == command)
    #expect(rig.shown.isEnabled(.approveSetup) && rig.shown.value(of: .approveSetup) == "false", "a command that nobody approved has no tick")
    rig.settings?.layout()
    #expect(try a927Switch(try rig.page, .approveSetup).accessibilityPerformPress())
    try await eventually("the host approved it") { rig.shown.value(of: .approveSetup) == "true" }

    // The next workspace runs it.
    let second = try await rig.newWorkspace(in: project)
    try await eventually("the setup command of the second workspace ran") {
        FileManager.default.fileExists(atPath: marks.appendingPathComponent("ran-\(second.name)").path)
    }
    #expect(!FileManager.default.fileExists(atPath: marks.appendingPathComponent("ran-\(first.name)").path))

    // The settings show the tick now.
    try rig.openSettings(of: project)
    #expect(rig.shown.value(of: .approveSetup) == "true")

    await rig.stop()
}

@MainActor
@Test func a16_aCommandThatFailsShowsItsErrorAndLeavesTheSheetOpen() async throws {
    let rig = try Rig()
    try await rig.start()
    try await rig.addProject()

    // The same folder again. In the list of its parent it is marked, and
    // the button is off.
    try await rig.walkPicker(to: rig.repo)
    let entry = try #require(rig.adding?.picker.entries.first { $0.name == "repo" })
    #expect(entry.isProject)
    #expect(press(rig.root, AddProjectID.folder(entry.folderToken)))
    #expect(!press(rig.root, AddProjectID.confirm), "a folder that is a project cannot be opened again")

    // Inside the folder the sheet cannot know, and the host refuses.
    rig.work.send(AddProjectAction.listFolder(token: entry.folderToken))
    try await eventually("the folder itself is listed") { rig.adding?.picker.crumbs.last == "repo" }
    #expect(press(rig.root, AddProjectID.confirm))
    try await eventually("the error of the host is in the sheet") { rig.adding?.error != nil && rig.adding?.busy == false }
    rig.root.layoutSubtreeIfNeeded()
    let message = try #require(text(rig.root, AddProjectID.error))
    #expect(!message.isEmpty && message == rig.adding?.error)
    #expect(find(rig.root, WorkShellID.sheet) != nil, "the sheet stays open")
    #expect(rig.projects.count == 1)

    // "New project" and back keeps the sheet, and Cancel closes it.
    #expect(press(rig.root, AddProjectID.mode(.create)))
    #expect(rig.adding?.mode == .create)
    #expect(press(rig.root, AddProjectID.cancel))
    #expect(rig.work.sheet == nil && find(rig.root, WorkShellID.sheet) == nil)

    await rig.stop()
}

@MainActor
@Test func a16_aFailedWorkspaceHasABarAndIsDiscardedAfterTheQuestion() async throws {
    let rig = try Rig()
    try await rig.start()
    let project = try await rig.addProject()

    // A shared folder that git tracks: the step SHARED fails.
    try rig.openSettings(of: project)
    #expect(type(try rig.page, ProjectSettingsID.sharedFolders, "README.md"))
    try await eventually("the host took it") { rig.shown.value(of: .sharedFolders) == "README.md" }
    let row = try await rig.newWorkspace(in: project, ends: .failed)
    #expect(row.detail.hasPrefix("Linking shared folders"), "the row says \(row.detail)")
    #expect(rig.rows.first?.status == .failed)

    // The workspace is selected: the bar says what failed (under the list
    // in the dock, card A910).
    rig.root.layoutSubtreeIfNeeded()
    let barText = try #require(text(rig.root, WorkspaceBarID.text))
    #expect(barText.hasPrefix("Failed at linking shared folders"), "the bar says \(barText)")

    // "Try again" runs the steps again. The folder is still tracked.
    // CONTRACTS-17.md 3.3, 4.3 rule 4: the open Setup tab renders the window before the retry's first event; seen starts at failed.
    rig.seen[row.id] = [.failed]
    #expect(press(rig.root, WorkspaceBarID.retry))
    try await eventually("the workspace was set up again and failed again") { rig.seen[row.id] == [.failed, .settingUp, .failed] }

    // "Discard" asks first, inside the window. "Cancel" removes nothing.
    #expect(press(rig.root, WorkspaceBarID.discard))
    #expect(rig.work.sheet == .discard(workspaceID: row.id))
    rig.root.layoutSubtreeIfNeeded()
    #expect(text(rig.root, WorkShellID.discardText) == "Discard this workspace? Files that were made in it are removed.")
    #expect(press(rig.root, WorkShellID.discardCancel))
    #expect(rig.work.sheet == nil && rig.rows.map(\.id) == [row.id])

    // The same from the row of the list, and this time "Discard".
    #expect(press(rig.root, WorkID.discard(row.id)))
    #expect(press(rig.root, WorkShellID.discardConfirm))
    #expect(rig.work.sheet == nil)
    try await eventually("the workspace is gone") { rig.rows.isEmpty }
    #expect(find(rig.root, WorkspaceBarID.text) == nil, "no workspace, no bar")
    #expect(rig.model.title == "Bastion" && rig.model.hosts.map(\.name) == ["This Mac"], "the window names the machine again")

    // A command with no sheet tells its error as a notice: this workspace
    // does not exist any more.
    rig.work.send(WorkspaceListAction.retry(workspaceID: row.id))
    try await eventually("the notice of the retry") { rig.app.lastNotice?.contains("did not try the workspace again") == true }

    await rig.stop()
}

/// Card A949: the organization's settings are the Settings window's Account page.
@MainActor
@Test func a16_aNewLoginOpensItsTerminalInTheWindowFromTheAccountPage() async throws {
    let rig = try Rig()
    try await rig.start()
    let organization = try #require(rig.work.sections.first)
    var brought = 0
    rig.app.bringAppForward = { _ in brought += 1 }

    // The heading's button: the Settings window at Account, with this organization, and no sheet.
    #expect(rig.work.isListOpen)
    var opened: [SettingsPageID] = []
    rig.work.openSettings = { opened.append($0) }
    #expect(press(rig.root, WorkID.organizationSettings(organization.id)))
    let ref = try #require(rig.work.settingsOrganization)
    #expect(opened == [.account] && ref.organizationID == organization.id && rig.work.sheet == nil)
    let page = try A949Window(source: nil, app: rig.app)
    defer { page.finish() }
    #expect(text(try page.root, OrganizationSettingsID.name) == organization.name)

    // A new name: saved by the host when its edit ends, and the list shows it.
    try a949Enter(page, OrganizationSettingsID.name, "Studio")
    try await eventually("the organization has its new name") { rig.work.sections.first?.name == "Studio" }

    // "New login": the host opens the terminal "GitHub login". Its tab is selected and in front, the window comes
    // in front of Settings, and nothing is over the terminal (the dock's list stays in its own tab).
    page.layout()
    #expect(type(try page.root, OrganizationSettingsID.newLoginName, "work"))
    page.layout()
    #expect(press(try page.root, OrganizationSettingsID.newLogin))
    try await eventually("the tab of the login is selected") {
        rig.model.tabs.map(\.title) == ["GitHub login"] && rig.model.selectedTabID == rig.model.tabs[0].id
    }
    // Card A949c: with no workspace selected, the host's event of the new terminal alone selects its tab, and the
    // answer of "New login" (which brings the window in front) comes in a later turn of the main thread.
    try await eventually("the answer of New login brought the window in front") { brought == 1 }
    #expect(rig.model.tabs.map(\.title) == ["GitHub login"] && rig.model.selectedTabID == rig.model.tabs[0].id)
    let login = "term:\(rig.model.tabs[0].id)"
    #expect(rig.dock.dockView.model.group(holding: login)?.active == login)
    #expect(find(rig.root, WorkShellID.sheet) == nil && brought == 1)
    #expect(rig.work.settingsOrganization == ref, "the page goes on showing the organization")

    // The same name again: the error of the host shows on the row of "New login".
    page.layout()
    #expect(type(try page.root, OrganizationSettingsID.newLoginName, "work"))
    page.layout()
    #expect(press(try page.root, OrganizationSettingsID.newLogin))
    try await eventually("the error of the host is on its row") { rig.work.organizationNotes(of: ref)[OrganizationSettingsID.newLogin]?.isEmpty == false }
    #expect(rig.work.sheet == nil)

    await rig.stop()
}

@MainActor
@Test func a16_theOptionsOfATryOpenAProjectAndAWorkspaceWithATerminal() async throws {
    let rig = try Rig()
    try await rig.app.start()
    // As `--open-project <folder> --new-workspace` does it, with the path
    // through the link `/tmp`.
    try await rig.app.openProject(atPath: "/tmp/\(rig.scratch.lastPathComponent)/repo", newWorkspace: true)
    let row = try #require(rig.rows.first)
    #expect(rig.projects.map(\.name) == ["repo"] && row.status == .ready)
    #expect(rig.model.title == row.name && rig.work.selectedWorkspaceID == row.id)
    // CONTRACTS-17.md 3.3 and 4.3 rule 4: the workspace's Setup tab first, then the terminal of the try, in front.
    try await eventually("the Setup terminal and the terminal of the workspace have their tabs") {
        rig.model.tabs.count == 2 && rig.model.tabs[0].title == "Setup" && rig.model.selectedTabID == rig.model.tabs[1].id
    }

    // A folder that does not exist: the error names it.
    await #expect(throws: AppError.self) {
        try await rig.app.openProject(atPath: rig.scratch.appendingPathComponent("nothing").path, newWorkspace: false)
    }
    await rig.stop()
}
