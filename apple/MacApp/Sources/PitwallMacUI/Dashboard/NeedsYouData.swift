import Foundation
import PitwallKit

// Card A959. What the Dashboard's "Needs you" page lists (the web's
// testing-ui/app/dashboard/pages/needs-you.tsx), from the app's own data only:
// each agent that is stopped on the owner, as the rail's dot says it (an
// approval, a question of the engine, a usage limit, a last turn that failed).
// For a chat whose state the app holds (its chat is open in front of a group,
// or a sample of the fixture), the item carries the chat's own rows
// (`ChatRows.make`, as the chat draws them) and so the very buttons of its
// card; for another, what its record says, and "Open the chat". The web's
// groups the app has no data for (work to test, tasks for the owner, the
// defaults that stand) are left out.

/// What a button of an item sends: exactly what the button of the chat's own card sends.
enum NeedsYouAction: Equatable, Sendable {
    /// A button of an approval card: `answer_approval` of that request, as the chat's `.answer`, `.decide` and
    /// `.choose` send it.
    case approval(requestID: String, ApprovalAnswer)
    /// A button under a notice of the chat: what the chat runs for it (`ChatController.run`).
    case notice(rowID: String, NoticeButtonAction)
}

/// A button of the item in front, in the order and with the words of the chat's card.
struct NeedsYouButton: Equatable, Identifiable, Sendable {
    enum Look: Equatable, Sendable {
        /// The light pill: the first "allow" of a card, the first button under a notice.
        case solid
        /// A second "allow" ("Always", "Always allow"), and the other buttons under a notice.
        case soft
        /// A plain word: a "deny".
        case plain
    }

    let id: String
    let title: String
    let look: Look
    /// False where the chat's card has it off: an "allow" of an input the host cut, or a button that sends for a
    /// workspace that moves or moved.
    let isOn: Bool
    let action: NeedsYouAction
}

