import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A1712: "Needs you" with To test, To do and the workspaces by
// stage (CONTRACTS-17.md 10). The scripted hosts of A959 (agents that ask and
// fail) get the progress of part 17: test items in three workspaces of the
// first machine (a path whose dev server listens, a full address, a path of a
// workspace that moves) and one of the second (a path where nothing
// listens), answered ones that do not show, a workspace whose setup failed,
// and a machine that needs an update. The list, its order and its words; the
// links; each answer sends `answer_test_item` to a scripted host only after
// the A959 delay, and stays pinned in front with "Sending…" until the host
// answers; a changed item sends nothing; a refused answer comes back with its
// error; "Try again" and "Update…"; the stages; and pictures of the fixture.
// Never on the screen.

/// The machine that needs an update in these tests.
private let a1712StaleMachine = "machine-work"

/// A test item of `.context/review.json`, as the engine gives it.
func a1712Item(
    _ id: String, _ title: String, url: String, answer: BNTestAnswer = .open, steps: [String] = ["Open it.", "Click Save."],
    expect: String = "It saves."
) -> BNTestItem {
    var item = BNTestItem()
    item.id = id
    item.title = title
    item.url = url
    item.steps = steps
    item.expect = expect
    item.answer = answer
    return item
}

/// The progress of a workspace, as the engine gives it.
func a1712Progress(
    _ workspaceID: String, _ stage: BNWorkspaceStage, _ waits: BNWaitsOn, next: String, tests: [BNTestItem] = [], idleMinutes: UInt64 = 0,
    left: [(String, BNLeftState)] = [("agent_done", .done), ("merge", .notDone)], updated: UInt64 = a959NowMs
) -> BNWorkspaceProgress {
    var progress = BNWorkspaceProgress()
    progress.workspaceID = workspaceID
    progress.stage = stage
    progress.waitsOn = waits
    progress.next = next
    progress.tests = tests
    progress.idleSinceMs = waits == .idle ? a959NowMs - idleMinutes * 60_000 : 0
    progress.updatedMs = updated
    progress.left = left.map { id, state in
        var row = BNLeftRow()
        row.id = id
        row.state = state
        return row
    }
    return progress
}

/// The hosts a test changes: the scripted hosts of A959, with the progress of part 17.
@MainActor
final class A1712Hosts {
    var hosts: [WorkHost] = []

    /// Changes the progress of a workspace of the first machine; the engine's next one is newer.
    func change(_ workspaceID: String, _ change: (inout BNWorkspaceProgress) -> Void) {
        guard var progress = hosts[0].work.progress[workspaceID] else { return }
        change(&progress)
        progress.updatedMs += 1000
        hosts[0].work.progress[workspaceID] = progress
    }
}

/// What the page asked of the app beside its commands.
@MainActor
final class A1712Spy {
    var opened: [String] = []
    var started: [String] = []
    var workspaces: [String] = []
    var updates: [String] = []
}

/// The A959 hosts with: on the first machine, "Alpha" (created first: `/signup` whose dev server listens on 4100, and
/// an item that works already), "Beta" (a full address, and an item set aside for later), "Moving" (a path of a
/// workspace that moves), "Gone" (moved away: its item is the other host's), "Failing" (its setup failed); on the
/// second, "Gamma" (a path where nothing listens).
@MainActor
func a1712Hosts(_ chips: [HostChip], _ box: A959States) -> [WorkHost] {
    var hosts = a959Hosts(chips, box)
    for (index, id) in ["w-alpha", "w-beta", "w-move", "w-gone"].enumerated() {
        if let at = hosts[0].work.workspaces.firstIndex(where: { $0.workspaceID == id }) { hosts[0].work.workspaces[at].createdMs = UInt64(index + 1) }
    }
    var failing = a959Workspace("w-fail", "Failing", state: .failed)
    failing.step = .shared
    failing.error.message = "git tracks data/cache"
    failing.createdMs = 9
    hosts[0].work.workspaces.append(failing)
    hosts[0].work.progress = [
        "w-alpha": a1712Progress(
            "w-alpha", .inReview, .you, next: "next: you test Sign up with a new email",
            tests: [a1712Item("signup", "Sign up with a new email", url: "/signup"), a1712Item("old", "Already tested", url: "/old", answer: .works)],
            left: [("agent_done", .done), ("tested", .notDone), ("merge", .notDone)]),
        "w-beta": a1712Progress(
            "w-beta", .readyToMerge, .you, next: "next: you merge",
            tests: [
                a1712Item("pricing", "Look at the pricing page on the preview", url: "https://preview.example.com/pricing"),
                a1712Item("aside", "Set aside", url: "/aside", answer: .later),
            ]),
        "w-move": a1712Progress("w-move", .building, .working, next: "next: the agent finishes", tests: [a1712Item("moving", "Try the moving page", url: "/move")]),
        "w-gone": a1712Progress("w-gone", .building, .working, next: "next: the agent finishes", tests: [a1712Item("gone", "Not here", url: "/gone")]),
    ]
    if let at = hosts[1].work.workspaces.firstIndex(where: { $0.workspaceID == "w-gamma" }) { hosts[1].work.workspaces[at].createdMs = 5 }
    hosts[1].work.progress = [
        "w-gamma": a1712Progress("w-gamma", .idea, .idle, next: "next: open the PR", tests: [a1712Item("gamma", "Open the new gamma page", url: "/gamma")], idleMinutes: 90)
    ]
    return hosts
}

