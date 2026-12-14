import Foundation

/// Only the proof of an observed state is retained. No repository, branch or
/// other workspace text is part of the notification.
public struct ReviewTransition: Equatable, Sendable {
    private struct Target: Equatable, Sendable {
        let projectID: String
        let projectCreated: UInt64
        let created: UInt64
        let branch: Data
        let repository: String
        let number: UInt64
    }

    public let workspaceID: String
    private let target: Target
    private let stage: BNWorkspaceStage
    public let updated: UInt64

    public static func read(_ work: WorkState) -> [String: Self] {
        let projects = Dictionary(grouping: work.projects, by: \.projectID)
        let spaces = Dictionary(grouping: work.workspaces, by: \.workspaceID)
        var values: [String: Self] = [:]
        for (id, progress) in work.progress {
            guard id == progress.workspaceID, BastionID.isValid(id),
                  spaces[id]?.count == 1, let space = spaces[id]?.first,
                  BastionID.isValid(space.projectID), projects[space.projectID]?.count == 1,
                  let project = projects[space.projectID]?.first else { continue }
            values[id] = Self(progress, space, project)
        }
        return values
    }

    private init?(_ progress: BNWorkspaceProgress, _ space: BNWorkspace, _ project: BNProject) {
        let origin = project.originURL
        guard progress.updatedMs > 0,
              [.inReview, .readyToMerge, .merged].contains(progress.stage),
              project.kind == .git, !project.chief, project.createdMs > 0,
              space.state == .ready, space.createdMs > 0, space.level != .chiefSteers,
              !space.branch.isEmpty, space.archivedMs == 0, space.movedMs == 0,
              space.moveID.isEmpty, space.movedToHostID.isEmpty,
              let repo = GitHubOrigin.repository(origin.hasSuffix("/") ? String(origin.dropLast()) : origin),
              let first = repo.first, first.isLetter || first.isNumber else { return nil }

        let steps = Dictionary(grouping: progress.left, by: \.id)
        func step(_ id: String) -> BNLeftRow? { steps[id]?.count == 1 ? steps[id]?.first : nil }
        guard let opened = step("pr_open"), opened.state == .done,
              let merge = step("merge"), merge.url.utf8.elementsEqual(opened.url.utf8),
              merge.state == (progress.stage == .merged ? .done : .notDone),
              let suffix = opened.url.split(separator: "/").last, let number = UInt64(suffix), number > 0,
              opened.url.utf8.allSatisfy({ $0 < 128 }),
              opened.url.lowercased() == "https://github.com/\(repo)/pull/\(number)".lowercased()
        else { return nil }
        if progress.stage == .readyToMerge {
            guard ["agent_done", "committed", "questions"].allSatisfy({ step($0)?.state == .done }),
                  progress.left.allSatisfy({ $0.id == "merge" || $0.state == .done }) else { return nil }
        }
        workspaceID = space.workspaceID
        target = Target(projectID: project.projectID, projectCreated: project.createdMs, created: space.createdMs,
                        branch: Data(space.branch.utf8), repository: repo, number: number)
        stage = progress.stage
        updated = progress.updatedMs
    }

    public func follows(_ previous: Self, settings: BNReviewAlerts) -> Bool {
        guard workspaceID == previous.workspaceID, target == previous.target,
              updated > previous.updated else { return false }
        switch (previous.stage, stage) {
        case (.inReview, .readyToMerge): return settings.readyToMerge
        case (.inReview, .merged), (.readyToMerge, .merged): return settings.merged
        default: return false
        }
    }

    public var ready: Bool { stage == .readyToMerge }

    public var message: String {
        switch stage {
        case .readyToMerge: "A pull request is ready to merge."
        case .merged: "A pull request was merged."
        default: ""
        }
    }
}
