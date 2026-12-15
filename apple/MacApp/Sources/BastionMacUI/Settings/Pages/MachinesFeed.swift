import AppKit
import Combine
import BastionKit

// Card A947. What the Machines page reads of the app and does in it: the
// hosts as `AppModel.machineFacts` gives them, again after each change of
// the app (its `onChange`, the one signal it has; no polling), the words of
// each row, and the actions of the host chip's menu, "Add a phone" and "Add
// a machine…", which are the app's own: nothing here opens a sheet itself.

/// One machine as its row shows it: the web's `MachinesSection` row.
struct MachineEntry: Equatable, Identifiable, Sendable {
    /// The state at the right of the row, in the words and colors of the status bar's machine item.
    enum State: Equatable, Sendable {
        case runningHere, connected, connecting
        /// Not connected, and why, in the words of the "+" menu.
        case notConnected(String)
        /// Card A1702 (CONTRACTS-17.md 2.4). Its engine answered "update required", with the reason line
        /// ("Update Bastion on <machine>." or "Update Bastion on this Mac."). Not connected, so in its color.
        case needsUpdate(String)

        /// The words at the right of the row.
        var word: String {
            switch self {
            case .runningHere: "Running here"
            case .connected: "Connected"
            case .connecting: "Connecting…"
            case .notConnected: "Not connected"
            case .needsUpdate: "Needs an update"
            }
        }

        /// The color of its dot: the status bar's tone for the same state.
        var tone: StatusBarItem.Tone {
            switch self {
            case .runningHere, .connected: .ok
            case .connecting: .busy
            case .notConnected, .needsUpdate: .error
            }
        }

        /// What the dot and its words say in full, for the tooltip and VoiceOver.
        var sentence: String {
            switch self {
            case .runningHere: "Running here, on this Mac"
            case .connected: "Connected"
            case .connecting: "Connecting…"
            case .notConnected(let why): why.isEmpty ? "Not connected" : why
            case .needsUpdate(let line): "Needs an update. \(line)"
            }
        }

        /// Card A1702. The line under the name of a machine that needs an update; nil for the other states.
        var reason: String? {
            if case .needsUpdate(let line) = self { return line }
            return nil
        }
    }

    let id: String
    let name: String
    /// Its model, "MacBook Pro", where the app knows it: this Mac's.
    let kind: String?
    let glyph: MachineGlyph
    /// What the app knows of it, "macOS 26.1, Engine 0a0e1d32ab12, 3 workspaces": a value the app does not have is
    /// left out.
    let detail: String
    let state: State

    /// The rows of the page: this Mac first, then the others in the chip menu's order.
    static func lines(_ facts: [AppModel.MachineFacts], thisMac: MachinesThisMac) -> [MachineEntry] {
        (facts.filter(\.isLocal) + facts.filter { !$0.isLocal }).map { line($0, thisMac: thisMac) }
    }

    static func line(_ facts: AppModel.MachineFacts, thisMac: MachinesThisMac) -> MachineEntry {
        var parts: [String] = []
        if facts.isLocal {
            parts.append(thisMac.system)
        } else {
            if let system = system(facts.os) { parts.append(system) }
            // Another host is a WebSocket on the tailnet (ARCHITECTURE.md section 1).
            parts.append("over Tailscale")
        }
        // The build comes from the host: shown as text, never as a line break or a control.
        if !facts.build.isEmpty { parts.append("Engine \(PairSheetModel.shown(facts.build))") }
        if let count = facts.workspaces { parts.append(workspaces(count)) }
        return MachineEntry(
            id: facts.id, name: facts.name, kind: facts.isLocal ? thisMac.kind : nil, glyph: facts.isLocal ? thisMac.glyph : .machine,
            detail: parts.joined(separator: ", "), state: state(facts))
    }

    /// `Welcome.os` for people; nil for a value the contract does not name.
    static func system(_ os: String) -> String? {
        switch os {
        case "macos": "macOS"
        case "linux": "Linux"
        default: nil
        }
    }

