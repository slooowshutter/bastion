import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private struct Scene81 {
    let setup: A710Setup
    let snapshot: BNHostSnapshot
    var model: PhoneModel { setup.model }
    var record: String { setup.record.id }
    var workspace: String { snapshot.workspaces[0].workspaceID }

    static func start() async throws -> Self {
        let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
        var snapshot = phoneSnapshot(workspace: BastionID.make())
        snapshot.projects[0].projectID = BastionID.make()
        snapshot.projects[0].kind = .git
        snapshot.projects[0].createdMs = 1
        snapshot.workspaces[0].createdMs = 2
        snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
        await setup.host.set(snapshot: snapshot)
        setup.model.start()
        setup.model.setActive(true, chatID: nil)
        await phoneEventually("paired Mac") { setup.model.agentSource(on: setup.record.id) != nil }
        return Self(setup: setup, snapshot: snapshot)
    }

    func ms(_ date: Date) -> UInt64 {
        UInt64(model.hostNow(of: record, at: date).timeIntervalSince1970 * 1000)
    }

    func test(_ id: String, _ answer: BNTestAnswer, at date: Date) -> BNTestItem {
        var item = BNTestItem()
        item.id = id
        item.title = "Check the menu"
        item.steps = ["Private steps"]
        item.url = "/private-page"
        item.answer = answer
        if answer != .open { item.answeredMs = ms(date) }
        if answer == .later { item.laterUntilMs = item.answeredMs + UInt64(Limits.testLaterFor * 1000) }
        if answer == .doesNotWork { item.note = "Private note" }
        return item
    }

    func publish(_ tests: [BNTestItem], at date: Date) async throws {
        var progress = BNWorkspaceProgress()
        progress.workspaceID = workspace
        progress.tests = tests
        progress.updatedMs = ms(date)
        try await setup.host.pushHostEvent(.with { $0.workspaceProgressUpserted = progress })
        await phoneEventually("new progress") { model.hosts.first?.work.progress[workspace] == progress }
    }

    func rows(at date: Date, filter: NeedsYouFilter = .init()) -> [NeedsYouDoneToday.Entry] {
        NeedsYouDoneToday.entries(in: model, filter: filter, now: date, calendar: .current)
    }

    var values: NeedsYouValues {
        NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: .init(), now: Date(), model: model)
    }
}

@MainActor @Test
func a4081_onlyCurrentAnswersForTheLocalDayAndExactFilter() async throws {
    let scene = try await Scene81.start()
    defer { Task { await scene.setup.end() } }
    let day = try #require(Calendar.current.dateInterval(of: .day, for: .now))
    let now = day.start.addingTimeInterval(Limits.testLaterFor + 60)
    let works = scene.test("works", .works, at: now.addingTimeInterval(-5))
    let failed = scene.test("failed", .doesNotWork, at: now.addingTimeInterval(-10))
    let later = scene.test("later", .later, at: now.addingTimeInterval(-Limits.testLaterFor + 10))
    let open = scene.test("open", .open, at: now)
    let yesterday = scene.test("yesterday", .works, at: day.start.addingTimeInterval(-1))
    try await scene.publish([failed, later, open, yesterday, works], at: now)
    let rows = scene.rows(at: now)
    #expect(rows.map(\.answer) == ["Works", "Does not work", "Later"])
    #expect(rows.allSatisfy { $0.workspace == scene.snapshot.workspaces[0].name && $0.machine == scene.setup.record.name })
    let start = try #require(rows.first)
    #expect(abs(start.date.timeIntervalSince(now) + 5) < 1)
    #expect(scene.values.tests.map(\.itemID) == ["open"] && scene.values.count == 0)
    #expect(NeedsYouFilter().apply(to: scene.values).counts[.test] == 1)
    #expect(scene.rows(at: now.addingTimeInterval(11)).map(\.answer) == ["Works", "Does not work"])
    #expect(scene.rows(at: day.end).isEmpty)
    var filter = NeedsYouFilter(kind: .test, recordID: scene.record,
                                projectID: .init(recordID: scene.record, projectID: scene.snapshot.projects[0].projectID))
    #expect(scene.rows(at: now, filter: filter).count == 3)
    filter.kind = .do
    #expect(scene.rows(at: now, filter: filter).isEmpty)
    filter.kind = .all
    filter.recordID = "another"
    #expect(scene.rows(at: now, filter: filter).isEmpty)
    filter.recordID = nil
    filter.projectID = .init(recordID: "another", projectID: scene.snapshot.projects[0].projectID)
    #expect(scene.rows(at: now, filter: filter).isEmpty)
    filter.projectID = .init(recordID: scene.record, projectID: "another")
    #expect(scene.rows(at: now, filter: filter).isEmpty)

    try await scene.publish([scene.test("works", .open, at: now)], at: now.addingTimeInterval(1))
    #expect(scene.rows(at: now.addingTimeInterval(2)).isEmpty)
    #expect(scene.values.tests.map(\.itemID) == ["works"])
}

