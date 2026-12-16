import AppKit
import BastionKit

// Card A1712. What the "Needs you" page keeps of its own for the test items and
// the to-dos (CONTRACTS-17.md 10), beside the agents' (NeedsYouModel.swift):
// the hosts' progress as last read, the answers on their way, and what they
// cleared ("Done today"). One store for each Dashboard (`NeedsYouWork.of`),
// reading the real app, the fixture's sample or a test's hosts.
//
// An answer keeps the rules of the A959 blocker: its card is armed by the
// page's own clock (`DashboardModel.needsYouArmed`, the same delay, view and
// cover rules as an approval's), and a click goes only if the host, read
// again, still lists that very item with the same words. The answered item
// is pinned in front with "Sending…" until the host answers `done`, also when
// the host already took it from its list; then it goes to "Done today" and
// the next one comes in front. An error puts the card back, with the error,
// waiting its delay again. Everything is keyed by host, workspace and item.
//
// Card A3003 (CONTRACTS-30.md 10.4). Chief's open items come first, and their
// answers (`answer_chief_item`) keep the same rules, keyed by host and item:
// armed after the delay, sent once, pinned with "Sending…" until the host
// answers. An item that the host answered elsewhere (the phone) leaves the
// list at once; an answer of ours that was on its way to it is dropped, with
// no error: the host refused it only because it was answered already.

/// What the page reads of the app, and what its buttons do there: the app's (`app`), the fixture's
/// (A1712Fixture.swift), or a test's.
struct NeedsYouWorkSource {
    /// The hosts in their order, with their work and the progress of each workspace.
    var hosts: @MainActor () -> [WorkHost]
    /// The machines of the app, in their order: the ones that need an update are a to-do.
    var machines: @MainActor () -> [NeedsYouMachine] = { [] }
    /// The ports that listen in a workspace of a host, the lowest first (part 6).
    var ports: @MainActor (_ hostID: String, _ workspaceID: String) -> [BNListeningPort] = { _, _ in [] }
    /// Sends a command to a host. Nil once the host answered `done`; else what went wrong, in the chat's words.
    var run: @MainActor (_ hostID: String, _ command: BNCommand.OneOf_Body) async -> String?
    /// Only injected sources without a live app use the original test command.
    var testApp: (@MainActor () -> AppModel?)?
    /// Opens a path of a workspace's dev server in the browser, through the forward of its port. Nil, or why not.
    var openPage: @MainActor (_ hostID: String, _ workspaceID: String, _ port: UInt16, _ path: String) async -> String? = { _, _, _, _ in nil }
    /// Opens a full address in the browser.
    var openAddress: @MainActor (URL) -> Void = { _ in }
    /// Starts the dev server of a workspace: the workspace in front, with a new terminal in its folder. Nil, or why not.
    var startDevServer: @MainActor (_ hostID: String, _ workspaceID: String) async -> String? = { _, _ in nil }
    /// Shows a workspace that has no chat, as a click in the list of workspaces does.
    var openWorkspace: @MainActor (_ hostID: String, _ workspaceID: String) -> Void = { _, _ in }
    var canReview: @MainActor (WorkSelection) -> Bool = { _ in false }
    /// Card A3003. Shows a plan of a host on the Dashboard's page "Plans" (`ChiefActions.showPlan`).
    var openPlan: @MainActor (_ hostID: String, _ planID: String) -> Void = { _, _ in }
    /// "Update…" of a machine: "Add a machine", which updates Bastion there (CONTRACTS-17.md 2.4).
    var update: @MainActor (_ hostID: String) -> Void = { _ in }
    /// Calls `changed` after each change of the app from now on.
    var follow: @MainActor (_ changed: @escaping @MainActor () -> Void) -> Void = { _ in }
}

extension NeedsYouWorkSource {
    /// Nothing: a Dashboard whose window is not the app's yet.
    static var none: NeedsYouWorkSource { NeedsYouWorkSource(hosts: { [] }, run: { _, _ in "not connected yet" }) }

    /// The real app's: its hosts and machines, its connections, its forwards and its terminals.
    @MainActor
    static func app(_ app: AppModel) -> NeedsYouWorkSource {
        NeedsYouWorkSource(
            hosts: { [weak app] in app?.work.hosts() ?? [] },
            machines: { [weak app] in
                // Card A1702's facts: a host that needs an update stays so while card A977 tries it again, with its
                // reason line. One newer than this Mac is none: this Mac is the one to update.
                guard let app else { return [] }
                return MachinesFeed.of(app).current.map { facts in
                    NeedsYouMachine(
                        id: facts.id, name: facts.name,
                        needsUpdate: facts.connection == .rejected(.updateRequired) && facts.reason != MachineEntry.olderMacLine,
                        reason: facts.reason)
                }
            },
            ports: { [weak app] hostID, workspaceID in app?.review.ports(hostID).byWorkspace[workspaceID] ?? [] },
            run: { [weak app] hostID, command in
                switch command {
                case .answerCurrentTest(let check): return await NeedsYouCurrentTest.send(check, to: hostID, in: app)
                case .answerTestItem, .answerChiefItem, .answerCurrentChiefItem: return NeedsYouWork.changed
                default: return await NeedsYouWorkSource.run(command, on: app?.work.connection(hostID))
                }
            },
            testApp: { [weak app] in app },
            openPage: { [weak app] hostID, workspaceID, port, path in
                guard let review = app?.review else { return "the app is not connected yet" }
                return await NeedsYouWorkSource.open(path, port: port, of: workspaceID, onHost: hostID, review: review)
            },
            openAddress: { [weak app] url in app?.review.openURL(url) },
            startDevServer: { [weak app] hostID, workspaceID in
                guard let app else { return "the app is not connected yet" }
                app.work.show(workspaceID: workspaceID, onHost: hostID)
                do {
                    try await app.newTerminal(onHost: hostID, workspaceID: workspaceID)
                    return nil
                } catch {
                    return ChatController.text(of: error)
                }
            },
            openWorkspace: { [weak app] hostID, workspaceID in app?.work.show(workspaceID: workspaceID, onHost: hostID) },
            canReview: { [weak app] selection in app?.review.canReview(selection) == true },
            update: { [weak app] _ in app?.openAddMachine() },
            follow: { [weak app] changed in app?.followChanges(changed) })
    }

