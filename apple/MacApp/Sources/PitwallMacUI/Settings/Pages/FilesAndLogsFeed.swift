import AppKit
import Combine
import PitwallKit
import UniformTypeIdentifiers
import os

// Card A1204 (CONTRACTS-12.md 10.5). What the page "Files and logs" reads of
// a host and asks of it: the list of `list_log_files`, the log level and the
// retention of `set_log_settings`, Clear and Delete with `log_file_action`,
// and Open (this Mac: the default editor; another host, and a Claude debug
// file on any host: `read_log_file` in a window of the app). Everything is bound to the host it was shown for
// (A948b, 9.7 point 6): the rows carry their host, an action of a row of
// another host is refused, and an answer that comes after the page moved to
// another host is dropped. The page draws one value, `FilesPageFacts`.

private let filesLogger = Logger(subsystem: "pitwall", category: "settings.files")

/// A host as the page offers it.
struct FilesHost: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    /// The Local engine of this Mac: its files open here and show in Finder.
    let isLocal: Bool
    let isReady: Bool
}

/// How the page reaches the hosts: the app's connections, or a test's scripted hosts.
@MainActor
struct FilesSource {
    typealias Answer = DashboardCommands.Answer
    typealias Send = @MainActor (_ hostID: String, _ command: PWCommand.OneOf_Body, _ done: @escaping @MainActor (Answer) -> Void) -> Void

    /// Every host, this Mac first.
    let hosts: @MainActor () -> [FilesHost]
    /// The host of the window in front: the page shows it first.
    let current: @MainActor () -> String?
    /// The titles of the chats the app knows on a host, by chat ID.
    let chatTitles: @MainActor (String) -> [String: String]
    /// One command to one host; `done` gets its answer on the main actor.
    let send: Send

    /// The app's hosts, read from its machines and its work, and its connections.
    static func app(_ app: AppModel) -> FilesSource {
        FilesSource(
            hosts: { [weak app] in
                let facts = app?.machineFacts ?? []
                return (facts.filter(\.isLocal) + facts.filter { !$0.isLocal }).map {
                    FilesHost(id: $0.id, name: $0.name, isLocal: $0.isLocal, isReady: $0.connection == .ready)
                }
            },
            current: { [weak app] in app?.work.currentHostID },
            chatTitles: { [weak app] hostID in
                let chats = app?.work.hosts().first { $0.chip.id == hostID }?.work.chats ?? []
                return Dictionary(chats.map { ($0.chatID, $0.title) }, uniquingKeysWith: { first, _ in first })
            },
            send: { [weak app] hostID, command, done in DashboardCommands.send(command, on: app?.work.connection(hostID), done: done) })
    }
}