/// The bench: the A959 window on `a1712Hosts`, its Dashboard on "Needs you", with a store of this card that reads the
/// hosts of `hosts`, sends its commands to `connection`, and tells `spy` what else it asked.
@MainActor
struct A1712Bench {
    let window: FixtureDock
    let dashboard: DashboardController
    let work: NeedsYouWork
    let hosts: A1712Hosts
    let spy: A1712Spy

    var model: DashboardModel { dashboard.model }

    init(_ box: A959States, connection: Connection? = nil) throws {
        let hosts = A1712Hosts()
        let (window, dashboard) = try a959Window(box) { chips, box in
            hosts.hosts = a1712Hosts(chips, box)
            return hosts.hosts
        }
        let spy = A1712Spy()
        let source = NeedsYouWorkSource(
            hosts: { hosts.hosts },
            machines: {
                [
                    NeedsYouMachine(id: "home", name: "Home Mac", needsUpdate: false, reason: ""),
                    NeedsYouMachine(id: a1712StaleMachine, name: "Work Mac", needsUpdate: true, reason: "Update Bastion on Work Mac."),
                ]
            },
            ports: { _, workspaceID in
                guard workspaceID == "w-alpha" else { return [] }
                var port = BNListeningPort()
                port.port = 4100
                port.command = "next-server"
                return [port]
            },
            run: { _, command in await NeedsYouWorkSource.run(command, on: connection) },
            openPage: { _, workspaceID, port, path in
                spy.opened.append("\(workspaceID) \(port)\(path)")
                return nil
            },
            openAddress: { spy.opened.append($0.absoluteString) },
            startDevServer: { _, workspaceID in
                spy.started.append(workspaceID)
                return nil
            },
            openWorkspace: { _, workspaceID in spy.workspaces.append(workspaceID) },
            update: { spy.updates.append($0) })
        let work = NeedsYouWork(model: dashboard.model, source: source)
        NeedsYouWork.register(work, for: dashboard.model)
        dashboard.model.objectWillChange.send()
        window.root.layoutSubtreeIfNeeded()
        self.window = window
        self.dashboard = dashboard
        self.work = work
        self.hosts = hosts
        self.spy = spy
    }

    /// The entries of the page, as it lists them now.
    var entries: [NeedsYouEntry] { NeedsYouEntry.all(model: model, work: work) }

    func test(_ hostID: String, _ workspaceID: String, _ itemID: String) throws -> NeedsYouTest {
        try #require(work.tests.first { $0.id == NeedsYouKey.test(hostID, workspaceID, itemID) })
    }

    /// The line `key` brought in front, drawn there, wholly in view, and in front past its delay (the clock moved by a
    /// second): as the owner sees it before a click.
    func front(_ key: String, _ box: A959States) async throws {
        let model = model
        let window = window
        model.pickNeedsYou(key)
        try await waitUntil(
            "\(key) is drawn in front: shown \(model.needsYou.shownSince[key] != nil) seen \(model.needsYou.seen[key].map { Array($0.keys) } ?? []) viewport \(model.needsYou.viewport) front \(model.needsYouFrontEntry(in: entries)?.id ?? "none") picked \(model.needsYou.picked ?? "none")",
            seconds: 30
        ) {
            window.root.layoutSubtreeIfNeeded()
            return model.needsYou.shownSince[key] != nil && model.needsYou.seen[key]?.count == 2 && model.needsYou.viewport != .zero
        }
        try await a959ScrollIntoView(window, dashboard, key)
        box.advance(1)
    }