    /// A command on a connection: nil once the host answered `done` (card A3003: `answer_chief_item` answers with the
    /// item); else its error, or the connection's.
    @MainActor
    static func run(_ command: BNCommand.OneOf_Body, on connection: Connection?) async -> String? {
        guard let connection else { return "no connection to this host" }
        do {
            switch try await connection.run(command).result {
            case .done? where !Self.isChief(command): return nil
            case .chiefItem(let item)? where Self.matches(item, command): return nil
            case .error(let error)?: return error.message
            default: return "the host answered with a result of another kind"
            }
        } catch {
            return ChatController.text(of: error)
        }
    }

    /// A path of a workspace's dev server in the browser: through the forward of its port, the very forward the
    /// header's link opens (CONTRACTS-6.md 11.2: `PortForwarder` keeps one for each workspace and port); a port of this
    /// Mac needs none. Nil once the page opened, else why not.
    @MainActor
    static func open(_ path: String, port: UInt16, of workspaceID: String, onHost hostID: String, review: ReviewController) async -> String? {
        if let problem = review.forwardProblem(hostID) { return problem }
        guard let target = review.forwardTarget(hostID, workspaceID, port) else {
            guard let url = NeedsYouWorkSource.address(port: port, path: path) else { return "\(path) is not an address" }
            review.openURL(url)
            return nil
        }
        do {
            let info = try await review.forwarder.open(target)
            review.keepForward(info.localPort, port: port, of: ReviewController.Key(hostID: hostID, workspaceID: workspaceID))
            guard let url = NeedsYouWorkSource.address(port: info.localPort, path: path) else { return "\(path) is not an address" }
            review.openURL(url)
            return nil
        } catch is CancellationError {
            return "the forward was closed while it opened"
        } catch {
            switch error as? ForwardError {
            case .tooManyForwards: return "\(Limits.forwardsMax) forwards are open already. Stop one first."
            case .noFreePort: return "no port is free on this Mac"
            case .badHost: return "the address of the host is not a WebSocket address"
            case nil: return "the forward did not open: \(error)"
            }
        }
    }

    static func matches(_ item: BNChiefItem, _ command: BNCommand.OneOf_Body) -> Bool {
        guard case .answerChiefItem(let sent) = command else { return false }
        return !sent.itemID.isEmpty && item.answeredMs > 0 && item.itemID.utf8.elementsEqual(sent.itemID.utf8)
            && item.choiceID.utf8.elementsEqual(sent.choiceID.utf8) && item.note.utf8.elementsEqual(sent.note.utf8)
    }

    /// Card A3003. True for the answer to an item of Chief.
    static func isChief(_ command: BNCommand.OneOf_Body) -> Bool {
        if case .answerChiefItem = command { return true }
        return false
    }

    /// "http://localhost:<port><path>", the path's spaces and other such characters escaped.
    static func address(port: UInt16, path: String) -> URL? {
        let base = "http://localhost:\(port)"
        return URL(string: base + path) ?? path.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap { URL(string: base + $0) }
    }
}

/// One line of the list: an item of Chief (card A3003), an agent stopped on the owner (card A959), a test item, or a
/// to-do.
enum NeedsYouEntry: Equatable, Identifiable {
    case agent(NeedsYouItem)
    case test(NeedsYouTest)
    case todo(NeedsYouToDo)
    case chief(NeedsYouChief)

    var id: String {
        switch self {
        case .agent(let item): item.id
        case .test(let test): test.id
        case .todo(let todo): todo.id
        case .chief(let item): item.id
        }
    }

    @MainActor var title: String {
        switch self {
        case .agent(let item): item.title
        case .test(let test): test.title
        case .todo(let todo): todo.title
        case .chief(let item): item.title
        }
    }

    /// Every line, in the owner's order: Chief's items first, the oldest first (card A3003); then, as the web's, what
    /// stops an agent (those that ask, then those that failed, each the longest wait first), then To test (the oldest
    /// first), then To do.
    @MainActor
    static func all(model: DashboardModel, work: NeedsYouWork) -> [NeedsYouEntry] {
        work.chief.map(NeedsYouEntry.chief) + model.needsYouItems.map(NeedsYouEntry.agent) + work.tests.map(NeedsYouEntry.test)
            + work.todos.map(NeedsYouEntry.todo)
    }