/// One agent stopped on the owner.
struct NeedsYouItem: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Its approvals, in the chat's order: the first is the one the item shows (the one Return answers in the
        /// chat).
        case asks([ApprovalRow])
        /// It waits, and the app holds no state of its chat (the chat is not open): the words of its record.
        case waits
        /// It waits for a usage limit to reset (`LIMIT_WAIT`): the chat's line has its buttons.
        case limit
        /// Its last turn failed: the turn's words (`nil`: the app does not know them), and the newest notice of the
        /// chat that has buttons, with them.
        case failed(message: String?, notice: NoticeRow?, buttons: [NoticeButton])
    }

    /// The chat.
    var id: String { agent.id }
    let agent: DashboardAgent
    let kind: Kind
    let hostName: String
    /// The project of its workspace; empty when the app does not know it.
    let project: String
    /// The agent's own words before it asked: the text of its turn just before the approval. Empty: none.
    let said: String
    /// Why its card is off: its workspace moves or moved, in the chat's words (A945b). `nil`: on.
    let offReason: String?

    var waits: Bool { agent.status == .needsYou }

    /// The approval the item shows: its first.
    var approval: ApprovalRow? {
        if case .asks(let rows) = kind { return rows.first }
        return nil
    }

    /// What the list says of it, in plain words.
    var title: String {
        switch kind {
        case .asks(let rows):
            if let sentence = Self.firstSentence(said) { return sentence }
            guard let summary = rows.first?.summary else { return agent.ask }
            return summary.boxIsCommand ? "\(summary.title): \(Self.firstLine(summary.box))" : summary.title
        case .waits, .limit:
            return agent.ask
        case .failed(let message, _, _):
            guard let message, !message.isEmpty else { return "The last turn failed" }
            return "The last turn failed: \(message)"
        }
    }

    /// The buttons of its card, those of the chat's own card in their order.
    var buttons: [NeedsYouButton] {
        switch kind {
        case .asks(let rows):
            guard let row = rows.first else { return [] }
            return Self.buttons(of: row, offReason: offReason)
        case .failed(_, let notice, let buttons):
            guard let notice else { return [] }
            return buttons.enumerated().map { index, button in
                NeedsYouButton(
                    id: "\(notice.id).\(index)", title: button.title, look: index == 0 ? .solid : .soft,
                    isOn: offReason == nil || !button.action.sendsForTheWorkspace, action: .notice(rowID: notice.id, button.action))
            }
        case .waits, .limit:
            return []
        }
    }

    /// True while the item offers this very action, on: a click of a button shown for it may send it.
    func offers(_ action: NeedsYouAction) -> Bool {
        switch kind {
        case .asks(let rows):
            return rows.contains { row in Self.buttons(of: row, offReason: offReason).contains { $0.action == action && $0.isOn } }
        case .failed:
            return buttons.contains { $0.action == action && $0.isOn }
        case .waits, .limit:
            return false
        }
    }

    /// The buttons of an approval card, as the chat draws them (ChatBlockViews, NestedRunViews):
    /// - a question of the engine: "Allow once", "Always" and "Deny", each where the request offers it;
    /// - a request of part 5: its own buttons (`ApprovalChoices.make`);
    /// - a request of part 3: "Allow" and "Deny".
    /// An "allow" of an input the host cut is off; every button is off while the workspace moves or moved.
    static func buttons(of row: ApprovalRow, offReason: String?) -> [NeedsYouButton] {
        let id = row.requestID
        let cut = row.summary.inputCut
        let on = offReason == nil
        if let question = row.engineQuestion {
            let engine = !question.server.isEmpty
            let words: [(PWApprovalOption, String, NeedsYouButton.Look)] = [
                (.allowOnce, "Allow once", .solid), (.allowAlways, "Always", .soft), (.deny, "Deny", .plain),
            ]
            return words.compactMap { option, title, look in
                // "Always" is for an engine question only (CONTRACTS-4.md 9 rule 3).
                guard question.options.contains(option), option != .allowAlways || engine else { return nil }
                return NeedsYouButton(
                    id: "\(id).\(option)", title: title, look: look, isOn: on && (option == .deny || !cut),
                    action: .approval(requestID: id, .decision(option)))
            }
        }
        if !row.buttons.isEmpty {
            var allowSeen = false
            return row.buttons.map { button in
                let allow = button.style == .allow
                let look: NeedsYouButton.Look = allow ? (allowSeen ? .soft : .solid) : .plain
                if allow { allowSeen = true }
                return NeedsYouButton(
                    id: "\(id).\(button.id)", title: button.title, look: look, isOn: on && (!allow || !cut), action: .approval(requestID: id, button.answer))
            }
        }
        return [
            NeedsYouButton(id: "\(id).allow", title: "Allow", look: .solid, isOn: on && !cut, action: .approval(requestID: id, .decision(.allowOnce))),
            NeedsYouButton(id: "\(id).deny", title: "Deny", look: .plain, isOn: on, action: .approval(requestID: id, .decision(.deny))),
        ]
    }

    /// The first sentence of a text, with its mark; `nil` for an empty text.
    static func firstSentence(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let end = text.firstMatch(of: /[.?!](\s|$)/) { return String(text[..<end.range.lowerBound]) + String(text[end.range].prefix(1)) }
        return text
    }

    static func firstLine(_ text: String) -> String {
        String(text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
    }
}

extension NeedsYouItem {
    /// Each agent of `state` that is stopped on the owner, in the web's order: the ones that ask first, then the
    /// ones that failed, each the longest wait first. `chat` gives the chat's state where it holds it.
    @MainActor
    static func items(of state: DashboardState, chat: ChatController?, hosts: [WorkHost]) -> [NeedsYouItem] {
        let items = state.needsYou.map { agent in item(agent, chat: chat, host: hosts.first { $0.chip.id == agent.hostID }) }
        return items.enumerated().sorted { a, b in
            if a.element.waits != b.element.waits { return a.element.waits }
            switch (a.element.agent.changedMs, b.element.agent.changedMs) {
            case (let x?, let y?) where x != y: return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.offset < b.offset
            }
        }
        .map(\.element)
    }