    /// Lays the page out until `done` holds.
    func until(_ what: String, _ done: @MainActor () -> Bool) async throws {
        let window = window
        try await waitUntil(what, seconds: 30) {
            window.root.layoutSubtreeIfNeeded()
            return done()
        }
    }
}

/// The `answer_test_item`s the host got: workspace, item, answer, and the note when there is one.
func a1712Answers(_ host: A929Host) async -> [String] {
    await host.host.commands.compactMap { command -> String? in
        guard case .answerTestItem(let answer)? = command.body else { return nil }
        return "\(answer.workspaceID) \(answer.itemID) \(answer.answer)\(answer.note.isEmpty ? "" : " \(answer.note)")"
    }
}

/// The page's view alone, drawn as the window shows it, into `/tmp/a1712-shots/test-<name>.png`; the share of its
/// pixels that are not its ground.
@MainActor
func a1712Draw(_ bench: A1712Bench, _ name: String) throws -> Double {
    let view = bench.dashboard.view
    let png = try Snapshotter.png(of: view, size: view.bounds.size)
    let folder = URL(fileURLWithPath: "/tmp/a1712-shots", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try png.write(to: folder.appendingPathComponent("test-\(name).png"))
    return inkShare(of: png, background: bench.model.look.tokens.work.color())
}

// MARK: - The list

@MainActor @Test func a1712_toTestComesAfterTheAgentsTheOldestFirstThenToDoAndThePageCountsThem() async throws {
    let box = A959States()
    let bench = try A1712Bench(box)
    let model = bench.model
    let home = model.state.leads.first { $0.workspaceID == "w-alpha" }?.hostID ?? ""
    let other = model.state.leads.first { $0.workspaceID == "w-gamma" }?.hostID ?? ""
    // The agents of A959 first, as that card lists them; then each OPEN test item, the oldest workspace first (an item
    // that works or is set aside does not show, nor one of a workspace that moved away); then the to-dos.
    let ids = bench.entries.map(\.id)
    #expect(Array(ids.prefix(7)) == model.needsYouItems.map(\.id))
    #expect(
        Array(ids.dropFirst(7)) == [
            NeedsYouKey.test(home, "w-alpha", "signup"), NeedsYouKey.test(home, "w-beta", "pricing"), NeedsYouKey.test(home, "w-move", "moving"),
            NeedsYouKey.test(other, "w-gamma", "gamma"), NeedsYouKey.setup(home, "w-fail"), NeedsYouKey.update(a1712StaleMachine),
        ])
    // Each with its workspace and project, and the way to its page.
    let signup = try bench.test(home, "w-alpha", "signup")
    #expect(signup.workspace == "Alpha" && signup.project == "App" && signup.title == "Sign up with a new email")
    #expect(signup.link == .page(path: "/signup", port: 4100))
    let pricing = try bench.test(home, "w-beta", "pricing")
    #expect(pricing.link == .address(try #require(URL(string: "https://preview.example.com/pricing")), shown: "preview.example.com/pricing"))
    #expect(try bench.test(home, "w-move", "moving").link == .held(path: "/move"))
    #expect(try bench.test(other, "w-gamma", "gamma").link == .start(path: "/gamma"))
    // The to-dos, in their words.
    let todos = bench.work.todos
    #expect(todos.map(\.title) == ["The setup of Failing failed", "Work Mac needs an update"])
    #expect(todos.first?.kind == .setup(workspaceID: "w-fail", cause: "Linking shared folders: git tracks data/cache"))
    #expect(todos.last?.kind == .update(reason: "Update Bastion on Work Mac."))
    // The head of the list, and the page's count: what waits, the tests and the to-dos too.
    let waiting = model.needsYouItems.filter(\.waits).count
    let failed = model.needsYouItems.count - waiting
    #expect(NeedsYouWords.head(waiting: waiting, failed: failed, more: 6) == ("Five agents need you.", "Two agents failed. Six more things can wait."))
    #expect(NeedsYouWords.head(waiting: 0, failed: 0, more: 1) == ("No agent needs you.", "One thing can wait."))
    #expect(NeedsYouWords.head(waiting: 2, failed: 0, more: 0) == ("Two agents need you.", "Nothing else waits."))
    #expect(model.needsYouPageCount == model.waitingCount + 6)
    // A new item of the oldest workspace came after the others: it is the newest to the page, so it goes last.
    box.advance(60)
    bench.hosts.change("w-alpha") { $0.tests.append(a1712Item("login", "Log in with the new account", url: "/login")) }
    bench.work.refresh()
    #expect(bench.work.tests.map(\.item.id) == ["signup", "pricing", "moving", "gamma", "login"])
    // Drawn: the list with its groups, and the agents' item in front.
    try await bench.until("the page is drawn") { bench.model.needsYou.viewport != .zero }
    let ink = try a1712Draw(bench, "list")
    #expect(ink > 0.02 && ink < 0.6, "\(ink)")
}

