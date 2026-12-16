import BastionKit
import Foundation
import OSLog

/// A link to the first pending card in a chat. No command, title, input
/// or other transcript content is retained by the Feed.
struct FeedWait: Equatable {
    let target: DashboardAgentTarget
    let word: String
    let since: UInt64
    private let visit: UUID
    private let sequence: UInt64
    private let itemID: String
    private let turnID: String
    private let proof: String

    static func pending(in held: ChatState) -> (first: ChatApproval, entry: ChatEntry, item: BNItem)? {
        guard let first = held.approvals.first, !first.id.isEmpty, !first.itemID.isEmpty,
              first.id.utf8.elementsEqual(first.request.requestID.utf8),
              held.approvals.count(where: { $0.id == first.id || $0.itemID == first.itemID }) == 1 else { return nil }

        // A malformed item can claim both its own ID and a different entry's.
        var found: ChatEntry?
        for entry in held.entries {
            if case .item(let item) = entry.body, item.itemID == first.itemID, entry.id != first.itemID { return nil }
            if entry.id == first.itemID {
                guard found == nil else { return nil }
                found = entry
            } else if let found {
                if !entry.turnID.isEmpty && entry.turnID != found.turnID { return nil }
                switch entry.body {
                case .turn, .start: return nil
                case .checkpoint(let point) where point.restored: return nil
                case .item(let item) where item.kind == .userMessage: return nil
                default: break
                }
            }
        }
        guard let entry = found, !entry.turnID.isEmpty, !entry.isStreaming,
              entry.id.utf8.elementsEqual(first.itemID.utf8),
              case .item(let item) = entry.body, item.itemID.utf8.elementsEqual(first.itemID.utf8),
              item.kind == .toolCall, !item.redacted,
              item.status == .awaitingApproval || item.status == .pending || item.status == .running else { return nil }
        return (first, entry, item)
    }

    init?(target: DashboardAgentTarget, held: ChatState, record: BNChat, visit: UUID, now: Date) {
        guard target.matches(record), target.matches(held.chat), record.state != .limitWait,
              held.lastSeq > 0, held.lastSeq >= record.lastSeq, held.lastSeq >= held.chat.lastSeq,
              held.sessionState == .requiresAction || held.sessionState == .running,
              let (first, entry, item) = Self.pending(in: held) else { return nil }
        word = switch item.toolKind {
        case .read: "Read a file"
        case .edit: "Edit a file"
        case .execute: "Run a command"
        case .search: "Search files"
        case .fetch: "Fetch a page"
        case .question: "Answer a question"
        case .planExit: "Review a plan"
        case .agent: "Run a sub-agent"
        case .mcp: "Use an MCP tool"
        default: "Review a tool request"
        }
        do {
            // Changing the payload under an otherwise identical request ID invalidates a click.
            proof = KeyProofs.fingerprint(try first.request.serializedData())
        } catch {
            Logger(subsystem: "bastion", category: "feed").error("Could not verify an approval: \(String(reflecting: type(of: error)))")
            return nil
        }
        self.visit = visit
        self.target = target
        sequence = held.lastSeq
        itemID = entry.id
        turnID = entry.turnID
        since = entry.tsMs >= DashboardState.knownFrom && entry.tsMs <= WorkspaceStages.ms(now) ? entry.tsMs : 0
    }

    func age(now: Date, calendar: Calendar = .current) -> String {
        let start = Date(timeIntervalSince1970: Double(since) / 1000)
        guard since != 0, start <= now else { return "Waits on you" }
        let date: Date.FormatStyle.DateStyle = calendar.isDate(start, inSameDayAs: now) ? .omitted : .abbreviated
        let text = start.formatted(Date.FormatStyle(date: date, time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
        return "Waits on you since \(text) · \(NeedsYouWords.span(now.timeIntervalSince(start)))"
    }
}

extension WorkspaceFeed {
    @MainActor mutating func readWaits(hosts: [WorkHost], chat: ChatController, visit: UUID, now: Date) {
        let pending = waiting.indices.filter { waiting[$0].agent?.status == .needsYou }
        guard !pending.isEmpty else { return }
        let samples = Set(pending.compactMap { waiting[$0].chatID }.filter { chat.sampleState($0) != nil })
        let work = DashboardAgentTarget.targets(hosts, chat: chat, fixture: !samples.isEmpty)
        let current = DashboardAgentTarget.targets(chat.hosts(), chat: chat, fixture: !samples.isEmpty)
        for index in pending {
            guard let agent = waiting[index].agent, let target = work[agent.id], current[agent.id] == target,
                  target.shown == AgentsLink.shown(agent), target.project == agent.project?.id,
                  target.connection != nil || samples.contains(agent.id),
                  !chat.isBehind(ofChat: agent.id, onHost: agent.hostID), chat.movedReason(of: target.shown) == nil,
                  let record = chat.record(of: target.shown),
                  let held = chat.heldState(ofChat: agent.id, onHost: agent.hostID),
                  let ask = FeedWait(target: target, held: held, record: record, visit: visit, now: now)
            else { continue }
            waiting[index].request = ask
            waiting[index].ms = ask.since
            waiting[index].detail = ask.word
        }
    }
}