    /// The line after `id`, else the one before: what comes in front once `id` leaves.
    static func next(after id: String, in entries: [NeedsYouEntry]) -> String? {
        guard let at = entries.firstIndex(where: { $0.id == id }) else { return entries.first?.id }
        if at + 1 < entries.count { return entries[at + 1].id }
        return at > 0 ? entries[at - 1].id : nil
    }

    /// Answering a sibling can move a test in its file and refresh the workspace's progress.
    /// Only selection survives that change. Answering still requires the new card and its delay.
    fileprivate func stillShows(_ drawn: NeedsYouEntry) -> Bool {
        guard case .test(let test) = self, case .test(let before) = drawn else { return self == drawn }
        guard test.id == before.id, test.item == before.item, test.project == before.project,
              test.workspace == before.workspace, test.hostName == before.hostName else { return false }
        guard let current = test.current, let old = before.current else { return test.current == before.current }
        guard old.machine == current.machine, old.welcomeGeneration == current.welcomeGeneration,
              old.epoch == current.epoch, old.projectCreated == current.projectCreated,
              current.request.progressUpdatedMs >= old.request.progressUpdatedMs else { return false }
        var check = current.request
        check.progressUpdatedMs = old.request.progressUpdatedMs
        return old.matches(check)
    }
}

/// The page's own state for the test items and the to-dos.
@MainActor
final class NeedsYouWork: ObservableObject {
    /// An answer on its way: the line as its card was drawn, its place in its group then, what "Done today" will say,
    /// and which send it is.
    struct Sending: Equatable {
        let entry: NeedsYouEntry
        let place: Int
        let how: String
        let at: Date
        let tag: Int
        var localTest: NeedsYouTestReceipt?
        var checkingChief = false
    }

    /// The words of a click that sends nothing: those of the A959 blocker.
    static let notYet = "Not sent: it just came in front. Read it, then click again."
    static let changed = "Not sent: it changed, or was answered elsewhere. Read it again."
    static let noNote = "Say what does not work first: your note goes to the agent."

    let source: NeedsYouWorkSource
    private weak var model: DashboardModel?
    /// The hosts' progress as last read.
    @Published private(set) var state = NeedsYouWorkState()
    // A listener or just its process tree can change without altering a single test or to-do.
    @Published private var running: [String: PortsState] = [:]
    /// When this app first saw each test item, in ms of the Mac's clock: the order "oldest first".
    private(set) var firstSeen: [String: UInt64] = [:]
    /// The answers on their way, by key.
    @Published private(set) var sending: [String: Sending] = [:]
    /// The answers the host did not take: the error, by key, until the next answer.
    @Published private(set) var failed: [String: String] = [:]
    /// What was answered from here, the newest first.
    @Published private(set) var done: [NeedsYouDone] = []
    // A disconnect or a new clock can invalidate receipts without changing any progress.
    @Published private(set) var receiptSources: [NeedsYouTestReceipt.Source] = []
    lazy var reopen = NeedsYouReopen(model: model, work: self)
    lazy var chiefHistory = NeedsYouChiefHistory(model: model, work: self)
    /// Why a test's link did not open or its dev server did not start, by key.
    @Published private(set) var linkError: [String: String] = [:]
    /// The tests whose dev server is being started, by key.
    @Published private(set) var starting: Set<String> = []
    /// The note of each test whose "Does not work" is open, by key: kept here, so a card drawn anew (the tab crossed
    /// 820 wide) keeps what the owner typed.
    @Published var notes: [String: String] = [:]
    private var noteTargets: [String: NeedsYouCurrentTest] = [:]
    /// Card A3003. Chief's items answered from here and taken by the host: they stay out of the list, also while the
    /// host still lists them (its event may come after its answer), until it does not list them any more. An item is
    /// answered once (CONTRACTS-30.md 7 rule 1), so it never comes back.
    private var answeredChief: [String: NeedsYouChiefCard] = [:]
    /// A test answered and taken by the host, with its workspace and the `updated_ms` of that workspace's progress
    /// then: it stays out of the list until a newer progress of that workspace says what became of it (the host may
    /// answer `done` before its new progress comes, CONTRACTS-17.md 6.2 `PROGRESS_EVERY`).
    private var answered: [String: (workspace: String, updatedMs: UInt64, target: NeedsYouCurrentTest?)] = [:]
    private var tag = 0
    /// The fixture's picture of the stages: the list starts at its foot.
    var startsAtStages = false

    init(model: DashboardModel?, source: NeedsYouWorkSource) {
        self.model = model
        self.source = source
        read()
        // At every change, also while no page shows it: the Dashboard's header counts its items on every page
        // (CONTRACTS-17.md 10.4).
        source.follow { [weak self] in self?.refresh() }
    }

    /// The tests the list shows: the host's open ones, and an answer on its way kept in its place for the owner, also
    /// once the host took it from its list: the list does not move under the pointer.
    var tests: [NeedsYouTest] {
        var tests = state.tests
        for sent in sending.values.sorted(by: { $0.place < $1.place }) {
            guard case .test(let test) = sent.entry else { continue }
            if let index = tests.firstIndex(where: { $0.id == test.id }) {
                if test.current != nil { tests[index] = test }
                continue
            }
            tests.insert(test, at: min(sent.place, tests.count))
        }
        return tests
    }