@MainActor @Test func a1712_theLinkOpensAFullAddressAsItIsAPathThroughItsPortOrStartsTheDevServer() async throws {
    let box = A959States()
    let bench = try A1712Bench(box)
    let home = try #require(bench.model.state.leads.first { $0.workspaceID == "w-alpha" }?.hostID)
    let other = try #require(bench.model.state.leads.first { $0.workspaceID == "w-gamma" }?.hostID)
    bench.work.open(try bench.test(home, "w-beta", "pricing"))
    bench.work.open(try bench.test(home, "w-alpha", "signup"))
    bench.work.open(try bench.test(other, "w-gamma", "gamma"))
    // A workspace that moves opens nothing.
    bench.work.open(try bench.test(home, "w-move", "moving"))
    try await bench.until("the link and the start") { bench.spy.opened.count == 2 && bench.spy.started.count == 1 }
    #expect(bench.spy.opened == ["https://preview.example.com/pricing", "w-alpha 4100/signup"])
    #expect(bench.spy.started == ["w-gamma"])
    // The address of a path on this Mac's forward, its characters escaped where they must be.
    #expect(NeedsYouWorkSource.address(port: 41070, path: "/admin?tab=charts")?.absoluteString == "http://localhost:41070/admin?tab=charts")
    #expect(NeedsYouWorkSource.address(port: 41070, path: "/a page")?.absoluteString == "http://localhost:41070/a%20page")
    // The words of a full address's button: its path, else its domain.
    let url = try #require(URL(string: "https://preview.example.com"))
    #expect(NeedsYouLink.label(url, shown: "preview.example.com") == "preview.example.com")
    #expect(NeedsYouLink.label(try #require(URL(string: "https://preview.example.com/a%20b")), shown: "") == "/a b")
    // Pictures: a path whose dev server listens, and one where nothing does.
    try await bench.front(NeedsYouKey.test(home, "w-alpha", "signup"), box)
    _ = try a1712Draw(bench, "test-open")
    try await bench.front(NeedsYouKey.test(other, "w-gamma", "gamma"), box)
    _ = try a1712Draw(bench, "test-start")
}

@MainActor @Test func a1712_onlyAWorkspaceTheHostListsAndThatIsNotArchivedShowsNeverAProgressAlone() throws {
    let box = A959States()
    let bench = try A1712Bench(box)
    let home = bench.hosts.hosts[0].chip.id
    func set(_ workspaceID: String, _ state: BNWorkspaceState) {
        guard let at = bench.hosts.hosts[0].work.workspaces.firstIndex(where: { $0.workspaceID == workspaceID }) else { return }
        bench.hosts.hosts[0].work.workspaces[at].state = state
    }
    // Archived while the app was connected: no event clears its progress, which stays in `WorkState.progress`.
    set("w-beta", .archived)
    // On its way to the archive.
    set("w-alpha", .archiving)
    // A progress of a workspace the host does not list at all.
    bench.hosts.hosts[0].work.progress["w-unknown"] = a1712Progress(
        "w-unknown", .readyToMerge, .you, next: "next: you merge", tests: [a1712Item("ghost", "Not a workspace", url: "/ghost")])
    bench.work.refresh()
    let gone: Set<String> = ["w-alpha", "w-beta", "w-unknown"]
    #expect(!bench.work.tests.contains { gone.contains($0.workspaceID) })
    #expect(!bench.work.state.stages.flatMap(\.rows).contains { gone.contains($0.workspaceID) })
    #expect(bench.work.progress(home, "w-beta") == nil && bench.work.progress(home, "w-unknown") == nil)
    #expect(bench.work.tests.map(\.item.id) == ["moving", "gamma"])
    #expect(NeedsYouWorkState.counts(a959Workspace("w", "W", state: .restoring)) == false)
    // Restored: it shows again.
    set("w-beta", .ready)
    bench.work.refresh()
    #expect(bench.work.tests.contains { $0.workspaceID == "w-beta" })
}