/// What the page does on this Mac. A test gives its own.
@MainActor
struct FilesActions {
    /// Opens a file of this Mac in the default editor.
    var open: @MainActor (URL) -> Void = FilesActions.openInEditor
    var reveal: @MainActor (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    var copy: @MainActor (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    /// Shows a file of another host, read with `read_log_file`, in a window of the app.
    var read: @MainActor (FilesReading, StyleTokens) -> Void = { FilesReaderWindow.show($0, tokens: $1) }

    /// Open (10.5 point 2), of the page and of the "Full log" of a chat's start (card A1205): this Mac's file in the
    /// default editor; another host's, and a Claude debug file on any host (it can hold MCP headers: it comes
    /// redacted), read with `read_log_file`, through `send`, into a read-only window of the app.
    func open(_ entry: FilesEntry, on host: FilesHost, send: @escaping FilesSource.Send, tokens: StyleTokens) {
        if host.isLocal, entry.kind.raw != "claude_debug" {
            open(URL(fileURLWithPath: entry.path))
        } else {
            read(
                FilesReading(
                    hostID: entry.hostID, hostName: host.name, entryID: entry.id, kind: entry.kind.raw, name: entry.name, path: entry.path,
                    size: entry.size, send: send),
                tokens)
        }
    }

    /// The app that edits plain text (the owner's choice for `.txt`), else the one of the file's own type; a folder
    /// opens in Finder. A failure is logged with its cause.
    static func openInEditor(_ url: URL) {
        let workspace = NSWorkspace.shared
        var folder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &folder), !folder.boolValue,
            let editor = workspace.urlForApplication(toOpen: .plainText)
        else {
            workspace.open(url)
            return
        }
        workspace.open([url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            // No name or path in public: a file of a chat is named after it.
            if let error { filesLogger.error("open a file in the editor: \(error.localizedDescription, privacy: .private)") }
        }
    }
}

/// A kind of 10.1, with what the page says of it. A kind the app does not know (a newer engine's) is shown by its
/// name, with Copy path, Show in Finder, and Clear or Delete where its host allows them; it does not open.
struct FilesKind: Hashable, Sendable {
    /// What its retention field holds (10.1): the engine's logs are cut above a size, Claude's debug files go after
    /// some days.
    enum Keep: Sendable {
        case megabytes, days
    }

    let raw: String

    /// The logs of the engine and of the Keeper (10.1): cleared, cut above a size, opened as text.
    static let logs = ["engine_log", "engine_err", "engine_out", "keeper_log", "keeper_err", "keeper_out"]

    /// The Keeper's raw output: cut at the engine log's size, with no retention of its own (10.1).
    static let keptAsEngineLog = ["keeper_err", "keeper_out"]

    /// The kinds of 10.1, in its order: the page's groups.
    static let known = logs + ["claude_debug", "terminal_log", "chat_journal", "database"]

    var order: Int { Self.known.firstIndex(of: raw) ?? Self.known.count }

    var title: String {
        switch raw {
        case "engine_log": "Engine log"
        case "engine_err": "Engine errors"
        case "engine_out": "Engine output"
        case "keeper_log": "Keeper log"
        case "keeper_err": "Keeper errors"
        case "keeper_out": "Keeper output"
        case "claude_debug": "Claude debug files"
        case "terminal_log": "Terminal logs"
        case "chat_journal": "Chat journals"
        case "database": "Database"
        default: raw
        }
    }

    /// What it is for, in one line (docs/TODO.md 76.5).
    var about: String {
        switch raw {
        case "engine_log": "Connections, warnings and errors of the engine."
        case "engine_err": "What the engine wrote to its error output, a crash included."
        case "engine_out": "What the engine wrote to its standard output."
        case "keeper_log": "The keeper, which keeps the terminals alive when the engine restarts."
        case "keeper_err": "What the keeper wrote to its error output, a crash included. Kept to the engine log's size."
        case "keeper_out": "What the keeper wrote to its standard output. Kept to the engine log's size."
        case "claude_debug": "Claude's own log of each start, to see why one was slow. Each chat keeps its last \(Limits.debugFilesKept)."
        case "terminal_log": "Every byte of each terminal: its history."
        case "chat_journal": "The whole record of each chat. The chat on the screen is drawn from it."
        case "database": "Projects, workspaces, chats, usage, checkpoints and accounts."
        default: "Files of a newer engine."
        }
    }

    /// Why the page never deletes it (10.1); nil for a kind that it may clear or delete.
    var kept: String? {
        switch raw {
        case "terminal_log": "Not deleted here: a terminal's history goes with its workspace."
        case "chat_journal": "Not deleted here: a chat goes with its workspace's archive."
        case "database": "Not deleted here: it holds every project and chat."
        default: nil
        }
    }

    var keep: Keep? {
        if Self.logs.contains(raw) { return Self.keptAsEngineLog.contains(raw) ? nil : .megabytes }
        return raw == "claude_debug" ? .days : nil
    }

    /// Its files are text that Open shows.
    var opens: Bool { Self.logs.contains(raw) || raw == "claude_debug" }

    /// One entry for each chat or terminal: the group shows its entries on a click.
    var items: (one: String, many: String)? {
        switch raw {
        case "claude_debug", "chat_journal": ("chat", "chats")
        case "terminal_log": ("terminal", "terminals")
        default: nil
        }
    }
}

/// Clear or Delete, as `log_file_action` sends them.
enum FilesAction: Equatable, Sendable {
    case clear, delete

    var title: String { self == .clear ? "Clear" : "Delete" }
    var doing: String { self == .clear ? "Clearing…" : "Deleting…" }
}

/// One entry of the list, as its row shows it.
struct FilesEntry: Equatable, Identifiable, Sendable {
    let id: String
    /// The host the row was drawn for: its actions go there or nowhere.
    let hostID: String
    let kind: FilesKind
    /// The file name; a chat's title when the app knows it.
    let name: String
    /// The chat's title, when the app knows it.
    let title: String?
    /// The chat of a chat's entry.
    let chatID: String?
    /// The line under the name: the file name under a chat's title, the chat under a file name, how many files.
    let detail: String?
    let path: String
    let size: UInt64
    /// "now" while it is written, else how long ago.
    let when: String
    let writing: Bool
    let files: UInt32
    let canOpen: Bool
    let canReveal: Bool
    let actions: [FilesAction]
    /// Clear or Delete sent, its answer not come yet.
    let busy: FilesAction?
    /// Why the host refused the row's last action.
    let error: String?
}

/// One kind of 10.1 with its entries.
struct FilesGroup: Equatable, Identifiable, Sendable {
    let kind: FilesKind
    var id: String { kind.raw }
    let total: UInt64
    let entries: [FilesEntry]
    /// The value of its retention field (0: no limit); nil for a kind with none.
    let keep: UInt32?
    let keepBusy: Bool
    let keepError: String?
    /// A group of chats or terminals shows its entries once opened.
    let expanded: Bool

    /// "3 chats · 8.4 MB", or the size alone.
    var summary: String {
        let size = FilesFormat.size(total)
        guard let items = kind.items else { return size }
        return "\(entries.count) \(entries.count == 1 ? items.one : items.many) · \(size)"
    }
}

/// The question before a Clear or a Delete, bound to the host and the entry it was asked for.
struct FilesConfirm: Equatable, Sendable {
    let hostID: String
    let entryID: String
    let action: FilesAction
    /// What goes, in words.
    let text: String
}

/// What the page shows at one moment.
struct FilesPageFacts: Equatable {
    enum Phase: Equatable {
        /// The app knows no host.
        case noHost
        case notConnected
        /// The first list of the host is on its way.
        case reading
        case failed(String)
        /// Card A1206. The host's engine is older than these commands: "Update Bastion on <host> to see its files".
        case outdated
        case shown
    }

    var hosts: [FilesHost] = []
    var hostID: String?
    var phase = Phase.noHost
    var total: UInt64 = 0
    var free: UInt64 = 0
    /// The level the menu shows: the one sent, until the host answers, else the host's.
    var level = ""
    var levelBusy = false
    var levelError: String?
    var groups: [FilesGroup] = []
    var confirming: FilesConfirm?

    var host: FilesHost? { hosts.first { $0.id == hostID } }
    var hostName: String { host?.name ?? "" }
    var isLocal: Bool { host?.isLocal ?? false }

    func entry(_ id: String) -> FilesEntry? {
        groups.lazy.flatMap(\.entries).first { $0.id == id }
    }

    /// The levels of 10.2, as the menu names them.
    static let levels: [(value: String, label: String)] = [
        ("error", "Error"), ("warn", "Warning"), ("info", "Info"), ("debug", "Debug"), ("trace", "Trace"),
    ]
}

/// Sizes and times for people.
enum FilesFormat {
    /// "12.4 MB", "340 KB", "0 bytes": of 1024 × 1024 bytes, as the retention's MB (10.1) and "the last 16 MB" of
    /// a read (10.4) count them.
    static func size(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: Int64(clamping: bytes))
    }

    /// "now" while it is written (10.2: `writing`), else "12m ago", "3h ago", "Yesterday", "4 days ago".
    static func when(modifiedMs: UInt64, writing: Bool, nowMs: UInt64) -> String {
        if writing { return "now" }
        let minutes = Int((max(nowMs, modifiedMs) - modifiedMs) / 60_000)
        if minutes < 1 { return "Just now" }
        if minutes < 60 { return "\(minutes)m ago" }
        if minutes < 1440 { return "\(minutes / 60)h ago" }
        let days = minutes / 1440
        return days == 1 ? "Yesterday" : "\(days) days ago"
    }

    /// The last part of a path: a file's name, or a folder's.
    static func name(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }
}

/// The page "Files and logs" of one app: the host chosen, its list, and what is on its way.
@MainActor
final class FilesAndLogsFeed: ObservableObject {
    @Published private(set) var facts = FilesPageFacts()
    let source: FilesSource
    var actions = FilesActions()
    /// The clock of "12m ago". A test gives its own.
    var now: @MainActor () -> Date = { Date() }

