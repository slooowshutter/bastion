import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private let a4104Stamp = a959NowMs + 60_000
private let a4104Later = UInt64(Limits.testLaterFor * 1000)

private func a4104Item(_ id: String, _ answer: BNTestAnswer, ago: UInt64 = 0) -> BNTestItem {
    var item = a1712Item(id, "Review", url: "/private", answer: answer, steps: ["Private step"])
    if answer != .open { item.answeredMs = a4104Stamp - ago }
    if answer == .later { item.laterUntilMs = item.answeredMs + a4104Later }
    if answer == .doesNotWork { item.note = "Private note" }
    return item
}

@MainActor
private struct A4104Scene {
    let app: AppModel
    let board: DashboardController
    let work: NeedsYouWork
    let workspace: String
    let project: String
    var model: DashboardModel { board.model }
    let record = "rec-box"

    func publish(_ items: [BNTestItem], updated: UInt64 = a4104Stamp) {
        app.hosts[record]?.work.progress[workspace] = a1712Progress(workspace, .building, .working, next: "",
                                                                 tests: items, updated: updated)
        work.refresh()
    }

    static func visit(_ check: @MainActor (Self) async throws -> Void) async throws {
        try await withFixApp { app, dock in
            try await a35Until("the test host stream") { app.hosts["rec-box"]?.state.epoch != nil }
            let project = BastionID.make()
            var space = a959Workspace(BastionID.make(), "Research")
            space.projectID = project
            var state = WorkState()
            state.projects = [.with { $0.projectID = project; $0.name = "Study"; $0.kind = .git; $0.createdMs = 1 }]
            state.workspaces = [space]
            app.hosts["rec-box"]?.work = state
            app.hosts["rec-box"]?.clockOffset = 60
            dock.controller.attachDashboard()
            let board = try #require(dock.controller.dashboard)
            let model = board.model
            model.registeredApp = { [weak app] in app }
            model.clock = { a959Now }
            model.timeZone = .gmt
            let work = NeedsYouWork(model: model, source: .app(app))
            NeedsYouWork.register(work, for: model)
            dock.controller.openDashboard(page: .needsYou, alone: true)
            dock.rootView.layoutSubtreeIfNeeded()
            try await check(Self(app: app, board: board, work: work, workspace: space.workspaceID, project: project))
        }
    }
}

@MainActor @Test func a4104_progressAfterReopeningUsesTheDashboardClockAndFiltersWithoutChangingOpenCounts() async throws {
    try await A4104Scene.visit { scene in
        let work = scene.work, model = scene.model
        scene.publish([a4104Item("later", .later, ago: a4104Later - 1000),
                       a4104Item("failed", .doesNotWork, ago: 1_800_000), a4104Item("works", .works),
                       a4104Item("open", .open), a4104Item("old", .works, ago: 86_400_000)])
        let reopened = NeedsYouWork(model: model, source: .app(scene.app))
        let rows = reopened.doneToday
        #expect(rows.map(\.how) == ["Works", "Does not work", "Later"])
        #expect(rows.allSatisfy { $0.title == "Research · Box" && $0.fromProgress })
        let first = try #require(rows.first)
        #expect(first.at == a959Now)
        #expect(model.doneWords(first) == "Works at \(model.clock(of: a959Now))")
        #expect(work.done.isEmpty && work.count == 1 && work.tests.map(\.item.id) == ["open"])
        #expect(work.doneToday(kind: .todo).isEmpty)
        #expect(work.doneToday(kind: .test) == rows)
        model.needsYou.projectID = .init(hostID: scene.record, projectID: "different")
        #expect(work.doneToday.isEmpty)
        model.needsYou.projectID = .init(hostID: "other", projectID: scene.project)
        #expect(work.doneToday.isEmpty)
        model.needsYou.projectID = .init(hostID: scene.record, projectID: scene.project)
        #expect(work.doneToday == rows)
        model.clock = { a959Now.addingTimeInterval(1) }
        #expect(work.doneToday.map(\.how) == ["Works", "Does not work"])
        // 14:23 UTC is 00:23 the next day on this Dashboard.
        model.timeZone = try #require(TimeZone(secondsFromGMT: 36_000))
        #expect(work.doneToday.map(\.how) == ["Works"])
        scene.publish([a4104Item("works", .open)])
        #expect(work.doneToday.isEmpty && work.count == 1)
    }
}

