import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A1204 (CONTRACTS-12.md 10.5): the Settings page "Files and
// logs". Two hosts in memory that the test answers by hand, one command at
// a time, so an answer can come late, fail, or come for a host the page no
// longer shows: This Mac (the Local engine) and Home Mac. The list of
// `list_log_files` makes one group for each kind of 10.1 in its order; a
// chat's entries carry its title; Clear and Delete ask first and go to the
// row's host; the level and the retention go with `set_log_settings`; Open
// of This Mac's file goes to the editor, of Home Mac's into a read-only
// window fed by `read_log_file`. Never on the screen; nothing reaches a real
// host. The pictures are in /tmp/a1204-shots/.

private let a1204Shots = URL(fileURLWithPath: "/tmp/a1204-shots", isDirectory: true)
/// 2:23 PM, 22 November 2026, UTC.
private let a1204Now = Date(timeIntervalSince1970: 1_795_357_380)
private let a1204NowMs: UInt64 = 1_795_357_380_000
private let minute: UInt64 = 60_000

/// Two hosts in memory: each command waits in `sent` until the test answers it, unless `auto` answers it at once.
@MainActor
private final class A1204Hosts {
    struct Sent {
        let hostID: String
        let command: BNCommand.OneOf_Body
        let done: @MainActor (FilesSource.Answer) -> Void
    }

    var sent: [Sent] = []
    var hosts = [
        FilesHost(id: "local", name: "This Mac", isLocal: true, isReady: true),
        FilesHost(id: "home", name: "Home Mac", isLocal: false, isReady: true),
    ]
    var current: String? = "home"
    var titles: [String: [String: String]] = ["home": a1204Titles]
    /// Answers each command at once, as the fixture's host does; nil: the test answers.
    var auto: (@MainActor (String, BNCommand.OneOf_Body) -> FilesSource.Answer?)?

    var source: FilesSource {
        FilesSource(
            hosts: { [weak self] in self?.hosts ?? [] },
            current: { [weak self] in self?.current },
            chatTitles: { [weak self] hostID in self?.titles[hostID] ?? [:] },
            send: { [weak self] hostID, command, done in
                guard let self else { return }
                self.sent.append(Sent(hostID: hostID, command: command, done: done))
                if let answer = self.auto?(hostID, command) { done(answer) }
            })
    }

    /// The commands of one kind, with their host, in the order they were sent.
    func commands<T>(_ pick: (BNCommand.OneOf_Body) -> T?) -> [(hostID: String, value: T)] {
        sent.compactMap { sent in pick(sent.command).map { (sent.hostID, $0) } }
    }

    func answer(_ index: Int, _ answer: FilesSource.Answer) {
        sent[index].done(answer)
    }

    /// The index of the last command sent to `hostID` that `matches`.
    func last(_ hostID: String, _ matches: (BNCommand.OneOf_Body) -> Bool) -> Int? {
        sent.lastIndex { $0.hostID == hostID && matches($0.command) }
    }
}

private func isList(_ body: BNCommand.OneOf_Body) -> Bool {
    if case .listLogFiles = body { return true }
    return false
}

private func isSettings(_ body: BNCommand.OneOf_Body) -> BNSetLogSettings? {
    if case .setLogSettings(let set) = body { return set }
    return nil
}

private func isAction(_ body: BNCommand.OneOf_Body) -> BNLogFileAction? {
    if case .logFileAction(let action) = body { return action }
    return nil
}

private func isRead(_ body: BNCommand.OneOf_Body) -> BNReadLogFile? {
    if case .readLogFile(let read) = body { return read }
    return nil
}

private let a1204Titles = [
    "01JD4QK8": "Fix the login redirect",
    "01JD2M7C": "Tie-break rule for the leaderboard",
    "01JCZX3P": "Move CI to the new runners",
    "01JCWB9R": "Dock: drag a tab to split",
    "01JCQ1HT": "Release notes for 1.4",
]

private func a1204File(
    _ kind: String, _ path: String, size: UInt64, minutesAgo: UInt64, writing: Bool = false, files: UInt32 = 1, chat: String = "",
    root: String = "/opt/bastion"
) -> BNLogFile {
    var file = BNLogFile()
    file.kind = kind
    file.id = "\(kind):\(path)"
    file.path = "\(root)/\(path)"
    file.size = size
    file.modifiedMs = a1204NowMs - minutesAgo * minute
    file.writing = writing
    file.files = files
    file.chatID = chat
    file.clearable = FilesKind.logs.contains(kind)
    file.deletable = kind == "claude_debug"
    return file
}

private func a1204Retention(_ kind: String, days: UInt32 = 0, mb: UInt32 = 0) -> BNLogRetention {
    var retention = BNLogRetention()
    retention.kind = kind
    retention.keepDays = days
    retention.keepMb = mb
    return retention
}

/// Where This Mac's own engine keeps its files.
private let a1204LocalRoot = "/Users/marc/Library/Application Support/Bastion/local"

/// What a host with a few weeks of work keeps, by kind then path as the engine sends it. `service`: the name of the
/// engine's service, whose output files are named after it (10.1): `bastiond` on a host, `com.marclamy.bastion.local` for This
/// Mac's own engine, whose Keeper's are `com.marclamy.bastion.local.keeper`.
private func a1204List(root: String = "/opt/bastion", service: String = "bastiond", level: String = "info") -> BNLogFiles {
    let keeper = service == "bastiond" ? "keeper" : "\(service).keeper"
    var list = BNLogFiles()
    list.files = [
        a1204File("engine_log", "state/bastiond.log", size: 12_874_321, minutesAgo: 0, writing: true, root: root),
        a1204File("engine_err", "state/\(service).err.log", size: 18_432, minutesAgo: 3 * 1440 + 200, root: root),
        a1204File("engine_out", "state/\(service).out.log", size: 1_204, minutesAgo: 3 * 1440 + 200, root: root),
        a1204File("keeper_log", "state/keeper.log", size: 348_160, minutesAgo: 130, root: root),
        a1204File("keeper_err", "state/\(keeper).err.log", size: 2_816, minutesAgo: 3 * 1440 + 200, root: root),
        a1204File("keeper_out", "state/\(keeper).out.log", size: 412, minutesAgo: 3 * 1440 + 200, root: root),
        a1204File("claude_debug", "state/chats/01JCQ1HT/claude-1.txt", size: 912_384, minutesAgo: 6 * 1440, chat: "01JCQ1HT", root: root),
        a1204File("claude_debug", "state/chats/01JCZX3P/claude-3.txt", size: 2_211_840, minutesAgo: 1440 + 30, files: 3, chat: "01JCZX3P", root: root),
        a1204File("claude_debug", "state/chats/01JD2M7C/claude-2.txt", size: 1_250_112, minutesAgo: 125, files: 2, chat: "01JD2M7C", root: root),
        a1204File("claude_debug", "state/chats/01JD4QK8/claude-3.txt", size: 4_381_224, minutesAgo: 0, writing: true, files: 3, chat: "01JD4QK8", root: root),
        a1204File("claude_debug", "state/chats/01JD5ZZZ/claude-1.txt", size: 402_112, minutesAgo: 40, chat: "01JD5ZZZ", root: root),
        a1204File("terminal_log", "state/terminals/t-3b81c2", size: 6_291_456, minutesAgo: 12, files: 4, root: root),
        a1204File("terminal_log", "state/terminals/t-7f02aa", size: 524_288, minutesAgo: 2 * 1440, files: 1, root: root),
        a1204File("chat_journal", "state/chats/01JCQ1HT", size: 3_145_728, minutesAgo: 6 * 1440, files: 3, chat: "01JCQ1HT", root: root),
        a1204File("chat_journal", "state/chats/01JD4QK8", size: 9_437_184, minutesAgo: 0, writing: true, files: 7, chat: "01JD4QK8", root: root),
        a1204File("chat_journal", "state/chats/01JD2M7C", size: 5_242_880, minutesAgo: 125, files: 5, chat: "01JD2M7C", root: root),
        a1204File("database", "state/bastion.db", size: 48_312_320, minutesAgo: 0, writing: true, files: 2, root: root),
    ]
    list.totalBytes = list.files.reduce(0) { $0 + $1.size }
    list.diskFreeBytes = 212_431_872_000
    list.level = level
    list.retention = [
        a1204Retention("engine_log", mb: 50), a1204Retention("engine_err", mb: 50), a1204Retention("engine_out", mb: 50),
        a1204Retention("keeper_log", mb: 50), a1204Retention("claude_debug", days: 14),
    ]
    return list
}