    /// The host chosen in the picker; nil: the window's.
    private var chosen: String?
    private var hosts: [FilesHost] = []
    /// The host shown, as `facts.hostID`, and whether it was ready at the last look: a host that comes back is read
    /// again.
    private var hostID: String?
    private var hostReady = false
    /// Grows at each change of host: an answer for an older one is dropped.
    private var visit = 0
    /// The number of the newest command whose answer is a list, and of the list shown: an older list never replaces
    /// a newer one.
    private var asked = 0
    private var applied = 0
    private var reading: Int?
    private var list: PWLogFiles?
    private var listError: String?
    private var pendingLevel: String?
    private var levelError: String?
    private var pendingKeep: [String: UInt32] = [:]
    private var keepErrors: [String: String] = [:]
    private var busy: [String: FilesAction] = [:]
    private var rowErrors: [String: String] = [:]
    private var confirming: FilesConfirm?
    private var expanded: Set<String> = []
    /// The pages that show the list now (the page, the results of a search).
    private var showing = 0

    private static var feeds: [ObjectIdentifier: FilesAndLogsFeed] = [:]

    /// The feed of `app`, made at the first ask. It reads the hosts again after each change of the app while a page
    /// shows them (the app changes at each of its redraws).
    static func of(_ app: AppModel) -> FilesAndLogsFeed {
        feeds = feeds.filter { $0.value.app != nil }
        if let feed = feeds[ObjectIdentifier(app)], feed.app === app { return feed }
        let feed = FilesAndLogsFeed(source: .app(app))
        feed.app = app
        feeds[ObjectIdentifier(app)] = feed
        let previous = app.onChange
        app.onChange = { [weak feed] in
            previous?()
            guard let feed, feed.showing > 0 else { return }
            feed.hostsChanged()
        }
        return feed
    }

