import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private struct NextTestScene {
    let setup: A710Setup
    let answers = NeedsYouAnswers()
    let progress: BNWorkspaceProgress
    let filter: NeedsYouFilter

    static func start() async throws -> Self {
        let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
        var snapshot = phoneSnapshot(workspace: BastionID.make())
        let project = BastionID.make()
        snapshot.projects[0].projectID = project
        snapshot.projects[0].kind = .git
        snapshot.projects[0].createdMs = 1
        snapshot.workspaces[0].projectID = project
        snapshot.workspaces[0].createdMs = 2
        var progress = BNWorkspaceProgress()
        progress.workspaceID = snapshot.workspaces[0].workspaceID
        progress.updatedMs = 3
        progress.tests = ["one", "two", "three"].map { name in
            .with { $0.id = name; $0.title = name; $0.answer = .open }
        }
        snapshot.workspaceProgress = [progress]
        await setup.host.set(snapshot: snapshot)
        setup.model.start()
        setup.model.setActive(true, chatID: nil)
        await phoneEventually("Current Mac") { setup.model.agentSource(on: setup.record.id) != nil }
        let id = NeedsYouProject.ID(recordID: setup.record.id, projectID: project)
        let filter = NeedsYouFilter(kind: .test, recordID: setup.record.id, projectID: id)
        let scene = Self(setup: setup, progress: progress, filter: filter)
        scene.answers.testVisit(true)
        return scene
    }

    var model: PhoneModel { setup.model }

    var tests: [NeedsYouTest] {
        let values = NeedsYouValues.of(hosts: model.hosts, facts: model.chatFacts, answers: answers.state, now: Date(), model: model)
        return filter.apply(to: values).visible.tests
    }

    func status(_ next: NeedsYouNextTest) -> NeedsYouNextTest.State {
        next.state(visible: tests, filter: filter, answers: answers, model: model)
    }

    func publish(_ update: BNWorkspaceProgress) async throws {
        try await setup.host.pushHostEvent(.with { $0.workspaceProgressUpserted = update })
        await phoneEventually("Answer published") { model.hosts.first?.work.progress[update.workspaceID] == update }
    }
}

@MainActor @Test func a4406_onlyAConfirmedAnswerRevealsTheSameNextTestInTheSameVisit() async throws {
    let scene = try await NextTestScene.start()
    defer { Task { await scene.setup.end() } }
    let old = scene.tests
    #expect(old.map(\.itemID) == ["one", "two", "three"])
    let test = try #require(old.first)
    let answers = scene.answers
    answers.send(.works, note: "", for: test, model: scene.model)
    let next = try #require(NeedsYouNextTest(after: test, visible: old, filter: scene.filter, answers: answers))
    #expect(next.key.itemID == "two" && scene.status(next) == .waiting)
    #expect(next.state(visible: Array(old.dropFirst()), filter: scene.filter, answers: answers, model: scene.model) == .waiting)
    await phoneEventually("Receipt") { answers.confirmedTest(in: scene.model) == next.submission }
    #expect(scene.status(next) == .reveal)
    #expect(next.state(visible: old, filter: scene.filter, answers: answers, model: scene.model) == .waiting)
    #expect(next.state(visible: Array(old.suffix(1)), filter: scene.filter, answers: answers, model: scene.model) == .cancel)
    #expect(next.state(visible: scene.tests, filter: .init(), answers: answers, model: scene.model) == .cancel)
    var published = scene.progress
    published.updatedMs += 1
    published.tests[0].answer = .works
    published.tests[0].answeredMs = published.updatedMs
    try await scene.publish(published)
    #expect(scene.status(next) == .reveal)
    published.tests[1].steps = ["Different question under the same ID"]
    published.updatedMs += 1
    try await scene.publish(published)
    #expect(scene.status(next) == .cancel)
    #expect(answers.confirmedTest(in: scene.model) == next.submission)
    let commands = await scene.setup.host.commands.filter { if case .setPresence = $0 { false } else { true } }
    #expect(commands.count == 1)
    guard case .answerCurrentTest(let sent)? = commands.first else { Issue.record("Missing checked answer"); return }
    #expect(sent.answer.itemID == "one" && sent.answer.answer == .works)
}

@MainActor @Test func a4406_navigationAndLastItemCannotStartASecondReveal() async throws {
    let scene = try await NextTestScene.start()
    defer { Task { await scene.setup.end() } }
    let old = scene.tests
    let first = try #require(old.first)
    scene.answers.send(.later, note: "", for: first, model: scene.model)
    let pending = try #require(NeedsYouNextTest(after: first, visible: old, filter: scene.filter, answers: scene.answers))
    scene.answers.testVisit(false)
    scene.answers.testVisit(true)
    await phoneEventually("Only the first answer completed") { scene.answers.state.sending.isEmpty }
    #expect(scene.status(pending) == .cancel && scene.answers.confirmedTest(in: scene.model) == nil)
    let visible = scene.tests
    let last = try #require(visible.last)
    scene.answers.send(.doesNotWork, note: "Review the last question", for: last, model: scene.model)
    #expect(NeedsYouNextTest(after: last, visible: visible, filter: scene.filter, answers: scene.answers) == nil)
    await phoneEventually("Last answer confirmed") { scene.answers.confirmedTest(in: scene.model) != nil }
    #expect(scene.tests.map(\.itemID) == ["two"])
    #expect(scene.status(pending) == .cancel)
}

@Test func a4406_scrollOnlyWhenTheHeadingIsOutsideAKnownViewport() {
    #expect(!NeedsYouNextTest.titleOutside(nil))
    #expect(!NeedsYouNextTest.titleOutside(.zero))
    #expect(!NeedsYouNextTest.titleOutside(CGRect(x: 0, y: -80, width: 300, height: 160)))
    #expect(!NeedsYouNextTest.titleOutside(CGRect(x: 0, y: 0, width: 300, height: 160)))
    #expect(NeedsYouNextTest.titleOutside(CGRect(x: 0, y: 80, width: 300, height: 160)))
    #expect(NeedsYouNextTest.titleOutside(CGRect(x: 0, y: -240, width: 300, height: 160)))
}
