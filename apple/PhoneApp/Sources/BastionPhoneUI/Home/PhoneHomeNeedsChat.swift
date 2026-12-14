import BastionKit
import SwiftUI

/// Waiting work takes precedence over recorded outcomes and older hosts’ session evidence.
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
    var ref: PhoneChatRef { PhoneChatRef(recordID: row.recordID, chatID: chatID) }
    var title: String { row.chats.first { $0.id == chatID }?.title ?? "" }
    var available: Bool { source.connectionID != nil && source.hostID?.isEmpty == false }
    var detail: String { available ? status.label : "Last known · \(status.label)" }
    var context: String { [project, source.machine].filter { !$0.isEmpty }.joined(separator: " · ") }

    @MainActor static func live(_ rows: [PhoneDrawerRow], model: PhoneModel, allWaiting: Bool = false) -> [Self] {
        cards(rows, hosts: model.hosts, sources: PhoneDrawerGroups.live(model), failed: model.dashboardFailures, preview: true,
              allWaiting: allWaiting)
    }

    @MainActor func current(_ model: PhoneModel, allWaiting: Bool = false) -> Bool {
        guard available, let host = row.currentHost(source, in: model) else { return false }
        let current = Self.cards([row], hosts: [host], sources: [source], failed: model.dashboardFailures, preview: true, allWaiting: allWaiting)
        return current.contains(self)
    }

    private static func status(_ chat: BNChat, outcome: BNChatTurnOutcome?, failure: PhoneWorkspaceRead?) -> Status? {
        if chat.pendingApprovals > 0 { return .approval(chat.pendingApprovals) }
        switch chat.state {
        case .requiresAction: return .answer
        case .limitWait where chat.continuesAtMs == 0: return .limit
        case .idle, .exited:
            if chat.hasLastTurn { return outcome?.status == .failed ? .failed : nil }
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
        failed: [PhoneChatRef: PhoneWorkspaceRead], preview: Bool = false, allWaiting: Bool = false
    ) -> [Self] {
        let byRecord = Dictionary(grouping: rows, by: \.recordID)
        var cards: [PhoneChatRef: Self] = [:]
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
                    let outcome = host.displayTurn(chat, in: space)
                    guard let status = status(chat, outcome: outcome, failure: failed[ref]) else { continue }
                    if status == .failed && chat.hasLastTurn {
                        guard chat.failureFlag(for: outcome, in: space) != true,
                              source.current, source.connectionID != nil, row.fromSyncedHost,
                              row.chats.contains(where: {
                                  $0.id.utf8.elementsEqual(chat.chatID.utf8) && $0.createdMs == chat.createdMs
                                      && $0.outcome == outcome && $0.failureSetAside != true
                              }) else { continue }
                    }
                    let card = Self(row: row, source: source, project: project.name, chatID: chat.chatID,
                                    status: status, chat: PhoneWorkspaceRead(chat), activeMs: chat.activeMs)
                    cards[ref] = card
                }
            }
        }
        let ordered = cards.values.sorted { $0.before($1) }
        return allWaiting ? ordered : shortlist(ordered, preview: preview)
    }

    static func shortlist(_ ordered: [Self], preview: Bool) -> [Self] {
        // The dashboard answers two chats, even when both belong to one workspace.
        // Failures keep their single route per workspace below the waiting chats.
        var represented = Set<PhoneGitKey>()
        var waiting = 0
        return ordered.filter { card in
            let first = represented.insert(card.id).inserted
            guard preview && card.status != .failed else { return first }
            waiting += 1
            return waiting <= 2
        }
    }
}

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

struct PhoneHomeNeedsChats: View {
    let cards: [PhoneHomeNeedsChat]
    var asks: [PhoneChatRef: NeedsYouAsk] = [:]
    var source: LocalNotifier?
    var report: @MainActor (String) -> Void = { _ in }
    /// The narrow rail shows every wait, but only Home's preview can load inline actions.
    var railActions: Set<PhoneChatRef>?
    var railChoice: (@MainActor (PhoneHomeNeedsChat) -> PhoneUsageWaitChoice?)?
    var presentChoice: (@MainActor (PhoneUsageWaitChoice) -> Void)?
    let open: @MainActor (PhoneHomeNeedsChat) -> Bool