    private weak var app: AppModel?

    init(source: FilesSource) {
        self.source = source
    }

    // The page.

    /// A page that shows the list comes: the hosts are read, and the list of the host again (sizes and "now" change
    /// while the page is away).
    func appeared() {
        showing += 1
        let shown = list != nil
        hostsChanged()
        if shown, reading == nil { read() }
        publish()
    }

    func disappeared() {
        showing = max(0, showing - 1)
    }

    /// Reads the hosts again: a host that went is replaced by the window's, and a host that became ready is read.
    func hostsChanged() {
        hosts = source.hosts()
        let known = Set(hosts.map(\.id))
        let wanted = chosen.flatMap { known.contains($0) ? $0 : nil } ?? source.current().flatMap { known.contains($0) ? $0 : nil } ?? hosts.first?.id
        let ready = hosts.first { $0.id == wanted }?.isReady ?? false
        if wanted != hostID {
            switchTo(wanted)
        } else if ready, !hostReady || (list == nil && reading == nil && listError == nil) {
            listError = nil
            read()
        }
        hostReady = ready
        publish()
    }

    /// The picker. What was asked or typed for the host before is dropped, with nothing sent.
    func chooseHost(_ id: String) {
        guard id != hostID, hosts.contains(where: { $0.id == id }) else { return }
        chosen = id
        switchTo(id)
        publish()
    }

    /// "Refresh", and "Try again" after a list that failed.
    func reload() {
        listError = nil
        read()
        publish()
    }

    /// A group of chats or terminals shows its entries, or hides them.
    func toggle(_ kind: String) {
        if expanded.remove(kind) == nil { expanded.insert(kind) }
        publish()
    }