    /// Card A3003. Chief's items the list shows: the hosts' open ones, the oldest first, and an answer on its way kept
    /// in its place, also once the host took it from its list.
    var chief: [NeedsYouChief] {
        var items = state.chief
        for sent in sending.values.sorted(by: { $0.place < $1.place }) {
            guard case .chief(let item) = sent.entry else { continue }
            if let index = items.firstIndex(where: { $0.id == item.id }) {
                if item.current != nil { items[index] = item }
                continue
            }
            items.insert(item, at: min(sent.place, items.count))
        }
        return items
    }

    /// Card A3003. What the list holds beyond the agents: Chief's items, the tests and the to-dos.
    var count: Int { chief.count + tests.count + todos.count }

    /// The to-dos the list shows, with one on its way kept in its place as well.
    var todos: [NeedsYouToDo] {
        var todos = state.todos
        for sent in sending.values.sorted(by: { $0.place < $1.place }) {
            guard case .todo(let todo) = sent.entry, !todos.contains(where: { $0.id == todo.id }) else { continue }
            todos.insert(todo, at: min(sent.place, todos.count))
        }
        return todos
    }

    var doneToday: [NeedsYouDone] { doneToday(kind: nil) }

    func doneToday(kind: HomeNeedKind?) -> [NeedsYouDone] {
        guard let model else { return done }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = model.timeZone
        let today = model.clock()
        let local = done.filter { calendar.isDate($0.at, inSameDayAs: today) }
        guard kind == nil || kind == .test, !receiptSources.isEmpty else { return local }
        let remote = NeedsYouTestReceipt.answers(in: self, model: model, sources: receiptSources,
                                                local: local, now: today, calendar: calendar)
        return (local + remote).sorted { $0.at > $1.at }
    }

    /// The progress of a workspace of a host, as last read.
    func progress(_ hostID: String, _ workspaceID: String) -> BNWorkspaceProgress? {
        state.progress[NeedsYouStageRow.key(hostID, workspaceID)]
    }

    func runningPorts(for row: HomeWorkspace) -> PortsState? {
        guard let app = source.testApp?(), model?.registeredApp() === app,
              let report = running[row.hostID], let host = app.hosts[row.hostID],
              host.record.id.utf8.elementsEqual(row.hostID.utf8), host.record.name == row.hostName,
              host.work.workspaces.count(where: { $0.workspaceID == row.workspaceID }) == 1,
              let space = host.work.workspaces.first(where: { $0.workspaceID.utf8.elementsEqual(row.workspaceID.utf8) }),
              space.projectID.utf8.elementsEqual(row.projectID.utf8), NeedsYouWorkState.counts(space),
              space.branch.utf8.elementsEqual(row.branch.utf8), space.label == row.name,
              host.ports == report, LiveMachineTarget.resolve(row.hostID, in: app) != nil
        else { return nil }
        return report
    }

    /// A page shows it, or stops showing it. Shown, it reads the app again.
    func watch(_ on: Bool) {
        if on { refresh() }
    }

    /// Reads the hosts again; a change draws the page again, and the Dashboard's count.
    func refresh() {
        guard read() else { return }
        model?.objectWillChange.send()
    }

    /// Reads the hosts: true when what the page shows changed.
    @discardableResult
    private func read(hosts: [WorkHost]? = nil) -> Bool {
        defer {
            reopen.refresh()
            chiefHistory.refresh()
        }
        var ports: [String: PortsState] = [:]
        if let app = source.testApp?(), model?.registeredApp() === app {
            for (id, host) in app.hosts where !host.ports.byWorkspace.isEmpty {
                guard host.state.epoch != nil, let live = LiveMachineTarget.resolve(id, in: app),
                      !live.welcome.isEmpty else { continue }
                ports[id] = host.ports
            }
        }
        if running != ports { running = ports }
        var next = NeedsYouWorkState.make(
            hosts: hosts ?? source.hosts(), machines: source.machines(), ports: source.ports, canReview: source.canReview,
            testApp: source.testApp?())
        let receipts = NeedsYouTestReceipt.sources(in: source, model: model, state: next)
        if receiptSources != receipts { receiptSources = receipts }
        answered = answered.filter { key, mark in
            if let target = mark.target { return next.tests.contains { $0.id == key && $0.current == target } }
            return next.progress[mark.workspace]?.updatedMs == mark.updatedMs
        }
        next.tests.removeAll { answered[$0.id] != nil }
        if let app = source.testApp?(), model?.registeredApp() === app {
            for index in next.chief.indices {
                let chief = next.chief[index]
                next.chief[index].current = NeedsYouCurrentChief(chief, in: app)
            }
        }
        answeredChief = answeredChief.filter { key, card in next.chief.contains { $0.id == key && $0.card == card } }
        next.chief.removeAll { answeredChief[$0.id] != nil }
        for old in state.chief where source.testApp != nil && notes[old.id] != nil && !next.chief.contains(old) {
            notes[old.id] = nil
        }
        let now = model.map { UInt64(max(0, $0.clock().timeIntervalSince1970 * 1000)) } ?? 0
        let open = Set(next.tests.map(\.id))
        firstSeen = firstSeen.filter { open.contains($0.key) || sending[$0.key] != nil }
        for test in next.tests where firstSeen[test.id] == nil { firstSeen[test.id] = now }
        next.tests = NeedsYouTest.oldestFirst(next.tests, seen: firstSeen)
        guard next != state else { return false }
        state = next
        return true
    }

    // MARK: The answers