    @State private var unavailable = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(spacing: H.gap) {
            ForEach(cards, id: \.ref) { card in
                VStack(alignment: .leading, spacing: H.gap) {
                    Button { openChat(card) } label: { label(card) }
                        .buttonStyle(PhonePlainStyle())
                        .disabled(!card.available)
                        .accessibilityLabel(Text(verbatim: [card.row.workspace.name, card.title, card.detail, card.context]
                            .filter { !$0.isEmpty }.joined(separator: ", ")))
                        .accessibilityHint(card.available ? "Opens this chat" : "Wait for the Mac to reconnect")
                        .accessibilityIdentifier("\(railActions == nil ? "home" : "rail").waiting.\(card.row.id).\(card.chatID)")
                    if let source, let ask = asks[card.ref], railActions?.contains(card.ref) != false, card.current(source.model) {
                        NeedsYouChatActions(ask: ask, source: source, open: { openChat(card) }, report: report)
                    } else if railActions != nil, let ask = asks[card.ref] {
                        let reason = ask.stoppedAtLimit.map {
                            NeedsYouLimitCard.explanation($0, now: source?.model.hostNow(of: ask.recordID) ?? Date())
                        } ?? ask.line
                        Text(verbatim: reason)
                            .phoneFont(H.detailSize)
                            .foregroundStyle(C.soft)
                            .fixedSize(horizontal: false, vertical: true)
                        if let railChoice, let presentChoice, let pick = railChoice(card) {
                            Button("Choose another account") {
                                guard let current = railChoice(card), current.link == pick.link,
                                      current.target == pick.target, current.selected == pick.selected else { return }
                                presentChoice(current)
                            }
                            .phoneFont(H.rowSize, .semibold)
                            .foregroundStyle(C.accent)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: PhoneTheme.Metric.tap)
                            .accessibilityLabel(Text(verbatim: "Choose another account for " + pick.context))
                            .accessibilityIdentifier("rail.wait.choose")
                        }
                    }
                }
                .padding(H.gap)
                .background(RoundedRectangle(cornerRadius: H.cardRadius).fill(C.surface))
                .overlay(RoundedRectangle(cornerRadius: H.cardRadius).stroke(C.line))
            }
        }
        .padding(.top, H.gap)
        .alert("This chat is no longer available or its status changed.", isPresented: $unavailable) {
            Button("OK", role: .cancel) {}
        }
    }

    private func openChat(_ card: PhoneHomeNeedsChat) {
        if !card.available || !open(card) { unavailable = true }
    }

    private func label(_ card: PhoneHomeNeedsChat) -> some View {
        let color = card.status == .failed ? C.del : C.orange
        return HStack(spacing: H.gap) {
            if railActions == nil {
                Image(systemName: card.status.symbol)
                    .phoneFont(H.talkIcon, .medium)
                    .foregroundStyle(color)
                    .frame(width: H.needsSize, height: H.needsSize)
                    .background(RoundedRectangle(cornerRadius: PhoneTheme.Metric.cardRadius).fill(color.opacity(0.12)))
            }
            VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
                Text(verbatim: card.row.workspace.name).phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                Text(verbatim: card.detail).phoneFont(H.detailSize, .medium).foregroundStyle(color)
                if !card.title.isEmpty && card.title != card.row.workspace.name {
                    Text(verbatim: card.title).phoneFont(H.detailSize).foregroundStyle(C.body)
                }
                Text(verbatim: card.context).phoneFont(H.detailSize).foregroundStyle(C.soft)
            }
            .lineLimit(size.isAccessibilitySize || railActions != nil || asks[card.ref] != nil ? nil : 2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if card.available {
                Image(systemName: "chevron.right").phoneFont(H.detailSize, .semibold).foregroundStyle(C.faint)
            }
        }
        .frame(minHeight: PhoneTheme.Metric.tap)
        .contentShape(Rectangle())
    }
}
