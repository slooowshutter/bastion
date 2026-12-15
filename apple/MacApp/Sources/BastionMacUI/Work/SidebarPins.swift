import AppKit
import BastionKit

extension WorkPanelView {
    /// Keep the host's decision separate from membership, selection and the order used by the keyboard.
    func showPins(_ state: WorkState?) {
        pinSource = state
        var projects: [String: String] = [:]
        if let state {
            for row in state.workspaces where row.isPinned && state.workspacePinTarget(row) != nil {
                projects[row.workspaceID] = row.projectID
            }
        }
        list.pinnedProjects = projects
        sidebar.pinnedProjects = projects
    }

    private struct PinTarget: Equatable {
        let mac: LiveMachineTarget
        let epoch: UInt32
        let generation: Int
        let visit: Int
        let notion: Bool
    }

    private func pinTarget(_ row: BNWorkspace, onHost host: String, in work: WorkController) -> PinTarget? {
        guard pinSource?.workspacePinTarget(row) != nil, work.isListOpen, work.currentHostID == host,
              sidebar.hostID == host, work.isConnected(host), layoutShown == AppearanceSettings.current.layout,
              layoutShown != .notion || sidebar.projectID == nil || sidebar.projectID == row.projectID,
              let window, !isHiddenOrHasHiddenAncestor, window.attachedSheet == nil,
              let owner = window.windowController as? DockWindowController, owner.work === work,
              !owner.root.hasSheet, !owner.palette.isOpen, let model = owner.dashboard?.model, !model.isFixture,
              let app = model.registeredApp(), app.work === work, !app.anySheetOpen(), TourPresenter.current == nil,
              let mac = LiveMachineTarget.resolve(host, in: app), !mac.welcome.isEmpty,
              let current = app.hosts[host], let epoch = current.state.epoch, let generation = app.dashboardGeneration(host),
              current.work.workspacePinTarget(row) != nil else { return nil }
        let hosts = work.hosts().filter { $0.chip.id == host }
        guard hosts.count == 1, hosts.first?.work == current.work else { return nil }
        return PinTarget(mac: mac, epoch: epoch, generation: generation, visit: sidebar.workspaceVisit, notion: layoutShown == .notion)
    }

    func addPin(to menu: NSMenu, for row: BNWorkspace, onHost host: String, in work: WorkController) {
        guard let target = pinTarget(row, onHost: host, in: work) else { return }
        let link = target.mac.connection
        let generation = Task { await link.chatActionGeneration }
        var used = false
        menu.addItem(DockMenuAction.item(row.isPinned ? "Unpin" : "Pin") { [weak self, weak work] in
            guard let work, !used else { return }
            used = true
            Task {
                guard let generation = await generation.value, self?.pinTarget(row, onHost: host, in: work) == target else {
                    work.notice("The Mac or workspace changed. Open the workspace menu again.")
                    return
                }
                do {
                    _ = try await link.setWorkspacePin(row, pinned: !row.isPinned, generation: generation, expectedHostID: target.mac.welcome)
                } catch {
                    work.notice((error as? CommandError)?.message ?? AppModel.text(of: error))
                }
            }
        })
    }
}