    static func workspaces(_ count: Int) -> String {
        switch count {
        case 0: "no workspaces"
        case 1: "1 workspace"
        default: "\(count) workspaces"
        }
    }

    /// Ready, connecting for the first time, or not connected: once a try failed, the next tries say why, as the
    /// "+" menu does, and the row does not blink between two states. Card A1702: refused with `UPDATE_REQUIRED`, it
    /// needs an update, with `reason` as its line (the feed keeps it so while card A977 tries it again).
    static func state(_ facts: AppModel.MachineFacts) -> State {
        switch facts.connection {
        case .ready: return facts.isLocal ? .runningHere : .connected
        case .connecting, .handshaking: return facts.failed ? .notConnected(facts.reason) : .connecting
        case .disconnected: return .notConnected(facts.failed ? facts.reason : "")
        case .rejected(.updateRequired): return .needsUpdate(facts.reason)
        case .rejected, .unverified, .keyMissing: return .notConnected(facts.reason)
        }
    }

    // Card A1702 (CONTRACTS-17.md 2.4): a machine that needs an update.

    /// The reason line of a host too old for this Mac: `AppModel.updateText` with no range in the reject.
    @MainActor
    static func olderHostLine(_ name: String) -> String {
        AppModel.updateText(nil, hostName: name)
    }

    /// The reason line of a host newer than this Mac: `AppModel.updateText` with a range that this Mac is below.
    /// Nothing on the machine is to update then, so its menu has no "Update…".
    @MainActor
    static var olderMacLine: String {
        var reject = BNReject()
        reject.protocolMax = Limits.protocolVersionMin
        return AppModel.updateText(reject, hostName: "")
    }

    /// The reason line of a host that needs an update, after a read that found it in `connection`, with `failure`
    /// the app's last failure of it (`HostTabsInput.failure`) and `kept` the line of the read before; nil: it does
    /// not need one, or the app cannot tell now.
    /// - Refused with `UPDATE_REQUIRED`: the line that the app made of the reject. The app makes it a moment after
    ///   the state changed, and until then still holds the cause of an earlier failure: the kept line then, else
    ///   the one of a host too old, as the "+" menu says.
    /// - Connecting or handshaking: the kept line. Card A977 tries such a host again every minute through these two
    ///   states, and its row keeps its state and does not blink.
    /// - Else nil: it connected, it does not answer, or it refused for another reason.
    @MainActor
    static func updateLine(name: String, connection: ConnectionState, failure: String?, kept: String?) -> String? {
        switch connection {
        case .rejected(.updateRequired):
            if let failure, failure == olderHostLine(name) || failure == olderMacLine { return failure }
            return kept ?? olderHostLine(name)
        case .connecting, .handshaking:
            return kept
        case .ready, .disconnected, .rejected, .unverified, .keyMissing:
            return nil
        }
    }
}

/// The hosts of one app for the Machines page, and its actions there. One for each app (`of(_:)`), which follows
/// the app's `onChange` from its first page on, and reads the hosts again only while a page shows them (`watch`):
/// the app changes at each of its redraws, and the Settings window is mostly closed (card A951b).
///
/// Card A1702. It also keeps, at every change, the reason line of each host that needs an update (`updates`): a
/// host refused with `UPDATE_REQUIRED` stays so in `facts` while card A977 tries it again, and the status bar's
/// Machines menu reads the same lines (`updateLine(of:)`). The status bar makes the feed of its app at launch.
@MainActor
final class MachinesFeed: ObservableObject {
    /// The hosts as the page shows them: a host that needs an update is refused with `UPDATE_REQUIRED`, its reason
    /// line as `reason`, also while a try of card A977 connects.
    @Published private(set) var facts: [AppModel.MachineFacts]
    private(set) weak var app: AppModel?
    /// Opens a menu under `anchor`, at its right edge when `rightAligned`, and answers whether an item was picked.
    /// A test gives its own: a menu that pops up waits for the mouse.
    var present: @MainActor (_ menu: NSMenu, _ anchor: NSView?, _ rightAligned: Bool) -> Bool = MachinesFeed.popUp
    /// Card A1702. The reason line of each host that needs an update, by host ID, as the last change of the app
    /// left them (`MachineEntry.updateLine`).
    private(set) var updates: [String: String] = [:]

