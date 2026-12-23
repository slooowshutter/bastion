import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor
private struct A4618Visit {
    let app: AppModel
    let host: A35Host
    let board: DashboardController
    let work: NeedsYouWork
    let chief: NeedsYouChief
    let receipts: Shared<[String]>
    var model: DashboardModel { board.model }
    var key: String { chief.id }

    static func run(home: Bool = false, checked: Bool = true, _ test: @MainActor (Self) async throws -> Void) async throws {
        try await a4530App { app, host, _, _ in
            app.appIsActive = { true }
            let dock = try #require(app.host as? DockAppHost)
            let selected = try #require(app.work.selected)
            let question = BNChiefItem.with {
                $0.itemID = BastionID.make()
                $0.threadID = BastionID.make()
                $0.createdMs = 10
                $0.workspaceID = selected.workspace.workspaceID
                $0.kind = .question
                $0.title = "Which heading?"
                $0.body = "Choose the title.\nCaf\u{e9}"
                $0.choices = [.with { $0.choiceID = "1"; $0.label = "First" },
                              .with { $0.choiceID = "2"; $0.label = "Second" }]
            }
            app.hosts[selected.hostID]?.work.supportsCheckedChiefAnswers = checked
            app.hosts[selected.hostID]?.work.chief.items = [question]
            await host.set { command in
                let answer: BNAnswerChiefItem
                switch command.body {
                case .answerCurrentChiefItem(let request): answer = request.answer
                case .answerChiefItem(let request): answer = request
                default: return nil
                }
                var reply = question
                reply.choiceID = answer.choiceID
                reply.note = answer.note
                reply.answeredMs = 11
                return .chiefItem(reply)
            }
            dock.controller.attachDashboard()
            let board = try #require(dock.controller.dashboard)
            let model = board.model
            model.registeredApp = { [weak app] in app }
            model.layout = { home ? .notion : .classic }
            let receipts = Shared<[String]>([])
            model.announcements.receiptWindow = { _ in true }
            model.announcements.showReceipt = { _, line in receipts.change { $0.append(line) } }
            let work = NeedsYouWork(model: model, source: .app(app))
            NeedsYouWork.register(work, for: model)
            dock.window?.setContentSize(NSSize(width: 1400, height: 1600))
            if home { dock.controller.home.show(page: .overview) }
            else { dock.controller.openDashboard(page: .needsYou, alone: true) }
            model.refresh()
            let chief = try #require(work.chief.first)
            try #require(chief.current?.checked == checked)
            let visit = Self(app: app, host: host, board: board, work: work, chief: chief, receipts: receipts)
            if !home { try await visit.arm() }
            try await test(visit)
            #expect(dock.window?.isVisible != true)
        }
    }

    func answers() async -> [BNCommand.OneOf_Body] {
        await host.commands.compactMap { command in
            switch command.body {
            case .answerCurrentChiefItem, .answerChiefItem: command.body
            default: nil
            }
        }
    }

    func arm() async throws {
        try await a923Until("visible question and its socket generation") {
            board.view.layoutSubtreeIfNeeded()
            return model.needsYouArmed(key, card: .chief(chief.card))
        }
    }

    func press(_ suffix: String) async throws {
        let id = HomeOverviewID.button("\(key).\(suffix)")
        func button() -> AnyObject? {
            board.view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [board.view]
            var seen = [ObjectIdentifier: AnyObject]()
            while let node = pending.popLast() {
                guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
                if node.accessibilityIdentifier?() == id { return node }
                pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a923Until("Home control \(suffix)") { button()?.isAccessibilityEnabled?() == true }
        try #require(button()?.accessibilityPerformPress?() == true)
    }
}

@MainActor @Test func a4618_homeReviewCanCancelThenSendJustOneVisibleChoice() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: previous), with: key) }
    try await A4618Visit.run(home: true) { visit in
        let model = visit.model, work = visit.work, chief = visit.chief
        #expect(model.needsYou.shown[chief.id] == nil)
        try await visit.press("review")
        try await visit.arm()
        let old = try #require(model.needsYou.shown[chief.id]?.token)
        #expect(!work.answer(chief, choiceID: "1"))
        try await visit.press("cancel")
        try await a923Until("collapsed") { model.needsYou.shown[chief.id] == nil }
        try await visit.press("review")
        try await visit.arm()
        #expect(!work.answer(chief, choiceID: "1", homeToken: old))
        #expect(await visit.answers().isEmpty)
        await visit.host.hold { if case .answerCurrentChiefItem = $0.body { return true }; return false }
        try await visit.press("choice.1")
        try await a35Until("the chosen answer reached the paired Mac") { await visit.answers().count == 1 }
        let sent = await visit.answers()
        guard case .answerCurrentChiefItem(let request) = sent.first else {
            Issue.record("Expected a checked Chief question")
            await visit.host.release()
            return
        }
        #expect(CheckedChiefAnswer.matches(request.expectedItem, chief.item))
        #expect(request.answer.choiceID == "2" && request.answer.note.isEmpty)
        #expect(!work.answer(chief, choiceID: "2", homeToken: model.needsYou.shown[chief.id]?.token))
        visit.app.hosts[chief.hostID]?.work.chief.items = []
        work.refresh()
        #expect(work.chief == [chief] && work.done.isEmpty)
        await visit.host.release()
        try await a35Until("one confirmed answer") { work.done.count == 1 }
        #expect(work.chief.isEmpty && work.done.first?.how == "Second")
        #expect(visit.receipts.value == ["Answer sent to Chief"])
        #expect(await visit.answers().count == 1)
    }
}

