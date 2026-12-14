import AppKit
import BastionKit

/// Only fixed words and counts leave the Dashboard. A reattached tab, a
/// reconnect, or a replaced chat establishes a new silent baseline.
@MainActor
final class DashboardAnnouncements {
    private struct Source: Equatable {
        let target: DashboardAgentTarget
        let host: String
        let generation: Int
        let epoch: UInt32
    }

    private struct Row {
        let source: Source
        let sequence: UInt64
        let status: DashboardAgent.Status?
    }

    struct Ticket {
        fileprivate let chat: String
        fileprivate let id = UUID()
    }

    private struct Reply {
        let ticket: Ticket
        let source: Source
        let selection: UUID?
        var accepted: Bool?
    }

    private var mounted = false
    private var previous: [String: Row] = [:]
    private var replies: [String: Reply] = [:]
    private var pending: UUID?

    var foreground: (NSWindow) -> Bool = { window in
        NSWorkspace.shared.isVoiceOverEnabled && NSApp.isActive && window.isKeyWindow
            && window.isVisible && window.occlusionState.contains(.visible)
    }
    var announce: (String, NSObject) -> Void = { text, view in
        NSAccessibility.post(element: view, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.low.rawValue])
    }

    func mount(_ model: DashboardModel) {
        mounted = true
        restart(model)
    }

    func unmount() {
        mounted = false
        clear()
    }

    func clear() {
        pending = nil
        previous.removeAll()
        replies.removeAll()
    }

    func restart(_ model: DashboardModel) {
        clear()
        refresh(model)
    }

    private func view(_ model: DashboardModel) -> NSView? {
        guard mounted, model.page == .overview || model.page == .needsYou || model.page == .agents,
              !model.needsYou.windowHidden, !model.isFixture, model.activeAtWorkMenu == nil,
              let owner = model.owner, let window = owner.window, foreground(window),
              let board = owner.dashboard, board.isInHome || board.isInFront, board.view.window === window,
              !board.view.isHiddenOrHasHiddenAncestor, !owner.palette.isOpen, !owner.chief.isOn,
              !owner.root.hasSheet, window.attachedSheet == nil else { return nil }
        return board.view
    }

    /// Coalesce one main-loop turn. Hit testing must run outside SwiftUI's layout.
    func refresh(_ model: DashboardModel) {
        guard mounted else { return }
        guard view(model) != nil else { return clear() }
        previous = previous.filter { model.agentTargets[$0.key] == $0.value.source.target }
        replies = replies.filter { model.agentTargets[$0.key] == $0.value.source.target }
        guard pending == nil else { return }
        let token = UUID()
        pending = token
        DispatchQueue.main.async { [weak self, weak model] in
            guard let self, self.pending == token, let model else { return }
            self.pending = nil
            self.deliver(model)
        }
    }

    func begin(_ agent: DashboardAgent, in model: DashboardModel) -> Ticket? {
        replies[agent.id] = nil
        guard let view = view(model), !PageCover.isCovered(view),
              let row = previous[agent.id], row.status == .needsYou,
              model.destination(for: agent) == row.source.target else { return nil }
        let ticket = Ticket(chat: agent.id)
        let selection = model.page == .agents ? AgentsLink.of(model).accessVisit : nil
        replies[agent.id] = Reply(ticket: ticket, source: row.source, selection: selection)
        return ticket
    }

    func finish(_ ticket: Ticket?, accepted: Bool, in model: DashboardModel) {
        guard let ticket, let reply = replies[ticket.chat], reply.ticket.id == ticket.id, reply.accepted == nil else { return }
        replies[ticket.chat]?.accepted = accepted
        refresh(model)
    }

    private func rows(_ model: DashboardModel) -> [String: Row] {
        guard let app = model.registeredApp(), model.owner?.chat === app.chat else { return [:] }
        let agents = Dictionary(grouping: model.state.all, by: \.id)
        var rows: [String: Row] = [:]
        for (id, host) in app.hosts {
            guard let live = LiveMachineTarget.resolve(id, in: app), !live.welcome.isEmpty,
                  let generation = app.dashboardGeneration(id), let epoch = host.state.epoch else { continue }
            for record in host.work.chats {
                let key = record.chatID
                guard let group = agents[key], group.count == 1, let agent = group.first,
                      agent.hostID == id, let target = model.destination(for: agent), target.matches(record),
                      target.connection == ObjectIdentifier(live.connection), target.chatCreated > 0,
                      record.lastSeq > 0, !app.chat.isBehind(ofChat: key, onHost: id) else { continue }
                switch record.state {
                case .unspecified, .UNRECOGNIZED: continue
                default: break
                }
                let source = Source(target: target, host: live.welcome, generation: generation, epoch: epoch)
                // A local unread dot alone cannot prove a completion, or an older
                // watched chat prove that the paired Mac still wants an answer.
                let dot = AgentDot.of(chat: record, seenSeq: 0, lastTurnFailed: false)
                let status: DashboardAgent.Status?
                switch (agent.status, dot) {
                case (.needsYou, .needsYou): status = .needsYou
                case (.running, .working): status = .running
                case (.done, .unread) where record.state == .idle: status = .done
                case (.idle, .unread) where record.state == .idle: status = .idle
                default: status = nil
                }
                rows[key] = Row(source: source, sequence: record.lastSeq, status: status)
            }
        }
        return rows
    }

    private func deliver(_ model: DashboardModel) {
        guard let view = view(model), !view.visibleRect.isEmpty, !PageCover.isCovered(view) else { return clear() }
        var current = rows(model)
        var waiting = 0, finished = 0, sent = 0, failed = 0
        for (id, row) in current {
            guard let old = previous[id], old.source == row.source else { continue }
            if row.sequence < old.sequence {
                // Later entries of the same replay must not become new events.
                current[id] = Row(source: row.source, sequence: old.sequence, status: nil)
                replies[id] = nil
                continue
            }
            if row.sequence == old.sequence {
                // The chat and host streams can deliver the same change one at a time.
                if row.status == nil { current[id] = old }
                continue
            }
            guard old.status != nil else { continue }
            if row.status == .needsYou, old.status != .needsYou { waiting += 1 }
            if row.status == .done, old.status == .running || old.status == .needsYou { finished += 1 }
        }
        previous = current
        replies = replies.filter { key, reply in
            guard let row = current[key], row.source == reply.source else { return false }
            if let selection = reply.selection, AgentsLink.of(model).accessVisit != selection { return false }
            guard let accepted = reply.accepted else { return true }
            if accepted { sent += 1 } else { failed += 1 }
            return false
        }
        var words: [String] = []
        if waiting > 0 { words.append(waiting == 1 ? "One agent needs you." : "\(waiting) agents need you.") }
        if finished > 0 { words.append(finished == 1 ? "One agent finished." : "\(finished) agents finished.") }
        if sent > 0 { words.append(sent == 1 ? "Answer sent." : "\(sent) answers sent.") }
        if failed > 0 { words.append(failed == 1 ? "Answer not confirmed. Check the chat." : "\(failed) answers not confirmed. Check the chats.") }
        if !words.isEmpty { announce(words.joined(separator: " "), view) }
    }
}
