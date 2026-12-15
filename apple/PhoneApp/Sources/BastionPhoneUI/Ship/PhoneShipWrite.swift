import BastionKit
import Foundation

/// A change of project, GitHub login or live branch invalidates a previous refusal or draft.
struct PhoneShipWriteTarget: Equatable {
    let machine: PhoneMachineLink.ID
    let workspace: PhoneArchiveTarget
    let repository: String
    let base: String
    let projectCreated: UInt64
    let owner: String
    let ownerCreated: UInt64
    let login: String
    let ahead: UInt32
    let behind: UInt32
    let unpushed: UInt32
    let pull: UInt32?
    let state: BNPullRequestState?
    private let branchBytes: Data
    private let baseBytes: Data

    @MainActor init?(_ source: PhoneReviewSource, values: PhoneShipValues) {
        let model = source.model
        let key = source.key
        guard model.presence.active, let link = source.shipLink, link.id.epoch != nil,
              link.id.commandGeneration > 0, values.connected, values.gitHub,
              values.gitEnded == nil, values.watchingBranch, model.gitWatchers[key] != nil,
              let watch = model.gits[key], watch.ended == nil, let git = watch.state,
              git == values.git, !git.noOrigin, !git.branch.isEmpty,
              let target = PhoneShip.target(on: [link.host], key),
              let space = link.host.work.workspaces.first(where: { $0.workspaceID == key.workspaceID }),
              space.archivedMs == 0, space.movedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty,
              target.id.workspaceID == values.workspace.id, target.projectID == values.projectID,
              target.createdMs == UInt64(exactly: values.workspace.created),
              target.branch.utf8.elementsEqual(values.workspace.branch.utf8),
              target.branch.utf8.elementsEqual(git.branch.utf8),
              let project = link.host.work.projects.first(where: { $0.projectID == target.projectID }),
              project.settingsError.isEmpty, let repo = GitHubOrigin.repository(project.originURL),
              link.host.work.organizations.count(where: { $0.organizationID == project.organizationID }) == 1,
              let organization = link.host.work.organizations.first(where: { $0.organizationID == project.organizationID }),
              !organization.gitLoginID.isEmpty else { return nil }

        let branch = project.settings.baseBranch
        base = branch.isEmpty ? "main" : branch
        guard base.utf8.elementsEqual(values.base.utf8) else { return nil }
        machine = link.id
        workspace = target
        repository = repo
        projectCreated = project.createdMs
        owner = organization.organizationID
        ownerCreated = organization.createdMs
        login = organization.gitLoginID
        ahead = git.ahead
        behind = git.behind
        unpushed = git.unpushed
        pull = git.hasPullRequest ? git.pullRequest.number : nil
        state = git.hasPullRequest ? git.pullRequest.state : nil
        branchBytes = Data(target.branch.utf8)
        baseBytes = Data(base.utf8)
    }

    /// Creating a pull request changes the pull and the number of unpushed commits before the reply.
    func sameBranch(as other: Self) -> Bool {
        machine == other.machine && workspace == other.workspace && branchBytes == other.branchBytes
            && repository == other.repository && baseBytes == other.baseBytes && projectCreated == other.projectCreated
            && owner == other.owner && ownerCreated == other.ownerCreated && login == other.login
    }

    static let changed = PhoneCreateError(message: "The branch or connection changed. Close Ship and check it again.")

    @MainActor func send(_ command: BNCommand.OneOf_Body, on source: PhoneReviewSource, active: () -> Bool) async throws {
        guard active(), !Task.isCancelled,
              let values = PhoneRoot.shipValues(of: source.model, source.key),
              Self(source, values: values) == self, let link = source.shipLink, link.id == machine else {
            throw Self.changed
        }
        switch command {
        case .pushBranch(let push) where push.workspaceID == workspace.id.workspaceID && unpushed > 0 && state != .merged:
            break
        case .createPullRequest(let create) where create.workspaceID == workspace.id.workspaceID:
            guard let git = values.git, git.prError.isEmpty, git.fetchError.isEmpty,
                  PhoneShip.step(git.hasPullRequest ? git.pullRequest : nil, git: git, base: base) == .create
            else { throw Self.changed }
        default: throw Self.changed
        }
        try await link.connection.runShipWrite(command, generation: machine.commandGeneration, expectedHostID: machine.source.hostID)
    }
}
