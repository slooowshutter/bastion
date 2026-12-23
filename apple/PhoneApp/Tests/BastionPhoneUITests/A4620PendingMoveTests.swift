import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4620_pendingMoveKeepsDetailsButStopsNewAndRetainedDiffReads() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    var workspace = snapshot.workspaces[0]
    let key = PhoneGitKey(recordID: setup.record.id, workspaceID: workspace.workspaceID)
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("live Changes") { PhoneChangesEntry.live(model, key) != nil }
    let entry = try #require(PhoneChangesEntry.live(model, key))
    let source = try #require(entry.source())

    workspace.moveID = "move"
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = workspace })
    await phoneEventually("pending move") { model.hosts.first?.work.workspaces.first?.moveID == "move" }
    #expect(PhoneChangesEntry.available(key, on: model.hosts))
    #expect(PhoneChangesEntry.live(model, key) == nil)
    #expect(entry.source() == nil)
    await #expect(throws: PhoneCreateError.self) { try await source.list() }
    await #expect(throws: PhoneCreateError.self) { try await source.file("src/code.swift", "") }
    let commands = await setup.host.commands
    #expect(!commands.contains {
        switch $0 {
        case .diffWorkspace, .diffFile: true
        default: false
        }
    })
}
