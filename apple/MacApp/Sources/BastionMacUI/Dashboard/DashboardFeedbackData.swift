import Foundation
import BastionKit

// Card A1002. What the Dashboard's Feedback page knows (CONTRACTS-10.md 7.2):
// the feedback that the agents sent with `send_feedback`, from every
// connected host (`list_feedback`), newest first, read when the page comes
// forward and on Refresh. A filter by kind and one by state (New first)
// narrow it; then the reports of the same kind and title are one row with
// their count. Accept and Drop move every report of the row drawn
// (`update_feedback`, one for each, to its host).
//
// What the "Needs you" page learned holds here (cards A959 to A959h):
// - Rows and reports are keyed by their host and ID, never by their place.
// - An action is bound to the reports as they were drawn. Each send is
//   tagged: the answer of an older send of a report is dropped, and so is a
//   list answer of an older read.
// - Its button says "Sending…" until the host answers, and a report changes
//   state only with the host's answer (the feedback it gives back).
// - A failed answer is shown on its row, and the report keeps its state:
//   never shown as done.
// - Once the row drawn leaves the list (it left the state shown), the next
//   one comes in front; its buttons wait a moment before they take a click,
//   so the second click of a double click lands on nothing.

/// One report of an agent, with its host.
struct DashboardFeedbackReport: Equatable, Identifiable {
    let id: DashboardRowKey
    let feedback: BNFeedback
}

/// The reports of one kind and one title, newest first: one row of the list.
struct DashboardFeedbackGroup: Equatable, Identifiable {
    struct Key: Hashable {
        let kind: BNFeedbackKind
        let title: String
    }

    let id: Key
    /// Never empty: a group has a report.
    let reports: [DashboardFeedbackReport]

    var count: Int { reports.count }
    var newestMs: Int64 { reports.first?.feedback.createdMs ?? 0 }
    var title: String {
        let title = PairSheetModel.shown(id.title)
        return title.isEmpty ? "Untitled feedback" : title
    }

    /// True when each of its reports is in `state`.
    func all(_ state: BNFeedbackState) -> Bool { reports.allSatisfy { $0.feedback.state == state } }
}

/// The filter by kind: the contract's four.
enum DashboardFeedbackKindFilter: CaseIterable, Sendable {
    case all, missingTool, badDesign, error

    var label: String {
        switch self {
        case .all: "All"
        case .missingTool: "Missing tool"
        case .badDesign: "Bad design"
        case .error: "Error"
        }
    }

    func matches(_ kind: BNFeedbackKind) -> Bool {
        switch self {
        case .all: true
        case .missingTool: kind == .missingTool
        case .badDesign: kind == .badDesign
        case .error: kind == .error
        }
    }
}

/// The filter by state: New first, as the page opens on it.
enum DashboardFeedbackStateFilter: CaseIterable, Sendable {
    case new, accepted, dropped, all

    var label: String {
        switch self {
        case .new: "New"
        case .accepted: "Accepted"
        case .dropped: "Dropped"
        case .all: "All"
        }
    }

    func matches(_ state: BNFeedbackState) -> Bool {
        switch self {
        case .new: state == .new
        case .accepted: state == .accepted
        case .dropped: state == .dropped
        case .all: true
        }
    }
}

/// The page's words.
enum DashboardFeedbackWords {
    static func kind(_ kind: BNFeedbackKind) -> String {
        switch kind {
        case .missingTool: "Missing tool"
        case .badDesign: "Bad design"
        case .error: "Error"
        default: "Feedback"
        }
    }

    /// The SF Symbol of a kind.
    static func glyph(_ kind: BNFeedbackKind) -> String {
        switch kind {
        case .missingTool: "wrench.adjustable"
        case .badDesign: "hand.raised"
        case .error: "exclamationmark.triangle"
        default: "bubble.left"
        }
    }

    static func state(_ state: BNFeedbackState) -> String {
        switch state {
        case .accepted: "Accepted"
        case .dropped: "Dropped"
        default: "New"
        }
    }

    /// "2 new, 1 accepted": the states of a row whose reports differ.
    static func states(_ group: DashboardFeedbackGroup) -> String {
        let order: [BNFeedbackState] = [.new, .accepted, .dropped]
        return order.compactMap { state -> String? in
            let n = group.reports.filter { Self.state($0.feedback.state) == Self.state(state) }.count
            return n == 0 ? nil : "\(n) \(Self.state(state).lowercased())"
        }
        .joined(separator: ", ")
    }

    /// What the buttons do, in a few words.
    static let acceptHelp = "Take it: it becomes a to-do or a card."
    static let dropHelp = "Set it aside: nothing comes of it."
}