    private func switchTo(_ id: String?) {
        visit += 1
        hostID = id
        list = nil
        listError = nil
        reading = nil
        pendingLevel = nil
        levelError = nil
        pendingKeep = [:]
        keepErrors = [:]
        busy = [:]
        rowErrors = [:]
        confirming = nil
        hostReady = hosts.first { $0.id == id }?.isReady ?? false
        if hostReady { read() }
    }

    private func read() {
        guard let hostID, hosts.first(where: { $0.id == hostID })?.isReady == true else { return }
        // Marked before the send: a host in memory (a test's) answers inside it.
        reading = asked + 1
        sendForList(.listLogFiles(PWListLogFiles()), to: hostID) { [weak self] failure in
            self?.listError = failure
        }
    }

    // The settings.

    /// The level menu: sent to the host the page was drawn for, shown at once, put back if the host refuses.
    func setLevel(_ level: String, hostID: String) {
        guard hostID == self.hostID, list != nil, level != facts.level else { return }
        pendingLevel = level
        levelError = nil
        var set = PWSetLogSettings()
        set.level = level
        sendForList(.setLogSettings(set), to: hostID) { [weak self] failure in
            self?.levelError = failure
        } done: { [weak self] in
            self?.pendingLevel = nil
        }
        publish()
    }

    /// A retention field: the kind's other value stays as the host has it. 0 is "no limit" (10.2).
    func setKeep(_ value: UInt32, kind: String, hostID: String) {
        guard hostID == self.hostID, let list, let keep = FilesKind(raw: kind).keep else { return }
        var retention = list.retention.first { $0.kind == kind } ?? PWLogRetention()
        retention.kind = kind
        switch keep {
        case .megabytes:
            guard retention.keepMb != value || pendingKeep[kind] != nil else { return }
            retention.keepMb = value
        case .days:
            guard retention.keepDays != value || pendingKeep[kind] != nil else { return }
            retention.keepDays = value
        }
        pendingKeep[kind] = value
        keepErrors[kind] = nil
        var set = PWSetLogSettings()
        set.retention = [retention]
        sendForList(.setLogSettings(set), to: hostID) { [weak self] failure in
            self?.keepErrors[kind] = failure
        } done: { [weak self] in
            self?.pendingKeep[kind] = nil
        }
        publish()
    }

    // Clear and Delete.

    /// Asks before `action` of the entry, in its row, naming what goes.
    func ask(_ action: FilesAction, entry: FilesEntry) {
        guard entry.hostID == hostID, entry.actions.contains(action), entry.busy == nil else { return }
        confirming = FilesConfirm(hostID: entry.hostID, entryID: entry.id, action: action, text: Self.question(action, entry))
        publish()
    }

    /// "Cancel": nothing is sent.
    func cancel() {
        confirming = nil
        publish()
    }

    /// The answer to the question: sent to the host it was asked for, if the page still shows it.
    func confirm() {
        guard let asked = confirming else { return }
        confirming = nil
        guard asked.hostID == hostID, let entry = facts.entry(asked.entryID), entry.actions.contains(asked.action) else {
            publish()
            return
        }
        busy[entry.id] = asked.action
        rowErrors[entry.id] = nil
        var action = PWLogFileAction()
        action.id = entry.id
        action.clear = asked.action == .clear
        sendForList(.logFileAction(action), to: asked.hostID) { [weak self] failure in
            self?.rowErrors[entry.id] = failure
        } done: { [weak self] in
            self?.busy[entry.id] = nil
        }
        publish()
    }

    /// The question: what goes, its size, and what stays. Never more than goes: while Claude writes a chat's newest
    /// debug file (`writing`), the host keeps that one (10.2), so only the older ones are named, with no size (the
    /// entry's size counts the newest too), and no count when the host gave none.
    static func question(_ action: FilesAction, _ entry: FilesEntry) -> String {
        let size = FilesFormat.size(entry.size)
        switch action {
        case .clear:
            return "Clear \(entry.name)? Its \(size) of lines go; the file stays and fills again."
        case .delete:
            let chat = entry.title.map { "“\($0)”" } ?? entry.chatID.map { "chat \($0)" } ?? entry.name
            guard entry.writing else {
                let files = entry.files == 1 ? "the Claude debug file" : "the \(entry.files) Claude debug files"
                return "Delete \(files) of \(chat) (\(size))? The chat stays; Claude writes a new file at its next start."
            }
            let older = entry.files > 1 ? entry.files - 1 : 0
            let files = older == 1 ? "the older Claude debug file" : older > 1 ? "the \(older) older Claude debug files" : "the older Claude debug files"
            return "Delete \(files) of \(chat)? The one Claude writes now stays."
        }
    }