@MainActor @Test func a4104_invalidReplacedOrUnsupportedProgressCannotSupplyReceipts() async throws {
    try await A4104Scene.visit { scene in
        let work = scene.work, app = scene.app, id = scene.record
        let good = a4104Item("good", .works)
        var wrongNote = a4104Item("wrong", .works)
        wrongNote.note = "Private"
        var wrongDate = a4104Item("when", .later)
        wrongDate.laterUntilMs += 1
        var future = a4104Item("future", .doesNotWork)
        future.answeredMs += 1
        let duplicate = a4104Item("dup", .works)
        let bad = [duplicate, duplicate, wrongDate, wrongNote, future, a4104Item("old", .later, ago: a4104Later),
                   a4104Item("unknown", .unspecified)]
        scene.publish(bad)
        #expect(work.doneToday.isEmpty)
        scene.publish([good], updated: a4104Stamp + 1)
        #expect(work.doneToday.isEmpty)
        scene.publish([good] + bad)
        try #require(work.doneToday.count == 1)
        let original = try #require(app.hosts[id])
        for change: (inout AppModel.Host) -> Void in [
            { $0.state.epoch = nil }, { $0.state.epoch = 2 }, { $0.connectionState = .disconnected },
            { $0.welcomeHostID = "elsewhere" }, { $0.verifiedClockOffset = nil }, { $0.verifiedClockOffset = .infinity },
            { $0.work.workspaces[0].state = .archived }, { $0.work.workspaces[0].moveID = BastionID.make() },
            { $0.work.workspaces[0].createdMs += 1 }, { $0.work.workspaces[0].branch = "changed" },
            { $0.work.projects[0].chief = true }, { $0.work.projects[0].kind = .unspecified },
            { $0.work.workspaces[0].name = "Unsafe\nName" }, { $0.work.progress[scene.workspace]?.tests = [] }
        ] {
            var host = original
            change(&host)
            app.hosts[id] = host
            #expect(work.doneToday.isEmpty)
            app.hosts[id] = original
        }
        app.pairing.receive(.welcome(.with { $0.protocol = Limits.protocolVersionMin }), fromHost: id)
        #expect(work.doneToday.isEmpty)
    }
}

@MainActor @Test func a4104_sameLocalConfirmationAppearsOnceAndAnIndependentAnswerStillShows() async throws {
    try await A4104Scene.visit { scene in
        let work = scene.work, model = scene.model
        scene.publish([a4104Item("review", .open)], updated: a4104Stamp - 1)
        let test = try #require(work.tests.first)
        model.needsYou.shown[test.id] = .init(card: .test(test.card), token: UUID(),
                                            since: model.needsYou.uptime() - NeedsYouModel.armDelay)
        model.needsYou.inView.insert(test.id)
        try #require(work.answer(test, .works))
        try await a35Until("the local confirmation") { work.done.count == 1 }
        scene.publish([a4104Item("review", .works), a4104Item("second", .works)])
        let rows = work.doneToday
        #expect(rows.count == 2 && rows.filter(\.fromProgress).count == 1)
        #expect(model.doneWords(try #require(rows.first { !$0.fromProgress })).contains("by you"))
        #expect(work.count == 0)
    }
}

@MainActor @Test func a4104_mountedReceiptSpeaksTheWorkspaceMachineAndAnswerWithoutPrivateFields() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    try await A4104Scene.visit { scene in
        scene.publish([a4104Item("review", .doesNotWork)])
        let text = "Research · Box, Does not work at \(scene.model.clock(of: a959Now))"
        try await a923Until("a neutral receipt on the mounted Dashboard") {
            scene.board.view.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [scene.board.view]
            var seen = Set<ObjectIdentifier>()
            while let node = stack.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityLabel?() == text { return true }
                stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return false
        }
        #expect(scene.work.count == 0)
    }
}