@MainActor @Test(arguments: [true, false])
func a4618_listUsesOnlyTheAdvertisedCommandWithTheCurrentNote(_ checked: Bool) async throws {
    try await A4618Visit.run(checked: checked) { scene in
        let token = try #require(scene.model.needsYou.shown[scene.key]?.token)
        let controls = NeedsYouChiefAnswers(model: scene.model, work: scene.work, chief: scene.chief, token: token)
        let stale = controls.action(for: "1")
        scene.work.notes[scene.key] = "  My answer  "
        stale()
        #expect(scene.work.sending.isEmpty)
        let current = controls.action(for: "2")
        current()
        current()
        try await a35Until("one confirmed list answer") { scene.work.done.count == 1 }
        let sent = await scene.answers()
        try #require(sent.count == 1)
        switch sent[0] {
        case .answerCurrentChiefItem(let request):
            #expect(checked && request.answer.note == "My answer" && request.answer.choiceID == "2")
        case .answerChiefItem(let request):
            #expect(!checked && request.note == "My answer" && request.choiceID == "2")
        default: Issue.record("Unexpected command")
        }
    }
}

@MainActor @Test func a4618_coverChangedCapabilityAndReplacedQuestionBlockStaleAnswers() async throws {
    try await A4618Visit.run { scene in
        let work = scene.work, chief = scene.chief
        let host = try #require(scene.app.hosts[chief.hostID])
        let root = try #require(scene.board.presentationWindow?.contentView)
        let cover = NSView(frame: root.bounds)
        root.addSubview(cover)
        #expect(!work.answer(chief, choiceID: "1"))
        cover.removeFromSuperview()
        for edit: (inout WorkState) -> Void in [
            { $0.chief.items[0].body = "Choose the title.\nCafe\u{301}" },
            { $0.chief.items.append(chief.item) }, { $0.chief.items.removeAll() },
            { $0.supportsCheckedChiefAnswers = false }, { $0.chief.items[0].choices.reverse() }
        ] {
            var changed = host.work
            edit(&changed)
            scene.app.hosts[chief.hostID]?.work = changed
            #expect(!work.answer(chief, choiceID: "1"))
            scene.app.hosts[chief.hostID] = host
            work.refresh()
            try await scene.arm()
        }
        scene.app.hosts[chief.hostID]?.state.epoch = 99
        #expect(!work.answer(chief, choiceID: "1"))
        #expect(await scene.answers().isEmpty)
    }
}

@MainActor @Test func a4618_correctingABlankNoteSendsOnceAfterTheButtonsSettle() async throws {
    try await A4618Visit.run { scene in
        let since = scene.model.needsYou.shownSince[scene.key]
        #expect(!scene.work.answer(scene.chief, choiceID: "", note: " "))
        try await a923Until("the refusal moves the buttons") {
            scene.board.view.layoutSubtreeIfNeeded()
            return scene.model.needsYou.shownSince[scene.key] != since
        }
        scene.work.notes[scene.key] = "Please use the short title."
        try await scene.arm()
        try #require(scene.work.answer(scene.chief, choiceID: "", note: "Please use the short title."))
        try await a35Until("one confirmed note after the refusal") { scene.work.done.count == 1 }
        #expect(await scene.answers().count == 1)
        #expect(scene.model.needsYou.refusal == nil)
    }
}

@MainActor @Test func a4618_queuedNoteCannotCrossAChangeOfInputOrPage() async throws {
    try await A4618Visit.run { scene in
        scene.work.notes[scene.key] = "Use an example"
        try #require(scene.work.answer(scene.chief, choiceID: "", note: "Use an example"))
        scene.work.notes[scene.key] = "A different answer"
        try await a35Until("the note changed before submission") { scene.work.sending.isEmpty }
        try await scene.arm()
        try #require(scene.work.answer(scene.chief, choiceID: "1", note: "A different answer"))
        scene.model.page = .overview
        try await a35Until("the visit ended before submission") { scene.work.sending.isEmpty }
        #expect(await scene.answers().isEmpty)
        #expect(scene.work.done.isEmpty && scene.receipts.value.isEmpty)
    }
}

@MainActor @Test(arguments: ["wrong", "refused", "reconnect"])
func a4618_unconfirmedAnswerDoesNotAdvanceOrRetry(_ failure: String) async throws {
    try await A4618Visit.run { scene in
        let host = scene.host
        await host.hold { if case .answerCurrentChiefItem = $0.body { return true }; return false }
        if failure == "wrong" {
            await host.set { command in
                guard case .answerCurrentChiefItem(let request) = command.body else { return nil }
                var reply = request.expectedItem
                reply.choiceID = request.answer.choiceID
                reply.answeredMs = 11
                reply.title += " changed"
                return .chiefItem(reply)
            }
        } else if failure == "refused" {
            await host.set { _ in .error(.with { $0.code = .failedPrecondition; $0.message = "Host detail" }) }
        }
        try #require(scene.work.answer(scene.chief, choiceID: "1"))
        try await a35Until("one pending answer") { await scene.answers().count == 1 }
        if failure == "reconnect" { scene.app.hosts[scene.chief.hostID]?.state.epoch = 99 }
        await host.release()
        try await a35Until("the send ended") { scene.work.sending.isEmpty }
        #expect(scene.work.done.isEmpty && scene.model.needsYou.advancedWork == nil)
        #expect(scene.model.needsYou.refusal?.text == NeedsYouChiefSubmission.unconfirmed)
        #expect(await scene.answers().count == 1)
    }
}
