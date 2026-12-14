import AppKit
import BastionKit

/// Local commands are offered only while typing. Unknown commands and
/// arguments are the agent's text, exactly as entered.
enum ComposerSlash: String, CaseIterable {
    case pr, merge, terminal, model, changes, new

    static func matches(_ text: String) -> [Self] {
        guard text.first == "/" else { return [] }
        let prefix = text.dropFirst()
        return allCases.filter { $0.rawValue.hasPrefix(prefix) }
    }

    /// Only derived from the same fresh Git report as the heading. A retained
    /// Git value from an earlier connection may still be visible in Review.
    enum ReviewCommand: Equatable {
        case draft
        case checks(url: URL, number: UInt32, merge: Bool)

        init?(_ git: BNGitState) {
            guard !git.noOrigin, git.prError.isEmpty, git.fetchError.isEmpty, !git.branch.isEmpty else { return nil }
            if !git.hasPullRequest {
                guard let next = WorkspaceAction.next(git),
                      [.commitAndPush, .push, .createPullRequest].contains(next) else { return nil }
                self = .draft
                return
            }
            let request = git.pullRequest
            guard request.state == .open || request.state == .draft, request.number > 0,
                  let checked = ChiefLinks.pullRequest(request.url), checked.label == "PR #\(request.number)"
            else { return nil }
            self = .checks(url: checked.url, number: request.number,
                           merge: request.state == .open && WorkspaceAction.next(git) == .merge)
        }
    }

    struct Item: Equatable {
        let kind: ComposerSlash
        let label: String
        let enabled: Bool
    }

    struct Target: Equatable {
        let chat: ShownChat
        let connection: ObjectIdentifier
        let projectID: String
        let base: String
        let branch: String
        let review: ChatPageReview?
        let model: String
        let items: [Item]
    }
}

extension ChatController {
    func slashTarget(_ slot: ChatPaneSlot, text: String) -> ComposerSlash.Target? {
        let choices = ComposerSlash.matches(text)
        let chat = slot.chat
        guard !choices.isEmpty, slot === frontSlot, shown == chat, !frontIsStale,
              let window = slot.pane.window, window.attachedSheet == nil,
              let owner = window.windowController as? DockWindowController, owner.chat === self,
              !owner.home.isOn, !owner.chief.isOn, !owner.palette.isOpen,
              let selected = selection(), selected.hostID == chat.hostID,
              selected.workspace.workspaceID == chat.workspaceID, selected.workspace.state == .ready,
              let project = selected.project, project.projectID == selected.workspace.projectID, !project.chief,
              isReady(chat.hostID), let link = connection(chat.hostID),
              let work = workHost(chat.hostID)?.work, !work.isChiefWorkspace(chat.workspaceID),
              movedReason(of: chat) == nil, !work.isChiefThread(chat.chatID),
              let chatRow = record(of: chat), chatRow.workspaceID == chat.workspaceID, chatRow.pendingApprovals == 0,
              chatRow.parentChatID.isEmpty, let state = slot.model?.state, state.chat.chatID == chat.chatID,
              state.chat.workspaceID == chat.workspaceID, state.chat.pendingApprovals == 0,
              state.approvals.isEmpty, state.queue.isEmpty, state.retry == nil,
              state.startSteps == nil, state.sessionState == .idle || state.sessionState == .exited
        else { return nil }

        let facts = fileReview?.chatPageReview(for: selected)
        let review = facts?.connection == ObjectIdentifier(link) ? facts : nil
        let plus = owner.dock.plusSource
        let machines = plus?.machines()?.filter { $0.id == chat.hostID && $0.isConnected } ?? []
        let canStart = plus?.agents()?.contains { !$0.isBlocked } == true
        let menu = slot.pane.composer.model
        let available = fileReview?.canReview(selected) == true ? review?.command : nil
        let itemList = choices.map { command -> ComposerSlash.Item in
            func item(_ label: String, enabled: Bool = true) -> ComposerSlash.Item {
                .init(kind: command, label: label, enabled: enabled)
            }
            switch command {
            case .pr:
                if case .checks(_, let number, _) = available, review?.checks != nil {
                    return item("View PR #\(number) in Checks")
                }
                guard available == .draft else { return item("No pull request available", enabled: false) }
                return item("Draft a pull request prompt")
            case .merge:
                guard case .checks(_, let number, let merge) = available else {
                    return item("Open a pull request first", enabled: false)
                }
                guard merge, review?.checks != nil else { return item("Not ready to merge", enabled: false) }
                guard review?.pending != true else { return item(WorkspaceAction.checksRunning, enabled: false) }
                return item("Review merge checks for #\(number)")
            case .changes: return review != nil ? item("Show changes") : item("Changes unavailable", enabled: false)
            case .terminal:
                return machines.count == 1 ? item("Open a workspace terminal") : item("Terminal unavailable", enabled: false)
            case .new: return canStart ? item("Choose New chat…") : item("No available agent", enabled: false)
            case .model: return item("Choose a model", enabled: slot.pane.composer.canPickSlashModel)
            }
        }
        return .init(chat: chat, connection: ObjectIdentifier(link), projectID: project.projectID,
                     base: project.settings.baseBranch, branch: selected.workspace.branch,
                     review: review, model: menu.modelID, items: itemList)
    }

    func chooseSlash(_ command: ComposerSlash, target: ComposerSlash.Target, text: String, slot: ChatPaneSlot) {
        guard let fresh = slashTarget(slot, text: text), fresh == target,
              fresh.branch.utf8.elementsEqual(target.branch.utf8), fresh.base.utf8.elementsEqual(target.base.utf8),
              fresh.items.contains(where: { $0.kind == command && $0.enabled }),
              let owner = slot.pane.window?.windowController as? DockWindowController else { return }
        let composer = slot.pane.composer
        if command == .pr, target.review?.command == .draft {
            guard let draft = WorkspaceAction.createPullRequest.prompt(base: target.base.isEmpty ? "main" : target.base, number: 0) else { return }
            composer.replaceSlash(text, with: draft)
            return
        }
        switch command {
        case .terminal:
            // Picking a terminal is always scoped to this workspace's Mac.
            owner.dock.plusSource?.newTerminal(slot.chat.hostID)
        case .changes: fileReview?.openDrawer(.changes)
        case .pr, .merge: fileReview?.openDrawer(.checks)
        case .model: composer.showSlashModels()
        case .new: owner.openPalette(">Chat: New chat")
        }
    }
}
