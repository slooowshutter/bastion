import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

@MainActor private final class A4120Talk: MacTalkSound {
    let host: A923Host
    let target: LiveMachineTarget
    var visible = true
    var events: AsyncStream<TalkStreamEvent>.Continuation?
    var talk = ""
    var stops = 0

    init(_ host: A923Host, _ connection: Connection) {
        self.host = host
        let record = HostRecord(id: BastionID.make(), name: "Mac", shortName: "Mac", colorHex: "#334455",
                                endpoint: .local(socketPath: "fixture"), deviceID: BastionID.make())
        target = LiveMachineTarget(record: record, connection: connection, welcome: BastionID.make())
    }

    func listen(send: @escaping @Sendable (Data) -> Void, failed: @escaping @MainActor () -> Void) throws {}
    func finishListening() throws {}
    func play(_ pcm: Data) throws {}
    func flush() {}
    func stop() { stops += 1 }

    func open(_ id: String) -> TalkLink {
        let (stream, events) = AsyncStream<TalkStreamEvent>.makeStream()
        self.events = events
        talk = id
        events.yield(.reset(.with {
            $0.talkID = id
            $0.part = 1
            $0.conversationID = BastionID.make()
        }))
        return TalkLink(events: stream, send: { _ in }, stop: { events.finish() })
    }

    func saved(_ id: String, talk: String? = nil, source: String = "voice", title: String = "Fixture idea") {
        events?.yield(.event(.ideaSaved(.with {
            $0.ideaID = id
            $0.source = source
            $0.talkID = talk ?? self.talk
            $0.title = title
        })))
    }

    func barrier(_ session: MacTalkSession) async throws {
        events?.yield(.event(.line(.with {
            $0.part = 1
            $0.seq = 1
            $0.who = "agent"
            $0.text = "Done"
        })))
        try await a923Until("all previous ideas received") { session.lines.count == 1 }
    }

    func end(_ reason: BNTalkEndReason, _ session: MacTalkSession) async throws {
        events?.yield(.event(.ended(.with { $0.reason = reason })))
        try await a923Until("Talk ended") { session.phase == .idle }
    }
}

@MainActor private func a4120Talk(_ run: @MainActor (MacTalkSession, A4120Talk) async throws -> Void) async throws {
    let host = A923Host()
    let connection = try await a923Connect(host)
    defer { Task { await connection.stop() } }
    let rig = A4120Talk(host, connection)
    let session = MacTalkSession(permission: { true }, dictating: { false }, makeSound: { rig },
                                 open: { _, id, _ in rig.open(id) })
    defer { session.close() }
    session.toggle(on: rig.target) { rig.visible }
    try await a923Until("Talk started") { session.phase == .listening }
    try await run(session, rig)
}

@MainActor @Test func a4120_manualStopRevealsOnlyTheLatestMatchingVoiceIdeaOnce() async throws {
    try await a4120Talk { session, rig in
        let latest = BastionID.make()
        rig.saved(BastionID.make())
        rig.saved(latest)
        rig.saved(latest)
        rig.saved(BastionID.make(), source: "typed")
        rig.saved(BastionID.make(), talk: BastionID.make())
        rig.saved(BastionID.make(), title: " ")
        rig.saved("invalid")
        try await rig.barrier(session)
        #expect(session.receipt == nil)
        let stop = session.stopAction
        stop()
        stop()
        #expect(session.phase == .idle && rig.stops == 1 && session.lines.isEmpty)
        let receipt = try #require(session.receipt)
        let defaults = MemoryDefaults()
        let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
        model.registeredApp = { nil }
        model.page = .talks
        await session.openIdea(receipt, on: rig.target, current: { true }) {
            DashboardTalks.of(model).openIdea($0)
        }
        let key = DashboardRowKey(hostID: rig.target.record.id, id: latest)
        #expect(model.page == .ideas && DashboardIdeas.of(model).reveal == key)
        #expect(session.receipt == nil)
        await session.openIdea(receipt, on: rig.target, current: { true }) { _ in
            Issue.record("The same idea opened twice")
        }
    }
}

@MainActor @Test(arguments: [BNTalkEndReason.agent, .stopped, .replaced, .failed])
func a4120_onlyNormalEndKeepsASaveUntilDismissal(reason: BNTalkEndReason) async throws {
    try await a4120Talk { session, rig in
        rig.saved(BastionID.make())
        try await rig.end(reason, session)
        #expect((session.receipt != nil) == (reason == .agent || reason == .stopped))
        session.close()
        #expect(session.receipt == nil)
    }
}

@MainActor @Test func a4120_newConversationRejectsAnOldStopAndReceiptAndDoesNotInventASave() async throws {
    try await a4120Talk { session, rig in
        let stop = session.stopAction
        let oldTalk = rig.talk
        rig.saved(BastionID.make())
        try await rig.end(.agent, session)
        let stale = try #require(session.receipt)
        session.toggle(on: rig.target) { rig.visible }
        try await a923Until("new talk") { session.phase == .listening }
        stop()
        await session.openIdea(stale, on: rig.target, current: { true }) { _ in
            Issue.record("New conversation opened an old idea")
        }
        #expect(session.phase == .listening && session.receipt == nil)
        rig.saved(BastionID.make(), talk: oldTalk)
        try await rig.end(.agent, session)
        #expect(session.receipt == nil)
    }
}

@MainActor @Test func a4120_openChecksTheVisitTwiceAndTheExactMacAndConnectionGeneration() async throws {
    try await a4120Talk { session, rig in
        rig.saved(BastionID.make())
        try await rig.end(.agent, session)
        let receipt = try #require(session.receipt)
        let target = rig.target
        let changed = LiveMachineTarget(record: target.record, connection: target.connection, welcome: BastionID.make())
        var opened = false
        await session.openIdea(receipt, on: changed, current: { true }) { _ in opened = true }
        var checks = 0
        await session.openIdea(receipt, on: target, current: {
            checks += 1
            return checks == 1
        }) { _ in opened = true }
        #expect(checks == 2 && !opened)
        let generation = try #require(await target.connection.chatActionGeneration)
        await rig.host.cut(1)
        try await a923Until("a different connection generation") {
            guard let next = await target.connection.chatActionGeneration else { return false }
            return next != generation
        }
        await session.openIdea(receipt, on: target, current: { true }) { _ in opened = true }
        #expect(!opened && session.receipt == nil && session.message != nil)
    }
}

@MainActor @Test func a4120_stopAfterLosingFocusDiscardsEvenAConfirmedSave() async throws {
    try await a4120Talk { session, rig in
        rig.saved(BastionID.make())
        try await rig.barrier(session)
        rig.visible = false
        session.stopAction()
        #expect(session.phase == .idle && session.receipt == nil && rig.stops == 1)
    }
}
