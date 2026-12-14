import BastionKit
import Foundation
import Observation
import Testing
import os
@testable import BastionMacUI

@MainActor private final class A4072Audio: MacTalkSound {
    var inputs: [@Sendable (Data) -> Void] = []
    var failures: [@MainActor () -> Void] = []
    var played: [Data] = []
    var finishes = 0
    var flushes = 0
    var stops = 0
    var unavailable = false

    func listen(send: @escaping @Sendable (Data) -> Void, failed: @escaping @MainActor () -> Void) throws {
        if unavailable { throw MacTalkAudioError.unavailable }
        inputs.append(send)
        failures.append(failed)
    }

    func finishListening() throws { finishes += 1 }
    func play(_ pcm: Data) throws { played.append(pcm) }
    func flush() { flushes += 1 }
    func stop() { stops += 1 }
}

@MainActor private final class A4072Wire {
    let id: String
    let events: AsyncStream<TalkStreamEvent>.Continuation
    let link: TalkLink
    private let audio = OSAllocatedUnfairLock(initialState: [Data]())
    private let count = OSAllocatedUnfairLock(initialState: 0)
    var sends: [Data] { audio.withLock { $0 } }
    var stops: Int { count.withLock { $0 } }

    init(_ id: String) {
        self.id = id
        let (stream, events) = AsyncStream<TalkStreamEvent>.makeStream()
        self.events = events
        link = TalkLink(events: stream, send: { [audio] bytes in
            audio.withLock { $0.append(bytes) }
        }, stop: { [count] in
            count.withLock { $0 += 1 }
            events.finish()
        })
    }

    func reset(_ other: String? = nil, part: UInt32 = 1) {
        events.yield(.reset(.with {
            $0.talkID = other ?? id
            $0.part = part
            $0.conversationID = BastionID.make()
        }))
    }

    func line(_ value: String, seq: UInt32 = 1) {
        events.yield(.event(.line(.with {
            $0.part = 1
            $0.seq = seq
            $0.who = "agent"
            $0.text = value
        })))
    }
}

@MainActor @Observable private final class A4072Rig {
    let host: A923Host
    let target: LiveMachineTarget
    var visible = true
    var busy = false
    var allowed = true
    var askCount = 0
    var permissions: AsyncStream<Bool>?
    var opens: AsyncStream<Void>?
    var wires: [A4072Wire] = []
    var audio: [A4072Audio] = []
    var tails: [AsyncStream<Void>.Continuation] = []

    init(host: A923Host, connection: Connection) {
        self.host = host
        let record = HostRecord(
            id: BastionID.make(), name: "Mac", shortName: "Mac", colorHex: "#334455",
            endpoint: .local(socketPath: "fixture"), deviceID: BastionID.make())
        target = LiveMachineTarget(record: record, connection: connection, welcome: BastionID.make())
    }

    func session() -> MacTalkSession {
        MacTalkSession(permission: {
            self.askCount += 1
            if let pending = self.permissions {
                for await answer in pending { return answer }
                return false
            }
            return self.allowed
        }, dictating: { self.busy }, makeSound: {
            let sound = A4072Audio()
            self.audio.append(sound)
            return sound
        }, open: { target, id, generation in
            #expect(target == self.target)
            #expect(BastionID.isValid(id))
            #expect(await target.connection.chatActionGeneration == generation)
            let wire = A4072Wire(id)
            self.wires.append(wire)
            if let pending = self.opens {
                for await _ in pending { break }
            }
            return wire.link
        }, waitForTail: {
            let (waiting, release) = AsyncStream<Void>.makeStream()
            self.tails.append(release)
            for await _ in waiting { break }
        })
    }

    func toggle(_ session: MacTalkSession) { session.toggle(on: target) { self.visible } }
    func press(_ session: MacTalkSession) { session.press(on: target) { self.visible } }

