import AppKit
import BastionKit
import SwiftUI

// Card A955. The Dashboard as a tab of the dock (the web's `openDashboardTab`,
// testing-ui/app/variants/v11-graphite-dock.tsx 238): one tab only, opened from
// the "+" of a group, the command bar and the menu "Dashboard"; opening it again
// brings the one tab forward, on the page asked. Its place is saved with the
// dock's layout as the other tabs' are. The tab is a panel of the dock while it
// is open (or a saved layout holds it), and forgotten once it is closed, so the
// "+" never lists it among the closed tabs: it has its own item there.
//
// It reads the app through the window it joins: the window's work and chat
// controllers, which the app (`AppModel`, through `DockAppHost.join`) and the
// fixture give every dock window. The lead's registration of the real app,
// `SettingsWindowController.app`, holds the same controllers; the tab needs
// nothing more of it.
//
// Part 22, card A2206. Home (CONTRACTS-22.md 6.2) shows this same view, beside
// the Sidebar: the window lends it to Home while Home is on (`HomeStage`), and
// the tab, when it is open, takes it back after. One model, one view: the page
// picked in Home is the tab's, and a page never shows twice (the cards of
// "Needs you" keep every rule of card A959 there).

@MainActor
final class DashboardController {
    /// The id of its panel, as the web's.
    nonisolated static let panelID = "dashboard"

    let model: DashboardModel
    let view: NSHostingView<DashboardView>
    private(set) var panel: DockPanel
    private weak var owner: DockWindowController?
    /// Card A959b. The rows of the chats that wait, made again only when a chat changed.
    private let reader = NeedsYouReader()
    /// The clock of the open tab: it reads the app again each half minute.
    private var ticker: Task<Void, Never>?
    /// Card A2206. True while Home shows the view: it reads the app as the tab in front does.
    private(set) var isInHome = false

    /// Card A955d. Where "closed" is kept: a tab the person closed stays closed in every workspace, and at the next
    /// start, until it is opened again.
    static let closedKey = "bastion.dashboard.closed"
    private let defaults: UserDefaults

    init(style: StyleModel, defaults: UserDefaults = SettingsDefaults.app()) {
        self.defaults = defaults
        model = DashboardModel(style: style, defaults: defaults)
        view = NSHostingView(rootView: DashboardView(model: model))
        view.sizingOptions = []
        view.identifier = NSUserInterfaceItemIdentifier(Self.panelID)
        panel = DockPanel(id: Self.panelID, title: "Dashboard", isWork: true, view: view)
        panel.glyph = .dashboard
    }

    /// Joins the window `owner`: the tab reads its work and its chats, a click on an agent opens its chat there,
    /// and the "+" of each group offers the tab.
    func join(_ owner: DockWindowController) {
        self.owner = owner
        watchWindow(owner.window)
        model.read = { [weak owner, reader] in Self.read(work: owner?.work, chat: owner?.chat, reader: reader) }
        model.openChat = { [weak owner] agent in Self.openChat(agent, in: owner) }
        reader.watches.changed = { [weak self] in self?.refresh() }
        model.needsYou.send = { [weak self, weak owner] item, action, done in
            if item.follow != nil {
                guard let self else { return done("Dashboard closed.") }
                self.sendFollowed(item, action: action, chat: owner?.chat, done: done)
            } else {
                Self.send(action, for: item, chat: owner?.chat, done: done)
            }
        }
        owner.dock.openDashboard = { [weak self] group in self?.open(in: group) }
        owner.dock.onPlace.append { [weak self] in self?.placed() }
        owner.dock.onUse.append { [weak self] panel in
            guard panel == Self.panelID else { return }
            self?.refresh()
            // Card A1002: a page that asks the hosts asks again each time it comes forward.
            self?.model.cameForward()
        }
    }

    /// Card A959e. The window's moves, sizes and visibility: a page that moves on the screen as a whole, or a window
    /// not visible, gives each card of "Needs you" its delay anew.
    private var windowWatches: [NSObjectProtocol] = []

