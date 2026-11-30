import AppKit
import PitwallKit
import SwiftUI

// Part 21. The pictures of "What Bastion can reach": `PitwallApp --fixture
// --settings --access <case>` draws the sheet with the list of charlot (the
// 14, read on 27 Nov 2026) or of this Mac's Local engine without Full Disk
// Access, or the page Files and logs with its button. Nothing is sent.

public enum AccessPictures {
    public enum Case: String, CaseIterable, Sendable {
        /// The sheet with charlot's list.
        case charlot
        /// The sheet with the list of this Mac's Local engine, which has no Full Disk Access.
        case thisMac = "this-mac"
        /// The page Files and logs of charlot, with the button at the bottom.
        case page
    }

    static func row(
        _ key: String, _ title: String, _ detail: String, state: String = "", on: Bool = false, path: String = "", changed: UInt64 = 0
    ) -> PWAccessRow {
        var row = PWAccessRow()
        row.key = key
        row.title = title
        row.detail = detail
        row.state = state
        row.on = on
        row.path = path
        row.changedMs = changed
        return row
    }

    static func group(_ id: String, _ title: String, _ note: String, url: String = "", _ rows: [PWAccessRow]) -> PWAccessGroup {
        var group = PWAccessGroup()
        group.id = id
        group.title = title
        group.note = note
        group.settingsURL = url
        group.rows = rows
        return group
    }

    private static let engine = "The engine, its chats and its terminals"
    private static let privacy = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
    private static let loginItems = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
    private static let agents = "/Users/marclamy/Library/LaunchAgents"
    private static let starts = "Starts at login, and again if it stops."

    private static func folders(root: String, projects: [(String, String)], agentFolders: [(String, String)]) -> PWAccessGroup {
        group(
            "folders", "Folders",
            "The engine, its chats and its terminals run as marclamy: they can open any file marclamy can, within the macOS permissions. Bastion itself uses these folders.",
            [
                row("root", "Bastion's folder", "The engine, its database, its logs, the keys of the Vault and the worktrees of the workspaces.", path: root),
                row("projects", "Projects folder", "New projects are made and cloned here.", path: "/Users/marclamy/Documents/Code"),
            ]
                + projects.map { row("project:\($0.0)", $0.0, "A project: its chats and terminals work here.", path: $0.1) }
                + agentFolders.map {
                    row(
                        "agent:\($0.0)", $0.0, "The sign-in, settings and sessions of \($0.0.components(separatedBy: ",")[0]). Bastion reads them, and changes them only when you ask.",
                        path: $0.1)
                })
    }

    /// The list of a case, as the engine sends it.
    static func access(_ kind: Case) -> PWAccess {
        var access = PWAccess()
        access.os = "macos"
        access.user = "marclamy"
        switch kind {
        case .charlot, .page:
            access.groups = [
                group(
                    "permissions", "macOS permissions",
                    "What macOS lets Bastion do. Each chat and terminal has the engine's rights. Change them in System Settings → Privacy & Security.",
                    url: privacy,
                    [
                        row(
                            "full_disk", "Full Disk Access", "\(engine) can open every file of the Mac, Mail, Messages and the data of other apps included.",
                            state: "Allowed", on: true, changed: 1_795_435_176_000),
                        row(
                            "desktop", "Desktop folder", "\(engine) can open the files in Desktop.", state: "Allowed", on: true,
                            changed: 1_795_220_051_000),
                        row(
                            "documents", "Documents folder", "\(engine) can open the files in Documents.", state: "Allowed", on: true,
                            changed: 1_795_434_207_000),
                        row(
                            "automation", "Automation of System Events", "\(engine) may not control System Events.", state: "Not allowed",
                            changed: 1_795_273_189_000),
                    ]),
                group(
                    "jobs", "Starts by itself", "launchd starts these as you. See them in System Settings → General → Login Items & Extensions.",
                    url: loginItems,
                    [
                        row(
                            "dev.pitwall.engine", "dev.pitwall.engine", "Runs /opt/pitwall/bin/pitwalld --role host --root /opt/pitwall --port 7433. \(starts)",
                            state: "Running", on: true, path: "\(agents)/dev.pitwall.engine.plist"),
                        row(
                            "dev.pitwall.engine.test", "dev.pitwall.engine.test",
                            "Runs /opt/pitwall-test/bin/pitwalld --role host --root /opt/pitwall-test --port 7434. \(starts)", state: "Running", on: true,
                            path: "\(agents)/dev.pitwall.engine.test.plist"),
                        row(
                            "dev.pitwall.keeper", "dev.pitwall.keeper", "Runs /opt/pitwall/bin/pitwalld --role keeper --root /opt/pitwall. \(starts)",
                            state: "Running", on: true, path: "\(agents)/dev.pitwall.keeper.plist"),
                        row(
                            "dev.pitwall.keeper.test", "dev.pitwall.keeper.test",
                            "Runs /opt/pitwall-test/bin/pitwalld --role keeper --root /opt/pitwall-test. \(starts)", state: "Running", on: true,
                            path: "\(agents)/dev.pitwall.keeper.test.plist"),
                        row(
                            "dev.pitwall.voice-web-prototype", "dev.pitwall.voice-web-prototype", "Runs /usr/bin/python3 server.py. \(starts)",
                            state: "Running", on: true, path: "\(agents)/dev.pitwall.voice-web-prototype.plist"),
                    ]),
                folders(
                    root: "/opt/pitwall",
                    projects: [("cooking", "/Users/marclamy/Documents/Code/cooking"), ("ide", "/Users/marclamy/Documents/Code/ide")],
                    agentFolders: [
                        ("Claude", "/Users/marclamy/.claude"), ("Claude, account b", "/Users/marclamy/.claude-b"), ("Codex", "/Users/marclamy/.codex"),
                    ]),
            ]
        case .thisMac:
            let local = "/Users/marclamy/Library/Application Support/Pitwall/local"
            access.groups = [
                group(
                    "permissions", "macOS permissions",
                    "What macOS lets Bastion do. Without Full Disk Access, macOS keeps the rest of this list from Bastion: see it in System Settings → Privacy & Security.",
                    url: privacy,
                    [
                        row(
                            "full_disk", "Full Disk Access", "\(engine) open only the files that macOS does not guard, and the folders you allowed.",
                            state: "Not allowed")
                    ]),
                group(
                    "jobs", "Starts by itself", "launchd starts these as you. See them in System Settings → General → Login Items & Extensions.",
                    url: loginItems,
                    [
                        row(
                            "dev.pitwall.local", "dev.pitwall.local", "Runs \(local)/bin/pitwalld --role local --root \(local). \(starts)", state: "Running",
                            on: true, path: "\(agents)/dev.pitwall.local.plist"),
                        row(
                            "dev.pitwall.local.keeper", "dev.pitwall.local.keeper", "Runs \(local)/bin/pitwalld --role keeper --root \(local). \(starts)",
                            state: "Running", on: true, path: "\(agents)/dev.pitwall.local.keeper.plist"),
                    ]),
                folders(root: local, projects: [], agentFolders: [("Claude", "/Users/marclamy/.claude")]),
            ]
        }
        return access
    }