    // Open, Show in Finder, Copy path.

    /// This Mac's file in the default editor; another host's, and a Claude debug file, read into a window of the app.
    func open(_ entry: FilesEntry, tokens: StyleTokens) {
        guard entry.hostID == hostID, entry.canOpen, let host = facts.host else { return }
        actions.open(entry, on: host, send: source.send, tokens: tokens)
    }

    func reveal(_ entry: FilesEntry) {
        guard entry.hostID == hostID, entry.canReveal else { return }
        actions.reveal(URL(fileURLWithPath: entry.path))
    }

    func copyPath(_ entry: FilesEntry) {
        guard entry.hostID == hostID else { return }
        actions.copy(entry.path)
    }

    // The answers.

    /// Sends a command whose answer is a list. The list replaces the one shown only while the page shows the same
    /// host and no newer list came; `failed` gets the host's words, `done` runs at any answer for this host.
    @discardableResult
    private func sendForList(
        _ command: PWCommand.OneOf_Body, to hostID: String, failed: @escaping @MainActor (String) -> Void,
        done: @escaping @MainActor () -> Void = {}
    ) -> Int {
        asked += 1
        let number = asked
        let visit = visit
        source.send(hostID, command) { [weak self] answer in
            guard let self, self.visit == visit, self.hostID == hostID else { return }
            if self.reading == number { self.reading = nil }
            done()
            switch answer {
            case .success(.logFiles(let files)):
                if number > self.applied {
                    self.applied = number
                    self.list = files
                    self.listError = nil
                }
            case .success:
                failed(DashboardCommandFailure.unexpected.text)
            case .failure(let failure):
                // The host's reason can hold a path: private.
                filesLogger.error("\(Self.name(of: command), privacy: .public) failed on \(hostID, privacy: .private): \(failure.text, privacy: .private)")
                failed(failure.text)
            }
            self.publish()
        }
        return number
    }

    /// The command's name on the wire, for the app's log.
    private static func name(of command: PWCommand.OneOf_Body) -> String {
        switch command {
        case .listLogFiles: "list_log_files"
        case .logFileAction: "log_file_action"
        case .setLogSettings: "set_log_settings"
        default: "a command"
        }
    }

    // The facts.

    private func publish() {
        let made = FilesPageFacts.make(
            hosts: hosts, hostID: hostID, list: list, listError: listError, reading: reading != nil, titles: hostID.map(source.chatTitles) ?? [:],
            nowMs: UInt64(max(0, now().timeIntervalSince1970 * 1000)),
            pending: FilesPageFacts.Pending(
                level: pendingLevel, levelError: levelError, keep: pendingKeep, keepErrors: keepErrors, busy: busy, rowErrors: rowErrors,
                confirming: confirming, expanded: expanded))
        if made != facts { facts = made }
    }
}

extension FilesPageFacts {
    /// What the page asked and has not heard back of, by host-free keys (they are dropped at each change of host).
    struct Pending {
        var level: String?
        var levelError: String?
        var keep: [String: UInt32] = [:]
        var keepErrors: [String: String] = [:]
        var busy: [String: FilesAction] = [:]
        var rowErrors: [String: String] = [:]
        var confirming: FilesConfirm?
        var expanded: Set<String> = []
    }

    /// The words of an engine older than these commands ("the command has no body": it does not know them), or of a
    /// connection of protocol 1 (CONTRACTS-12.md, protocol rules): the owner updates Bastion on that host.
    static func isOutdated(_ reason: String) -> Bool {
        reason == "This command needs protocol 2." || reason == "the command has no body"
    }

