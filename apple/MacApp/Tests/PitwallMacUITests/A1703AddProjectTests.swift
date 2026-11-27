import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A1703 (CONTRACTS-17.md 3.4 and 4.2): "Add a project" with the machine
// as a field, the login chosen by itself, "Log in to GitHub on <machine>"
// when none works, the steps of a clone as they come, and "Create first
// workspace" after the add. The steps are built against fixture data of
// `PWCommandSteps` (E1703 sends them) and the login "GitHub on this machine".

// MARK: - Samples

private let a1703Now = Date(timeIntervalSince1970: 1_794_493_380)
private let a1703Home = HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#89D185")
private let a1703Air = HostChip(id: "air", name: "MacBook Air", shortName: "Air", colorHex: "#7AA2F7")
private let a1703Off = HostChip(id: "off", name: "Work Mac", shortName: "Work", colorHex: "#E0AF68")
private let a1703MachineLogin = "00000000-0000-4000-8000-00000000c1a0"
private let a1703Request = AddProjectRequest.clone(gitLoginID: a1703MachineLogin, repo: "acme/site", organizationID: "o1")

private func a1703Step(_ id: String, _ state: PWStartStepState, _ detail: String = "", ms: UInt64? = nil) -> PWCommandStep {
    var step = PWCommandStep()
    step.id = id
    step.state = state
    step.detail = detail
    if let ms { step.durationMs = ms }
    return step
}

private func a1703Steps(_ commandID: String, _ steps: [PWCommandStep], done: Bool = false) -> PWCommandSteps {
    var all = PWCommandSteps()
    all.commandID = commandID
    all.steps = steps
    all.done = done
    return all
}

private func a1703Login(_ id: String, _ name: String, account: String) -> PWGitLogin {
    var login = makeLogin(id, name, account: account)
    login.state = account.isEmpty ? .loggedOut : .loggedIn
    return login
}

private func a1703Repo(_ name: String, description: String = "", isPrivate: Bool = false, project: Bool = false) -> PWRepo {
    var repo = PWRepo()
    repo.nameWithOwner = name
    repo.description_p = description
    repo.private = isPrivate
    repo.isProject = project
    return repo
}

/// Home Mac's work: Personal (its login, the machine's own) and Work (a login that is logged out).
private func a1703HomeWork(machineLoggedIn: Bool = true) -> WorkState {
    var work = WorkState()
    work.organizations = [makeOrganization("o1", "Personal", login: a1703MachineLogin), makeOrganization("o2", "Work", login: "l-work")]
    work.gitLogins = [
        a1703Login(a1703MachineLogin, "GitHub on this machine", account: machineLoggedIn ? "marc-dev" : ""), a1703Login("l-work", "Work", account: ""),
    ]
    return work
}

/// A sheet model on Home Mac as the controller fills it, in `mode`.
private func a1703Model(_ mode: AddProjectMode = .clone) -> AddProjectModel {
    let work = a1703HomeWork()
    var model = AddProjectModel()
    model.mode = mode
    model.machines = [a1703Home, a1703Air]
    model.machineID = "home"
    model.organizations = work.organizations
    model.organizationID = "o1"
    model.logins = work.gitLogins
    model.loginID = a1703MachineLogin
    model.repos = [a1703Repo("acme/site", description: "The site", isPrivate: true), a1703Repo("acme/app", project: true)]
    model.selectedRepo = "acme/site"
    return model
}

/// A clone that runs since 12.8 s, its `clone` step since 12.4 s.
private func a1703Running() -> AddProjectClone {
    var clone = AddProjectClone(request: a1703Request, repo: "acme/site", startedAt: a1703Now.addingTimeInterval(-12.8), known: [])
    clone.take(
        a1703Steps("c-1", [a1703Step("check", .done, ms: 412), a1703Step("clone", .running, "Receiving objects:  42% (1204/2866)"), a1703Step("open", .pending)]),
        now: a1703Now.addingTimeInterval(-12.4))
    return clone
}

/// The label under `root` that shows `text`.
@MainActor
private func a1703TextField(in root: NSView, showing text: String) -> NSTextField? {
    if let field = root as? NSTextField, field.stringValue == text { return field }
    for child in root.subviews {
        if let hit = a1703TextField(in: child, showing: text) { return hit }
    }
    return nil
}

@MainActor
private func a1703Sheet(_ model: AddProjectModel) -> (AddProjectSheet, NSWindow) {
    let sheet = AddProjectSheet(model: model)
    sheet.now = { a1703Now }
    let window = host(sheet, size: AddProjectSheet.size)
    sheet.layoutSubtreeIfNeeded()
    return (sheet, window)
}

// MARK: - The steps of a clone (3.4)