    @MainActor
    private static func item(_ agent: DashboardAgent, chat: ChatController?, host: WorkHost?) -> NeedsYouItem {
        let shown = ShownChat(hostID: agent.hostID, workspaceID: agent.workspaceID, chatID: agent.id)
        let workspace = host?.work.workspaces.first { $0.workspaceID == agent.workspaceID }
        let project = host?.work.projects.first { $0.projectID == workspace?.projectID }?.name ?? ""
        let hostName = host?.chip.name ?? ""
        let offReason = chat?.movedReason(of: shown)
        let record = chat?.record(of: shown)
        // The chat's state, where the app holds it: of a chat with a pane, or a sample.
        let held = chat.map { $0.state(in: shown) }.flatMap { $0.chat.chatID.isEmpty ? nil : $0 }
        let rows = held.map { ChatRows.make($0, timeZone: chat?.timeZone ?? .current, locale: chat?.locale ?? .current) } ?? []
        func make(_ kind: Kind, said: String = "") -> NeedsYouItem {
            NeedsYouItem(agent: agent, kind: kind, hostName: hostName, project: project, said: said, offReason: offReason)
        }
        if agent.status == .failed {
            let message = rows.reversed().lazy.compactMap { row -> String? in
                guard case .turnEnd(let end) = row, end.isError else { return nil }
                let words = end.status ?? ""
                return words.hasPrefix("Failed: ") ? String(words.dropFirst("Failed: ".count)) : ""
            }.first
            // The newest notice of the chat that shows buttons, with the chat's own: what it offers to do next.
            var notice: NoticeRow?
            var buttons: [NoticeButton] = []
            if let chat, let held, let record {
                let context = chat.noticeContext(of: shown, record: record, state: held)
                let kept = chat.keptNotices(of: agent.id)
                for row in rows.reversed() {
                    guard case .notice(let candidate) = row, candidate.nestedRun == nil, !kept.contains(candidate.id) else { continue }
                    let offered = NoticeActions.buttons(action: candidate.action, subject: candidate.subject, text: candidate.text, context: context)
                    if !offered.isEmpty {
                        notice = candidate
                        buttons = offered
                        break
                    }
                }
            }
            return make(.failed(message: message.flatMap { $0.isEmpty ? nil : $0 }, notice: notice, buttons: buttons))
        }
        let approvals = rows.compactMap { row -> ApprovalRow? in if case .approval(let approval) = row { approval } else { nil } }
        if !approvals.isEmpty, let first = rows.firstIndex(where: { if case .approval = $0 { true } else { false } }) {
            return make(.asks(approvals), said: said(before: first, in: rows))
        }
        if record?.state == .limitWait { return make(.limit) }
        return make(.waits)
    }

    /// The agent's own words just before the row at `index`: its text rows back to the nearest row that is neither
    /// text nor a tool (the prompt, a turn's end), joined.
    static func said(before index: Int, in rows: [ChatRow]) -> String {
        var parts: [String] = []
        var at = index - 1
        var started = false
        while at >= 0 {
            switch rows[at] {
            case .text(let text):
                started = true
                if let words = words(of: text.block) { parts.insert(words, at: 0) }
            case .tools, .reasoning, .approval:
                if started { at = -1 }
            default:
                at = -1
            }
            at -= 1
        }
        return parts.joined(separator: " ")
    }

    private static func words(of block: ChatTextBlock) -> String? {
        let runs: [InlineRun]
        switch block {
        case .paragraph(let inline), .quote(let inline), .heading(_, let inline), .listItem(_, _, let inline): runs = inline
        default: return nil
        }
        let text = runs.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