/// The Feedback page's data, its filters and its actions, kept with the Dashboard's model while it lives.
@MainActor
final class DashboardFeedback: ObservableObject {
    /// A report whose change is on its way to its host.
    struct Sending: Equatable {
        let tag: Int
        let state: BNFeedbackState
    }

    @Published private(set) var lists = DashboardHostLists<BNFeedback>()
    @Published var kind = DashboardFeedbackKindFilter.all
    @Published var state = DashboardFeedbackStateFilter.new
    /// The row the owner picked, or the one that came in front after a row left; nil: the first.
    @Published private(set) var picked: DashboardFeedbackGroup.Key?
    /// The row that came in front by itself, as the one before it left the list: its buttons wait `armDelay`. A row the
    /// owner clicks takes a click at once.
    @Published private(set) var advanced: DashboardFeedbackGroup.Key?
    /// The changes on their way, by report.
    @Published private(set) var sending: [DashboardRowKey: Sending] = [:]
    /// Why a report's last change was not made, by report.
    @Published private(set) var failures: [DashboardRowKey: String] = [:]
    private var nextTag = 0

    private weak var dashboard: DashboardModel?
    private static let kept = NSMapTable<DashboardModel, DashboardFeedback>.weakToStrongObjects()

    /// A row that comes in front by itself takes a click only after this long: the "Needs you" cards' delay.
    static let armDelay = NeedsYouModel.armDelay

    /// The feedback of the page of `dashboard`, made once.
    static func of(_ dashboard: DashboardModel) -> DashboardFeedback {
        if let feedback = kept.object(forKey: dashboard) { return feedback }
        let feedback = DashboardFeedback(dashboard: dashboard)
        kept.setObject(feedback, forKey: dashboard)
        return feedback
    }

    private init(dashboard: DashboardModel) {
        self.dashboard = dashboard
    }

    var commands: DashboardCommands? { dashboard.flatMap(DashboardCommands.of) }

    /// Every report, keyed by its host and ID.
    var reports: [DashboardFeedbackReport] {
        lists.all.map { DashboardFeedbackReport(id: DashboardRowKey(hostID: $0.hostID, id: $0.item.feedbackID), feedback: $0.item) }
    }

    /// The rows the filters keep.
    var groups: [DashboardFeedbackGroup] { Self.groups(reports, kind: kind, state: state) }

    /// The row in front: the one picked while the list holds it, else the first.
    var front: DashboardFeedbackGroup? {
        let groups = groups
        return groups.first { $0.id == picked } ?? groups.first
    }

    /// The rows of the reports that `kind` and `state` keep: the reports of one kind and one title make one row,
    /// newest first; the rows by their newest report, newest first.
    static func groups(_ reports: [DashboardFeedbackReport], kind: DashboardFeedbackKindFilter, state: DashboardFeedbackStateFilter)
        -> [DashboardFeedbackGroup]
    {
        let kept = reports.filter { kind.matches($0.feedback.kind) && state.matches($0.feedback.state) }
            .sorted { ($0.feedback.createdMs, $0.id.id, $0.id.hostID) > ($1.feedback.createdMs, $1.id.id, $1.id.hostID) }
        var order: [DashboardFeedbackGroup.Key] = []
        var byKey: [DashboardFeedbackGroup.Key: [DashboardFeedbackReport]] = [:]
        for report in kept {
            let key = DashboardFeedbackGroup.Key(kind: report.feedback.kind, title: report.feedback.title)
            if byKey[key] == nil { order.append(key) }
            byKey[key, default: []].append(report)
        }
        return order.compactMap { key in byKey[key].map { DashboardFeedbackGroup(id: key, reports: $0) } }
    }

    /// The rows a filter of kind would show, with the state shown.
    func count(_ kind: DashboardFeedbackKindFilter) -> Int { Self.groups(reports, kind: kind, state: state).count }

    /// The rows a filter of state would show, with the kind shown.
    func count(_ state: DashboardFeedbackStateFilter) -> Int { Self.groups(reports, kind: kind, state: state).count }

    // MARK: Reading

    /// Reads the feedback of every connected host again. A visit does nothing while a read is on its way; Refresh
    /// (`again`) starts a new one, and the answers of the one before are dropped.
    func refresh(again: Bool = false) {
        guard let commands else { return }
        if lists.isLoading && !again { return }
        let hosts = commands.hosts().map(\.chip)
        let (number, ask) = lists.start(hosts: hosts, ready: Set(hosts.map(\.id).filter { commands.isReady($0) }))
        for hostID in ask {
            commands.send(hostID, .listFeedback(BNListFeedback())) { [weak self] answer in
                guard let self else { return }
                let feedback = answer.flatMap { result -> Result<[BNFeedback], DashboardCommandFailure> in
                    if case .feedbackList(let list) = result { return .success(list.feedback) }
                    return .failure(.unexpected)
                }
                // A change on its way still lands: its answer gives the state the host keeps.
                _ = self.lists.take(hostID, read: number, feedback)
            }
        }
    }

