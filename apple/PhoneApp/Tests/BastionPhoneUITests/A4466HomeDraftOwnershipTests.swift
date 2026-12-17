import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4466_replacedProjectCannotReviewOrInheritAnOldPrompt() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 100
    snapshot.projects[0].organizationID = BastionID.make()
    snapshot.projects[0].originURL = "https://example.org/caf\u{e9}.git"
    let original = snapshot.projects[0]
    await setup.host.set(snapshot: snapshot)
    let start = PhoneWorkspaceStart(model: setup.model)
    setup.model.start()
    await phoneEventually("original project") { start.projects.count == 1 }
    let first = try #require(start.projects.first)
    start.select(first)
    start.draft = "Original repository"
    await start.loadModels()
    #expect(start.canCreate)

    @MainActor func publish(_ project: BNProject) async throws -> PhoneWorkspaceProject {
        try await setup.host.pushHostEvent(.with { $0.projectUpserted = project })
        await phoneEventually("project replaced") {
            guard let row = start.projects.first else { return false }
            return row.project == project && row.project.originURL.utf8.elementsEqual(project.originURL.utf8)
        }
        return try #require(start.projects.first)
    }

    var renamedOrigin = original
    renamedOrigin.originURL = "https://example.org/cafe\u{301}.git"
    #expect(renamedOrigin.originURL == original.originURL)
    var recreated = original
    recreated.createdMs += 1
    var transferred = original
    transferred.organizationID = BastionID.make()
    for replacement in [renamedOrigin, recreated, transferred] {
        let next = try await publish(replacement)
        #expect(first.current(setup.model) == nil && start.draftProblem != nil)
        #expect(!start.canReview && !start.canCreate)
        start.create()
        #expect(start.phase == .editing)
        start.select(next)
        #expect(start.draft.isEmpty && !start.canReview)
        start.draft = "Different destination"
        start.select(try await publish(original))
        #expect(start.draft == "Original repository" && start.canReview)
        await start.loadModels()
    }

    setup.model.add(setup.record)
    await phoneEventually("original repository reconnected") { start.projects.count == 1 }
    start.select(try #require(start.projects.first))
    #expect(start.draft == "Original repository")
    start.select(try await publish(transferred))
    #expect(start.draft == "Different destination")
    await start.loadModels()
    start.create()
    start.create()
    await phoneEventually("unconfirmed workspace") { start.phase == .stopped }
    #expect(start.draft == "Different destination" && start.failure != nil)
    let fresh = start.nextHomeStart()
    fresh.select(try #require(fresh.projects.first))
    #expect(fresh.draft.isEmpty && !fresh.canReview)
    fresh.select(try await publish(original))
    #expect(fresh.draft == "Original repository")
    let commands = await setup.host.commands
    #expect(commands.count(where: { if case .createWorkspace = $0 { true } else { false } }) == 1)
    #expect(!commands.contains { if case .sendPrompt = $0 { true } else { false } })
}

@MainActor @Test func a4466_successClearsOnlyThePairingThatSentTheMessage() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let fixture = try FixtureHost.folder(in: folder.url)
    let world = FixtureWorld()
    let wire = FixtureDialer(world: world)
    let model = PhoneModel(
        records: fixture.records, pairing: fixture.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in wire }, hasTailnet: { true }, timing: phoneTestTiming)
    let start = PhoneWorkspaceStart(model: model)
    model.start()
    await phoneEventually("paired projects") { start.projects.count == 2 }
    let first = try #require(start.projects.first { $0.id.projectID == "proj-fixture" })
    let record = try #require(model.hosts.first?.record)
    start.select(first)
    start.draft = "Keep for the first pairing"
    var replacement = record
    replacement.deviceID = BastionID.make()
    model.add(replacement)
    await phoneEventually("new pairing") { start.projects.count == 2 }
    start.select(try #require(start.projects.first { $0.id.projectID == first.id.projectID }))
    #expect(start.draft.isEmpty && !start.canReview)
    start.draft = "For the new pairing"
    start.select(try #require(start.projects.first { $0.id.projectID != first.id.projectID }))
    start.select(try #require(start.projects.first { $0.id.projectID == first.id.projectID }))
    #expect(start.draft == "For the new pairing")
    await start.loadModels()
    start.create()
    start.create()
    await phoneEventually("confirmed first prompt") { !start.busy }
    #expect(start.phase == .sent)
    let chat = try #require(start.chat)
    let events = await world.events(chat: chat.chatID) ?? []
    let sent = events.compactMap { event -> [String]? in
        guard case .prompt(let prompt) = event.body, prompt.state == .accepted else { return nil }
        return prompt.blocks.map(\.text)
    }
    #expect(sent == [["For the new pairing"]])
    let fresh = start.nextHomeStart()
    fresh.select(try #require(fresh.projects.first { $0.id.projectID == first.id.projectID }))
    #expect(fresh.draft.isEmpty)
    model.add(record)
    await phoneEventually("original pairing") { fresh.projects.count == 2 }
    fresh.select(try #require(fresh.projects.first { $0.id.projectID == first.id.projectID }))
    #expect(fresh.draft == "Keep for the first pairing")
    await model.stop()
}
