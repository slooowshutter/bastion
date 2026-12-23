import AppKit
import BastionKit

extension GetStartedController {
    @objc func commitContextChanged(_ note: Notification) {
        refreshBranchCommit(closing: note.name == NSApplication.didResignActiveNotification)
    }

    func refreshBranchCommit(closing: Bool = false) {
        let target = closing ? nil : GetStartedBranchCommit.Target(self)
        guard branchCommit?.target != target else { return }
        branchCommit?.cancel()
        branchCommit = target.map { GetStartedBranchCommit(owner: self, target: $0) }
        view.show(model)
    }
}

/// The project card can show a branch even when its workspace isn't the one open in Review.
@MainActor final class GetStartedBranchCommit {
    struct Target: Equatable {
        let machine: LiveMachineTarget
        let epoch: UInt32
        let generation: Int
        let request: BranchHistory.Request
        let project: BNProject
        let origin: Data
        let organizationCreated: UInt64
        let selection: WorkSelection?
        let offset: TimeInterval
        let day: Date
        let zone: TimeZone

        @MainActor init?(_ owner: GetStartedController) {
            let model = owner.model
            let id = GetStartedController.panelID
            guard model.isFinished, model == owner.view.model, let chosen = model.chosen,
                  let app = owner.app, app.appIsActive(), let dock = owner.dock as? DockAppHost,
                  (app.host as? DockAppHost) === dock, owner.isOpen,
                  let window = owner.view.window, window === dock.window, !window.isMiniaturized,
                  !owner.view.isHiddenOrHasHiddenAncestor, dock.controller.dock.panel(id)?.view === owner.view,
                  dock.controller.dock.model.group(holding: id)?.active == id,
                  !dock.controller.root.isHome, dock.controller.root.chiefHost == nil,
                  owner.source.machines() == model.facts.machines,
                  model.facts.machines.count(where: { $0.name.lowercased() == chosen.name.lowercased() }) == 1,
                  let host = app.hosts[chosen.id], let epoch = host.state.epoch,
                  let offset = host.verifiedClockOffset, offset.isFinite,
                  let generation = app.dashboardGeneration(chosen.id),
                  let work = owner.source.work(chosen.id), let shown = model.facts.projects.last else { return nil }
            let projects = WorkController.withoutChief(work).projects
            guard let project = projects.max(by: { ($0.createdMs, $0.projectID) < ($1.createdMs, $1.projectID) }),
                  projects.count(where: { $0.name.lowercased() == project.name.lowercased() }) == 1,
                  project.name == shown.name, project.folderName == shown.folder,
                  GetStartedController.origin(project.originURL) == shown.origin,
                  BastionID.isValid(project.organizationID), project.unknownFields.data.isEmpty,
                  work.organizations.count(where: { $0.organizationID == project.organizationID }) == 1,
                  let org = work.organizations.first(where: { $0.organizationID == project.organizationID }), org.createdMs > 0,
                  let (mac, space, request) = owner.projectBranch(project, on: chosen, work: work, facts: model.facts),
                  BastionID.isValid(mac.welcome), app.hosts.values.count(where: { $0.welcomeHostID == mac.welcome }) == 1,
                  space.unknownFields.data.isEmpty, space.workspaceID != work.chief.home?.workspaceID,
                  model.facts.projectBranch?.utf8.elementsEqual(space.branch.utf8) == true,
                  ToolCallText.safe(request.target.baseBranch) == request.target.baseBranch else { return nil }
            if app.review.key == ReviewController.Key(hostID: chosen.id, workspaceID: space.workspaceID),
               let git = app.review.git, !git.branch.utf8.elementsEqual(space.branch.utf8) { return nil }
            machine = mac
            self.epoch = epoch
            self.generation = generation
            self.request = request
            self.project = project
            origin = Data(project.originURL.utf8)
            organizationCreated = org.createdMs
            selection = app.work.selected
            self.offset = offset
            day = Calendar.current.startOfDay(for: Date())
            zone = .current
        }
    }

