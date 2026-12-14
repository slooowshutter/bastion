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
        let sequence: UInt64
        var accepted: Bool?
    }

    private var mounted = false
    private var previous: [String: Row] = [:]
    private var replies: [String: Reply] = [:]
    private var pending: UUID?

    private var visit: UUID?

    private static func visible(_ window: NSWindow) -> Bool {
        NSApp.isActive && window.isKeyWindow && window.isVisible && window.occlusionState.contains(.visible)
    }

    var foreground: (NSWindow) -> Bool = { NSWorkspace.shared.isVoiceOverEnabled && DashboardAnnouncements.visible($0) }
    var receiptWindow: (NSWindow) -> Bool = { DashboardAnnouncements.visible($0) }
    var showReceipt: (DashboardModel, String) -> Void = { $0.owner?.palette.say($1) }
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
        visit = nil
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
              let owner = model.owner, let board = owner.dashboard, board.allowsPresentationAction,
              let window = board.presentationWindow, foreground(window) || receiptWindow(window),
              board.isInHome || board.isInFront,
              !board.view.isHiddenOrHasHiddenAncestor, !owner.palette.isOpen, !owner.chief.isOn,
              !owner.root.hasSheet, window.attachedSheet == nil else { return nil }
        return board.view
    }

    /// Coalesce one main-loop turn. Hit testing must run outside SwiftUI's layout.
    func refresh(_ model: DashboardModel) {
        guard mounted else { return }
        guard let window = view(model)?.window else { return clear() }
        guard foreground(window) || !replies.isEmpty else {
            previous.removeAll()
            pending = nil
            return
        }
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
        guard let view = view(model), let window = view.window, !PageCover.isCovered(view) else { return nil }
        let baseline = foreground(window) ? previous : rows(model)
        guard let row = baseline[agent.id], row.status == .needsYou,
              model.destination(for: agent) == row.source.target else { return nil }
        let ticket = Ticket(chat: agent.id)
        let selection = model.page == .agents ? AgentsLink.of(model).accessVisit : nil
        replies[agent.id] = Reply(ticket: ticket, source: row.source, selection: selection, sequence: row.sequence)
        return ticket
    }

    func finish(_ ticket: Ticket?, accepted: Bool, in model: DashboardModel) {
        guard let ticket, let reply = replies[ticket.chat], reply.ticket.id == ticket.id, reply.accepted == nil else { return }
        replies[ticket.chat]?.accepted = accepted
        refresh(model)
    }

    /// Only the completion of the original send may show a receipt. A removed
    /// row or a later visit to the same page tells us nothing about who answered.
    func receipt(for entry: NeedsYouEntry, in model: DashboardModel) -> (@MainActor () -> Void)? {
        let host: String
        let workspace: String
        let message: String
        switch entry {
        case .test(let test):
            guard !test.workspaceID.isEmpty, !test.item.id.isEmpty else { return nil }
            host = test.hostID
            workspace = test.workspaceID
            message = "Test answer saved in the workspace"
        case .chief(let chief):
            guard !chief.item.itemID.isEmpty else { return nil }
            host = chief.hostID
            workspace = chief.item.workspaceID
            message = "Answer sent to Chief"
        case .agent, .todo: return nil
        }
        guard let source = receiptSource(host, workspace, model) else { return nil }
        let token = visit ?? UUID()
        visit = token
        return { [weak self, weak model] in
            guard let self, let model, self.visit == token,
                  self.receiptSource(host, workspace, model) == source else { return }
            self.showReceipt(model, message)
        }
    }

    private struct Recipient: Equatable {
        let machine: LiveMachineTarget
        let generation: Int
        let epoch: UInt32
        let created: UInt64?
        let project: String?
    }

    private func receiptSource(_ host: String, _ workspace: String, _ model: DashboardModel) -> Recipient? {
        guard model.page == .needsYou, let view = view(model), let window = view.window, receiptWindow(window),
              !view.visibleRect.isEmpty, !PageCover.isCovered(view), let app = model.registeredApp(),
              model.owner?.chat === app.chat, let machine = LiveMachineTarget.resolve(host, in: app),
              !machine.welcome.isEmpty, let generation = app.dashboardGeneration(host),
              let record = app.hosts[host], let epoch = record.state.epoch else { return nil }
        var target: BNWorkspace?
        if !workspace.isEmpty {
            let matches = record.work.workspaces.filter { $0.workspaceID == workspace }
            guard matches.count == 1, let space = matches.first, space.workspaceID.utf8.elementsEqual(workspace.utf8),
                  space.createdMs > 0, space.archivedMs == 0, space.moveID.isEmpty, space.movedMs == 0,
                  space.movedToHostID.isEmpty, !space.projectID.isEmpty else { return nil }
            target = space
        }
        return Recipient(machine: machine, generation: generation, epoch: epoch,
                         created: target?.createdMs, project: target?.projectID)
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
        guard let view = view(model), let window = view.window, !view.visibleRect.isEmpty, !PageCover.isCovered(view) else { return clear() }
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
        previous = foreground(window) ? current : [:]
        replies = replies.filter { key, reply in
            guard let row = current[key], row.source == reply.source, row.sequence >= reply.sequence else { return false }
            if let selection = reply.selection, AgentsLink.of(model).accessVisit != selection { return false }
            guard let accepted = reply.accepted else { return true }
            if accepted { sent += 1 } else { failed += 1 }
            return false
        }
        if sent > 0, receiptWindow(window) {
            showReceipt(model, sent == 1 ? "Answer sent to the chat" : "\(sent) answers sent to chats")
        }
        guard foreground(window) else { return }
        var words: [String] = []
        if waiting > 0 { words.append(waiting == 1 ? "One agent needs you." : "\(waiting) agents need you.") }
        if finished > 0 { words.append(finished == 1 ? "One agent finished." : "\(finished) agents finished.") }
        if sent > 0 { words.append(sent == 1 ? "Answer sent." : "\(sent) answers sent.") }
        if failed > 0 { words.append(failed == 1 ? "Answer not confirmed. Check the chat." : "\(failed) answers not confirmed. Check the chats.") }
        if !words.isEmpty { announce(words.joined(separator: " "), view) }
    }
}