@Test func a1703_theStepsOfACloneBeforeTheHostSendsAny() {
    let clone = AddProjectClone(request: a1703Request, repo: "acme/site", startedAt: a1703Now, known: [])
    // At the click: the first step runs since the click, the others wait (3.2's names).
    #expect(clone.lines.map(\.name) == ["Checking the folder and the login", "Cloning acme/site", "Opening the project"])
    #expect(clone.lines.map(\.state) == [.running, .pending, .pending])
    #expect(clone.lines[0].since == a1703Now && clone.lines[1].since == nil)
    #expect(clone.isRunning && AddProjectClone.name(of: "other", repo: "x/y") == "other")
}

@Test func a1703_theStepsAsTheHostSendsThem() {
    let clone = a1703Running()
    #expect(clone.commandID == "c-1", "the steps name their command")
    let lines = clone.lines
    #expect(lines.map(\.state) == [.done, .running, .pending])
    #expect(lines[0].durationMs == 412 && lines[0].detail.isEmpty, "a step that ended has its time, no detail")
    #expect(lines[1].detail == "Receiving objects:  42% (1204/2866)", "the step that runs has git's progress line")
    // A step counts from when this Mac saw it run; one that ended before that never counted.
    #expect(clone.began["check"] == nil && lines[1].since == a1703Now.addingTimeInterval(-12.4))
    #expect(lines[2].detail.isEmpty && lines[2].since == nil)
    // The first step counts from the click, as it did before the host's steps came.
    var first = AddProjectClone(request: a1703Request, repo: "acme/site", startedAt: a1703Now, known: [])
    first.take(a1703Steps("c-2", [a1703Step("check", .running), a1703Step("clone", .pending)]), now: a1703Now.addingTimeInterval(0.2))
    #expect(first.began["check"] == a1703Now && first.lines[0].since == a1703Now)
}

@Test func a1703_aFailedStepHoldsItsCauseAndTheStepsAfterItWait() {
    var clone = a1703Running()
    let cause = "gh repo clone failed with status 128: fatal: repository 'acme/site' not found"
    clone.take(a1703Steps("c-1", [a1703Step("check", .done, ms: 412), a1703Step("clone", .failed, cause, ms: 3_120), a1703Step("open", .pending)], done: true), now: a1703Now)
    clone.failure = cause
    clone.ended = true
    #expect(clone.lines.map(\.state) == [.done, .failed, .pending])
    #expect(clone.lines[1].detail == cause && clone.lines[1].durationMs == 3_120)
    #expect(clone.lines.allSatisfy { $0.since == nil }, "nothing counts once the command answered")

    // A host that sent no step: the error fails the step that ran.
    var bare = AddProjectClone(request: a1703Request, repo: "acme/site", startedAt: a1703Now, known: [])
    bare.failure = "the folder exists"
    bare.ended = true
    #expect(bare.lines.map(\.state) == [.failed, .pending, .pending] && bare.lines[0].detail == "the folder exists")

    // A clone that worked: every step is done, even before the host's last event.
    var worked = a1703Running()
    worked.ended = true
    #expect(worked.lines.map(\.state) == [.done, .done, .done] && worked.lines.allSatisfy { $0.detail.isEmpty })
}

@Test func a1703_theStepsOfTheCloneAmongTheHostsSteps() {
    let old = a1703Steps("old", [a1703Step("clone", .done)])
    var clone = AddProjectClone(request: a1703Request, repo: "acme/site", startedAt: a1703Now, known: ["old"])
    #expect(clone.match(["old": old]) == nil, "the steps of an older command are not this clone's")
    let mine = a1703Steps("new", [a1703Step("check", .running), a1703Step("clone", .pending)])
    #expect(clone.match(["old": old, "new": mine]) == mine)
    let other = a1703Steps("other", [a1703Step("clone", .running)])
    #expect(clone.match(["new": mine, "other": other]) == nil, "two new clones: the sheet cannot tell, it waits for the result")
    clone.commandID = "other"
    #expect(clone.match(["new": mine, "other": other]) == other, "once the ID is known, it decides")
}

// MARK: - The login chosen by itself (4.2 rule 2)

@Test func a1703_theLoginIsChosenByItself() {
    let work = a1703HomeWork()
    // The organization's login when it works.
    #expect(AddProjectModel.chosenLogin(organizationID: "o1", organizations: work.organizations, logins: work.gitLogins) == a1703MachineLogin)
    // Its own does not work: the first login of the machine that works.
    #expect(AddProjectModel.chosenLogin(organizationID: "o2", organizations: work.organizations, logins: work.gitLogins) == a1703MachineLogin)
    // None works: none.
    let out = a1703HomeWork(machineLoggedIn: false)
    #expect(AddProjectModel.chosenLogin(organizationID: "o1", organizations: out.organizations, logins: out.gitLogins).isEmpty)
    #expect(WorkController.newLoginName(taken: ["github", "GitHub 2"]) == "GitHub 3" && WorkController.newLoginName(taken: []) == "GitHub")
}

// MARK: - The sheet

