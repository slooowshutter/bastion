import Foundation
import BastionKit

// Card A959. What the Dashboard's "Needs you" page lists (the web's
// testing-ui/app/dashboard/pages/needs-you.tsx), from the app's own data only:
// each agent that is stopped on the owner, as the rail's dot says it (an
// approval, a question of the engine, a usage limit, a last turn that failed).
// For a chat whose state the app holds (its chat is open in front of a group,
// or a sample of the fixture), the item carries the chat's own rows
// (`ChatRows.make`, as the chat draws them) and so the very buttons of its
// card; for another, what its record says, and "Open the chat". The web's
// group the app has no data for (the defaults that stand) is left out.
//
// Card A959b. Everything is keyed by host, chat and request: a request ID of
// Codex ("<process>:<rpc id>") repeats across chats. A chat's rows are made
// again only when its state changed (`NeedsYouReader`), not at each change of
// the app. The card's words are the chat card's (`ChatBlockViews.shownSummary`).
//
// Card A1712. The page also lists what the engine says waits on the owner
// beyond the agents (CONTRACTS-17.md 10): the test items of every workspace
// and the to-dos (a setup that failed, a machine that needs an update), in
// NeedsYouTestsData.swift. Their cards are drawn and armed by the same rules
// as an approval's (`NeedsYouCard.test`, `.todo`).
//
// Card A3003. And first of all Chief's open items (CONTRACTS-30.md 10.4), in
// NeedsYouChiefData.swift, armed by those rules too (`NeedsYouCard.chief`).

/// The keys of the page: an item is a chat of a host, an action a request (or a notice) of that chat.
enum NeedsYouKey {
    static func item(_ hostID: String, _ chatID: String) -> String { "\(hostID)|\(chatID)" }
    static func request(_ hostID: String, _ chatID: String, _ requestID: String) -> String { "\(hostID)|\(chatID)|\(requestID)" }
    static func notice(_ hostID: String, _ chatID: String, _ rowID: String) -> String { "\(hostID)|\(chatID)|\(rowID)" }
    /// Card A1712. A test item of a workspace: its item and its card are one.
    static func test(_ hostID: String, _ workspaceID: String, _ itemID: String) -> String { "test|\(hostID)|\(workspaceID)|\(itemID)" }
    /// Card A1712. The to-do of a workspace whose setup failed.
    static func setup(_ hostID: String, _ workspaceID: String) -> String { "setup|\(hostID)|\(workspaceID)" }
    /// Card A1712. The to-do of a machine that needs an update.
    static func update(_ hostID: String) -> String { "update|\(hostID)" }
    /// Card A3003. An item of Chief: its line and its card are one. An item ID is unique on its host only.
    static func chief(_ hostID: String, _ itemID: String) -> String { "chief|\(hostID)|\(itemID)" }
}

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

