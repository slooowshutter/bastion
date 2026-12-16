import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4620_retainedReadsStopAtAnotherProjectBranchOrConnection() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let key = PhoneGitKey(recordID: setup.record.id, workspaceID: "ws-1")
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 10
    snapshot.workspaces[0].createdMs = 20
    snapshot.workspaces[0].branch = "café"
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    func current() -> PhoneChangesEntry? { PhoneChangesEntry.live(model, key) }
    await phoneEventually("ready project") { current() != nil }
    let first = try #require(current())
    let list = try #require(first.source())
    let connection = try #require(model.connection(ofRecord: key.recordID))
    await setup.host.dropAll()
    await phoneEventually("new command generation") {
        guard let now = current()?.source() else { return false }
        return now.scope?.machine.commandGeneration != list.scope?.machine.commandGeneration
    }
    #expect(model.connection(ofRecord: key.recordID) === connection)
    #expect(first.source() == nil)
    await #expect(throws: PhoneCreateError.self) { try await list.list() }
    await #expect(throws: PhoneCreateError.self) { try await list.file("src/code.swift", "") }

    let second = try #require(current())
    let fromBranch = try #require(second.source())
    var space = snapshot.workspaces[0]
    space.branch = space.branch.decomposedStringWithCanonicalMapping
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = space })
    await phoneEventually("byte-different branch") { second.source() == nil && current() != nil }
    await #expect(throws: PhoneCreateError.self) { try await fromBranch.file("src/code.swift", "") }

    let third = try #require(current())
    let fromProject = try #require(third.source())
    var project = snapshot.projects[0]
    project.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.projectUpserted = project })
    await phoneEventually("recreated project") { third.source() == nil && current() != nil }
    await #expect(throws: PhoneCreateError.self) { try await fromProject.list() }
    let received = await setup.host.commands
    #expect(!received.contains {
        switch $0 {
        case .diffWorkspace, .diffFile: true
        default: false
        }
    })
}

/// Hold a successful file reply until the owner has left the original chat.
private actor A4620Gate {
    private let gate = AsyncStream<Void>.makeStream()
    private(set) var waiting = false

    func pause() async {
        waiting = true
        var messages = gate.stream.makeAsyncIterator()
        _ = await messages.next()
    }

    func resume() { gate.continuation.finish() }
}

private struct A4620Dialer: TransportDialer {
    let inner: any TransportDialer
    let gate: A4620Gate
    var endpoint: URL? { inner.endpoint }

    func dial() async throws -> any Transport { Wire(inner: try await inner.dial(), gate: gate) }

    private struct Wire: Transport {
        let inner: any Transport
        let gate: A4620Gate

        func receive() async throws -> Data? {
            guard let frame = try await inner.receive() else { return nil }
            if case .message(let message) = try FrameCodec.decodeFromHost(frame),
               case .commandResult(let reply)? = message.body, case .fileDiff? = reply.result {
                await gate.pause()
            }
            return frame
        }

        func send(_ frame: Data) async throws { try await inner.send(frame) }
        func close() async {
            await gate.resume()
            await inner.close()
        }
    }
}

@MainActor @Test func a4620_oldCardAndInFlightFileRetireWhenTheSameChatIsWatchedAgain() async throws {
    let temp = try PhoneTempFolder().make()
    let folder = try FixtureHost.folder(in: temp.url)
    let gate = A4620Gate()
    let dialer = A4620Dialer(inner: NeedsYouFixture.dialer(FixtureDialer(), setupFailed: false), gate: gate)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in dialer }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await gate.resume(); await model.stop(); temp.remove() } }
    let key = PhoneGitKey(recordID: FixtureHost.recordID, workspaceID: FixtureChanges.id)
    let chat = FixtureContent.chatID(ofWorkspace: key.workspaceID)
    await phoneEventually("ready workspace") { PhoneChangesEntry.live(model, key) != nil }
    func preview() -> PhoneChangesPreview? {
        guard let values = PhoneRoot.chatValues(of: model, recordID: key.recordID, workspaceID: key.workspaceID) else { return nil }
        return PhoneChangesPreview.live(model, entry: PhoneChangesEntry.live(model, key), values: values)
    }
    model.watchChat(chat, on: key.recordID)
    await phoneEventually("first settled watch") { preview() != nil }
    let old = try #require(preview())
    #expect(preview()?.id == old.id)
    let source = try #require(old.entry.source())
    let list = try await source.list()
    let file = try #require(list.files.first(where: { $0.status == .added }))
    let reading = Task { try await source.diff(file) }
    await phoneEventually("checked reply on the wire") { await gate.waiting }
    model.unwatchChat()
    await gate.resume()
    await #expect(throws: PhoneCreateError.self) { try await reading.value }
    model.watchChat(chat, on: key.recordID)
    await phoneEventually("second settled watch") { preview() != nil }
    let fresh = try #require(preview())
    #expect(old.id != fresh.id)
    #expect(old.entry.source() == nil)
    #expect(await old.read() == nil)
    await #expect(throws: PhoneCreateError.self) { try await source.list() }
    let summary = await fresh.read()
    #expect(summary?.totals?.added == list.added)
}