    let target: Target
    private weak var owner: GetStartedController?
    private weak var button: GSButton?
    private weak var reading: DialogParagraph?
    private var generation: Int?
    private var task: Task<Void, Never>?
    private var result: String?

    init(owner: GetStartedController, target: Target) {
        self.owner = owner
        self.target = target
        // The connection and the dashboard number their visits independently.
        task = Task { [weak self, weak owner] in
            let generation = await target.machine.connection.chatActionGeneration
            guard let self, let owner, !Task.isCancelled, owner.branchCommit === self else { return }
            task = nil
            guard Target(owner) == target else { return owner.refreshBranchCommit() }
            self.generation = generation
            if generation == nil { result = "The Mac is reconnecting." }
            owner.view.show(owner.model)
        }
    }

    func cancel() { task?.cancel() }

    func row() -> GSRow {
        let title = gsLabel("Last branch commit", 13.5, .medium, color: GS.text)
        let detail = gsParagraph(result ?? "Check locally for a commit beyond the base branch.", 13, color: GS.soft, line: 19.5)
        reading = detail
        let action = GSButton(result == nil ? "Check" : "Check again", kind: .quiet, size: .small, id: GetStartedID.branchCommit)
        action.setAccessibilityLabel("Check branch commit")
        action.isOff = task != nil || generation == nil
        action.onPress = { [weak self, weak action] in
            guard let self, let action, action === button, !action.isOff else { return }
            check()
        }
        button = action
        return GSRow(lead: nil, words: [title, detail], trail: action)
    }

    private var current: Bool {
        guard let owner, owner.branchCommit === self, Target(owner) == target, let dock = owner.dock as? DockAppHost,
              !dock.controller.palette.isOpen, !dock.controller.root.hasSheet, dock.controller.dock.renaming == nil,
              dock.controller.dock.draggedPanel == nil, owner.app?.anySheetOpen() == false,
              TourPresenter.current == nil, NSApp.modalWindow == nil, let button, let window = button.window,
              window === dock.window, window.attachedSheet == nil, button.isDescendant(of: owner.view),
              !button.isHiddenOrHasHiddenAncestor, !button.visibleRect.isEmpty, !PageCover.isCovered(button) else { return false }
        return true
    }

    private func check() {
        guard task == nil, let generation, current else { return }
        let machine = target.machine
        let tap = Date()
        task = Task { [weak self] in
            guard let self, !Task.isCancelled, let owner, owner.branchCommit === self else { return }
            guard current else { return endVisit() }
            let message: String
            do {
                let history = try await machine.connection.branchHistory(target.request, generation: generation,
                                                                          expectedHostID: machine.welcome)
                message = detail(history, tap: tap)
            } catch {
                message = (error as? CommandError)?.code == .invalidArgument
                    ? "This Mac does not support branch history." : "Couldn’t verify the local branch history."
            }
            let active = await machine.connection.chatActionGeneration
            guard !Task.isCancelled, owner.branchCommit === self else { return }
            guard current, active == generation, Date() >= tap else { return endVisit() }
            task = nil
            result = message
            owner.view.show(owner.model)
        }
        button?.isOff = true
        let checking = "Checking the local branch…"
        result = checking
        reading?.set(checking)
    }

    private func endVisit() {
        owner?.refreshBranchCommit(closing: true)
        owner?.refreshBranchCommit()
    }

    private func detail(_ history: BranchHistory, tap: Date) -> String {
        guard let commit = history.commits.first else { return "No commit beyond the base branch was reported." }
        // The report is a prefix in ancestry order, even when cut. Commit clocks need not be ordered.
        let date = Date(timeIntervalSince1970: Double(commit.committedMs) / 1_000)
        guard commit.sha == history.head, date <= tap, date <= tap.addingTimeInterval(target.offset) else {
            return "The branch commit time could not be verified."
        }
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: target.zone))
    }
}