/// Card A959c. A card as it was drawn in front.
enum NeedsYouCard: Equatable, Sendable {
    case approval(ApprovalRow)
    case notice(NoticeRow, [NeedsYouButton])
    /// Card A1712. A test item, with the words it showed.
    case test(NeedsYouTestCard)
    /// Card A1712. A to-do, with the words it showed.
    case todo(NeedsYouToDo)
    /// Card A3003. An item of Chief, as the host gave it.
    case chief(NeedsYouChiefCard)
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
        /// Its last turn failed: the turn's words (`nil`: the app does not know them), and the notice of that turn
        /// that has buttons, with them.
        case failed(message: String?, notice: NoticeRow?, buttons: [NoticeButton])
    }

    let agent: DashboardAgent
    let kind: Kind
    let hostName: String
    /// The project of its workspace; empty when the app does not know it.
    let project: String
    /// The agent's own words before it asked: the text of its turn just before the approval. Empty: none.
    let said: String
    /// Why its card is off: its workspace moves or moved, in the chat's words (A945b). `nil`: on.
    let offReason: String?
    var before: NeedsYouAgentSteps?
    var follow: NeedsYouFollow?

    /// Answer tracking follows the request, but arming starts over for a replacement watch.
    func drawingID(_ key: String) -> String {
        follow.map { "watch:\($0.visit.uuidString):\(key)" } ?? key
    }

    /// Host and chat: a chat ID is unique on its host only.
    var id: String { NeedsYouKey.item(agent.hostID, agent.id) }
    var waits: Bool { agent.status == .needsYou }

    /// The approval the item shows: its first.
    var approval: ApprovalRow? {
        if case .asks(let rows) = kind { return rows.first }
        return nil
    }

    /// The key of an action of this item: its request, or its notice.
    func key(of action: NeedsYouAction) -> String {
        switch action {
        case .approval(let requestID, _): NeedsYouKey.request(agent.hostID, agent.id, requestID)
        case .notice(let rowID, _): NeedsYouKey.notice(agent.hostID, agent.id, rowID)
        }
    }

    /// Card A959c. The key of a card.
    func key(ofCard card: NeedsYouCard) -> String {
        switch card {
        case .approval(let row): NeedsYouKey.request(agent.hostID, agent.id, row.requestID)
        case .notice(let notice, _): NeedsYouKey.notice(agent.hostID, agent.id, notice.id)
        // Card A1712: a test or a to-do is never a card of an agent's item; card A3003: nor an item of Chief.
        case .test(let test): test.key
        case .todo(let todo): todo.id
        case .chief(let item): item.key
        }
    }

    /// The key of what the card in front shows: its approval, or its notice; `nil` for a card with no button.
    var frontKey: String? {
        switch kind {
        case .asks(let rows): rows.first.map { NeedsYouKey.request(agent.hostID, agent.id, $0.requestID) }
        case .failed(_, let notice?, let buttons) where !buttons.isEmpty: NeedsYouKey.notice(agent.hostID, agent.id, notice.id)
        default: nil
        }
    }

    /// Card A959c. What the card in front shows, as drawn: its request with its words, or its notice with its
    /// buttons. A click is armed only for the very card that was in front for the delay.
    @MainActor var frontCard: NeedsYouCard? {
        switch kind {
        case .asks(let rows): rows.first.map(NeedsYouCard.approval)
        case .failed(_, let notice?, _): .notice(notice, buttons)
        default: nil
        }
    }

    /// What the list says of it, in plain words.
    @MainActor var title: String {
        switch kind {
        case .asks(let rows):
            if let sentence = Self.firstSentence(said) { return sentence }
            guard let row = rows.first else { return agent.ask }
            return Self.words(of: row)
        case .waits, .limit:
            return agent.ask
        case .failed(let message, _, _):
            guard let message, !message.isEmpty else { return "The last turn failed" }
            return "The last turn failed: \(message)"
        }
    }

    /// What a request asks, as the chat card shows it: "Run a command: npm test", "Use search".
    @MainActor static func words(of row: ApprovalRow) -> String {
        let summary = ChatBlockViews.shownSummary(row.summary)
        return summary.boxIsCommand ? "\(summary.title): \(firstLine(summary.box))" : summary.title
    }

    /// The buttons of its card, those of the chat's own card in their order.
    @MainActor var buttons: [NeedsYouButton] {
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

    /// True while this item, read now, shows the very card that `drawn` showed (the same request with the same
    /// words, or the same notice), and offers `action` on it, on: a click of a button drawn for `drawn` may send it.
    @MainActor func offers(_ action: NeedsYouAction, as drawn: NeedsYouItem) -> Bool {
        guard id == drawn.id, follow == drawn.follow else { return false }
        switch (kind, drawn.kind, action) {
        case (.asks(let rows), .asks(let shown), .approval(let requestID, _)):
            guard let live = rows.first, live.requestID == requestID, live == shown.first else { return false }
            return Self.buttons(of: live, offReason: offReason).contains { $0.action == action && $0.isOn }
        case (.failed(_, let notice?, _), .failed(_, let shown?, _), .notice(let rowID, _)):
            guard notice.id == rowID, notice == shown else { return false }
            return buttons.contains { $0.action == action && $0.isOn }
        default:
            return false
        }
    }

    /// The buttons of an approval card, as the chat draws them (ChatBlockViews, NestedRunViews):
    /// - a question of the engine: "Allow once", "Always" and "Deny", each where the request offers it;
    /// - a request of part 5: its own buttons (`ApprovalChoices.make`);
    /// - a request of part 3: "Allow" and "Deny".
    /// An "allow" of an input the host cut is off, and of one this page does not draw whole (A959b: it is
    /// answered in the chat); every button is off while the workspace moves or moved.
    @MainActor static func buttons(of row: ApprovalRow, offReason: String?) -> [NeedsYouButton] {
        let id = row.requestID
        let cut = row.summary.inputCut || !drawsWhole(row)
        let on = offReason == nil
        if let question = row.engineQuestion {
            let engine = !question.server.isEmpty
            let words: [(BNApprovalOption, String, NeedsYouButton.Look)] = [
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
                // Card A959d: a choice's label is the agent's words: its hidden characters show, as on the chat's card
                // (card A975: by the chat's own rule, `ChatRows.mark`).
                return NeedsYouButton(
                    id: "\(id).\(button.id)", title: ChatRows.mark(button.title), look: look, isOn: on && (!allow || !cut), action: .approval(requestID: id, button.answer))
            }
        }
        return [
            NeedsYouButton(id: "\(id).allow", title: "Allow", look: .solid, isOn: on && !cut, action: .approval(requestID: id, .decision(.allowOnce))),
            NeedsYouButton(id: "\(id).deny", title: "Deny", look: .plain, isOn: on, action: .approval(requestID: id, .decision(.deny))),
        ]
    }

    /// Card A959b. The most of an input that the page draws: past it, the input is not drawn whole, and its
    /// "allow" is off (the chat's card scrolls through all of it).
    static let wholeLines = 300
    static let wholeCharacters = 30_000

    /// The input as the chat's card shows it, whole: its box (a command, a path, the input as the host gave it)
    /// and its body (what goes into a file), never cut. `nil` past `wholeLines` or `wholeCharacters`.
    @MainActor static func whole(_ row: ApprovalRow) -> [String]? {
        let summary = ChatBlockViews.shownSummary(row.summary)
        let parts = [summary.box] + (summary.body.map { [$0] } ?? [])
        let characters = parts.reduce(0) { $0 + $1.count }
        let lines = parts.reduce(0) { $0 + $1.split(separator: "\n", omittingEmptySubsequences: false).count }
        return characters <= wholeCharacters && lines <= wholeLines ? parts : nil
    }

    /// True when the page draws the input of `row` whole and as it is.
    @MainActor static func drawsWhole(_ row: ApprovalRow) -> Bool { whole(row) != nil }

    /// The chat card's notes on what it shows, and the page's own when it does not draw the input whole.
    @MainActor static func notes(of approval: ApprovalRow) -> [String] {
        // Card A959d: of the words as the chat's card shows them.
        var notes = ChatBlockViews.notes(of: ChatBlockViews.shownSummary(approval.summary))
        if !NeedsYouItem.drawsWhole(approval) { notes.append(Self.tooLong) }
        return notes
    }


    /// Card A959b. Why an input's "allow" is off on this page.
    static let tooLong = "Too long to show here whole. Answer it in the chat."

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

/// Card A959b. The rows of each chat whose state the app holds, made again only when that state changed: the
/// list is read at each change of the app, and a chat's markdown is not parsed again for nothing.
@MainActor
final class NeedsYouReader {
    let watches = NeedsYouWatches()

    /// What tells that a chat's state changed: its newest event, its rows, its approvals.
    struct Signature: Equatable {
        let chatID: String
        let workspaceID: String
        let createdMs: UInt64
        let agent: String
        let lastSeq: UInt64
        let entries: Int
        let last: String?
        let streaming: Bool
        let approvals: [ChatApproval]
        let turnFailed: Bool
        let session: BNSessionState
        let hasQueueOrStart: Bool

        init(_ state: ChatState) {
            chatID = state.chat.chatID
            workspaceID = state.chat.workspaceID
            createdMs = state.chat.createdMs
            agent = state.chat.agent
            lastSeq = state.lastSeq
            entries = state.entries.count
            last = state.entries.last?.id
            streaming = state.entries.last?.isStreaming ?? false
            approvals = state.approvals
            session = state.sessionState
            hasQueueOrStart = !state.queue.isEmpty || state.startSteps != nil
            turnFailed = state.entries.last.map { if case .turn(let turn) = $0.body { turn.status == .failed } else { false } } ?? false
        }
    }

    /// The rows of a chat, and the turn of each of its notices.
    struct Read {
        let rows: [ChatRow]
        let turnOf: [String: String]
        let steps: [ChatBeforeStep]
    }

    private var known: [String: (signature: Signature, read: Read)] = [:]
    /// How many times rows were made: a test reads it.
    private(set) var made = 0

    func read(_ state: ChatState, key: String, timeZone: TimeZone, locale: Locale) -> Read {
        let signature = Signature(state)
        if let cached = known[key], cached.signature == signature { return cached.read }
        made += 1
        let rows = ChatRows.make(state, timeZone: timeZone, locale: locale)
        let steps: [ChatBeforeStep]
        if case .approval(let ask)? = rows.first(where: { if case .approval = $0 { true } else { false } }) {
            steps = ChatBeforeStep.beforeApproval(ask, in: state, rows: rows)
        } else {
            steps = ChatBeforeStep.beforeFailure(in: state, rows: rows)
        }
        let read = Read(rows: rows, turnOf: Dictionary(state.entries.map { ($0.id, $0.turnID) }, uniquingKeysWith: { first, _ in first }), steps: steps)
        known[key] = (signature, read)
        return read
    }

    /// Forgets the chats that do not wait any more.
    func keep(_ keys: Set<String>) {
        known = known.filter { keys.contains($0.key) }
    }
}

extension NeedsYouItem {
    /// Each agent of `state` that is stopped on the owner, in the web's order: the ones that ask first, then the
    /// ones that failed, each the longest wait first. `chat` gives the chat's state where it holds it.
    @MainActor
    static func items(of state: DashboardState, chat: ChatController?, hosts: [WorkHost], reader: NeedsYouReader = NeedsYouReader()) -> [NeedsYouItem] {
        let items = state.needsYou.map { item($0, chat: chat, hosts: hosts, reader: reader) }
        reader.watches.finishRead()
        reader.keep(Set(items.filter { $0.agent.lastTurn?.unopened != true }.map(\.id)))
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

    /// The state of a chat that the app holds for this host: a sample of the fixture, or the chat's pane, when that
    /// pane is of this very chat of this host (`ChatController.state(in:)` finds a chat by its ID alone).
    @MainActor
    static func heldState(_ shown: ShownChat, in chat: ChatController) -> ChatState? {
        if let sample = chat.sampleState(shown.chatID), !sample.chat.chatID.isEmpty { return sample }
        guard let slot = chat.slots[shown.chatID], slot.chat == shown, let state = slot.model?.state, !state.chat.chatID.isEmpty else { return nil }
        return state
    }

    @MainActor
    private static func item(_ agent: DashboardAgent, chat: ChatController?, hosts: [WorkHost], reader: NeedsYouReader) -> NeedsYouItem {
        let host = hosts.first { $0.chip.id == agent.hostID }
        let shown = ShownChat(hostID: agent.hostID, workspaceID: agent.workspaceID, chatID: agent.id)
        let workspace = host?.work.workspaces.first { $0.workspaceID == agent.workspaceID }
        let project = host?.work.projects.first { $0.projectID == workspace?.projectID }?.name ?? ""
        let hostName = host?.chip.name ?? ""
        let offReason = chat?.movedReason(of: shown)
        if agent.status == .failed, agent.lastTurn?.unopened == true {
            // A summary cannot authorize a notice, or supply steps from an older watch.
            return NeedsYouItem(agent: agent, kind: .failed(message: nil, notice: nil, buttons: []),
                                hostName: hostName, project: project, said: "", offReason: offReason)
        }
        let record = chat?.record(of: shown)
        let held = chat.flatMap { heldState(shown, in: $0) }
        let read = held.map { reader.read($0, key: NeedsYouKey.item(agent.hostID, agent.id), timeZone: chat?.timeZone ?? .current, locale: chat?.locale ?? .current) }
        let rows = read?.rows ?? []
        func make(_ kind: Kind, said: String = "") -> NeedsYouItem {
            var item = NeedsYouItem(agent: agent, kind: kind, hostName: hostName, project: project, said: said, offReason: offReason)
            if let read, !read.steps.isEmpty, let chat, let held, let record, let host {
                item.before = NeedsYouAgentSteps(item: item, read: read, held: held, record: record, host: host, hosts: hosts, chat: chat)
            }
            return item
        }
        if agent.status == .failed {
            // The last turn that failed, and its words.
            let failed = rows.reversed().lazy.compactMap { row -> TurnEndRow? in
                if case .turnEnd(let end) = row, end.isError { end } else { nil }
            }.first
            let words = failed?.status ?? ""
            // "Failed: <message>", "Failed", or the agent's message that says "Failed" itself (`TurnEndRow.status`).
            let message = words == "Failed" ? nil : words.hasPrefix("Failed: ") ? String(words.dropFirst("Failed: ".count)) : words
            let turnID = failed.map { String($0.id.dropFirst("turn-".count)) }
            // The newest notice of that turn that shows buttons, with the chat's own: what it offers to do next.
            var notice: NoticeRow?
            var buttons: [NoticeButton] = []
            if let chat, let held, let record, let read, let turnID {
                let context = chat.noticeContext(of: shown, record: record, state: held)
                let kept = chat.keptNotices(of: agent.id)
                for row in rows.reversed() {
                    guard case .notice(let candidate) = row, candidate.nestedRun == nil, !kept.contains(candidate.id), read.turnOf[candidate.id] == turnID
                    else { continue }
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
            if let chat, chat.sampleState(agent.id) == nil, offReason == nil {
                guard let watch = reader.watches.question(agent, in: chat, pane: true) else { return make(.waits) }
                var item = make(.asks([watch.source.row]), said: said(before: first, in: rows))
                item.follow = watch
                return item
            }
            return make(.asks(approvals), said: said(before: first, in: rows))
        }
        if record?.state == .limitWait { return make(.limit) }
        if held == nil, offReason == nil, let chat, let watch = reader.watches.question(agent, in: chat) {
            var item = make(.asks([watch.source.row]))
            item.follow = watch
            return item
        }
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