private func a1204Answer(_ list: BNLogFiles) -> FilesSource.Answer { .success(.logFiles(list)) }

private func a1204Chunk(_ id: String, offset: UInt64, _ bytes: [UInt8], size: UInt64) -> FilesSource.Answer {
    var chunk = BNLogChunk()
    chunk.id = id
    chunk.offset = offset
    chunk.data = Data(bytes)
    chunk.size = size
    return .success(.logChunk(chunk))
}

/// What a test's closures keep: a closure of the main actor may not change a captured variable.
@MainActor
private final class A1204Kept<Value> {
    var values: [Value] = []
}

/// A feed on the two hosts, with the test's clock and the actions of this Mac recorded.
@MainActor
private final class A1204Bench {
    let hosts = A1204Hosts()
    let feed: FilesAndLogsFeed
    let opened = A1204Kept<URL>()
    let revealed = A1204Kept<URL>()
    let copied = A1204Kept<String>()
    let readings = A1204Kept<FilesReading>()

    init() {
        feed = FilesAndLogsFeed(source: hosts.source)
        feed.now = { a1204Now }
        let (opened, revealed, copied, readings) = (opened, revealed, copied, readings)
        feed.actions = FilesActions(
            open: { opened.values.append($0) }, reveal: { revealed.values.append($0) }, copy: { copied.values.append($0) },
            read: { reading, _ in readings.values.append(reading) })
    }

    /// The page shows, and Home Mac answers its list.
    func shownAtHome(_ list: BNLogFiles = a1204List()) throws {
        feed.appeared()
        let index = try #require(hosts.last("home", isList))
        hosts.answer(index, a1204Answer(list))
        #expect(feed.facts.phase == .shown)
    }

    func group(_ kind: String) -> FilesGroup? { feed.facts.groups.first { $0.id == kind } }
}

// MARK: - The list

@MainActor @Test func a1204_eachKindIsAGroupInTheOrderOf101WithItsTotalAndAChatsEntriesCarryItsTitle() throws {
    let bench = A1204Bench()
    bench.feed.appeared()
    // The page shows the window's host and asks it at once.
    #expect(bench.feed.facts.hostID == "home" && bench.feed.facts.phase == .reading)
    #expect(bench.hosts.commands { isList($0) ? true : nil }.map(\.hostID) == ["home"])
    let index = try #require(bench.hosts.last("home", isList))
    bench.hosts.answer(index, a1204Answer(a1204List()))
    let facts = bench.feed.facts
    #expect(facts.phase == .shown && facts.total == a1204List().totalBytes && facts.free == 212_431_872_000 && facts.level == "info")
    #expect(facts.groups.map(\.id) == [
        "engine_log", "engine_err", "engine_out", "keeper_log", "keeper_err", "keeper_out", "claude_debug", "terminal_log", "chat_journal", "database",
    ])
    #expect(facts.groups.map(\.kind.title) == [
        "Engine log", "Engine errors", "Engine output", "Keeper log", "Keeper errors", "Keeper output", "Claude debug files", "Terminal logs",
        "Chat journals", "Database",
    ])
    // Each total is the sum of its entries; a group of chats counts them.
    let debug = try #require(bench.group("claude_debug"))
    #expect(debug.total == 4_381_224 + 1_250_112 + 2_211_840 + 912_384 + 402_112)
    #expect(debug.summary == "5 chats · \(FilesFormat.size(debug.total))")
    #expect(bench.group("engine_log")?.summary == FilesFormat.size(12_874_321))
    // The entry written last first; a chat's title when the app knows it, the file under it; else the file name and
    // the chat's ID.
    #expect(debug.entries.map(\.name) == [
        "Fix the login redirect", "claude-1.txt", "Tie-break rule for the leaderboard", "Move CI to the new runners", "Release notes for 1.4",
    ])
    #expect(debug.entries.map(\.detail) == ["claude-3.txt · 3 files", "Chat 01JD5ZZZ", "claude-2.txt · 2 files", "claude-3.txt · 3 files", "claude-1.txt"])
    #expect(debug.entries.map(\.when) == ["now", "40m ago", "2h ago", "Yesterday", "6 days ago"])
    #expect(debug.entries.first?.writing == true)
    #expect(bench.group("engine_log")?.entries.map(\.name) == ["bastiond.log"])
    #expect(bench.group("terminal_log")?.entries.map(\.name) == ["t-3b81c2", "t-7f02aa"])
    #expect(bench.group("database")?.entries.first?.detail == "2 files")
    // The retention of 10.1: the engine's logs in MB, Claude's debug files in days, none for the others.
    // The Keeper's raw output has none of its own: it is cut at the engine log's size, and says so.
    #expect(facts.groups.map(\.keep) == [50, 50, 50, 50, nil, nil, 14, nil, nil, nil])
    #expect(facts.groups.map { $0.kind.keep } == [.megabytes, .megabytes, .megabytes, .megabytes, nil, nil, .days, nil, nil, nil])
    #expect(["keeper_err", "keeper_out"].allSatisfy { FilesKind(raw: $0).about.hasSuffix("Kept to the engine log's size.") })
    // Clear for the logs, Delete for the debug files; never for a journal, a terminal log or the database, whatever an
    // entry says; each of those says why.
    for kind in FilesKind.logs {
        #expect(bench.group(kind)?.entries.map(\.actions) == [[.clear]] && bench.group(kind)?.entries.first?.canOpen == true, "\(kind)")
    }
    #expect(bench.group("keeper_err")?.entries.map(\.name) == ["keeper.err.log"] && bench.group("keeper_out")?.entries.map(\.name) == ["keeper.out.log"])
    #expect(debug.entries.allSatisfy { $0.actions == [.delete] && $0.canOpen })
    var stubborn = a1204List()
    for index in stubborn.files.indices { (stubborn.files[index].clearable, stubborn.files[index].deletable) = (true, true) }
    bench.feed.reload()
    bench.hosts.answer(try #require(bench.hosts.last("home", isList)), a1204Answer(stubborn))
    for kind in ["terminal_log", "chat_journal", "database"] {
        let group = try #require(bench.group(kind))
        #expect(group.entries.allSatisfy { $0.actions.isEmpty && !$0.canOpen }, "\(kind)")
        #expect(group.kind.kept?.hasPrefix("Not deleted here") == true, "\(kind)")
    }
    // Home Mac is another host: nothing shows in Finder.
    #expect(bench.feed.facts.groups.flatMap(\.entries).allSatisfy { !$0.canReveal })
    // The groups of chats and terminals open on a click; the others always show their entries.
    #expect(bench.feed.facts.groups.map(\.expanded) == [true, true, true, true, true, true, false, false, false, true])
    bench.feed.toggle("claude_debug")
    #expect(bench.group("claude_debug")?.expanded == true)
}

@MainActor @Test func a1204_aKindWithNoFileSaysSoAndAKindTheAppDoesNotKnowComesLast() throws {
    let bench = A1204Bench()
    var list = a1204List()
    list.files.removeAll { $0.kind == "engine_out" }
    list.files.append(a1204File("voice_log", "state/voice.log", size: 2_048, minutesAgo: 5))
    try bench.shownAtHome(list)
    #expect(bench.group("engine_out")?.entries.isEmpty == true && bench.group("engine_out")?.keep == 50)
    #expect(bench.feed.facts.groups.last?.id == "voice_log")
    let other = try #require(bench.group("voice_log")?.entries.first)
    #expect(other.actions.isEmpty && !other.canOpen && other.name == "voice.log")
}