    /// The identifier of "Update…" in the menu of a row.
    static let updateItem = "machines.update"

    private static var feeds: [ObjectIdentifier: MachinesFeed] = [:]
    /// The pages (a list of rows) that show the hosts now.
    private var watchers = 0
    // A reconnect can replace a socket even if every visible fact stays the same.
    let loadVisits = NSHashTable<DashboardMachineLoad>.weakObjects()
    let latencyVisits = NSHashTable<MachinesLatency>.weakObjects()

    /// The feed of `app`, made at the first ask.
    static func of(_ app: AppModel) -> MachinesFeed {
        feeds = feeds.filter { $0.value.app != nil }
        if let feed = feeds[ObjectIdentifier(app)], feed.app === app { return feed }
        let feed = MachinesFeed(app: app)
        feeds[ObjectIdentifier(app)] = feed
        return feed
    }

    private init(app: AppModel) {
        self.app = app
        facts = []
        noteUpdates()
        facts = shown(app.machineFacts)
        app.followChanges { [weak self] in
            guard let self else { return }
            // Card A1702: at every change, as a refusal and the tries after it come while no page shows.
            self.noteUpdates()
            guard self.isWatched else { return }
            self.refresh()
        }
    }

    /// A page shows the hosts: they are read again at each change of the app.
    var isWatched: Bool { watchers > 0 }

    /// A page that shows the hosts comes (`true`: they are read at once, as they are now) or goes.
    func watch(_ shows: Bool) {
        watchers = max(0, watchers + (shows ? 1 : -1))
        if shows {
            noteUpdates()
            refresh()
        }
    }

    /// Reads the hosts again; the page draws again only when they changed.
    func refresh() {
        let now = shown(app?.machineFacts ?? [])
        if now != facts { facts = now }
        for load in loadVisits.allObjects { load.refresh() }
        for visit in latencyVisits.allObjects { visit.refresh() }
    }

    /// The hosts as the app has them now, read at the ask: for the window's search and the command bar, which ask
    /// while no page shows them.
    var current: [AppModel.MachineFacts] { app.map { shown($0.machineFacts) } ?? facts }

    // Card A1702: the machines that need an update.

    /// The reason line of `input` now when it needs an update, else nil: from its state and the line kept at the
    /// last change. The status bar's Machines menu asks it at each of its reads.
    func updateLine(of input: HostTabsInput) -> String? {
        MachineEntry.updateLine(name: input.chip.name, connection: input.connection, failure: input.failure, kept: updates[input.chip.id])
    }

    /// Keeps the reason line of each host that needs an update now. The hosts' states are read whether a page shows
    /// or not: a few values for each host, and nothing is published.
    private func noteUpdates() {
        var now: [String: String] = [:]
        for input in app?.tabInputs() ?? [] {
            now[input.chip.id] = updateLine(of: input)
        }
        updates = now
    }

    /// `facts` as the page shows them: a host that needs an update refused with `UPDATE_REQUIRED`, with its line.
    private func shown(_ facts: [AppModel.MachineFacts]) -> [AppModel.MachineFacts] {
        facts.map { fact in
            guard let line = updates[fact.id] else { return fact }
            var held = fact
            held.connection = .rejected(.updateRequired)
            held.reason = line
            held.failed = true
            return held
        }
    }

    // The host chip's menu.

