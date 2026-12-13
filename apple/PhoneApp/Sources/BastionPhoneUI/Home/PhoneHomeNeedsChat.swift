import BastionKit
import SwiftUI

/// The host reports pending work. Only a watched session can confirm a failed turn.
struct PhoneHomeNeedsChat: Equatable, Sendable, Identifiable {
    enum Status: Equatable, Sendable {
        case approval(UInt32), answer, limit, failed

        var label: String {
            switch self {
            case .approval(let count): count == 1 ? "Waiting for approval" : "Waiting for \(count) approvals"
            case .answer: "Waiting for your answer"
            case .limit: "Usage limit reached"
            case .failed: "Last turn failed"
            }
        }

        var symbol: String {
            switch self {
            case .approval: "hand.raised"
            case .answer: "questionmark.bubble"
            case .limit: "clock"
            case .failed: "exclamationmark.circle"
            }
        }
    }

    let row: PhoneDrawerRow
    let source: PhoneDrawerGroups
    let project: String
    let chatID: String
    let status: Status
    private let chat: PhoneWorkspaceRead
    private let activeMs: UInt64

    var id: PhoneGitKey { PhoneGitKey(recordID: row.recordID, workspaceID: row.workspace.id) }
    var available: Bool { source.connectionID != nil && source.hostID?.isEmpty == false }
    var detail: String { available ? status.label : "Last known · \(status.label)" }
    var context: String { [project, source.machine].filter { !$0.isEmpty }.joined(separator: " · ") }

    @MainActor static func live(_ rows: [PhoneDrawerRow], model: PhoneModel) -> [Self] {
        cards(rows, hosts: model.hosts, sources: PhoneDrawerGroups.live(model), failed: model.dashboardFailures)
    }

    @MainActor func current(_ model: PhoneModel) -> Bool {
        guard available, let host = row.currentHost(source, in: model) else { return false }
        let current = Self.cards([row], hosts: [host], sources: [source], failed: model.dashboardFailures)
        return current.first == self
    }

    private static func status(_ chat: BNChat, failure: PhoneWorkspaceRead?) -> Status? {
        if chat.pendingApprovals > 0 { return .approval(chat.pendingApprovals) }
        switch chat.state {
        case .requiresAction: return .answer
        case .limitWait where chat.continuesAtMs == 0: return .limit
        case .idle, .exited:
            guard let failure, failure.workspaceID == chat.workspaceID, failure.createdMs == chat.createdMs,
                failure.lastSeq >= chat.lastSeq, chat.queued == 0, !chat.hasRetry else { return nil }
            return .failed
        default: return nil
        }
    }

    /// Show the oldest wait first, then the most recent failure. The row opens
    /// that specific chat, even if a different tab was last used here.
    private func before(_ other: Self) -> Bool {
        if (status == .failed) != (other.status == .failed) { return status != .failed }
        if activeMs != other.activeMs { return status == .failed ? activeMs > other.activeMs : activeMs < other.activeMs }
        return (row.recordID, chatID) < (other.row.recordID, other.chatID)
    }

    static func cards(
        _ rows: [PhoneDrawerRow], hosts: [PhoneHost], sources: [PhoneDrawerGroups],
        failed: [PhoneChatRef: PhoneWorkspaceRead]
    ) -> [Self] {
        let byRecord = Dictionary(grouping: rows, by: \.recordID)
        var cards: [PhoneGitKey: Self] = [:]
        for host in hosts where !host.id.isEmpty {
            guard hosts.firstIndex(where: { $0.id == host.id }) == hosts.lastIndex(where: { $0.id == host.id }),
                let source = sources.first(where: { $0.recordID == host.id }),
                source.hostID == host.record.firstHostID, source.epoch == host.host.epoch
            else { continue }
            let projects = Dictionary(grouping: host.work.projects, by: \.projectID)
            let spaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            let chats = Dictionary(grouping: host.work.chats, by: \.workspaceID)
            let byID = Dictionary(grouping: host.work.chats, by: \.chatID)
            for row in byRecord[host.id, default: []] {
                let id = row.workspace.id
                guard !id.isEmpty, !row.projectID.isEmpty, spaces[id]?.count == 1,
                    let space = spaces[id]?.first, space.state == .ready, space.projectID == row.projectID,
                    space.createdMs == UInt64(exactly: row.workspace.created), space.label == row.workspace.name,
                    space.branch == row.workspace.branch, !host.work.isChiefWorkspace(id),
                    projects[row.projectID]?.count == 1, let project = projects[row.projectID]?.first, !project.chief
                else { continue }
                for chat in chats[id, default: []] where !chat.chatID.isEmpty && byID[chat.chatID]?.count == 1 {
                    let ref = PhoneChatRef(recordID: host.id, chatID: chat.chatID)
                    guard let status = status(chat, failure: failed[ref]) else { continue }
                    let card = Self(row: row, source: source, project: project.name, chatID: chat.chatID,
                                    status: status, chat: PhoneWorkspaceRead(chat), activeMs: chat.activeMs)
                    if let previous = cards[card.id], !card.before(previous) { continue }
                    cards[card.id] = card
                }
            }
        }
        return cards.values.sorted { $0.before($1) }
    }
}

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

struct PhoneHomeNeedsChats: View {
    let cards: [PhoneHomeNeedsChat]
    let open: @MainActor (PhoneHomeNeedsChat) -> Bool

    @State private var unavailable = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(spacing: H.gap) {
            ForEach(cards) { card in
                Button {
                    if !card.available || !open(card) { unavailable = true }
                } label: {
                    label(card)
                }
                .buttonStyle(PhonePlainStyle())
                .disabled(!card.available)
                .accessibilityLabel(Text(verbatim: [card.row.workspace.name, card.detail, card.context].joined(separator: ", ")))
                .accessibilityHint(card.available ? "Opens this chat" : "Wait for the Mac to reconnect")
                .accessibilityIdentifier("home.waiting.\(card.row.id).\(card.chatID)")
            }
        }
        .padding(.top, H.talkTop)
        .alert("This chat is no longer available or its status changed.", isPresented: $unavailable) {
            Button("OK", role: .cancel) {}
        }
    }

    private func label(_ card: PhoneHomeNeedsChat) -> some View {
        let color = card.status == .failed ? C.del : C.orange
        return HStack(spacing: H.gap) {
            Image(systemName: card.status.symbol)
                .phoneFont(H.talkIcon, .medium)
                .foregroundStyle(color)
                .frame(width: H.needsSize, height: H.needsSize)
                .background(RoundedRectangle(cornerRadius: PhoneTheme.Metric.cardRadius).fill(color.opacity(0.12)))
            VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
                Text(verbatim: card.row.workspace.name).phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                Text(verbatim: card.detail).phoneFont(H.detailSize, .medium).foregroundStyle(color)
                Text(verbatim: card.context).phoneFont(H.detailSize).foregroundStyle(C.soft)
            }
            .lineLimit(size.isAccessibilitySize ? nil : 2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if card.available {
                Image(systemName: "chevron.right").phoneFont(H.detailSize, .semibold).foregroundStyle(C.faint)
            }
        }
        .padding(H.gap)
        .background(RoundedRectangle(cornerRadius: H.cardRadius).fill(C.surface))
        .overlay(RoundedRectangle(cornerRadius: H.cardRadius).stroke(C.line))
        .contentShape(Rectangle())
    }
}
