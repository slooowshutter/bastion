import AppKit
import PitwallKit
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

@MainActor
final class DashboardController {
    /// The id of its panel, as the web's.
    nonisolated static let panelID = "dashboard"

    let model: DashboardModel
    let view: NSHostingView<DashboardView>
    private(set) var panel: DockPanel
    private weak var owner: DockWindowController?
    /// The clock of the open tab: it reads the app again each half minute.
    private var ticker: Task<Void, Never>?

    init(style: StyleModel, defaults: UserDefaults = SettingsDefaults.app()) {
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
        model.read = { [weak owner] in Self.read(work: owner?.work, chat: owner?.chat) }
        model.openChat = { [weak owner] agent in Self.openChat(agent, in: owner) }
        model.needsYou.send = { [weak owner] item, action in Self.send(action, for: item, chat: owner?.chat) }
        owner.dock.openDashboard = { [weak self] group in self?.open(in: group) }
        owner.dock.onPlace.append { [weak self] in self?.placed() }
        owner.dock.onUse.append { [weak self] panel in
            if panel == Self.panelID { self?.refresh() }
        }
    }

    /// What the tab shows of the app now: every chat of `chat`'s hosts with its rail dot.
    static func read(work: WorkController?, chat: ChatController?) -> DashboardState {
        guard let chat else { return DashboardState() }
        let hosts = work?.hosts() ?? chat.hosts()
        var state = DashboardState.make(hosts: hosts, dots: chat.railDots())
        state.asks = NeedsYouItem.items(of: state, chat: chat, hosts: hosts)
        return state
    }

    /// Card A959. A button of "Needs you", sent as the chat's own card sends it: an approval through the chat's
    /// answer, with the chat's guard of a workspace that moves or moved (its `send` checks it before it answers);
    /// a notice's button through the chat's `run`, which checks it itself.
    static func send(_ action: NeedsYouAction, for item: NeedsYouItem, chat: ChatController?) {
        guard let chat else { return }
        let shown = ShownChat(hostID: item.agent.hostID, workspaceID: item.agent.workspaceID, chatID: item.agent.id)
        switch action {
        case .approval(let requestID, let answer):
            guard chat.movedReason(of: shown) == nil else { return }
            chat.answer(requestID, with: answer, in: shown)
        case .notice(let rowID, let notice):
            chat.run(notice, rowID: rowID, in: shown)
        }
    }

    /// Shows a chat, as a click on it in the workspaces list does: its workspace selected, its tab in front, the
    /// keyboard in its composer.
    static func openChat(_ agent: DashboardAgent, in owner: DockWindowController?) {
        guard let owner, let chat = owner.chat else { return }
        chat.show(agent.id, inWorkspace: agent.workspaceID)
        owner.work?.show(workspaceID: agent.workspaceID, onHost: agent.hostID)
        // The chat's tab in front, also when it shares its group with the Dashboard.
        let tab = DockChatHost.panelID(agent.id)
        if owner.dock.model.group(holding: tab) != nil { owner.dock.change { $0.activate(tab) } }
        chat.focusComposer()
    }

    /// True while the tab is open in the dock.
    var isOpen: Bool { owner?.dock.model.group(holding: Self.panelID) != nil }

    /// Opens the tab on `page` (the page kept when `nil`): the tab that is open comes forward; else it opens in
    /// `group`, else in the chats' group, as the web's.
    func open(page: DashboardPageID? = nil, in group: String? = nil) {
        if let page { model.page = page }
        guard let dock = owner?.dock else { return }
        model.refresh()
        if dock.model.group(holding: Self.panelID) != nil {
            dock.change { $0.activate(Self.panelID) }
        } else {
            let chats = dock.model.groups.first { $0.tabs.contains { $0.hasPrefix("chat:") } }?.id
            dock.open(panel, in: group ?? chats)
        }
        startTicking()
        dock.window?.contentView?.layoutSubtreeIfNeeded()
    }

    /// Reads the app again while the tab is open: after each change of the app, and each half minute (its clock).
    func refresh() {
        guard isOpen else { return }
        model.refresh()
    }

    /// A saved layout holds the tab: its panel is kept again before that layout shows.
    func keep(for layout: DockLayout?) {
        guard let dock = owner?.dock, layout?.panels.contains(Self.panelID) == true else { return }
        dock.register(panel)
        model.refresh()
        startTicking()
    }

    /// After each placing of the groups: a tab that the person closed is forgotten (the "+" has its own item).
    private func placed() {
        guard let dock = owner?.dock, dock.panel(Self.panelID) != nil, dock.model.group(holding: Self.panelID) == nil else { return }
        dock.forget(Self.panelID)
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
        /// The dock window in front, else the first one open.
        private var dockWindow: DockWindowController? {
            NSApp.keyWindow?.windowController as? DockWindowController
                ?? NSApp.windows.lazy.compactMap { $0.windowController as? DockWindowController }.first
        }

        @objc func openDashboard(_ sender: Any?) {
            dockWindow?.openDashboard()
        }

        func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
            dockWindow?.dashboard != nil
        }
    }
}