    private func watchWindow(_ window: NSWindow?) {
        guard let window else { return }
        let center = NotificationCenter.default
        let moves: [Notification.Name] = [NSWindow.didMoveNotification, NSWindow.didResizeNotification]
        for name in moves {
            windowWatches.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.model.restartNeedsYouDelays() }
            })
        }
        windowWatches.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self, weak window] _ in
            MainActor.assumeIsolated { self?.model.noteNeedsYouWindow(visible: window?.occlusionState.contains(.visible) ?? false) }
        })
        for (name, visible) in [(NSWindow.didMiniaturizeNotification, false), (NSWindow.didDeminiaturizeNotification, true)] {
            windowWatches.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.model.noteNeedsYouWindow(visible: visible) }
            })
        }
        for (name, visible) in [(NSApplication.didHideNotification, false), (NSApplication.didUnhideNotification, true)] {
            windowWatches.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.model.noteNeedsYouWindow(visible: visible) }
            })
        }
    }

    /// What the tab shows of the app now: every chat of `chat`'s hosts with its rail dot.
    static func read(work: WorkController?, chat: ChatController?, reader: NeedsYouReader = NeedsYouReader()) -> DashboardState {
        guard let chat else { return DashboardState() }
        let hosts = work?.hosts() ?? chat.hosts()
        var state = DashboardState.make(hosts: hosts, dots: chat.railDots(), lists: chat.part5.agentLists)
        state.asks = NeedsYouItem.items(of: state, chat: chat, hosts: hosts, reader: reader)
        // Card A955c. Since when each agent waits, where the app holds its chat's state: the time of the tool call
        // that waits for the owner (its first approval's).
        func since(_ agent: DashboardAgent) -> DashboardAgent {
            var agent = agent
            agent.children = agent.children.map(since)
            guard agent.status == .needsYou,
                let held = NeedsYouItem.heldState(ShownChat(hostID: agent.hostID, workspaceID: agent.workspaceID, chatID: agent.id), in: chat),
                let approval = held.approvals.first, let entry = held.entries.last(where: { $0.id == approval.itemID }), entry.tsMs >= DashboardState.knownFrom
            else { return agent }
            agent.waitsSinceMs = entry.tsMs
            return agent
        }
        state.leads = state.leads.map(since)
        return state
    }

    /// Card A959. A button of "Needs you", sent as the chat's own card sends it: an approval as the chat's answer
    /// does (`ChatController.answer`: the same call, in the same queue of its host, a failure said in the chat as
    /// "The answer was not sent"), with the chat's guard of a workspace that moves or moved; a notice's button
    /// through the chat's `run`, which checks it itself. Card A959b: `done` gets the error in the chat's words, or
    /// nil once the host took it.
    static func send(_ action: NeedsYouAction, for item: NeedsYouItem, chat: ChatController?, done: @escaping @MainActor (String?) -> Void) {
        guard let chat, item.follow == nil else { return done("no chat") }
        let shown = ShownChat(hostID: item.agent.hostID, workspaceID: item.agent.workspaceID, chatID: item.agent.id)
        switch action {
        case .approval(let requestID, let answer):
            if let moved = chat.movedReason(of: shown) { return done(moved) }
            guard let connection = chat.connection(shown.hostID) else {
                chat.fail("The answer was not sent", "no connection to this host", in: shown)
                return done("no connection to this host")
            }
            let chatID = shown.chatID
            let call = chat.enqueue(on: connection, ofHost: shown.hostID) { connection in
                switch answer {
                case .decision(let decision): try await connection.answerApproval(requestID, in: chatID, decision: decision)
                case .choice(let id, let kind): try await connection.answerApproval(requestID, in: chatID, decision: kind, choiceID: id)
                }
            }
            Task {
                do {
                    try await call.value
                    done(nil)
                } catch {
                    chat.fail("The answer was not sent", error, in: shown)
                    done(ChatController.text(of: error))
                }
            }
        case .notice(let rowID, let notice):
            chat.run(notice, rowID: rowID, in: shown)
            done(nil)
        }
    }

    /// Shows a chat, as a click on it in the workspaces list does: its workspace selected, its tab in front, the
    /// keyboard in its composer.
    static func openChat(_ agent: DashboardAgent, in owner: DockWindowController?) {
        guard let owner, let chat = owner.chat else { return }
        // Card A2206: the chat is the workspace's, behind Home.
        owner.home.leave(restoringKeyboard: false)
        chat.show(agent.id, inWorkspace: agent.workspaceID)
        owner.work?.show(workspaceID: agent.workspaceID, onHost: agent.hostID)
        // The chat's tab in front, also when it shares its group with the Dashboard.
        let tab = DockChatHost.panelID(agent.id)
        owner.dock.setGroup(holding: tab, visible: true)
        if owner.dock.model.group(holding: tab) != nil { owner.dock.change { $0.activate(tab) } }
        chat.focusComposer()
    }

    /// True while the tab is open in the dock.
    var isOpen: Bool { owner?.dock.model.group(holding: Self.panelID) != nil }

    /// Opens the tab on `page` (the page kept when `nil`): the tab that is open comes forward; else it opens in
    /// `group`, else in the chats' group, as the web's.
    func open(page: DashboardPageID? = nil, in group: String? = nil) {
        // Card A2206: the owner asked for the tab, which Home covers. It takes its view back first.
        owner?.home.leave()
        if let page { model.page = page }
        guard let dock = owner?.dock else { return }
        defaults.set(false, forKey: Self.closedKey)
        model.refresh()
        if dock.model.group(holding: Self.panelID) != nil {
            dock.setGroup(holding: Self.panelID, visible: true)
            dock.change { $0.activate(Self.panelID) }
        } else {
            let chats = dock.model.groups.first { $0.tabs.contains { $0.hasPrefix("chat:") } }?.id
            dock.open(panel, in: group ?? chats)
        }
        startTicking()
        model.cameForward()
        dock.window?.contentView?.layoutSubtreeIfNeeded()
    }

    /// Reads the app again while the tab is in front (card A955c: not while another tab of its group hides it):
    /// after each change of the app, and each half minute (its clock). It comes in front read again (`onUse`).
    func refresh() {
        guard isInFront || isInHome else { return }
        model.refresh()
    }

    /// Card A2206. Home shows the view (`on`), or no longer does: on, it comes forward.
    func showInHome(_ on: Bool) {
        isInHome = on
        guard on else {
            // The tab takes the view back, lower in the window: each card of "Needs you" waits its delay anew.
            model.restartNeedsYouDelays()
            if !isOpen { stopTicking() }
            return
        }
        homeCameForward()
    }

    /// Card A2206. Home came forward, or another of its pages did: the app read again, the pages that ask the hosts
    /// ask again (`cameForward`, card A1002), and each card of "Needs you" waits its delay anew (card A959).
    func homeCameForward() {
        model.refresh()
        startTicking()
        model.cameForward()
        model.restartNeedsYouDelays()
    }

    /// Card A955c. True while the tab is the one in front of its group, and that group shows.
    var isInFront: Bool {
        guard let layout = owner?.dock.model, let group = layout.group(holding: Self.panelID), group.active == Self.panelID else { return false }
        return layout.maximized == nil || layout.maximized == group.id
    }

    /// Card A955c. Where the open tab is in a layout, to carry it into the next workspace's (an open Dashboard follows
    /// across workspaces, as the Search tab is always there).
    struct Place: Equatable {
        /// Its group, or the group it sits beside, holds the chats.
        var besideChats: Bool
        /// That group's place among the groups.
        var groupIndex: Int
        /// Its place among the tabs of its group, when it shares one.
        var tabIndex: Int
        /// Alone in a group, on this side of the group of the chats (or of the first other group).
        var alone: DockEdge?
        var active: Bool
        var maximized: Bool
    }

    /// Where the tab is in `layout`; `nil` when it is not open there.
    static func place(in layout: DockLayout) -> Place? {
        guard let group = layout.group(holding: panelID), let tabIndex = group.tabs.firstIndex(of: panelID) else { return nil }
        let groups = layout.groups
        let isChats: (DockGroup) -> Bool = { $0.tabs.contains { $0.hasPrefix("chat:") } }
        let maximized = layout.maximized == group.id
        guard group.tabs.count == 1 else {
            return Place(
                besideChats: isChats(group), groupIndex: groups.firstIndex { $0.id == group.id } ?? 0, tabIndex: tabIndex, alone: nil,
                active: group.active == panelID, maximized: maximized)
        }
        guard let anchor = groups.first(where: { $0.id != group.id && isChats($0) }) ?? groups.first(where: { $0.id != group.id }) else {
            return Place(besideChats: false, groupIndex: 0, tabIndex: 0, alone: nil, active: true, maximized: maximized)
        }
        let placed = layout.placement(in: CGRect(x: 0, y: 0, width: 1000, height: 1000), gap: 0)
        let edge: DockEdge
        if let mine = placed.rect(of: group.id), let other = placed.rect(of: anchor.id) {
            if mine.minX >= other.maxX - 0.5 {
                edge = .right
            } else if mine.maxX <= other.minX + 0.5 {
                edge = .left
            } else {
                edge = mine.minY >= other.maxY - 0.5 ? .bottom : .top
            }
        } else {
            edge = .right
        }
        return Place(
            besideChats: isChats(anchor), groupIndex: groups.firstIndex { $0.id == anchor.id } ?? 0, tabIndex: 0, alone: edge, active: true,
            maximized: maximized)
    }

    /// Puts the tab into `layout` at `place`: in the group of the chats (or at the same place among the groups), at
    /// the same index of its tabs; or alone, on the same side of that group. A tab that was not in front stays behind.
    static func carry(_ place: Place, into layout: inout DockLayout) {
        let groups = layout.groups
        guard !groups.isEmpty else {
            layout.add(panelID)
            return
        }
        let target = (place.besideChats ? groups.first { $0.tabs.contains { $0.hasPrefix("chat:") } } : nil)
            ?? groups[min(place.groupIndex, groups.count - 1)]
        let before = target.active
        layout.add(panelID, to: target.id)
        if let edge = place.alone {
            layout.move(panelID, to: target.id, edge: edge)
        } else {
            layout.move(panelID, to: target.id, at: place.tabIndex)
            if !place.active { layout.activate(before) }
        }
        if place.maximized, let group = layout.group(holding: panelID) { layout.maximize(group.id) }
    }

    /// Card A955c. The next workspace's layout gets the open tab, where it was in the last one's.
    func carry(_ place: Place, into layout: inout DockLayout) {
        guard !layout.panels.contains(Self.panelID), let dock = owner?.dock else { return }
        dock.register(panel)
        Self.carry(place, into: &layout)
        startTicking()
    }

    /// A saved layout holds the tab: its panel is kept again before that layout shows. Card A955d: not once the person
    /// closed it (closed anywhere is closed everywhere, until it is opened again): the dock leaves out a tab whose
    /// panel it does not hold.
    var isClosed: Bool { defaults.bool(forKey: Self.closedKey) }

    func keep(for layout: DockLayout?) {
        guard !isClosed, let dock = owner?.dock, layout?.panels.contains(Self.panelID) == true else { return }
        dock.register(panel)
        model.refresh()
        startTicking()
    }

    /// After each placing of the groups: a tab that the person closed is forgotten (the "+" has its own item).
    private func placed() {
        guard let dock = owner?.dock, dock.panel(Self.panelID) != nil, dock.model.group(holding: Self.panelID) == nil else { return }
        defaults.set(true, forKey: Self.closedKey)
        dock.forget(Self.panelID)
        // Card A2206: Home still reads the app.
        if !isInHome { stopTicking() }
    }

    private func stopTicking() {
        ticker?.cancel()
        ticker = nil
    }

    private func startTicking() {
        guard ticker == nil else { return }
        // A controller that went ends its clock at the next half minute.
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                self.refresh()
            }
        }
    }
}

/// Card A955. The menu item "Dashboard": the tab of the dock window in front comes forward, opened when closed.
public enum DashboardMenu {
    /// The item, for the menu of the dock's tabs. The item keeps the object that it calls.
    @MainActor
    public static func makeItem() -> NSMenuItem {
        let opener = Opener()
        let item = NSMenuItem(title: "Dashboard", action: #selector(Opener.openDashboard(_:)), keyEquivalent: "")
        item.target = opener
        item.representedObject = opener
        return item
    }

    @MainActor
    private final class Opener: NSObject, NSMenuItemValidation {
        /// The dock window in front, else the first one open; the tour's while one plays (card A962c).
        private var dockWindow: DockWindowController? { DockWindowController.inFront }

        @objc func openDashboard(_ sender: Any?) {
            dockWindow?.openDashboard()
        }

        func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
            dockWindow?.dashboard != nil
        }
    }
}