    /// The menu that the host chip opens for this host: the same items, which do the same. Card A1702: for a
    /// machine too old for this Mac, "Update…" first, which opens "Add a machine" as "Add a machine…" does; its
    /// check finds the machine's record and installs with `--update`. A machine newer than this Mac has none:
    /// this Mac is the one to update.
    func menu(forHost hostID: String) -> NSMenu? {
        guard let menu = app?.fullHostChipMenu(forHost: hostID) else { return nil }
        if let line = updates[hostID], line != MachineEntry.olderMacLine {
            let item = MachinesMenuItem.make("Update…") { [weak self] in self?.app?.openAddMachine() }
            item.identifier = NSUserInterfaceItemIdentifier(Self.updateItem)
            item.toolTip = line
            menu.insertItem(item, at: 0)
        }
        return menu
    }

    /// The "…" of a row: the chip's menu of its host, under the button.
    func openMenu(forHost hostID: String, under anchor: NSView?) {
        guard let menu = menu(forHost: hostID) else { return }
        if present(menu, anchor, true) { showSheet() }
    }

    // "Add a phone".

    /// The hosts that can take a phone now, in the chip menu's order.
    var phoneHosts: [AppModel.MachineFacts] { facts.filter(\.canApprove) }

    /// "Add a phone" is on: a host can take a phone, or this Mac can say where to add one.
    var canAddPhone: Bool { !phoneHosts.isEmpty || facts.contains(where: \.isLocal) }

    /// "Add a phone", as the chip menu's "Add a phone…" of a host: the one host that can take a phone; with
    /// several, a menu of them; with none, this Mac's sheet, which says to use a host that stays on.
    func addPhone(under anchor: NSView?) {
        guard let app else { return }
        let hosts = phoneHosts
        if hosts.count > 1 {
            let menu = NSMenu()
            menu.autoenablesItems = false
            for host in hosts {
                let item = MachinesMenuItem.make("Add a phone to \(PairSheetModel.shown(host.name))") { [weak app] in
                    app?.pairing.addPhone(onHost: host.id)
                }
                menu.addItem(item)
            }
            if present(menu, anchor, false) { showSheet() }
            return
        }
        guard let host = hosts.first ?? facts.first(where: \.isLocal) else { return }
        app.pairing.addPhone(onHost: host.id)
        showSheet()
    }

    // "Add a machine…".

    /// "Add a machine…": part 8's dialog, as the chip menu's item opens it.
    func addMachine() {
        app?.openAddMachine()
        showSheet()
    }

    /// The sheets open in the app's window: it comes in front of Settings while one is over it. A window that is not
    /// on the screen (a test's) stays off it.
    private func showSheet() {
        guard let app, app.host.shownSheet != nil, let window = app.host.window, window.isVisible || window.isMiniaturized else { return }
        window.makeKeyAndOrderFront(nil)
    }

    /// The menu under `anchor`, as the chip's opens under the chip.
    private static func popUp(_ menu: NSMenu, under anchor: NSView?, rightAligned: Bool) -> Bool {
        guard let anchor else { return false }
        let x = rightAligned ? anchor.bounds.maxX - menu.size.width : anchor.bounds.minX
        let y = anchor.isFlipped ? anchor.bounds.maxY + MachinesMetrics.menuGap : anchor.bounds.minY - MachinesMetrics.menuGap
        return menu.popUp(positioning: nil, at: NSPoint(x: x, y: y), in: anchor)
    }
}

/// An item of a menu of the page, which keeps the object it calls (a menu item holds its target weakly).
@MainActor
final class MachinesMenuItem: NSObject {
    private let run: @MainActor () -> Void

    private init(_ run: @escaping @MainActor () -> Void) {
        self.run = run
    }

    static func make(_ title: String, run: @escaping @MainActor () -> Void) -> NSMenuItem {
        let target = MachinesMenuItem(run)
        let item = NSMenuItem(title: title, action: #selector(pick(_:)), keyEquivalent: "")
        item.target = target
        item.representedObject = target
        return item
    }

    @objc private func pick(_ sender: Any?) {
        run()
    }
}
