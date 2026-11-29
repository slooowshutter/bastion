import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of the lead for the quit of the app (review findings 5 and 19).
// The real `AppModel` with no engine: its review and its chat are joined
// to the scripted host of `A35Support.swift`, with the workspaces of the
// fixture of design 15. `mayQuit` is what `applicationShouldTerminate`
// asks, and `stop` what it runs when the app may end.

private final class LeadTokens: TokenStore, @unchecked Sendable {
    func token(forHost hostID: String) throws -> String? { nil }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class QuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

private struct LeadDialer: TransportDialer {
    let host: A35Host

    func dial() async throws -> any Transport {
        LeadTransport(host: host, link: await host.accept())
    }
}

private struct LeadTransport: Transport {
    let host: A35Host
    let link: Int

    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// The files of the scripted host: the text and the revision of each path.
private typealias Disk = Shared<[String: (text: String, revision: String)]>

private let strava = "ws-strava"

/// What the host answers: reads and writes go to `disk`. A write of a
/// path of `failing` answers that error.
private func answers(_ disk: Disk, failing: Shared<[String: String]> = Shared([:])) -> @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? {
    { command in
        switch command.body {
        case .readFile(let read):
            let file = disk.value[read.path] ?? ("", "")
            return a35File(read.path, file.text, revision: file.revision, withData: read.maxBytes > 0)
        case .writeFile(let write):
            if let message = failing.value[write.path] { return a35Error(.internal, message) }
            var revision = ""
            disk.change { files in
                revision = "\(files[write.path]?.revision ?? "r")+"
                files[write.path] = (String(decoding: write.data, as: UTF8.self), revision)
            }
            return a35File(write.path, "", revision: revision, written: true, withData: false)
        case .listFiles: return .files(BNFileList())
        case .diffWorkspace:
            var diff = BNWorkspaceDiff()
            diff.base = "origin/main"
            return .diff(diff)
        default: return nil
        }
    }
}

@MainActor
private final class QuitBench {
    let app: AppModel
    /// Card A920: the window of the app is the dock.
    let dock = dockHost()
    let host = A35Host()
    let connection: Connection
    let defaults: UserDefaults
    private let suite = "bastion.test.lead-quit.\(UUID().uuidString)"
    private var reader: Task<Void, Never>?

    init(answer: @escaping @Sendable (BNCommand) -> BNCommandResult.OneOf_Result?) async throws {
        await host.set(answer: answer)
        defaults = try #require(UserDefaults(suiteName: suite))
        // No engine starts: the config only names where it would be.
        let root = URL(fileURLWithPath: "/tmp/pw-lq-\(UUID().uuidString.prefix(8))")
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: LeadTokens(), defaults: defaults, dock: dock)
        app.notifier = Notifier(bundleIdentifier: "com.marclamy.bastion.test", makePoster: { QuietPoster() })
        connection = Connection(
            dialer: LeadDialer(host: host), credentials: Credentials(deviceID: "device", token: "token", build: "test"),
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0]))
        var ready = false
        let connection = connection
        reader = Task { @MainActor in
            for await event in connection.events {
                if case .state(.ready) = event { ready = true }
            }
        }
        await connection.start()
        try await a35Until("the connection is ready") { ready }
        let hosts = [
            WorkHost(
                chip: HostChip(id: Fixture.workHostID, name: "Home Mac", shortName: "Home", colorHex: "#4ade80"), work: Fixture.chatWorkState())
        ]
        app.work.hosts = { hosts }
        app.review.hosts = { hosts }
        app.review.connection = { _ in connection }
        app.review.isReady = { _ in true }
        app.review.filePollInterval = 3600
        app.chat.hosts = { hosts }
        app.chat.connection = { _ in connection }
        app.chat.isReady = { _ in true }
        app.work.show(workspaceID: Fixture.chatWorkspaceID, onHost: Fixture.workHostID)
    }

    func stop() async {
        await app.stop()
        await connection.stop()
        reader?.cancel()
        defaults.removePersistentDomain(forName: suite)
    }

    var editor: EditorView? { find(dock.rootView, ReviewID.editor) as? EditorView }

    /// Opens a file in the editor of a workspace and types at its end.
    func edit(_ path: String, in workspaceID: String, typing: String) async throws {
        app.work.show(workspaceID: workspaceID, onHost: Fixture.workHostID)
        app.review.openEditor(path)
        try await a35Until("the editor has \(path)") { self.editor?.model.document?.path == path }
        let editor = try #require(editor)
        try a35Type(editor, editor.text + typing)
        #expect(editor.isDirty)
    }

    func writes() async -> [BNWriteFile] {
        await host.commands.compactMap { if case .writeFile(let write)? = $0.body { write } else { nil } }
    }
}

