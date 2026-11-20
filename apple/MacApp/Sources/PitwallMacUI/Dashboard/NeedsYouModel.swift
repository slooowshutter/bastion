import Foundation
import PitwallKit

// Card A959. What the "Needs you" page keeps of its own: the item in front,
// the items set aside for now ("Later"), the answers it sent, and what it
// cleared ("Done today"). Every change goes through `DashboardModel`, which
// the views observe. An action is bound to the item it was shown for: before
// it sends, the app is read again, and the action goes only if that same
// chat still shows that very card (the same request, with the same words)
// and offers that button, on; else nothing is sent, and the page says why.
//
// Card A959b. The item in front is pinned once drawn: a wait that arrives
// later (a reconnect) does not take its place under the pointer. A card's
// buttons take a click only once the card has been in front for `armDelay`
// (as a browser's prompt of a permission does), so the second click of a
// double click never answers the request that came in its place. An answer
// shows "Sending…" on its card until the host takes the request away, then
// goes to "Done today"; one that failed shows its card again with the error.
// Everything is keyed by host, chat and request.
//
// Card A959c. The delay is of the very card drawn: new words under the same
// request start it again, and so does a card that moves on the screen (an item
// that joins or leaves the list above it); a failed answer starts it again only
// for a card on the screen. A notice's button takes no second click for a
// second. Each send is tagged, so a late reply never lands on the next one.

/// What "Done today" lists: a request answered from this page, by the owner, since the app started.
struct NeedsYouDone: Equatable, Identifiable, Sendable {
    /// Host, chat and request.
    let id: String
    /// What it asked, as the chat card words it: "Run a command: npm test".
    let title: String
    /// "Allowed once", "Denied", the title of a choice.
    let how: String
    let at: Date
}

/// The page's own state. `DashboardModel` holds it and changes it.
@MainActor
final class NeedsYouModel {
    /// A card takes a click only once it has been in front this long.
    static let armDelay: TimeInterval = 0.8
    /// An answer shows "Sending…" at most this long while its request stays: past it (the host took the answer
    /// and never closed the request), the card is back as it was.
    static let sendingHold: TimeInterval = 30

    enum Answer: Equatable {
        /// On its way to the host since then.
        case sending(Date)
        /// The host took it at that time; its request is still there.
        case sent(Date)
        /// The host did not take it: the error, in the chat's words.
        case failed(String)
    }

    struct Answered: Equatable {
        /// What "Done today" says once its request leaves; `nil` for a notice's button.
        var done: NeedsYouDone?
        var state: Answer
        /// How long "Sending…" holds while the request stays: `sendingHold`, or `noticeHold` for a notice.
        var hold: TimeInterval
        /// The send this is: a reply of another send of the same card is dropped.
        var tag: Int
    }

    /// Card A959c. A notice's buttons take no other click for this long after one.
    static let noticeHold: TimeInterval = 1

    /// A card drawn in front: what it shows, and since when it shows it there.
    struct Shown: Equatable {
        var card: NeedsYouCard
        var since: Date
    }

    /// The item in front: the one the owner picked, or the one drawn in front first.
    var picked: String?
    /// The items set aside for now, the last one last: each goes to the end of the list.
    var later: [String] = []
    /// Each card (a request or a notice) in front: what it shows, since when.
    var shown: [String: Shown] = [:]
    /// Since when each card is in front.
    var shownSince: [String: Date] { shown.mapValues(\.since) }
    /// Where each card in front is on the screen (the top of its frame): a card that moves waits its delay again.
    var places: [String: CGFloat] = [:]
    /// The tag of the next send.
    var nextTag = 0
    /// The answers sent from here, by host, chat and request.
    var answers: [String: Answered] = [:]
    /// Why the last click on a card sent nothing, by the card's key.
    var refusal: (key: String, text: String)?
    /// Sends an action as the chat's own card sends it, then calls back with the error in the chat's words, or nil
    /// once the host took it. The controller sets it.
    var send: @MainActor (NeedsYouItem, NeedsYouAction, @escaping @MainActor (String?) -> Void) -> Void = { _, _, done in done(nil) }
    /// The moments the page draws again by itself (the end of a card's delay, the end of an answer's hold), on the
    /// model's clock, and when they fall on the Mac's clock.
    var deadlines: [(at: Date, fire: Date)] = []
    var redraw: Task<Void, Never>?

    deinit {
        redraw?.cancel()
    }
}

extension DashboardModel {
    /// The items as the page lists them: the app's, the items set aside at the end.
    var needsYouItems: [NeedsYouItem] {
        let later = needsYou.later
        return state.asks.enumerated().sorted { a, b in
            let x = later.firstIndex(of: a.element.id) ?? -1
            let y = later.firstIndex(of: b.element.id) ?? -1
            return x != y ? x < y : a.offset < b.offset
        }
        .map(\.element)
    }

    /// The count beside "Needs you" in the page list, and in the pill.
    var needsYouCount: Int { needsYouItems.count }

