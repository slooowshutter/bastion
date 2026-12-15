import BastionKit
import Foundation
import Observation

/// The stream can publish the merge before the command answers. Keep its identity
/// separate from the open state required to begin either command.
struct PhoneShipMergeIdentity: Equatable {
    let machine: PhoneMachineLink.ID
    let target: BNPullMergeTarget
    let ownerCreated: UInt64
    let url: String

    @MainActor init?(_ source: PhoneReviewSource) {
        let key = source.key
        let model = source.model
        guard model.presence.active, let link = source.shipLink, link.id.epoch != nil,
              link.id.commandGeneration > 0, BastionID.isValid(link.id.source.hostID),
              let workspace = PhoneShip.target(on: [link.host], key),
              let space = link.host.work.workspaces.first(where: { $0.workspaceID == key.workspaceID }),
              space.archivedMs == 0, space.movedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty,
              let project = link.host.work.projects.first(where: { $0.projectID == workspace.projectID }),
              project.settingsError.isEmpty,
              let repo = GitHubOrigin.repository(project.originURL),
              link.host.work.organizations.count(where: { $0.organizationID == project.organizationID }) == 1,
              let owner = link.host.work.organizations.first(where: { $0.organizationID == project.organizationID }),
              model.gitWatchers[key] != nil, let watch = model.gits[key], watch.ended == nil,
              let git = watch.state, git.hasPullRequest, !git.noOrigin, git.fetchError.isEmpty, git.prError.isEmpty,
              git.pullRequest.state == .open || git.pullRequest.state == .merged,
              !git.branch.isEmpty, git.branch.utf8.elementsEqual(workspace.branch.utf8),
              git.pullRequest.number > 0, git.pullRequest.url == "https://github.com/\(repo)/pull/\(git.pullRequest.number)"
        else { return nil }
        var target = BNPullMergeTarget()
        target.workspaceID = key.workspaceID
        target.workspaceCreatedMs = workspace.createdMs
        target.projectID = project.projectID
        target.projectCreatedMs = project.createdMs
        target.organizationID = owner.organizationID
        target.gitLoginID = owner.gitLoginID
        target.repo = repo
        target.branch = git.branch
        target.number = git.pullRequest.number
        var created = owner.createdMs
        #if DEBUG || targetEnvironment(simulator)
        if model.keys is MemoryDeviceKeys, key.recordID == FixtureHost.recordID,
           link.id.source.hostID == FixtureHost.hostID, link.id.device == FixtureHost.deviceID {
            FixtureHost.checkedShipIDs(&target, ownerCreated: &created)
        }
        #endif
        guard BastionID.isValid(target.workspaceID), BastionID.isValid(target.projectID),
              BastionID.isValid(target.organizationID), BastionID.isValid(target.gitLoginID),
              target.workspaceCreatedMs > 0, target.projectCreatedMs > 0, created > 0 else { return nil }
        self.target = target
        machine = link.id
        ownerCreated = created
        url = git.pullRequest.url
    }

    func matches(_ prepared: BNPullMergeTarget) -> Bool {
        var expected = target
        expected.head = prepared.head
        expected.base = prepared.base
        return prepared == expected && prepared.branch.utf8.elementsEqual(target.branch.utf8)
            && prepared.repo.utf8.elementsEqual(target.repo.utf8)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.machine == rhs.machine && lhs.ownerCreated == rhs.ownerCreated && lhs.url == rhs.url && lhs.matches(rhs.target)
    }
}

struct PhoneShipMergeOffer: Equatable {
    let identity: PhoneShipMergeIdentity
    let method: BNMergeMethod
    let details: BNPullRequestDetails
    let progress: BNWorkspaceProgress
    let review: PhoneShipChat

