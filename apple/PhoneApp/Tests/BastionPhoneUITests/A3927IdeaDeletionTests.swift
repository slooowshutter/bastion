import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

/// The real bound connection signs in and sends the delete. A1501's script
/// also lets a read or a save stay in flight independently of the reply.
private struct A3927Transport: Transport {
    let base: PhoneTestTransport
    let script: IdeasHost

    func send(_ frame: Data) async throws {
        guard case .message(let message) = try FrameCodec.decodeFromClient(frame),
              case .command(let command)? = message.body, case .deleteIdea(let request)? = command.body else {
            try await base.send(frame)
            return
        }
        _ = try await base.host.answer(base.dial, message)
        var reply = BNHostMessage()
        reply.commandResult = try await script.run(.deleteIdea(request))
        reply.commandResult.commandID = command.commandID
        await base.wire.push(try FrameCodec.encode(reply))
    }

    func receive() async throws -> Data? { try await base.receive() }
    func close() async { await base.close() }
}

private struct A3927Dialer: TransportDialer {
    let host: PhoneTestHost
    let endpoint: URL?
    let script: IdeasHost

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return A3927Transport(base: PhoneTestTransport(host: host, dial: dial, wire: wire), script: script)
    }
}

@MainActor private func a3927Setup(
    _ temp: PhoneTempFolder, supported: Bool = true, duplicate: Bool = false
) async throws -> (PhoneModel, IdeaFlow, A1501Host) {
    let host = PhoneTestHost()
    var snapshot = phoneSnapshot()
    snapshot.supportsIdeaDeletion = supported
    await host.set(snapshot: snapshot)
    let keys = MemoryDeviceKeys()
    var records = [try await pairedRecord(host: host, keys: keys)]
    if duplicate {
        let other = try #require(URL(string: "ws://127.0.0.1:7434/v1/socket"))
        records.append(try await pairedRecord(name: "Other", url: other, host: host, keys: keys))
    }
    try temp.records.save(records)
    let server = A1501Host()
    let script = server.seam
    let model = PhoneModel(
        records: temp.records, pairing: temp.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { A3927Dialer(host: host, endpoint: $0, script: script) },
        hasTailnet: { true }, timing: phoneTestTiming, makeTerminalSurface: { PhoneRecordingSurface() })
    model.start()
    await phoneEventually("Ready Mac") {
        model.hosts.count == records.count && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp }
    }
    var seam = IdeasHost.firstRecord(of: model)
    seam.run = script.run
    let defaults = try #require(UserDefaults(suiteName: temp.url.lastPathComponent))
    let x = XStore(host: seam, defaults: defaults, videos: temp.url.appendingPathComponent("videos"))
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: seam, x: x)
    store.notices.active = true
    let flow = IdeaFlow(ideas: store, talking: { false })
    var first = a1001_sample("Hill routes")
    first.photos = [try a1501_photo(in: store.photos)]
    let saved = a1501_stored(first.command)
    let other = a1501_stored(a1001_sample("Keep").command)
    server.answer = { body in
        switch body {
        case .listIdeas:
            var answer = BNIdeaList()
            answer.ideas = [saved, other]
            return .ideas(answer)
        case .readIdea: return .idea(saved)
        case .deleteIdea: return .done(BNDone())
        case .saveIdea: return A1501Host.error(.invalidArgument, "Keep unsent")
        default: return A1501Host.stores(body)
        }
    }
    await store.refresh()
    return (model, flow, server)
}

@MainActor private func a3927Deletes(_ server: A1501Host) -> [BNDeleteIdea] {
    server.commands.compactMap { if case .deleteIdea(let request) = $0 { request } else { nil } }
}

@MainActor @Test func a3927_doneClosesJustThatDetailClearsCacheAndDoesNotResurrectFromLateReads() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let (model, flow, server) = try await a3927Setup(temp)
    defer { server.release() }
    let store = flow.ideas
    let idea = try #require(store.saved.first { $0.title == "Hill routes" })
    let photo = try #require(idea.photos.first?.photoID)
    let kept = try a1501_photo(in: store.photos)
    await flow.pictures.load(photo, .large)
    await flow.pictures.load(kept.photoID, .thumb)
    #expect(flow.pictures.picture(photo, .large) != nil)
    server.holds = { if case .readIdea = $0 { true } else { false } }
    let late = Task { try await store.read(idea.id) }
    await a1001_until("read pending") { server.waiting == 1 }
    let source = try #require(PhoneIdeaDelete.Source(model, flow: flow, path: [.idea(idea.id)]))
    let session = PhoneIdeaDelete.Session()
    let target = try #require(source.target(idea, visit: session.visit))
    session.ask(target, source: source)
    let prompt = try #require(session.pending)
    var closed = 0
    session.confirm(prompt, source: source) { closed += 1 }
    session.confirm(prompt, source: source) { closed += 1 }
    await a1001_until("ack and refreshed list") {
        closed == 1 && server.names.filter { $0 == "list_ideas" }.count == 2
    }
    #expect(a3927Deletes(server) == [target.request])
    #expect(session.pending == nil)
    #expect(store.notices.visible(owner: store.x.hostVersion, undo: PhoneArchiveUndo())?.text == "Idea deleted")
    #expect(store.saved.map(\.title) == ["Keep"])
    #expect(try store.photos.read(photo) == nil)
    #expect(flow.pictures.picture(photo, .large) == nil)
    #expect(try store.photos.read(kept.photoID) != nil)
    #expect(flow.pictures.picture(kept.photoID, .thumb) != nil)
    server.release()
    await #expect(throws: (any Error).self) { try await late.value }
    #expect(store.version(idea.id) == nil)
    #expect(source.target(idea, visit: session.visit) == nil)
    await model.stop()
}