    func listen(_ session: MacTalkSession, hold: Bool = false) async throws -> (A4072Wire, A4072Audio) {
        let next = wires.count
        if hold { press(session) } else { toggle(session) }
        #expect(session.phase == .connecting)
        try await a923Until("Talk subscription") { self.wires.count == next + 1 }
        let wire = try #require(wires.last)
        #expect(audio.count == next)
        wire.reset()
        try await a923Until("new microphone") { session.phase == .listening }
        return (wire, try #require(audio.last))
    }
}

@MainActor private func a4072Run(_ action: @MainActor (A4072Rig, MacTalkSession) async throws -> Void) async throws {
    let host = A923Host()
    let rig = A4072Rig(host: host, connection: try await a923Connect(host))
    let session = rig.session()
    do {
        try await action(rig, session)
    } catch {
        session.close()
        await rig.target.connection.stop()
        throw error
    }
    session.close()
    await rig.target.connection.stop()
}

@MainActor @Test func a4072_conversationInterruptsWithoutReleasingTheMicAndStopsOnce() async throws {
    try await a4072Run { rig, session in
        #expect(session.phase == .idle && rig.askCount == 0)
        let (wire, sound) = try await rig.listen(session)
        #expect(session.conversation && !session.holding)
        let chunk = Data([1, 0])
        let oldInput = try #require(sound.inputs.first)
        oldInput(chunk)
        wire.events.yield(.event(.audio(chunk)))
        wire.line("Answer")
        wire.line("Corrected answer")
        try await a923Until("audio and correction") {
            wire.sends == [chunk] && sound.played == [chunk] && session.lines.map(\.text) == ["Corrected answer"]
        }
        rig.press(session)
        rig.press(session)
        #expect(sound.flushes == 1 && session.holding)
        wire.events.yield(.event(.audio(chunk)))
        wire.events.yield(.event(.interruption(BNTalkInterruption())))
        try await a923Until("interrupt") { sound.flushes == 2 }
        #expect(sound.played == [chunk])
        session.release()
        #expect(!session.holding && rig.tails.isEmpty && sound.finishes == 0)
        #expect(session.phase == .listening && sound.inputs.count == 1)
        rig.toggle(session)
        session.close()
        #expect(session.phase == .idle && !session.conversation && session.lines.isEmpty)
        #expect(sound.stops == 1 && wire.stops == 1)
        let (next, fresh) = try await rig.listen(session)
        #expect(wire.id != next.id)
        oldInput(chunk)
        sound.failures.first?()
        wire.line("Late")
        next.line("Current")
        try await a923Until("current talk only") { session.lines.map(\.text) == ["Current"] }
        #expect(wire.sends == [chunk] && next.sends.isEmpty && fresh.stops == 0)
    }
}

@MainActor @Test func a4072_holdTailAllowsFinalWordsThenOnlyPlaysUntilAnotherPress() async throws {
    try await a4072Run { rig, session in
        let (wire, sound) = try await rig.listen(session, hold: true)
        let input = try #require(sound.inputs.first)
        #expect(!session.conversation && session.holding)
        session.release()
        try await a923Until("pending tail") { rig.tails.count == 1 }
        rig.press(session)
        rig.tails[0].finish()
        session.release()
        try await a923Until("new tail") { rig.tails.count == 2 }
        #expect(sound.inputs.count == 1 && sound.finishes == 0)
        let last = Data([4, 0])
        input(last)
        try await a923Until("last words") { wire.sends == [last] }
        rig.tails[1].finish()
        try await a923Until("mic closed") { session.phase == .waiting }
        #expect(sound.finishes == 1 && sound.stops == 0 && wire.stops == 0)
        input(last)
        wire.events.yield(.event(.audio(last)))
        try await a923Until("reply after release") { sound.played == [last] }
        rig.press(session)
        #expect(session.phase == .listening && sound.inputs.count == 2 && sound.flushes == 2)
        sound.failures.first?()
        input(last)
        let fresh = Data([8, 0])
        sound.inputs[1](fresh)
        try await a923Until("new tap") { wire.sends == [last, fresh] }
        session.release()
        try await a923Until("last tail") { rig.tails.count == 3 }
        session.close()
        rig.tails[2].finish()
        #expect(sound.finishes == 1 && sound.stops == 1 && wire.stops == 1)
    }
}

@MainActor @Test func a4072_refusesDictationAndPermissionLossAndRetiresDelayedStarts() async throws {
    try await a4072Run { rig, session in
        rig.busy = true
        rig.toggle(session)
        #expect(session.phase == .idle && session.message != nil && rig.askCount == 0)
        rig.busy = false
        rig.allowed = false
        rig.toggle(session)
        try await a923Until("permission denied") { session.phase == .idle }
        #expect(session.message == ChatMic.denied && rig.wires.isEmpty)
        let (answers, permission) = AsyncStream<Bool>.makeStream()
        rig.permissions = answers
        rig.press(session)
        try await a923Until("permission pending") { rig.askCount == 2 }
        session.release()
        try await a923Until("tail before permission") { rig.tails.count == 1 }
        rig.tails[0].finish()
        try await a923Until("released while still connecting") { session.phase == .idle }
        permission.yield(true)
        permission.finish()
        rig.permissions = nil
        rig.allowed = true
        let (opening, gate) = AsyncStream<Void>.makeStream()
        rig.opens = opening
        rig.toggle(session)
        try await a923Until("subscribe in flight") { rig.wires.count == 1 }
        rig.visible = false
        gate.finish()
        try await a923Until("no longer visible") { session.phase == .idle && rig.wires[0].stops == 1 }
        #expect(rig.audio.isEmpty)
    }
}

@MainActor @Test func a4072_mismatchedResetOrUnexpectedEndCannotExposeHostErrorsOrStartAudio() async throws {
    try await a4072Run { rig, session in
        for index in 0..<4 {
            rig.toggle(session)
            try await a923Until("subscription") { rig.wires.count > index }
            let wire = rig.wires[index]
            switch index {
            case 0: wire.reset(BastionID.make())
            case 1: wire.reset(part: 2)
            case 2: wire.events.yield(.failed(code: .toolFailed, message: "provider detail"))
            default: wire.events.finish()
            }
            try await a923Until("subscription retired") { wire.stops == 1 && session.phase == .idle }
            let message = try #require(session.message)
            #expect(!message.contains("provider detail") && rig.audio.isEmpty)
        }
    }
}

@MainActor @Test func a4072_visibilityAndDictationRevokeSoundAndRetirePendingAudio() async throws {
    try await a4072Run { rig, session in
        let (wire, sound) = try await rig.listen(session)
        rig.visible = false
        sound.inputs[0](Data([2, 0]))
        try await a923Until("hidden") { sound.stops == 1 && wire.stops == 1 }
        #expect(wire.sends.isEmpty && session.phase == .idle && session.lines.isEmpty)
        rig.visible = true
        let (new, next) = try await rig.listen(session)
        rig.busy = true
        try await a923Until("dictation took priority") { new.stops == 1 && next.stops == 1 }
        rig.busy = false
        let (last, mic) = try await rig.listen(session)
        mic.failures[0]()
        #expect(mic.stops == 1 && last.stops == 1 && session.phase == .idle && session.message != nil)
    }
}

@MainActor @Test func a4072_generationChangeAndEndedStreamDiscardTranscriptAndSound() async throws {
    try await a4072Run { rig, session in
        let (wire, sound) = try await rig.listen(session)
        wire.line("Saved on this Mac")
        try await a923Until("transcript") { session.lines.count == 1 }
        let generation = try #require(await rig.target.connection.chatActionGeneration)
        await rig.host.cut(1)
        try await a923Until("new generation") {
            guard let next = await rig.target.connection.chatActionGeneration else { return false }
            return next != generation
        }
        wire.events.yield(.event(.audio(Data([1, 0]))))
        try await a923Until("old generation stopped") { wire.stops == 1 }
        #expect(sound.played.isEmpty && sound.stops == 1 && session.lines.isEmpty)
        let (last, output) = try await rig.listen(session)
        last.events.yield(.event(.ended(.with { $0.reason = .failed; $0.message = "raw error" })))
        try await a923Until("ended") { session.phase == .idle }
        let message = try #require(session.message)
        #expect(!message.contains("raw error") && output.stops == 1 && last.stops == 1)
    }
}