    func canAnswer(_ test: NeedsYouTest) -> Bool {
        guard source.testApp != nil else { return true }
        return test.current != nil && (notes[test.id] == nil || noteTargets[test.id] == test.current)
    }

    struct TestKeyVisit: Equatable {
        let shown: NeedsYouModel.Shown
        let placement: UUID
        let forward: Int
        let appGeneration: Int
        let project: AgentsProject.ID?
        let layout: PageLayout
    }

    func keyVisit(_ key: String, card: NeedsYouCard, token: UUID) -> TestKeyVisit? {
        guard let model, model.page == .needsYou, model.needsYou.picked == key,
              let shown = model.needsYou.shown[key], shown.token == token, shown.card == card,
              let placement = model.owner?.dashboard?.placement else { return nil }
        return TestKeyVisit(shown: shown, placement: placement, forward: model.forward,
                            appGeneration: model.appGeneration, project: model.needsYou.projectID, layout: model.layout())
    }

    func acceptsKey(_ key: String, card: NeedsYouCard, token: UUID, visit: TestKeyVisit, in window: NSWindow) -> Bool {
        guard let model, keyVisit(key, card: card, token: token) == visit, Self.kept[ObjectIdentifier(model)]?.work === self,
              model.owner?.dashboard?.presentationWindow === window, answerPlacement(in: model) == visit.placement,
              model.activeAtWorkMenu == nil, !model.needsYou.tooTall.contains(key),
              model.needsYouArmed(key, card: card), sending[key] == nil else { return false }
        return true
    }

    func testKey(_ test: NeedsYouTest, token: UUID, visit: TestKeyVisit, in window: NSWindow, works: Bool) -> Bool {
        guard acceptsKey(test.id, card: .test(test.card), token: token, visit: visit, in: window),
              notes[test.id] == nil, canAnswer(test) else { return false }
        if works { return answer(test, .works) }
        // Works re-reads the live target in answer(). Check it before opening a note too.
        refresh()
        guard state.tests.contains(test) else { return false }
        openNote(test)
        return notes[test.id] != nil
    }

    func openNote(_ test: NeedsYouTest) {
        guard sending[test.id] == nil, notes[test.id] == nil, canAnswer(test),
              model?.needsYouArmed(test.id, card: .test(test.card)) == true else { return }
        noteTargets[test.id] = test.current
        notes[test.id] = ""
    }

    func cancelNote(_ key: String) {
        noteTargets[key] = nil
        notes[key] = nil
    }

    /// An answer to the test item drawn in front as `drawn` (`note` with "Does not work"). It goes only once the card
    /// has been in front for the delay, in view and uncovered, and only if the host, read again now, lists that very
    /// item, open, with the same words. True: it was sent.
    @discardableResult
    func answer(_ drawn: NeedsYouTest, _ answer: BNTestAnswer, note: String = "") -> Bool {
        let key = drawn.id
        guard let model, sending[key] == nil else { return false }
        guard model.needsYouArmed(key, card: .test(drawn.card)) else {
            refuse(key, Self.notYet)
            return false
        }
        let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if answer == .doesNotWork, words.isEmpty {
            refuse(key, Self.noNote)
            return false
        }
        read()
        guard let live = state.tests.first(where: { $0.id == key }), live.card == drawn.card, canAnswer(live),
              answer == .works || answer == .later || answer == .doesNotWork else {
            refuse(key, Self.changed)
            model.objectWillChange.send()
            return false
        }
        var command = BNAnswerTestItem()
        command.workspaceID = live.workspaceID
        command.itemID = live.item.id
        command.answer = answer
        if answer == .doesNotWork { command.note = Self.cut(words, toBytes: Limits.testNoteMaxBytes) }
        let body: BNCommand.OneOf_Body
        if let app = source.testApp {
            guard let owner = app(), owner === model.registeredApp(), let target = live.current,
                  answer != .doesNotWork || (noteTargets[key] == target && notes[key]?.utf8.elementsEqual(note.utf8) == true)
            else { refuse(key, Self.changed); return false }
            var check = target.request
            check.answer = command
            body = .answerCurrentTest(check)
        } else {
            body = .answerTestItem(command)
        }
        send(.test(live), how: Self.how(answer, note: words), to: live.hostID, body)
        return true
    }

    /// Card A3003. An answer to the item of Chief drawn in front as `drawn`: `choiceID` (empty: the note alone) and
    /// `note`. It goes only once the card has been in front for the delay, in view and uncovered, with the note that
    /// its answer needs, and only if the host, read again now, lists that very item, open, with the same words. True:
    /// it was sent.
    @discardableResult
    func answer(_ drawn: NeedsYouChief, choiceID: String, note: String = "", homeToken: UUID? = nil) -> Bool {
        let key = drawn.id
        guard let model, sending[key] == nil else { return false }
        guard model.needsYouArmed(key, card: .chief(drawn.card)) else {
            refuse(key, Self.notYet)
            return false
        }
        let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if NeedsYouChiefWords.needsNote(drawn.item, choiceID: choiceID), words.isEmpty {
            refuse(key, NeedsYouChiefWords.noNote(drawn.item))
            return false
        }
        read()
        guard let live = state.chief.first(where: { $0.id == key }), live == drawn else {
            refuse(key, Self.changed)
            model.objectWillChange.send()
            return false
        }
        let how = NeedsYouChiefWords.how(live.item, choiceID: choiceID, note: words)
        if source.testApp != nil {
            let pending = sending.values.contains { sent in
                if case .chief = sent.entry { return true }
                return false
            }
            guard !pending,
                  let call = NeedsYouChiefSubmission(live, choice: choiceID, note: note, homeToken: homeToken, in: model),
                  call.current(in: model, work: self) else {
                refuse(key, Self.changed)
                return false
            }
            send(.chief(live), how: how, to: live.hostID, call.command, chiefCall: call)
            return true
        }
        guard homeToken == nil, model.page == .needsYou else { return false }
        var command = BNAnswerChiefItem()
        command.itemID = live.item.itemID
        command.choiceID = choiceID
        command.note = words
        send(.chief(live), how: how, to: live.hostID, .answerChiefItem(command))
        return true
    }

