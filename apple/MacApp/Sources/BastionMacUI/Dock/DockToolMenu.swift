import AppKit
import BastionKit

/// Only AppWindow attaches the app and its live controllers to the dock.
/// A bare dock continues to list its own closed panels under Open again.
@MainActor
struct DockToolMenu {
    let beforeFeed: [NSMenuItem]
    let search: NSMenuItem
    let count: Int?
    let current: @MainActor () -> Bool

    func lists(_ id: String) -> Bool {
        id == DockWorkShell.panelID || id == SearchController.panelID ||
            DockReviewHost.kinds.contains { DockReviewHost.panelID($0) == id }
    }

    init?(owner: DockWindowController, group: DockGroupView, data: DataController?) {
        guard let app = owner.review?.feedApp, let host = app.host as? DockAppHost, host.controller === owner else { return nil }
        let visit = Visit(owner, group, app)
        let current: @MainActor () -> Bool = { [weak owner, weak group, weak app, weak window = group.window] in
            guard let visit, let owner, let group, let app, let window, group.window === window else { return false }
            return Visit(owner, group, app) == visit
        }
        self.current = current
        count = visit?.selection.flatMap { Self.connectionCount(data?.model, selection: $0) }

        func item(_ id: String, _ title: String, _ symbol: String, _ view: NSView?, enabled: Bool = true) -> NSMenuItem {
            let location = owner.dock.model.group(holding: id)
            let item = DockMenuAction.item(title) { [weak owner, weak group, weak view] in
                guard enabled, current(), let owner, let group, let view,
                      owner.dock.model.group(holding: id) == location,
                      Self.owns(view, id: id, owner: owner) else { return }
                owner.home.leave()
                let dock = owner.dock
                let destination = location?.id ?? group.group.id
                dock.setGroup(holding: id, visible: true)
                dock.change(using: id) {
                    if let zoom = $0.maximized, zoom != destination { $0.restore() }
                    $0.add(id, to: destination)
                }
            }
            item.identifier = DockPlusID.tool(id)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.setAccessibilityLabel(title)
            item.isEnabled = enabled && visit != nil && Self.owns(view, id: id, owner: owner)
            return item
        }

        let sidebar = item(DockWorkShell.panelID, "Sidebar", "sidebar.left", host.workShell.view)
        beforeFeed = [sidebar] + DockReviewHost.kinds.map { kind in
            item(DockReviewHost.panelID(kind), kind.title, kind.symbolName, host.reviewHost.views[kind],
                 enabled: visit?.selection != nil && (kind == .files || visit?.selection?.project?.kind == .git))
        }
        search = item(SearchController.panelID, "Search", "magnifyingglass", host.search.view,
                      enabled: visit?.selection != nil && host.search.key == app.review.key)
    }

    private static func owns(_ view: NSView?, id: String, owner: DockWindowController) -> Bool {
        guard let view, owner.dock.panel(id)?.view === view, view.window == nil || view.window === owner.window else { return false }
        if id == SearchController.panelID, owner.search?.key != owner.review?.key { return false }
        guard let location = owner.dock.model.group(holding: id) else { return view.superview == nil }
        return view.superview == nil || view.superview === owner.dock.groupView(location.id)
    }

    private static func connectionCount(_ model: DataModel?, selection: WorkSelection) -> Int? {
        guard let model, model.currentDiscovery, !model.cut, model.error == nil,
              model.hostID.utf8.elementsEqual(selection.hostID.utf8),
              model.workspaceID.utf8.elementsEqual(selection.workspace.workspaceID.utf8),
              model.connections.allSatisfy({ !$0.connectionID.contains(where: \.isWhitespace) && model.uniqueConnection($0.connectionID) })
        else { return nil }
        return model.connections.count
    }

