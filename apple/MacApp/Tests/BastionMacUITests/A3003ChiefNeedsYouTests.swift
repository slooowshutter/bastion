import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A3003: Chief's items on the Mac's "Needs you" (CONTRACTS-30.md
// 10.4). The scripted hosts of A959 (agents that ask and fail) get, on the
// first machine, the project Bastion with the workspaces beijing, tokyo and
// lima, and Chief's sample of card A3000 (`ChiefSamples`): a question with
// three choices about tokyo, the result of beijing with two decisions, and the
// test of the lane of lima in the plan "Ten things from the walk". Each rule
// of 10.4 from those hosts: the three kinds drawn whole, first under their
// head, the oldest first; the counts with them; each answer sent once on a
// double click to a scripted host, only after the delay, with "Sending…"
// until the host answers; the note an answer needs; the delay of an item that
// comes in front, whose words change or that moves; an item answered
// elsewhere; a workspace and a plan opened from an item; and the fixture's
// Chief answering. Pictures go to /tmp/a3003-shots. Never on the screen.

/// The workspace of the plan's lane whose test waits (`ChiefSamples.plan`, Lane B).
private let a3003LaneWorkspace = "ws-plan-ideas"

/// The hosts a test changes: the A959 hosts, with Chief's sample on the first machine.
@MainActor
final class A3003Hosts {
    var hosts: [WorkHost] = []

    /// Changes Chief's open items of the first machine, as the host's events would.
    func items(_ change: (inout [BNChiefItem]) -> Void) {
        change(&hosts[0].work.chief.items)
    }

    /// The host publishes the item answered (on the phone, or from here): it leaves the open set.
    func answered(_ itemID: String) {
        items { $0.removeAll { $0.itemID == itemID } }
    }
}

/// What the page asked of the app beside its commands.
@MainActor
final class A3003Spy {
    var workspaces: [String] = []
    var plans: [String] = []
    var addresses: [String] = []
}

/// The A959 hosts with, on the first machine, the project Bastion, its workspaces beijing (Chief steers it), tokyo
/// (Chief drafts there) and lima (the lane's), and Chief's sample: its three items, its actions and its plans.
@MainActor
func a3003Hosts(_ chips: [HostChip], _ box: A959States) -> [WorkHost] {
    var hosts = a959Hosts(chips, box)
    var project = BNProject()
    project.projectID = ChiefSamples.workProjectID
    project.name = "Bastion"
    project.kind = .git
    hosts[0].work.projects.append(project)
    for (id, name, level) in [
        (ChiefSamples.steeredWorkspaceID, "beijing", BNWorkspaceLevel.chiefSteers), (ChiefSamples.draftedWorkspaceID, "tokyo", .chiefDrafts),
        (a3003LaneWorkspace, "lima", .chiefSteers),
    ] {
        var workspace = a959Workspace(id, name)
        workspace.projectID = ChiefSamples.workProjectID
        workspace.level = level
        hosts[0].work.workspaces.append(workspace)
    }
    hosts[0].work.chief = ChiefSamples.state(nowMs: a959NowMs)
    return hosts
}

/// The bench: the A959 window on `a3003Hosts`, its Dashboard on "Needs you", with the page's store reading the hosts
/// of `hosts`, sending its commands to `connection`, and telling `spy` what else it asked.
@MainActor
struct A3003Bench {
    let window: FixtureDock
    let dashboard: DashboardController
    let work: NeedsYouWork
    let hosts: A3003Hosts
    let spy: A3003Spy

    var model: DashboardModel { dashboard.model }

    init(_ box: A959States, connection: Connection? = nil, size: NSSize? = nil) throws {
        let hosts = A3003Hosts()
        let (window, dashboard) = try a959Window(box) { chips, box in
            hosts.hosts = a3003Hosts(chips, box)
            return hosts.hosts
        }
        if let size {
            window.dock.controller.window?.setContentSize(size)
            window.root.layoutSubtreeIfNeeded()
        }
        let spy = A3003Spy()
        let source = NeedsYouWorkSource(
            hosts: { hosts.hosts },
            run: { _, command in await NeedsYouWorkSource.run(command, on: connection) },
            openAddress: { spy.addresses.append($0.absoluteString) },
            openWorkspace: { _, workspaceID in spy.workspaces.append(workspaceID) },
            openPlan: { _, planID in spy.plans.append(planID) })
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

    /// The first machine, where Chief's sample is.
    var home: String { hosts.hosts[0].chip.id }

    /// The key of an item of the first machine.
    func key(_ itemID: String) -> String { NeedsYouKey.chief(home, itemID) }

    var entries: [NeedsYouEntry] { NeedsYouEntry.all(model: model, work: work) }

    func chief(_ itemID: String) throws -> NeedsYouChief {
        try #require(work.chief.first { $0.id == key(itemID) })
    }

    func layout() {
        window.root.layoutSubtreeIfNeeded()
    }

    /// The item `itemID` brought in front, drawn there and wholly in view, its delay not passed yet.
    func shown(_ itemID: String) async throws {
        let key = key(itemID)
        let model = model
        let window = window
        model.pickNeedsYou(key)
        try await waitUntil("\(itemID) is drawn in front", seconds: 30) {
            window.root.layoutSubtreeIfNeeded()
            return model.needsYou.shownSince[key] != nil && model.needsYou.seen[key]?.count == 2 && model.needsYou.viewport != .zero
        }
        try await a959ScrollIntoView(window, dashboard, key)
        // After a scroll, its two parts tell their new frames in two passes: once both told, nothing moves.
        var still = 0
        var last = model.needsYou.watched[key]
        while still < 3 {
            try await Task.sleep(for: .milliseconds(10))
            window.root.layoutSubtreeIfNeeded()
            let now = model.needsYou.watched[key]
            still = now == last ? still + 1 : 0
            last = now
        }
    }

    /// The item `itemID` brought in front, drawn there, wholly in view, and in front past its delay (the clock moved by
    /// a second), drawn again so: as the owner sees it before a click.
    func front(_ itemID: String, _ box: A959States) async throws {
        try await shown(itemID)
        box.advance(1)
        try await drawnArmed(itemID)
    }

    /// Waits until the card of `itemID` is drawn armed: the note under its buttons that the page drew is gone.
    func drawnArmed(_ itemID: String) async throws {
        let key = key(itemID)
        let model = model
        model.objectWillChange.send()
        let window = window
        try await waitUntil(
            "\(itemID) is drawn armed: since \(model.needsYou.shownSince[key] ?? 0) uptime \(model.needsYou.uptime()) armed \(model.needsYouArmed(key)) note \(model.needsYou.notes[key] ?? "none") in view \(model.needsYou.inView.contains(key)) too tall \(model.needsYou.tooTall.contains(key)) seen \(model.needsYou.seen[key] ?? [:]) viewport \(model.needsYou.viewport) picked \(model.needsYou.picked ?? "none")",
            seconds: 30
        ) {
            window.root.layoutSubtreeIfNeeded()
            return model.needsYouArmed(key) && model.needsYou.notes[key] == nil
        }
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

/// The `answer_chief_item`s the host got: item, choice, and the note when there is one.
func a3003Answers(_ host: A929Host) async -> [String] {
    await host.host.commands.compactMap { command -> String? in
        guard case .answerChiefItem(let answer)? = command.body else { return nil }
        return "\(answer.itemID) \(answer.choiceID)\(answer.note.isEmpty ? "" : " \(answer.note)")"
    }
}

/// The host answers `answer_chief_item` as the engine does: with the item, answered.
func a3003Engine(_ host: A929Host) async {
    await host.host.set { command in
        guard case .answerChiefItem(let answer)? = command.body else { return nil }
        var item = BNChiefItem()
        item.itemID = answer.itemID
        item.choiceID = answer.choiceID
        item.note = answer.note
        item.answeredMs = a959NowMs
        return .chiefItem(item)
    }
}

/// The window as it shows, drawn into `/tmp/a3003-shots/<name>.png`; the share of its pixels that are not its ground.
@MainActor
@discardableResult
func a3003Shot(_ bench: A3003Bench, _ name: String) throws -> Double {
    let content = try #require(bench.window.dock.controller.window?.contentView)
    let png = try Snapshotter.png(of: content, size: content.bounds.size)
    let folder = URL(fileURLWithPath: "/tmp/a3003-shots", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try png.write(to: folder.appendingPathComponent("\(name).png"))
    return inkShare(of: png, background: bench.model.look.tokens.work.color())
}

// MARK: - What assistive apps read

/// One element that assistive apps read, asked by name (SwiftUI's elements answer `NSAccessibility` without
/// declaring it).
@MainActor
private struct A3003Node {
    let object: AnyObject

    var children: [A3003Node] { ((object.accessibilityChildren?() ?? nil) ?? []).map { A3003Node(object: $0 as AnyObject) } }
    var id: String? { object.accessibilityIdentifier?() ?? nil }
    /// What it says: its label, or the words of a text (its value).
    var words: String? {
        if let label = object.accessibilityLabel?() ?? nil, !label.isEmpty { return label }
        let value: (() -> Any?)? = object.accessibilityValue
        return (value?() ?? nil) as? String
    }
    var enabled: Bool { object.isAccessibilityEnabled?() ?? false }
    func press() -> Bool { object.accessibilityPerformPress?() ?? false }
}

/// `body` on the elements under `root`, while the app is read as by VoiceOver (`AXEnhancedUserInterface`): only then
/// does SwiftUI make them. The app's own value is back after, at once.
@MainActor
private func a3003Reading<T>(_ root: NSView, _ body: ([A3003Node]) throws -> T) rethrows -> T {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    for _ in 0..<100 where (root.accessibilityChildren() ?? []).isEmpty {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        root.layoutSubtreeIfNeeded()
    }
    var nodes: [A3003Node] = []
    var queue = [A3003Node(object: root)]
    while !queue.isEmpty {
        let next = queue.removeFirst()
        nodes.append(next)
        queue += next.children
    }
    return try body(nodes)
}

/// Everything the page says now, each text once.
@MainActor
private func a3003Words(_ bench: A3003Bench) -> Set<String> {
    a3003Reading(bench.dashboard.view) { Set($0.compactMap(\.words)) }
}

/// What the element `id` of the page says, as an assistive app reads it.
@MainActor
private func a3003Label(_ bench: A3003Bench, _ id: String) -> String? {
    a3003Reading(bench.dashboard.view) { nodes in nodes.first { $0.id == id }?.words }
}

/// Whether the button `id` of the page takes a click now, as an assistive app reads it.
@MainActor
private func a3003Enabled(_ bench: A3003Bench, _ id: String) -> Bool? {
    a3003Reading(bench.dashboard.view) { nodes in nodes.first { $0.id == id }?.enabled }
}

/// Presses the button `id` of the page `times` times in a row, as an assistive app (or a quick double click) does.
@MainActor
private func a3003Press(_ bench: A3003Bench, _ id: String, times: Int = 1) -> Bool {
    a3003Reading(bench.dashboard.view) { nodes in
        guard let button = nodes.first(where: { $0.id == id }) else { return false }
        // The first press must land; the others are the rest of a quick double click, which may find it off already.
        let pressed = button.press()
        for _ in 1..<max(1, times) { _ = button.press() }
        return pressed
    }
}

// MARK: - The list

@MainActor @Test func a3003_chiefsItemsComeFirstUnderTheirHeadTheOldestFirstAndArePartOfTheCounts() async throws {
    let box = A959States()
    let bench = try A3003Bench(box, size: NSSize(width: 1512, height: 945))
    let model = bench.model
    let question = bench.key(ChiefSamples.questionItemID)
    let result = bench.key(ChiefSamples.resultItemID)
    let test = bench.key(ChiefSamples.testItemID)
    // Chief's three items first, the oldest first (the question 6 minutes ago, the result 3, the test 90 s); then the
    // agents of A959 in their order.
    let ids = bench.entries.map(\.id)
    #expect(Array(ids.prefix(3)) == [question, result, test])
    #expect(Array(ids.dropFirst(3)) == model.needsYouItems.map(\.id))
    // The item drawn in front before they came stays there: it is pinned, never replaced under the pointer. With none
    // pinned, the first of Chief's is in front by itself.
    let pinned = try #require(model.needsYou.picked)
    #expect(!pinned.hasPrefix("chief|") && model.needsYouFrontEntry(in: bench.entries)?.id == pinned)
    model.needsYou.picked = nil
    #expect(model.needsYouFrontEntry(in: bench.entries)?.id == question)
    // Each with what it names: the workspace and its project, the plan of a test.
    let asked = try bench.chief(ChiefSamples.questionItemID)
    #expect(asked.workspace == "tokyo" && asked.project == "Bastion" && asked.opensWorkspace)
    #expect(asked.title == "Which currency on the billing page?" && asked.place == "Question · tokyo, Bastion")
    let done = try bench.chief(ChiefSamples.resultItemID)
    #expect(done.title == "The result of beijing" && done.place == "Result · beijing, Bastion")
    let tested = try bench.chief(ChiefSamples.testItemID)
    #expect(tested.plan == "Ten things from the walk" && tested.workspace == "lima")
    #expect(tested.title == "Test Ideas start a workspace" && tested.place == "Test · Ten things from the walk")
    // The head of the list names them first; the page's count holds them.
    #expect(NeedsYouWords.head(chief: 3, waiting: 5, failed: 2, more: 0) == ("Three things from Chief.", "Five agents need you. Two agents failed."))
    #expect(NeedsYouWords.head(chief: 1, waiting: 0, failed: 0, more: 0) == ("One thing from Chief.", "Nothing else waits."))
    #expect(NeedsYouWords.head(chief: 2, waiting: 0, failed: 0, more: 4) == ("Two things from Chief.", "Four more things can wait."))
    #expect(NeedsYouWords.head(chief: 0, waiting: 2, failed: 0, more: 0) == NeedsYouWords.head(waiting: 2, failed: 0, more: 0))
    #expect(bench.work.count == 3)
    #expect(model.needsYouPageCount == model.waitingCount + 3)
    // Keyed by host and item: the other machine's item with the same ID is another line; made before the others, it is
    // the first. An item of a workspace the host does not list names none.
    var other = ChiefSamples.items(nowMs: a959NowMs)[0]
    other.createdMs = a959NowMs - 20 * 60_000
    other.workspaceID = "ws-unknown"
    bench.hosts.hosts[1].work.chief.items = [other]
    // A new item of the first machine, the newest: it is the last of Chief's.
    var newest = ChiefSamples.items(nowMs: a959NowMs)[0]
    newest.itemID = "item-newest"
    newest.title = "Merge beijing now, or after the release?"
    newest.choices = []
    newest.createdMs = a959NowMs - 10_000
    bench.hosts.items { $0.append(newest) }
    bench.work.refresh()
    let otherKey = NeedsYouKey.chief(bench.hosts.hosts[1].chip.id, ChiefSamples.questionItemID)
    #expect(bench.work.chief.map(\.id) == [otherKey, question, result, test, bench.key("item-newest")])
    #expect(bench.work.chief.first?.opensWorkspace == false && bench.work.chief.first?.place == "Question")
    #expect(model.needsYouPageCount == model.waitingCount + 5)
    bench.hosts.hosts[1].work.chief.items = []
    bench.hosts.answered("item-newest")
    bench.work.refresh()
    // Drawn: the head of the list and Chief's group with its mark, each line with Chief's mark, its title, its kind and
    // where it is, and how long it waited.
    try await bench.front(ChiefSamples.testItemID, box)
    let words = a3003Words(bench)
    for line in ["Three things from Chief.", "Five agents need you. Two agents failed.", NeedsYouChiefWords.head] {
        #expect(words.contains(line), "\(line) is not drawn")
    }
    #expect(a3003Label(bench, NeedsYouID.row(question)) == "Chief, Which currency on the billing page?, Question · tokyo, Bastion, 6 min")
    #expect(a3003Label(bench, NeedsYouID.row(result)) == "Chief, The result of beijing, Result · beijing, Bastion, 3 min")
    #expect(a3003Label(bench, NeedsYouID.row(test)) == "Chief, Test Ideas start a workspace, Test · Ten things from the walk, 2 min")
    let ink = try a3003Shot(bench, "list")
    #expect(ink > 0.02 && ink < 0.6, "\(ink)")
}

@MainActor @Test func a3003_theSidebarsCountOfNeedsYouHoldsChiefsItems() throws {
    let settings = AppearanceSettings.current
    let folds = SidebarFolds.current
    AppearanceSettings.current = AppearanceSettings(defaults: MemoryDefaults())
    SidebarFolds.current = SidebarFolds(defaults: MemoryDefaults())
    AppearanceSettings.current.layout = .notion
    defer {
        AppearanceSettings.current = settings
        SidebarFolds.current = folds
    }
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let panel = try #require(scene.controller.workShell?.view.list as? WorkPanelView)
    scene.controller.attachDashboardSample()
    let model = try #require(scene.controller.dashboard?.model)
    model.refresh()
    scene.controller.workShell?.render()
    scene.root.layoutSubtreeIfNeeded()
    let before = panel.sidebar.needsYouCount
    #expect(before == model.needsYouPageCount)
    // The fixture's Home Mac knows Chief: its three open items join the count, the page's and the Sidebar's.
    scene.controller.attachChiefSample()
    NeedsYouWork.of(model)?.refresh()
    scene.controller.workShell?.render()
    scene.root.layoutSubtreeIfNeeded()
    #expect(DockWorkShell.needsYouCount(scene.controller) == before + 3)
    #expect(panel.sidebar.needsYouCount == before + 3)
    #expect(panel.sidebar.needsYouCount == model.needsYouPageCount)
    #expect(text(panel.sidebar, SidebarID.needsYouCount) == "\(before + 3)")
}

// MARK: - Each kind, whole

@MainActor @Test func a3003_eachKindIsDrawnWholeWithItsAnswers() async throws {
    let box = A959States()
    let bench = try A3003Bench(box, size: NSSize(width: 1512, height: 945))
    // A question: its title, its body whole, its three choices, the note and "Send your words".
    try await bench.front(ChiefSamples.questionItemID, box)
    var words = a3003Words(bench)
    let items = ChiefSamples.items(nowMs: a959NowMs)
    for line in [
        "tokyo", "Bastion, on Home Mac", "Which currency on the billing page?", "A question from Chief, about tokyo", items[0].body, "Euros",
        "Keep dollars", "Both, euros first", "Or say it in your own words", "Send your words",
    ] {
        #expect(words.contains(line), "the question: \(line) is not drawn")
    }
    #expect(words.contains { $0.hasPrefix("Chief waits for your answer") })
    try a3003Shot(bench, "question")
    // A result: the body, the PR as a link, what Chief decided (each question and its answer, whole), the cost line,
    // the note, "Looks right" and "Something is wrong".
    try await bench.front(ChiefSamples.resultItemID, box)
    words = a3003Words(bench)
    for line in [
        "beijing", "The result of beijing", items[1].body, "Open PR #176", "github.com/bern-builds/bastion/pull/176", "What Chief decided for you",
        "Should the cookie last 30 days or 7?", "30 days, as the old login did.", "May I delete the old session table?",
        "No. Keep it until the next release.", "14 turns in 1 h 12 min", "Your note", "Looks right", "Something is wrong",
    ] + items[1].decisions.map { bench.model.clock(of: Date(timeIntervalSince1970: Double($0.atMs) / 1000)) } {
        #expect(words.contains(line), "the result: \(line) is not drawn")
    }
    try a3003Shot(bench, "result")
    // A test: its tasks, its plan with "Open the plan", the note, "Works" and "Does not work".
    try await bench.front(ChiefSamples.testItemID, box)
    words = a3003Words(bench)
    for line in [
        "lima", "Test Ideas start a workspace", "To test, from the plan Ten things from the walk", "Start a workspace", "Badge of an idea",
        "Its plan", "Ten things from the walk", "Open the plan", "Works", "Does not work",
    ] {
        #expect(words.contains(line), "the test: \(line) is not drawn")
    }
    try a3003Shot(bench, "test")
    // A long body is drawn whole, and scrolls inside its card: the card with its answers stays in view, and is armed.
    let long = (1...60).map { "Line \($0) of what Chief found in beijing, which the owner reads whole." }.joined(separator: "\n")
    bench.hosts.items { $0[1].body = long }
    bench.work.refresh()
    try await bench.front(ChiefSamples.resultItemID, box)
    let key = bench.key(ChiefSamples.resultItemID)
    #expect(!bench.model.needsYou.tooTall.contains(key))
    #expect(bench.model.needsYou.inView.contains(key) && bench.model.needsYouArmed(key))
    let request = try #require(bench.model.needsYou.seen[key]?[.request])
    #expect(request.height < NeedsYouChiefMetrics.contentMax + 120, "\(request)")
    #expect(a3003Words(bench).contains(long))
}

// MARK: - The answers

@MainActor @Test func a3003_aChoiceOfAQuestionGoesOnceOnADoubleClickWithSendingUntilTheHostAnswers() async throws {
    let box = A959States()
    let host = try await A929Host()
    await a3003Engine(host)
    let bench = try A3003Bench(box, connection: host.connection)
    let work = bench.work
    let model = bench.model
    do {
        let key = bench.key(ChiefSamples.questionItemID)
        try await bench.front(ChiefSamples.questionItemID, box)
        // The host holds its answer: "Sending…" shows meanwhile.
        await host.host.hold { if case .answerChiefItem? = $0.body { true } else { false } }
        // A double click on "Euros": one answer goes.
        #expect(a3003Press(bench, NeedsYouID.button("chief.choice.eur"), times: 2))
        try await a35Until("the host got the answer") { await a3003Answers(host).count == 1 }
        #expect(await a3003Answers(host) == ["\(ChiefSamples.questionItemID) eur"])
        #expect(work.sending[key] != nil)
        #expect(!work.answer(try bench.chief(ChiefSamples.questionItemID), choiceID: "usd"))
        bench.layout()
        #expect(a3003Words(bench).contains("Sending…"))
        // The host takes it from its open set before it answers (its event first): it stays in its place, in front.
        bench.hosts.answered(ChiefSamples.questionItemID)
        work.refresh()
        #expect(work.chief.first?.id == key)
        #expect(model.needsYouFrontEntry(in: bench.entries)?.id == key)
        try a3003Shot(bench, "sending")
        let next = NeedsYouEntry.next(after: key, in: bench.entries)
        #expect(next == bench.key(ChiefSamples.resultItemID))
        // The host answers: the item goes to "Done today" with the choice, and the next one comes in front.
        await host.host.release()
        try await a35Until("the answer is done") { work.sending.isEmpty }
        #expect(!work.chief.contains { $0.id == key })
        #expect(work.doneToday.map(\.how) == ["Euros"])
        #expect(work.doneToday.first?.title == "Which currency on the billing page?")
        #expect(model.needsYou.picked == next)
        #expect(await a3003Answers(host).count == 1)
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a3003_eachAnswerOfAResultAndATestAndAQuestionsOwnWordsGoesWithItsNote() async throws {
    let box = A959States()
    let host = try await A929Host()
    await a3003Engine(host)
    let bench = try A3003Bench(box, connection: host.connection)
    let work = bench.work
    do {
        // "Looks right": the choice "right", with the note the owner typed.
        try await bench.front(ChiefSamples.resultItemID, box)
        work.notes[bench.key(ChiefSamples.resultItemID)] = "Merge it after lunch."
        #expect(a3003Press(bench, NeedsYouID.button("chief.right"), times: 2))
        try await a35Until("the result's answer") { work.sending.isEmpty && !work.doneToday.isEmpty }
        // "Does not work" of the test, with its note: the note goes to the lane's agent.
        bench.hosts.answered(ChiefSamples.resultItemID)
        try await bench.front(ChiefSamples.testItemID, box)
        let test = bench.key(ChiefSamples.testItemID)
        work.notes[test] = "The badge stays grey.\nAfter a reload too."
        try await bench.until("Does not work takes the note") { a3003Enabled(bench, NeedsYouID.button("chief.does_not_work")) == true }
        #expect(a3003Press(bench, NeedsYouID.button("chief.does_not_work")))
        try await a35Until("the test's answer") { work.sending.isEmpty && work.doneToday.count == 2 }
        #expect(work.notes[test] == nil, "the note went with its answer")
        // A question answered in the owner's own words alone: "Send".
        bench.hosts.answered(ChiefSamples.testItemID)
        try await bench.front(ChiefSamples.questionItemID, box)
        work.notes[bench.key(ChiefSamples.questionItemID)] = "Euros, and show the dollars small under them."
        try await bench.until("Send takes the words") { a3003Enabled(bench, NeedsYouID.button("chief.send")) == true }
        #expect(a3003Press(bench, NeedsYouID.button("chief.send"), times: 2))
        try await a35Until("the question's answer") { work.sending.isEmpty && work.doneToday.count == 3 }
        #expect(
            await a3003Answers(host) == [
                "\(ChiefSamples.resultItemID) right Merge it after lunch.",
                "\(ChiefSamples.testItemID) does_not_work The badge stays grey.\nAfter a reload too.",
                "\(ChiefSamples.questionItemID)  Euros, and show the dollars small under them.",
            ])
        #expect(
            work.doneToday.map(\.how) == [
                "You said: Euros, and show the dollars small under them.", "Does not work: The badge stays grey.", "Looks right: Merge it after lunch.",
            ])
        // "Works" of a test: the choice alone.
        var again = ChiefSamples.items(nowMs: a959NowMs)[2]
        again.itemID = "item-test-again"
        bench.hosts.items { $0.append(again) }
        work.refresh()
        try await bench.front("item-test-again", box)
        #expect(work.answer(try bench.chief("item-test-again"), choiceID: NeedsYouChiefWords.works))
        try await a35Until("works") { await a3003Answers(host).count == 4 }
        #expect(await a3003Answers(host).last == "item-test-again works")
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a3003_somethingIsWrongDoesNotWorkAndAQuestionWithNoChoiceNeedTheirNote() async throws {
    let box = A959States()
    let host = try await A929Host()
    await a3003Engine(host)
    let bench = try A3003Bench(box, connection: host.connection)
    let work = bench.work
    do {
        // The result: "Something is wrong" is off until the note says what; "Looks right" is on.
        let result = bench.key(ChiefSamples.resultItemID)
        try await bench.front(ChiefSamples.resultItemID, box)
        #expect(a3003Enabled(bench, NeedsYouID.button("chief.wrong")) == false)
        #expect(a3003Enabled(bench, NeedsYouID.button("chief.right")) == true)
        // A click that comes anyway sends nothing, and says why; blanks are no note.
        let since = bench.model.needsYou.shownSince[result]
        #expect(!work.answer(try bench.chief(ChiefSamples.resultItemID), choiceID: NeedsYouChiefWords.wrong, note: "  \n "))
        #expect(bench.model.needsYou.refusal?.text == "Say what is wrong first: your note goes to Chief.")
        work.notes[result] = "It still drops the cookie on Safari."
        // The refusal above the buttons moved them: they wait their delay again, then take the note.
        try await bench.until("the moved buttons wait") { bench.model.needsYou.shownSince[result] != since }
        box.advance(1)
        try await bench.drawnArmed(ChiefSamples.resultItemID)
        try await bench.until("Something is wrong takes the note") { a3003Enabled(bench, NeedsYouID.button("chief.wrong")) == true }
        #expect(a3003Press(bench, NeedsYouID.button("chief.wrong")))
        try await a35Until("wrong") { await a3003Answers(host) == ["\(ChiefSamples.resultItemID) wrong It still drops the cookie on Safari."] }
        try await a35Until("done") { work.sending.isEmpty }
        #expect(work.doneToday.first?.how == "Something is wrong: It still drops the cookie on Safari.")
        // The test: "Does not work" needs its note.
        try await bench.front(ChiefSamples.testItemID, box)
        #expect(a3003Enabled(bench, NeedsYouID.button("chief.does_not_work")) == false)
        #expect(a3003Enabled(bench, NeedsYouID.button("chief.works")) == true)
        #expect(!work.answer(try bench.chief(ChiefSamples.testItemID), choiceID: NeedsYouChiefWords.doesNotWork))
        #expect(bench.model.needsYou.refusal?.text == "Say what does not work first: your note goes to the agent of the lane.")
        // A question with no choice: "Send" is off until there are words; a choice it does not offer is no answer.
        var open = ChiefSamples.items(nowMs: a959NowMs)[0]
        open.itemID = "item-open"
        open.title = "What should the empty billing page say?"
        open.choices = []
        bench.hosts.items { $0.append(open) }
        work.refresh()
        try await bench.front("item-open", box)
        #expect(a3003Enabled(bench, NeedsYouID.button("chief.send")) == false)
        #expect(!work.answer(try bench.chief("item-open"), choiceID: ""))
        #expect(bench.model.needsYou.refusal?.text == "Write your answer first: it goes to Chief.")
        #expect(a3003Words(bench).contains("Your answer") && a3003Words(bench).contains("Send"))
        #expect(await a3003Answers(host).count == 1)
        #expect(NeedsYouChiefWords.needsNote(open, choiceID: "") && !NeedsYouChiefWords.needsNote(ChiefSamples.items()[0], choiceID: "eur"))
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - The delay

@MainActor @Test func a3003_anItemTakesAClickOnlyAfterItsDelayAgainWhenItComesBackItsWordsChangeOrItMoves() async throws {
    let box = A959States()
    let host = try await A929Host()
    await a3003Engine(host)
    let bench = try A3003Bench(box, connection: host.connection)
    let work = bench.work
    let model = bench.model
    do {
        let key = bench.key(ChiefSamples.resultItemID)
        // Just come in front: a click sends nothing, and says why.
        try await bench.shown(ChiefSamples.resultItemID)
        #expect(a3003Enabled(bench, NeedsYouID.button("chief.right")) == false)
        #expect(model.needsYouWaitNote(key) == "Ready in a moment.")
        box.advance(0.5)
        #expect(!model.needsYouArmed(key))
        let place = model.needsYou.places[key]
        #expect(!work.answer(try bench.chief(ChiefSamples.resultItemID), choiceID: NeedsYouChiefWords.right))
        #expect(model.needsYou.refusal?.text == NeedsYouWork.notYet)
        // It moves: the refusal above its buttons pushed them down, so a click aimed at where they were answers nothing.
        // Its delay starts again there: 0.9 s after it came in front it is still off, and 0.8 s after the move it is on.
        try await bench.until("the buttons moved") { model.needsYou.places[key] != place }
        box.advance(0.4)
        #expect(!model.needsYouArmed(key))
        box.advance(0.4)
        #expect(model.needsYouArmed(key))
        // Its words change under the click (a second `report_result` replaces the body): the click aimed at the words
        // drawn sends nothing; the new words, once drawn, wait their delay.
        let drawn = try bench.chief(ChiefSamples.resultItemID)
        bench.hosts.items { $0[1].body = "The login works again, and the old session table is gone." }
        #expect(!work.answer(drawn, choiceID: NeedsYouChiefWords.right))
        #expect(model.needsYou.refusal?.text == NeedsYouWork.changed)
        try await bench.until("the new words wait their delay") { model.needsYou.shown[key]?.card != .chief(drawn.card) }
        #expect(!model.needsYouArmed(key))
        box.advance(1)
        bench.layout()
        #expect(model.needsYouArmed(key))
        // It goes behind another item and comes back: it waits again.
        try await bench.front(ChiefSamples.testItemID, box)
        model.pickNeedsYou(key)
        try await bench.until("back in front") { model.needsYou.shownSince[key] != nil }
        #expect(!model.needsYouArmed(key))
        try await bench.front(ChiefSamples.resultItemID, box)
        #expect(work.answer(try bench.chief(ChiefSamples.resultItemID), choiceID: NeedsYouChiefWords.right))
        try await a35Until("sent") { await a3003Answers(host).count == 1 }
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - Answered elsewhere

@MainActor @Test func a3003_anItemAnsweredElsewhereLeavesAtOnceAndAnAnswerOnItsWayIsDropped() async throws {
    let box = A959States()
    let host = try await A929Host()
    let bench = try A3003Bench(box, connection: host.connection)
    let work = bench.work
    let model = bench.model
    do {
        // Answered on the phone while in front: it leaves the list at once, and a click aimed at it sends nothing.
        let question = bench.key(ChiefSamples.questionItemID)
        try await bench.front(ChiefSamples.questionItemID, box)
        let drawn = try bench.chief(ChiefSamples.questionItemID)
        bench.hosts.answered(ChiefSamples.questionItemID)
        work.refresh()
        #expect(!bench.entries.contains { $0.id == question })
        #expect(model.needsYouFrontEntry(in: bench.entries)?.id != question)
        #expect(!work.answer(drawn, choiceID: "eur"))
        // An answer on its way when the phone answered: the host refuses it for that alone. It is dropped: no error, not
        // in "Done today", and the item is gone.
        await host.host.set { command in
            guard case .answerChiefItem? = command.body else { return nil }
            return a35Error(.failedPrecondition, "This item is answered already.")
        }
        await host.host.hold { if case .answerChiefItem? = $0.body { true } else { false } }
        let result = bench.key(ChiefSamples.resultItemID)
        try await bench.front(ChiefSamples.resultItemID, box)
        #expect(work.answer(try bench.chief(ChiefSamples.resultItemID), choiceID: NeedsYouChiefWords.right))
        try await a35Until("on its way") { await a3003Answers(host).count == 1 }
        bench.hosts.answered(ChiefSamples.resultItemID)
        await host.host.release()
        try await a35Until("dropped") { work.sending.isEmpty }
        #expect(work.failed[result] == nil)
        #expect(work.doneToday.isEmpty)
        #expect(!work.chief.contains { $0.id == result })
        #expect(model.needsYou.picked != result)
        // The same refusal while the host still lists the item: an error the owner sees, the card back in front.
        let test = bench.key(ChiefSamples.testItemID)
        try await bench.front(ChiefSamples.testItemID, box)
        #expect(work.answer(try bench.chief(ChiefSamples.testItemID), choiceID: NeedsYouChiefWords.works))
        try await a35Until("refused") { work.failed[test] != nil }
        #expect(work.failed[test] == "This item is answered already.")
        #expect(model.needsYouFrontEntry(in: bench.entries)?.id == test)
        #expect(!model.needsYouArmed(test))
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - What opens from an item

@MainActor @Test func a3003_aWorkspaceNamedByAnItemAndThePlanOfATestOpenFromIt() async throws {
    let box = A959States()
    let bench = try A3003Bench(box)
    // The result's workspace, from the head of its item.
    try await bench.front(ChiefSamples.resultItemID, box)
    #expect(a3003Press(bench, NeedsYouID.button("workspace")))
    #expect(bench.spy.workspaces == [ChiefSamples.steeredWorkspaceID])
    // Its PR, in the browser.
    #expect(a3003Press(bench, NeedsYouID.button("chief.pullRequest")))
    #expect(bench.spy.addresses == [ChiefSamples.pullRequest(176)])
    // The test's plan, as `ChiefActions.showPlan` asks.
    try await bench.front(ChiefSamples.testItemID, box)
    #expect(a3003Press(bench, NeedsYouID.button("chief.plan")))
    #expect(bench.spy.plans == [ChiefSamples.planID])
    // An item whose workspace the host does not list names none: its head is Chief's, with no link.
    bench.hosts.items { $0[0].workspaceID = "ws-gone" }
    bench.work.refresh()
    try await bench.front(ChiefSamples.questionItemID, box)
    #expect(try bench.chief(ChiefSamples.questionItemID).opensWorkspace == false)
    #expect(!a3003Press(bench, NeedsYouID.button("workspace")))
    #expect(a3003Words(bench).contains("Chief"))
    #expect(bench.spy.workspaces.count == 1)
}

// MARK: - The fixture

@MainActor @Test func a3003_theFixturesChiefAnswersAnItemAndItsPlanOpensOnThePagePlans() async throws {
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    window.attachDashboardSample()
    window.attachChiefSample()
    window.window?.setContentSize(NSSize(width: 1512, height: 945))
    let dashboard = try #require(window.dashboard)
    let model = dashboard.model
    let work = try #require(NeedsYouWork.of(model))
    work.refresh()
    // The sample's three items, first.
    let keys = [ChiefSamples.questionItemID, ChiefSamples.resultItemID, ChiefSamples.testItemID].map { NeedsYouKey.chief(Fixture.workHostID, $0) }
    #expect(Array(NeedsYouEntry.all(model: model, work: work).prefix(3).map(\.id)) == keys)
    // The test's plan opens on the page "Plans".
    let test = try #require(work.chief.first { $0.item.itemID == ChiefSamples.testItemID })
    #expect(test.plan == "Ten things from the walk")
    work.openPlan(test)
    #expect(model.page == .plans)
    // On "Needs you", the question answered in one click once its delay passed: the sample's host takes it, and it
    // leaves the list.
    var uptime: TimeInterval = 100
    model.needsYou.uptime = { uptime }
    // As `--dashboard needs-you`: the tab fills the window.
    window.showDashboardSample("needs-you")
    let root = try #require(window.window?.contentView)
    // Each item in front past its delay, drawn so, as the owner sees it: the pictures of the card.
    func drawn(_ key: String, _ name: String) async throws {
        model.pickNeedsYou(key)
        try await waitUntil("\(name) is drawn in front", seconds: 30) {
            root.layoutSubtreeIfNeeded()
            return model.needsYou.inView.contains(key)
        }
        uptime += 1
        model.objectWillChange.send()
        try await waitUntil("\(name) is drawn armed", seconds: 30) {
            root.layoutSubtreeIfNeeded()
            return model.needsYouArmed(key) && model.needsYou.notes[key] == nil
        }
        let png = try Snapshotter.png(of: root, size: root.bounds.size)
        let folder = URL(fileURLWithPath: "/tmp/a3003-shots", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try png.write(to: folder.appendingPathComponent("fixture-\(name).png"))
        #expect(inkShare(of: png, background: model.look.tokens.work.color()) > 0.02)
    }
    try await drawn(keys[1], "result")
    try await drawn(keys[2], "test")
    try await drawn(keys[0], "question")
    let question = try #require(work.chief.first { $0.id == keys[0] })
    #expect(work.answer(question, choiceID: "eur"))
    try await waitUntil("the sample's host answered", seconds: 30) { work.sending.isEmpty }
    #expect(work.failed.isEmpty)
    #expect(work.chief.map(\.id) == Array(keys.dropFirst()))
    #expect(window.chiefSample?.chief.item(ChiefSamples.questionItemID) == nil)
    #expect(work.doneToday.first?.how == "Euros")
    // The sample's host refuses "Something is wrong" with no note, as the engine does; the page never sends it.
    var refused: DashboardCommands.Answer?
    var wrong = BNAnswerChiefItem()
    wrong.itemID = ChiefSamples.resultItemID
    wrong.choiceID = NeedsYouChiefWords.wrong
    window.sendChief(.answerChiefItem(wrong), toHost: Fixture.workHostID) { refused = $0 }
    if case .failure(let failure)? = refused { #expect(failure.text == "Say what is wrong.") } else { Issue.record("not refused: \(String(describing: refused))") }
}

// MARK: - Home

@MainActor @Test func a3003_homesNeedsYouListsChiefsItemsFirstAsDecideOrTest() throws {
    let box = A959States()
    let bench = try A3003Bench(box)
    let entries = bench.entries
    #expect(entries.prefix(3).map { HomeNeedKind($0) } == [.decide, .decide, .test])
    let kinds = HomeOverviewData.kinds(entries)
    #expect(kinds.map(\.kind) == [.decide, .test])
    #expect(kinds.first?.count == bench.model.needsYouItems.count + 2)
    // The short list shows them first; one whose answer is on its way stays in it.
    let shown = HomeOverviewData.shown(entries, all: false, rows: HomeOverviewMetrics.needRows, answering: [])
    #expect(Array(shown.prefix(3)).map(\.id) == Array(entries.prefix(3)).map(\.id))
}
