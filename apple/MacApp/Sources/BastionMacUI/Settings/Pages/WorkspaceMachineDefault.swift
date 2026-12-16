import AppKit
import BastionKit
import Combine

/// A stored preference survives a reconnect. A menu item only survives the connection it came from.
@MainActor
struct WorkspaceMachineDefault: Equatable {
    private static let key = "settings.machines.newOn"

    struct Machine: Equatable {
        let target: LiveMachineTarget
        let generation: Int
        let epoch: UInt32
        let choice: ProjectsMenuChoice
    }

    private let machines: [Machine]
    let saved: String?
    var selected: Machine? { machines.first { $0.choice.value == saved } }
    var choices: [ProjectsMenuChoice] { [.init(value: "", label: "Automatic")] + machines.map(\.choice) }

    func machine(for id: String) -> Machine? {
        machines.first { $0.target.record.id.utf8.elementsEqual(id.utf8) }
    }

    init(_ app: AppModel) {
        saved = app.chat.defaults?.string(forKey: Self.key)
        let names = Dictionary(grouping: app.hosts.values, by: { $0.record.name.lowercased() })
        machines = app.order.compactMap { id in
            guard let target = LiveMachineTarget.resolve(id, in: app), app.work.isConnected(id),
                  !target.welcome.isEmpty, !target.welcome.contains(where: \.isWhitespace),
                  !target.record.deviceID.isEmpty, let epoch = app.hosts[id]?.state.epoch,
                  let generation = app.dashboardGeneration(id) else { return nil }
            let name = target.record.name
            let label = HomeOrganization.label(name, id: id, duplicate: names[name.lowercased()]?.count != 1)
            let parts = [id, target.welcome, target.record.deviceID, target.record.hostKey ?? ""]
            let identity = parts.map { Data($0.utf8).base64EncodedString() }.joined(separator: ".")
            let choice = ProjectsMenuChoice(value: KeyProofs.fingerprint(Data(identity.utf8)), label: PairSheetModel.shown(label))
            return Machine(target: target, generation: generation, epoch: epoch, choice: choice)
        }
    }

    func choose(_ value: String, in app: AppModel) -> Bool {
        guard let defaults = app.chat.defaults, self == Self(app), choices.contains(where: { $0.value == value }) else { return false }
        if value.isEmpty {
            defaults.removeObject(forKey: Self.key)
        } else {
            defaults.set(value, forKey: Self.key)
        }
        (app.host as? DockAppHost)?.controller.dashboard?.model.objectWillChange.send()
        for window in NSApp.windows {
            guard let settings = (window.windowController as? SettingsWindowController)?.model,
                  settings.app === app, settings.page == .machines else { continue }
            settings.objectWillChange.send()
        }
        return true
    }

    /// Explicit project and organization choices are already resolved by Home.
    static func preferred(in projects: [HomeProjectSummary], model: DashboardModel) -> AgentsProject.ID? {
        guard model.titleProject == nil, let app = model.registeredApp(), app.chat.defaults?.string(forKey: key) != nil,
              model.owner?.work === app.work, let machine = Self(app).selected else { return nil }
        return projects.first { item in
            guard item.id.hostID == machine.target.record.id, item.projectKind == .git, !item.unavailable, !item.ambiguous,
                  let target = app.work.homeProject(item.project, in: model), target.filter == nil, target.canCreate,
                  target.repository.createdMs == item.createdMs, target.repository.organizationID == item.organizationID,
                  Data(target.repository.originURL.utf8) == item.origin,
                  let scope = ProjectPreferenceScope(.init(hostID: item.id.hostID, projectID: item.id.projectID), app: app)
            else { return false }
            return scope.machine == machine.target
        }?.id
    }

    struct Repository: Equatable {
        let scope: ProjectPreferenceScope
        let record: BNProject
        let choice: ProjectsMenuChoice
    }

    func repositories(in app: AppModel) -> [Repository] {
        guard let machine = selected, self == Self(app) else { return [] }
        let id = machine.target.record.id
        let hosts = app.work.hosts()
        guard let host = hosts.first(where: { $0.chip.id == id }), host.work == app.hosts[id]?.work else { return [] }
        let labels = AgentsProject.byID(hosts)
        return WorkController.withoutChief(host.work).projects.compactMap { project in
            let ref = ProjectSettingsRef(hostID: id, projectID: project.projectID)
            guard project.kind == .git, let scope = ProjectPreferenceScope(ref, app: app),
                  let label = labels[.init(hostID: id, projectID: ref.projectID)] else { return nil }
            let choice = ProjectsMenuChoice(value: ref.projectID, label: PairSheetModel.shown(label.name),
                                            note: PairSheetModel.shown(scope.organization.name))
            return Repository(scope: scope, record: project, choice: choice)
        }
    }

    /// Opening a repository is navigation only. Home owns review and creation.
    func review(_ repository: Repository, in app: AppModel, window: NSWindow) -> Bool {
        guard let dock = app.host as? DockAppHost, dock.window === window,
              let board = dock.controller.dashboard, board.model.registeredApp() === app,
              dock.controller.work === app.work, !dock.controller.root.hasSheet, !dock.controller.chief.isOn,
              !dock.controller.palette.isOpen, dock.controller.dock.draggedPanel == nil, dock.controller.dock.renaming == nil,
              window.attachedSheet == nil, !app.anySheetOpen(), app.work.creatingFromHome == nil,
              NSApp.modalWindow == nil, TourPresenter.current == nil,
              repositories(in: app).contains(repository) else { return false }
        if let panel = dock.controller.workShell?.view.list as? WorkPanelView,
           panel.sidebar.projectID != nil || panel.sidebar.workspacePress != nil || panel.sidebar.ownerForm != nil ||
           panel.sidebar.renamer.field != nil || panel.list.renamer.field != nil { return false }
        let ref = repository.scope.ref
        dock.controller.showProjectInHome(.init(hostID: ref.hostID, projectID: ref.projectID))
        if window.isVisible || window.isMiniaturized { window.makeKeyAndOrderFront(nil) }
        return true
    }
}