@MainActor @Test func a3927_canceledReplacedChangedAndDisconnectedVisitsNeverAuthorize() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let (model, flow, server) = try await a3927Setup(temp)
    let store = flow.ideas
    let idea = try #require(store.saved.first { $0.title == "Hill routes" })
    let source = try #require(PhoneIdeaDelete.Source(model, flow: flow, path: []))
    let session = PhoneIdeaDelete.Session()
    let target = try #require(source.target(idea, visit: session.visit))
    session.ask(target, source: source)
    let old = try #require(session.pending)
    session.invalidate()
    session.ask(target, source: source)
    #expect(session.pending == nil)
    let fresh = try #require(source.target(idea, visit: session.visit))
    session.ask(fresh, source: source)
    session.confirm(old, source: source) { Issue.record("Canceled") }
    #expect(!session.sending)
    let prompt = try #require(session.pending)
    flow.edit(idea.id)
    #expect(source.current(fresh) == nil)
    flow.closeSheet()
    flow.open(idea.photos, at: 0)
    #expect(source.current(fresh) == nil)
    flow.viewing = nil
    var edited = idea
    edited.editedMs = idea.createdMs + 1
    store.keep(talkIdea: a1501_stored(edited.command))
    session.confirm(prompt, source: source) { Issue.record("Changed") }
    await a1001_until("changed revision") { session.failure != nil }
    #expect(session.failure?.contains("changed") == true)
    #expect(a3927Deletes(server).isEmpty)
    let current = try #require(store.version(idea.id))
    let next = try #require(source.target(current, visit: session.visit))
    model.modelListsConnection[source.owner.machine.source.recordID, default: 0] += 1
    #expect(source.current(next) == nil)
    await model.stop()
    #expect(PhoneIdeaDelete.machine(model) == nil)
}

@MainActor @Test func a3927_missingCapabilityAndAmbiguousMacDoNotOfferDeletion() async throws {
    for duplicate in [false, true] {
        let temp = try PhoneTempFolder().make()
        defer { temp.remove() }
        let (model, flow, _) = try await a3927Setup(temp, supported: duplicate, duplicate: duplicate)
        #expect(PhoneIdeaDelete.machine(model) == nil)
        #expect(PhoneIdeaDelete.Source(model, flow: flow, path: []) == nil)
        await model.stop()
    }
}

@MainActor @Test func a3927_refusalsAndAnEditDuringTheRequestPreserveLocalWork() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let (model, flow, server) = try await a3927Setup(temp)
    defer { server.release() }
    let store = flow.ideas
    let idea = try #require(store.saved.first { $0.title == "Hill routes" })
    let photo = try #require(idea.photos.first?.photoID)
    let source = try #require(PhoneIdeaDelete.Source(model, flow: flow, path: []))
    let session = PhoneIdeaDelete.Session()
    func request() throws {
        session.invalidate()
        let target = try #require(source.target(idea, visit: session.visit))
        session.ask(target, source: source)
        let prompt = try #require(session.pending)
        session.confirm(prompt, source: source) { Issue.record("Must not close a detail") }
    }
    let answer = server.answer
    for (code, message) in [(BNErrorCode.notFound, "no longer"), (.failedPrecondition, "starting"), (.invalidArgument, "did not confirm")] {
        server.answer = { _ in A1501Host.error(code, "Private message") }
        try request()
        await a1001_until("explicit failure") { session.failure != nil }
        #expect(session.failure?.contains(message) == true)
        #expect(session.failure?.contains("Private message") == false)
        #expect(store.version(idea.id) != nil)
    }
    server.answer = answer
    server.holds = { if case .deleteIdea = $0 { true } else { false } }
    try request()
    await a1001_until("delete sent once") { server.waiting == 1 }
    var edit = idea
    edit.editedMs = idea.createdMs + 1
    edit.title = "My newer title"
    store.save(edit)
    await a1001_until("edit retained") { store.refused[idea.id] != nil }
    server.release()
    await a1001_until("late reply") { session.failure != nil }
    #expect(session.failure?.contains("earlier version") == true)
    #expect(a3927Deletes(server).count == 4)
    #expect(store.isPending(idea.id))
    #expect(store.version(idea.id)?.title == edit.title)
    #expect(try store.photos.read(photo) != nil)
    #expect(source.target(idea, visit: session.visit) == nil)
    #expect(store.notices.visible(owner: store.x.hostVersion, undo: PhoneArchiveUndo()) == nil)
    await model.stop()
}