@MainActor @Test func a1703_aCloneShowsItsStepsInPlaceOfTheButton() throws {
    var model = a1703Model()
    model.busy = true
    model.clone = a1703Running()
    let (sheet, window) = a1703Sheet(model)
    defer { window.close() }
    var actions: [AddProjectAction] = []
    sheet.onAction = { actions.append($0) }

    // The three steps, each with its mark, its name and its time; the detail under the step that runs.
    #expect(isShown(sheet, AddProjectID.steps) && text(sheet, AddProjectID.stepsTitle) == "acme/site")
    let check = try #require(find(sheet, AddProjectID.step("check")) as? StepRow)
    let cloning = try #require(find(sheet, AddProjectID.step("clone")) as? StepRow)
    let open = try #require(find(sheet, AddProjectID.step("open")) as? StepRow)
    #expect(check.timeField?.stringValue == "0.4 s" && cloning.timeField?.stringValue == "12 s" && open.timeField == nil)
    #expect(labels(cloning).contains("Receiving objects:  42% (1204/2866)"))
    #expect(check.subviews.compactMap { $0 as? NSImageView }.first?.accessibilityLabel() == "Checking the folder and the login: Passed")
    #expect(cloning.subviews.compactMap { $0 as? NSImageView }.first?.accessibilityLabel() == "Cloning acme/site: Running")
    #expect(open.subviews.first?.accessibilityLabel() == "Opening the project: Waiting")
    #expect(cloning.accessibilityLabel() == "Cloning acme/site, running, Receiving objects:  42% (1204/2866), 12 s")
    // The time is in digits of one width, from the dialog's face.
    let font = try #require(cloning.timeField?.font)
    let features = font.fontDescriptor.object(forKey: .featureSettings) as? [[NSFontDescriptor.FeatureKey: Int]]
    #expect(features?.contains { $0[.selectorIdentifier] == kMonospacedNumbersSelector } == true)

    // No grey button: "Close" alone, and the form waits.
    #expect(!isShown(sheet, AddProjectID.confirm) && !isShown(sheet, AddProjectID.tryAgain))
    #expect(text(sheet, AddProjectID.cancel) == "Close" && isShown(sheet, AddProjectID.cancel))
    #expect(findAll(sheet, prefix: "add.repo.").isEmpty && !isShown(sheet, AddProjectID.login))
    #expect(text(sheet, AddProjectID.stepsNote) == "Closing this does not stop the clone on Home Mac.")
    #expect(!press(sheet, AddProjectID.mode(.open)) && !press(sheet, AddProjectID.organization))
    #expect(sheet.dialogHeight < AddProjectSheet.size.height, "as high as its steps")

    // The time of the step that runs counts.
    var later = a1703Now.addingTimeInterval(5)
    sheet.now = { later }
    #expect(cloning.timeField?.stringValue == "17 s")
    later = later.addingTimeInterval(60)
    let list = try #require(find(sheet, AddProjectID.steps) as? StepListView)
    list.tick()
    #expect(cloning.timeField?.stringValue == "77 s" && check.timeField?.stringValue == "0.4 s")
    #expect(press(sheet, AddProjectID.cancel) && actions == [.cancel])
    try Snapshotter.png(of: sheet, size: NSSize(width: AddProjectSheet.size.width, height: sheet.dialogHeight)).write(
        to: shotsDir.appendingPathComponent("a1703-sheet-cloning.png"))
}

@MainActor @Test func a1703_aFailedCloneShowsItsCauseInRedAndTryAgain() throws {
    var model = a1703Model()
    var clone = a1703Running()
    let cause = "gh repo clone failed with status 128: fatal: unable to access 'https://github.com/acme/site.git/': Could not resolve host: github.com"
    clone.take(a1703Steps("c-1", [a1703Step("check", .done, ms: 412), a1703Step("clone", .failed, cause, ms: 3_120), a1703Step("open", .pending)], done: true), now: a1703Now)
    clone.failure = cause
    clone.ended = true
    model.clone = clone
    let (sheet, window) = a1703Sheet(model)
    defer { window.close() }
    var actions: [AddProjectAction] = []
    sheet.onAction = { actions.append($0) }

    let failed = try #require(find(sheet, AddProjectID.step("clone")))
    let causeField = try #require(a1703TextField(in: failed, showing: cause))
    #expect(causeField.textColor == Theme.Color.del, "the cause is red")
    #expect(causeField.frame.minY >= Theme.Dialog.textLine && causeField.maximumNumberOfLines == 0, "under its step's name, wrapped")
    #expect(cutLabels(sheet).isEmpty, "no text is cut: \(cutLabels(sheet))")
    #expect(!isShown(sheet, AddProjectID.error), "the cause is not said twice")
    #expect(text(sheet, AddProjectID.tryAgain) == "Try again" && isOn(sheet, AddProjectID.tryAgain) && !isShown(sheet, AddProjectID.confirm))
    #expect(text(sheet, AddProjectID.cancel) == "Cancel" && !isShown(sheet, AddProjectID.stepsNote))
    #expect(press(sheet, AddProjectID.tryAgain) && actions == [.confirm(a1703Request)], "the same clone again")
}