@MainActor @Test func a1204_sizesAndTimesForPeople() {
    // An empty file in figures, never "Zero KB".
    #expect(FilesFormat.size(0).hasPrefix("0 "))
    // Of 1024 × 1024 bytes, as the retention's MB and the reader's "last 16 MB" (A1206).
    #expect(FilesFormat.size(12_874_321) == ByteCountFormatter.string(fromByteCount: 12_874_321, countStyle: .memory))
    #expect(FilesFormat.when(modifiedMs: a1204NowMs - 3 * minute, writing: true, nowMs: a1204NowMs) == "now")
    #expect(FilesFormat.when(modifiedMs: a1204NowMs - 30_000, writing: false, nowMs: a1204NowMs) == "Just now")
    #expect(FilesFormat.when(modifiedMs: a1204NowMs - 59 * minute, writing: false, nowMs: a1204NowMs) == "59m ago")
    #expect(FilesFormat.when(modifiedMs: a1204NowMs - 1439 * minute, writing: false, nowMs: a1204NowMs) == "23h ago")
    #expect(FilesFormat.when(modifiedMs: a1204NowMs - 2 * 1440 * minute, writing: false, nowMs: a1204NowMs) == "2 days ago")
    // A clock of the host ahead of this Mac's.
    #expect(FilesFormat.when(modifiedMs: a1204NowMs + 5 * minute, writing: false, nowMs: a1204NowMs) == "Just now")
    #expect(FilesFormat.name("/opt/bastion/state/terminals/t-1/") == "t-1")
}

