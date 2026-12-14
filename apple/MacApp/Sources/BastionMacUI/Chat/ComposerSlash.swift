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

        let review = fileReview?.chatPageReview(for: selected)
        let plus = owner.dock.plusSource
        let machines = plus?.machines()?.filter { $0.id == chat.hostID && $0.isConnected } ?? []
        let canStart = plus?.agents()?.contains { !$0.isBlocked } == true
        let menu = slot.pane.composer.model
        let git = review?.connection == ObjectIdentifier(link) ? fileReview?.git : nil
        let request = git.flatMap { $0.hasPullRequest && $0.prError.isEmpty ? $0.pullRequest : nil }
        let checked = request.flatMap { ChiefLinks.pullRequest($0.url) }
        let itemList = choices.map { command -> ComposerSlash.Item in
            func item(_ label: String, enabled: Bool = true) -> ComposerSlash.Item {
                .init(kind: command, label: label, enabled: enabled)
            }
            switch command {
            case .pr:
                if let request, let checked, request.number > 0, review?.checks != nil,
                   checked.label == "PR #\(request.number)" {
                    return item("View \(checked.label) in Checks")
                }
                guard let git, !git.hasPullRequest, !git.noOrigin, git.prError.isEmpty, !git.branch.isEmpty,
                      git.branch.utf8.elementsEqual(selected.workspace.branch.utf8), fileReview?.canReview(selected) == true
                else { return item("No pull request available", enabled: false) }
                return item("Draft a pull request prompt")
            case .merge:
                guard let request, review?.checks != nil, request.state == .open, git.flatMap({ WorkspaceAction.next($0) }) == .merge
                else { return item(request == nil ? "Open a pull request first" : "Not ready to merge", enabled: false) }
                guard review?.pending != true else { return item(WorkspaceAction.checksRunning, enabled: false) }
                return item("Review merge checks for #\(request.number)")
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
        if command == .pr, target.review?.checks == nil {
            guard let draft = WorkspaceAction.createPullRequest.prompt(base: target.base, number: 0) else { return }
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
