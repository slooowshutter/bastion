import Foundation
import BastionKit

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
//
// Card A959d. Each card drawn has its own token: a new one (a card drawn anew,
// as when the tab crosses 820 wide) starts the delay, and a card that goes
// clears only its own entry. A card's place is its buttons' top left in the
// scrolled content, so the owner's own scroll moves nothing and a sideways move
// counts. The delays and holds read a monotonic clock (`uptime`).

/// A local confirmation, or a test answer reported by current workspace progress.
struct NeedsYouDone: Equatable, Identifiable, Sendable {
    /// Host, chat and request.
    let id: String
    /// What it asked, as the chat card words it: "Run a command: npm test".
    let title: String
    /// "Allowed once", "Denied", the title of a choice.
    let how: String
    let at: Date
    var localTest: NeedsYouTestReceipt?
    var fromProgress = false
    var expires: Date?
}

/// Card A959g. The parts of a card that must be wholly in view: the request box ("What will happen", or a notice)
/// and its buttons.
enum NeedsYouPart: Hashable, Sendable {
    case request, buttons
}

/// The page's own state. `DashboardModel` holds it and changes it.
@MainActor
final class NeedsYouModel {
    /// A card takes a click only once it has been in front this long.
    static let armDelay = Limits.chiefAnswerArmDelay
    /// An answer shows "Sending…" at most this long while its request stays: past it (the host took the answer
    /// and never closed the request), the card is back as it was.
    static let sendingHold: TimeInterval = 30

    enum Answer: Equatable {
        /// On its way to the host since then (`uptime`).
        case sending(TimeInterval)
        /// The host took the send of that time; its request is still there.
        case sent(TimeInterval)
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

    /// A card drawn in front: what it shows, the token of the card drawn, and since when (`uptime`) it shows it there.
    struct Shown: Equatable {
        var card: NeedsYouCard
        var token: UUID
        var since: TimeInterval
        var workPage: DashboardPageID?
        var chiefGeneration: Int?
        var homeProjectVisit: UUID?
    }

    /// The monotonic clock of the delays and holds: a change of the Mac's time moves nothing. A test gives its own.
    var uptime: @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    /// A queued acknowledgement belongs to one visit to this item.
    private(set) var failureVisit = UUID()
    /// The item in front: the one the owner picked, or the one drawn in front first.
    var picked: String? {
        didSet {
            if oldValue != picked {
                if oldValue != nil { failureVisit = UUID() }
                pendingWork = nil
            }
        }
    }
    /// Returning to the same project cannot revive controls from the preceding review.
    private(set) var projectVisit = UUID()
    var projectID: AgentsProject.ID? {
        didSet {
            if oldValue != projectID {
                projectVisit = UUID()
                cancelAdvance()
            }
        }
    }

    /// Only the page knows the order after grouping and both filters.
    struct Position: Equatable {
        let id: String
        let request: String
        let next: String
    }

    struct PendingQuestion {
        var position: Position
        let tag: Int
        let target: DashboardAgentTarget
        let generation: Int?
        let card: NeedsYouCard
        let follow: NeedsYouFollow?
        var removed = false
    }

    var position: Position?
    var pendingQuestion: PendingQuestion?
    var advancedTag: Int?
    /// The page alone knows the neighbor after grouping and both filters.
    struct WorkPosition: Equatable {
        let id: String
        let next: NeedsYouEntry
        let kind: HomeNeedKind?
        let project: AgentsProject.ID?
    }

    var workPosition: WorkPosition?
    var pendingWork: (position: WorkPosition, tag: Int, placement: UUID, host: String, generation: Int?)?
    var advancedWork: String?

    func cancelAdvance() {
        failureVisit = UUID()
        pendingQuestion = nil
        pendingWork = nil
    }

