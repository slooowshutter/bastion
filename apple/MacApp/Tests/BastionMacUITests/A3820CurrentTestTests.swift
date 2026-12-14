import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private struct Review20 {
    let app: AppModel
    let model: DashboardModel
    let work: NeedsYouWork
    let commands: Shared<[BNCommand]>
    let host = "rec-box"

    func arm() throws -> NeedsYouTest {
        work.refresh()
        let test = try #require(work.tests.first)
        model.needsYou.shown[test.id] = .init(card: .test(test.card), token: UUID(),
                                            since: model.needsYou.uptime() - NeedsYouModel.armDelay)
        model.needsYou.inView.insert(test.id)
        return test
    }

    func submitted() throws -> BNAnswerCurrentTest {
        let all = commands.value
        try #require(all.count == 1)
        guard case .answerCurrentTest(let check) = all[0].body else {
            Issue.record("Expected only the checked answer")
            throw ConnectionError.stopped
        }
        return check
    }
}

@MainActor private func review20(
    refused: Bool = false, _ test: @MainActor (Review20) async throws -> Void
) async throws {
    let commands = Shared<[BNCommand]>([])
    try await withFixApp(answer: { request in
        switch request.body {
        case .answerTestItem, .answerCurrentTest:
            commands.change { $0.append(request) }
            if refused { return .error(.with { $0.code = .invalidArgument; $0.message = "Private diagnostics" }) }
            return .done(.init())
        default: return nil
        }
    }) { app, dock in
        try await a35Until("the test host stream") { app.hosts["rec-box"]?.state.epoch != nil }
        let projectID = BastionID.make()
        var space = a959Workspace(BastionID.make(), "Research")
        space.projectID = projectID
        var state = WorkState()
        state.projects = [.with { $0.projectID = projectID; $0.name = "Study"; $0.kind = .git; $0.createdMs = 1 }]
        state.workspaces = [space]
        let item = a1712Item("caf\u{e9}", "Review", url: "/test", steps: ["One", "", "caf\u{e9}"])
        state.progress[space.workspaceID] = a1712Progress(space.workspaceID, .building, .working, next: "Verify", tests: [item])
        app.hosts["rec-box"]?.work = state
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        let work = NeedsYouWork(model: model, source: .app(app))
        NeedsYouWork.register(work, for: model)
        dock.controller.openDashboard(page: .needsYou)
        dock.rootView.layoutSubtreeIfNeeded()
        try await test(Review20(app: app, model: model, work: work, commands: commands))
    }
}

@MainActor @Test(arguments: [BNTestAnswer.works, .later, .doesNotWork])
func a3820_liveAppSendsOneCheckedAnswerWithTheWholePublishedReview(_ answer: BNTestAnswer) async throws {
    try await review20 { scene in
        let test = try scene.arm()
        let current = try #require(test.current)
        let note = answer == .doesNotWork ? "  Button stays grey.  " : ""
        if answer == .doesNotWork {
            scene.work.openNote(test)
            scene.work.notes[test.id] = note
        }
        try #require(scene.work.answer(test, answer, note: note))
        #expect(!scene.work.answer(test, answer, note: note))
        try await a35Until("the host confirmed the answer") { scene.work.done.count == 1 }
        let sent = try scene.submitted()
        #expect(sent.expectedItem == test.item)
        #expect(sent.expectedItem.steps == ["One", "", "caf\u{e9}"])
        #expect(sent.projectID == current.request.projectID && sent.workspaceCreatedMs == 1)
        #expect(sent.branch == "bern/" + test.workspaceID && sent.progressUpdatedMs == a959NowMs)
        #expect(sent.answer.workspaceID == test.workspaceID && sent.answer.itemID == test.item.id)
        #expect(sent.answer.answer == answer)
        #expect(sent.answer.note == (answer == .doesNotWork ? "Button stays grey." : ""))
        #expect(scene.work.notes[test.id] == nil)
    }
}

@MainActor @Test func a3820_changedReviewKeepsItsNoteWithoutApplyingItToAReplacement() async throws {
    try await review20 { scene in
        let test = try scene.arm()
        scene.work.openNote(test)
        let note = "The chart is empty."
        scene.work.notes[test.id] = note
        scene.app.hosts[scene.host]?.work.progress[test.workspaceID]?.tests[0].steps[2] = "cafe\u{301}"
        #expect(!scene.work.answer(test, .doesNotWork, note: note))
        let replacement = try scene.arm()
        #expect(test.card != replacement.card)
        #expect(!scene.work.canAnswer(replacement))
        #expect(!scene.work.answer(replacement, .doesNotWork, note: note))
        #expect(scene.work.notes[test.id] == note && scene.commands.value.isEmpty)
        scene.work.cancelNote(test.id)
        #expect(scene.work.canAnswer(replacement))
    }
}

@MainActor @Test func a3820_changedBranchProgressHostAndDuplicateItemsInvalidateDisplayedReview() async throws {
    try await review20 { scene in
        let original = try #require(scene.app.hosts[scene.host])
        let initial = try scene.arm()
        let id = initial.workspaceID
        for change: (inout WorkState) -> Void in [
            { $0.workspaces[0].branch += "-other" }, { $0.workspaces[0].createdMs += 1 },
            { $0.workspaces[0].state = .failed }, { $0.workspaces[0].moveID = BastionID.make() },
            { $0.projects[0].createdMs += 1 }, { $0.projects[0].kind = .unspecified },
            { $0.progress[id]?.updatedMs += 1 }, { $0.progress[id]?.workspaceID = BastionID.make() },
            { $0.progress[id]?.tests[0].id = "cafe\u{301}" },
            { $0.progress[id]?.tests.append(initial.item) },
            { $0.progress[id]?.tests[0].answer = .unspecified }
        ] {
            var changed = original.work
            change(&changed)
            scene.app.hosts[scene.host]?.work = changed
            #expect(!scene.work.answer(initial, .works))
            scene.app.hosts[scene.host] = original
            _ = try scene.arm()
        }
        scene.app.hosts[scene.host]?.state.epoch = 2
        #expect(!scene.work.answer(initial, .later))
        scene.app.hosts[scene.host] = original
        scene.app.hosts[scene.host]?.welcomeHostID = "elsewhere"
        #expect(!scene.work.answer(initial, .works))
        scene.app.hosts[scene.host] = original
        #expect(scene.commands.value.isEmpty && scene.work.sending.isEmpty)
    }
}

@MainActor @Test func a3820_oldHostRefusalAndReconnectNeverRetryAsUnchecked() async throws {
    try await review20(refused: true) { scene in
        let test = try scene.arm()
        try #require(scene.work.answer(test, .works))
        try await a35Until("the host declined the new command") { scene.work.failed[test.id] != nil }
        let message = try #require(scene.work.failed[test.id])
        #expect(!message.contains("Private diagnostics") && scene.work.done.isEmpty)
        _ = try scene.submitted()
        let original = try #require(scene.app.hosts[scene.host])
        let replacement = try await a923Connect(A923Host(version: 1))
        _ = try scene.arm()
        scene.app.hosts[scene.host]?.connection = replacement
        #expect(!scene.work.answer(test, .later))
        scene.app.hosts[scene.host] = original
        await replacement.stop()
        #expect(scene.commands.value.count == 1)
    }
}