// MARK: - The answers

@MainActor @Test func a1712_worksGoesOnlyAfterTheDelayAndStaysPinnedInFrontWithSendingUntilTheHostAnswers() async throws {
    let box = A959States()
    let host = try await A929Host()
    let bench = try A1712Bench(box, connection: host.connection)
    let model = bench.model
    let work = bench.work
    do {
        let home = try #require(model.state.leads.first { $0.workspaceID == "w-alpha" }?.hostID)
        let key = NeedsYouKey.test(home, "w-alpha", "signup")
        // Drawn in front, but not yet for the delay: a click sends nothing, and says why.
        model.pickNeedsYou(key)
        try await bench.until("the card is drawn") { model.needsYou.shownSince[key] != nil }
        let drawn = try bench.test(home, "w-alpha", "signup")
        #expect(!work.answer(drawn, .works))
        #expect(model.needsYou.refusal?.text == NeedsYouWork.notYet)
        try await bench.front(key, box)
        // Past its delay, in view: "Works" goes, and the host holds its answer.
        await host.host.hold { if case .answerTestItem? = $0.body { true } else { false } }
        #expect(work.answer(try bench.test(home, "w-alpha", "signup"), .works))
        try await a35Until("the host got the answer") { await a1712Answers(host) == ["w-alpha signup works"] }
        // Sending: its card says so, its buttons are off, and a second click sends nothing more.
        #expect(work.sending[key] != nil)
        #expect(!model.needsYouArmed(key) || work.sending[key] != nil)
        #expect(!work.answer(drawn, .works))
        bench.window.root.layoutSubtreeIfNeeded()
        _ = try a1712Draw(bench, "sending")
        // The host takes it from its list before it answers (its progress comes first), and a new item comes: the
        // answered one stays in its place, in front.
        bench.hosts.change("w-alpha") { progress in
            progress.tests[0].answer = .works
            progress.tests.append(a1712Item("login", "Log in", url: "/login"))
        }
        work.refresh()
        #expect(work.tests.first?.id == key)
        #expect(model.needsYouFrontEntry(in: bench.entries)?.id == key)
        // The host answers: the item goes to "Done today", and the next one comes in front.
        let next = NeedsYouEntry.next(after: key, in: bench.entries)
        #expect(next == NeedsYouKey.test(home, "w-beta", "pricing"))
        await host.host.release()
        try await a35Until("the answer is done") { work.sending.isEmpty }
        #expect(!work.tests.contains { $0.id == key })
        #expect(work.doneToday.map(\.how) == ["Works"])
        #expect(model.doneWords(try #require(work.doneToday.first)).hasPrefix("Works, by you at 2:2"))
        #expect(model.needsYou.picked == next)
        bench.window.root.layoutSubtreeIfNeeded()
        _ = try a1712Draw(bench, "done")
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a1712_doesNotWorkSendsItsNoteAndLaterSendsLater() async throws {
    let box = A959States()
    let host = try await A929Host()
    let bench = try A1712Bench(box, connection: host.connection)
    let work = bench.work
    do {
        let home = try #require(bench.model.state.leads.first { $0.workspaceID == "w-alpha" }?.hostID)
        let signup = NeedsYouKey.test(home, "w-alpha", "signup")
        try await bench.front(signup, box)
        // "Does not work" with no note sends nothing: the note goes to the agent.
        #expect(!work.answer(try bench.test(home, "w-alpha", "signup"), .doesNotWork, note: "  \n"))
        #expect(bench.model.needsYou.refusal?.text == NeedsYouWork.noNote)
        // "Does not work" opens the note field above the buttons: they moved, so they wait their delay again.
        #expect(bench.model.needsYouArmed(signup))
        work.notes[signup] = "The button stays grey.\nAfter a reload too."
        try await bench.until("the buttons moved and wait again") { !bench.model.needsYouArmed(signup) }
        _ = try a1712Draw(bench, "note")
        try await bench.front(signup, box)
        #expect(work.answer(try bench.test(home, "w-alpha", "signup"), .doesNotWork, note: work.notes[signup] ?? ""))
        try await a35Until("the note") { await a1712Answers(host).count == 1 }
        try await a35Until("its answer is done") { work.sending.isEmpty }
        #expect(work.notes[signup] == nil, "the note went with its answer")
        // "Later" of the next one.
        let pricing = NeedsYouKey.test(home, "w-beta", "pricing")
        try await bench.front(pricing, box)
        #expect(work.answer(try bench.test(home, "w-beta", "pricing"), .later))
        try await a35Until("the later") { await a1712Answers(host).count == 2 }
        #expect(
            await a1712Answers(host) == [
                "w-alpha signup doesNotWork The button stays grey.\nAfter a reload too.", "w-beta pricing later",
            ])
        try await a35Until("both are done") { work.sending.isEmpty }
        #expect(work.doneToday.map(\.how) == ["Later, back in 12 h", "Does not work: The button stays grey."])
        // A note is cut at a character boundary to TEST_NOTE_MAX_BYTES.
        let long = String(repeating: "é", count: Limits.testNoteMaxBytes)
        #expect(NeedsYouWork.cut(long, toBytes: Limits.testNoteMaxBytes).utf8.count == Limits.testNoteMaxBytes)
        #expect(NeedsYouWork.cut("abé", toBytes: 3) == "ab")
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a1712_anItemThatChangedOrWasAnsweredElsewhereUnderTheClickSendsNothing() async throws {
    let box = A959States()
    let host = try await A929Host()
    let bench = try A1712Bench(box, connection: host.connection)
    let work = bench.work
    do {
        let home = try #require(bench.model.state.leads.first { $0.workspaceID == "w-alpha" }?.hostID)
        let key = NeedsYouKey.test(home, "w-alpha", "signup")
        try await bench.front(key, box)
        let drawn = try bench.test(home, "w-alpha", "signup")
        // The agent wrote the file again under the click: other steps, the same item.
        bench.hosts.change("w-alpha") { $0.tests[0].steps = ["Open it.", "Click Delete."] }
        #expect(!work.answer(drawn, .works))
        #expect(bench.model.needsYou.refusal?.text == NeedsYouWork.changed)
        // Answered on the phone: it is gone.
        let pricing = NeedsYouKey.test(home, "w-beta", "pricing")
        try await bench.front(pricing, box)
        let shown = try bench.test(home, "w-beta", "pricing")
        bench.hosts.change("w-beta") { $0.tests[0].answer = .works }
        #expect(!work.answer(shown, .works))
        #expect(bench.model.needsYou.refusal?.text == NeedsYouWork.changed)
        #expect(await a1712Answers(host).isEmpty)
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a1712_anAnswerTheHostRefusesComesBackWithItsErrorAndWaitsItsDelayAgain() async throws {
    let box = A959States()
    let host = try await A929Host()
    await host.host.set { command in
        guard case .answerTestItem? = command.body else { return nil }
        return a35Error(.notFound, "no such test item")
    }
    let bench = try A1712Bench(box, connection: host.connection)
    let work = bench.work
    do {
        let home = try #require(bench.model.state.leads.first { $0.workspaceID == "w-alpha" }?.hostID)
        let key = NeedsYouKey.test(home, "w-alpha", "signup")
        try await bench.front(key, box)
        #expect(work.answer(try bench.test(home, "w-alpha", "signup"), .works))
        try await a35Until("the refusal") { work.failed[key] != nil }
        #expect(work.failed[key] == "no such test item")
        #expect(work.sending.isEmpty && work.doneToday.isEmpty)
        // Its card is back, in front, with the error, and takes a click only after its delay again.
        #expect(bench.model.needsYouFrontEntry(in: bench.entries)?.id == key)
        #expect(!bench.model.needsYouArmed(key))
        // Once its delay has passed again (the error above its buttons moved them, which starts it again), it is armed.
        try await bench.until("armed again") {
            if !bench.model.needsYouArmed(key) { box.advance(1) }
            return bench.model.needsYouArmed(key)
        }
        _ = try a1712Draw(bench, "refused")
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a1712_anItemTheHostTookStaysOutUntilItsWorkspacesNextProgress() async throws {
    let box = A959States()
    let host = try await A929Host()
    let bench = try A1712Bench(box, connection: host.connection)
    let work = bench.work
    do {
        let home = try #require(bench.model.state.leads.first { $0.workspaceID == "w-alpha" }?.hostID)
        let key = NeedsYouKey.test(home, "w-alpha", "signup")
        try await bench.front(key, box)
        // The host answers `done` before its new progress comes (PROGRESS_EVERY): the item does not come back.
        #expect(work.answer(try bench.test(home, "w-alpha", "signup"), .works))
        try await a35Until("done") { work.sending.isEmpty }
        work.refresh()
        #expect(!work.tests.contains { $0.id == key })
        // The next progress of its workspace says it is open again (the agent wrote it again): it is back.
        bench.hosts.change("w-alpha") { $0.tests[0].title = "Sign up with a new email, again" }
        work.refresh()
        #expect(work.tests.contains { $0.id == key })
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - To do

@MainActor @Test func a1712_tryAgainSendsRetryWorkspaceAndUpdateOpensAddAMachine() async throws {
    let box = A959States()
    let host = try await A929Host()
    let bench = try A1712Bench(box, connection: host.connection)
    let work = bench.work
    do {
        let home = try #require(bench.model.state.leads.first { $0.workspaceID == "w-alpha" }?.hostID)
        let setup = NeedsYouKey.setup(home, "w-fail")
        try await bench.front(setup, box)
        _ = try a1712Draw(bench, "todo-setup")
        // A picture lays the view out again, which moves it: its card waits its delay again (card A959e).
        try await bench.front(setup, box)
        let drawn = try #require(work.todos.first { $0.id == setup })
        #expect(work.retry(drawn))
        try await a35Until("the retry") {
            await host.host.commands.contains { if case .retryWorkspace(let retry)? = $0.body { retry.workspaceID == "w-fail" } else { false } }
        }
        try await a35Until("done") { work.sending.isEmpty }
        #expect(work.doneToday.map(\.how) == ["Tried again"])
        // "Open the workspace": a workspace with no chat is shown alone.
        work.openWorkspace(home, "w-fail")
        #expect(bench.spy.workspaces == ["w-fail"])
        // "Update…" waits the card's delay, then opens "Add a machine".
        let update = NeedsYouKey.update(a1712StaleMachine)
        let machine = try #require(work.todos.first { $0.id == update })
        bench.model.pickNeedsYou(update)
        try await bench.until("its card is drawn") { bench.model.needsYou.shownSince[update] != nil }
        #expect(!work.update(machine))
        try await bench.front(update, box)
        _ = try a1712Draw(bench, "todo-update")
        try await bench.front(update, box)
        #expect(work.update(machine))
        #expect(bench.spy.updates == [a1712StaleMachine])
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - Workspaces by stage

@MainActor @Test func a1712_workspacesByStageInTheirOrderWithTheirNextLineAndIdleOnesLateInAmber() async throws {
    let box = A959States()
    let bench = try A1712Bench(box)
    let stages = bench.work.state.stages
    // Ready to merge, then In review, Building and Idea (none is ready for a PR); the workspace that moved away is out.
    #expect(stages.map(\.stage) == [.readyToMerge, .inReview, .building, .idea])
    #expect(stages.map { $0.rows.map(\.name) } == [["Beta"], ["Alpha"], ["Moving"], ["Gamma"]])
    #expect(NeedsYouStages.summary(stages) == "Four workspaces. Two wait on you.")
    // Their words.
    let now = bench.model.nowMs
    let gamma = try #require(stages.last?.rows.first?.progress)
    #expect(NeedsYouStageWords.isLate(gamma, nowMs: now))
    #expect(NeedsYouStageWords.waits(gamma, nowMs: now) == "Idle for 1 h 30 min")
    #expect(!NeedsYouStageWords.isLate(a1712Progress("w", .idea, .idle, next: "", idleMinutes: 59), nowMs: now))
    let alpha = try #require(stages[1].rows.first?.progress)
    #expect(NeedsYouStageWords.line(alpha) == "In review · 2 left · next: you test Sign up with a new email")
    #expect(NeedsYouStageWords.line(a1712Progress("w", .readyToMerge, .nobody, next: "", left: [("merge", .done)])) == "Ready to merge · nothing left")
    #expect(NeedsYouStageWords.waits(alpha, nowMs: now) == "Waits on you")
    #expect(NeedsYouStageWords.order.map(NeedsYouStageWords.name) == ["Ready to merge", "Ready for PR", "In review", "Building", "Idea"])
    // A click opens the workspace at its chat.
    let row = try #require(stages[1].rows.first)
    bench.work.openWorkspace(row.hostID, row.workspaceID)
    #expect(bench.spy.workspaces.isEmpty, "Alpha has chats: its chat opens")
}

// MARK: - Pictures

/// A light theme of the owner's own: graphite with light colors (no theme of the app is light).
@MainActor
private func a1712LightStyle(_ defaults: UserDefaults) -> StyleModel {
    let style = StyleModel(defaults: defaults)
    style.select("graphite")
    style.setCustom(
        ThemeCustom(colors: [
            .window: RGB(red: 233, green: 230, blue: 223), .sheet: RGB(red: 246, green: 244, blue: 239), .raised: RGB(red: 255, green: 255, blue: 255),
            .text: RGB(red: 31, green: 30, blue: 27), .soft: RGB(red: 110, green: 106, blue: 98), .accent: RGB(red: 61, green: 111, blue: 180),
        ]), for: "graphite")
    return style
}

/// The fixture's Dashboard on "Needs you" (`BastionApp --fixture --dashboard needs-you --needs-you <choice>`), in a
/// window that is never shown, at 1512 by 945, in `theme` (or the light one): into
/// `/tmp/a1712-shots/<theme>-<choice>.png`.
@MainActor
private func a1712Picture(theme: String, choice: String) async throws -> Data {
    let suite = "bastion.test.a1712.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let style: StyleModel
    if theme == "light" {
        style = a1712LightStyle(defaults)
    } else {
        style = StyleModel(defaults: defaults)
        style.select(theme)
    }
    let size = NSSize(width: 1512, height: 945)
    let dock = try Fixture.dockWindow(style: style)
    dock.window?.setContentSize(size)
    dock.attachDashboardSample()
    let model = try #require(dock.dashboard?.model)
    let work = NeedsYouWork(model: model, source: A1712Fixture.source(work: try #require(dock.work)))
    NeedsYouWork.register(work, for: model)
    model.refresh()
    A1712Fixture.show(choice, in: work, model: model)
    dock.showDashboardSample("needs-you")
    let content = try #require(dock.window?.contentView)
    content.layoutSubtreeIfNeeded()
    // One turn of the main thread, so a note redrawn once its card's place is known is drawn (card A959h).
    await Task.yield()
    content.layoutSubtreeIfNeeded()
    let png = try Snapshotter.png(of: content, size: size)
    try FileManager.default.createDirectory(at: URL(fileURLWithPath: "/tmp/a1712-shots"), withIntermediateDirectories: true)
    try png.write(to: URL(fileURLWithPath: "/tmp/a1712-shots/\(theme)-\(choice).png"))
    return png
}

@MainActor @Test func a1712_picturesOfTheFixtureWithATestAToDoAndTheStagesInFrontInGraphiteAndALightTheme() async throws {
    var pictures: [String: Data] = [:]
    for theme in ["graphite", "light"] {
        for choice in ["test", "start", "address", "note", "sending", "todo", "update", "stages"] {
            pictures["\(theme)-\(choice)"] = try await a1712Picture(theme: theme, choice: choice)
        }
    }
    // Each choice draws a page of its own.
    #expect(Set(pictures.values).count == pictures.count)
    // The fixture's sample: four tests, two to-dos, eleven workspaces in five stages.
    let suite = "bastion.test.a1712.\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let window = try Fixture.dockWindow(style: StyleModel(defaults: try #require(UserDefaults(suiteName: suite))))
    let work = NeedsYouWork(model: nil, source: A1712Fixture.source(work: try #require(window.work)))
    #expect(work.tests.count == 4 && work.todos.count == 2)
    #expect(work.state.stages.map(\.stage) == NeedsYouStageWords.order)
    #expect(work.state.stages.flatMap(\.rows).count == 11)
    #expect(A1712Fixture.choice(["BastionApp", "--needs-you", "todo"]) == "todo")
    #expect(A1712Fixture.choice(["BastionApp", "--needs-you", "--theme"]) == nil)
}