    /// The item in front: the one pinned while it waits, else the first.
    var needsYouFront: NeedsYouItem? {
        let items = needsYouItems
        return items.first { $0.id == needsYou.picked } ?? items.first
    }

    /// The requests and notices that the app shows now, by their keys.
    private var needsYouKeys: Set<String> {
        var keys: Set<String> = []
        for item in state.asks {
            if case .asks(let rows) = item.kind { keys.formUnion(rows.map { NeedsYouKey.request(item.agent.hostID, item.agent.id, $0.requestID) }) }
            if let key = item.frontKey { keys.insert(key) }
        }
        return keys
    }

    /// "Done today": each answer whose request left its chat (newest first), of today.
    var needsYouDone: [NeedsYouDone] {
        let keys = needsYouKeys
        let today = clock()
        return needsYou.answers.values.compactMap { answered -> NeedsYouDone? in
            if case .failed = answered.state { return nil }
            guard let done = answered.done, !keys.contains(done.id), isToday(done.at, now: today) else { return nil }
            return done
        }
        .sorted { $0.at > $1.at }
    }

    private func isToday(_ date: Date, now: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.isDate(date, inSameDayAs: now)
    }

    /// The state of the answer to a card: "Sending…" (on its way, or taken while its request stays, within the
    /// hold), the error of one that failed, or nothing.
    func needsYouAnswer(_ key: String) -> (sending: Bool, error: String?) {
        guard let answered = needsYou.answers[key] else { return (false, nil) }
        switch answered.state {
        case .sending(let at), .sent(let at): return (clock().timeIntervalSince(at) < answered.hold, nil)
        case .failed(let text): return (false, text)
        }
    }

    /// True once the card `key` has been in front for the delay, showing `card` (the one drawn now, when nil), and
    /// its answer is not on its way.
    func needsYouArmed(_ key: String, card: NeedsYouCard? = nil) -> Bool {
        guard let shown = needsYou.shown[key], card == nil || card == shown.card else { return false }
        if needsYouAnswer(key).sending { return false }
        // A millionth of a second of slack: a clock moved by the delay itself has waited it.
        return clock().timeIntervalSince(shown.since) + 1e-6 >= NeedsYouModel.armDelay
    }

    func pickNeedsYou(_ id: String) {
        objectWillChange.send()
        needsYou.picked = id
        needsYou.refusal = nil
    }

    /// The item drawn in front stays there (no redraw: it is already in front).
    func pinNeedsYou(_ id: String) {
        if needsYou.picked != id { needsYou.picked = id }
    }

    /// The card `key` is drawn in front showing `card`: its buttons take a click after the delay, when the page draws
    /// again. Other words under the same key start the delay again.
    func noteNeedsYouShown(_ key: String, card: NeedsYouCard) {
        guard needsYou.shown[key]?.card != card else { return }
        restartNeedsYouDelay(key, card: card)
    }

    /// The card `key` is at `top` on the screen: one that moved (an item joined or left the list above it) waits its
    /// delay again, so a click aimed at what was there answers nothing.
    func noteNeedsYouPlace(_ key: String, top: CGFloat) {
        defer { needsYou.places[key] = top }
        guard let before = needsYou.places[key], abs(before - top) > 0.5, let shown = needsYou.shown[key] else { return }
        restartNeedsYouDelay(key, card: shown.card)
    }

    private func restartNeedsYouDelay(_ key: String, card: NeedsYouCard) {
        let now = clock()
        needsYou.shown[key] = NeedsYouModel.Shown(card: card, since: now)
        scheduleNeedsYouRedraw(at: now.addingTimeInterval(NeedsYouModel.armDelay))
    }

    /// The card `key` left the front: drawn again, it waits its delay again.
    func forgetNeedsYouShown(_ key: String) {
        needsYou.shown[key] = nil
        needsYou.places[key] = nil
    }

    /// "Later": the item goes to the end of the list, and the next one comes in front.
    func setAside(_ item: NeedsYouItem) {
        let next = nextNeedsYou(after: item.id)
        objectWillChange.send()
        needsYou.later.removeAll { $0 == item.id }
        needsYou.later.append(item.id)
        needsYou.picked = next
        needsYou.refusal = nil
    }

    /// The item after `id` in the list, else the one before: what comes in front once `id` leaves.
    func nextNeedsYou(after id: String) -> String? {
        let items = needsYouItems
        guard let at = items.firstIndex(where: { $0.id == id }) else { return items.first?.id }
        if at + 1 < items.count { return items[at + 1].id }
        return at > 0 ? items[at - 1].id : nil
    }

