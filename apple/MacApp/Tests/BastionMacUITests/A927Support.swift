import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Card A927. What the tests of the Projects page share (`a927_`, and the
// tests of the project's sheet that moved to the page, `a14_` and `a16_`):
// a host in memory that the test scripts, a `WorkController` on hosts that the
// test gives, and the Settings window at Projects, never on the screen.

/// The pictures of these tests, for the review.
let a927Shots = URL(fileURLWithPath: "/tmp/a927-shots")

// MARK: - A host in memory

/// Answers the handshake, the pings and the `host` stream (as A23's), keeps every command, and answers each with
/// what the test set.
actor A927Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private(set) var commands: [BNCommand] = []
    /// By default `update_project` gets its project back, as a host that took it; anything else `done`.
    private var answer: @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? = { command in
        guard case .updateProject(let update)? = command.body else { return nil }
        var project = BNProject()
        project.projectID = update.projectID
        return .project(project)
    }

    func set(answer: @escaping @Sendable (BNCommand) -> BNCommandResult.OneOf_Result?) { self.answer = answer }

    /// The `update_project` commands that the host got, in order.
    var updates: [BNUpdateProject] {
        commands.compactMap { if case .updateProject(let update)? = $0.body { update } else { nil } }
    }

    func accept() -> Int {
        newest += 1
        links[newest] = Link()
        return newest
    }

    func next(_ link: Int) async -> Data? {
        if links[link]?.queue.isEmpty == false { return links[link]?.queue.removeFirst() ?? nil }
        guard links[link]?.open == true else { return nil }
        return await withCheckedContinuation { links[link]?.waiter = $0 }
    }

    private func push(_ link: Int, _ frame: Data?) {
        if let waiter = links[link]?.waiter {
            links[link]?.waiter = nil
            waiter.resume(returning: frame)
        } else {
            links[link]?.queue.append(frame)
        }
    }

    func cut(_ link: Int) {
        guard links[link]?.open == true else { return }
        links[link]?.open = false
        push(link, nil)
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 1
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = answer(command) ?? .done(BNDone())
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A927Dialer: TransportDialer {
    let host: A927Host

    func dial() async throws -> any Transport {
        A927Transport(host: host, link: await host.accept())
    }
}

private struct A927Transport: Transport {
    let host: A927Host
    let link: Int

    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

// MARK: - Projects

func a927Project(
    _ id: String, _ name: String, organization: String = "o1", base: String = "main", prefix: String = "bern/", copy: [String] = [".env*"],
    shared: [String] = [], setup: String = "pnpm install", approved: Bool = false, rebuildable: [String] = ["node_modules", ".next"],
    source: BNSettingsSource = .file
) -> BNProject {
    var project = BNProject()
    project.projectID = id
    project.name = name
    project.folderName = name
    project.organizationID = organization
    project.kind = .git
    project.branchPrefix = prefix
    project.settings.baseBranch = base
    project.settings.copyList = copy
    project.settings.sharedFolders = shared
    project.settings.setupCommand = setup
    project.settings.rebuildable = rebuildable
    project.setupApproved = approved
    project.settingsSource = source
    return project
}

func a927Workspace(_ id: String, project: String, name: String) -> BNWorkspace {
    var workspace = BNWorkspace()
    workspace.workspaceID = id
    workspace.projectID = project
    workspace.name = name
    workspace.branch = "bern/\(name)"
    workspace.state = .ready
    return workspace
}

// MARK: - The work, and the page on it

@MainActor
final class A927Flag {
    var on = false
}

/// A `WorkController` on hosts that the test gives, as the Projects page reads it. The page's actions are kept
/// (as the sheet's `onAction` kept them) and go on to the controller.
@MainActor
final class A927Rig {
    var hosts: [WorkHost] {
        didSet { work.render() }
    }
    let work = WorkController(shell: DockWorkShell())
    /// The pages that the controller asked the Settings window for.
    var opened: [SettingsPageID] = []
    var connected: Set<String>
    /// Every action of the page, in order.
    var actions: [ProjectSettingsAction] = []
    private var connection: Connection?

    var source: ProjectsSource {
        ProjectsSource(
            work: work, isConnected: { [weak self] in self?.connected.contains($0) ?? false },
            send: { [weak self] action in
                self?.actions.append(action)
                self?.work.send(action)
            })
    }
    var content: ProjectsPageContent { ProjectsPageContent(source) }

    init(hosts: [WorkHost], selecting workspace: (id: String, hostID: String)? = nil) {
        self.hosts = hosts
        connected = Set(hosts.map(\.chip.id))
        work.hosts = { [weak self] in self?.hosts ?? [] }
        work.openSettings = { [weak self] in self?.opened.append($0) }
        if let workspace { work.show(workspaceID: workspace.id, onHost: workspace.hostID) }
    }

    /// One machine, "Home Mac", with `project` and the organizations Personal and Work.
    convenience init(project: BNProject) {
        var home = WorkState()
        home.organizations = [makeOrganization("o1", "Personal"), makeOrganization("o2", "Work")]
        home.projects = [project]
        self.init(hosts: [WorkHost(chip: HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#89D185"), work: home)])
    }

    /// The web's projects (`v11-settings.ts`, `byRepo`): fitfight, bastion and voice-agent on the Home Mac, pitlane
    /// on the MacBook Air. The selected workspace is fitfight's.
    static func web() -> A927Rig {
        var home = WorkState()
        home.organizations = [makeOrganization("o1", "Personal"), makeOrganization("o2", "Fitfight")]
        home.projects = [
            a927Project("p-fitfight", "fitfight", organization: "o2", base: "develop", shared: ["FitFight/Pods"], approved: true),
            a927Project(
            "p-bastion", "bastion", copy: [".env*", "config/local.json", "assets/logo,v2.png"], setup: "cargo build", rebuildable: ["target"],
            source: .fileChanged),
            a927Project("p-voice", "voice-agent", prefix: "amman-v2/", setup: "uv sync", rebuildable: [".venv"], source: .engine),
        ]
        home.workspaces = [
            a927Workspace("w-tie", project: "p-fitfight", name: "standings-tie-break"), a927Workspace("w-f1", project: "p-bastion", name: "f1"),
        ]
        var air = WorkState()
        air.organizations = [makeOrganization("o3", "Personal")]
        air.projects = [a927Project("p-pitlane", "pitlane", organization: "o3")]
        return A927Rig(
            hosts: [
                WorkHost(chip: HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#89D185"), work: home),
                WorkHost(chip: HostChip(id: "air", name: "MacBook Air", shortName: "Air", colorHex: "#7AA2F7"), work: air),
            ], selecting: ("w-tie", "home"))
    }

    /// Joins the controller to a host in memory, for every machine. `stop` ends it.
    func connect() async throws -> A927Host {
        let host = A927Host()
        let connection = Connection(
            dialer: A927Dialer(host: host), credentials: Credentials(deviceID: "device", token: "token", build: "test"),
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

    /// Card A927b. What the host's event after a save tells: the project as `update` left it, as the engine
    /// writes it (an approval is for the command of the same update; no command needs none).
    func apply(_ update: BNUpdateProject, on hostID: String = "home") {
        self.update(hostID, update.projectID) { project in
            project.name = update.name
            project.organizationID = update.organizationID
            project.branchPrefix = update.branchPrefix
            if update.hasSettings {
                project.settings = update.settings
                project.setupApproved = update.approveSetup || update.settings.setupCommand.isEmpty
            }
        }
    }

    /// A project of a host changed by `change`, as the host's event after a save tells it.
    func update(_ hostID: String, _ projectID: String, _ change: (inout BNProject) -> Void) {
        for index in hosts.indices where hosts[index].chip.id == hostID {
            for at in hosts[index].work.projects.indices where hosts[index].work.projects[at].projectID == projectID {
                change(&hosts[index].work.projects[at])
            }
        }
    }
}

/// The Settings window at Projects, never on the screen: the page on `source`, or on `app` when `source` is nil.
@MainActor
final class A927Window {
    let suite = "a927-\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(source: ProjectsSource?, theme: String = "graphite", app: AppModel? = nil) throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        let groups = SettingsPage.groups.map { $0.map { $0.id == .projects ? SettingsPage.projectsPage(source: source) : $0 } }
        controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
        controller.model.app = app
        controller.model.page = .projects
        layout()
    }

    var root: NSView {
        get throws { try #require(controller.window?.contentView) }
    }

    /// Lets SwiftUI take in the model's changes, and lays the window out.
    func layout() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        controller.window?.contentView?.layoutSubtreeIfNeeded()
    }

    func finish() {
        controller.window?.close()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The window as a PNG in `/tmp/a927-shots/`.
    @discardableResult
    func shot(_ name: String) throws -> Data {
        layout()
        try FileManager.default.createDirectory(at: a927Shots, withIntermediateDirectories: true)
        let png = try controller.picture()
        try png.write(to: a927Shots.appendingPathComponent(name))
        return png
    }
}

/// The text field of a row, as the page draws it.
@MainActor
func a927Field(_ root: NSView, _ row: ProjectsRow) throws -> NSTextField {
    try #require(find(root, row.id) as? NSTextField, "\(row.label) has a text field")
}

/// The switch of a row, as the page draws it.
@MainActor
func a927Switch(_ root: NSView, _ row: ProjectsRow) throws -> ProjectsSwitchButton {
    try #require(find(root, row.id) as? ProjectsSwitchButton, "\(row.label) has a switch")
}

/// The menu that a click on a menu of the page opens (the organization), ready before the click.
@MainActor
func a927Menu(_ root: NSView, _ id: String) throws -> NSMenu {
    try #require(find(root, id) as? ProjectsMenuAnchor, "\(id) has a menu").popUpMenu
}

/// Clicks one project's tab in the horizontal project tab strip (`ProjectsPicker`).
@MainActor
func a927PickProject(_ root: NSView, _ ref: ProjectSettingsRef) throws {
    let target = ProjectsPicker.tabID(of: ref)
    let button = try #require(find(root, target) as? NSButton, "project tab \(target)")
    button.performClick(nil)
}

/// Types into a row's field as a person does, with the keyboard in it: its edit is under way, not ended.
@MainActor
func a927Typing(_ window: A927Window, _ row: ProjectsRow, _ text: String) throws {
    let nsWindow = try #require(window.controller.window)
    let field = try a927Field(window.root, row)
    if field.currentEditor() == nil { #expect(nsWindow.makeFirstResponder(field)) }
    let editor = try #require(field.currentEditor() as? NSTextView)
    editor.string = text
    editor.didChangeText()
}