    var sidebarProjectID: AgentsProject.ID?
    var sidebar: @MainActor () -> SidebarView? = { nil }
    /// The items set aside for now, the last one last: each goes to the end of the list.
    var later: [String] = []
    /// Each card (a request or a notice) in front: what it shows, since when.
    var shown: [String: Shown] = [:]
    /// Since when (`uptime`) each card is in front.
    var shownSince: [String: TimeInterval] { shown.mapValues(\.since) }
    /// Where each card's buttons are in the scrolled content (their top left): a card that moves waits its delay
    /// again; the owner's own scroll moves nothing.
    var places: [String: CGPoint] = [:]
    /// Card A959e. The window is not visible (occluded, minimized, the app hidden): its cards count as off the screen,
    /// and take no click; visible again, each waits its delay anew.
    var windowHidden = false
    /// Card A959h. What lies over the page (the command bar, a sheet): the Agents page's `PageCover` (card A964g).
    /// Covered, the cards take no click; something coming over the page or going, a click on it, or the window
    /// becoming key gives each its delay anew.
    let cover = PageCover()
    /// Card A959h. The note each card's foot shows now (nil: none), as drawn.
    var notes: [String: String] = [:]
    /// Card A959g. Each card's request box and its buttons, in the visible space of the scroll view that holds them
    /// (its top left at zero), as last drawn.
    var seen: [String: [NeedsYouPart: CGRect]] = [:]
    /// The size of that scroll view's visible part.
    var viewport: CGSize = .zero
    /// The cards whose request box and buttons are wholly in the visible part, and those taller than it.
    var inView: Set<String> = []
    var tooTall: Set<String> = []
    /// Where each card's request box and buttons (their union) were last seen in the visible part.
    var watched: [String: CGRect] = [:]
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
    /// monotonic clock (`uptime`). Card A959f: only that clock says one passed, never the Mac's time.
    var deadlines: [TimeInterval] = []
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
        case .sending(let at), .sent(let at): return (needsYou.uptime() - at < answered.hold, nil)
        case .failed(let text): return (false, text)
        }
    }

    /// True once the card `key` has been in front for the delay, showing `card` (the one drawn now, when nil), and
    /// its answer is not on its way.
    func needsYouArmed(_ key: String, card: NeedsYouCard? = nil) -> Bool {
        // Card A959g: and only while its request box and its buttons are wholly in view.
        guard !showingProjects, allowsDashboardAction, !needsYou.windowHidden, !needsYou.cover.covered,
              needsYou.inView.contains(key), let shown = needsYou.shown[key], card == nil || card == shown.card
        else { return false }
        if shown.workPage != nil, !currentWorkCard(key, token: shown.token) { return false }
        if case .chief(let chief) = shown.card, chief.current != nil, shown.chiefGeneration == nil { return false }
        if needsYouAnswer(key).sending || !needsYouProjectAllows(key) { return false }
        // A millionth of a second of slack: a clock moved by the delay itself has waited it.
        return needsYou.uptime() - shown.since + 1e-6 >= NeedsYouModel.armDelay
    }

    func pickNeedsYou(_ id: String) {
        objectWillChange.send()
        needsYou.cancelAdvance()
        needsYou.picked = id
        needsYou.refusal = nil
    }

    /// The item drawn in front stays there (no redraw: it is already in front).
    func pinNeedsYou(_ id: String?) {
        if needsYou.picked != id { needsYou.picked = id }
    }

    private func showsWorkCards(on origin: DashboardPageID) -> Bool {
        guard page == origin, artifacts == nil else { return false }
        return page == .needsYou || (page == .overview && !showingProjects && layout() == .notion)
    }

    func currentWorkCard(_ key: String, token: UUID) -> Bool {
        guard let shown = needsYou.shown[key], shown.token == token, let origin = shown.workPage else { return false }
        if let visit = shown.homeProjectVisit, visit != needsYou.projectVisit { return false }
        return showsWorkCards(on: origin)
    }

    /// The card `key`, drawn in front with `token`, shows `card`: its buttons take a click after the delay, when the
    /// page draws again. A card drawn anew (another token: the tab crossed 820 wide, a group was maximized) or other
    /// words under the same key start the delay again.
    func noteNeedsYouShown(_ key: String, card: NeedsYouCard, token: UUID, on origin: DashboardPageID? = nil) {
        guard !showingProjects else { return }
        // The retiring page can finish drawing the same item after its replacement.
        let workPage: DashboardPageID?
        switch card {
        case .test, .todo, .chief:
            guard let origin, showsWorkCards(on: origin) else { return }
            workPage = origin
        case .approval, .notice:
            workPage = nil
        }
        if let shown = needsYou.shown[key], shown.card == card, shown.token == token { return }
        if needsYou.shown[key]?.token != token {
            needsYou.places[key] = nil
            // A card drawn anew is seen anew: in view once its parts are.
            needsYou.seen[key] = nil
            needsYou.watched[key] = nil
            needsYou.inView.remove(key)
        }
        restartNeedsYouDelay(key, card: card, token: token, workPage: workPage)
        // Pin the socket when the choices appear. Fetching its newest generation on click could
        // otherwise send a retained answer to a connection that never drew this question.
        if case .chief(let chief) = card, let target = chief.current {
            Task { [weak self] in
                guard let generation = await target.machine.connection.chatActionGeneration, let self,
                      currentWorkCard(key, token: token), needsYou.shown[key]?.card == card else { return }
                needsYou.shown[key]?.chiefGeneration = generation
                objectWillChange.send()
            }
        }
    }

    /// The buttons of the card `key` (drawn with `token`) are at `place` in the scrolled content: a card that moved
    /// (an item joined or left the list above it, the column moved sideways) waits its delay again, so a click aimed
    /// at what was there answers nothing.
    func noteNeedsYouPlace(_ key: String, place: CGPoint, token: UUID) {
        guard let shown = needsYou.shown[key], shown.token == token else { return }
        defer { needsYou.places[key] = place }
        guard let before = needsYou.places[key], abs(before.x - place.x) > 0.5 || abs(before.y - place.y) > 0.5 else { return }
        restartNeedsYouDelay(key, card: shown.card, token: token)
    }

    private func restartNeedsYouDelay(_ key: String, card: NeedsYouCard, token: UUID, workPage: DashboardPageID? = nil) {
        let previous = needsYou.shown[key]
        let origin = previous?.token == token ? previous?.workPage : workPage
        let generation = previous?.token == token && previous?.card == card ? previous?.chiefGeneration : nil
        needsYou.shown[key] = NeedsYouModel.Shown(card: card, token: token, since: needsYou.uptime(),
                                                workPage: origin, chiefGeneration: generation)
        if origin == .overview, case .chief = card {
            needsYou.shown[key]?.homeProjectVisit = previous?.token == token ? previous?.homeProjectVisit : needsYou.projectVisit
        }
        scheduleNeedsYouRedraw(after: NeedsYouModel.armDelay)
        // The buttons look off at once: the page draws again on the next turn (this comes from a view's update).
        Task { [weak self] in self?.objectWillChange.send() }
    }

    /// Card A959e. The page moved on the screen as a whole (the window moved or was resized, the scroll view's frame
    /// in the window changed, a group was maximized or restored): each card in front waits its delay again, so a
    /// click aimed at what was under the pointer answers nothing.
    func restartNeedsYouDelays() {
        for (key, shown) in needsYou.shown { restartNeedsYouDelay(key, card: shown.card, token: shown.token) }
    }

    /// Card A959g. A part of the card `key` (drawn with `token`) is at `frame` in the visible space of its scroll view.
    func noteNeedsYouSeen(_ key: String, part: NeedsYouPart, frame: CGRect, token: UUID) {
        guard needsYou.shown[key]?.token == token else { return }
        needsYou.seen[key, default: [:]][part] = frame
        judgeNeedsYouView(key)
    }

    /// Card A959g. The scroll view that holds the cards shows `size` of them.
    func noteNeedsYouViewport(_ size: CGSize) {
        guard needsYou.viewport != size else { return }
        needsYou.viewport = size
        for key in needsYou.seen.keys { judgeNeedsYouView(key) }
    }

    /// Whether the card's request box and buttons are wholly in view (half a point of room: a frame laid out on the
    /// edge is in view), and whether they are taller than the view. Coming into view starts the delay; leaving it,
    /// the card is off.
    private func judgeNeedsYouView(_ key: String) {
        // Card A959h: in view only once both parts, the request box and the buttons, have said where they are.
        guard let parts = needsYou.seen[key], parts.count == 2, let first = parts.values.first, needsYou.viewport != .zero else { return }
        let watched = parts.values.reduce(first) { $0.union($1) }
        let visible = CGRect(origin: .zero, size: needsYou.viewport).insetBy(dx: -0.5, dy: -0.5)
        let inView = !watched.isEmpty && visible.contains(watched)
        let tooTall = watched.height > needsYou.viewport.height + 0.5
        let was = needsYou.inView.contains(key)
        // Still in view, but moved in it (a scroll, an item above it joined or left): the delay starts again, as the
        // Agents page's (`ArmedWhileStill`).
        let moved = needsYou.watched[key].map { abs($0.minX - watched.minX) > 0.5 || abs($0.minY - watched.minY) > 0.5 } ?? false
        // Card A959h: its place known for the first time, the page draws its note again (it was "Ready in a moment.").
        if needsYou.watched[key] == nil { Task { [weak self] in self?.objectWillChange.send() } }
        needsYou.watched[key] = watched
        if inView, was, moved, let shown = needsYou.shown[key] { restartNeedsYouDelay(key, card: shown.card, token: shown.token) }
        if tooTall != needsYou.tooTall.contains(key) {
            if tooTall { needsYou.tooTall.insert(key) } else { needsYou.tooTall.remove(key) }
            Task { [weak self] in self?.objectWillChange.send() }
        }
        guard inView != was else { return }
        if inView {
            needsYou.inView.insert(key)
            if let shown = needsYou.shown[key] { restartNeedsYouDelay(key, card: shown.card, token: shown.token) }
        } else {
            needsYou.inView.remove(key)
            Task { [weak self] in self?.objectWillChange.send() }
        }
    }

    /// Card A959g. The words under a card's buttons while they take no click yet: it waits its delay in view, or it
    /// is not wholly in view; nil when it takes a click, sends, or cannot be shown whole (it is answered in the chat).
    func needsYouWaitNote(_ key: String) -> String? {
        guard !needsYouArmed(key), !needsYouAnswer(key).sending, !needsYou.tooTall.contains(key), needsYou.shown[key] != nil else { return nil }
        if needsYou.cover.covered || needsYou.windowHidden { return "Ready in a moment." }
        // Not judged yet (its place not known): it is coming, not out of view.
        let out = needsYou.watched[key] != nil && !needsYou.inView.contains(key)
        return out ? "Scroll so all of the request shows." : "Ready in a moment."
    }

    /// Card A959h. The note a card's foot draws now.
    func noteNeedsYouNoteDrawn(_ key: String, note: String?) {
        needsYou.notes[key] = note
    }

    /// Card A959e. The window became visible or not: not visible, its cards take no click; visible again, each waits
    /// its delay anew.
    func noteNeedsYouWindow(visible: Bool) {
        let hidden = !visible
        if needsYou.windowHidden != hidden {
            needsYou.windowHidden = hidden
            if hidden { needsYou.cancelAdvance() }
            announcements.restart(self)
            objectWillChange.send()
        }
        if visible { restartNeedsYouDelays() }
    }

    /// The card `key` drawn with `token` left the front: drawn again, it waits its delay again. A card drawn since
    /// with another token keeps its entry.
    func forgetNeedsYouShown(_ key: String, token: UUID) {
        guard needsYou.shown[key]?.token == token else { return }
        needsYou.shown[key] = nil
        needsYou.places[key] = nil
        needsYou.seen[key] = nil
        needsYou.watched[key] = nil
        needsYou.inView.remove(key)
        needsYou.tooTall.remove(key)
    }

    /// "Later": the item goes to the end of the list, and the next one comes in front.
    func setAside(_ item: NeedsYouItem) {
        guard !showingProjects else { return }
        let next = nextNeedsYou(after: item.id)
        guard needsYou.projectID == nil || next != nil else { return }
        objectWillChange.send()
        needsYou.cancelAdvance()
        needsYou.later.removeAll { $0 == item.id }
        needsYou.later.append(item.id)
        needsYou.picked = next
        needsYou.refusal = nil
    }

    /// The item after `id` in the list, else the one before: what comes in front once `id` leaves.
    func nextNeedsYou(after id: String) -> String? {
        var items = needsYouItems
        if let scope = needsYou.projectID {
            guard let work = NeedsYouWork.of(self) else { return nil }
            let projects = NeedsYouProjects(work.source.hosts())
            items = items.filter { projects.project(of: .agent($0)) == scope }
            guard items.contains(where: { $0.id == id }) else { return nil }
        }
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
        guard !showingProjects else { return false }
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
        let mono = needsYou.uptime()
        needsYou.nextTag += 1
        let tag = needsYou.nextTag
        needsYou.pendingQuestion = nil
        guard case .approval(let requestID, let answer) = action else {
            // A notice's button: no other click for a second, then its card is as the chat has it.
            needsYou.answers[key] = NeedsYouModel.Answered(done: nil, state: .sending(mono), hold: NeedsYouModel.noticeHold, tag: tag)
            scheduleNeedsYouRedraw(after: NeedsYouModel.noticeHold)
            needsYou.send(live, action) { [weak self] error in self?.needsYouAnswered(key, tag: tag, error: error) }
            return true
        }
        let row = drawn.approval.flatMap { $0.requestID == requestID ? $0 : nil }
        let title = row.map { NeedsYouItem.buttons(of: $0, offReason: nil) }?.first { $0.action == action }?.title ?? ""
        if page == .needsYou, needsYou.picked == drawn.id, let position = needsYou.position,
           position.id == drawn.id, position.request == key, let target = destination(for: drawn.agent) {
            needsYou.pendingQuestion = .init(
                position: position, tag: tag, target: target,
                generation: registeredApp()?.dashboardGeneration(drawn.agent.hostID), card: card, follow: drawn.follow)
        }
        pruneNeedsYou(now: time)
        needsYou.answers[key] = NeedsYouModel.Answered(
            done: NeedsYouDone(id: key, title: row.map(NeedsYouItem.words(of:)) ?? live.title, how: Self.how(answer, title: title), at: time),
            state: .sending(mono), hold: NeedsYouModel.sendingHold, tag: tag)
        scheduleNeedsYouRedraw(after: NeedsYouModel.sendingHold)
        let ticket = announcements.begin(live.agent, in: self)
        needsYou.send(live, action) { [weak self] error in
            self?.needsYouAnswered(key, tag: tag, error: error, ticket: ticket)
        }
        return true
    }

    /// The host took the send `tag` of `key`, or did not (`error`): a failed one shows its card again, with the
    /// error; a card on the screen waits its delay again (one that is not waits it when it is drawn). The reply of
    /// an older send is dropped.
    private func needsYouAnswered(_ key: String, tag: Int, error: String?, ticket: DashboardAnnouncements.Ticket? = nil) {
        guard let answered = needsYou.answers[key], answered.tag == tag, case .sending(let at) = answered.state else { return }
        if needsYou.uptime() - at < answered.hold { announcements.finish(ticket, accepted: error == nil, in: self) }
        objectWillChange.send()
        if let error {
            needsYou.answers[key]?.state = .failed(error)
            if let shown = needsYou.shown[key] { restartNeedsYouDelay(key, card: shown.card, token: shown.token) }
        } else {
            needsYou.answers[key]?.state = .sent(at)
        }
        advanceAnsweredQuestion()
    }

    /// The request stream and the command reply can arrive in either order. The
    /// ordinary page fallback can pin the first row in between. An explicit
    /// selection always cancels this handoff, even if it picks that first row.
    func advanceAnsweredQuestion() {
        guard let pending = needsYou.pendingQuestion else { return }
        let item = pending.position
        let shown = pending.target.shown
        guard page == .needsYou, allowsDashboardAction, !needsYou.windowHidden, !needsYou.cover.covered,
              let answer = needsYou.answers[item.request], answer.tag == pending.tag,
              needsYouAnswer(item.request).sending,
              registeredApp()?.dashboardGeneration(shown.hostID) == pending.generation,
              let agent = AgentsData.agent(shown.chatID, in: state), destination(for: agent) == pending.target else {
            needsYou.pendingQuestion = nil
            return
        }
        if let current = state.asks.first(where: { $0.id == item.id }) {
            if pending.removed || current.frontCard != pending.card || current.follow != pending.follow {
                needsYou.pendingQuestion = nil
            }
            return
        }
        guard !agent.status.needsOwner else {
            needsYou.pendingQuestion = nil
            return
        }
        needsYou.pendingQuestion?.removed = true
        guard case .sent = answer.state else { return }
        needsYou.pendingQuestion = nil
        needsYou.picked = item.next
        needsYou.advancedTag = pending.tag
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
        // The agent queue knows nothing about mounted work cards. Their own tokens retire them.
        let drawn = keys.union(needsYou.shown.compactMap { $0.value.workPage == nil ? nil : $0.key })
        needsYou.shown = needsYou.shown.filter { drawn.contains($0.key) }
        needsYou.places = needsYou.places.filter { drawn.contains($0.key) }
        needsYou.seen = needsYou.seen.filter { drawn.contains($0.key) }
        needsYou.watched = needsYou.watched.filter { drawn.contains($0.key) }
        needsYou.inView = needsYou.inView.filter(drawn.contains)
        needsYou.tooTall = needsYou.tooTall.filter(drawn.contains)
    }

    /// One redraw `after` seconds (the end of a delay or of a hold), each once, in their order, 50 ms past it so the
    /// page is drawn after it.
    private func scheduleNeedsYouRedraw(after: TimeInterval) {
        needsYou.deadlines.append(needsYou.uptime() + max(0, after))
        needsYou.deadlines.sort()
        restartNeedsYouTimer()
    }

    /// Sleeps until the next deadline, by the monotonic clock: a deadline goes only once that clock is past it. A wake
    /// before it (a sleep can end early, a test's clock stands still) sleeps again for what is left. Card A959f: a
    /// deadline was dropped by the Mac's time while a test's clock stood still, so under load its hold was gone
    /// before the test read it.
    private func restartNeedsYouTimer() {
        needsYou.redraw?.cancel()
        guard let next = needsYou.deadlines.first else {
            needsYou.redraw = nil
            return
        }
        let wait = max(0, next - needsYou.uptime()) + 0.05
        needsYou.redraw = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            let now = self.needsYou.uptime()
            let passed = self.needsYou.deadlines.contains { $0 <= now }
            self.needsYou.deadlines.removeAll { $0 <= now }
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
        let who = done.fromProgress ? "" : ", by you"
        return "\(done.how)\(who) at \(clock(of: done.at))"
    }
}