    /// The owner clicks a row: it comes in front, and its buttons take a click at once.
    func pick(_ key: DashboardFeedbackGroup.Key) {
        picked = key
        advanced = nil
    }

    /// The row that came in front by itself waited its moment: drawn again, it takes a click at once.
    func settled(_ key: DashboardFeedbackGroup.Key) {
        if advanced == key { advanced = nil }
    }

    /// A filter changed: the row in front stays while the list holds it, else the first comes.
    func filtered() {
        if let picked, !groups.contains(where: { $0.id == picked }) { self.picked = nil }
        advanced = nil
    }

    // MARK: Accept and Drop

    /// True while a change of one of `group`'s reports is on its way.
    func isSending(_ group: DashboardFeedbackGroup) -> Bool { group.reports.contains { sending[$0.id] != nil } }

    /// The state a change of `group` is on its way to, if one is.
    func sendingState(_ group: DashboardFeedbackGroup) -> BNFeedbackState? { group.reports.lazy.compactMap { self.sending[$0.id]?.state }.first }

    /// Why changes of `group`'s reports were not made: "Not saved: …", with how many when not all.
    func failure(_ group: DashboardFeedbackGroup) -> String? {
        let failed = group.reports.compactMap { failures[$0.id] }
        guard let first = failed.first else { return nil }
        let text = PairSheetModel.shown(first)
        if group.count == 1 { return "Not saved: \(text)" }
        return "\(failed.count) of \(group.count) not saved: \(text)"
    }

    /// Accept or Drop on `drawn`, the row as it was drawn: one `update_feedback` for each of its reports not in
    /// `target` yet, to its host. A report keeps its state until its host answers with it. False: nothing to send.
    @discardableResult
    func perform(_ target: BNFeedbackState, on drawn: DashboardFeedbackGroup) -> Bool {
        guard target == .accepted || target == .dropped, let commands else { return false }
        let reports = drawn.reports.filter { $0.feedback.state != target && sending[$0.id] == nil }
        guard !reports.isEmpty, !isSending(drawn) else { return false }
        // The row stays in front while its answers come; once it leaves, the one after it comes.
        let shown = groups
        let place = shown.firstIndex { $0.id == drawn.id }
        let after = place.flatMap { index in shown.indices.contains(index + 1) ? shown[index + 1].id : (index > 0 ? shown[index - 1].id : nil) }
        picked = drawn.id
        let row = Set(drawn.reports.map(\.id))
        for report in reports {
            nextTag += 1
            let tag = nextTag
            sending[report.id] = Sending(tag: tag, state: target)
            failures[report.id] = nil
            var update = BNUpdateFeedback()
            update.feedbackID = report.id.id
            update.state = target
            commands.send(report.id.hostID, .updateFeedback(update)) { [weak self] answer in
                self?.answered(report.id, tag: tag, answer, row: (drawn.id, row), after: after)
            }
        }
        return true
    }

    /// The host answered the change `tag` of `key`: the feedback it gives back takes its place, or the failure shows.
    /// The answer of an older change is dropped. Once the row drawn (its key and its reports) has no change on its way
    /// and left the list while in front, `after` comes in front (or the first).
    private func answered(
        _ key: DashboardRowKey, tag: Int, _ answer: DashboardCommands.Answer, row: (id: DashboardFeedbackGroup.Key, reports: Set<DashboardRowKey>),
        after: DashboardFeedbackGroup.Key?
    ) {
        guard sending[key]?.tag == tag else { return }
        sending[key] = nil
        switch answer {
        case .success(.feedback(let feedback)) where feedback.feedbackID == key.id:
            lists.replace(onHost: key.hostID, matching: { $0.feedbackID == key.id }, with: feedback)
        case .success:
            failures[key] = DashboardCommandFailure.unexpected.text
        case .failure(let failure):
            failures[key] = failure.text
        }
        let groups = groups
        guard picked == row.id, !row.reports.contains(where: { sending[$0] != nil }), !groups.contains(where: { $0.id == row.id }) else { return }
        picked = after.flatMap { next in groups.contains { $0.id == next } ? next : nil }
        advanced = front?.id
    }

    // MARK: The chat

    /// The chat of a report, as the Dashboard knows it: nil when the chat is gone, or its workspace is archived or
    /// moved away (the chat cannot be shown).
    func chat(of report: DashboardFeedbackReport) -> DashboardAgent? {
        guard let dashboard, !report.feedback.chatID.isEmpty else { return nil }
        let agents = dashboard.state.all.filter { $0.id == report.feedback.chatID }
        return agents.first { $0.hostID == report.id.hostID } ?? agents.first
    }
}
