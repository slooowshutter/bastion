import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private final class A4124Sound: MacTalkSound {
    let events = AsyncStream<TalkStreamEvent>.makeStream()
    let tail = AsyncStream<Void>.makeStream()
    let sent = Shared(0)
    var taps: [@Sendable (Data) -> Void] = []
    var played = 0
    var visible = true

    func listen(send: @escaping @Sendable (Data) -> Void, failed: @escaping @MainActor () -> Void) throws {
        taps.append(send)
    }

    func finishListening() throws {}
    func play(_ pcm: Data) throws { played += 1 }
    func flush() {}
    func stop() {}

    func open(_ id: String) -> TalkLink {
        let reply = events.continuation
        reply.yield(.reset(.with {
            $0.talkID = id
            $0.part = 1
            $0.conversationID = BastionID.make()
        }))
        return TalkLink(events: events.stream, send: { [sent] _ in sent.change { $0 += 1 } }, stop: { reply.finish() })
    }
}

@MainActor private func a4124Listen(hold: Bool = false, _ test: @MainActor (
    MacTalkSession, LiveMachineTarget, A4124Sound
) async throws -> Void) async throws {
    let connection = try await a923Connect(A923Host())
    defer { Task { await connection.stop() } }
    let record = HostRecord(id: BastionID.make(), name: "Mac", shortName: "Mac", colorHex: "#334455",
                            endpoint: .local(socketPath: "fixture"), deviceID: BastionID.make())
    let target = LiveMachineTarget(record: record, connection: connection, welcome: BastionID.make())
    let sound = A4124Sound()
    let session = MacTalkSession(permission: { true }, dictating: { false }, makeSound: { sound },
                                 open: { _, id, _ in sound.open(id) },
                                 waitForTail: { for await _ in sound.tail.stream { break } })
    defer { session.close() }
    if hold { session.press(on: target) { sound.visible } }
    else { session.toggle(on: target) { sound.visible } }
    #expect(session.meter == nil)
    try await a923Until("a verified listening tap") { session.phase == .listening }
    try await test(session, target, sound)
}

private struct A4124Control: View {
    let session: MacTalkSession

    var body: some View {
        if let started = session.startedAt {
            MacTalkMicrophone(started: started, action: session.microphoneAction, meter: session.meter, perform: session.perform)
        }
    }
}

@MainActor @Test func a4124_onlyTheCurrentTapDrivesTheMountedBarsWithoutRestartingTheClock() async throws {
    try await a4124Listen { session, _, sound in
        let first = try #require(session.meter)
        let started = try #require(session.startedAt)
        let tap = try #require(sound.taps.first)
        let view = NSHostingView(rootView: A4124Control(session: session).padding())
        let size = NSSize(width: 290, height: 72)
        let window = host(view, size: size)
        defer { window.close() }
        try await a923Until("the live meter beside the clock") {
            view.layoutSubtreeIfNeeded()
            return first.window === window && first.bounds.width >= Theme.Chat.dictationLevelMinWidth
        }
        #expect(first.bounds.height == Theme.Chat.controlRowHeight && !first.isHidden)
        #expect(view.fittingSize.width <= size.width && view.fittingSize.height <= size.height)
        let loud = Data([0xff, 0x7f])
        tap(loud)
        try await a923Until("the first level") { sound.sent.value == 1 }
        #expect(first.level == Dictation.level(of: loud) && first.level > 0)
        tap(Data([0, 0]))
        try await a923Until("silence") { sound.sent.value == 2 }
        #expect(session.meter === first && first.level == 0)
        sound.events.continuation.yield(.event(.audio(loud)))
        try await a923Until("speaker output") { sound.played == 1 }
        #expect(first.level == 0)
        tap(loud)
        try await a923Until("the microphone is active again") { first.level > 0 }
        session.perform(try #require(session.microphoneAction))
        #expect(session.meter == nil && first.isHidden && first.level == 0)
        session.perform(try #require(session.microphoneAction))
        try await a923Until("a newly mounted meter") {
            view.layoutSubtreeIfNeeded()
            return session.meter?.window === window
        }
        let next = try #require(session.meter)
        #expect(next !== first && next.level == 0 && session.startedAt == started)
        tap(loud)
        let fresh = try #require(sound.taps.last)
        fresh(Data([0, 0]))
        try await a923Until("the new tap sent silence") { sound.sent.value == 4 }
        #expect(first.level == 0 && next.level == 0)
        session.stopAction()
        #expect(session.meter == nil && next.isHidden && session.startedAt == nil)
    }
}

@MainActor @Test func a4124_holdTailEndsTheMeterAndARevokedTapCannotSend() async throws {
    try await a4124Listen(hold: true) { session, target, sound in
        let meter = try #require(session.meter)
        let loud = Data([0xff, 0x7f])
        session.release()
        let input = try #require(sound.taps.first)
        input(loud)
        try await a923Until("the tail reaches the meter") { meter.level > 0 }
        sound.tail.continuation.finish()
        try await a923Until("speaker only") { session.phase == .waiting }
        #expect(session.meter == nil && meter.level == 0 && meter.isHidden)
        session.press(on: target) { sound.visible }
        let fresh = try #require(session.meter)
        #expect(fresh !== meter && fresh.level == 0)
        sound.visible = false
        let resumed = try #require(sound.taps.last)
        resumed(loud)
        try await a923Until("no longer eligible") { session.phase == .idle }
        #expect(session.meter == nil && fresh.level == 0 && sound.sent.value == 1)
    }
}

@MainActor @Test func a4124_malformedInputEndsTheTalkWithoutSendingOrMeteringIt() async throws {
    try await a4124Listen { session, _, sound in
        let meter = try #require(session.meter)
        let tap = try #require(sound.taps.first)
        tap(Data([0xff]))
        try await a923Until("invalid input stops the microphone") { session.phase == .idle }
        #expect(meter.level == 0 && meter.isHidden && session.meter == nil)
        #expect(session.message != nil && sound.sent.value == 0)
    }
}