@MainActor @Test func a1204_aHostThatIsNotConnectedSaysSoAndIsReadOnceItIs() throws {
    let bench = A1204Bench()
    bench.hosts.hosts[1] = FilesHost(id: "home", name: "Home Mac", isLocal: false, isReady: false)
    bench.feed.appeared()
    #expect(bench.feed.facts.phase == .notConnected && bench.hosts.sent.isEmpty)
    bench.hosts.hosts[1] = FilesHost(id: "home", name: "Home Mac", isLocal: false, isReady: true)
    bench.feed.hostsChanged()
    #expect(bench.feed.facts.phase == .reading)
    let index = try #require(bench.hosts.last("home", isList))
    // A list that fails says so, with the host's words, until "Try again".
    bench.hosts.answer(index, .failure(DashboardCommandFailure("unknown command")))
    #expect(bench.feed.facts.phase == .failed("unknown command"))
    bench.feed.reload()
    bench.hosts.answer(try #require(bench.hosts.last("home", isList)), a1204Answer(a1204List()))
    #expect(bench.feed.facts.phase == .shown)
    // The page comes back: the list is read again, and shows meanwhile.
    bench.feed.disappeared()
    let reads = bench.hosts.commands { isList($0) ? true : nil }.count
    bench.feed.appeared()
    #expect(bench.hosts.commands { isList($0) ? true : nil }.count == reads + 1 && bench.feed.facts.phase == .shown)
    // No host at all.
    let none = A1204Bench()
    none.hosts.hosts = []
    none.feed.appeared()
    #expect(none.feed.facts.phase == .noHost)
}

// MARK: - One host at a time (A948b, 9.7 point 6)

@MainActor @Test func a1204_aReplyForAnotherHostIsDroppedAndAnActionShownForAnotherHostIsRefused() throws {
    let bench = A1204Bench()
    bench.feed.appeared()
    let homeRead = try #require(bench.hosts.last("home", isList))
    bench.feed.chooseHost("local")
    #expect(bench.feed.facts.hostID == "local" && bench.feed.facts.phase == .reading)
    // Home Mac's slow answer comes after the picker moved: dropped.
    bench.hosts.answer(homeRead, a1204Answer(a1204List()))
    #expect(bench.feed.facts.phase == .reading && bench.feed.facts.groups.isEmpty)
    let localRead = try #require(bench.hosts.last("local", isList))
    bench.hosts.answer(localRead, a1204Answer(a1204List(root: a1204LocalRoot, service: "com.marclamy.bastion.local")))
    #expect(bench.feed.facts.phase == .shown && bench.feed.facts.isLocal)
    let localLog = try #require(bench.group("engine_log")?.entries.first)
    #expect(localLog.hostID == "local" && localLog.canReveal)
    // This Mac's own engine and Keeper: their services' output files by the names the host sends.
    #expect(bench.group("engine_err")?.entries.map(\.name) == ["com.marclamy.bastion.local.err.log"])
    #expect(bench.group("engine_out")?.entries.map(\.name) == ["com.marclamy.bastion.local.out.log"])
    #expect(bench.group("keeper_err")?.entries.map(\.name) == ["com.marclamy.bastion.local.keeper.err.log"])
    #expect(bench.group("keeper_out")?.entries.map(\.name) == ["com.marclamy.bastion.local.keeper.out.log"])

    // Back to Home Mac, then to This Mac again: the answer of the first visit of This Mac is dropped too.
    bench.feed.chooseHost("home")
    bench.hosts.answer(try #require(bench.hosts.last("home", isList)), a1204Answer(a1204List()))
    let homeLog = try #require(bench.group("engine_log")?.entries.first)
    bench.feed.reload()
    let staleHome = try #require(bench.hosts.last("home", isList))
    bench.feed.chooseHost("local")
    bench.feed.chooseHost("home")
    var changed = a1204List()
    changed.level = "trace"
    bench.hosts.answer(staleHome, a1204Answer(changed))
    #expect(bench.feed.facts.phase == .reading)
    bench.hosts.answer(try #require(bench.hosts.last("home", isList)), a1204Answer(a1204List()))
    #expect(bench.feed.facts.level == "info")

    // A row drawn for This Mac, used on Home Mac's page: nothing happens, nothing is sent.
    let before = bench.hosts.sent.count
    bench.feed.ask(.clear, entry: localLog)
    #expect(bench.feed.facts.confirming == nil)
    bench.feed.open(localLog, tokens: .of("graphite"))
    bench.feed.reveal(localLog)
    bench.feed.copyPath(localLog)
    bench.feed.setLevel("debug", hostID: "local")
    bench.feed.setKeep(10, kind: "engine_log", hostID: "local")
    #expect(bench.hosts.sent.count == before)
    #expect(bench.opened.values.isEmpty && bench.revealed.values.isEmpty && bench.copied.values.isEmpty && bench.readings.values.isEmpty)

    // A question asked on Home Mac does not survive a change of machine.
    bench.feed.ask(.clear, entry: homeLog)
    #expect(bench.feed.facts.confirming?.entryID == homeLog.id)
    bench.feed.chooseHost("local")
    #expect(bench.feed.facts.confirming == nil)
    bench.feed.confirm()
    #expect(bench.hosts.commands(isAction).isEmpty)
}

@MainActor @Test func a1204_anOlderListNeverReplacesANewerOne() throws {
    let bench = A1204Bench()
    try bench.shownAtHome()
    bench.feed.reload()
    let read = try #require(bench.hosts.last("home", isList))
    bench.feed.setLevel("debug", hostID: "home")
    let set = try #require(bench.hosts.last("home") { isSettings($0) != nil })
    bench.hosts.answer(set, a1204Answer(a1204List(level: "debug")))
    #expect(bench.feed.facts.level == "debug" && !bench.feed.facts.levelBusy)
    // The read sent before the change answers last, with the level before it: dropped.
    bench.hosts.answer(read, a1204Answer(a1204List(level: "info")))
    #expect(bench.feed.facts.level == "debug")
}

// MARK: - Settings

@MainActor @Test func a1204_theLevelAndTheRetentionGoToTheHostAndComeBackWhenRefused() throws {
    let bench = A1204Bench()
    try bench.shownAtHome()
    #expect(FilesPageFacts.levels.map(\.label) == ["Error", "Warning", "Info", "Debug", "Trace"])
    #expect(FilesPageFacts.levels.map(\.value) == ["error", "warn", "info", "debug", "trace"])

    // The level shows at once, then the host's answer.
    bench.feed.setLevel("trace", hostID: "home")
    let sent = try #require(bench.hosts.commands(isSettings).last)
    #expect(sent.hostID == "home" && sent.value.level == "trace" && sent.value.retention.isEmpty)
    #expect(bench.feed.facts.level == "trace" && bench.feed.facts.levelBusy)
    // Refused: back to the host's level, with its reason.
    bench.hosts.answer(try #require(bench.hosts.last("home") { isSettings($0) != nil }), .failure(DashboardCommandFailure("level must be one of …")))
    #expect(bench.feed.facts.level == "info" && !bench.feed.facts.levelBusy && bench.feed.facts.levelError == "level must be one of …")
    // The same level again sends nothing.
    let count = bench.hosts.sent.count
    bench.feed.setLevel("info", hostID: "home")
    #expect(bench.hosts.sent.count == count)

    // The engine log in MB, its days as the host keeps them; Claude's debug files in days, their MB kept.
    var list = a1204List()
    list.retention[0].keepDays = 3
    let debugRetention = try #require(list.retention.firstIndex { $0.kind == "claude_debug" })
    list.retention[debugRetention].keepMb = 7
    bench.feed.reload()
    bench.hosts.answer(try #require(bench.hosts.last("home", isList)), a1204Answer(list))
    bench.feed.setKeep(200, kind: "engine_log", hostID: "home")
    #expect(bench.group("engine_log")?.keep == 200 && bench.group("engine_log")?.keepBusy == true)
    var answered = list
    answered.retention[0].keepMb = 200
    bench.hosts.answer(try #require(bench.hosts.last("home") { isSettings($0) != nil }), a1204Answer(answered))
    bench.feed.setKeep(0, kind: "claude_debug", hostID: "home")
    let settings = bench.hosts.commands(isSettings).suffix(2).map(\.value)
    #expect(settings.map { $0.hasLevel } == [false, false])
    #expect(settings.map(\.retention) == [
        [a1204Retention("engine_log", days: 3, mb: 200)], [a1204Retention("claude_debug", days: 0, mb: 7)],
    ])
    #expect(bench.group("engine_log")?.keep == 200 && bench.group("engine_log")?.keepBusy == false)
    // Refused: the field shows the host's value again, with the reason under the group.
    bench.hosts.answer(try #require(bench.hosts.last("home") { isSettings($0) != nil }), .failure(DashboardCommandFailure("not allowed")))
    #expect(bench.group("claude_debug")?.keep == 14 && bench.group("claude_debug")?.keepError == "not allowed")
    // A kind with no retention, or the value it has: nothing is sent.
    let now = bench.hosts.sent.count
    bench.feed.setKeep(5, kind: "database", hostID: "home")
    bench.feed.setKeep(5, kind: "keeper_err", hostID: "home")
    bench.feed.setKeep(200, kind: "engine_log", hostID: "home")
    #expect(bench.hosts.sent.count == now)
}

// MARK: - Clear and Delete

@MainActor @Test func a1204_clearAndDeleteAskFirstNameWhatGoesAndGoToTheRowsHost() throws {
    let bench = A1204Bench()
    try bench.shownAtHome()
    let log = try #require(bench.group("engine_log")?.entries.first)
    bench.feed.ask(.clear, entry: log)
    let question = try #require(bench.feed.facts.confirming)
    #expect(question.action == .clear && question.entryID == log.id && question.hostID == "home")
    #expect(question.text == "Clear bastiond.log? Its \(FilesFormat.size(12_874_321)) of lines go; the file stays and fills again.")
    // "Cancel" sends nothing.
    bench.feed.cancel()
    #expect(bench.feed.facts.confirming == nil && bench.hosts.commands(isAction).isEmpty)
    // An action the entry does not allow is not asked.
    bench.feed.ask(.delete, entry: log)
    #expect(bench.feed.facts.confirming == nil)

    let debug = try #require(bench.group("claude_debug")?.entries.first)
    bench.feed.ask(.delete, entry: debug)
    // Claude writes the newest of the 3 now: the host keeps it, so only the older ones are named (A1206).
    #expect(bench.feed.facts.confirming?.text == "Delete the 2 older Claude debug files of “Fix the login redirect”? The one Claude writes now stays.")
    // One file, of a chat the app does not know: by its ID.
    let unknown = try #require(bench.group("claude_debug")?.entries.first { $0.title == nil })
    bench.feed.ask(.delete, entry: unknown)
    #expect(bench.feed.facts.confirming?.text
        == "Delete the Claude debug file of chat 01JD5ZZZ (\(FilesFormat.size(402_112)))? The chat stays; Claude writes a new file at its next start.")
    bench.feed.ask(.delete, entry: debug)
    bench.feed.confirm()
    let sent = try #require(bench.hosts.commands(isAction).last)
    #expect(sent.hostID == "home" && sent.value.id == debug.id && !sent.value.clear)
    #expect(bench.feed.facts.entry(debug.id)?.busy == .delete && bench.feed.facts.confirming == nil)
    // The host's new list: the entry is gone.
    var after = a1204List()
    after.files.removeAll { $0.id == debug.id }
    bench.hosts.answer(try #require(bench.hosts.last("home") { isAction($0) != nil }), a1204Answer(after))
    #expect(bench.feed.facts.entry(debug.id) == nil && bench.group("claude_debug")?.entries.count == 4)

    // Clear refused: the row says why, and keeps its file.
    bench.feed.ask(.clear, entry: log)
    bench.feed.confirm()
    #expect(bench.hosts.commands(isAction).last?.value.clear == true)
    bench.hosts.answer(
        try #require(bench.hosts.last("home") { isAction($0) != nil }), .failure(DashboardCommandFailure("engine_log cannot be cleared while it is moved")))
    let refused = try #require(bench.feed.facts.entry(log.id))
    #expect(refused.busy == nil && refused.error == "engine_log cannot be cleared while it is moved" && refused.size == 12_874_321)
}

// MARK: - Open

@MainActor @Test func a1204_openShowAndCopyOnThisMacGoToTheEditorFinderAndThePasteboard() throws {
    let bench = A1204Bench()
    bench.hosts.current = "local"
    bench.feed.appeared()
    let root = a1204LocalRoot
    bench.hosts.answer(try #require(bench.hosts.last("local", isList)), a1204Answer(a1204List(root: root, service: "com.marclamy.bastion.local")))
    let log = try #require(bench.group("engine_log")?.entries.first)
    bench.feed.open(log, tokens: .of("graphite"))
    bench.feed.reveal(log)
    bench.feed.copyPath(log)
    #expect(bench.opened.values.map(\.path) == ["\(root)/state/bastiond.log"])
    #expect(bench.revealed.values.map(\.path) == ["\(root)/state/bastiond.log"])
    #expect(bench.copied.values == ["\(root)/state/bastiond.log"])
    #expect(bench.readings.values.isEmpty && bench.hosts.commands(isRead).isEmpty)
    // A journal is not opened as text.
    let journal = try #require(bench.group("chat_journal")?.entries.first)
    bench.feed.open(journal, tokens: .of("graphite"))
    #expect(bench.opened.values.count == 1)
}

@MainActor @Test func a1204_openOfAnotherHostsFileReadsItInPiecesIntoTheWindow() throws {
    let bench = A1204Bench()
    try bench.shownAtHome()
    let debug = try #require(bench.group("claude_debug")?.entries.first)
    bench.feed.open(debug, tokens: .of("graphite"))
    let reading = try #require(bench.readings.values.first)
    #expect(reading.hostID == "home" && reading.entryID == debug.id && reading.name == "Fix the login redirect" && reading.hostName == "Home Mac")
    #expect(bench.opened.values.isEmpty)
    // Copy path is the host's path; nothing shows in Finder for another host.
    bench.feed.copyPath(debug)
    bench.feed.reveal(debug)
    #expect(bench.copied.values == [debug.path] && bench.revealed.values.isEmpty)

    let text = A1204Kept<String>()
    reading.onText = { text.values.append($0) }
    reading.start()
    // "é" (C3 A9) cut between two pieces, "→" (E2 86 92) between the next two.
    let body: [UInt8] = Array("start ".utf8) + [0xC3, 0xA9] + Array(" ok ".utf8) + [0xE2, 0x86, 0x92] + Array(" end\n".utf8)
    let size = UInt64(body.count)
    let cuts = [7, 14, body.count]
    var offset = 0
    for cut in cuts {
        let asked = try #require(bench.hosts.commands(isRead).last)
        #expect(asked.hostID == "home" && asked.value.id == debug.id && asked.value.offset == UInt64(offset))
        #expect(reading.state == .reading)
        bench.hosts.answer(try #require(bench.hosts.last("home") { isRead($0) != nil }), a1204Chunk(debug.id, offset: UInt64(offset), Array(body[offset..<cut]), size: size))
        offset = cut
    }
    #expect(reading.state == .done && reading.received == size)
    #expect(text.values.joined() == "start é ok → end\n")
    #expect(text.values.allSatisfy { !$0.contains("\u{FFFD}") })
    #expect(bench.hosts.commands(isRead).count == 3)

    // Read again: from the top; a piece of the read before is dropped.
    reading.start()
    let stale = try #require(bench.hosts.last("home") { isRead($0) != nil })
    reading.start()
    bench.hosts.answer(stale, a1204Chunk(debug.id, offset: 0, Array("old".utf8), size: 3))
    #expect(reading.state == .reading && reading.received == 0)
    // A piece that was not asked for stops the read, with no text of it.
    let before = text.values.count
    bench.hosts.answer(try #require(bench.hosts.last("home") { isRead($0) != nil }), a1204Chunk(debug.id, offset: 9, Array("x".utf8), size: 10))
    #expect(reading.state == .failed("the host sent a piece that was not asked for") && text.values.count == before)
    // The host's refusal says why.
    reading.start()
    bench.hosts.answer(try #require(bench.hosts.last("home") { isRead($0) != nil }), .failure(DashboardCommandFailure("NOT_FOUND: no such log file")))
    #expect(reading.status == "Home Mac could not send it: NOT_FOUND: no such log file")
    // Closed: an answer that comes after is dropped.
    reading.start()
    let late = try #require(bench.hosts.last("home") { isRead($0) != nil })
    reading.close()
    bench.hosts.answer(late, a1204Chunk(debug.id, offset: 0, Array("late".utf8), size: 4))
    #expect(reading.received == 0)
}

/// A reading of Home Mac's engine log on `hosts`.
@MainActor
private func a1204Reading(_ hosts: A1204Hosts, size: UInt64) -> FilesReading {
    FilesReading(
        hostID: "home", hostName: "Home Mac", entryID: "engine_log:state/bastiond.log", kind: "engine_log", name: "bastiond.log",
        path: "/opt/bastion/state/bastiond.log", size: size, send: hosts.source.send)
}

@MainActor @Test func a1204_aFileThatGrowsWhileItIsReadIsReadToTheSizeOfTheFirstAnswer() throws {
    // A host whose file grows by 1,000 bytes at each answer, as bastiond.log does while the engine writes, or as a host
    // that says so without end.
    let hosts = A1204Hosts()
    let answers = A1204Kept<UInt64>()
    hosts.auto = { _, command in
        guard case .readLogFile(let read) = command else { return nil }
        let size = 2_500 + UInt64(answers.values.count) * 1_000
        answers.values.append(size)
        let count = Int(min(1_000, size - min(size, read.offset)))
        return a1204Chunk(read.id, offset: read.offset, Array(repeating: 0x61, count: count), size: size)
    }
    let reading = a1204Reading(hosts, size: 2_500)
    let text = A1204Kept<String>()
    reading.onText = { text.values.append($0) }
    reading.start()
    #expect(reading.state == .done && reading.size == 2_500 && reading.received == 2_500 && !reading.isCut)
    #expect(hosts.commands(isRead).map(\.value.offset) == [0, 1_000, 2_000])
    #expect(text.values.joined().utf8.count == 2_500)
    #expect(reading.status == "\(FilesFormat.size(2_500)) from Home Mac. Read-only.")
}

/// A host whose engine log is `size` bytes of `line` again and again; each answer at most LOG_READ_MAX_BYTES.
@MainActor
private func a1204LongLog(_ hosts: A1204Hosts, size: UInt64, line: [UInt8]) {
    // One read's bytes from any place of the line: an answer is a slice of it.
    let pattern = Array(Array(repeating: line, count: Limits.logReadMaxBytes / line.count + 2).joined())
    hosts.auto = { _, command in
        guard case .readLogFile(let read) = command else { return nil }
        let count = Int(min(UInt64(Limits.logReadMaxBytes), size - min(size, read.offset)))
        let phase = Int(read.offset % UInt64(line.count))
        return a1204Chunk(read.id, offset: read.offset, Array(pattern[phase..<phase + count]), size: size)
    }
}

@MainActor @Test func a1204_ofALargeFileOnlyTheLast16MBAreReadFromAWholeLineAndTheWindowSaysSo() throws {
    // 40 MiB of lines of 64 bytes.
    let size: UInt64 = 40 * 1_048_576
    let line = Array("2026-11-22T14:01:07.412Z  INFO bastiond::net: a line of the log…\n".utf8)
    let hosts = A1204Hosts()
    a1204LongLog(hosts, size: size, line: line)
    let reading = a1204Reading(hosts, size: size)
    let first = A1204Kept<String>()
    let bytes = A1204Kept<Int>()
    reading.onText = { piece in
        if first.values.isEmpty { first.values.append(piece) }
        bytes.values.append(piece.utf8.count)
    }
    reading.start()
    let from = size - Limits.logViewMaxBytes
    #expect(reading.state == .done && reading.isCut && reading.from == from && reading.received == size)
    // The list's size places the first ask: the last 16 MiB, piece after piece, and not one byte before or after.
    let offsets = hosts.commands(isRead).map(\.value.offset)
    #expect(offsets == (0..<16).map { from + UInt64($0 * Limits.logReadMaxBytes) })
    // The text starts at a whole line and holds the rest of the 16 MiB.
    let skipped = (line.count - Int(from % UInt64(line.count))) % line.count
    #expect(first.values.first?.hasPrefix("2026-11-22T14:01:07.412Z") == true)
    #expect(bytes.values.reduce(0, +) == Int(Limits.logViewMaxBytes) - skipped)
    #expect(Limits.logViewMaxBytes == 16_777_216 && FilesReading.viewMost == "16 MB")
    #expect(reading.status == "Showing the last 16 MB of \(FilesFormat.size(size)), from Home Mac. Read-only.")

    // The file grew since the list (30 MiB then, 40 now), or was small then: the first answer's size is the end, and
    // the read starts again 16 MiB before it.
    for listed: UInt64 in [30 * 1_048_576, 2_048] {
        let grown = A1204Hosts()
        a1204LongLog(grown, size: size, line: line)
        let again = a1204Reading(grown, size: listed)
        let start = A1204Kept<String>()
        again.onText = { piece in if start.values.isEmpty { start.values.append(String(piece.prefix(40))) } }
        again.start()
        #expect(start.values.first?.hasPrefix("2026-11-22T14:01:07.412Z") == true, "\(listed)")
        let asked = grown.commands(isRead).map(\.value.offset)
        #expect(asked.first == FilesReading.viewStart(listed) && Array(asked.dropFirst()) == offsets, "\(listed)")
        #expect(again.state == .done && again.from == from && again.size == size)
    }
}

/// A debug file's line as its host sends it (10.2): a line that may hold a secret is its time and level, then
/// `[redacted]`; any other as it is.
private func a1204Redacted(_ line: String) -> String {
    let words = ["header", "authorization", "bearer", "basic ", "api-key", "api_key", "apikey", "x-api-key", "cookie", "token", "secret", "password", "oauth"]
    guard words.contains(where: line.lowercased().contains), let level = line.range(of: "] ") else { return line }
    return String(line[..<level.upperBound]) + "[redacted]"
}

/// A start's debug file of `count` lines: an MCP server's options with its token now and then, short lines between.
private func a1204DebugLines(_ count: Int, token: String) -> [String] {
    (0..<count).map { n in
        let time = "2026-11-22T14:\(String(format: "%02d:%02d.%03d", n / 6_000 % 60, n / 100 % 60, n * 37 % 1000))Z [DEBUG] "
        return n % 20 == 4
            ? time + "MCP server \"linear\": HTTP transport options: {\"url\":\"https://mcp.linear.app/mcp\",\"headers\":{\"Authorization\":\"Bearer \(token)\"}}"
            : time + "Hooks: step \(n) ok"
    }
}

/// A host that reads a Claude debug file as the engine does (10.2): `text` is its redacted text, and the offsets and
/// the size count its bytes. From the offset: the rest of the line there, then whole lines while the piece is at most
/// `most` bytes; the answer echoes the offset.
@MainActor
private func a1204DebugHost(_ hosts: A1204Hosts, text: [UInt8], most: Int) {
    hosts.auto = { _, command in
        guard case .readLogFile(let read) = command else { return nil }
        let size = UInt64(text.count)
        let start = Int(min(size, read.offset))
        guard let first = text[start...].firstIndex(of: 0x0A) else { return a1204Chunk(read.id, offset: read.offset, [], size: size) }
        var end = first + 1
        let limit = min(text.count, start + most)
        if end < limit, let last = text[end..<limit].lastIndex(of: 0x0A) { end = last + 1 }
        return a1204Chunk(read.id, offset: read.offset, Array(text[start..<end]), size: size)
    }
}

/// A reading of a Claude debug file of Home Mac on `hosts`, of `size` bytes in the list.
@MainActor
private func a1204DebugReading(_ hosts: A1204Hosts, size: UInt64) -> FilesReading {
    FilesReading(
        hostID: "home", hostName: "Home Mac", entryID: "claude_debug:state/chats/01JD4QK8/claude-3.txt", kind: "claude_debug",
        name: "Fix the login redirect", path: "/opt/bastion/state/chats/01JD4QK8/claude-3.txt", size: size, send: hosts.source.send)
}

@MainActor @Test func a1204_aDebugFileIsReadAsItsRedactedTextAtTheOffsetsOfThatText() throws {
    // A redacted line is shorter than the line: the offsets and the size are those of the redacted text (10.2), and
    // each next ask is the offset before plus the bytes that came.
    let token = "sk-ant-oat01-" + String(repeating: "Qx7vR2mT9pLk", count: 24)
    let lines = a1204DebugLines(90, token: token)
    let file = Array((lines.joined(separator: "\n") + "\n").utf8)
    let redacted = lines.map { a1204Redacted($0) + "\n" }.joined()
    let hosts = A1204Hosts()
    a1204DebugHost(hosts, text: Array(redacted.utf8), most: 900)
    let reading = a1204DebugReading(hosts, size: UInt64(file.count))
    let text = A1204Kept<String>()
    let pieces = A1204Kept<Int>()
    reading.onText = {
        text.values.append($0)
        pieces.values.append($0.utf8.count)
    }
    reading.start()
    #expect(reading.state == .done && !reading.isCut)
    // Every line once, in its order, redacted.
    let shown = text.values.joined()
    #expect(shown == redacted)
    #expect(!shown.contains(token) && shown.contains("Z [DEBUG] [redacted]\n"))
    let size = UInt64(redacted.utf8.count)
    #expect(size < UInt64(file.count) && reading.size == size && reading.received == size)
    #expect(reading.status == "\(FilesFormat.size(size)) from Home Mac. Read-only. A line that may hold a secret shows as [redacted].")
    // Pieces of whole lines, shorter than a read, each asked at the end of the one before.
    #expect(pieces.values.count > 1)
    let asked = hosts.commands(isRead).map(\.value.offset)
    #expect(asked == pieces.values.dropLast().reduce(into: [UInt64(0)]) { $0.append($0[$0.count - 1] + UInt64($1)) })

    // An answer at another offset than the one asked is refused, of a debug file as of a log.
    for kind in ["claude_debug", "engine_log"] {
        let other = A1204Hosts()
        other.auto = { _, command in
            guard case .readLogFile(let read) = command else { return nil }
            return a1204Chunk(read.id, offset: read.offset + 3, Array("line\n".utf8), size: 20 * 1_048_576)
        }
        let log = kind == "claude_debug" ? a1204DebugReading(other, size: 20 * 1_048_576) : a1204Reading(other, size: 20 * 1_048_576)
        log.start()
        #expect(log.state == .failed("the host sent a piece that was not asked for"), "\(kind)")
    }
}

@MainActor @Test func a1204_ofALargeDebugFileTheLast16MBOfItsRedactedTextAreReadFromAWholeLine() throws {
    // Above 16 MiB once redacted, and larger in the list, which gives the size of the file: the first answer's size
    // (of the redacted text) places the read again, 16 MiB before it.
    let token = "sk-ant-oat01-" + String(repeating: "Qx7vR2mT9pLk", count: 24)
    let lines = a1204DebugLines(200, token: token)
    let repeats = 3_000
    let fileSize = UInt64((lines.joined(separator: "\n") + "\n").utf8.count * repeats)
    let pattern = Array(lines.map { a1204Redacted($0) + "\n" }.joined().utf8)
    var redacted: [UInt8] = []
    redacted.reserveCapacity(pattern.count * repeats)
    for _ in 0..<repeats { redacted += pattern }
    let size = UInt64(redacted.count)
    try #require(size > Limits.logViewMaxBytes + 1_048_576 && fileSize > size + 1_048_576)
    let hosts = A1204Hosts()
    a1204DebugHost(hosts, text: redacted, most: Limits.logReadMaxBytes)
    let reading = a1204DebugReading(hosts, size: fileSize)
    let text = A1204Kept<String>()
    reading.onText = { text.values.append($0) }
    reading.start()
    let from = size - Limits.logViewMaxBytes
    #expect(reading.state == .done && reading.isCut && reading.from == from && reading.size == size && reading.received == size)
    let asked = hosts.commands(isRead).map(\.value.offset)
    #expect(Array(asked.prefix(2)) == [fileSize - Limits.logViewMaxBytes, from])
    // The line cut at the start is left out: the text starts at the next whole line and runs to the end.
    let rest = try #require(redacted[Int(from)...].firstIndex(of: 0x0A))
    let shown = text.values.joined()
    #expect(shown.utf8.count == redacted.count - rest - 1)
    #expect(shown.utf8.elementsEqual(redacted[(rest + 1)...]))
    #expect(shown.hasPrefix("2026-11-22T14:") && !shown.contains(token))
    #expect(reading.status == "Showing the last 16 MB of \(FilesFormat.size(size)), from Home Mac. Read-only. A line that may hold a secret shows as [redacted].")
}

@MainActor @Test func a1204_theUTF8OfAPieceEndsOnAWholeCharacter() {
    #expect(FilesReading.whole(Array("abc".utf8)) == 3)
    #expect(FilesReading.whole([0x61, 0xC3]) == 1)
    #expect(FilesReading.whole([0x61, 0xC3, 0xA9]) == 3)
    #expect(FilesReading.whole([0x61, 0xE2, 0x86]) == 1)
    #expect(FilesReading.whole([0x61, 0xF0, 0x9F, 0x98]) == 1)
    #expect(FilesReading.whole([0x61, 0xF0, 0x9F, 0x98, 0x80]) == 5)
    #expect(FilesReading.whole([]) == 0)
    // Bytes that are no UTF-8 at all are given as they are (they show as a replacement character).
    #expect(FilesReading.whole([0x80, 0x80, 0x80, 0x80, 0x80]) == 5)
}

@MainActor @Test func a1204_theWindowOfARemoteFileIsReadOnlyMonospacedAndSearchable() throws {
    let hosts = A1204Hosts()
    let lines = (1...40).map { n in
        "2026-11-22T14:\(String(format: "%02d", n % 60)):07.412Z  INFO bastiond::chat: start chat=01JD4QK8 step=\(["workspace", "spawn", "hooks", "checkpoint", "mcp", "first reply"][n % 6]) ms=\(n * 37)"
    }
    let file = Array((lines.joined(separator: "\n") + "\n").utf8)
    hosts.auto = { _, command in
        guard case .readLogFile(let read) = command else { return nil }
        let start = Int(read.offset)
        let end = min(file.count, start + 1_000)
        return a1204Chunk(read.id, offset: read.offset, Array(file[start..<end]), size: UInt64(file.count))
    }
    let reading = a1204Reading(hosts, size: UInt64(file.count))
    _ = NSApplication.shared
    let window = FilesReaderWindow(reading: reading, tokens: .of("graphite"))
    reading.start()
    #expect(reading.state == .done)
    #expect(window.textView.string == String(decoding: file, as: UTF8.self))
    #expect(!window.textView.isEditable && window.textView.isSelectable && window.textView.usesFindBar)
    #expect(window.textView.font?.isFixedPitch == true)
    #expect(window.window?.title == "bastiond.log" && window.window?.subtitle == "Home Mac · /opt/bastion/state/bastiond.log")
    #expect(window.window?.isVisible == false)
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    #expect(window.statusLine.stringValue == "\(FilesFormat.size(UInt64(file.count))) from Home Mac. Read-only.")
    // Read again: the text is not doubled.
    reading.start()
    #expect(window.textView.string == String(decoding: file, as: UTF8.self))
    // Every theme is dark but the ones the owner makes light: the window takes the theme's light.
    #expect(window.window?.appearance?.name == .darkAqua)
    #expect(FilesReaderWindow(reading: reading, tokens: try a1204LightTokens()).window?.appearance?.name == .aqua)
    window.close()
}

// MARK: - The page in the window

/// A Settings window at Files and logs that never comes on the screen, on a style model with defaults of its own,
/// its page fed by `feed`.
@MainActor
private final class A1204Window {
    let suite = "bastion.test.a1204.window.\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(theme: String, custom: ThemeCustom? = nil, feed: FilesAndLogsFeed?) throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        if let custom { style.setCustom(custom, for: theme) }
        let groups = SettingsPage.groups.map { group in group.map { $0.id == .files ? SettingsPage.filesPage { _ in feed } : $0 } }
        controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
        controller.model.page = .files
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The window as a PNG once SwiftUI took in the changes, also kept in `/tmp/a1204-shots/` as `name`.
    @discardableResult
    func shot(_ name: String, size: NSSize? = nil) throws -> Data {
        settle()
        let png = try controller.picture(size: size)
        try FileManager.default.createDirectory(at: a1204Shots, withIntermediateDirectories: true)
        try png.write(to: a1204Shots.appendingPathComponent(name))
        return png
    }

    /// The whole page in one picture: the window as tall as the page's scrolled text, with the room under it that the
    /// window keeps.
    @discardableResult
    func shotOfThePage(_ name: String) throws -> Data {
        controller.window?.setContentSize(NSSize(width: SettingsMetrics.width, height: A1204Window.tall))
        settle()
        let content = try #require(controller.window?.contentView)
        let page = try #require(Self.scrolls(in: content).max { $0.height < $1.height })
        let room = A1204Window.tall - page.visible
        return try shot(name, size: NSSize(width: SettingsMetrics.width, height: page.height + room))
    }

    /// The page with `row` brought into view, as the command bar does. The scroll comes in a later turn of the main
    /// queue: the test waits with `await`, which a run of the run loop inside this turn does not give.
    @discardableResult
    func shot(_ name: String, showing row: String) async throws -> Data {
        // At the window's own size first: a page that fits needs no scroll.
        controller.window?.setContentSize(NSSize(width: SettingsMetrics.width, height: SettingsMetrics.height))
        settle()
        // A short flash, its wash faded before the picture.
        model.flashTime = .milliseconds(100)
        model.show(page: .files, row: row)
        try await waitUntil("the flash is over", seconds: 30, every: .milliseconds(50)) { self.model.flash == nil }
        try await Task.sleep(for: .seconds(1))
        return try shot(name)
    }

    private func settle() {
        for _ in 0..<3 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            controller.window?.contentView?.layoutSubtreeIfNeeded()
        }
    }

    /// Taller than the page: its text is laid out whole.
    private static let tall: CGFloat = 4_000

    /// The scroll views under `view`: the height of their text, and of what they show of it.
    private static func scrolls(in view: NSView) -> [(height: CGFloat, visible: CGFloat)] {
        let own = (view as? NSScrollView).flatMap { scroll in scroll.documentView.map { [($0.frame.height, scroll.contentView.bounds.height)] } } ?? []
        return own + view.subviews.flatMap { scrolls(in: $0) }
    }
}

/// Graphite made light by the owner on the Theme page: its six colors changed.
private let a1204Light = ThemeCustom(colors: [
    .window: RGB(red: 0xf3, green: 0xf2, blue: 0xef), .sheet: RGB(red: 0xfb, green: 0xfa, blue: 0xf8), .raised: RGB(red: 0xe6, green: 0xe4, blue: 0xdf),
    .text: RGB(red: 0x1f, green: 0x1e, blue: 0x1c), .soft: RGB(red: 0x64, green: 0x62, blue: 0x5d), .accent: RGB(red: 0x9a, green: 0x6b, blue: 0x2c),
])

/// The tokens of Graphite made light.
private func a1204LightTokens() throws -> StyleTokens {
    StyleTokens(ThemeLook(try #require(Themes.named("graphite")), custom: a1204Light))
}

/// The themes of the pictures: Graphite, and Graphite made light.
private let a1204Themes: [(theme: String, custom: ThemeCustom?, name: String)] = [("graphite", nil, "graphite"), ("graphite", a1204Light, "light")]

/// A bench whose hosts answer at once with the sample: what the pictures show.
@MainActor
private func a1204Sample() -> A1204Bench {
    let bench = A1204Bench()
    bench.hosts.auto = { hostID, command in
        if case .listLogFiles = command {
            return a1204Answer(hostID == "local" ? a1204List(root: a1204LocalRoot, service: "com.marclamy.bastion.local") : a1204List())
        }
        return nil
    }
    return bench
}

@MainActor @Test func a1204_thePageIsAfterMachinesAndTheSearchFindsItsRows() throws {
    let all = Array(SettingsPage.groups.joined()).map(\.id)
    let machines = try #require(all.firstIndex(of: .machines))
    #expect(all[machines + 1] == .files)
    #expect(SettingsPage.files.isBuilt && SettingsPage.files.label == "Files and logs" && SettingsPage.files.glyph == .fileText)
    // Its glyph draws inside Lucide's grid.
    var pen = SettingsPen(rect: CGRect(x: 0, y: 0, width: 24, height: 24))
    SettingsGlyph.fileText.drawSection(&pen)
    let bounds = pen.path.boundingRect
    #expect(!pen.path.isEmpty && bounds.minX >= 1 && bounds.minY >= 1 && bounds.maxX <= 23 && bounds.maxY <= 23)

    let bench = a1204Sample()
    let window = try A1204Window(theme: "graphite", feed: bench.feed)
    defer { window.finish() }
    let model = window.model
    #expect(model.sidebar.joined().map(\.id).contains(.files) && model.current.id == .files)
    model.query = "log level"
    #expect(model.results?.first { $0.page.id == .files }?.rows.map(\.id) == [FilesPageRows.level])
    model.query = "free space"
    #expect(model.results?.first { $0.page.id == .files }?.rows.map(\.id) == [FilesPageRows.disk])
    model.query = "claude debug"
    #expect(model.results?.first { $0.page.id == .files }?.rows.map(\.label) == ["Claude debug files"])
    try window.shot("a1204-search-claude-debug-graphite.png")
    model.query = ""
}

@MainActor @Test func a1204_aPictureWithNoAppSaysNoMachineYet() throws {
    let window = try A1204Window(theme: "graphite", feed: nil)
    defer { window.finish() }
    let png = try window.shot("a1204-no-app.png")
    #expect(!png.isEmpty)
}

@MainActor @Test func a1204_thePageOfTheAppReadsItsHosts() async throws {
    // The real app's feed, with no host yet: one feed for the app, and the page says there is no machine.
    let root = URL(fileURLWithPath: "/tmp/pw-a1204-\(UUID().uuidString.prefix(8))")
    let suite = "bastion.test.a1204.\(UUID().uuidString)"
    defer {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let app = AppModel(
        config: AppConfig(
            enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
            hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
        tokens: A1204NoTokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dockHost())
    let feed = FilesAndLogsFeed.of(app)
    #expect(FilesAndLogsFeed.of(app) === feed)
    feed.appeared()
    #expect(feed.facts.phase == .noHost && feed.facts.hosts.isEmpty)
    feed.disappeared()
    await app.stop()
}

private struct A1204NoTokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { nil }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor @Test func a1204_picturesOfThePageInTwoThemes() async throws {
    // Every theme of the app is dark (Themes.swift); the owner can make one light on the Theme page.
    for (theme, custom, name) in a1204Themes {
        let bench = a1204Sample()
        let window = try A1204Window(theme: theme, custom: custom, feed: bench.feed)
        defer { window.finish() }
        try window.shot("a1204-files-\(name).png")
        #expect(bench.feed.facts.phase == .shown && bench.feed.facts.hostID == "home")
        // The whole page: every group open.
        for kind in ["claude_debug", "terminal_log", "chat_journal"] { bench.feed.toggle(kind) }
        try window.shotOfThePage("a1204-files-\(name)-full.png")
        // Delete of a chat's debug files, asked in its row.
        let debug = try #require(bench.group("claude_debug")?.entries.first)
        bench.feed.ask(.delete, entry: debug)
        try await window.shot("a1204-delete-\(name).png", showing: FilesPageRows.kind("claude_debug"))
        bench.feed.cancel()
        // This Mac, from the top: its own engine's output files by their names; Show in Finder is in each row's menu.
        bench.feed.chooseHost("local")
        try await window.shot("a1204-files-\(name)-this-mac.png", showing: FilesPageRows.disk)
    }
}

/// A busy host's engine log of `bytes` or a little more, as bastiond writes it at INFO: whole lines, a third of a
/// second or so apart, from 21 Nov at 18:43 UTC: its last line is a minute before the pictures' now.
private func a1204EngineLog(bytes: Int) -> [UInt8] {
    let said: [(level: String, target: String, message: (Int) -> String)] = [
        ("INFO", "bastion_net::conn", { "a device connected device=iphone-4f2a protocol=2 resume=\($0 % 2 == 0)" }),
        ("INFO", "bastion_work::chats", { "a turn began chat=01JD4QK8 agent=claude account=work queue=\($0 % 3)" }),
        ("INFO", "bastion_work::chats::steps", { "a start of Claude chat=01JD4QK8 ms=\(2_400 + $0 % 2_900) slowest=mcp" }),
        ("INFO", "bastion_work::chats", { "a call of an outside tool chat=01JD4QK8 server=github tool=search_code ms=\(90 + $0 % 700) outcome=ok" }),
        ("INFO", "bastion_work::checkpoint", { "a checkpoint was made workspace=w-3b81c2 n=\(40 + $0 % 60) files=\($0 % 17) ms=\(40 + $0 % 90)" }),
        ("INFO", "bastion_work::chats", { "a turn ended chat=01JD4QK8 status=completed ms=\(8_000 + $0 % 52_000) tokens_out=\(300 + $0 % 4_000)" }),
        ("INFO", "bastion_term::keeper", { "a terminal was resized terminal=t-3b81c2 cols=\(120 + $0 % 40) rows=\(36 + $0 % 12)" }),
        ("INFO", "bastion_work::inventory", { "a server is ready server=linear tools=\(20 + $0 % 5)" }),
        ("INFO", "bastion_net::push", { _ in "a notification was sent device=iphone-4f2a kind=turn_done" }),
        ("INFO", "bastion_work::usage", { "the usage of an account was read account=work five_hour=\($0 % 90) weekly=\($0 % 40)" }),
        ("WARN", "bastion_work::chats::steps", { "a slow start chat=01JD2M7C ms=\(15_100 + $0 % 4_000) slowest=mcp cause=\"MCP server linear\"" }),
        ("INFO", "bastion_net::conn", { "a device left device=iphone-4f2a after_ms=\(30_000 + $0 % 900_000)" }),
    ]
    // Most lines are the first ten; a slow start now and then.
    let order = [0, 1, 2, 3, 3, 4, 3, 5, 6, 1, 3, 3, 7, 5, 8, 9, 1, 3, 4, 5, 10, 11]
    func two(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
    var out: [UInt8] = []
    out.reserveCapacity(bytes + 400)
    var ms = 18 * 3_600_000 + 43 * 60_000
    var n = 0
    while out.count < bytes {
        let line = said[order[n % order.count]]
        let (day, rest) = (21 + ms / 86_400_000, ms % 86_400_000)
        let micros = String(rest % 1_000 * 1_000 + n * 37 % 1_000)
        let time = "2026-11-\(day)T\(two(rest / 3_600_000)):\(two(rest / 60_000 % 60)):\(two(rest / 1_000 % 60)).\(String(repeating: "0", count: 6 - micros.count))\(micros)Z"
        out += Array("\(time) \(String(repeating: " ", count: 5 - line.level.count))\(line.level) \(line.target): \(line.message(n))\n".utf8)
        ms += 120 + n * 7_919 % 480
        n += 1
    }
    return out
}

@MainActor @Test func a1204_picturesOfALargeLogOfAnotherHostInItsWindow() throws {
    // Home Mac's engine log, above 16 MiB: the window shows its last 16 MB and says so.
    let file = a1204EngineLog(bytes: 24_500_000)
    let size = UInt64(file.count)
    let hosts = A1204Hosts()
    hosts.auto = { _, command in
        guard case .readLogFile(let read) = command else { return nil }
        let start = Int(min(size, read.offset))
        return a1204Chunk(read.id, offset: read.offset, Array(file[start..<min(file.count, start + Limits.logReadMaxBytes)]), size: size)
    }
    _ = NSApplication.shared
    for (theme, custom, name) in a1204Themes {
        let style = StyleModel(defaults: try #require(UserDefaults(suiteName: "bastion.test.a1204.reader.\(UUID().uuidString)")))
        style.select(theme)
        if let custom { style.setCustom(custom, for: theme) }
        let reading = a1204Reading(hosts, size: size)
        let window = FilesReaderWindow(reading: reading, tokens: style.tokens)
        // As on the screen: the window is laid out before the first answer comes.
        let frame = try #require(window.window?.contentView?.superview)
        frame.layoutSubtreeIfNeeded()
        reading.start()
        #expect(reading.state == .done && reading.isCut)
        #expect(window.statusLine.stringValue == "Showing the last 16 MB of \(FilesFormat.size(size)), from Home Mac. Read-only.")
        #expect(window.textView.string.hasPrefix("2026-11-2"))
        frame.layoutSubtreeIfNeeded()
        // A log shows its newest lines once read.
        #expect(window.textView.visibleRect.maxY >= window.textView.bounds.maxY - 1 && window.textView.visibleRect.minY > 0)
        try FileManager.default.createDirectory(at: a1204Shots, withIntermediateDirectories: true)
        try Snapshotter.png(of: frame, size: frame.bounds.size).write(to: a1204Shots.appendingPathComponent("a1204-reader-16mb-\(name).png"))
        window.close()
    }
}

@MainActor @Test func a1204_picturesOfReadingFailedAndNotConnected() throws {
    let bench = A1204Bench()
    let window = try A1204Window(theme: "graphite", feed: bench.feed)
    defer { window.finish() }
    try window.shot("a1204-reading.png")
    #expect(bench.feed.facts.phase == .reading)
    bench.hosts.answer(try #require(bench.hosts.last("home", isList)), .failure(DashboardCommandFailure("This command needs protocol 2.")))
    try window.shot("a1204-failed.png")
    bench.hosts.hosts[1] = FilesHost(id: "home", name: "Home Mac", isLocal: false, isReady: false)
    bench.feed.hostsChanged()
    bench.feed.chooseHost("local")
    bench.feed.chooseHost("home")
    try window.shot("a1204-not-connected.png")
    #expect(bench.feed.facts.phase == .notConnected)
}