@MainActor @Test
func a4081_rejectsMalformedDuplicateExpiredAndStaleResults() async throws {
    let scene = try await Scene81.start()
    defer { Task { await scene.setup.end() } }
    let now = Calendar.current.startOfDay(for: .now).addingTimeInterval(Limits.testLaterFor + 60)
    let answered = now.addingTimeInterval(-1)
    let duplicate = scene.test("dup", .works, at: answered)
    var badNote = scene.test("worksWithNote", .works, at: answered)
    badNote.note = "Not valid"
    var noDate = scene.test("noDate", .doesNotWork, at: answered)
    noDate.answeredMs = 0
    var wrongLater = scene.test("wrongLater", .later, at: answered)
    wrongLater.laterUntilMs += 1
    let expired = scene.test("expired", .later, at: now.addingTimeInterval(-Limits.testLaterFor - 1))
    let future = scene.test("future", .works, at: now.addingTimeInterval(2))
    let unknown = scene.test("unknown", .unspecified, at: answered)
    let good = scene.test("good", .works, at: answered)
    try await scene.publish([duplicate, duplicate, badNote, noDate, wrongLater, expired, unknown, future, good], at: now)
    #expect(scene.rows(at: now).map(\.id.itemID) == ["good"])
    #expect(scene.rows(at: answered).isEmpty)
    var changed = scene.snapshot.workspaces[0]
    changed.createdMs = scene.ms(now)
    try await scene.setup.host.pushHostEvent(.with { $0.workspaceUpserted = changed })
    await phoneEventually("replacement workspace") { scene.model.hosts.first?.work.workspaces.first == changed }
    #expect(scene.rows(at: now).isEmpty)
    scene.model.add(scene.setup.record)
    #expect(scene.rows(at: now).isEmpty)
    await phoneEventually("new current connection") { scene.model.agentSource(on: scene.record) != nil }
    #expect(scene.rows(at: now).isEmpty)
    try await scene.publish([good], at: now)
    #expect(scene.rows(at: now).count == 1)
    scene.model.modelListsConnection[scene.record, default: 0] += 1
    #expect(scene.rows(at: now).isEmpty)
}

#if os(macOS)
@MainActor @Test
func a4081_expandAndCollapseTheMountedReadOnlyListAtCompactWidth() async throws {
    let scene = try await Scene81.start()
    defer { Task { await scene.setup.end() } }
    let now = Date()
    try await scene.publish([scene.test("done", .doesNotWork, at: now)], at: now)
    #expect(scene.values.isEmpty && scene.values.count == 0)
    let before = await scene.setup.host.commands
    let page = NeedsYouScreen(values: scene.values, approvalSource: scene.setup.notifier)
    let (screen, content) = PhoneSnapshot.laidOutView(of: page.environment(\.scenePhase, .active), dynamicTypeSize: .large)
    defer { screen.orderOut(nil) }
    #expect(a3012Nodes(content).contains { $0.id == "needsYou.doneToday" })

    let list = NeedsYouDoneToday(model: scene.model, filter: .init())
    let (window, view) = PhoneSnapshot.laidOutView(of: list.frame(width: 284), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    @MainActor func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == id }
    }
    #expect(node("needsYou.doneToday.entry") == nil)
    let button = try #require(node("needsYou.doneToday"))
    #expect(button.press())
    await phoneEventually("expanded answers") { node("needsYou.doneToday.entry") != nil }
    let row = try #require(node("needsYou.doneToday.entry"))
    let label = row.object.accessibilityLabel?() ?? ""
    #expect(label.contains("Does not work") && label.contains("Home Mac"))
    #expect(!label.contains("Private") && !label.contains("private-page"))
    #expect(node("needsYou.doneToday")?.press() == true)
    await phoneEventually("collapsed answers") { node("needsYou.doneToday.entry") == nil }
    #expect(await scene.setup.host.commands == before)
}
#endif