    /// A button of `drawn`, the item as its card was drawn. It sends only once the card has been in front for the
    /// delay, its answer not on its way, and only if the app, read again now, still shows that very card (the
    /// same request with the same words, or the same notice) with that button on. Then an approval shows
    /// "Sending…" until its request leaves the chat. A click that sends nothing says why, and the page reads the
    /// app again. True: it was sent.
    @discardableResult
    func perform(_ action: NeedsYouAction, for drawn: NeedsYouItem) -> Bool {
        let key = drawn.key(of: action)
        if needsYouAnswer(key).sending { return false }
        guard let card = drawn.frontCard, drawn.key(ofCard: card) == key, needsYouArmed(key, card: card) else {
            refuseNeedsYou(key, "Not sent: it just came in front. Read it, then click again.")
            return false
        }
        let now = read()
        guard let live = now.asks.first(where: { $0.id == drawn.id }), live.offers(action, as: drawn) else {
            refuseNeedsYou(key, "Not sent: it changed, or was answered elsewhere. Read it again.")
            refresh()
            return false
        }
        objectWillChange.send()
        needsYou.refusal = nil
        let time = clock()
        needsYou.nextTag += 1
        let tag = needsYou.nextTag
        guard case .approval(let requestID, let answer) = action else {
            // A notice's button: no other click for a second, then its card is as the chat has it.
            needsYou.answers[key] = NeedsYouModel.Answered(done: nil, state: .sending(time), hold: NeedsYouModel.noticeHold, tag: tag)
            scheduleNeedsYouRedraw(at: time.addingTimeInterval(NeedsYouModel.noticeHold))
            needsYou.send(live, action) { [weak self] error in self?.needsYouAnswered(key, tag: tag, error: error) }
            return true
        }
        let row = drawn.approval.flatMap { $0.requestID == requestID ? $0 : nil }
        let title = row.map { NeedsYouItem.buttons(of: $0, offReason: nil) }?.first { $0.action == action }?.title ?? ""
        pruneNeedsYou(now: time)
        needsYou.answers[key] = NeedsYouModel.Answered(
            done: NeedsYouDone(id: key, title: row.map(NeedsYouItem.words(of:)) ?? live.title, how: Self.how(answer, title: title), at: time),
            state: .sending(time), hold: NeedsYouModel.sendingHold, tag: tag)
        scheduleNeedsYouRedraw(at: time.addingTimeInterval(NeedsYouModel.sendingHold))
        needsYou.send(live, action) { [weak self] error in self?.needsYouAnswered(key, tag: tag, error: error) }
        return true
    }

    /// The host took the send `tag` of `key`, or did not (`error`): a failed one shows its card again, with the
    /// error; a card on the screen waits its delay again (one that is not waits it when it is drawn). The reply of
    /// an older send is dropped.
    private func needsYouAnswered(_ key: String, tag: Int, error: String?) {
        guard let answered = needsYou.answers[key], answered.tag == tag, case .sending(let at) = answered.state else { return }
        objectWillChange.send()
        if let error {
            needsYou.answers[key]?.state = .failed(error)
            if let shown = needsYou.shown[key] { restartNeedsYouDelay(key, card: shown.card) }
        } else {
            needsYou.answers[key]?.state = .sent(at)
        }
    }

    private func refuseNeedsYou(_ key: String, _ text: String) {
        objectWillChange.send()
        needsYou.refusal = (key, text)
    }

    /// Keeps what still means something: the answers of today (a failed one while its request stays), the items
    /// set aside that still wait, the delays of the cards still shown.
    private func pruneNeedsYou(now: Date) {
        let keys = needsYouKeys
        let items = Set(state.asks.map(\.id))
        needsYou.answers = needsYou.answers.filter { key, answered in
            if case .failed = answered.state { return keys.contains(key) }
            guard let done = answered.done else { return keys.contains(key) }
            return isToday(done.at, now: now)
        }
        needsYou.later = needsYou.later.filter(items.contains)
        needsYou.shown = needsYou.shown.filter { keys.contains($0.key) }
        needsYou.places = needsYou.places.filter { keys.contains($0.key) }
    }

    /// One redraw at `deadline` (the end of a delay or of a hold), each once, in their order: it falls 50 ms after
    /// it on the Mac's clock, so the page is drawn past it.
    private func scheduleNeedsYouRedraw(at deadline: Date) {
        let fire = Date().addingTimeInterval(max(0, deadline.timeIntervalSince(clock())) + 0.05)
        needsYou.deadlines.append((deadline, fire))
        needsYou.deadlines.sort { $0.fire < $1.fire }
        restartNeedsYouTimer()
    }

    /// Sleeps until the next deadline; a wake before it (a sleep can end early) sleeps again.
    private func restartNeedsYouTimer() {
        needsYou.redraw?.cancel()
        guard let next = needsYou.deadlines.first else {
            needsYou.redraw = nil
            return
        }
        let wait = max(0, next.fire.timeIntervalSinceNow)
        needsYou.redraw = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            let now = Date()
            let passed = self.needsYou.deadlines.contains { $0.fire <= now }
            self.needsYou.deadlines.removeAll { $0.fire <= now }
            if passed { self.objectWillChange.send() }
            self.restartNeedsYouTimer()
        }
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