    /// "Try again" of a setup that failed, drawn in front as `drawn`: `retry_workspace`, as the workspace's bar sends
    /// it. The same rules as an answer. True: it was sent.
    @discardableResult
    func retry(_ drawn: NeedsYouToDo) -> Bool {
        guard case .setup(let workspaceID, _) = drawn.kind else { return false }
        let key = drawn.id
        guard let model, sending[key] == nil else { return false }
        guard model.needsYouArmed(key, card: .todo(drawn)) else {
            refuse(key, Self.notYet)
            return false
        }
        read()
        guard let live = state.todos.first(where: { $0.id == key }), live == drawn else {
            refuse(key, Self.changed)
            model.objectWillChange.send()
            return false
        }
        var retry = BNRetryWorkspace()
        retry.workspaceID = workspaceID
        send(.todo(live), how: "Tried again", to: live.hostID, .retryWorkspace(retry))
        return true
    }

    /// "Update…" of a machine drawn in front as `drawn`: once its card is armed, as every button of a card.
    @discardableResult
    func update(_ drawn: NeedsYouToDo) -> Bool {
        guard case .update = drawn.kind, let model else { return false }
        guard model.needsYouArmed(drawn.id, card: .todo(drawn)) else {
            refuse(drawn.id, Self.notYet)
            return false
        }
        source.update(drawn.hostID)
        return true
    }

    /// The line goes to the host: pinned in front with "Sending…" until the host answers.
    private func send(_ entry: NeedsYouEntry, how: String, to hostID: String, _ command: BNCommand.OneOf_Body,
                      chiefCall: NeedsYouChiefSubmission? = nil) {
        guard let model else { return }
        tag += 1
        let mine = tag
        let key = entry.id
        var send = Sending(entry: entry, place: place(of: entry), how: how, at: model.clock(), tag: mine)
        if case .test(let test) = entry, let current = test.current, case .answerCurrentTest(let check) = command {
            send.localTest = NeedsYouTestReceipt(current, answer: check.answer.answer)
        }
        // Reserve the click immediately. Changing the status above the buttons before
        // the final visibility check would move them and restart the safety delay.
        send.checkingChief = chiefCall != nil
        sending[key] = send
        if !send.checkingChief {
            failed[key] = nil
            model.needsYou.refusal = nil
        }
        model.needsYou.pendingWork = nil
        if model.needsYou.picked == key, let position = model.needsYou.workPosition, position.id == key,
           let placement = answerPlacement(in: model) {
            model.needsYou.pendingWork = (position, mine, placement, hostID, model.registeredApp()?.dashboardGeneration(hostID))
        }
        if chiefCall == nil || model.page != .overview || model.needsYou.projectID == nil {
            model.needsYou.picked = key
        }
        model.objectWillChange.send()
        let source = source
        let receipt = model.announcements.receipt(for: entry, in: model)
        let page = model.page
        Task { [weak self, weak model] in
            if let call = chiefCall {
                do {
                    guard let self, let model, self.sending[key]?.tag == mine,
                          call.current(in: model, work: self) else {
                        self?.finish(key, tag: mine, error: Self.changed, receipt: nil)
                        return
                    }
                    self.failed[key] = nil
                    if model.needsYou.refusal?.key == key { model.needsYou.refusal = nil }
                    self.sending[key]?.checkingChief = false
                }
                let result = await call.send()
                guard let self, let model, self.sending[key]?.tag == mine else { return }
                let error = call.current(in: model, work: self, afterReply: true)
                    ? result : NeedsYouChiefSubmission.unconfirmed
                let visible = call.visible(in: model, work: self)
                if visible, let window = model.owner?.dashboard?.presentationWindow, model.announcements.receiptWindow(window) {
                    if let error {
                        model.announcements.showReceipt(model, error)
                    } else if page == .overview {
                        model.announcements.showReceipt(model, "Answer sent to Chief")
                    }
                }
                self.finish(key, tag: mine, error: error, receipt: visible ? receipt : nil)
                return
            }
            if case .test(let test) = entry, let target = test.current {
                guard let model, model.page == page, let app = source.testApp?(), app === model.registeredApp(),
                      NeedsYouCurrentTest(hostID, test.workspaceID, test.item.id, in: app) == target else {
                    self?.finish(key, tag: mine, error: Self.changed, receipt: nil)
                    return
                }
            }
            let error = await source.run(hostID, command)
            self?.finish(key, tag: mine, error: error, receipt: receipt)
        }
    }

