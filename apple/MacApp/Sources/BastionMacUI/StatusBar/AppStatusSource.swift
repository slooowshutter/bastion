import AppKit
import BastionKit

// Card A933. The status bar on the app's own state: each item of "Calm" for
// the selected workspace, with the web's words (statusbar/items.tsx), and
// the web's clicks; and the items of the catalog that the app knows too
// (the changes, the terminals, the agents at work, the file's language and
// line ends, the next reset). What the bar reads is one value (`AppStatusState`), so a
// test can give it by hand; the app's is read at each render of the app and
// at each move of the editor's cursor, and the bar changes only when it does.
// Part 22, card A2203: each item's detail, for the looks with room for it.
// Part 25, card A2501: "Restart to update", from the app's `AppUpdates`.

/// What the bar reads of the app at one moment.
struct AppStatusState: Equatable {
    struct Machine: Equatable {
        enum State: Equatable {
            case ready, connecting
            /// Not connected, with why when the app knows it.
            case offline(String)
            /// Card A976. The app reads its token, and the Keychain may wait
            /// for the owner's answer to its prompt.
            case waitingForKeychain
            /// Card A1702. Its engine answered "update required", with the
            /// reason line; kept while card A977 tries it again.
            case needsUpdate(String)
        }

        var id: String
        var name: String
        /// The Local engine: this Mac.
        var isLocal = false
        var state = State.ready
        /// Card A3101. The tailnet name of the machine ("charlot"); empty for this Mac.
        var address = ""
        /// Its listed workspaces, and how many of them work or wait for the owner.
        var workspaces = 0
        var working = 0
        var needsYou = 0
        var pingMs: Int?

        var latency: String? {
            guard state == .ready, !isLocal, let pingMs, pingMs >= 0 else { return nil }
            return pingMs == 0 ? "<1 ms" : "\(pingMs) ms"
        }
    }

    struct Checks: Equatable {
        var passed = 0
        var failed = 0
        /// Pending checks, by name: the ones that run now.
        var running: [String] = []
        var counted: Int { passed + failed + running.count }
    }

    struct Port: Equatable {
        var port: UInt16
        /// The program that listens; empty when not known.
        var command = ""
        var target: StatusPortTarget?
    }

    /// A chat that waits for the owner.
    struct Waiting: Equatable {
        var chatID: String
        var workspaceID: String
        var chat: String
        var workspace: String
    }

    struct Cursor: Equatable {
        var line: Int
        var column: Int
        var file: String
    }

    struct Model: Equatable {
        var name: String
        var effort: String
    }

    struct Diff: Equatable {
        var added: UInt64
        var removed: UInt64
        var files: Int
    }

    struct Terminal: Equatable {
        var id: String
        var title: String
        var runningAtLastCheck = false
    }

    struct Usage: Equatable {
        /// The alias of the account ("a"); empty: the organization's first.
        var account: String
        var fiveHour: Double
        var week: Double?
        /// 0: not known.
        var resetsAtMs: UInt64 = 0
        var reported: Date?
        var timeZone: TimeZone = .current
        var weekReset: UInt64 = 0
        var fable: StatusFable?
    }

    /// Card A2501. The update of the app that waits for a restart.
    struct Update: Equatable {
        /// "13".
        var version: String
        /// The owner chose "Restart when idle".
        var whenIdle = false
    }

    var machines: [Machine] = []
    /// The machine of the selected workspace, else of the work the window shows.
    var hostID: String?
    var workspaceID: String?
    var branch: String?
    var unpushed: Int?
    /// `nil`: no pull request, or one with no check.
    var checks: Checks?
    var stage: BNWorkspaceProgress?
    var retry: StatusRetry?
    var tabSize: Int?
    var ports: [Port] = []
    /// `nil` until the review read the diff of the workspace.
    var diff: Diff?
    /// The terminals of the workspace that did not end.
    var terminals: [Terminal] = []
    var waiting: [Waiting] = []
    /// The chats whose turn runs now, in every workspace.
    var working: [Waiting] = []
    var frontChatID: String?
    var cursor: Cursor?
    /// The language and the line ends of the file in front: "Swift", "LF".
    var language: String?
    var lineEnds: String?
    var model: Model?
    var context: StatusContext?
    var usage: Usage?
    var fable: StatusFable?
    var week: StatusWorkspaceWeek?
    var unread = 0
    var unreadChats: [StatusUnreadChat] = []
    var update: Update?

    /// Card A2501. The workspaces at work on this Mac: "Restart when idle"
    /// waits for them only, the chats of other machines run there.
    var localWorking: Int { machines.first { $0.isLocal }?.working ?? 0 }
}

