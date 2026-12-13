import AppKit
import BastionKit

struct StatusRetry: Equatable {
    let chat: ShownChat
    let workspace: String
    let retry: BNApiRetry
    let wait: String?

    /// Prefer the chat in front. A stream that already recovered takes
    /// precedence over a stale retry in the host's list.
    @MainActor static func current(
        hosts: [WorkHost], front: ShownChat?, now: Date = Date(), held: (String, String) -> ChatState?
    ) -> StatusRetry? {
        var first: StatusRetry?
        for host in hosts {
            for chat in host.work.chats {
                let target = ShownChat(hostID: host.chip.id, workspaceID: chat.workspaceID, chatID: chat.chatID)
                if first != nil && target != front { continue }
                let stream = held(chat.chatID, host.chip.id)
                guard let retry = RetryLine.shown(record: chat, held: stream),
                    let workspace = host.work.workspaces.first(where: { $0.workspaceID == chat.workspaceID }),
                    WorkspaceStages.shows(workspace), !host.work.isChiefWorkspace(chat.workspaceID)
                else { continue }
                let wait = stream?.retry.flatMap { RetryLine.wait($0.newest, nowMs: WorkspaceStages.ms(now)) }
                let value = StatusRetry(chat: target, workspace: workspace.name, retry: retry, wait: wait)
                if target == front { return value }
                first = value
            }
        }
        return first
    }
}

extension AppStatusWords {
    static func stage(_ state: AppStatusState) -> StatusBarItem? {
        guard let progress = state.stage, let chip = StageChip.of(progress, now: Date()) else { return nil }
        return StatusBarItem(
            .stage, text: chip.word, detail: progress.next.isEmpty ? nil : progress.next, tooltip: WorkspaceStages.line(progress))
    }

    static func retry(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem? {
        guard let status = state.retry else { return nil }
        let event = status.retry
        let text = event.attempt > 0 && event.maxRetries > 0
            ? "Retrying \(event.attempt) of \(event.maxRetries)" : RetryLine.count(event)
        let reason = RetryLine.reason(event)
        let tooltip = [status.workspace, text, reason, status.wait].compactMap { $0 }.joined(separator: " · ")
        return StatusBarItem(
            .retry, text: text, detail: reason, tooltip: tooltip, tone: .warn,
            click: { _ in actions.showRetry(status.chat) })
    }

    static func indent(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem? {
        guard let size = state.tabSize else { return nil }
        return StatusBarItem(
            .indent, text: "Spaces: \(size)", tooltip: "Indented with \(size) spaces. Click to change",
            click: { _ in actions.openTabSize() })
    }
}
