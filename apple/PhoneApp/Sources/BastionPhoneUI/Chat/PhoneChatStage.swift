import BastionKit
import Foundation

extension PhoneRoot {
    static func chatStage(of model: PhoneModel, _ key: PhoneGitKey, values: ChatValues) -> PhoneStageChip? {
        guard model.chatRecordID == key.recordID, model.chat?.chatID == values.chatID else { return nil }
        // The last Git snapshot survives closing Ship. Only a live watch can contradict progress.
        let git = model.gitWatchers[key] == nil ? nil : model.gits[key]?.state
        return chatStage(on: model.hosts, key, values: values, git: git)
    }

    static func chatStage(on hosts: [PhoneHost], _ key: PhoneGitKey, values: ChatValues, git: BNGitState? = nil) -> PhoneStageChip? {
        guard !values.thread, values.connected, !ChatScreen.isWaiting(values), values.workspace.id == key.workspaceID,
            values.tabs.first(where: \.selected)?.id == values.chatID, PhoneChangesEntry.available(key, on: hosts),
            let host = hosts.first(where: { $0.id == key.recordID }),
            host.work.chats.contains(where: { $0.chatID == values.chatID && $0.workspaceID == key.workspaceID }),
            let progress = host.work.progress[key.workspaceID], progress.workspaceID == key.workspaceID,
            [.readyForPr, .inReview, .readyToMerge, .merged].contains(progress.stage),
            checkedStage(progress, branch: values.workspace.branch, running: values.running, git: git) != nil
        else { return nil }
        return PhoneStageChip.of(progress, now: Date())
    }

    // A stage comes only from the host. A newer event can veto it until progress catches up.
    static func checkedStage(_ progress: BNWorkspaceProgress, branch: String, running: Bool, git: BNGitState?) -> String? {
        if let git, !git.prError.isEmpty || (!git.branch.isEmpty && !git.branch.utf8.elementsEqual(branch.utf8)) { return nil }
        if let merge = progress.left.first(where: { $0.id == "merge" }),
            merge.state != (progress.stage == .merged ? .done : .notDone) { return nil }
        switch progress.stage {
        case .idea:
            if let git, git.hasPullRequest || git.ahead > 0 || git.uncommitted > 0 { return nil }
        case .building:
            if let git, git.hasPullRequest || (git.ahead == 0 && git.uncommitted == 0) { return nil }
        case .readyForPr:
            guard !running, !progress.left.contains(where: {
                ($0.id == "pr_open" && $0.state == .done)
                    || (["agent_done", "committed", "questions"].contains($0.id) && $0.state != .done)
            }) else { return nil }
            if let git, git.hasPullRequest || git.ahead == 0 || git.uncommitted > 0 || git.unpushed > 0 { return nil }
        case .inReview:
            if let git, !PhoneShip.isOpen(git.pullRequest) { return nil }
        case .readyToMerge:
            guard !running, !progress.left.contains(where: { $0.id != "merge" && $0.state != .done }) else { return nil }
            if let git {
                let pr = git.pullRequest
                guard pr.state == .open, git.uncommitted == 0, pr.reviewDecision.isEmpty || pr.reviewDecision == "APPROVED",
                    PhoneShip.mergeOff(pr, git: git, base: "") == nil
                else { return nil }
            }
        case .merged:
            if let git, git.pullRequest.state != .merged { return nil }
        case .closed:
            if let git, git.pullRequest.state != .closed { return nil }
        default: return nil
        }
        return PhoneStageChip.word(progress.stage)
    }
}