@MainActor
private func withQuitBench(_ disk: Disk, failing: Shared<[String: String]> = Shared([:]), _ test: @MainActor (QuitBench) async throws -> Void) async throws {
    let bench = try await QuitBench(answer: answers(disk, failing: failing))
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

private func twoFiles() -> Disk {
    Shared(["notes.txt": ("one\n", "r1"), "README.md": ("readme\n", "r1")])
}

// Review finding 5: an editor of a workspace that is not on the screen counts too, and "Keep editing" keeps everything.
@MainActor @Test func lead_quitAsksAboutTheEditorsOfEveryWorkspaceAndKeepEditingKeepsThem() async throws {
    let disk = twoFiles()
    try await withQuitBench(disk) { bench in
        try await bench.edit("notes.txt", in: Fixture.chatWorkspaceID, typing: "mine\n")
        // The second workspace hides the editor of the first one.
        try await bench.edit("README.md", in: strava, typing: "more\n")

        var asked: [[(path: String, workspace: String)]] = []
        bench.app.confirmQuit = { files in
            asked.append(files)
            return .keepEditing
        }
        var quits = 0
        let quit = bench.app.mayQuit(then: { quits += 1 })
        #expect(!quit, "the app quits with two files that are not saved")
        #expect(asked.count == 1)
        #expect(asked.first?.map(\.path) == ["README.md", "notes.txt"], "the editor on the screen first, then the hidden one")
        #expect(asked.first?.map(\.workspace) == ["Strava TOS workaround", "Standings tie-break"])

        try await Task.sleep(for: .milliseconds(200))
        #expect(quits == 0)
        #expect(await bench.writes().isEmpty, "Keep editing wrote a file")
        #expect(disk.value["notes.txt"]?.text == "one\n" && disk.value["README.md"]?.text == "readme\n")
        #expect(bench.editor?.text == "readme\nmore\n")
        bench.app.work.show(workspaceID: Fixture.chatWorkspaceID, onHost: Fixture.workHostID)
        #expect(bench.editor?.text == "one\nmine\n", "the text of the hidden workspace is gone")
        #expect(bench.app.review.unsavedEditors.count == 2)
    }
}

// Review finding 5: "Save and quit" writes every editor and quits only after the last answer.
@MainActor @Test func lead_saveAndQuitWritesEveryEditorBeforeTheAppStops() async throws {
    let disk = twoFiles()
    try await withQuitBench(disk) { bench in
        try await bench.edit("notes.txt", in: Fixture.chatWorkspaceID, typing: "mine\n")
        try await bench.edit("README.md", in: strava, typing: "more\n")

        var asked = 0
        bench.app.confirmQuit = { _ in
            asked += 1
            return .save
        }
        // A slow host: the answers of the writes wait.
        await bench.host.hold { if case .writeFile = $0.body { true } else { false } }
        var quits = 0
        let quit = bench.app.mayQuit(then: { quits += 1 })
        #expect(!quit, "the app ends before its files are saved")
        try await a35Until("both writes are at the host") { await bench.writes().count == 2 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(quits == 0, "the app quits while its saves wait for their answers")

        await bench.host.release()
        try await a35Until("the app quits") { quits == 1 }
        #expect(disk.value["notes.txt"]?.text == "one\nmine\n")
        #expect(disk.value["README.md"]?.text == "readme\nmore\n")
        #expect(bench.app.review.unsavedEditors.isEmpty)
        // The quit that the saves ask for again finds nothing to ask about.
        let again = bench.app.mayQuit(then: { quits += 1 })
        #expect(again && asked == 1 && quits == 1)
    }
}

// Review finding 5: a save that fails keeps the app open, the text in its editor, and shows that editor.
@MainActor @Test func lead_aSaveThatFailsAtQuitKeepsTheAppAndTheText() async throws {
    let disk = twoFiles()
    let failing = Shared(["notes.txt": "no space left on device"])
    try await withQuitBench(disk, failing: failing) { bench in
        try await bench.edit("notes.txt", in: Fixture.chatWorkspaceID, typing: "mine\n")
        try await bench.edit("README.md", in: strava, typing: "more\n")
        bench.app.confirmQuit = { _ in .save }
        var quits = 0
        let quit = bench.app.mayQuit(then: { quits += 1 })
        #expect(!quit)
        try await a35Until("the app says why it did not quit") { bench.app.lastNotice == "Bastion did not quit: notes.txt was not saved" }
        try await Task.sleep(for: .milliseconds(100))
        #expect(quits == 0, "the app quits with a file that was not saved")

        // The workspace of the file that was not saved shows, with the reason.
        #expect(bench.app.work.selected?.workspace.workspaceID == Fixture.chatWorkspaceID)
        #expect(bench.editor?.model.document?.path == "notes.txt")
        #expect(bench.editor?.text == "one\nmine\n")
        #expect(bench.editor?.model.error == "Not saved: no space left on device")
        #expect(disk.value["notes.txt"]?.text == "one\n")
        // The other one was written.
        #expect(disk.value["README.md"]?.text == "readme\nmore\n")
        #expect(bench.app.review.unsavedEditors.map(\.path) == ["notes.txt"])

        // A host that is not connected is not waited for: the app stays at once.
        bench.app.review.isReady = { _ in false }
        let before = await bench.writes().count
        let away = bench.app.mayQuit(then: { quits += 1 })
        #expect(!away)
        try await Task.sleep(for: .milliseconds(200))
        #expect(quits == 0)
        #expect(await bench.writes().count == before)
        #expect(bench.editor?.model.error == "Not saved: no connection to this host")
        #expect(bench.editor?.text == "one\nmine\n")
    }
}

// Review finding 19: a quit right after typing writes the newest draft, before its timer fires.
@MainActor @Test func lead_quitWritesTheNewestDraftOfTheChat() async throws {
    try await withQuitBench(twoFiles()) { bench in
        try await a35Until("a chat shows") { bench.app.chat.shown != nil }
        let chatID = try #require(bench.app.chat.shown?.chatID)
        let composer = try #require(find(bench.dock.rootView, ComposerID.text) as? NSTextView)
        composer.string = "Use the member id"
        composer.didChangeText()
        composer.insertText(" for the order", replacementRange: NSRange(location: (composer.string as NSString).length, length: 0))

        // Within the second of the timer: no editor to ask about, the app stops.
        let quit = bench.app.mayQuit(then: {})
        #expect(quit)
        await bench.app.stop()
        #expect(bench.defaults.string(forKey: "bastion.chat.draft.\(chatID)") == "Use the member id for the order")
    }
}
