import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor
private struct A4676Home {
    let app: AppModel
    let host: A35Host
    let board: DashboardController
    let work: NeedsYouWork
    let clock: A959States
    let project: AgentsProject.ID
    let other: AgentsProject.ID
    let pin: String
    let chief: NeedsYouChief
    let excluded: [String]
    var model: DashboardModel { board.model }

    static func run(_ test: @MainActor (Self) async throws -> Void) async throws {
        let application: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = application.perform(set, with: NSNumber(value: previous), with: key) }
        try await a4530App { app, host, _, _ in
            app.appIsActive = { true }
            let dock = try #require(app.host as? DockAppHost)
            let selection = try #require(app.work.selected)
            let id = selection.hostID, space = selection.workspace.workspaceID
            let project = AgentsProject.ID(hostID: id, projectID: selection.workspace.projectID)
            var state = try #require(app.hosts[id]?.work)
            var copy = try #require(selection.project)
            copy.projectID = BastionID.make()
            state.projects.append(copy)
            let other = AgentsProject.ID(hostID: id, projectID: copy.projectID)
            let sibling = try #require(state.workspaces.firstIndex { $0.workspaceID != space })
            state.workspaces[sibling].projectID = other.projectID
            let questions = [space, space, state.workspaces[sibling].workspaceID, ""].enumerated().map { index, workspace in
                BNChiefItem.with {
                    $0.itemID = BastionID.make()
                    $0.threadID = BastionID.make()
                    $0.createdMs = UInt64(index + 1)
                    $0.workspaceID = workspace
                    $0.kind = .question
                    $0.title = "Heading \(index)"
                    $0.body = "Keep this title?"
                    $0.choices = [.with { $0.choiceID = "keep"; $0.label = "Keep" },
                                  .with { $0.choiceID = "change"; $0.label = "Change" }]
                }
            }
            state.supportsCheckedChiefAnswers = true
            state.chief.items = questions
            app.hosts[id]?.work = state
            await host.set { command in
                guard case .answerCurrentChiefItem(let request) = command.body else { return nil }
                var reply = request.expectedItem
                reply.choiceID = request.answer.choiceID
                reply.answeredMs = reply.createdMs + 1
                return .chiefItem(reply)
            }
            dock.controller.attachDashboard()
            let board = try #require(dock.controller.dashboard)
            let model = board.model
            model.registeredApp = { [weak app] in app }
            model.layout = { .notion }
            let clock = A959States()
            model.needsYou.uptime = { clock.uptime }
            let work = NeedsYouWork(model: model, source: .app(app))
            NeedsYouWork.register(work, for: model)
            dock.window?.setContentSize(NSSize(width: 1400, height: 1600))
            dock.controller.home.show(page: .needsYou)
            model.refresh()
            let pin = NeedsYouKey.chief(id, questions[0].itemID)
            let chief = try #require(work.chief.first { $0.item.itemID == questions[1].itemID })
            let excluded = questions.dropFirst(2).map { NeedsYouKey.chief(id, $0.itemID) }
            model.focusNeedsYouProject(project, work: work)
            model.pickNeedsYou(pin)
            try await a923Until("first question pinned on Needs you") {
                board.view.layoutSubtreeIfNeeded()
                return model.needsYou.shown[pin]?.workPage == .needsYou && model.needsYou.projectID == project
            }
            model.page = .overview
            model.refresh()
            let scene = Self(app: app, host: host, board: board, work: work, clock: clock, project: project,
                             other: other, pin: pin, chief: chief, excluded: excluded)
            try await a923Until("Home can review the second question") {
                scene.button("review")?.isAccessibilityEnabled?() == true && model.needsYou.shown[pin] == nil
            }
            try #require(model.needsYou.picked == pin && model.needsYou.projectID == project)
            try await test(scene)
            #expect(dock.window?.isVisible != true)
        }
    }

    func button(_ suffix: String, for row: String? = nil) -> AnyObject? {
        board.view.layoutSubtreeIfNeeded()
        let id = HomeOverviewID.button("\(row ?? chief.id).\(suffix)")
        var pending: [AnyObject] = [board.view]
        var seen = [ObjectIdentifier: AnyObject]()
        while let node = pending.popLast() {
            guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
            if node.accessibilityIdentifier?() == id { return node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func review() async throws -> UUID {
        try #require(button("review")?.accessibilityPerformPress?() == true)
        try await a923Until("whole second question in view") {
            board.view.layoutSubtreeIfNeeded()
            return model.needsYou.shown[chief.id]?.chiefGeneration != nil && model.needsYou.inView.contains(chief.id)
        }
        #expect(!model.needsYouArmed(chief.id))
        #expect(model.needsYou.picked == pin)
        try await a923Until("arm the visible choice after its delay") {
            if !model.needsYouArmed(chief.id) {
                clock.advance(NeedsYouModel.armDelay)
                model.objectWillChange.send()
            }
            return button("choice.1")?.isAccessibilityEnabled?() == true && model.needsYouArmed(chief.id)
        }
        return try #require(model.needsYou.shown[chief.id]?.token)
    }

    func answers() async -> [BNCommand.OneOf_Body] {
        await host.commands.compactMap {
            switch $0.body {
            case .answerCurrentChiefItem, .answerChiefItem: $0.body
            default: nil
            }
        }
    }
}

@MainActor @Test func a4676_visibleQuestionSendsOnceWithoutStealingTheProjectPin() async throws {
    try await A4676Home.run { scene in
        for key in scene.excluded {
            #expect(scene.button("review", for: key) == nil)
            #expect(scene.button("open", for: key)?.isAccessibilityEnabled?() == true)
        }
        let token = try await scene.review()
        #expect(await scene.answers().isEmpty)
        await scene.host.hold { if case .answerCurrentChiefItem = $0.body { return true }; return false }
        do {
            try #require(scene.button("choice.1")?.accessibilityPerformPress?() == true)
            try await a35Until("one checked answer") { await scene.answers().count == 1 }
            #expect(!scene.work.answer(scene.chief, choiceID: "keep", homeToken: token))
            #expect(scene.model.needsYou.picked == scene.pin)
            scene.app.hosts[scene.project.hostID]?.work.chief.items.removeAll { $0.itemID == scene.chief.item.itemID }
            scene.work.refresh()
            #expect(scene.work.done.isEmpty)
        } catch {
            await scene.host.release()
            throw error
        }
        await scene.host.release()
        try await a35Until("confirmed answer") { scene.work.done.count == 1 }
        let answers = await scene.answers()
        try #require(answers.count == 1)
        guard case .answerCurrentChiefItem(let request) = answers[0] else {
            Issue.record("Expected a checked answer")
            return
        }
        #expect(CheckedChiefAnswer.matches(request.expectedItem, scene.chief.item))
        #expect(request.answer.choiceID == "change" && request.answer.note.isEmpty)
        #expect(scene.model.needsYou.picked == scene.pin && scene.model.needsYou.projectID == scene.project)
        scene.model.page = .needsYou
        try await a923Until("original pin is still in front") {
            scene.board.view.layoutSubtreeIfNeeded()
            return scene.model.needsYou.shown[scene.pin]?.workPage == .needsYou
        }
    }
}

@MainActor @Test func a4676_filterRoundTripRetiresTheOldTokenAndQueuedAnswer() async throws {
    try await A4676Home.run { scene in
        let model = scene.model, work = scene.work
        let old = try await scene.review()
        model.focusNeedsYouProject(nil, work: work)
        model.focusNeedsYouProject(scene.project, work: work)
        scene.clock.advance(NeedsYouModel.armDelay)
        #expect(!model.currentWorkCard(scene.chief.id, token: old))
        #expect(!work.answer(scene.chief, choiceID: "keep", homeToken: old))
        try await a923Until("the old review closed") {
            scene.button("review") != nil && model.needsYou.shown[scene.chief.id] == nil
        }
        let fresh = try await scene.review()
        #expect(fresh != old)
        #expect(!work.answer(scene.chief, choiceID: "keep", homeToken: old))
        try #require(work.answer(scene.chief, choiceID: "change", homeToken: fresh))
        model.focusNeedsYouProject(nil, work: work)
        try await a923Until("queued click retired") { work.sending.isEmpty }
        #expect(work.done.isEmpty && model.needsYou.picked == scene.pin)
        #expect(await scene.answers().isEmpty)
    }
}

@MainActor @Test func a4676_liveMembershipIsUniqueEvenBeforeHomeRedraws() async throws {
    try await A4676Home.run { scene in
        let token = try await scene.review()
        let id = scene.project.hostID, chief = scene.chief
        let original = try #require(scene.app.hosts[id]?.work)
        let index = try #require(original.workspaces.firstIndex { $0.workspaceID == chief.item.workspaceID })
        let project = try #require(original.projects.first { $0.projectID == scene.project.projectID })
        for edit: (inout WorkState) -> Void in [
            { $0.chief.items.append(chief.item) },
            { $0.chief.items.removeAll() },
            { $0.projects.append(project) },
            { $0.projects.removeAll() },
            { $0.workspaces.append(original.workspaces[index]) },
            { $0.workspaces.remove(at: index) },
            { $0.workspaces[index].projectID = scene.other.projectID }
        ] {
            var changed = original
            edit(&changed)
            scene.app.hosts[id]?.work = changed
            #expect(!scene.model.needsYouArmed(chief.id))
            #expect(!scene.work.answer(chief, choiceID: "change", homeToken: token))
        }
        scene.work.refresh()
        try await a923Until("moved workspace keeps only Open") {
            scene.button("open") != nil && scene.button("review") == nil && scene.model.needsYou.shown[chief.id] == nil
        }
        #expect(scene.work.sending.isEmpty && scene.work.done.isEmpty)
        #expect(await scene.answers().isEmpty)
    }
}