@MainActor @Test func a1703_openAndNewProjectKeepTheirSingleAnswer() throws {
    var model = a1703Model(.create)
    model.newName = "my-app"
    model.busy = true
    let (sheet, window) = a1703Sheet(model)
    defer { window.close() }
    #expect(text(sheet, AddProjectID.confirm) == "Working…" && !isOn(sheet, AddProjectID.confirm), "Working… on the button")
    #expect(!isShown(sheet, AddProjectID.steps))
    model.mode = .open
    var list = PWFolderList()
    list.folderToken = "here"
    model.picker.show(list)
    sheet.model = model
    sheet.layoutSubtreeIfNeeded()
    #expect(text(sheet, AddProjectID.confirm) == "Working…" && !isShown(sheet, AddProjectID.steps))
    model.busy = false
    sheet.model = model
    #expect(text(sheet, AddProjectID.confirm) == "Open" && isOn(sheet, AddProjectID.confirm))
    #expect(sheet.dialogHeight == AddProjectSheet.size.height, "the ways keep the whole sheet")
}

@MainActor @Test func a1703_noLoginShowsLogInToGitHubOnTheMachine() throws {
    var model = a1703Model()
    model.logins = a1703HomeWork(machineLoggedIn: false).gitLogins
    model.loginID = ""
    model.repos = []
    let (sheet, window) = a1703Sheet(model)
    defer { window.close() }
    var actions: [AddProjectAction] = []
    sheet.onAction = { actions.append($0) }

    // The list's place says what to do, with a button; no "No login", no list, no button that cannot be pressed.
    #expect(text(sheet, AddProjectID.noLogin) == "Log in to GitHub on Home Mac" && isShown(sheet, AddProjectID.noLogin))
    #expect(text(sheet, AddProjectID.noLoginText) == AddProjectText.logInText("Home Mac"))
    #expect(!isShown(sheet, AddProjectID.login) && !isShown(sheet, AddProjectID.repoFilter) && !isShown(sheet, AddProjectID.confirm))
    #expect(!labels(sheet).contains("No login"))
    #expect(text(sheet, AddProjectID.logIn) == "Log in" && press(sheet, AddProjectID.logIn) && actions == [.logIn])

    model.loggingIn = true
    sheet.model = model
    #expect(text(sheet, AddProjectID.logIn) == "Opening…" && !isOn(sheet, AddProjectID.logIn))
}