    /// The host answered the send `tag` of `key`: done, it goes to "Done today" and the next line comes in front;
    /// an error puts its card back with the error, waiting its delay again. The reply of an older send is dropped.
    private func finish(_ key: String, tag: Int, error: String?, receipt: (@MainActor () -> Void)?) {
        guard let sent = sending[key], sent.tag == tag, let model else { return }
        defer {
            if model.needsYou.pendingWork?.tag == tag, model.needsYou.pendingWork?.position.id == key {
                model.needsYou.pendingWork = nil
            }
        }
        if let error {
            sending[key] = nil
            // Card A3003: an item of Chief that the host no longer lists was answered elsewhere: the host refused this
            // answer for that alone. It is dropped, and the item is gone.
            if case .chief = sent.entry {
                read()
                if !state.chief.contains(where: { $0.id == key }) {
                    notes[key] = nil
                    if model.needsYou.picked == key { model.needsYou.picked = nil }
                    model.objectWillChange.send()
                    return
                }
            }
            if case .chief(let chief) = sent.entry, chief.current != nil {
                // A lost reply does not prove the answer was never sent.
                refuse(key, error)
            } else {
                failed[key] = error
            }
            model.restartNeedsYouDelays()
        } else {
            sending[key] = nil
            cancelNote(key)
            receipt?()
            if case .test(let test) = sent.entry {
                let workspace = NeedsYouStageRow.key(test.hostID, test.workspaceID)
                answered[key] = (workspace, state.progress[workspace]?.updatedMs ?? 0, test.current)
            }
            if case .chief(let chief) = sent.entry { answeredChief[key] = chief.card }
            // One line for each answer: an item answered twice today ("Does not work", then "Works") has two.
            done.insert(NeedsYouDone(id: "\(key)#\(sent.tag)", title: sent.entry.title, how: sent.how, at: sent.at,
                                     localTest: sent.localTest), at: 0)
        }
        let hosts = source.hosts()
        read(hosts: hosts)
        if error == nil { advance(sent, in: model, hosts: hosts) }
        model.objectWillChange.send()
    }

    // Drawing a disclosure must not hit-test the hosting view while SwiftUI is laying it out.
    // The page's cover watcher supplies the passive state. Actions also check the live hit targets.
    func visibleDashboard(in model: DashboardModel) -> DashboardController? {
        guard model.page == .needsYou, !model.needsYou.windowHidden, !model.needsYou.cover.covered,
              let owner = model.owner, !owner.root.hasSheet, !owner.palette.isOpen, !owner.chief.isOn,
              let dashboard = owner.dashboard, dashboard.isInHome || dashboard.isInFront, dashboard.allowsPresentationAction,
              let window = dashboard.presentationWindow, window.attachedSheet == nil,
              !dashboard.view.isHiddenOrHasHiddenAncestor else { return nil }
        return dashboard
    }

    func answerPlacement(in model: DashboardModel) -> UUID? {
        guard let dashboard = visibleDashboard(in: model), !PageCover.isCovered(dashboard.view) else { return nil }
        return dashboard.placement
    }

    private func advance(_ sent: Sending, in model: DashboardModel, hosts: [WorkHost]) {
        guard let pending = model.needsYou.pendingWork, pending.tag == sent.tag,
              pending.position.id == sent.entry.id, model.needsYou.picked == sent.entry.id,
              pending.position.project == model.needsYou.projectID, answerPlacement(in: model) == pending.placement,
              model.registeredApp()?.dashboardGeneration(pending.host) == pending.generation,
              Self.kept[ObjectIdentifier(model)]?.work === self else { return }
        let position = pending.position
        let projects = NeedsYouProjects(hosts)
        if let scope = position.project, !projects.choices.contains(where: { $0.id == scope }) { return }
        let rows = projects.filter(NeedsYouEntry.all(model: model, work: self), projectID: position.project, kind: position.kind).rows
        guard rows.contains(where: { $0.stillShows(position.next) }) else { return }
        model.needsYou.picked = position.next.id
        model.needsYou.advancedWork = done.first?.id
    }

    /// The fixture's picture of an answer on its way: `entry` is pinned in front with "Sending…", and no host answers.
    func showSending(_ entry: NeedsYouEntry, how: String) {
        guard let model else { return }
        tag += 1
        sending[entry.id] = Sending(entry: entry, place: place(of: entry), how: how, at: model.clock(), tag: tag)
        model.needsYou.picked = entry.id
    }

    /// The place of a line in its group now.
    private func place(of entry: NeedsYouEntry) -> Int {
        switch entry {
        case .test(let test): tests.firstIndex { $0.id == test.id } ?? tests.count
        case .todo(let todo): todos.firstIndex { $0.id == todo.id } ?? todos.count
        case .chief(let item): chief.firstIndex { $0.id == item.id } ?? chief.count
        case .agent: 0
        }
    }

    private func refuse(_ key: String, _ text: String) {
        model?.objectWillChange.send()
        model?.needsYou.refusal = (key, text)
    }

    /// "Works", "Does not work: the chart stays empty", "Later, back in 12 h": what "Done today" says of an answer.
    static func how(_ answer: BNTestAnswer, note: String) -> String {
        switch answer {
        case .works: return "Works"
        case .doesNotWork:
            let line = note.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? ""
            return line.isEmpty ? "Does not work" : "Does not work: \(line)"
        case .later: return "Later, back in \(NeedsYouWords.span(Limits.testLaterFor))"
        case .open, .unspecified, .UNRECOGNIZED: return "Open again"
        }
    }

