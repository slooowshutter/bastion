import AppKit
import BastionKit

/// Setup displays names only. A matching name is insufficient to open a project after a reconnect.
struct GetStartedFirstWorkspace: Equatable {
    let mac: LiveMachineTarget
    let epoch: UInt32
    let generation: Int
    let project: BNProject
    let organizationCreated: UInt64

    @MainActor init?(_ setup: GetStartedController) {
        let model = setup.model
        guard model.progress.current == .project || model.isFinished,
              let app = setup.app, app.getStarted === setup, app.work.selected == nil,
              let machine = model.chosen, machine.isReady, model.facts.machines == setup.source.machines(),
              model.facts.machines.count(where: { $0.id == machine.id }) == 1,
              model.facts.machines.count(where: { $0.name.lowercased() == machine.name.lowercased() }) == 1,
              // If the chosen Mac disappeared, the rest of setup can still show This Mac.
              model.progress.chosenMachine.map({ $0.utf8.elementsEqual(machine.id.utf8) }) ?? machine.isLocal,
              let mac = LiveMachineTarget.resolve(machine.id, in: app), app.work.isConnected(machine.id),
              mac.record.name.utf8.elementsEqual(machine.name.utf8), mac.record.isLocal == machine.isLocal,
              !mac.welcome.isEmpty, !mac.welcome.contains(where: \.isWhitespace),
              let host = app.hosts[machine.id], let epoch = host.state.epoch,
              let generation = app.dashboardGeneration(machine.id), setup.source.work(machine.id) == host.work
        else { return nil }
        let hosts = app.work.hosts()
        let work = WorkController.withoutChief(host.work)
        guard hosts.first(where: { $0.chip.id == machine.id })?.work == host.work,
              work.workspaces.isEmpty, work.projects.count == 1, let project = work.projects.first,
              project.kind == .git, project.createdMs > 0, BastionID.isValid(project.projectID),
              BastionID.isValid(project.organizationID),
              host.work.projects.count(where: { $0.projectID == project.projectID }) == 1,
              work.organizations.count(where: { $0.organizationID == project.organizationID }) == 1,
              let organization = work.organizations.first(where: { $0.organizationID == project.organizationID }), organization.createdMs > 0,
              model.facts.projects == [.init(name: project.name, folder: project.folderName, origin: GetStartedController.origin(project.originURL))],
              AgentsProject.ordered(hosts).contains(where: {
                  $0.id.hostID == machine.id && $0.id.projectID == project.projectID && $0.name == project.name
              }) else { return nil }
        self.mac = mac
        self.epoch = epoch
        self.generation = generation
        self.project = project
        organizationCreated = organization.createdMs
    }
}

extension GetStartedController {
    func reviewFirstWorkspace(_ target: GetStartedFirstWorkspace, from choice: GSChoice) {
        guard firstWorkspace == target, model == view.model, GetStartedFirstWorkspace(self) == target,
              let app, let dock = dock as? DockAppHost, (app.host as? DockAppHost) === dock,
              dock.isGetStartedOpen, dock.controller.dock.panel(Self.panelID)?.view === view,
              dock.controller.dock.model.group(holding: Self.panelID)?.active == Self.panelID,
              !dock.controller.root.isHome, dock.controller.root.chiefHost == nil,
              !dock.controller.palette.isOpen, !dock.controller.root.hasSheet,
              dock.controller.dock.draggedPanel == nil, dock.controller.dock.renaming == nil,
              !app.anySheetOpen(), TourPresenter.current == nil, NSApp.modalWindow == nil,
              let window = choice.window, window === dock.window, window.attachedSheet == nil,
              choice.isDescendant(of: view), !choice.isHiddenOrHasHiddenAncestor,
              !choice.visibleRect.isEmpty, !PageCover.isCovered(choice) else { return }
        dock.controller.showProjectInHome(.init(hostID: target.mac.record.id, projectID: target.project.projectID))
    }
}