    @MainActor init?(_ source: PhoneReviewSource, values: PhoneShipValues, details: BNPullRequestDetails?,
                     readOn: PhoneMachineLink.ID?, method: BNMergeMethod) {
        guard PhoneShip.methods.contains(method), let details, let git = values.git, git.hasPullRequest,
              git.pullRequest == details.pullRequest, git.pullRequest.state == .open, git.uncommitted == 0,
              PhoneShip.mergeOff(git.pullRequest, git: git, base: values.base) == nil,
              !git.pullRequest.mergeState.isEmpty, ["", "APPROVED"].contains(git.pullRequest.reviewDecision),
              git.pullRequest.checks.allSatisfy({ !$0.name.isEmpty && ($0.state == .passed || $0.state == .skipped) }),
              Set(git.pullRequest.checks.map(\.name)).count == git.pullRequest.checks.count,
              git.pullRequest.checks.count(where: { $0.state == .passed }) == git.pullRequest.checksPassed,
              let review = source.shipChat(values, details: details, readOn: readOn),
              let identity = PhoneShipMergeIdentity(source), let link = source.shipLink,
              let progress = link.host.work.progress[source.key.workspaceID], progress.stage == .readyToMerge,
              source.model.answersOnTheirWay.isEmpty,
              let row = PhoneRoot.drawerRows(hosts: [link.host], facts: source.model.chatFacts, now: Date())
                .first(where: { $0.workspace.id == source.key.workspaceID }),
              row.review?.number == identity.target.number, NeedsYouShipping(row, on: link) != nil
        else { return nil }
        self.identity = identity
        self.method = method
        self.details = details
        self.progress = progress
        self.review = review
    }
}

@MainActor @Observable
final class PhoneShipMerge {
    struct Review {
        let id = UUID()
        let offer: PhoneShipMergeOffer
        let target: BNPullMergeTarget

        var question: String { PhoneShip.mergeQuestion(offer.method, number: target.number, base: target.base) }
        var message: String {
            "\(target.repo) · \(target.branch) → \(target.base)\n\(target.head)\n\n"
                + PhoneShip.methodDetail(offer.method, base: target.base) + " The app cannot undo this merge."
        }
    }

    private(set) var visit = UUID()
    private(set) var review: Review?
    private(set) var busy = false
    private(set) var attempted = false
    private(set) var message: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    private let uncertain = "The Mac did not confirm the merge. Check GitHub before trying again."

    func dismiss() {
        visit = UUID()
        task?.cancel()
        task = nil
        review = nil
        if busy && attempted { message = uncertain }
        if !attempted { message = nil }
        busy = false
    }

    func prepare(_ offer: PhoneShipMergeOffer, visit: UUID, source: PhoneReviewSource,
                 current: @escaping @MainActor () -> PhoneShipMergeOffer?) {
        guard !busy, !attempted, review == nil, self.visit == visit, current() == offer,
              let link = source.shipLink, link.id == offer.identity.machine else { return }
        busy = true
        message = nil
        var request = BNPreparePullMerge()
        request.workspaceID = offer.identity.target.workspaceID
        request.workspaceCreatedMs = offer.identity.target.workspaceCreatedMs
        request.number = offer.identity.target.number
        task = Task {
            defer { if self.visit == visit { busy = false; task = nil } }
            guard self.visit == visit, current() == offer else { return }
            do {
                let target = try await link.connection.preparePullMerge(
                    request, generation: link.id.commandGeneration, expectedHostID: link.id.source.hostID)
                guard self.visit == visit, current() == offer else { return }
                guard offer.identity.matches(target) else {
                    message = "The pull request changed. Refresh Ship to review it again."
                    return
                }
                review = Review(offer: offer, target: target)
            } catch {
                if self.visit == visit {
                    message = "The Mac could not verify this merge. Check that it’s up to date and refresh Ship."
                }
            }
        }
    }

    func confirm(_ selected: Review, source: PhoneReviewSource, current: @escaping @MainActor () -> PhoneShipMergeOffer?,
                 visible: @escaping @MainActor () -> Bool, refresh: @escaping @MainActor () async -> Void) {
        guard !busy, !attempted, review?.id == selected.id else { return }
        guard visible(), current() == selected.offer,
              let link = source.shipLink, link.id == selected.offer.identity.machine else { dismiss(); return }
        let visit = self.visit
        review = nil
        busy = true
        task = Task {
            defer { if self.visit == visit { busy = false; task = nil } }
            guard self.visit == visit, visible(), current() == selected.offer else { return }
            attempted = true
            do {
                let pull = try await link.connection.confirmPullMerge(
                    selected.target, method: selected.offer.method, generation: link.id.commandGeneration,
                    expectedHostID: link.id.source.hostID)
                guard self.visit == visit, visible() else { return }
                guard PhoneShipMergeIdentity(source) == selected.offer.identity,
                      pull.number == selected.target.number, pull.url == selected.offer.identity.url else {
                    message = uncertain
                    return
                }
                if pull.state == .merged {
                    await refresh()
                } else {
                    message = "The pull request is still open. Check its status on GitHub."
                }
            } catch {
                if self.visit == visit { message = uncertain }
            }
        }
    }
}
