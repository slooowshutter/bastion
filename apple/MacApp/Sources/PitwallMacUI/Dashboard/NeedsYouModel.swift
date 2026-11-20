import Foundation
import PitwallKit

// Card A959. What the "Needs you" page keeps of its own: the item in front,
// the items set aside for now ("Later"), the answers it sent, and what it
// cleared ("Done today"). Every change goes through `DashboardModel`, which
// the views observe. An action is bound to the item it was shown for: before
// it sends, the app is read again, and the action goes only if that same
// chat still offers that very button, on; else nothing is sent (a list that
// changed under a click answers nothing else, and a stale reply is dropped).

/// What "Done today" lists: an item answered from this page, by the owner, since the app started.
struct NeedsYouDone: Equatable, Identifiable, Sendable {
    /// The request answered, or the chat and its notice.
    let id: String
    let title: String
    /// "Allowed once", "Denied", the title of a choice.
    let how: String
    let at: Date
}

/// The page's own state. `DashboardModel` holds it and changes it.
@MainActor
final class NeedsYouModel {
    /// An answer sent from here hides its approval at once, for at most this long: the chat drops it once its host
    /// took the answer. One that is still there after it (the answer failed) comes back.
    static let sentHold: TimeInterval = 30

    /// The item in front, as the owner picked it; `nil`: the first.
    var picked: String?
    /// The items set aside for now, the last one last: each goes to the end of the list.
    var later: [String] = []
    /// The requests answered from here, with the moment.
    var sent: [String: Date] = [:]
    var done: [NeedsYouDone] = []
    /// Sends an action as the chat's own card sends it. The controller sets it.
    var send: @MainActor (NeedsYouItem, NeedsYouAction) -> Void = { _, _ in }
}

extension DashboardModel {
    /// The items as the page lists them: the app's, less the approvals answered from here that still show, the
    /// items set aside at the end.
    var needsYouItems: [NeedsYouItem] {
        let time = clock()
        let held = Set(needsYou.sent.filter { time.timeIntervalSince($0.value) < NeedsYouModel.sentHold }.keys)
        let items = state.asks.compactMap { item -> NeedsYouItem? in
            guard case .asks(let rows) = item.kind else { return item }
            let left = rows.filter { !held.contains($0.requestID) }
            if left.isEmpty { return nil }
            return NeedsYouItem(agent: item.agent, kind: .asks(left), hostName: item.hostName, project: item.project, said: item.said, offReason: item.offReason)
        }
        let later = needsYou.later
        return items.enumerated().sorted { a, b in
            let x = later.firstIndex(of: a.element.id) ?? -1
            let y = later.firstIndex(of: b.element.id) ?? -1
            return x != y ? x < y : a.offset < b.offset
        }
        .map(\.element)
    }

    /// The count beside "Needs you" in the page list, and in the pill: an answer here lowers it at once.
    var needsYouCount: Int { needsYouItems.count }

    /// The item in front: the one picked while it waits, else the first.
    var needsYouFront: NeedsYouItem? {
        let items = needsYouItems
        return items.first { $0.id == needsYou.picked } ?? items.first
    }

    func pickNeedsYou(_ id: String) {
        objectWillChange.send()
        needsYou.picked = id
    }

    /// "Later": the item goes to the end of the list, and the next one comes in front.
    func setAside(_ item: NeedsYouItem) {
        let next = nextNeedsYou(after: item.id)
        objectWillChange.send()
        needsYou.later.removeAll { $0 == item.id }
        needsYou.later.append(item.id)
        needsYou.picked = next
    }

    /// The item after `id` in the list, else the one before: what comes in front once `id` leaves.
    func nextNeedsYou(after id: String) -> String? {
        let items = needsYouItems
        guard let at = items.firstIndex(where: { $0.id == id }) else { return items.first?.id }
        if at + 1 < items.count { return items[at + 1].id }
        return at > 0 ? items[at - 1].id : nil
    }

    /// A button of `item`, as it was shown. It sends only if the app, read again now, still has that chat offer that
    /// very button, on; then an approval leaves the list at once, and goes to "Done today". True: it was sent.
    @discardableResult
    func perform(_ action: NeedsYouAction, for item: NeedsYouItem) -> Bool {
        let now = read()
        guard let live = now.asks.first(where: { $0.id == item.id && $0.agent.hostID == item.agent.hostID }), live.offers(action) else { return false }
        needsYou.send(live, action)
        guard case .approval(let requestID, let answer) = action else { return true }
        let rows: [ApprovalRow]
        if case .asks(let all) = live.kind { rows = all } else { rows = [] }
        let row = rows.first { $0.requestID == requestID }
        let title = row.map { NeedsYouItem.buttons(of: $0, offReason: nil) }?.first { $0.action == action }?.title ?? ""
        let leaves = rows.allSatisfy { $0.requestID == requestID || needsYou.sent[$0.requestID] != nil }
        let next = leaves ? nextNeedsYou(after: item.id) : item.id
        let time = clock()
        objectWillChange.send()
        needsYou.sent[requestID] = time
        needsYou.done.removeAll { $0.id == requestID }
        needsYou.done.insert(NeedsYouDone(id: requestID, title: live.title, how: Self.how(answer, title: title), at: time), at: 0)
        needsYou.later.removeAll { $0 == item.id && leaves }
        if needsYou.picked == item.id || needsYou.picked == nil { needsYou.picked = next }
        return true
    }

    /// The words of "Done today" for an answer.
    static func how(_ answer: ApprovalAnswer, title: String) -> String {
        switch answer {
        case .decision(.allowOnce): "Allowed once"
        case .decision(.allowAlways): "Always allowed"
        case .decision(.deny): "Denied"
        case .decision(.denyAndStop): "Denied, and the agent stops"
        case .decision, .choice: title
        }
    }

    /// "Allowed once, by you at 2:25 PM".
    func doneWords(_ done: NeedsYouDone) -> String {
        "\(done.how), by you at \(clock(of: done.at))"
    }
}
