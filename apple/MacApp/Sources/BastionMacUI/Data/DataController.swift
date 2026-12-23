import AppKit
import BastionKit
import SwiftUI

@MainActor
final class DataController {
    nonisolated static let panelID = "data"

    private weak var owner: DockWindowController?
    fileprivate let sample: Bool
    private(set) lazy var history = DataHistory(url: sample ? nil : owner?.dataHistoryURL)
    private var cache: [ReviewController.Key: DataModel] = [:]
    private var key: ReviewController.Key?
    private weak var currentConnection: Connection?
    private var versionCheck: Task<Void, Never>?
    private let view: NSHostingView<DataBrowserView>
    private let slot = DataWindowSlot()
    private var placement = UUID()
    private var detachedSettings: DataConnectionSettings?
    private(set) var redis: RedisBrowserModel?
    private var redisVisit = UUID()
    private var settingsPanel: NSHostingView<DataConnectionSettings>? {
        owner?.dock.panel(DataConnectionSettings.panelID)?.view as? NSHostingView<DataConnectionSettings>
    }
    private(set) var presentation: DataWindow?
    private(set) var model: DataModel
    let button = NSButton()

    init(owner: DockWindowController, sample: Bool) {
        self.owner = owner
        self.sample = sample
        model = Self.empty()
        view = NSHostingView(rootView: DataBrowserView(model: model))
        view.sizingOptions = []
        view.identifier = NSUserInterfaceItemIdentifier(Self.panelID)
        slot.place(view)
        button.identifier = NSUserInterfaceItemIdentifier("data.button")
        button.isBordered = false
        button.image = NSImage(systemSymbolName: "cylinder", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.font = Theme.Font.ui(12)
        button.contentTintColor = Theme.Color.mute
        button.target = self
        button.action = #selector(showConnections)
        owner.root.addSubview(button)
        setCount(0)
        owner.dock.onPlace.append { [weak self] in self?.placed() }
        if sample {
            let fixture = DataModel(hostID: "sample", hostName: "This Mac", workspaceID: "fitfight",
                                    history: history, request: { try DataSample.answer($0) })
            DataSample.show("home", on: fixture)
            present(fixture)
        } else {
            follow()
        }
    }

    private static func empty() -> DataModel {
        let model = DataModel(hostID: "", hostName: "", workspaceID: "", history: DataHistory(url: nil)) { _ in
            throw CommandError(code: .unspecified, message: "No connection to this host.")
        }
        model.error = "Select a ready workspace to browse databases."
        return model
    }

    func follow() {
        guard !sample, let owner else { return }
        guard let selection = owner.work?.selected, selection.workspace.state == .ready else {
            if key != nil {
                versionCheck?.cancel()
                key = nil
                present(Self.empty())
            }
            return
        }
        let next = ReviewController.Key(hostID: selection.hostID, workspaceID: selection.workspace.workspaceID)
        let ready = owner.review?.isReady(next.hostID) == true
        let connection = ready ? owner.review?.connection(next.hostID) : nil
        guard next != key || currentConnection !== connection else {
            redis?.validate()
            if settingsPanel?.rootView.visit != nil, validWindowTitle(owner) == nil {
                settingsPanel?.rootView = DataConnectionSettings(model: model)
            }
            if let presentation {
                if let title = validWindowTitle(owner) { presentation.window.title = title }
                else { presentation.window.close() }
            }
            return
        }
        versionCheck?.cancel()
        key = next
        currentConnection = connection
        let host = owner.review?.hosts().first { $0.chip.id == next.hostID }?.chip.name ?? next.hostID
        let placeholder = Self.empty()
        placeholder.error = connection == nil ? "No connection to \(host)." : nil
        present(placeholder)
        guard let connection else { return }
        versionCheck = Task { [weak self] in
            let version = await connection.connectionVersion
            guard let self, !Task.isCancelled, key == next else { return }
            guard let version else {
                // A workspace from the saved list can appear before the welcome.
                currentConnection = nil
                model.error = "Waiting for \(host) to connect."
                return
            }
            if version == 1 {
                model.error = "Update Bastion on \(host) to browse its databases."
            } else if let saved = cache[next] {
                saved.hostName = host
                saved.request = Self.live(connection)
                present(saved)
            } else {
                let fresh = DataModel(hostID: next.hostID, hostName: host, workspaceID: next.workspaceID,
                                      history: history, request: Self.live(connection))
                cache[next] = fresh
                present(fresh)
                fresh.refresh()
            }
        }
    }

    private static func live(_ connection: Connection) -> DataModel.Request {
        { [weak connection] body in
            guard let connection else { throw CommandError(code: .unspecified, message: "No connection to this host.") }
            switch body {
            case .listDataConnections(let read): return .dataConnections(try await connection.listDataConnections(read))
            case .readDataSchema(let read): return .dataSchema(try await connection.readDataSchema(read))
            case .readDataStructure(let read): return .dataStructure(try await connection.readDataStructure(read))
            case .searchFiles(let search):
                return .searchResults(try await connection.searchFiles(workspaceID: search.workspaceID, query: search.query))
            case .readDataRows(let read): return .dataResult(try await connection.readDataRows(read))
            case .runDataQuery(let query): return .dataResult(try await connection.runDataQuery(query))
            case .readDataCell(let read): return .dataResult(try await connection.readDataCell(read))
            case .stopDataRun(let stop):
                try await connection.stopDataRun(stop)
                return .done(BNDone())
            default: throw DataModel.unexpected
            }
        }
    }

    private func tabActive(_ owner: DockWindowController) -> Bool {
        guard let group = owner.dock.model.group(holding: Self.panelID), group.active == Self.panelID else { return false }
        return owner.dock.model.maximized == nil || owner.dock.model.maximized == group.id
    }

    private func present(_ next: DataModel) {
        leaveRedis()
        presentation?.window.close()
        placement = UUID()
        settingsPanel?.rootView = DataConnectionSettings(model: next)
        model.onCount = nil
        model.home()
        model = next
        let current: @MainActor () -> (DockWindowController, ReviewController, ReviewController.Key)? = { [weak self, weak next] in
            guard let self, let next, model === next, let owner, owner.data === self,
                  let window = owner.window, window.attachedSheet == nil, !owner.root.hasSheet, !owner.palette.isOpen,
                  owner.dock.panel(Self.panelID)?.view === slot,
                  owner.dock.model.group(holding: Self.panelID) != nil,
                  let key, let selection = owner.work?.selected, selection.workspace.state == .ready,
                  selection.hostID == key.hostID, selection.workspace.workspaceID == key.workspaceID,
                  let review = owner.review, review.key == key, review.movedReason(key) == nil,
                  let currentConnection, review.connection(key.hostID) === currentConnection, review.isReady(key.hostID)
            else { return nil }
            if let presentation {
                guard !owner.root.isHome, owner.root.chiefHost == nil,
                      presentation.allowsInteraction(with: view, for: window) else { return nil }
            } else {
                guard tabActive(owner), view.window === window, view.superview === slot,
                      !view.isHiddenOrHasHiddenAncestor else { return nil }
            }
            return (owner, review, key)
        }
        model.explainConnection = { [weak next] in
            guard let (_, review, key) = current(), next?.hostID == key.hostID,
                  next?.workspaceID == key.workspaceID else { return nil }
            return review.connection(key.hostID)
        }
        model.cellConnection = sample ? nil : model.explainConnection
        model.codeSource = {
            guard let (_, review, key) = current() else { return nil }
            return DataStructureCode.Source(key: key, listing: review.chatFiles(for: key), open: review.openChatFile)
        }
        model.attachmentChat = { [weak self] in
            // An attachment still requires the original active tab and its current chat.
            guard let self, let (owner, review, key) = current(), tabActive(owner), let chat = owner.chat,
                  let link = review.connection(key.hostID), chat.connection(key.hostID) === link,
                  chat.selection() == owner.work?.selected else { return nil }
            return chat
        }
        model.onCount = { [weak self] count in self?.setCount(count) }
        setCount(model.connections.count)
        applyColors()
    }

    func applyColors() {
        button.contentTintColor = Theme.Color.mute
        presentation?.window.appearance = owner?.window?.effectiveAppearance
        let detach = presentation == nil
        let move = DataWindowButton(detached: !detach) { [weak self, weak model, placement] in
            guard let self, self.model === model, self.placement == placement else { return }
            if detach {
                self.openWindow()
            } else if let current = self.presentation, current.window.attachedSheet == nil,
                      let owner = self.owner, owner.data === self, let parent = owner.window,
                      parent.attachedSheet == nil, !owner.root.hasSheet, !owner.palette.isOpen,
                      self.validWindowTitle(owner) != nil {
                self.activateTab(owner)
                current.window.close()
            }
        }
        let link = DataConnectionLink { [weak self, weak model, placement] source, revision in
            guard let self, self.model === model, self.placement == placement else { return }
            self.openSettings(source, revision: revision)
        }
        let open: @MainActor () -> Void = { [weak self, weak model, placement, redisVisit] in
            guard let self, self.model === model, self.placement == placement, self.redisVisit == redisVisit else { return }
            self.openRedis()
        }
        let page = redis.map { browser in
            RedisBrowserView(model: browser, data: model) { [weak self, weak browser] in
                guard let self, let browser, self.redis === browser else { return }
                self.leaveRedis()
                self.applyColors()
            }
        }
        view.rootView = DataBrowserView(model: model, windowButton: model.workspaceID.isEmpty ? nil : move,
                                       settingsLink: link, settingsPage: detachedSettings,
                                       openRedis: !sample && !model.workspaceID.isEmpty ? open : nil, redis: page)
        if let page = settingsPanel?.rootView { settingsPanel?.rootView = page }
    }

    private func leaveRedis() {
        redis?.close()
        redis = nil
        redisVisit = UUID()
    }

    private func redisWorkspace(_ owner: DockWindowController) -> (AppModel, LiveMachineTarget, BNWorkspace)? {
        guard !sample, !model.browsing, detachedSettings == nil,
              let app = owner.dashboard?.model.registeredApp() ?? SettingsWindowController.app,
              app.work === owner.work, owner.chat === app.chat, let key,
              let machine = LiveMachineTarget.resolve(key.hostID, in: app), !machine.welcome.isEmpty,
              currentConnection === machine.connection, let host = app.hosts[key.hostID],
              let selected = owner.work?.selected?.workspace,
              host.work.workspaces.count(where: { $0.workspaceID == key.workspaceID }) == 1,
              let space = host.work.workspaces.first(where: { $0.workspaceID == key.workspaceID }),
              space.createdMs > 0, selected.createdMs == space.createdMs, selected.projectID == space.projectID,
              space.state == .ready, space.archivedMs == 0, space.moveID.isEmpty,
              space.movedMs == 0, space.movedToHostID.isEmpty, !host.work.isChiefWorkspace(key.workspaceID),
              NSApp.modalWindow == nil, TourPresenter.current == nil,
              owner.dock.draggedPanel == nil, owner.dock.renaming == nil else { return nil }
        return (app, machine, space)
    }

    private func redisTarget() -> (AppModel, LiveMachineTarget, BNWorkspace)? {
        guard let owner = settingsOwner, let window = owner.window, let target = redisWorkspace(owner),
              !view.isHiddenOrHasHiddenAncestor else { return nil }
        if let presentation {
            guard presentation.allowsInteraction(with: view, for: window) else { return nil }
        } else {
            guard tabActive(owner), view.window === window, view.superview === slot, !PageCover.isCovered(view) else { return nil }
        }
        return target
    }

    /// Redis is independent of the SQL picker. Opening Data can itself change
    /// the dock layout, so check the original layout only up to that point.
    func redisDestination() -> (current: @MainActor () -> Bool, run: @MainActor () -> Void)? {
        guard let owner, let window = owner.window, let key, let selection = owner.work?.selected,
              let board = owner.dashboard, let sidebar = (owner.workShell?.view.list as? WorkPanelView)?.sidebar,
              let (app, machine, space) = redisWorkspace(owner),
              BastionID.isValid(machine.welcome), BastionID.isValid(space.workspaceID),
              let source = PaletteWorkspaceSource(key.hostID, in: owner), case .live = source else { return nil }
        let layout = owner.dock.model
        let active: @MainActor () -> Bool = { [weak self, weak owner, weak window, weak model, weak app, weak sidebar,
                                             weak board, weak palette = owner.palette,
                                             placement, redisVisit, picker = model.pickerID, export = model.exportID,
                                             visit = sidebar.workspaceVisit, editor = app.review.artifactVisit,
                                             bar = owner.palette.rowGeneration, visible = window.isVisible] in
            guard let self, let owner, let window, let model, let app, let sidebar, let board, let palette,
                  self.owner === owner, owner.data === self, owner.window === window, window.contentView === owner.root,
                  window.isVisible == visible, !window.isMiniaturized, window.attachedSheet == nil, !owner.root.hasSheet,
                  !owner.home.isOn, !owner.chief.isOn, !app.anySheetOpen(), owner.palette === palette, palette.rowGeneration == bar,
                  owner.dashboard === board, board.model.registeredApp() === app, owner.review === app.review, app.review.artifactVisit == editor,
                  (owner.workShell?.view.list as? WorkPanelView)?.sidebar === sidebar, sidebar.workspaceVisit == visit,
                  owner.search?.key == key, self.key == key, app.work.currentHostID == key.hostID, app.work.selected == selection,
                  self.validWindowTitle(owner) != nil, PaletteWorkspaceSource(key.hostID, in: owner) == source,
                  self.model === model, self.placement == placement, self.redisVisit == redisVisit, self.redis == nil,
                  model.pickerID == picker, model.exportID == export, !model.busy, !model.isRunning,
                  !model.filterOpen, !model.structureCode.running,
                  let (_, live, workspace) = self.redisWorkspace(owner), live == machine, workspace == space,
                  app.hosts.values.count(where: { $0.welcomeHostID == machine.welcome }) == 1,
                  !app.hosts.contains(where: { $0.key != key.hostID && $0.value.work.workspaces.contains { $0.workspaceID == key.workspaceID } })
            else { return false }
            return self.presentation?.allowsInteraction(with: self.view, for: window) ?? true
        }
        guard active() else { return nil }
        let current: @MainActor () -> Bool = { [weak owner] in owner?.dock.model == layout && active() }
        return (current, { [weak self, weak owner] in
            guard let self, let owner, !owner.palette.isOpen, current() else { return }
            self.open()
            guard !owner.palette.isOpen, active() else { return }
            self.openRedis()
        })
    }

    private func openRedis() {
        guard redis == nil, !model.busy, let (app, target, workspace) = redisTarget(),
              let generation = app.dashboardGeneration(target.record.id) else { return }
        let browser = RedisBrowserModel(
            workspace: workspace, connection: target.connection, expectedHostID: target.welcome
        ) { [weak self, weak app, redisVisit, placement] in
            guard let self, let app, self.redisVisit == redisVisit, self.placement == placement,
                  app.dashboardGeneration(target.record.id) == generation,
                  let (current, machine, space) = redisTarget(), current === app,
                  machine == target, space.workspaceID == workspace.workspaceID,
                  space.createdMs == workspace.createdMs, space.projectID == workspace.projectID else { return false }
            return true
        }
        redis = browser
        applyColors()
        browser.discover(revision: browser.revision)
    }

    private var settingsOwner: DockWindowController? {
        guard let owner, owner.data === self, let parent = owner.window,
              !parent.isMiniaturized, parent.attachedSheet == nil, !owner.root.hasSheet,
              !owner.root.isHome, owner.root.chiefHost == nil, !owner.palette.isOpen,
              validWindowTitle(owner) != nil else { return nil }
        return owner
    }

    private func canUseSettings(_ visit: UUID, detached: Bool) -> Bool {
        guard let owner = settingsOwner, let parent = owner.window else { return false }
        if detached {
            return detachedSettings?.visit == visit && presentation?.hosts(view, for: parent) == true
                && presentation?.window.attachedSheet == nil && presentation?.window.isMiniaturized == false
        }
        let id = DataConnectionSettings.panelID
        guard let panel = settingsPanel, panel.rootView.visit == visit,
              panel.window === parent, !panel.isHiddenOrHasHiddenAncestor,
              let group = owner.dock.model.group(holding: id), group.active == id else { return false }
        return owner.dock.model.maximized == nil || owner.dock.model.maximized == group.id
    }

    private func openSettings(_ source: BNDataConnection, revision: UUID) {
        guard redis == nil else { return }
        guard let owner = settingsOwner, let parent = owner.window,
              let discovery = model.discoveryID, revision == model.pickerID,
              !model.browsing, !model.busy, model.uniqueConnection(source.connectionID),
              model.visibleConnections.contains(source),
              let group = owner.dock.model.group(holding: Self.panelID),
              owner.dock.panel(Self.panelID)?.view === slot else { return }
        let visit = UUID()
        let detached = presentation != nil
        var page = DataConnectionSettings(model: model, visit: visit, discovery: discovery,
                                          initialID: source.connectionID, allowed: { [weak self] in
            self?.canUseSettings(visit, detached: detached) == true
        })
        if let presentation {
            guard detachedSettings == nil, presentation.hosts(view, for: parent),
                  !presentation.window.isMiniaturized, presentation.window.attachedSheet == nil else { return }
            page.back = { [weak self] in
                guard let self, self.canUseSettings(visit, detached: true) else { return }
                self.detachedSettings = nil
                self.applyColors()
            }
            detachedSettings = page
            applyColors()
            return
        }
        guard tabActive(owner), view.window === parent, view.superview === slot,
              !view.isHiddenOrHasHiddenAncestor else { return }
        let dock = owner.dock
        let id = DataConnectionSettings.panelID
        if let found = dock.model.group(holding: id) {
            guard let settingsPanel else { return }
            settingsPanel.rootView = page
            dock.setGroup(holding: id, visible: true)
            dock.change {
                if let maximized = $0.maximized, maximized != found.id { $0.restore() }
                $0.activate(id)
            }
        } else {
            let settings = NSHostingView(rootView: page)
            settings.sizingOptions = []
            var panel = DockPanel(id: id, title: "Connection settings", isWork: true, view: settings)
            panel.glyph = .database
            dock.open(panel, in: group.id)
        }
    }

    /// Only reveal existing results. Page switches normally load a missing
    /// table or schema, which a pasted link must never trigger.
    func localDestination(_ name: String) -> (title: String, run: @MainActor () -> Void)? {
        guard redis == nil else { return nil }
        let title: String
        let page: DataPage?
        switch name {
        case "home": (title, page) = ("Connections", nil)
        case "settings": (title, page) = ("Connection settings", nil)
        case "sql-rows": (title, page) = ("Rows", .rows)
        case "sql-structure": (title, page) = ("Structure", .structure)
        case "sql-console": (title, page) = ("SQL console", .console)
        default: return nil
        }
        guard let owner, let parent = owner.window, let discovery = model.discoveryID,
              let selected = model.selected else { return nil }
        let source = model.filterSource
        let export = model.exportID
        let layout = owner.dock.model
        let panels = [Self.panelID, DataConnectionSettings.panelID]
        // Opening the palette can lay out the window for the first time.
        // Only a move or a visibility change of the Data tabs matters.
        func visible(_ window: DockWindowController) -> [Bool] {
            panels.map { id in
                guard let group = window.dock.model.group(holding: id) else { return false }
                return window.dock.placement.rect(of: group.id) != nil
            }
        }
        let shown = visible(owner)
        let workspace = owner.work?.selected
        let dockedVisit = settingsPanel?.rootView.visit
        let detachedVisit = detachedSettings?.visit
        let search = model.search
        let tag = model.tag
        let kind = model.kind
        let browsing = model.browsing
        let origin = model.page
        let placement = self.placement

        func available(_ data: DataController, _ window: DockWindowController, _ parent: NSWindow, _ browser: DataModel) -> Bool {
            guard window.data === data, data.owner === window, data.model === browser,
                  parent.windowController === window, window.window === parent, parent.contentView === window.root,
                  !parent.isMiniaturized, parent.attachedSheet == nil, NSApp.modalWindow == nil,
                  !window.root.hasSheet, !window.root.isHome, window.root.chiefHost == nil,
                  !window.root.subviews.contains(where: {
                      $0 is any DockRootOverlay && $0 !== window.palette.card && !$0.isHidden && $0.alphaValue > 0
                  }),
                  window.dock.draggedPanel == nil, window.dock.renaming == nil, TourPresenter.current == nil,
                  window.work?.selected == workspace, data.validWindowTitle(window) != nil,
                  window.dock.model == layout, visible(window) == shown, data.placement == placement,
                  data.settingsPanel?.rootView.visit == dockedVisit, data.detachedSettings?.visit == detachedVisit,
                  data.redis == nil, browser.discoveryID == discovery, browser.filterSource == source, browser.exportID == export,
                  browser.selected == selected, browser.uniqueConnection(selected.connectionID),
                  browser.search == search, browser.kind == kind, browser.tag == tag,
                  browser.browsing == browsing, browser.page == origin, !browser.busy, !browser.isRunning,
                  !browser.structureCode.running, !browser.filterOpen else { return false }
            if let detached = data.presentation {
                guard detached.hosts(data.view, for: parent), !detached.window.isMiniaturized,
                      detached.window.attachedSheet == nil else { return false }
            }
            // Leaving the editor could also lose an unsent dialect preview.
            guard !browsing || origin != .console || page == .console else { return false }
            guard let page else {
                guard browser.visibleConnections.contains(selected) else { return false }
                if name == "home" { return true }
                if let details = data.detachedSettings {
                    return details.current && details.initialID == selected.connectionID
                }
                return !browsing
            }
            guard browser.currentNavigation(grid: source.grid, revision: source.schema),
                  let schema = browser.schema, browser.failures[selected.connectionID] == nil,
                  data.sample || browser.connectionState(selected.connectionID) == .open else { return false }
            if page == .console { return true }
            guard let table = browser.object else { return page == .rows && origin == .rows }
            guard browser.catalogTable(namespace: browser.namespace, name: table.name, in: schema.namespaces) == table
            else { return false }
            return page == .rows ? browser.rows != nil : browser.currentStructure != nil
        }

        guard available(self, owner, parent, model) else { return nil }
        return ("Open Data · " + title, { [weak self, weak owner, weak parent, weak model] in
            guard let self, let owner, let parent, let model, !owner.palette.isOpen,
                  available(self, owner, parent, model) else { return }
            if let page {
                if page != model.page { model.show(page) }
            } else if name == "home" {
                if model.browsing { model.home() }
                self.detachedSettings?.back?()
            }
            self.open()
            if name == "settings", self.detachedSettings == nil {
                self.openSettings(selected, revision: source.request)
            }
        })
    }

    private func validWindowTitle(_ owner: DockWindowController) -> String? {
        if sample { return "Data" }
        guard let key, let selected = owner.work?.selected, selected.hostID == key.hostID,
              selected.workspace.workspaceID == key.workspaceID, selected.workspace.state == .ready,
              selected.hostID == model.hostID, selected.workspace.workspaceID == model.workspaceID,
              let review = owner.review, review.key == key, review.movedReason(key) == nil,
              let currentConnection, review.connection(key.hostID) === currentConnection, review.isReady(key.hostID)
        else { return nil }
        guard let project = selected.project, project.projectID == selected.workspace.projectID,
              !project.name.isEmpty else { return "Data" }
        return "Data — \(project.name)"
    }

    func openWindow() {
        guard redis == nil, let owner, owner.data === self, let parent = owner.window,
              parent.attachedSheet == nil, !owner.root.hasSheet, !owner.palette.isOpen,
              let title = validWindowTitle(owner) else { return }
        if let presentation {
            presentation.bringForward()
            return
        }
        guard view.window === parent, view.superview === slot, !view.isHiddenOrHasHiddenAncestor,
              !owner.root.isHome, owner.root.chiefHost == nil,
              let group = owner.dock.model.group(holding: Self.panelID), group.active == Self.panelID,
              owner.dock.model.maximized == nil || owner.dock.model.maximized == group.id,
              parent.makeFirstResponder(nil) else { return }
        placement = UUID()
        let detached = DataWindow(parent: parent, title: title, browser: view) { [weak self] closed in
            guard let self, self.presentation === closed else { return }
            self.leaveRedis()
            self.presentation = nil
            self.detachedSettings = nil
            self.placement = UUID()
            self.slot.place(self.view)
            self.applyColors()
            self.placed()
        }
        presentation = detached
        slot.waiting(for: detached)
        applyColors()
        detached.bringForward()
    }

    private func setCount(_ count: Int) {
        button.title = count == 0 ? "" : " \(count)"
        button.setAccessibilityLabel("Open the databases (\(count))")
        let noun = count == 1 ? "connection" : "connections"
        button.toolTip = "Data: \(count) \(noun) found in this workspace"
        owner?.root.updateDataButton()
    }

    @objc func showConnections() {
        guard let owner, owner.data === self, !owner.root.hasSheet,
            owner.window?.attachedSheet == nil, !model.connections.isEmpty
        else { return }
        // A running console belongs to its tab. Bring it forward without cancelling it.
        if !model.isRunning {
            model.home()
            if detachedSettings != nil || redis != nil {
                leaveRedis()
                detachedSettings = nil
                applyColors()
            }
            model.search = ""
            model.kind = ""
            model.tag = .unspecified
        }
        open()
    }

    @objc func open() {
        guard let owner, !owner.root.hasSheet else { return }
        if let presentation {
            presentation.bringForward()
            return
        }
        activateTab(owner)
    }

    private func activateTab(_ owner: DockWindowController) {
        owner.home.leave()
        owner.chief.leave()
        let dock = owner.dock
        if let group = dock.model.group(holding: Self.panelID) {
            dock.setGroup(holding: Self.panelID, visible: true)
            dock.change {
                if let maximized = $0.maximized, maximized != group.id { $0.restore() }
                $0.activate(Self.panelID)
            }
        } else {
            var panel = DockPanel(id: Self.panelID, title: "Data", isWork: true, view: slot)
            panel.glyph = .database
            let chats = dock.model.groups.first { $0.tabs.contains { $0.hasPrefix("chat:") } }?.id
            let tools = dock.model.group(holding: SearchController.panelID)?.id
            dock.open(panel, in: dock.model.maximized ?? chats ?? tools)
        }
        owner.root.layoutSubtreeIfNeeded()
    }

    private func placed() {
        guard let dock = owner?.dock else { return }
        if settingsPanel != nil && dock.model.group(holding: DataConnectionSettings.panelID) == nil {
            dock.forget(DataConnectionSettings.panelID)
        }
        let group = dock.model.group(holding: Self.panelID)
        if group == nil {
            if let presentation { presentation.window.close(); return }
            if dock.panel(Self.panelID) != nil {
                dock.forget(Self.panelID)
                placement = UUID()
                applyColors()
            }
        }
        // The separate browser stays visible when another dock tab is active.
        guard presentation == nil else { return }
        if group?.active != Self.panelID || (dock.model.maximized != nil && dock.model.maximized != group?.id) {
            if redis != nil {
                leaveRedis()
                applyColors()
            }
            model.structureCode.cancel()
            if model.isRunning { model.stop() }
        }
    }
}

extension DockWindowController {
    public func showDataSample(_ state: String?) {
        guard let data, data.sample else { return }
        DataSample.show(state ?? "home", on: data.model)
        data.open()
        if dock.model.maximized == nil, let group = dock.model.group(holding: DataController.panelID)?.id {
            dock.change { $0.maximize(group) }
        }
        root.layoutSubtreeIfNeeded()
    }
}