@MainActor @Test func a1703_afterTheAddCreateFirstWorkspaceAndDone() throws {
    var model = a1703Model(.create)
    model.newName = "my-app"
    model.added = AddedProject(projectID: "p-new", name: "my-app")
    let (sheet, window) = a1703Sheet(model)
    defer { window.close() }
    var actions: [AddProjectAction] = []
    sheet.onAction = { actions.append($0) }

    #expect(text(sheet, AddProjectID.added) == "Added my-app to Personal on Home Mac." && isShown(sheet, AddProjectID.added))
    #expect(text(sheet, AddProjectID.createWorkspace) == "Create first workspace" && isOn(sheet, AddProjectID.createWorkspace))
    #expect(text(sheet, AddProjectID.done) == "Done" && !isShown(sheet, AddProjectID.cancel) && !isShown(sheet, AddProjectID.confirm))
    // The main button is the one at the right edge.
    let create = topFrame(try #require(find(sheet, AddProjectID.createWorkspace)), in: sheet)
    let done = topFrame(try #require(find(sheet, AddProjectID.done)), in: sheet)
    #expect(create.maxX == sheet.bounds.width - Theme.Dialog.inset && done.maxX < create.minX)
    #expect(press(sheet, AddProjectID.createWorkspace) && press(sheet, AddProjectID.done) && actions == [.createWorkspace, .cancel])

    model.added?.creatingWorkspace = true
    sheet.model = model
    #expect(text(sheet, AddProjectID.createWorkspace) == "Creating…" && !isOn(sheet, AddProjectID.createWorkspace))

    // After a clone: its steps stay, all done, and the line says what was added.
    model = a1703Model()
    var clone = a1703Running()
    clone.ended = true
    model.clone = clone
    model.added = AddedProject(projectID: "p-site", name: "site")
    sheet.model = model
    sheet.layoutSubtreeIfNeeded()
    #expect(text(sheet, AddProjectID.stepsNote) == "Added site to Personal on Home Mac.")
    #expect(isShown(sheet, AddProjectID.createWorkspace) && isShown(sheet, AddProjectID.done) && !isShown(sheet, AddProjectID.tryAgain))
}

@MainActor @Test func a1703_theMachineFieldAtTheTop() throws {
    let (sheet, window) = a1703Sheet(a1703Model())
    defer { window.close() }
    var actions: [AddProjectAction] = []
    sheet.onAction = { actions.append($0) }
    let field = try #require(find(sheet, AddProjectID.machine) as? NSPopUpButton)
    #expect(field.accessibilityValue() as? String == "On Home Mac" && field.isEnabled)
    #expect(topFrame(field, in: sheet).minY < topFrame(try #require(find(sheet, AddProjectID.organization)), in: sheet).minY, "at the top")
    #expect(choiceItems(menuOf(sheet, AddProjectID.machine)).map(\.id) == ["home", "air"])
    #expect(pickItem(menuOf(sheet, AddProjectID.machine), "air") && actions == [.setMachine("air")])

    // One machine: the field only says which.
    var one = a1703Model()
    one.machines = [a1703Home]
    sheet.model = one
    #expect(!field.isEnabled && field.accessibilityValue() as? String == "On Home Mac")
}

// MARK: - The controller

/// A `WorkController` on hosts that the test gives, joined to a host in memory that answers each command as the test
/// says. The steps of the host's commands are the test's (`steps`), as `HostState.commandSteps` holds them.
@MainActor
private final class A1703Rig {
    var hosts: [WorkHost] {
        didSet { work.render() }
    }
    let work = WorkController(shell: DockWorkShell())
    var connected: Set<String>
    var steps: [String: PWCommandSteps] = [:]
    var terminals: [String] = []
    private var connection: Connection?

    init(hosts: [WorkHost]) {
        self.hosts = hosts
        connected = Set(hosts.map(\.chip.id))
        work.hosts = { [weak self] in self?.hosts ?? [] }
        work.changed = { [weak work] in work?.render() }
        work.isConnected = { [weak self] in self?.connected.contains($0) ?? false }
        work.commandSteps = { [weak self] _ in self?.steps ?? [:] }
        work.showTerminal = { [weak self] in self?.terminals.append($0) }
        work.now = { a1703Now }
    }

    /// Home Mac with `a1703HomeWork`, the MacBook Air with its own Personal and login, and a Work Mac that is not
    /// connected.
    convenience init(machineLoggedIn: Bool = true) {
        var air = WorkState()
        air.organizations = [makeOrganization("o1", "Personal", login: "l-air")]
        air.gitLogins = [a1703Login("l-air", "GitHub on this machine", account: "marc-air")]
        self.init(hosts: [
            WorkHost(chip: a1703Home, work: a1703HomeWork(machineLoggedIn: machineLoggedIn)), WorkHost(chip: a1703Air, work: air),
            WorkHost(chip: a1703Off, work: WorkState()),
        ])
        connected = ["home", "air"]
    }

    var adding: AddProjectModel? {
        if case .addProject(let model) = work.sheet { return model }
        return nil
    }

    /// Opens the sheet as the list's "Add a project" does, on Home Mac.
    func openSheet() {
        work.selectHost("home")
        work.send(WorkspaceListAction.addProject)
    }

    func connect(_ answer: @escaping @Sendable (PWCommand) -> PWCommandResult.OneOf_Result?) async throws -> A927Host {
        let host = A927Host()
        await host.set(answer: answer)
        let connection = Connection(
            dialer: A1703Dialer(host: host), credentials: Credentials(deviceID: "device", token: "token", build: "test"),
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0]))
        let ready = A927Flag()
        let reader = Task { @MainActor in
            for await event in connection.events {
                if case .state(.ready) = event { ready.on = true }
            }
        }
        await connection.start()
        try await waitUntil("the connection is ready", seconds: 30) { ready.on }
        reader.cancel()
        self.connection = connection
        work.connection = { _ in connection }
        return host
    }

    func stop() async {
        await connection?.stop()
    }

    static func commands(_ host: A927Host) async -> [PWCommand.OneOf_Body] {
        await host.commands.compactMap(\.body)
    }
}

private struct A1703Dialer: TransportDialer {
    let host: A927Host

    func dial() async throws -> any Transport {
        A1703Transport(host: host, link: await host.accept())
    }
}

