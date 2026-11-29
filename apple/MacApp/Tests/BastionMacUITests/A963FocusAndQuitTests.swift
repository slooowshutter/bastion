import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Card A963: what the checks routed to AppModel. A click on a notification
// brings the app forward through a replaceable opener (a test records it,
// no focus is taken); the text of an editor of a workspace that moves or
// moved cannot be saved at a quit, and the question says so. The real
// `AppModel` with no engine, its review joined to the scripted host of
// `A35Support.swift`, as the lead's quit tests do (`LeadQuitTests.swift`).

private final class A963Tokens: TokenStore, @unchecked Sendable {
    func token(forHost hostID: String) throws -> String? { nil }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A963Poster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

private struct A963Dialer: TransportDialer {
    let host: A35Host
    func dial() async throws -> any Transport { A963Transport(host: host, link: await host.accept()) }
}

private struct A963Transport: Transport {
    let host: A35Host
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// What a test's closures keep: a closure of the main actor may not change a captured variable.
@MainActor
private final class A963Kept<Value> {
    var values: [Value] = []
}

private let a963Strava = "ws-strava"
private let a963Studio = "host-studio"

/// The files of the scripted host: the text and the revision of each path.
private typealias A963Disk = Shared<[String: (text: String, revision: String)]>

private func a963Answers(_ disk: A963Disk) -> @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? {
    { command in
        switch command.body {
        case .readFile(let read):
            let file = disk.value[read.path] ?? ("", "")
            return a35File(read.path, file.text, revision: file.revision, withData: read.maxBytes > 0)
        case .writeFile(let write):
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
private final class A963QuitBench {
    let app: AppModel
    let dock = dockHost()
    let host = A35Host()
    let connection: Connection
    let defaults: UserDefaults
    let disk: A963Disk = Shared(["notes.txt": ("one\n", "r1"), "README.md": ("readme\n", "r1")])
    private let suite = "bastion.test.a963.\(UUID().uuidString)"
    private var reader: Task<Void, Never>?

    init() async throws {
        await host.set(answer: a963Answers(disk))
        defaults = try #require(UserDefaults(suiteName: suite))
        // No engine starts: the config only names where it would be.
        let root = URL(fileURLWithPath: "/tmp/pw-a963-\(UUID().uuidString.prefix(8))")
        app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A963Tokens(), defaults: defaults, dock: dock)
        app.notifier = Notifier(bundleIdentifier: "com.marclamy.bastion.test", makePoster: { A963Poster() })
        app.bringAppForward = { _ in }
        connection = Connection(
            dialer: A963Dialer(host: host), credentials: Credentials(deviceID: "device", token: "token", build: "test"),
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
        put(nil)
        app.review.connection = { _ in connection }
        app.review.isReady = { _ in true }
        app.review.filePollInterval = 3600
        app.review.nameOfHostID = { $0 == a963Studio ? "Studio" : nil }
        app.chat.connection = { _ in connection }
        app.chat.isReady = { _ in true }
        app.work.show(workspaceID: Fixture.chatWorkspaceID, onHost: Fixture.workHostID)
    }

    /// The workspace of the chat ready, or moving or moved to Studio, in what every controller reads. Card A963b:
    /// `strava`, the state of the workspace "Strava TOS workaround" too; `comingIn`, the chat's moves in from Studio.
    func put(_ state: BNWorkspaceState?, strava: BNWorkspaceState? = nil, comingIn: Bool = false) {
        var work = Fixture.chatWorkState()
        if let state, let index = work.workspaces.firstIndex(where: { $0.workspaceID == Fixture.chatWorkspaceID }) {
            work.workspaces[index].state = state
            if comingIn {
                work.workspaces[index].step = .moveIn
                work.workspaces[index].cameFromHostID = a963Studio
            } else {
                work.workspaces[index].movedToHostID = a963Studio
            }
        }
        if let strava, let index = work.workspaces.firstIndex(where: { $0.workspaceID == a963Strava }) {
            work.workspaces[index].state = strava
            work.workspaces[index].movedToHostID = a963Studio
        }
        let hosts = [WorkHost(chip: HostChip(id: Fixture.workHostID, name: "Home Mac", shortName: "Home", colorHex: "#4ade80"), work: work)]
        app.work.hosts = { hosts }
        app.review.hosts = { hosts }
        app.chat.hosts = { hosts }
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
private func withA963(_ test: @MainActor (A963QuitBench) async throws -> Void) async throws {
    let bench = try await A963QuitBench()
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

// MARK: - A notification's click

@MainActor @Test func a963_aNotificationsClickBringsTheAppForwardThroughItsOpener() throws {
    let root = URL(fileURLWithPath: "/tmp/pw-a963n-\(UUID().uuidString.prefix(8))")
    let dock = dockHost()
    let app = AppModel(
        config: AppConfig(
            enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
            hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
        tokens: A963Tokens(), dock: dock)
    app.notifier = Notifier(bundleIdentifier: "com.marclamy.bastion.test", makePoster: { A963Poster() })
    let brought = A963Kept<NSWindow?>()
    app.bringAppForward = { brought.values.append($0) }
    // What a click on a notification calls (the poster's click goes there).
    app.notifier.onOpen?("chat-1", "ws-1")
    #expect(brought.values.count == 1)
    #expect(brought.values.first.flatMap { $0 } === dock.window, "the app's own window")
    #expect(dock.window?.isVisible != true, "nothing came on the screen")
}

// MARK: - A moved editor at quit

@MainActor @Test func a963_anEditorOfAMovedWorkspaceCannotBeSavedHereAtAQuit() async throws {
    #expect(
        AppModel.cannotBeSaved("notes.txt", workspace: "Standings tie-break", reason: "Moved to Studio")
            == "notes.txt in Standings tie-break cannot be saved here: the workspace moved to Studio. Copy its text first.")
    #expect(
        AppModel.cannotBeSaved("/a/b/notes.txt", workspace: "Standings tie-break", reason: "Moving to Studio")
            == "notes.txt in Standings tie-break cannot be saved here: the workspace is moving to Studio. Copy its text first.")
    try await withA963 { bench in
        try await bench.edit("notes.txt", in: Fixture.chatWorkspaceID, typing: "mine\n")
        bench.put(.moved)
        let movedAsked = A963Kept<[(path: String, workspace: String, reason: String)]>()
        let asked = A963Kept<[(path: String, workspace: String)]>()
        bench.app.confirmQuit = { files in
            asked.values.append(files)
            return .save
        }
        // "Keep editing": the app stays, that editor shows with its text, nothing is written; no loop, no save.
        bench.app.confirmQuitMoved = { files, _ in
            movedAsked.values.append(files)
            return .keepEditing
        }
        let quits = A963Kept<Int>()
        let kept = bench.app.mayQuit(then: { quits.values.append(1) })
        #expect(!kept)
        let files = try #require(movedAsked.values.first)
        #expect(files.map(\.path) == ["notes.txt"] && files.map(\.reason) == ["Moved to Studio"])
        #expect(files.map(\.workspace) == ["Standings tie-break"])
        #expect(asked.values.isEmpty, "no Save is offered for it")
        #expect(bench.app.work.selected?.workspace.workspaceID == Fixture.chatWorkspaceID)
        #expect(bench.editor?.text == "one\nmine\n" && bench.editor?.isDirty == true)

        // "Quit without saving": the app may quit, and nothing is written.
        bench.app.confirmQuitMoved = { files, _ in
            movedAsked.values.append(files)
            return .discard
        }
        let left = bench.app.mayQuit(then: { quits.values.append(1) })
        #expect(left)
        #expect(asked.values.isEmpty && movedAsked.values.count == 2)
        #expect(await bench.writes().isEmpty)
        #expect(bench.disk.value["notes.txt"]?.text == "one\n")
    }
}

@MainActor @Test func a963_theOtherEditorsAreSavedAndTheMovedOneIsLeftWithNoLoop() async throws {
    try await withA963 { bench in
        try await bench.edit("notes.txt", in: Fixture.chatWorkspaceID, typing: "mine\n")
        try await bench.edit("README.md", in: a963Strava, typing: "more\n")
        bench.put(.moving)
        let movedAsked = A963Kept<[(path: String, workspace: String, reason: String)]>()
        let asked = A963Kept<[(path: String, workspace: String)]>()
        bench.app.confirmQuitMoved = { files, _ in
            movedAsked.values.append(files)
            return .discard
        }
        bench.app.confirmQuit = { files in
            asked.values.append(files)
            return .save
        }
        let quits = A963Kept<Int>()
        let first = bench.app.mayQuit(then: { quits.values.append(1) })
        #expect(!first)
        #expect(movedAsked.values.first?.map(\.reason) == ["Moving to Studio"])
        #expect(asked.values.first?.map(\.path) == ["README.md"], "Save is asked for the others only")
        try await a35Until("the app quits once README.md is written") { quits.values.count == 1 }
        #expect(await bench.writes().map(\.path) == ["README.md"])
        #expect(bench.disk.value["README.md"]?.text == "readme\nmore\n" && bench.disk.value["notes.txt"]?.text == "one\n")
        #expect(bench.app.lastNotice?.hasPrefix("Bastion did not quit") != true, "no loop on the moved editor")
        // The quit that the saves ask for again asks nothing more.
        let again = bench.app.mayQuit(then: { quits.values.append(1) })
        #expect(again)
        #expect(movedAsked.values.count == 1 && asked.values.count == 1)
    }
}

// MARK: - One source for the moved words

@MainActor @Test func a963_theChatsMovedReasonIsTheHeaders() async throws {
    try await withA963 { bench in
        bench.app.chat.nameOfHostID = { $0 == a963Studio ? "Studio" : nil }
        for state in [BNWorkspaceState.moving, .moved] {
            bench.put(state)
            let workspace = try #require(Fixture.chatWorkState().workspaces.first { $0.workspaceID == Fixture.chatWorkspaceID }).with(state, a963Studio)
            let header = WorkspaceHeader.movedReason(workspace) { $0 == a963Studio ? "Studio" : nil }
            #expect(bench.app.chat.movedReason(ofWorkspace: Fixture.chatWorkspaceID, onHost: Fixture.workHostID) == header)
            #expect(header == (state == .moving ? "Moving to Studio" : "Moved to Studio"))
        }
        bench.put(nil)
        #expect(bench.app.chat.movedReason(ofWorkspace: Fixture.chatWorkspaceID, onHost: Fixture.workHostID) == nil)
    }
}

extension BNWorkspace {
    fileprivate func with(_ state: BNWorkspaceState, _ movedTo: String) -> BNWorkspace {
        var workspace = self
        workspace.state = state
        workspace.movedToHostID = movedTo
        return workspace
    }
}

// MARK: - Card A963b: what A963's review found

@MainActor @Test func a963b_theQuitAlertsNameTheWorkspaceAndMarkWhatLosesTheText() throws {
    let file = (path: "notes.txt", workspace: "Standings tie-break", reason: "Moved to Studio")
    // Alone: the answer quits.
    let last = AppModel.quitMovedAlert([file], more: false)
    #expect(last.messageText == "Quit without saving notes.txt?")
    #expect(last.informativeText == "notes.txt in Standings tie-break cannot be saved here: the workspace moved to Studio. Copy its text first.")
    #expect(last.buttons.map(\.title) == ["Keep editing", "Quit without saving"] && last.buttons.map(\.hasDestructiveAction) == [false, true])
    // With other editors not saved: the answer does not quit, the next question comes.
    let first = AppModel.quitMovedAlert([file, (path: "a/README.md", workspace: "Strava TOS workaround", reason: "Moving to Studio")], more: true)
    #expect(first.messageText == "Go on without saving 2 files?")
    #expect(
        first.informativeText == """
            notes.txt in Standings tie-break cannot be saved here: the workspace moved to Studio. Copy its text first.
            README.md in Strava TOS workaround cannot be saved here: the workspace is moving to Studio. Copy its text first.
            The other files that are not saved are asked about next.
            """)
    #expect(first.buttons.map(\.title) == ["Keep editing", "Go on without saving"] && first.buttons.map(\.hasDestructiveAction) == [false, true])
    #expect(!first.buttons.contains { $0.title.contains("Quit") }, "it does not quit")
    // The question of the editors that can be saved: its last button loses the text.
    let save = AppModel.quitAlert([(path: "README.md", workspace: "Strava TOS workaround")])
    #expect(save.buttons.map(\.title) == ["Keep editing", "Save and quit", "Quit without saving"])
    #expect(save.buttons.map(\.hasDestructiveAction) == [false, false, true])
    // A workspace that moves in.
    #expect(
        AppModel.cannotBeSaved("notes.txt", workspace: "Standings tie-break", reason: "Moving here from Studio")
            == "notes.txt in Standings tie-break cannot be saved here: the workspace is moving here from Studio. Copy its text first.")
}

@MainActor @Test func a963b_aWorkspaceThatMovesInIsAskedAboutInTheMovesWords() async throws {
    try await withA963 { bench in
        try await bench.edit("notes.txt", in: Fixture.chatWorkspaceID, typing: "mine\n")
        bench.put(.moving, comingIn: true)
        let movedAsked = A963Kept<[(path: String, workspace: String, reason: String)]>()
        bench.app.confirmQuitMoved = { files, more in
            movedAsked.values.append(files)
            #expect(!more)
            return .discard
        }
        bench.app.confirmQuit = { _ in
            Issue.record("no other editor to ask about")
            return .keepEditing
        }
        let quits = bench.app.mayQuit(then: {})
        #expect(quits)
        #expect(movedAsked.values.first?.map(\.reason) == ["Moving here from Studio"])
        #expect(movedAsked.values.first?.map(\.workspace) == ["Standings tie-break"])
        #expect(await bench.writes().isEmpty)
    }
}

@MainActor @Test func a963b_movedAndNotSavedThenKeepEditingOrQuitWithoutSavingOnTheSecondQuestion() async throws {
    try await withA963 { bench in
        try await bench.edit("notes.txt", in: Fixture.chatWorkspaceID, typing: "mine\n")
        try await bench.edit("README.md", in: a963Strava, typing: "more\n")
        bench.put(.moved)
        let movedAsked = A963Kept<Bool>()
        let asked = A963Kept<[(path: String, workspace: String)]>()
        let answer = A963Kept<AppModel.QuitChoice>()
        bench.app.confirmQuitMoved = { _, more in
            movedAsked.values.append(more)
            return .discard
        }
        bench.app.confirmQuit = { files in
            asked.values.append(files)
            return answer.values.last ?? .keepEditing
        }
        let quits = A963Kept<Int>()
        // "Keep editing" on the second question: the app stays, nothing is written; the next quit asks both again.
        answer.values = [.keepEditing]
        let stays = bench.app.mayQuit(then: { quits.values.append(1) })
        #expect(!stays)
        #expect(movedAsked.values == [true], "the first question says that another one follows")
        #expect(asked.values.first?.map(\.path) == ["README.md"])
        #expect(bench.editor?.isDirty == true)
        // "Quit without saving" on the second question: the app may quit, and nothing is written.
        answer.values = [.discard]
        let leaves = bench.app.mayQuit(then: { quits.values.append(1) })
        #expect(leaves)
        #expect(movedAsked.values == [true, true] && asked.values.count == 2)
        #expect(await bench.writes().isEmpty && quits.values.isEmpty)
        #expect(bench.disk.value["notes.txt"]?.text == "one\n" && bench.disk.value["README.md"]?.text == "readme\n")
    }
}

@MainActor @Test func a963b_anEditorWhoseWorkspaceStartsToMoveWhileTheFirstQuestionIsUpIsStillAskedAbout() async throws {
    try await withA963 { bench in
        try await bench.edit("notes.txt", in: Fixture.chatWorkspaceID, typing: "mine\n")
        try await bench.edit("README.md", in: a963Strava, typing: "more\n")
        bench.put(.moved)
        let asked = A963Kept<[(path: String, workspace: String)]>()
        // While the question about notes.txt is up, the app goes on: README.md's workspace starts to move.
        bench.app.confirmQuitMoved = { files, more in
            #expect(files.map(\.path) == ["notes.txt"] && more)
            bench.put(.moved, strava: .moving)
            return .discard
        }
        bench.app.confirmQuit = { files in
            asked.values.append(files)
            return .keepEditing
        }
        // README.md was not saved and not moving when the quit began: it is asked about, never dropped unasked.
        let stays = bench.app.mayQuit(then: {})
        #expect(!stays)
        #expect(asked.values.first?.map(\.path) == ["README.md"])
        #expect(await bench.writes().isEmpty)
    }
}