    static func host(_ kind: Case) -> FilesHost {
        kind == .thisMac
            ? FilesHost(id: "local", name: "This Mac", isLocal: true, isReady: true)
            : FilesHost(id: "charlot", name: "charlot", isLocal: false, isReady: true)
    }

    /// A host in memory that answers the page's list and `read_access` at once.
    static func send(_ kind: Case) -> FilesSource.Send {
        { _, command, done in
            switch command {
            case .readAccess: done(.success(.access(access(kind))))
            case .listLogFiles: done(.success(.logFiles(files)))
            default: done(.failure(DashboardCommandFailure("not in the picture")))
            }
        }
    }

    /// The page's list: charlot's engine log and its database, the other kinds empty.
    static var files: PWLogFiles {
        var list = PWLogFiles()
        list.level = "info"
        list.diskFreeBytes = 388_000_000_000
        var log = PWLogFile()
        log.id = "engine_log"
        log.kind = "engine_log"
        log.path = "/opt/pitwall/state/pitwalld.log"
        log.size = 12_400_000
        log.modifiedMs = UInt64(Date().timeIntervalSince1970 * 1000)
        log.writing = true
        log.clearable = true
        list.files = [log]
        list.totalBytes = log.size
        return list
    }

    /// The Files and logs page of the picture, at charlot.
    @MainActor static func page() -> SettingsPage {
        let source = FilesSource(
            hosts: { [host(.page)] }, current: { "charlot" }, chatTitles: { _ in [:] }, send: send(.page))
        let feed = FilesAndLogsFeed(source: source)
        feed.appeared()
        return SettingsPage.filesPage { _ in feed }
    }
}

extension SettingsWindowController {
    /// Part 21. The picture of `sample` (an `AccessPictures.Case` name) as a PNG, with no window on the screen: the
    /// sheet alone at its size (or `size`), or the Settings window at Files and logs. Nil: no such sample.
    public static func accessPicture(style: StyleModel, sample: String, size: NSSize? = nil) throws -> Data? {
        guard let kind = AccessPictures.Case(rawValue: sample) else { return nil }
        if kind == .page {
            let groups = SettingsPage.groups.map { group in group.map { $0.id == .files ? AccessPictures.page() : $0 } }
            let controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
            controller.model.page = .files
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            return try controller.picture(size: size)
        }
        let reading = AccessReading(host: AccessPictures.host(kind), send: AccessPictures.send(kind))
        reading.read()
        let size = size ?? NSSize(width: AccessMetrics.width, height: AccessMetrics.height)
        let view = NSHostingView(rootView: AccessSheet(reading: reading, tokens: style.tokens, height: size.height) {})
        return try Snapshotter.png(of: view, size: size)
    }
}
