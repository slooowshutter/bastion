import AppKit
import BastionKit
import SwiftUI
import Testing
import os
@testable import BastionMacUI

@MainActor private final class A4090Sound: MacTalkSound {
    var taps: [@Sendable (Data) -> Void] = []
    var finishes = 0
    var playback: [Data] = []
    var stops = 0
    var fail = false

    func listen(send: @escaping @Sendable (Data) -> Void, failed: @escaping @MainActor () -> Void) throws {
        if fail { throw MacTalkAudioError.unavailable }
        taps.append(send)
    }

    func finishListening() throws {
        if fail { throw MacTalkAudioError.stopped }
        finishes += 1
    }

    func play(_ pcm: Data) throws { playback.append(pcm) }
    func flush() {}
    func stop() { stops += 1 }
}

@MainActor private func a4090Talk(_ run: @MainActor (
    MacTalkSession, LiveMachineTarget, A4090Sound, AsyncStream<TalkStreamEvent>.Continuation, () -> [Data]
) async throws -> Void) async throws {
    let source = A923Host()
    let connection = try await a923Connect(source)
    defer { Task { await connection.stop() } }
    let record = HostRecord(id: BastionID.make(), name: "Mac", shortName: "Mac", colorHex: "#334455",
                            endpoint: .local(socketPath: "fixture"), deviceID: BastionID.make())
    let target = LiveMachineTarget(record: record, connection: connection, welcome: BastionID.make())
    let sound = A4090Sound()
    let captured = OSAllocatedUnfairLock(initialState: [Data]())
    let (stream, events) = AsyncStream<TalkStreamEvent>.makeStream()
    let session = MacTalkSession(permission: { true }, dictating: { false }, makeSound: { sound }, open: { _, id, _ in
        events.yield(.reset(.with {
            $0.talkID = id
            $0.part = 1
            $0.conversationID = BastionID.make()
        }))
        return TalkLink(events: stream, send: { bytes in captured.withLock { $0.append(bytes) } },
                        stop: { events.finish() })
    })
    defer { session.close() }
    session.toggle(on: target) { true }
    #expect(session.startedAt == nil && session.microphoneAction == nil)
    try await a923Until("verified Talk started") { session.phase == .listening }
    try await run(session, target, sound, events, { captured.withLock { $0 } })
}

@MainActor @Test func a4090_mutingRetiresQueuedAudioAndHoldCannotReopenTheMicrophone() async throws {
    try await a4090Talk { session, target, sound, events, sent in
        let start = try #require(session.startedAt)
        let mute = try #require(session.microphoneAction)
        #expect(mute.mute)
        let original = try #require(sound.taps.first)
        original(Data([1, 0]))
        session.perform(mute)
        session.perform(mute)
        let unmute = try #require(session.microphoneAction)
        #expect(!unmute.mute && sound.finishes == 1 && session.phase == .waiting)
        session.press(on: target) { true }
        session.release()
        #expect(!session.holding && sound.taps.count == 1)
        original(Data([2, 0]))
        let answer = Data([3, 0])
        events.yield(.event(.audio(answer)))
        try await a923Until("playback survives muting") { sound.playback == [answer] }
        #expect(sent().isEmpty)
        session.perform(unmute)
        session.perform(unmute)
        try await a923Until("one new microphone tap") { sound.taps.count == 2 }
        session.perform(mute)
        original(Data([4, 0]))
        let fresh = Data([5, 0])
        sound.taps[1](fresh)
        try await a923Until("only fresh audio was sent") { sent() == [fresh] }
        #expect(session.startedAt == start && session.phase == .listening)
        let next = try #require(session.microphoneAction)
        session.perform(next)
        session.perform(unmute)
        #expect(session.phase == .waiting)
        let last = try #require(session.microphoneAction)
        session.perform(last)
        session.close()
        await Task.yield()
        #expect(session.phase == .idle && session.startedAt == nil && session.microphoneAction == nil)
        #expect(sound.taps.count == 2 && sound.stops == 1)
    }
}

@MainActor @Test(arguments: [true, false])
func a4090_aFailedGraphChangeEndsTheSession(muting: Bool) async throws {
    try await a4090Talk { session, _, sound, _, _ in
        if !muting {
            let mute = try #require(session.microphoneAction)
            session.perform(mute)
        }
        let action = try #require(session.microphoneAction)
        sound.fail = true
        session.perform(action)
        try await a923Until("audio stopped") { session.phase == .idle }
        #expect(session.message != nil && sound.stops == 1 && session.startedAt == nil)
    }
}

@MainActor @Test func a4090_controlsFitBesideTheElapsedClockWithoutStartingAudio() async throws {
    try await a4090Talk { session, _, sound, _, _ in
        let start = try #require(session.startedAt)
        for state in ["mute", "unmute"] {
            let action = try #require(session.microphoneAction)
            let control = MacTalkMicrophone(started: start, action: action, perform: session.perform)
            let view = NSHostingView(rootView: control.padding())
            let size = NSSize(width: 290, height: 72)
            let window = host(view, size: size)
            defer { window.close() }
            view.layoutSubtreeIfNeeded()
            #expect(view.fittingSize.width <= size.width)
            #expect(view.fittingSize.height <= size.height)
            #expect(sound.taps.count == 1)
            Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4090-\(state).png")
            if action.mute { session.perform(action) }
        }
        #expect(session.phase == .waiting && sound.finishes == 1)
    }
}
