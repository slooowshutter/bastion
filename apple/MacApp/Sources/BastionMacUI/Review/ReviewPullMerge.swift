import AppKit
import BastionKit

/// The details, current Git observation and workspace progress must agree
/// before the owner can ask the host for an exact commit to review.
struct ReviewPullMerge: Equatable {
    let activity: ReviewActivityTarget
    let machine: LiveMachineTarget
    let generation: Int
    private let owner: ReviewFileHistory.Owner
    private let observation: FeedReview
    private let progress: BNWorkspaceProgress
    private let repo: String
    private let window: ObjectIdentifier

    @MainActor init?(_ review: ReviewController, view: ReviewActivityView, details: BNPullRequestDetails, generation: Int) {
        guard let app = review.feedApp, let dock = app.host as? DockAppHost, let window = dock.window,
              window === view.window, window.windowController === dock.controller, !window.isMiniaturized,
              dock.controller.review === review, review.reviewChat === app.chat, app.review === review,
              !dock.controller.home.isOn, !dock.controller.chief.isOn, !dock.controller.palette.isOpen,
              !dock.controller.root.hasSheet, !app.anySheetOpen(), window.attachedSheet == nil,
              NSApp.modalWindow == nil, dock.controller.dock.renaming == nil, dock.controller.dock.draggedPanel == nil,
              let key = review.key, let activity = review.activityTarget(view), activity.matches(details),
              let project = activity.selection.project, let repo = GitHubOrigin.repository(project.originURL),
              activity.url.utf8.allSatisfy({ $0 < 128 }),
              activity.url.lowercased() == "https://github.com/\(repo)/pull/\(activity.number)".lowercased(),
              let owner = ReviewFileHistory.Owner(key, review: review), owner.matches(activity.selection),
              let machine = LiveMachineTarget.resolve(key.hostID, in: app), !machine.welcome.isEmpty,
              app.hosts.values.count(where: { $0.welcomeHostID == machine.welcome }) == 1,
              app.pairing.protocolVersion(ofHost: key.hostID) == Limits.protocolVersion,
              let observation = review.mergeObservation(for: activity.selection), let git = review.git,
              git.pullRequest == details.pullRequest, WorkspaceAction.next(git) == .merge,
              WorkspaceAction.merge.offReason(git) == nil,
              ["", "APPROVED"].contains(activity.decision),
              ["CLEAN", "HAS_HOOKS", "UNSTABLE"].contains(git.pullRequest.mergeState),
              git.pullRequest.checks.allSatisfy({ $0.state == .passed || $0.state == .skipped }),
              git.pullRequest.checks.count(where: { $0.state == .passed }) == git.pullRequest.checksPassed,
              let work = app.hosts[key.hostID]?.work, let progress = work.progress[key.workspaceID],
              progress.workspaceID.utf8.elementsEqual(key.workspaceID.utf8), progress.stage == .readyToMerge,
              progress.left.first(where: { $0.id == "merge" })?.url.utf8.elementsEqual(activity.url.utf8) == true,
              ReviewTransition.read(work)[key.workspaceID]?.ready == true else { return nil }
        self.activity = activity
        self.machine = machine
        self.generation = generation
        self.owner = owner
        self.observation = observation
        self.progress = progress
        self.repo = repo
        self.window = ObjectIdentifier(window)
    }

    var request: BNPreparePullMerge {
        .with {
            $0.workspaceID = activity.selection.workspace.workspaceID
            $0.workspaceCreatedMs = owner.workspaceCreated
            $0.number = activity.number
        }
    }

    /// The actual base and head are supplied by prepare, never inferred
    /// from the project's default branch or the workspace's local state.
    func matches(_ target: BNPullMergeTarget) -> Bool {
        guard let project = activity.selection.project else { return false }
        return owner.workspace.elementsEqual(target.workspaceID.utf8) && owner.workspaceCreated == target.workspaceCreatedMs
            && owner.project.elementsEqual(target.projectID.utf8) && owner.projectCreated == target.projectCreatedMs
            && project.organizationID.utf8.elementsEqual(target.organizationID.utf8)
            && activity.login.gitLoginID.utf8.elementsEqual(target.gitLoginID.utf8)
            && target.repo.utf8.elementsEqual(repo.utf8) && owner.branch.elementsEqual(target.branch.utf8)
            && activity.number == target.number
    }
}