    /// Validate before changing the dock, including its pending tab destination.
    /// A standalone dock owns its actions and has no live workspace to pin.
    static func actionCheck(_ group: DockGroupView, machines: [DockPlusSource.Machine]?) -> (@MainActor (String?) -> Bool)? {
        guard let owner = group.window?.windowController as? DockWindowController, let app = owner.review?.feedApp else { return nil }
        let layout = owner.dock.model
        let visit = Visit(owner, group, app, dockAction: true)
        // Without a workspace a terminal can target any connected machine,
        // independently of the machine being shown in the sidebar.
        var terminals: [String: Visit] = [:]
        for machine in machines ?? [] where machine.isConnected {
            terminals[machine.id] = Visit(owner, group, app, dockAction: true, terminal: machine.id)
        }
        return { [weak owner, weak group, weak app, weak window = group.window, terminals] machine in
            guard let owner, let group, let app, let window, group.window === window,
                  owner.dock.model == layout else { return false }
            let expected = if let machine { terminals[machine] } else { visit }
            guard let expected else { return false }
            return Visit(owner, group, app, dockAction: true, terminal: machine) == expected
        }
    }

    /// A menu can survive a round trip to a different project or a reconnect.
    private struct Visit: Equatable {
        let destination: DockGroup
        let selection: WorkSelection?
        let currentHost: String?
        let chief: Bool
        let machine: LiveMachineTarget?
        let generation: Int?
        let epoch: UInt32?
        let sidebar: Int?
        let home: Int?

        @MainActor init?(
            _ owner: DockWindowController, _ group: DockGroupView, _ app: AppModel,
            dockAction: Bool = false, terminal: String? = nil
        ) {
            guard let host = app.host as? DockAppHost, host.controller === owner, app.review.feedApp === app,
                  owner.work === app.work, owner.chat === app.chat, owner.review === app.review,
                  owner.reviewHost === host.reviewHost, owner.workShell === host.workShell, owner.search === host.search,
                  let window = owner.window, window.windowController === owner, window.contentView === owner.root,
                  group.window === window, group.superview === owner.dock, group.dock === owner.dock,
                  owner.dock.groupView(group.group.id) === group, owner.dock.model.group(group.group.id) == group.group,
                  !group.isHiddenOrHasHiddenAncestor, owner.dock.draggedPanel == nil, owner.dock.renaming == nil,
                  !owner.root.hasSheet, window.attachedSheet == nil, !app.anySheetOpen(), NSApp.modalWindow == nil,
                  !owner.palette.isOpen, !app.stopping,
                  !owner.root.isHome || HomeStage.sidebarGroup(in: owner.dock) == group.group.id else { return nil }
            destination = group.group
            selection = app.work.selected
            currentHost = app.work.currentHostID
            chief = owner.chief.isOn
            sidebar = (host.workShell.view.list as? WorkPanelView)?.sidebar.workspaceVisit
            home = owner.root.isHome ? owner.dashboard?.model.forward : nil
            guard chief == (app.work.chiefWorkspace != nil), !chief || dockAction else { return nil }
            // Reset and Open again are local even before a machine is connected.
            if dockAction, terminal == nil, !chief, selection == nil {
                machine = currentHost.flatMap { LiveMachineTarget.resolve($0, in: app) }
                generation = currentHost.flatMap { app.dashboardGeneration($0) }
                epoch = currentHost.flatMap { app.hosts[$0]?.state.epoch }
                return
            }
            guard let id = terminal ?? app.work.chiefWorkspace?.hostID ?? currentHost, let machine = LiveMachineTarget.resolve(id, in: app),
                  let live = app.hosts[id], let epoch = live.state.epoch,
                  let generation = app.dashboardGeneration(id), app.review.isReady(id),
                  app.review.connection(id) === machine.connection else { return nil }
            // The Sidebar is how the owner picks the first workspace.
            if chief {
                guard terminal == nil, let place = app.work.chiefWorkspace, place.hostID == id,
                      selection?.hostID == id, selection?.workspace.workspaceID == place.workspaceID else { return nil }
            } else if let selected = selection {
                guard owner.projectTab?.target != nil, currentHost == id, selected.hostID == id,
                      BastionID.isValid(selected.workspace.workspaceID), BastionID.isValid(selected.workspace.projectID),
                      live.work.workspaces.filter({ $0.workspaceID == selected.workspace.workspaceID }) == [selected.workspace],
                      let project = selected.project, live.work.projects.filter({ $0.projectID == project.projectID }) == [project],
                      let key = app.review.key, key.hostID == id, key.workspaceID == selected.workspace.workspaceID,
                      app.review.movedReason(key) == nil else { return nil }
            }
            self.machine = machine
            self.generation = generation
            self.epoch = epoch
        }
    }
}