    /// `text` cut to at most `max` bytes of UTF-8, at a character boundary.
    static func cut(_ text: String, toBytes max: Int) -> String {
        guard text.utf8.count > max else { return text }
        var out = ""
        var bytes = 0
        for character in text {
            let size = String(character).utf8.count
            guard bytes + size <= max else { break }
            out.append(character)
            bytes += size
        }
        return out
    }

    // MARK: The links

    /// The link of a test: its page in the browser (a full address as it is, a path through the forward of its
    /// workspace's port), or its workspace's dev server started.
    func open(_ test: NeedsYouTest) {
        let key = test.id
        linkError[key] = nil
        switch test.link {
        case .address(let url, _):
            source.openAddress(url)
        case .page(let path, let port):
            let source = source
            Task { [weak self] in
                let error = await source.openPage(test.hostID, test.workspaceID, port, path)
                self?.linkError[key] = error
            }
        case .start:
            guard !starting.contains(key) else { return }
            starting.insert(key)
            let source = source
            Task { [weak self] in
                let error = await source.startDevServer(test.hostID, test.workspaceID)
                self?.starting.remove(key)
                self?.linkError[key] = error
            }
        case .none, .held:
            break
        }
    }

    /// Card A3003. Opens the PR of an item of Chief in the browser. Card A3012: only an address that
    /// `ChiefLinks` takes (https, a host, no user); any other opens nothing.
    func openAddress(_ address: String) {
        guard let link = ChiefLinks.pullRequest(address) else { return }
        source.openAddress(link.url)
    }

    /// Card A3003. Shows the plan of a test of Chief on the page "Plans".
    func openPlan(_ chief: NeedsYouChief) {
        guard !chief.item.planID.isEmpty else { return }
        source.openPlan(chief.hostID, chief.item.planID)
    }

    /// The review bar gets the live checks when the workspace opens. Only that bar can send a prompt.
    func review(_ row: NeedsYouStageRow) {
        guard row.review != nil else { return }
        refresh()
        guard state.stages.contains(where: { $0.rows.contains(row) }) else { return }
        model?.leaveHome()
        source.openWorkspace(row.hostID, row.workspaceID)
    }

    /// Opens a workspace: its first chat, as a click on its agent does; else the workspace alone.
    func openWorkspace(_ hostID: String, _ workspaceID: String) {
        if let model, let lead = model.state.leads.first(where: { $0.hostID == hostID && $0.workspaceID == workspaceID }) {
            model.openChat(lead)
        } else {
            model?.leaveHome()
            source.openWorkspace(hostID, workspaceID)
        }
    }

    // MARK: Which store a Dashboard reads

    private struct Kept {
        weak var model: DashboardModel?
        let work: NeedsYouWork
    }

    private static var kept: [ObjectIdentifier: Kept] = [:]

    /// What a Dashboard reads before its window is the app's: nothing.
    static let empty = NeedsYouWork(model: nil, source: .none)

    /// A test's store for `model`'s page.
    static func register(_ work: NeedsYouWork, for model: DashboardModel) {
        kept = kept.filter { $0.value.model != nil }
        kept[ObjectIdentifier(model)] = Kept(model: model, work: work)
    }

    /// The store of `model`'s page: the one registered for it; else, for the window whose Dashboard it is, the app's
    /// when that window is the real app's (`DashboardModel.registeredApp`), or the fixture's sample, only where the
    /// model says it is the fixture's (card A974). Nil until then, and that nil is never kept: the app may come later.
    static func of(_ model: DashboardModel) -> NeedsYouWork? {
        if let kept = kept[ObjectIdentifier(model)], kept.model === model { return kept.work }
        let owner = NSApplication.shared.windows.lazy.compactMap { $0.windowController as? DockWindowController }.first { $0.dashboard?.model === model }
        guard let work = owner?.work else { return nil }
        let store: NeedsYouWork
        // Card A3003. A plan opens through the window, as `ChiefActions.showPlan` asks it.
        let openPlan: @MainActor (String, String) -> Void = { [weak owner] _, planID in owner?.showPlan(ChiefPlanSender(planID: planID)) }
        if let app = model.registeredApp(), app.work === work {
            var source = NeedsYouWorkSource.app(app)
            source.openPlan = openPlan
            store = NeedsYouWork(model: model, source: source)
        } else if model.isFixture, let owner {
            var source = NeedsYouChiefSample.source(A1712Fixture.source(work: work), window: owner)
            source.openPlan = openPlan
            store = NeedsYouWork(model: model, source: source)
            A1712Fixture.show(A1712Fixture.choice(), in: store, model: model)
            NeedsYouChiefSample.show(A1712Fixture.choice(), in: store, model: model)
        } else {
            return nil
        }
        register(store, for: model)
        return store
    }
}

extension DashboardModel {
    /// Card A1712. The count of the "Needs you" page (CONTRACTS-17.md 10.4): the agents that need you, as the status
    /// bar counts them, with the test items and the to-dos; card A3003: and Chief's items.
    var needsYouPageCount: Int {
        waitingCount + (NeedsYouWork.of(self)?.count ?? 0)
    }

    /// Card A1712. The line in front: the one pinned there (picked, or drawn in front first), else the first.
    func needsYouFrontEntry(in entries: [NeedsYouEntry]) -> NeedsYouEntry? {
        entries.first { $0.id == needsYou.picked } ?? entries.first
    }
}
