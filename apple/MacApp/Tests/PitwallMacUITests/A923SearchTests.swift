import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A923: the Search tab of the dock (CONTRACTS-9.md section 4)
// in the fixture's dock window (`A905Scene`, never on the screen), its
// search joined to a host in memory that the test scripts, and driven with
// the keys and the clicks of a person. The window sets `Theme.style`: each
// test puts the default back at once, and takes its theme again only for a
// picture, with no wait in between (tasks/A921.md).

private let a923Shots = URL(fileURLWithPath: "/tmp/a923-shots")
private let scoreFight = Fixture.reviewFile
private let scoreTest = "web/lib/scoring/score-fight.test.ts"

// MARK: - A host in memory

/// A host of protocol `version` that keeps every command with the time it
/// came, answers each with `answer`, and holds those that `hold` picks
/// until `release`.
actor A923Host {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    let version: UInt32
    private var links: [Int: Link] = [:]
    private var newest = 0
    private(set) var commands: [(command: PWCommand, at: ContinuousClock.Instant)] = []
    private var answer: @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? = { _ in nil }
    private var holds: @Sendable (PWCommand) -> Bool = { _ in false }
    private var held: [(link: Int, command: PWCommand)] = []

    init(version: UInt32 = 2) {
        self.version = version
    }

    func set(answer: @escaping @Sendable (PWCommand) -> PWCommandResult.OneOf_Result?) { self.answer = answer }
    func hold(_ which: @escaping @Sendable (PWCommand) -> Bool) { holds = which }

    /// The held commands get their answers, as `answer` gives them now.
    func release() {
        holds = { _ in false }
        for item in held { reply(to: item.command, on: item.link) }
        held = []
    }

    /// The `search_files` that came, in order.
    var searches: [PWSearchFiles] {
        commands.compactMap { if case .searchFiles(let search)? = $0.command.body { search } else { nil } }
    }

    /// When the last `search_files` came.
    var lastSearchAt: ContinuousClock.Instant? {
        commands.last { if case .searchFiles? = $0.command.body { true } else { false } }?.at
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

    private func reply(to command: PWCommand, on link: Int) {
        var reply = PWHostMessage()
        reply.commandResult.commandID = command.commandID
        reply.commandResult.result = answer(command) ?? .done(PWDone())
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = version
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
        case .command(let command):
            commands.append((command, ContinuousClock.now))
            if holds(command) {
                held.append((link, command))
            } else {
                self.reply(to: command, on: link)
            }
            return
        case .unsubscribe, .keyProof, .pairRequest, .pairCancel, nil:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A923Dialer: TransportDialer {
    let host: A923Host
    func dial() async throws -> any Transport { A923Transport(host: host, link: await host.accept()) }
}

private struct A923Transport: Transport {
    let host: A923Host
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// A connection to `host`, once it is ready.
@MainActor
func a923Connect(_ host: A923Host) async throws -> Connection {
    let connection = Connection(
        dialer: A923Dialer(host: host), credentials: Credentials(deviceID: "device", token: "token", build: "test"),
        timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0]))
    await connection.start()
    try await a923Until("the connection is ready") { await connection.connectionVersion != nil }
    return connection
}

@MainActor
func a923Until(_ what: String, seconds: Int = 10, _ done: @MainActor () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while !(await done()) {
        guard ContinuousClock.now < deadline else {
            Issue.record("not in \(seconds) seconds: \(what)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

// MARK: - Answers

/// One line of an answer: its ranges are bytes of `text`.
func a923Line(_ number: UInt32, _ text: String, _ ranges: [(UInt32, UInt32)]) -> PWSearchLine {
    var line = PWSearchLine()
    line.line = number
    line.text = text
    line.ranges = ranges.map { start, end in
        var range = PWSearchRange()
        range.start = start
        range.end = end
        return range
    }
    return line
}

func a923File(_ path: String, _ lines: [PWSearchLine]) -> PWSearchFile {
    var file = PWSearchFile()
    file.path = path
    file.lines = lines
    return file
}

func a923Results(_ files: [PWSearchFile], matches: UInt32? = nil, lines: UInt32? = nil, fileCount: UInt32? = nil, complete: Bool = true) -> PWSearchResults {
    var results = PWSearchResults()
    results.files = files
    let given = files.reduce(0) { $0 + $1.lines.count }
    results.matchCount = matches ?? UInt32(files.reduce(0) { $0 + $1.lines.reduce(0) { $0 + $1.ranges.count } })
    results.lineCount = lines ?? UInt32(given)
    results.fileCount = fileCount ?? UInt32(files.count)
    results.complete = complete
    return results
}

/// The web's picture (`v11-search.png`): "competitionRank" in two files,
/// on this sample's lines.
func a923CompetitionRank() -> PWSearchResults {
    a923Results([
        a923File(
            scoreTest,
            [
                a923Line(3, "import { competitionRank, scoreFight } from \"./score-fight\";", [(9, 24)]),
                a923Line(6, "    assert.equal(competitionRank(9000, [9000, 9000, 4000]), 1);", [(17, 32)]),
                a923Line(7, "    assert.equal(competitionRank(4000, [9000, 9000, 4000]), 3);", [(17, 32)]),
            ]),
        a923File(
            scoreFight,
            [
                a923Line(13, "export function competitionRank(value: number, values: number[]): number {", [(16, 31)]),
                a923Line(21, "            const rank = competitionRank(member.steps, values);", [(25, 40)]),
            ]),
    ])
}

/// What a host answers to a search of `query`, from `table`; an empty result for any other.
func a923Answers(_ table: [String: PWSearchResults]) -> @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? {
    { command in
        guard case .searchFiles(let search)? = command.body else { return nil }
        return .searchResults(table[search.query] ?? a923Results([]))
    }
}

func a923Error(_ code: PWErrorCode, _ message: String) -> PWCommandResult.OneOf_Result {
    var error = PWError()
    error.code = code
    error.message = message
    return .error(error)
}

// MARK: - The scene

/// The fixture's dock window in `theme`, its Search joined to `host`, with
/// the Search tab in front. Its views keep the default theme until a picture.
@MainActor
final class A923Scene {
    let scene: A905Scene
    let host: A923Host
    let connection: Connection

    var window: NSWindow { scene.window }
    var dock: DockView { scene.dock }
    var controller: DockWindowController { scene.controller }
    var search: SearchController { controller.search ?? SearchController() }
    var view: SearchView { search.view }
    var list: SearchListView { view.list }

    init(theme: String = "graphite", host: A923Host = A923Host()) async throws {
        keepTheMainLoop()
        scene = try A905Scene(theme: theme)
        Theme.style = Theme.defaultStyle
        self.host = host
        try #require(scene.controller.search != nil)
        connection = try await a923Connect(host)
        let connection = connection
        // The sample answers no more: the host does, as the app's Search asks its host.
        search.sample = { nil }
        search.connection = { _ in connection }
        search.follow()
        dock.change { $0.add(SearchController.panelID) }
        layout()
    }

    func finish() async {
        await connection.stop()
        scene.finish()
    }

    func layout() { scene.root.layoutSubtreeIfNeeded() }

    /// The field has the keyboard: its editor is the window's first responder.
    var fieldHasKeyboard: Bool { view.field.hasKeyboard }

    /// Text typed into the field, as the keyboard types it, one key at a time.
    func type(_ text: String) throws {
        if !fieldHasKeyboard { #expect(window.makeFirstResponder(view.field)) }
        let editor = try #require(window.firstResponder as? NSTextView)
        for character in text { editor.insertText(String(character), replacementRange: editor.selectedRange()) }
    }

    /// Every character of the field gone, as ⌘A and ⌫ do.
    func clear() throws {
        if !fieldHasKeyboard { #expect(window.makeFirstResponder(view.field)) }
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.selectAll(nil)
        editor.deleteBackward(nil)
    }

    /// Waits until the list shows these files.
    func waitForFiles(_ paths: [String]) async throws {
        try await a923Until("the list shows \(paths)") { self.view.model.files.map(\.path) == paths }
        layout()
    }

    func event(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    /// ⇧⌘F, as AppKit gives a key equivalent to the key window first.
    func commandShiftF() throws {
        #expect(window.performKeyEquivalent(with: try event("F", code: 3, flags: [.command, .shift])))
        layout()
    }

    /// The picture of the window in its theme, taken with no wait.
    func picture(_ name: String) throws {
        NotificationCenter.default.post(name: StyleModel.didChange, object: scene.style)
        defer { Theme.style = Theme.defaultStyle }
        layout()
        list.display()
        try FileManager.default.createDirectory(at: a923Shots, withIntermediateDirectories: true)
        try scene.png().write(to: a923Shots.appendingPathComponent(name))
    }
}

@MainActor
private func withScene(theme: String = "graphite", host: A923Host = A923Host(), _ body: (A923Scene) async throws -> Void) async throws {
    let scene = try await A923Scene(theme: theme, host: host)
    do {
        try await body(scene)
    } catch {
        await scene.finish()
        throw error
    }
    await scene.finish()
}

// MARK: - The sample's search

@Test func a923_theSampleIsSearchedAsTheEngineSearchesBytesCaseAndOrder() {
    let files = [
        "b.ts": "Héllo RANK\n\tconst rank = 1;\n",
        "a.ts": "nothing here\n🏁 rankRank\r\n",
        "c.md": "no match",
        "a/z.ts": "a rank",
    ]
    let found = SearchSample.results(files, query: "  rank ")
    // In the byte order of the paths: "a.ts" < "a/z.ts" ("." is 0x2E, "/" 0x2F).
    #expect(found.files.map(\.path) == ["a.ts", "a/z.ts", "b.ts"])
    let flag = found.files[0].lines[0]
    // 🏁 is 4 bytes and the space 1: "rank" from 5 to 9, then "Rank" right after, not overlapping; the "\r" goes.
    #expect(flag.line == 2 && flag.text == "🏁 rankRank")
    #expect(flag.ranges.map { [$0.start, $0.end] } == [[5, 9], [9, 13]])
    let accented = found.files[2].lines[0]
    // "é" is 2 bytes: "RANK" from 7 to 11, found with no regard to case.
    #expect(accented.ranges.map { [$0.start, $0.end] } == [[7, 11]])
    #expect(found.files[2].lines.map(\.line) == [1, 2])
    #expect(found.matchCount == 5 && found.lineCount == 4 && found.fileCount == 3 && found.complete)
    // Below two characters once trimmed, nothing is searched.
    #expect(SearchSample.results(files, query: " r ").files.isEmpty && SearchSample.results(files, query: " r ").complete)

    // A long line is cut at a character boundary, and a match past the cut is counted but not given.
    let long = String(repeating: "é", count: 600) + " rank"
    let cut = SearchSample.results(["l.txt": long], query: "rank")
    #expect(cut.files[0].lines[0].cut && cut.files[0].lines[0].text.utf8.count == Limits.searchLineMaxBytes)
    #expect(cut.files[0].lines[0].ranges.isEmpty && cut.matchCount == 1)
    // At most `SEARCH_LINES_MAX` lines are given; every one is counted.
    let many = SearchSample.results(["m.txt": Array(repeating: "rank", count: 600).joined(separator: "\n")], query: "rank")
    #expect(many.files[0].lines.count == Limits.searchLinesMax && many.lineCount == 600)
}

@Test func a923_aLineShowsItsMatchesInUTF16AfterItsLeadingSpaces() {
    // Two tabs lead; "é" is 2 bytes and 1 unit, "🏁" 4 bytes and 2 units:
    // "🏁 rank" is bytes 5 to 14, the second "rank" 15 to 19, and 3 falls inside "é".
    let line = a923Line(9, "\t\té 🏁 rank(rank)", [(5, 14), (15, 19), (3, 14)])
    let shown = SearchListView.shown(line)
    #expect(shown.number == "9" && shown.text == "é 🏁 rank(rank)")
    let text = shown.text as NSString
    #expect(shown.marks == [NSRange(location: 2, length: 7), NSRange(location: 10, length: 4)])
    #expect(shown.marks.map { text.substring(with: $0) } == ["🏁 rank", "rank"])
    // A match that starts in the leading spaces is cut where the text starts.
    let indented = SearchListView.shown(a923Line(1, "    rank", [(2, 8)]))
    #expect(indented.text == "rank" && indented.marks == [NSRange(location: 0, length: 4)])
    // A range inside a character of two bytes is left out.
    #expect(SearchListView.shown(a923Line(1, "é rank", [(1, 3)])).marks.isEmpty)
}

// MARK: - Asking

@MainActor @Test func a923_typingAQueryAsksOnceAfterTheDebounceForTheSelectedWorkspace() async throws {
    try await withScene { scene in
        await scene.host.set(answer: a923Answers(["competitionRank": a923CompetitionRank()]))
        #expect(scene.dock.model.group(holding: SearchController.panelID)?.active == SearchController.panelID)
        try scene.type("competitionRank")
        let lastKey = ContinuousClock.now
        try await a923Until("the search was asked") { await scene.host.searches.count == 1 }
        let came = try #require(await scene.host.lastSearchAt)
        // Not before `SEARCH_DEBOUNCE` after the last key.
        #expect(came - lastKey >= .milliseconds(Int(Limits.searchDebounce * 1000) - 10))
        try await Task.sleep(for: .milliseconds(Int(Limits.searchDebounce * 1000) * 2))
        let searches = await scene.host.searches
        #expect(searches.count == 1, "one search for the 15 keys")
        #expect(searches.first?.query == "competitionRank" && searches.first?.workspaceID == Fixture.chatWorkspaceID)
        try await scene.waitForFiles([scoreTest, scoreFight])
    }
}

@MainActor @Test func a923_theCountsTheFilesAndTheLinesWithTheirMatchesShow() async throws {
    try await withScene { scene in
        await scene.host.set(answer: a923Answers(["competitionRank": a923CompetitionRank()]))
        try scene.type("competitionRank")
        try await scene.waitForFiles([scoreTest, scoreFight])
        let status = try #require(find(scene.view, SearchID.status) as? NSTextField)
        #expect(status.stringValue == "5 results in 2 files" && !status.isHidden)
        #expect(close(status.textColor, Theme.Review.mute))
        // Each file's head, then its lines, the second file `fileTop` under the first's last line.
        #expect(scene.list.rows.map(\.row) == [.file(0), .line(file: 0, line: 0), .line(file: 0, line: 1), .line(file: 0, line: 2), .file(1), .line(file: 1, line: 0), .line(file: 1, line: 1)])
        #expect(scene.list.rows.map(\.y) == [2, 30, 56, 82, 118, 146, 172])
        // The numbers and the texts without their leading spaces; each match in UTF-16 of that text.
        let shown = scene.list.shown.flatMap { $0 }
        #expect(shown.map(\.number) == ["3", "6", "7", "13", "21"])
        #expect(shown[1].text.hasPrefix("assert.equal("))
        for line in shown {
            #expect(line.marks.map { (line.text as NSString).substring(with: $0) } == ["competitionRank"])
        }
        // The field and the list sit where the web has them: the field `filterInset` in, the list `listInset`.
        let field = try #require(find(scene.view, SearchID.field))
        #expect(topFrame(field, in: scene.view).minX == Theme.Review.filterInset + Theme.Review.filterPaddingX + Theme.Review.filterIcon + Theme.Review.filterGap)
        #expect(topFrame(scene.list, in: scene.view).minX == Theme.Search.listInset)

        // More than the lines given, and a count that stopped: "+" and the note.
        var big = a923CompetitionRank()
        big.matchCount = 50_000
        big.fileCount = 1_234
        big.lineCount = 1_005
        big.complete = false
        await scene.host.set(answer: a923Answers(["competitionRank": a923CompetitionRank(), "competition": big]))
        try scene.clear()
        try scene.type("competition")
        try await a923Until("the counts of the second search") { status.stringValue == "50,000+ results in 1,234+ files" }
        scene.layout()
        #expect(scene.list.rows.last?.row == .note && scene.list.more == 1_000)
    }
}

@MainActor @Test func a923_aNewerQuerysAnswerReplacesAnOlderOneThatComesLate() async throws {
    try await withScene { scene in
        let older = a923Results([a923File("old.ts", [a923Line(1, "competition", [(0, 11)])])])
        await scene.host.set(answer: a923Answers(["competition": older, "competitionRank": a923CompetitionRank()]))
        await scene.host.hold { command in
            if case .searchFiles(let search)? = command.body { return search.query == "competition" }
            return false
        }
        try scene.type("competition")
        try await a923Until("the first search is on its way") { await scene.host.searches.count == 1 }
        try scene.type("Rank")
        try await scene.waitForFiles([scoreTest, scoreFight])
        // The answer of the older query comes now: it is dropped.
        await scene.host.release()
        try await Task.sleep(for: .milliseconds(300))
        #expect(scene.view.model.files.map(\.path) == [scoreTest, scoreFight])
        #expect(scene.view.model.status == "5 results in 2 files")
        #expect(await scene.host.searches.map(\.query) == ["competition", "competitionRank"])
    }
}

@MainActor @Test func a923_oneCharacterAsksNothingAndClearsTheList() async throws {
    try await withScene { scene in
        await scene.host.set(answer: a923Answers(["competitionRank": a923CompetitionRank()]))
        try scene.type("competitionRank")
        try await scene.waitForFiles([scoreTest, scoreFight])
        try scene.clear()
        try scene.type(" c ")
        // At once: no wait for the debounce, and nothing on the screen but the field.
        #expect(scene.view.model.files.isEmpty && scene.view.model.status.isEmpty)
        try await Task.sleep(for: .milliseconds(Int(Limits.searchDebounce * 1000) * 2))
        #expect(await scene.host.searches.count == 1)
        #expect(scene.list.rows.isEmpty)
    }
}

@MainActor @Test func a923_eachWorkspaceKeepsItsQueryAndAnotherWorkspacesLateAnswerIsDropped() async throws {
    // The app's dock host, wired as `AppModel` wires it: its Search asks the review's host.
    keepTheMainLoop()
    let host = A923Host()
    let other = a923Results([a923File("other.ts", [a923Line(1, "tied", [(0, 4)])])])
    await host.set { command in
        guard case .searchFiles(let search)? = command.body else { return nil }
        return .searchResults(search.workspaceID == Fixture.chatWorkspaceID ? a923CompetitionRank() : other)
    }
    let window = try FixtureDock.chat()
    let connection = try await a923Connect(host)
    window.connect(connection, review: true)
    let search = window.dock.search
    func type(_ text: String) throws {
        window.dock.bringTabForward(SearchController.panelID)
        if !search.view.field.hasKeyboard { #expect(search.view.window?.makeFirstResponder(search.view.field) == true) }
        let editor = try #require(search.view.window?.firstResponder as? NSTextView)
        for character in text { editor.insertText(String(character), replacementRange: editor.selectedRange()) }
    }
    do {
        #expect(search.key?.workspaceID == Fixture.chatWorkspaceID)
        try type("competitionRank")
        try await a923Until("the list of the first workspace") { search.view.model.files.map(\.path) == [scoreTest, scoreFight] }

        // Another workspace: its own empty field, nothing asked for it.
        window.work.railClick("ws-ide-rebuild")
        window.root.layoutSubtreeIfNeeded()
        #expect(search.key?.workspaceID == "ws-ide-rebuild" && search.view.query.isEmpty && search.view.model.files.isEmpty)
        await host.hold { command in
            if case .searchFiles(let search)? = command.body { return search.query == "tied" }
            return false
        }
        try type("tied")
        try await a923Until("the second workspace's search is on its way") { await host.searches.last?.workspaceID == "ws-ide-rebuild" }

        // Back: the first query again, asked again at once, and the late answer of the other workspace dropped.
        window.work.railClick(Fixture.chatWorkspaceID)
        window.root.layoutSubtreeIfNeeded()
        #expect(search.view.query == "competitionRank")
        try await a923Until("asked again") { await host.searches.count == 3 }
        #expect(await host.searches.map(\.query) == ["competitionRank", "tied", "competitionRank"])
        try await a923Until("the first workspace's list again") { search.view.model.files.map(\.path) == [scoreTest, scoreFight] }
        await host.release()
        try await Task.sleep(for: .milliseconds(300))
        #expect(search.view.model.files.map(\.path) == [scoreTest, scoreFight] && search.view.model.status == "5 results in 2 files")
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

// MARK: - A click and the keys

@MainActor @Test func a923_aClickOnALineOpensThatFileAtThatLine() async throws {
    try await withScene { scene in
        await scene.host.set(answer: a923Answers(["competitionRank": a923CompetitionRank()]))
        try scene.type("competitionRank")
        try await scene.waitForFiles([scoreTest, scoreFight])
        let point = try #require(scene.list.point(of: scoreFight, line: 21))
        let pointer = A905Pointer(window: scene.window)
        // The row under the pointer takes `tint`.
        try pointer.hover(at: point, in: scene.list)
        #expect(scene.list.hoveredRow == scene.list.row(at: point))
        try pointer.click(at: point, in: scene.list)
        scene.layout()
        let file = DockReviewHost.filePanelID(scoreFight)
        let chats = try scene.scene.groupID(holding: "chat:\(Fixture.chatIDs[0])")
        #expect(scene.dock.model.group(chats)?.active == file)
        let editor = try #require(scene.dock.panel(file)?.view as? EditorView)
        let code = try #require(find(editor, EditorID.code) as? CodeView)
        try await a923Until("the editor is at line 21") { code.cursorLine == 21 }
        // Another line of the same file: the open tab goes there.
        try pointer.click(at: try #require(scene.list.point(of: scoreFight, line: 13)), in: scene.list)
        scene.layout()
        try await a923Until("the editor is at line 13") { code.cursorLine == 13 }
        #expect(scene.dock.panel(file)?.view === editor)
    }
}

@MainActor @Test func a923_commandShiftFBringsTheTabForwardWithItsTextSelectedAndOpensItWhenClosed() async throws {
    try await withScene { scene in
        await scene.host.set(answer: a923Answers([:]))
        try scene.type("rank")
        let tools = try scene.scene.groupID(holding: "changes")
        scene.dock.change { $0.activate("changes") }
        // The keyboard elsewhere: the composer of the chat.
        scene.window.makeFirstResponder(nil)
        #expect(!scene.fieldHasKeyboard)

        try scene.commandShiftF()
        #expect(scene.dock.model.group(tools)?.active == SearchController.panelID)
        #expect(scene.fieldHasKeyboard)
        let editor = try #require(scene.window.firstResponder as? NSTextView)
        #expect(editor.selectedRange() == NSRange(location: 0, length: 4))

        // Closed, it opens again with the review's tabs.
        scene.dock.change { $0.close(SearchController.panelID) }
        scene.layout()
        #expect(scene.dock.model.group(holding: SearchController.panelID) == nil)
        scene.window.makeFirstResponder(nil)
        try scene.commandShiftF()
        #expect(scene.dock.model.group(holding: SearchController.panelID)?.id == tools)
        #expect(scene.dock.model.group(tools)?.active == SearchController.panelID)
        #expect(scene.fieldHasKeyboard && (scene.window.firstResponder as? NSTextView)?.selectedRange() == NSRange(location: 0, length: 4))
        #expect(scene.view.query == "rank")

        // A click on its tab gives it the keyboard too (it comes forward).
        scene.dock.change { $0.activate("files") }
        scene.window.makeFirstResponder(nil)
        try A905Pointer(window: scene.window).click(at: try scene.scene.tab(SearchController.panelID), in: scene.dock)
        scene.layout()
        #expect(scene.fieldHasKeyboard)
    }
}

@MainActor @Test func a923_theBarsFindInFilesDoesTheSame() async throws {
    try await withScene { scene in
        try scene.type("tied")
        scene.dock.change { $0.activate("checks") }
        scene.window.makeFirstResponder(nil)
        #expect(scene.window.performKeyEquivalent(with: try scene.event("P", code: 35, flags: [.command, .shift])))
        let palette = scene.controller.palette
        #expect(palette.isOpen)
        let item = try #require(palette.items.first { $0.label == "Search: Find in files" })
        #expect(item.keys == ["⇧", "⌘", "F"])
        let editor = try #require(scene.window.firstResponder as? NSTextView)
        editor.insertText("find in files", replacementRange: editor.selectedRange())
        #expect(palette.items.first?.label == "Search: Find in files")
        palette.runSelected()
        scene.layout()
        #expect(!palette.isOpen)
        #expect(scene.dock.model.group(holding: "checks")?.active == SearchController.panelID)
        #expect(scene.fieldHasKeyboard && (scene.window.firstResponder as? NSTextView)?.selectedRange() == NSRange(location: 0, length: 4))
    }
}

@MainActor @Test func a923_withNoWorkspaceTheBarHasNoFindInFilesAndTheTabSaysWhy() async throws {
    let root = URL(fileURLWithPath: "/private/tmp/a923-app-\(UUID().uuidString.prefix(8))")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "a923-app-\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let defaults = try #require(UserDefaults(suiteName: suite))
    let config = AppConfig(
        enginePath: root.appendingPathComponent("pitwalld"), toolPath: root.appendingPathComponent("pitwall"), hostsFile: root.appendingPathComponent("hosts.json"),
        localRoot: root)
    // The app is not started: no engine, no workspace.
    let (app, controller) = AppWindow.open(style: StyleModel(defaults: defaults), layouts: root.appendingPathComponent("dock")) {
        AppModel(config: config, tokens: A923Tokens(), defaults: defaults, dock: $0)
    }
    Theme.style = Theme.defaultStyle
    #expect(controller.palette.commands().contains { $0.title == "Search: Find in files" } == false)
    let search = try #require(controller.search)
    #expect(search.model.quiet == "Search comes with workspaces.")
    controller.showSearch()
    #expect(controller.dock.model.group(holding: SearchController.panelID)?.active == SearchController.panelID)
    #expect(find(search.view, SearchID.quiet)?.isHidden == false && find(search.view, SearchID.field)?.isHiddenOrHasHiddenAncestor == true)
    withExtendedLifetime(app) {}
}

// MARK: - Errors and old hosts

@MainActor @Test func a923_anErrorShowsUnderTheFieldAndKeepsTheList() async throws {
    try await withScene { scene in
        await scene.host.set { command in
            guard case .searchFiles(let search)? = command.body else { return nil }
            return search.query == "competitionRank" ? .searchResults(a923CompetitionRank()) : a923Error(.toolFailed, "git could not search")
        }
        try scene.type("competitionRank")
        try await scene.waitForFiles([scoreTest, scoreFight])
        try scene.type("X")
        let status = try #require(find(scene.view, SearchID.status) as? NSTextField)
        try await a923Until("the error shows") { status.stringValue == "The search failed: git could not search" }
        scene.layout()
        #expect(close(status.textColor, Theme.Review.mute) && !status.isHidden)
        // The last list stays under it.
        #expect(scene.view.model.files.map(\.path) == [scoreTest, scoreFight] && scene.list.rows.count == 7)
        try scene.picture("a923-error-graphite.png")
    }
}

@MainActor @Test func a923_aHostOfProtocolOneShowsTheUpdateLineInPlaceOfTheField() async throws {
    try await withScene(host: A923Host(version: 1)) { scene in
        let quiet = try #require(find(scene.view, SearchID.quiet) as? NSTextField)
        try await a923Until("the update line shows") { !quiet.isHidden }
        scene.layout()
        #expect(quiet.stringValue == "Update Pitwall on Home Mac to search its files.")
        #expect(find(scene.view, SearchID.field)?.isHiddenOrHasHiddenAncestor == true)
        #expect(find(scene.view, SearchID.list)?.isHidden == true)
        // ⇧⌘F brings the tab forward and gives no field the keyboard.
        scene.dock.change { $0.activate("changes") }
        try scene.commandShiftF()
        #expect(scene.dock.model.group(holding: "changes")?.active == SearchController.panelID && !scene.fieldHasKeyboard)
        scene.search.find("rank")
        try await Task.sleep(for: .milliseconds(100))
        #expect(await scene.host.searches.isEmpty, "a client never sends it on protocol 1")
        try scene.picture("a923-old-host-graphite.png")
    }
}

// MARK: - Pictures

@MainActor @Test func a923_picturesOfTheTabInEachTheme() async throws {
    for theme in ["graphite", "cursor", "clay"] {
        try await withScene(theme: theme) { scene in
            // Beyond 500 lines: 500 given over five files, 1,240 counted, and a count that stopped.
            let files = (0..<5).map { index in
                a923File(
                    "web/lib/scoring/part-\(index).ts",
                    (1...100).map { number in
                        let text = "    const rank\(number) = competitionRank(steps[\(number)], values);"
                        let ranges = SearchSample.matches(of: Array("rank".unicodeScalars), in: text).map { (UInt32($0.0), UInt32($0.1)) }
                        return a923Line(UInt32(number * 3), text, ranges)
                    })
            }
            let big = a923Results(files, matches: 2_480, lines: 1_240, fileCount: 31, complete: false)
            await scene.host.set(answer: a923Answers(["competitionRank": a923CompetitionRank(), "rank": big]))
            try scene.type("competitionRank")
            try await scene.waitForFiles([scoreTest, scoreFight])
            // The pointer over a line.
            try A905Pointer(window: scene.window).hover(at: try #require(scene.list.point(of: scoreFight, line: 13)), in: scene.list)
            try scene.picture("a923-results-\(theme).png")

            try scene.clear()
            try scene.type("rank")
            try await scene.waitForFiles(files.map(\.path))
            #expect(scene.view.model.status == "2,480+ results in 31+ files" && scene.list.more == 740)
            // The end of the list: its note.
            if let clip = scene.list.enclosingScrollView?.contentView {
                clip.scroll(to: CGPoint(x: 0, y: max(0, scene.list.frame.height - clip.bounds.height)))
                scene.list.enclosingScrollView?.reflectScrolledClipView(clip)
            }
            try scene.picture("a923-beyond-500-\(theme).png")

            try scene.clear()
            try scene.type("zebraQuartz")
            try await a923Until("no results") { scene.view.model.status == "No results" }
            try scene.picture("a923-none-\(theme).png")
        }
    }
}

/// A token store in memory, so that a test never touches the Keychain.
private final class A923Tokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}