@MainActor @Test func a3927_notFoundIsRequiredToDropAnOmittedAnswerAndSharedPhotosBlockIt() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let (model, flow, server) = try await a3927Setup(temp)
    let store = flow.ideas
    let saved = try #require(store.saved.first { $0.title == "Hill routes" })
    var extra = a1001_sample("Outside the cap")
    extra.photos = saved.photos
    let shared = a1501_stored(extra.command)
    store.keep(talkIdea: shared)
    let source = try #require(PhoneIdeaDelete.Source(model, flow: flow, path: []))
    #expect(source.target(saved, visit: UUID()) == nil)
    extra.photos = []
    extra.editedMs = extra.createdMs + 1
    let amended = a1501_stored(extra.command)
    store.keep(talkIdea: amended)
    let answer = server.answer
    server.answer = { body in
        if case .readIdea = body { return .idea(amended) }
        return answer(body)
    }
    await store.refresh()
    #expect(store.version(extra.id)?.title == extra.title)
    #expect(source.target(saved, visit: UUID()) != nil)
    server.answer = { body in
        if case .readIdea = body { return A1501Host.error(.notFound, "Removed elsewhere") }
        return answer(body)
    }
    server.holds = { if case .readIdea = $0 { true } else { false } }
    let refresh = Task { await store.refresh() }
    await a1001_until("checking an omitted idea") { server.waiting == 1 }
    flow.edit(extra.id)
    server.release()
    await refresh.value
    #expect(flow.editorOpen)
    #expect(store.version(extra.id) != nil)
    flow.closeSheet()
    await store.refresh()
    #expect(store.version(extra.id) == nil)
    #expect(store.version(saved.id) != nil)
    server.answer = answer
    let opened = try await store.read(saved.id)
    let photo = try #require(opened.photos.first?.photoID)
    server.answer = { body in
        if case .listIdeas = body { return .ideas(BNIdeaList()) }
        return A1501Host.error(.notFound, "Removed elsewhere")
    }
    flow.open(opened.photos, at: 0)
    await store.refresh()
    #expect(store.version(opened.id) != nil)
    #expect(try store.photos.read(photo) != nil)
    flow.viewing = nil
    await store.refresh()
    #expect(store.wasDeleted(opened.id))
    #expect(try store.photos.read(photo) == nil)
    #expect(store.notices.visible(owner: store.x.hostVersion, undo: PhoneArchiveUndo()) == nil)
    await model.stop()
}

@MainActor @Test func a3927_ideaBuildPendingAndStartingAskBothBlockDeletion() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    defer { UserDefaults.standard.removePersistentDomain(forName: temp.url.lastPathComponent) }
    let (model, flow, server) = try await a3927Setup(temp)
    defer { server.release() }
    let store = flow.ideas
    let source = try #require(PhoneIdeaDelete.Source(model, flow: flow, path: []))
    let idea = try #require(store.saved.first)
    let target = try #require(source.target(idea, visit: UUID()))
    let answer = server.answer
    server.holds = { if case .startBuild = $0 { true } else { false } }
    server.answer = { body in
        if case .startBuild(let build) = body {
            var ask = BNAsk()
            ask.askID = build.askID
            ask.door = "idea"
            ask.sourceID = build.ideaID
            ask.state = "starting"
            return .ask(ask)
        }
        return answer(body)
    }
    let request = BuildRequest(source: .idea(idea.id), projectID: "p-ide", agent: "", note: "")
    let task = Task { try await store.x.startBuild(request, askID: BastionID.make()) }
    await a1001_until("build sent") { server.waiting == 1 }
    #expect(source.current(target) == nil)
    server.release()
    _ = try await task.value
    #expect(source.current(target) == nil)
    await model.stop()
}

@Test func a3927_leftOnlyRevealsAndInvalidationKeepsTheRowClosed() {
    var drag = IdeaBuildDrag()
    drag.move(-PhoneTheme.X.swipeButton)
    #expect(!drag.reveals(speed: 0))
    drag.settle(false)
    drag.move(-PhoneTheme.X.swipeButton, delete: true)
    #expect(drag.reveals(speed: 0))
    drag.settle(true)
    #expect(drag.offset == -PhoneTheme.X.swipeButton)
    drag.move(0, delete: true)
    drag.invalidate()
    #expect(!drag.reveals(speed: 0))
    drag.settle(true)
    #expect(drag.offset == 0)
}
