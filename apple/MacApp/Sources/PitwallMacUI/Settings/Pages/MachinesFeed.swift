import AppKit
import Combine
import PitwallKit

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

        /// The words at the right of the row.
        var word: String {
            switch self {
            case .runningHere: "Running here"
            case .connected: "Connected"
            case .connecting: "Connecting…"
            case .notConnected: "Not connected"
            }
        }

        /// The color of its dot: the status bar's tone for the same state.
        var tone: StatusBarItem.Tone {
            switch self {
            case .runningHere, .connected: .ok
            case .connecting: .busy
            case .notConnected: .error
            }
        }

        /// What the dot and its words say in full, for the tooltip and VoiceOver.
        var sentence: String {
            switch self {
            case .runningHere: "Running here, on this Mac"
            case .connected: "Connected"
            case .connecting: "Connecting…"
            case .notConnected(let why): why.isEmpty ? "Not connected" : why
            }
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
    /// "+" menu does, and the row does not blink between two states.
    static func state(_ facts: AppModel.MachineFacts) -> State {
        switch facts.connection {
        case .ready: return facts.isLocal ? .runningHere : .connected
        case .connecting, .handshaking: return facts.failed ? .notConnected(facts.reason) : .connecting
        case .disconnected: return .notConnected(facts.failed ? facts.reason : "")
        case .rejected, .unverified, .keyMissing: return .notConnected(facts.reason)
        }
    }
}

/// The hosts of one app for the Machines page, and its actions there. One for each app (`of(_:)`), which follows
/// the app's `onChange` from its first page on, and reads the hosts again only while a page shows them (`watch`):
/// the app changes at each of its redraws, and the Settings window is mostly closed (card A951b).
@MainActor
final class MachinesFeed: ObservableObject {
    @Published private(set) var facts: [AppModel.MachineFacts]
    private(set) weak var app: AppModel?
    /// Opens a menu under `anchor`, at its right edge when `rightAligned`, and answers whether an item was picked.
    /// A test gives its own: a menu that pops up waits for the mouse.
    var present: @MainActor (_ menu: NSMenu, _ anchor: NSView?, _ rightAligned: Bool) -> Bool = MachinesFeed.popUp

    private static var feeds: [ObjectIdentifier: MachinesFeed] = [:]
    /// The pages (a list of rows) that show the hosts now.
    private var watchers = 0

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
        facts = app.machineFacts
        // After the app's other followers (the status bar's), as they chain theirs.
        let previous = app.onChange
        app.onChange = { [weak self] in
            previous?()
            guard let self, self.isWatched else { return }
            self.refresh()
        }
    }

    /// A page shows the hosts: they are read again at each change of the app.
    var isWatched: Bool { watchers > 0 }

    /// A page that shows the hosts comes (`true`: they are read at once, as they are now) or goes.
    func watch(_ shows: Bool) {
        watchers = max(0, watchers + (shows ? 1 : -1))
        if shows { refresh() }
    }

    /// Reads the hosts again; the page draws again only when they changed.
    func refresh() {
        let now = app?.machineFacts ?? []
        if now != facts { facts = now }
    }

    /// The hosts as the app has them now, read at the ask: for the window's search and the command bar, which ask
    /// while no page shows them.
    var current: [AppModel.MachineFacts] { app?.machineFacts ?? facts }

    // The host chip's menu.

    /// The menu that the host chip opens for this host: the same items, which do the same.
    func menu(forHost hostID: String) -> NSMenu? {
        app?.fullHostChipMenu(forHost: hostID)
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