/// What the clicks of the items do in the app.
struct AppStatusActions {
    /// Brings the tab of a drawer forward: Changes, Checks.
    var showDrawer: @MainActor (DrawerKind) -> Void
    var openPort: @MainActor (UInt16) -> Void = { _ in }
    var openServer: (@MainActor (StatusPortTarget) -> Void)?
    var showChat: @MainActor (_ chatID: String, _ workspaceID: String) -> Void
    var showTerminal: @MainActor (String) -> Void
    /// The composer's model menu of the chat in front.
    var openModelMenu: @MainActor () -> Void
    var openUsage: @MainActor () -> Void
    var nextUnread: @MainActor () -> Void
    var unreadMenu: (@MainActor ([StatusUnreadChat]) -> StatusBarMenu?)?
    var goToLine: @MainActor () -> Void
    /// "Open Machines settings". `nil` while that page is not built.
    var openMachines: (@MainActor () -> Void)?
    /// Card A3101. "Connect again" of a machine that is not connected.
    var connectAgain: (@MainActor (_ hostID: String) -> Void)?
    /// Card A2501. The rows of "Restart to update".
    var restartNow: @MainActor () -> Void = {}
    var restartWhenIdle: @MainActor () -> Void = {}

    var openTabSize: @MainActor () -> Void = {}
    var showRetry: @MainActor (ShownChat) -> Void = { _ in }

    /// Actions that do nothing, for a bar that only shows.
    static let none = AppStatusActions(
        showDrawer: { _ in }, openPort: { _ in }, showChat: { _, _ in }, showTerminal: { _ in }, openModelMenu: {}, openUsage: {}, nextUnread: {}, goToLine: {},
        openMachines: nil)
}

/// The items of the bar for a state, with the web's words and tones.
@MainActor
enum AppStatusWords {
    static func items(_ state: AppStatusState, actions: AppStatusActions) -> [StatusBarItem] {
        [host(state, actions), branch(state, actions), changes(state, actions), checks(state, actions), stage(state), servers(state, actions),
            terminals(state, actions), needsYou(state, actions), working(state, actions), retry(state, actions),
            cursor(state, actions), indent(state, actions), encoding(state),
            language(state), model(state, actions), context(state), usage(state, actions), fable(state, actions),
            reset(state), cost(state, actions), update(state, actions), notifications(state, actions)]
            .compactMap { $0 }
    }

    static func tone(of machine: AppStatusState.Machine) -> StatusBarItem.Tone {
        switch machine.state {
        case .ready: .ok
        case .connecting, .waitingForKeychain: .busy
        case .offline, .needsUpdate: .error
        }
    }

    /// Card A3101. The quiet lines of a machine in the menu: its state, its
    /// address and its work while connected; why it is not, and what a
    /// click does, while it is not.
    static func menuDetail(of machine: AppStatusState.Machine, canConnectAgain: Bool) -> String {
        switch machine.state {
        case .ready:
            // Two quiet lines when there is work to tell: the menu is narrow.
            let state = [detail(of: machine), machine.address, machine.latency].compactMap { $0 }
                .filter { !$0.isEmpty }.joined(separator: " · ")
            return workLine(of: machine).map { "\(state)\n\($0)" } ?? state
        case .offline:
            return canConnectAgain ? "\(detail(of: machine))\nClick to connect again" : detail(of: machine)
        // Card A1702: the state, then its reason line, in the Machines page's words.
        case .needsUpdate(let line):
            let lines = [MachineEntry.State.needsUpdate(line).word, line] + (canConnectAgain ? ["Click to connect again"] : [])
            return lines.joined(separator: "\n")
        case .connecting, .waitingForKeychain:
            return detail(of: machine)
        }
    }

    /// "6 workspaces · 2 working · 1 needs you", as the iPhone says it; nil
    /// with no workspace.
    static func workLine(of machine: AppStatusState.Machine) -> String? {
        guard machine.workspaces > 0 else { return nil }
        var parts = [machine.workspaces == 1 ? "1 workspace" : "\(machine.workspaces) workspaces"]
        if machine.working > 0 { parts.append("\(machine.working) working") }
        if machine.needsYou > 0 { parts.append("\(machine.needsYou) \(machine.needsYou == 1 ? "needs" : "need") you") }
        return parts.joined(separator: " · ")
    }

    /// How the machine is, for its tooltip and its row in the menu.
    static func detail(of machine: AppStatusState.Machine) -> String {
        switch machine.state {
        case .ready: machine.isLocal ? "Running here, on this Mac" : "Connected"
        case .connecting: "Connecting…"
        case .offline(let why): why.isEmpty ? "Not connected" : "Not connected: \(why)"
        case .waitingForKeychain: "Waiting for Keychain access"
        case .needsUpdate(let line): MachineEntry.State.needsUpdate(line).sentence
        }
    }