private struct A1703Transport: Transport {
    let host: A927Host
    let link: Int

    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// The `command_id` of the last clone that the host got.
private final class A1703Box: @unchecked Sendable {
    private let lock = NSLock()
    private var id = ""
    var cloneID: String {
        get { lock.withLock { id } }
        set { lock.withLock { id = newValue } }
    }
}

/// What the host in memory answers: the repositories of a login, a project for a clone or a new project, a workspace,
/// a login with its terminal, an organization back.
private func a1703Answer(box: A1703Box, cloneFails: String? = nil) -> @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? {
    { command in
        switch command.body {
        case .listRepos(let list)?:
            var repos = PWRepoList()
            repos.repos = [a1703Repo("\(list.gitLoginID)/site"), a1703Repo("\(list.gitLoginID)/app")]
            return .repos(repos)
        case .cloneProject(let clone)?:
            box.cloneID = command.commandID
            if let cloneFails {
                var error = PWError()
                error.message = cloneFails
                return .error(error)
            }
            var project = PWProject()
            project.projectID = "p-\(clone.repo)"
            project.name = String(clone.repo.split(separator: "/").last ?? "")
            return .project(project)
        case .createProject(let create)?:
            var project = PWProject()
            project.projectID = "p-\(create.name)"
            project.name = create.name
            return .project(project)
        case .createWorkspace(let create)?:
            var workspace = PWWorkspace()
            workspace.workspaceID = "w-\(create.projectID)"
            workspace.projectID = create.projectID
            return .workspace(workspace)
        case .createGitLogin(let create)?:
            var login = PWGitLogin()
            login.gitLoginID = "l-new"
            login.name = create.name
            login.state = .loggedOut
            login.terminalID = "term-login"
            return .gitLogin(login)
        case .updateOrganization(let update)?:
            return .organization(update.organization)
        default:
            return nil
        }
    }
}

@MainActor @Test func a1703_theSheetOpensOnTheChipsMachineWithItsLoginAndItsRepositories() async throws {
    let rig = A1703Rig()
    let host = try await rig.connect(a1703Answer(box: A1703Box()))
    rig.openSheet()
    let model = try #require(rig.adding)
    // The connected machines, the chip's first chosen; the login chosen by itself.
    #expect(model.machines.map(\.id) == ["home", "air"] && model.machineID == "home")
    #expect(model.loginID == a1703MachineLogin && !model.loginPicked)
    // The repositories load at once, before "Clone from GitHub" is clicked.
    try await waitUntil("the repositories came", seconds: 30) { rig.adding?.repos.count == 2 }
    #expect(rig.adding?.repos.map(\.nameWithOwner) == ["\(a1703MachineLogin)/site", "\(a1703MachineLogin)/app"])

    // Another machine: its organizations, its login, its repositories and its home folder.
    rig.work.send(AddProjectAction.setMachine("air"))
    #expect(rig.adding?.machineID == "air" && rig.adding?.loginID == "l-air" && rig.adding?.organizationID == "o1")
    #expect(rig.adding?.repos.isEmpty == true && rig.adding?.picker.folderToken.isEmpty == true)
    try await waitUntil("the Air's repositories came", seconds: 30) { rig.adding?.repos.first?.nameWithOwner == "l-air/site" }
    let lists = await A1703Rig.commands(host).compactMap { if case .listRepos(let list) = $0 { list.gitLoginID } else { nil } }
    #expect(lists == [a1703MachineLogin, "l-air"])
    // A machine that is not connected is no choice.
    #expect(rig.adding?.machines.contains { $0.id == "off" } == false)
    rig.work.send(AddProjectAction.setMachine("off"))
    #expect(rig.adding?.machineID == "air")
    await rig.stop()
}

@MainActor @Test func a1703_theOrganizationsLoginFollowsAndTheOwnersPickStays() async throws {
    let rig = A1703Rig()
    _ = try await rig.connect(a1703Answer(box: A1703Box()))
    rig.openSheet()
    // Work's own login does not work: the first that works.
    rig.work.send(AddProjectAction.setOrganization("o2"))
    #expect(rig.adding?.loginID == a1703MachineLogin)
    // The owner picks "No GitHub repository" for a new project: no login is chosen for him after that.
    rig.work.send(AddProjectAction.setMode(.create))
    rig.work.send(AddProjectAction.setLogin(""))
    rig.work.send(AddProjectAction.setOrganization("o1"))
    rig.work.render()
    #expect(rig.adding?.loginID == "" && rig.adding?.loginPicked == true)
    await rig.stop()
}

@MainActor @Test func a1703_aCloneShowsItsStepsThenCreateFirstWorkspaceOpensIt() async throws {
    let rig = A1703Rig()
    let box = A1703Box()
    let host = try await rig.connect(a1703Answer(box: box))
    rig.openSheet()
    try await waitUntil("the repositories came", seconds: 30) { rig.adding?.repos.count == 2 }
    rig.work.send(AddProjectAction.setMode(.clone))
    rig.work.send(AddProjectAction.selectRepo("\(a1703MachineLogin)/site"))
    let request = try #require(rig.adding?.request)
    // The steps of an older command are there already: they are not the clone's. The clone's are there once the
    // host has it, before its result comes (3.2: the last event comes before the result).
    let older = a1703Steps("older", [a1703Step("clone", .done)], done: true)
    rig.work.commandSteps = { _ in
        let cloneID = box.cloneID
        guard !cloneID.isEmpty else { return ["older": older] }
        let steps = [a1703Step("check", .done, ms: 300), a1703Step("clone", .done, ms: 9_000), a1703Step("open", .done, ms: 100)]
        return ["older": older, cloneID: a1703Steps(cloneID, steps, done: true)]
    }

    rig.work.send(AddProjectAction.confirm(request))
    let running = try #require(rig.adding?.clone)
    #expect(running.isRunning && running.known == ["older"] && rig.adding?.busy == true)
    #expect(running.lines.map(\.state) == [.running, .pending, .pending], "the steps show at the click")
    // The host's steps: the clone's are found by the command that the result names.
    try await waitUntil("the clone answered", seconds: 30) { rig.adding?.added != nil }
    let cloneID = box.cloneID
    let model = try #require(rig.adding)
    #expect(model.clone?.commandID == cloneID && model.clone?.ended == true && model.clone?.failure == nil)
    #expect(model.clone?.lines.map(\.durationMs) == [300, 9_000, 100])
    #expect(model.added == AddedProject(projectID: "p-\(a1703MachineLogin)/site", name: "site") && model.busy == false)

    // "Create first workspace": as the "+" of the project, then the sheet closes on the new workspace.
    rig.work.send(AddProjectAction.createWorkspace)
    try await waitUntil("the sheet closed", seconds: 30) { rig.work.sheet == nil }
    #expect(rig.work.selectedWorkspaceID == "w-p-\(a1703MachineLogin)/site")
    let made = await A1703Rig.commands(host).compactMap { if case .createWorkspace(let create) = $0 { create.projectID } else { nil } }
    #expect(made == ["p-\(a1703MachineLogin)/site"])
    await rig.stop()
}

@MainActor @Test func a1703_aFailedCloneKeepsTheSheetWithTryAgain() async throws {
    let rig = A1703Rig()
    let box = A1703Box()
    let cause = "gh repo clone failed with status 1: repository not found"
    _ = try await rig.connect(a1703Answer(box: box, cloneFails: cause))
    rig.openSheet()
    try await waitUntil("the repositories came", seconds: 30) { rig.adding?.repos.count == 2 }
    rig.work.send(AddProjectAction.setMode(.clone))
    rig.work.send(AddProjectAction.selectRepo("\(a1703MachineLogin)/site"))
    let request = try #require(rig.adding?.request)
    rig.work.send(AddProjectAction.confirm(request))
    try await waitUntil("the clone failed", seconds: 30) { rig.adding?.clone?.ended == true }
    let model = try #require(rig.adding)
    // No steps came from this host: the cause is on the step that ran, and not said twice.
    #expect(model.clone?.failure == cause && model.clone?.lines.first?.detail == cause && model.error == nil && model.added == nil)
    #expect(rig.work.sheet != nil)
    // A way brings the form back, with the repository still chosen.
    rig.work.send(AddProjectAction.setMode(.clone))
    #expect(rig.adding?.clone == nil && rig.adding?.request == request)
    await rig.stop()
}

@MainActor @Test func a1703_aNewProjectEndsWithCreateFirstWorkspaceAndOpenClosesAsBefore() async throws {
    let rig = A1703Rig()
    _ = try await rig.connect(a1703Answer(box: A1703Box()))
    rig.openSheet()
    rig.work.send(AddProjectAction.setMode(.create))
    rig.work.send(AddProjectAction.setNewName("my-app"))
    let request = try #require(rig.adding?.request)
    rig.work.send(AddProjectAction.confirm(request))
    #expect(rig.adding?.busy == true && rig.adding?.clone == nil, "one answer, no steps")
    try await waitUntil("the project was added", seconds: 30) { rig.adding?.added != nil }
    #expect(rig.adding?.added?.name == "my-app")
    rig.work.send(AddProjectAction.cancel)
    #expect(rig.work.sheet == nil)
    await rig.stop()
}

@MainActor @Test func a1703_logInOpensTheLoginTerminalAndTheSheetComesBackOnceItWorks() async throws {
    let rig = A1703Rig(machineLoggedIn: false)
    let host = try await rig.connect(a1703Answer(box: A1703Box()))
    rig.openSheet()
    rig.work.send(AddProjectAction.setMode(.clone))
    #expect(rig.adding?.anyLoginWorks == false && rig.adding?.loginID == "")

    rig.work.send(AddProjectAction.logIn)
    #expect(rig.adding?.loggingIn == true)
    // The host makes the login "GitHub" and its terminal; the sheet steps aside for it.
    try await waitUntil("the terminal of the login is in front", seconds: 30) { rig.terminals == ["term-login"] }
    #expect(rig.work.sheet == nil && rig.work.selectedWorkspaceID == nil)
    let made = await A1703Rig.commands(host).compactMap { if case .createGitLogin(let create) = $0 { create.name } else { nil } }
    #expect(made == ["GitHub"])

    // The owner logged in and closed the terminal: the host says the login works.
    var login = a1703Login("l-new", "GitHub", account: "marc-dev")
    login.terminalID = ""
    rig.hosts[0].work.gitLogins.append(login)
    try await waitUntil("the sheet came back", seconds: 30) { rig.adding?.loginID == "l-new" }
    #expect(rig.adding?.mode == .clone && rig.adding?.machineID == "home")
    // It is the organization's login now, and the repositories load.
    try await waitUntil("the organization has its login", seconds: 30) {
        await host.commands.contains { if case .updateOrganization(let update)? = $0.body { update.organization.gitLoginID == "l-new" } else { false } }
    }
    try await waitUntil("the repositories came", seconds: 30) { rig.adding?.repos.first?.nameWithOwner == "l-new/site" }
    await rig.stop()
}

@MainActor @Test func a1703_aLoginTerminalThatIsOpenIsShownAgain() throws {
    var work = a1703HomeWork(machineLoggedIn: false)
    work.gitLogins[1].terminalID = "term-work"
    let rig = A1703Rig(hosts: [WorkHost(chip: a1703Home, work: work)])
    rig.openSheet()
    rig.work.send(AddProjectAction.logIn)
    #expect(rig.terminals == ["term-work"] && rig.work.sheet == nil, "no second login: its terminal waits for the owner")
}

@MainActor @Test func a1703_theStepsOfTheCloneThatRunsComeIntoTheSheet() throws {
    let rig = A1703Rig()
    var model = a1703Model()
    model.busy = true
    model.clone = AddProjectClone(request: a1703Request, repo: "acme/site", startedAt: a1703Now.addingTimeInterval(-3), known: ["older"])
    rig.steps = ["older": a1703Steps("older", [a1703Step("clone", .running)])]
    rig.work.open(.addProject(model), onHost: "home")
    #expect(rig.adding?.clone?.steps == nil, "an older command's steps are not the clone's")

    let first = a1703Steps("c-9", [a1703Step("check", .done, ms: 200), a1703Step("clone", .running, "Counting objects: 10% (3/30)"), a1703Step("open", .pending)])
    rig.steps["c-9"] = first
    rig.work.render()
    #expect(rig.adding?.clone?.commandID == "c-9" && rig.adding?.clone?.steps == first)
    #expect(rig.adding?.clone?.began["clone"] == a1703Now, "the clone step counts from when this Mac saw it")
    // Another command's steps after that change nothing: the clone's ID decides.
    rig.steps["c-other"] = a1703Steps("c-other", [a1703Step("clone", .failed)])
    rig.work.render()
    #expect(rig.adding?.clone?.steps == first)
}

// MARK: - Pictures

/// The sheet in each state of the card, in Graphite and in a light look made from Graphite (every theme of the app is
/// dark, as card A1201 found): the PNGs go to `shotsDir` for the review ("a1703-<state>-<look>.png").
@MainActor @Test func a1703_picturesInGraphiteAndALightLook() throws {
    let saved = Theme.style
    defer { Theme.style = saved }
    let graphite = try #require(Themes.named("graphite"))
    func rgb(_ hex: String) throws -> RGB { try #require(RGB(hex: hex)) }
    let light = ThemeCustom(colors: [
        .window: try rgb("#e9e7e2"), .sheet: try rgb("#f6f5f2"), .raised: try rgb("#e2e0da"), .text: try rgb("#1c1b19"), .soft: try rgb("#5c5a55"),
        .accent: try rgb("#8a6420"),
    ])
    for (look, tokens) in [("graphite", StyleTokens(ThemeLook(graphite))), ("light", StyleTokens(ThemeLook(graphite, custom: light)))] {
        Theme.style = tokens
        for state in ["clone", "cloning", "clone-failed", "no-login", "added", "open", "create"] {
            var model = A1703Sample.model(state)
            model.machines = [HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#4ade80"), a1703Air]
            model.machineID = "home"
            model.organizations = A1703Sample.organizations(home: true)
            model.logins = state == "no-login" ? [A1703Sample.machineLogin(loggedIn: false)] : [A1703Sample.machineLogin(loggedIn: true), A1703Sample.fitfightLogin]
            if let steps = A1703Sample.steps(state), model.clone?.ended == false { model.clone?.take(steps, now: A1703Sample.now) }
            let sheet = AddProjectSheet(model: model)
            sheet.now = { A1703Sample.now }
            let size = NSSize(width: AddProjectSheet.size.width, height: sheet.dialogHeight)
            let window = host(sheet, size: size)
            defer { window.close() }
            let png = try Snapshotter.png(of: sheet, size: size)
            try png.write(to: shotsDir.appendingPathComponent("a1703-\(state)-\(look).png"))
            #expect(inkShare(of: png, background: Theme.Dialog.ground) > 0.01, "\(look) \(state): the sheet is drawn")
            #expect(cutLabels(sheet).isEmpty, "\(look) \(state): no text cut without its …: \(cutLabels(sheet))")
        }
    }
}