    /// The page from the host's list: a group for each kind of 10.1 in its order (a kind with no file says so), and
    /// one for a kind the app does not know that has files; in a group, the entry written last first.
    static func make(
        hosts: [FilesHost], hostID: String?, list: PWLogFiles?, listError: String?, reading: Bool, titles: [String: String], nowMs: UInt64,
        pending: Pending
    ) -> FilesPageFacts {
        var facts = FilesPageFacts()
        facts.hosts = hosts
        facts.hostID = hostID
        guard let hostID, let host = hosts.first(where: { $0.id == hostID }) else { return facts }
        guard let list else {
            facts.phase = listError.map { isOutdated($0) ? .outdated : .failed($0) } ?? (reading ? .reading : host.isReady ? .reading : .notConnected)
            return facts
        }
        facts.phase = .shown
        facts.total = list.totalBytes
        facts.free = list.diskFreeBytes
        facts.level = pending.level ?? list.level
        facts.levelBusy = pending.level != nil
        facts.levelError = pending.levelError
        facts.confirming = pending.confirming
        let byKind = Dictionary(grouping: list.files, by: \.kind)
        let kinds = (FilesKind.known + byKind.keys.filter { !FilesKind.known.contains($0) }.sorted()).map(FilesKind.init(raw:))
        facts.groups = kinds.map { kind in
            let entries = (byKind[kind.raw] ?? [])
                .sorted { ($0.modifiedMs, $1.path) > ($1.modifiedMs, $0.path) }
                .map { entry(of: $0, kind: kind, hostID: hostID, isLocal: host.isLocal, titles: titles, nowMs: nowMs, pending: pending) }
            let retention = list.retention.first { $0.kind == kind.raw }
            let keep: UInt32? = kind.keep.map { keep in
                pending.keep[kind.raw] ?? (keep == .megabytes ? retention?.keepMb : retention?.keepDays) ?? 0
            }
            // The sizes come from the host: their sum stops at the largest, never traps.
            let total = entries.reduce(UInt64(0)) { sum, entry in
                let (added, over) = sum.addingReportingOverflow(entry.size)
                return over ? .max : added
            }
            return FilesGroup(
                kind: kind, total: total, entries: entries, keep: keep, keepBusy: pending.keep[kind.raw] != nil,
                keepError: pending.keepErrors[kind.raw], expanded: kind.items == nil || pending.expanded.contains(kind.raw))
        }
        return facts
    }

    /// One entry as its row shows it. Card A1205: also the entry that "Full log" of a chat's start opens.
    static func entry(
        of file: PWLogFile, kind: FilesKind, hostID: String, isLocal: Bool, titles: [String: String], nowMs: UInt64, pending: Pending = Pending()
    ) -> FilesEntry {
        let fileName = FilesFormat.name(file.path)
        let title = file.chatID.isEmpty ? nil : titles[file.chatID].flatMap { $0.isEmpty ? nil : $0 }
        // A chat the app does not know (another workspace's, an archived one) is named by its ID.
        let under = title != nil ? fileName : file.chatID.isEmpty ? nil : "Chat \(file.chatID)"
        let detail = [under, file.files > 1 ? "\(file.files) files" : nil].compactMap { $0 }.joined(separator: " · ")
        var actions: [FilesAction] = []
        // What the host allows, and only for a kind that 10.1 lets go: a journal, a terminal's history and the
        // database never go from this page, whatever an entry says.
        if file.clearable, kind.kept == nil { actions.append(.clear) }
        if file.deletable, kind.kept == nil { actions.append(.delete) }
        return FilesEntry(
            id: file.id, hostID: hostID, kind: kind, name: title ?? fileName, title: title, chatID: file.chatID.isEmpty ? nil : file.chatID,
            detail: detail.isEmpty ? nil : detail, path: file.path,
            size: file.size,
            when: FilesFormat.when(modifiedMs: file.modifiedMs, writing: file.writing, nowMs: nowMs), writing: file.writing, files: file.files,
            canOpen: kind.opens, canReveal: isLocal, actions: actions, busy: pending.busy[file.id], error: pending.rowErrors[file.id])
    }
}