    static func host(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem? {
        guard let machine = state.machines.first(where: { $0.id == state.hostID }) else { return nil }
        let tooltip: String
        switch machine.state {
        case .ready:
            let time = machine.latency.map { ", \($0) round trip" } ?? ""
            tooltip = machine.isLocal ? "Running here, on this Mac" : "Runs on \(machine.name)\(time)"
        default: tooltip = "Runs on \(machine.name). \(detail(of: machine))"
        }
        let menu = StatusBarMenu(
            title: "Machines",
            rows: state.machines.map { other in
                // Card A3101: a machine that is not connected connects again on a click. Card A1702: one that
                // needs an update too, as it did as "Not connected": the owner may have updated it a moment ago.
                var reconnect: (@MainActor () -> Void)?
                switch other.state {
                case .offline, .needsUpdate:
                    if let connectAgain = actions.connectAgain { reconnect = { connectAgain(other.id) } }
                case .ready, .connecting, .waitingForKeychain:
                    break
                }
                return StatusBarMenu.Row(
                    id: other.id, text: other.name, detail: menuDetail(of: other, canConnectAgain: reconnect != nil), tone: tone(of: other),
                    selected: other.id == machine.id, run: reconnect)
            },
            footer: actions.openMachines.map { StatusBarMenu.Footer(text: "Open Machines settings", run: $0) })
        return StatusBarItem(.host, text: machine.name, detail: machine.isLocal ? "this computer" : machine.latency, tooltip: tooltip, tone: tone(of: machine), menu: menu)
    }

    static func branch(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem? {
        guard let branch = state.branch, !branch.isEmpty else { return nil }
        let pushed: String
        let detail: String?
        if let count = state.unpushed {
            switch count {
            case 0: pushed = "every commit pushed"
            case 1: pushed = "1 commit not pushed yet"
            default: pushed = "\(count) commits not pushed yet"
            }
            detail = count > 0 ? "\(count) to push" : nil
        } else {
            pushed = "push status unavailable"
            detail = nil
        }
        return StatusBarItem(
            .branch, text: branch, detail: detail, tooltip: "On \(branch), \(pushed)",
            click: { _ in actions.showDrawer(.changes) })
    }

    static func changes(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem? {
        guard let diff = state.diff else { return nil }
        let files = diff.files == 1 ? "1 file" : "\(diff.files) files"
        return StatusBarItem(
            .changes, text: "+\(diff.added) \u{2212}\(diff.removed)", detail: files, tooltip: "\(diff.added) lines added and \(diff.removed) removed, in \(files)",
            click: { _ in actions.showDrawer(.changes) })
    }

    static func terminals(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem? {
        guard let first = state.terminals.first else { return nil }
        let count = state.terminals.count
        let text = count == 1 ? "1 terminal" : "\(count) terminals"
        let detail = state.terminals.first(where: \.runningAtLastCheck).map { "\($0.title) running" }
        let names = state.terminals.map { $0.runningAtLastCheck ? "\($0.title) (running at last check)" : $0.title }
        return StatusBarItem(
            .terminals, text: text, detail: detail, tooltip: "\(text) in this workspace: \(list(names))", tone: detail == nil ? .plain : .accent,
            click: { _ in actions.showTerminal(first.id) })
    }

    static func working(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem {
        let working = state.working
        let rows =
            working.isEmpty
            ? [StatusBarMenu.Row(id: "none", text: "No agent works now")]
            : working.map { chat in
                StatusBarMenu.Row(
                    id: chat.chatID, text: chat.chat, detail: chat.workspace, tone: .busy, selected: chat.chatID == state.frontChatID,
                    run: { actions.showChat(chat.chatID, chat.workspaceID) })
            }
        let menu = StatusBarMenu(title: "At work", rows: rows)
        guard !working.isEmpty else {
            return StatusBarItem(.working, text: "0 working", tooltip: "No agent works now", menu: menu)
        }
        return StatusBarItem(
            .working, text: "\(working.count) working", detail: working[0].chat, tooltip: "Working: \(list(working.map(\.chat)))", tone: .busy, menu: menu)
    }

    static func encoding(_ state: AppStatusState) -> StatusBarItem? {
        guard let ends = state.lineEnds else { return nil }
        return StatusBarItem(.encoding, text: "UTF-8", detail: ends, tooltip: "UTF-8, lines end with \(ends)")
    }

    static func language(_ state: AppStatusState) -> StatusBarItem? {
        guard let language = state.language else { return nil }
        return StatusBarItem(.language, text: language, tooltip: language)
    }

    static func reset(_ state: AppStatusState) -> StatusBarItem? {
        guard let usage = state.usage, usage.resetsAtMs > 0 else { return nil }
        let time = Date(timeIntervalSince1970: TimeInterval(usage.resetsAtMs) / 1000).formatted(date: .omitted, time: .shortened)
        let account = usage.alias.map { "account \($0)" } ?? "this account"
        return StatusBarItem(.reset, text: time, detail: "next reset", tooltip: "The 5-hour window of \(account) starts again at \(time)")
    }

    /// The language of a file by its extension, with the web's names.
    static func language(ofFile name: String) -> String {
        let languages = [
            "ts": "TypeScript", "tsx": "TypeScript JSX", "js": "JavaScript", "json": "JSON", "md": "Markdown", "swift": "Swift", "sql": "SQL",
            "rs": "Rust", "py": "Python", "css": "CSS", "toml": "TOML", "yml": "YAML", "yaml": "YAML",
        ]
        return languages[(name as NSString).pathExtension.lowercased()] ?? "Plain text"
    }

    /// How the lines of a text end: "CRLF", "CR", else "LF".
    static func lineEnds(of text: NSString) -> String {
        if text.range(of: "\r\n").location != NSNotFound { return "CRLF" }
        if text.range(of: "\r").location != NSNotFound { return "CR" }
        return "LF"
    }

    static func checks(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem? {
        guard let checks = state.checks, checks.counted > 0 else { return nil }
        var tooltip = "Checks: \(checks.passed) of \(checks.counted) passed"
        if !checks.running.isEmpty { tooltip += ", \(list(checks.running)) running" }
        if checks.failed > 0 { tooltip += ", \(checks.failed) failed" }
        let tone: StatusBarItem.Tone = checks.failed > 0 ? .error : checks.running.isEmpty ? .ok : .busy
        let detail = checks.failed > 0 ? "\(checks.failed) failed" : checks.running.first ?? "all passed"
        return StatusBarItem(
            .checks, text: "\(checks.passed) of \(checks.counted)", detail: detail, tooltip: tooltip, tone: tone, click: { _ in actions.showDrawer(.checks) })
    }

    static func servers(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem? {
        guard !state.ports.isEmpty else { return nil }
        let count = state.ports.count
        let tooltip = count == 1 ? "1 server runs in this workspace" : "\(count) servers run in this workspace"
        let menu = StatusBarMenu(
            title: "Running in this workspace",
            rows: state.ports.map { port in
                var run: (@MainActor () -> Void)?
                if let open = actions.openServer {
                    if let target = port.target { run = { open(target) } }
                } else {
                    run = { actions.openPort(port.port) }
                }
                let detail = port.target?.tree.map { "\($0) · Open in the browser" } ?? "Open in the browser"
                return StatusBarMenu.Row(
                    id: "port-\(port.port)", text: port.command.isEmpty ? ":\(port.port)" : "\(port.command)  :\(port.port)",
                    detail: run == nil ? nil : detail, tone: .ok, run: run)
            })
        return StatusBarItem(
            .servers, text: "\(count) running", detail: state.ports.map { ":\($0.port)" }.joined(separator: ", "), tooltip: tooltip, tone: .ok, menu: menu)
    }

    static func needsYou(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem {
        let waiting = state.waiting
        let rows =
            waiting.isEmpty
            ? [StatusBarMenu.Row(id: "none", text: "No agent waits for you")]
            : waiting.map { chat in
                StatusBarMenu.Row(
                    id: chat.chatID, text: chat.chat, detail: chat.workspace, tone: .warn, selected: chat.chatID == state.frontChatID,
                    run: { actions.showChat(chat.chatID, chat.workspaceID) })
            }
        let menu = StatusBarMenu(title: "Waiting for you", rows: rows)
        guard !waiting.isEmpty else {
            return StatusBarItem(.needsYou, text: "No one waits", tooltip: "No agent waits for you", menu: menu)
        }
        let text = waiting.count == 1 ? "1 needs you" : "\(waiting.count) need you"
        return StatusBarItem(.needsYou, text: text, detail: waiting[0].chat, tooltip: "Waiting for you: \(list(waiting.map(\.chat)))", tone: .warn, menu: menu)
    }

    static func cursor(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem? {
        guard let cursor = state.cursor else { return nil }
        return StatusBarItem(
            .cursor, text: "Ln \(cursor.line), Col \(cursor.column)", detail: cursor.file,
            tooltip: "Line \(cursor.line), column \(cursor.column) of \(cursor.file). Click to go to a line", click: { _ in actions.goToLine() })
    }

    static func model(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem? {
        guard let model = state.model, !model.name.isEmpty else { return nil }
        let effort = model.effort.isEmpty ? "" : " with \(model.effort.lowercased()) effort"
        return StatusBarItem(
            .model, text: model.name, detail: model.effort.isEmpty ? nil : model.effort, tooltip: "\(model.name)\(effort), for the chat in front. Click to change", click: { _ in actions.openModelMenu() })
    }

    static func usage(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem? {
        guard let usage = state.usage, usage.fiveHour.isFinite, (0...100).contains(usage.fiveHour) else { return nil }
        let share = Int(usage.fiveHour.rounded())
        let tone: StatusBarItem.Tone = share >= 90 ? .error : share >= 75 ? .warn : .plain
        var tooltip = "\(usage.title): \(share)% of the 5-hour window"
        if let week = usage.week, week.isFinite, (0...100).contains(week) { tooltip += ", \(Int(week.rounded()))% of the week" }
        if usage.resetsAtMs > 0 {
            let reset = Date(timeIntervalSince1970: TimeInterval(usage.resetsAtMs) / 1000)
            tooltip += ". Resets at \(reset.formatted(date: .omitted, time: .shortened))"
        }
        if let menu = usage.menu(actions) {
            return StatusBarItem(.usage, text: "\(share)%", detail: "5-hour window", tooltip: tooltip, tone: tone, menu: menu)
        }
        return StatusBarItem(.usage, text: "\(share)%", detail: "5-hour window", tooltip: tooltip, tone: tone, click: { _ in actions.openUsage() })
    }

    /// Card A2501. "Restart to update", with the web's words (`items.tsx`, `update`).
    static func update(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem? {
        guard let update = state.update else { return nil }
        // A restart of the app stops no chat: they run in the engines, also the Local one.
        let others = state.machines.filter { !$0.isLocal }.map(\.name)
        let goOn = others.isEmpty ? "Chats go on" : "Chats on \(list(others)) go on"
        let menu = StatusBarMenu(
            title: "Bastion \(update.version) is ready",
            rows: [
                StatusBarMenu.Row(id: "now", text: "Restart now", detail: goOn, run: actions.restartNow),
                StatusBarMenu.Row(
                    id: "idle", text: "Restart when idle", detail: "When no agent works on this Mac", selected: update.whenIdle, run: actions.restartWhenIdle),
            ])
        return StatusBarItem(
            .update, text: "Restart to update", detail: update.version, tooltip: "Bastion \(update.version) is ready. Restart now, or when no agent works",
            tone: .accent, menu: menu)
    }

    static func notifications(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem? {
        guard state.unread > 0 else { return nil }
        if state.unread > 1, state.unreadChats.count == state.unread, let menu = actions.unreadMenu?(state.unreadChats) {
            return StatusBarItem(.notifications, text: "\(state.unread)", detail: "to read",
                                 tooltip: "\(state.unread) chats to read. Choose a chat", tone: .accent, menu: menu)
        }
        let tooltip = state.unread == 1 ? "1 chat to read. Click for it" : "\(state.unread) chats to read. Click for the next"
        return StatusBarItem(.notifications, text: "\(state.unread)", detail: "to read", tooltip: tooltip, tone: .accent, click: { _ in actions.nextUnread() })
    }

    /// "a", "a and b", "a, b and c".
    static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}

/// The source of the app's bar: the items of `AppStatusWords` for the state
/// that `read` gives. `refresh` reads again, and tells the bar only when the
/// state changed. Card A2501: with `updates`, the state holds its update,
/// each change of the update reads again, and `updates` gets the work of
/// this Mac after each read.
@MainActor
final class AppStatusSource: NSObject, StatusBarSource {
    private(set) var items: [StatusBarItem] = []
    var changed: (@MainActor () -> Void)?
    let settings: StatusBarSettings
    private let read: @MainActor () -> AppStatusState
    private let actions: AppStatusActions
    private let updates: AppUpdates?
    private(set) var state: AppStatusState

    init(settings: StatusBarSettings, actions: AppStatusActions, updates: AppUpdates? = nil, read: @escaping @MainActor () -> AppStatusState) {
        self.settings = settings
        self.actions = actions
        self.updates = updates
        self.read = read
        state = Self.reading(read, updates)
        super.init()
        items = AppStatusWords.items(state, actions: actions)
        updates?.followChanges { [weak self] in self?.refresh() }
        updates?.working = state.localWorking
    }

    /// Reads the state again; a new one gives new items.
    func refresh() {
        let now = Self.reading(read, updates)
        if now != state {
            state = now
            items = AppStatusWords.items(now, actions: actions)
            changed?()
        }
        // Last: at idle the update's block may quit the app, after the bar took this state.
        updates?.working = now.localWorking
    }

    private static func reading(_ read: @MainActor () -> AppStatusState, _ updates: AppUpdates?) -> AppStatusState {
        var state = read()
        if let updates, let version = updates.version {
            state.update = AppStatusState.Update(version: version, whenIdle: updates.waitsForIdle)
        }
        return state
    }

    /// True for a text whose caret the bar shows.
    var showsCaret: @MainActor (NSTextView) -> Bool = { _ in true }

    @objc private func selectionMoved(_ note: Notification) {
        // Each letter typed in a message, and each text that a chat's list makes, moves a caret that the bar does not show.
        if let text = note.object as? NSTextView, !showsCaret(text) { return }
        refresh()
    }

    /// The source of the app in the dock window of `dock`: it reads `app`
    /// after each render of the app (`followChanges`) and each move of the
    /// cursor of a text in that window.
    static func make(app: AppModel, dock: DockAppHost, style: StyleModel, settings: StatusBarSettings = .shared) -> AppStatusSource {
        let reader = AppStatusReader(app: app, dock: dock)
        let source = AppStatusSource(settings: settings, actions: reader.actions(style: style), updates: app.updates) { reader.read() }
        source.showsCaret = { reader.frontText?.view === $0 }
        app.followChanges { [weak source] in source?.refresh() }
        NotificationCenter.default.addObserver(source, selector: #selector(selectionMoved(_:)), name: Connection.roundTripChanged, object: nil)
        NotificationCenter.default.addObserver(source, selector: #selector(selectionMoved(_:)), name: NSTextView.didChangeSelectionNotification, object: nil)
        NotificationCenter.default.addObserver(source, selector: #selector(selectionMoved(_:)), name: EditorSettings.didChange, object: EditorSettings.shared)
        NotificationCenter.default.addObserver(source, selector: #selector(selectionMoved(_:)), name: .NSCalendarDayChanged, object: nil)
        return source
    }
}

/// Reads `AppStatusState` from the app, and makes its actions.
@MainActor
final class AppStatusReader {
    private weak var app: AppModel?
    private weak var dock: DockAppHost?
    /// The last cursor read, with the text view and the place it came from:
    /// a render with the same caret counts no line again.
    private var lastCursor: (view: ObjectIdentifier, location: Int, length: Int, cursor: AppStatusState.Cursor)?
    /// The line ends of the file in front, with its path and its length.
    private var lastFile: (path: String, length: Int, ends: String)?

    init(app: AppModel, dock: DockAppHost) {
        self.app = app
        self.dock = dock
    }

    func read() -> AppStatusState {
        guard let app else { return AppStatusState() }
        var state = AppStatusState()
        // Card A976: a machine whose token read waits says so, also before
        // its first connection (the Local engine's start reads it first).
        let waits = app.keychainWaits
        // Card A1702: the Machines page's feed keeps the reason line of a
        // machine that needs an update while card A977 tries it again.
        let feed = MachinesFeed.of(app)
        state.machines = app.tabInputs().map { input in
            let machineState: AppStatusState.Machine.State
            if waits.contains(where: { $0.id == input.chip.id }) {
                machineState = .waitingForKeychain
            } else if let line = feed.updateLine(of: input) {
                machineState = .needsUpdate(line)
            } else {
                switch input.connection {
                case .ready: machineState = .ready
                case .connecting, .handshaking: machineState = .connecting
                default: machineState = .offline(input.failure ?? "")
                }
            }
            let ping = machineState == .ready && !input.isLocal ? app.chat.connection(input.chip.id)?.roundTripMilliseconds : nil
            return AppStatusState.Machine(id: input.chip.id, name: input.chip.name, isLocal: input.isLocal, state: machineState, pingMs: ping)
        }
        for record in waits where !state.machines.contains(where: { $0.id == record.id }) {
            state.machines.append(AppStatusState.Machine(id: record.id, name: record.name, isLocal: record.isLocal, state: .waitingForKeychain))
        }
        let dots = app.chat.railDots()
        let hosts = app.work.hosts()
        Self.addWork(to: &state.machines, hosts: hosts, dots: dots, address: { app.hostRecord($0)?.endpoint })
        let selection = app.work.selected
        state.hostID = selection?.hostID ?? app.work.currentHostID ?? state.machines.first?.id
        if let selection {
            let workspaceID = selection.workspace.workspaceID
            state.workspaceID = workspaceID
            if let work = hosts.first(where: { $0.chip.id == selection.hostID })?.work, !work.isChiefWorkspace(workspaceID) {
                state.stage = WorkspaceStages.progress(ofWorkspace: workspaceID, in: work)
            }
            let key = ReviewController.Key(hostID: selection.hostID, workspaceID: workspaceID)
            let git = app.review.key == key ? app.review.git : nil
            state.branch = selection.workspace.branch.isEmpty ? nil : selection.workspace.branch
            if let report = app.review.currentGitReport(for: selection), !report.noOrigin, report.fetchError.isEmpty {
                state.unpushed = Int(report.unpushed)
            }
            if let git, git.hasPullRequest {
                let pullRequest = git.pullRequest
                state.checks = AppStatusState.Checks(
                    passed: Int(pullRequest.checksPassed), failed: Int(pullRequest.checksFailed),
                    running: pullRequest.checks.filter { $0.state == .pending }.map(\.name))
            }
            state.ports = StatusPortTarget.rows(for: selection, in: app)
            if app.review.key == key, let diff = app.review.diff {
                state.diff = AppStatusState.Diff(added: diff.added, removed: diff.removed, files: diff.files.count)
            }
            state.terminals = Self.terminals(for: selection, in: app)
        }
        state.waiting = dots.filter { $0.dot == .needsYou }.map { dot in
            AppStatusState.Waiting(
                chatID: dot.id, workspaceID: dot.workspaceID, chat: dot.chatTitle.isEmpty ? "New chat" : dot.chatTitle,
                workspace: dot.workspaceName.isEmpty ? "New workspace" : dot.workspaceName)
        }
        state.working = dots.filter { $0.dot == .working }.map { dot in
            AppStatusState.Waiting(
                chatID: dot.id, workspaceID: dot.workspaceID, chat: dot.chatTitle.isEmpty ? "New chat" : dot.chatTitle,
                workspace: dot.workspaceName.isEmpty ? "New workspace" : dot.workspaceName)
        }
        state.unread = NextUnread.count(rail: dots)
        if state.unread > 1 { state.unreadChats = StatusUnreadChat.list(dots, in: app) }
        state.frontChatID = app.chat.shown?.chatID
        if let source = app.usage.summarySource,
           !state.machines.contains(where: { $0.id == source.hostID && $0.state == .ready }) {
            app.usage.invalidateSummarySource()
        }
        if let selection {
            state.week = StatusWorkspaceWeek(selection: state, hosts: hosts, usage: app.usage, connection: app.chat.connection(selection.hostID))
        }
        state.retry = StatusRetry.current(hosts: hosts, front: app.chat.shown, held: app.chat.heldState(ofChat:onHost:))
        if let slot = app.chat.frontSlot {
            let composer = slot.pane.composer.model
            var name = composer.modelLabel
            if case .loaded(let list)? = composer.modelList { name = ModelChoices.label(modelID: composer.modelID, list: list) }
            state.model = AppStatusState.Model(name: name, effort: composer.effort.isEmpty ? "" : ModelChoices.effortName(composer.effort))
            if let dock, !dock.controller.home.isOn, !dock.controller.chief.isOn,
               app.chat.shown == slot.chat, dock.frontChats.contains(slot.chat.chatID),
               app.chat.isReady(slot.chat.hostID), !app.chat.isBehind(ofChat: slot.chat.chatID, onHost: slot.chat.hostID),
               let held = app.chat.heldState(ofChat: slot.chat.chatID, onHost: slot.chat.hostID) {
                state.readMeters(chat: slot.chat, held: held, hosts: hosts, modelID: composer.modelID, account: composer.account,
                                 usage: app.usage, connection: app.chat.connection(slot.chat.hostID))
            }
        }
        state.cursor = cursor()
        if let file = app.review.fileInFront {
            let text = file.text as NSString
            // Read again only for another file, or a text of another length.
            if lastFile?.path != file.path || lastFile?.length != text.length {
                lastFile = (file.path, text.length, AppStatusWords.lineEnds(of: text))
            }
            state.language = AppStatusWords.language(ofFile: file.path)
            state.lineEnds = lastFile?.ends
            state.tabSize = EditorSettings.shared.tabSize
        }
        return state
    }

    private static func terminals(for selection: WorkSelection, in app: AppModel) -> [AppStatusState.Terminal] {
        let workspace = selection.workspace
        guard let host = app.hosts[selection.hostID], app.order.contains(selection.hostID) else { return [] }
        let rows = host.state.terminals.filter { terminal in
            if case .exited = terminal.state { return false }
            return terminal.workspaceID == workspace.workspaceID
        }
        var running = Set<String>()
        if !rows.isEmpty, BastionID.isValid(workspace.workspaceID), workspace.createdMs > 0,
           workspace.state == .ready || workspace.state == .creating,
           workspace.moveID.isEmpty, workspace.movedToHostID.isEmpty, workspace.movedMs == 0,
           host.work.workspaces.filter({ $0.workspaceID == workspace.workspaceID }) == [workspace],
           LiveMachineTarget.resolve(selection.hostID, in: app) != nil,
           let sample = host.state.terminalActivity(workspaceID: workspace.workspaceID) {
            for terminal in sample.running where terminal.createdMs >= workspace.createdMs {
                running.insert(terminal.id)
            }
        }
        let names = rows.map { $0.name.isEmpty ? $0.title : $0.name }
        let counts = running.isEmpty ? [:] : Dictionary(grouping: names, by: { $0 }).mapValues(\.count)
        return rows.enumerated().map { index, terminal in
            guard running.contains(terminal.id) else {
                return AppStatusState.Terminal(id: terminal.id, title: names[index])
            }
            // A program controls the shell title. Never use it to identify a running command.
            let name = terminal.name
            let safe = name.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_-]*/) != nil && !ToolCallText.sensitive(name)
            let title = safe && counts[name] == 1 ? name : "Terminal \(index + 1)"
            return AppStatusState.Terminal(id: terminal.id, title: title, runningAtLastCheck: true)
        }
    }

    /// The file in front and the text view that shows it.
    var frontText: (path: String, view: NSTextView)? {
        guard let path = app?.review.fileInFront?.path,
            let view = dock?.controller.dock.panel(DockReviewHost.filePanelID(path))?.view, let text = Self.textView(in: view)
        else { return nil }
        return (path, text)
    }

    /// The line and the column of the caret in the file in front.
    private func cursor() -> AppStatusState.Cursor? {
        guard let (path, text) = frontText else {
            lastCursor = nil
            return nil
        }
        let location = text.selectedRange().location
        let string = text.string as NSString
        let file = (path as NSString).lastPathComponent
        if let last = lastCursor, last.view == ObjectIdentifier(text), last.location == location, last.length == string.length, last.cursor.file == file {
            return last.cursor
        }
        let cursor = Self.cursor(in: string, at: location, file: file)
        lastCursor = (ObjectIdentifier(text), location, string.length, cursor)
        return cursor
    }

    /// The line and the column (from 1) of `location` in `text`. Every
    /// line end counts: `\n`, `\r\n` and `\r`.
    static func cursor(in text: NSString, at location: Int, file: String) -> AppStatusState.Cursor {
        let location = min(max(0, location), text.length)
        let lineStart = text.lineRange(for: NSRange(location: location, length: 0)).location
        var line = 1
        var index = 0
        while index < lineStart {
            index = NSMaxRange(text.lineRange(for: NSRange(location: index, length: 0)))
            line += 1
        }
        return AppStatusState.Cursor(line: line, column: location - lineStart + 1, file: file)
    }

    /// The code of an editor: the first text view under `view`.
    private static func textView(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView { return text }
        return view.subviews.lazy.compactMap(textView(in:)).first
    }

    /// Card A3101. Each machine's address, and its listed workspaces with
    /// those that work and those that wait for the owner (a workspace counts
    /// once, however many of its chats do).
    static func addWork(
        to machines: inout [AppStatusState.Machine], hosts: [WorkHost], dots: [ChatDotInfo], address: (String) -> HostRecord.Endpoint?
    ) {
        for index in machines.indices {
            if case .webSocket(let url)? = address(machines[index].id) { machines[index].address = url.host(percentEncoded: false) ?? "" }
            guard let host = hosts.first(where: { $0.chip.id == machines[index].id }) else { continue }
            let ids = Set(WorkController.active(host.work).workspaces.map(\.workspaceID))
            let mine = dots.filter { ids.contains($0.workspaceID) }
            machines[index].workspaces = ids.count
            machines[index].working = Set(mine.filter { $0.dot == .working }.map(\.workspaceID)).count
            machines[index].needsYou = Set(mine.filter { $0.dot == .needsYou }.map(\.workspaceID)).count
        }
    }

    func actions(style: StyleModel) -> AppStatusActions {
        let showDrawer: @MainActor (DrawerKind) -> Void = { [weak self] kind in
            self?.dock?.reviewHost.show(kind)
        }
        let openServer: @MainActor (StatusPortTarget) -> Void = { [weak self] target in
            guard let app = self?.app else { return }
            target.open(in: app)
        }
        let showChat: @MainActor (String, String) -> Void = { [weak self] chatID, workspaceID in
            self?.app?.showChat(chatID, inWorkspace: workspaceID)
        }
        let showTerminal: @MainActor (String) -> Void = { [weak self] terminalID in
            guard let dock = self?.dock?.controller.dock else { return }
            let panel = DockAppHost.terminalPanelID(terminalID)
            dock.setGroup(holding: panel, visible: true)
            dock.change { $0.add(panel) }
        }
        let openUsage: @MainActor () -> Void = { [weak self] in
            if SettingsPage.usage.isBuilt {
                SettingsWindowController.open(page: .usage, style: style)
            } else {
                self?.app?.usage.open()
            }
        }
        var openMachines: (@MainActor () -> Void)?
        if SettingsPage.machines.isBuilt {
            openMachines = { SettingsWindowController.open(page: .machines, style: style) }
        }
        return AppStatusActions(
            showDrawer: showDrawer, openServer: openServer, showChat: showChat, showTerminal: showTerminal, openModelMenu: { [weak self] in self?.openModelMenu() },
            openUsage: openUsage, nextUnread: { [weak self] in self?.app?.showNextUnread() },
            unreadMenu: { [weak self] chats in StatusUnreadChat.menu(chats, in: self?.app) },
            goToLine: { [weak self] in self?.dock?.controller.openPalette(":") }, openMachines: openMachines,
            connectAgain: { [weak self] in self?.app?.connectAgain($0) }, restartNow: { [weak self] in self?.app?.updates.restartNow() },
            restartWhenIdle: { [weak self] in self?.app?.updates.restartWhenIdle() },
            openTabSize: { SettingsWindowController.open(page: .editor, row: EditorSetting.tabSize.id, style: style) },
            showRetry: { [weak self] target in
                guard let app = self?.app, app.chat.hostID(ofWorkspace: target.workspaceID) == target.hostID,
                    let work = app.work.hosts().first(where: { $0.chip.id == target.hostID })?.work,
                    work.chats.contains(where: { $0.workspaceID == target.workspaceID && $0.chatID == target.chatID })
                else { return }
                app.showChat(target.chatID, inWorkspace: target.workspaceID)
            })
    }

    /// The composer's model menu of the chat in front, as a click on its
    /// model opens it: its tab comes forward first.
    private func openModelMenu() {
        guard let app, let dock, let shown = app.chat.shown else { return }
        let panel = DockChatHost.panelID(shown.chatID)
        dock.controller.dock.setGroup(holding: panel, visible: true)
        dock.controller.dock.change { $0.activate(panel) }
        dock.controller.root.layoutSubtreeIfNeeded()
        guard let composer = app.chat.frontSlot?.pane.composer, let pill = Self.view(in: composer, id: ComposerID.model), let window = pill.window,
            let event = NSEvent.mouseEvent(
                with: .leftMouseDown, location: pill.convert(CGPoint(x: pill.bounds.midX, y: pill.bounds.midY), to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1)
        else { return }
        pill.mouseDown(with: event)
    }

    private static func view(in root: NSView, id: String) -> NSView? {
        if root.identifier?.rawValue == id { return root }
        return root.subviews.lazy.compactMap { view(in: $0, id: id) }.first
    }
}
