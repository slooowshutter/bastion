import AVFoundation
import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor
private func a3855_talk(_ host: A1101Host, _ sound: any VoiceSound, permission: Bool = true) throws -> (VoiceTalk, PhoneTempFolder) {
    let temp = try PhoneTempFolder().make()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    return (VoiceTalk(store: store, permission: { permission }, makeSound: { sound }), temp)
}

@MainActor @Test func a3855_muteKeepsCadenceSpeakerTranscriptAndClock() async throws {
    let host = A1101Host()
    let sound = A1101Sound()
    let (talk, temp) = try a3855_talk(host, sound)
    defer { temp.remove() }
    #expect(talk.part == nil && talk.startedAt == nil && !talk.isMuted)
    talk.start()
    let part = try #require(talk.part)
    talk.setMuted(true, part: part)
    await phoneEventually("subscribed") { host.last != nil }
    let line = try #require(host.last)
    #expect(talk.startedAt == nil && !talk.isMuted)
    let before = ContinuousClock.now
    line.reset()
    await phoneEventually("speaker ready") { talk.phase == .talking }
    let start = try #require(talk.startedAt)
    #expect(before <= start && start <= ContinuousClock.now)
    let chunk = try #require(sound.chunk)
    let sample = Data([1, 2, 3, 4])
    chunk(sample)
    talk.setMuted(true, part: part)
    #expect(talk.isMuted)
    await Task.detached {
        chunk(sample)
        chunk(Data([7, 8]))
    }.value
    #expect(line.box.pieces == [sample, Data(count: sample.count), Data(count: 2)])
    line.send(.event(.audio(sample)))
    line.send(.event(.interruption(BNTalkInterruption())))
    line.line(1, "agent", "Still here")
    await phoneEventually("speaker and transcript continue while muted") { talk.lines.count == 1 }
    #expect(sound.played == [sample] && sound.flushes == 1)
    #expect(talk.transcript == ["Agent: Still here"])
    #expect(talk.isRunning && !sound.stopped && line.box.stops == 0)
    talk.setMuted(false, part: part)
    chunk(sample)
    #expect(!talk.isMuted && talk.startedAt == start)
    #expect(line.box.pieces.last == sample)
    talk.stop(part: part)
    chunk(sample)
    #expect(line.box.pieces.count == 4 && line.box.stops == 1 && sound.stopped)
    #expect(talk.part == nil && talk.startedAt == nil && !talk.isMuted)
    #expect(talk.transcript == ["Agent: Still here"])
}

@MainActor @Test func a3855_disconnectAndSameIDResumeRetireCallbacksAndActions() async throws {
    let host = A1101Host()
    let sound = A1101Sound()
    let (talk, temp) = try a3855_talk(host, sound)
    defer { temp.remove() }
    talk.start()
    await phoneEventually("first part subscribed") { host.last != nil }
    let first = try #require(host.last)
    first.reset()
    await phoneEventually("started") { talk.phase == .talking }
    let was = try #require(talk.part)
    let id = try #require(talk.talkID)
    let stale = try #require(sound.chunk)
    let end = try #require(sound.ended)
    talk.setMuted(true, part: was)
    first.send(.lost)
    await phoneEventually("lost") { talk.phase == .idle }
    #expect(talk.end == .lost && talk.startedAt == nil && !talk.isMuted)
    let before = ContinuousClock.now
    talk.resume(talkID: id, title: "Again")
    let now = try #require(talk.part)
    #expect(now != was && talk.startedAt == nil)
    await phoneEventually("resumed") { host.lines.count == 2 }
    let second = try #require(host.last)
    second.reset(part: 2)
    await phoneEventually("resumed sound ready") { talk.phase == .talking }
    let start = try #require(talk.startedAt)
    #expect(start >= before && talk.talkID == id)
    talk.setMuted(true, part: was)
    #expect(!talk.isMuted)
    talk.setMuted(true, part: now)
    talk.setMuted(false, part: was)
    talk.stop(part: was)
    end(.interrupted)
    stale(Data([1, 2]))
    sound.chunk?(Data([3, 4]))
    #expect(first.box.pieces.isEmpty && second.box.pieces == [Data(count: 2)])
    #expect(talk.isMuted && talk.part == now && second.box.stops == 0)
    sound.ended?(.interrupted)
    #expect(talk.end == .interrupted && !talk.isMuted && talk.startedAt == nil)
}

/// Exercise the production tap with two synthetic routes. No engine or audio session.
@Test func a3855_routeChangesAndInFlightConversionCannotUnmuteOldSamples() throws {
    let box = A1101Box()
    let part = TalkInput(send: box.add)
    let rate = VoiceAudioFormat.standard.sampleRate
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1))
    let frames = AVAudioFrameCount(rate / 10)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    buffer.frameLength = frames
    let channel = try #require(buffer.floatChannelData)
    for index in 0..<Int(frames) { channel[0][index] = 0.5 }
    let first = TalkInput(send: part.chunk)
    let firstTap = VoiceAudio.tap(try #require(MicConverter(from: format, rate: rate)), first, unmutedAt: nil)
    let start = AVAudioTime(hostTime: 1)
    firstTap(buffer, start)
    let audible = try #require(box.pieces.first)
    #expect(audible.contains { $0 != 0 })
    part.setMuted(true)
    firstTap(buffer, start)
    first.close()
    let next = TalkInput(send: part.chunk)
    let nextTap = VoiceAudio.tap(try #require(MicConverter(from: format, rate: rate)), next, unmutedAt: nil)
    nextTap(buffer, start)
    #expect(box.pieces == [audible, Data(count: audible.count), Data(count: audible.count)])
    next.close()
    let fresh = TalkInput(send: part.chunk)
    let freshTap = VoiceAudio.tap(try #require(MicConverter(from: format, rate: rate)), fresh, unmutedAt: 2)
    part.setMuted(false)
    // The old tap finishing late, and a hardware buffer that straddled Unmute.
    firstTap(buffer, start)
    next.chunk(audible)
    freshTap(buffer, start)
    freshTap(buffer, AVAudioTime(sampleTime: 1, atRate: Double(rate)))
    #expect(box.pieces.count == 3)
    freshTap(buffer, AVAudioTime(hostTime: 3))
    #expect(box.pieces.count == 4 && box.pieces.last == audible)
}

@MainActor
private final class A3855Sound: VoiceSound {
    var chunk: (@Sendable (Data) -> Void)?
    var failStart = false
    var refreshes = 0
    func start(
        input: VoiceAudioFormat, output: VoiceAudioFormat, chunk: @escaping @Sendable (Data) -> Void,
        ended: @escaping @MainActor (VoiceTalkEnd) -> Void
    ) throws {
        self.chunk = chunk
        if failStart { throw VoiceAudioError.noMicrophone }
    }

    func refreshInput() throws {
        refreshes += 1
        chunk?(Data([5, 6]))
        throw VoiceAudioError.noConverter
    }

    func play(_ data: Data) {}
    func flush() {}
    func stop() { chunk?(Data([3, 4])) }
}

@MainActor @Test func a3855_permissionStartupAndUnmuteFailuresNeverOpenTheMic() async throws {
    let host = A1101Host()
    let sound = A3855Sound()
    let (denied, first) = try a3855_talk(host, sound, permission: false)
    defer { first.remove() }
    denied.start()
    await phoneEventually("permission denied") { denied.phase == .idle }
    #expect(host.last == nil && denied.startedAt == nil && !denied.isMuted)
    #expect(denied.end == .failed(VoiceTalk.microphoneDenied))
    let (talk, second) = try a3855_talk(host, sound)
    defer { second.remove() }
    sound.failStart = true
    talk.start()
    await phoneEventually("first attempt") { host.last != nil }
    host.last?.reset()
    await phoneEventually("failed startup") { talk.phase == .idle }
    #expect(talk.startedAt == nil && !talk.isMuted && host.last?.box.pieces.isEmpty == true)
    sound.failStart = false
    talk.start()
    await phoneEventually("second attempt") { host.lines.count == 2 }
    let line = try #require(host.last)
    line.reset()
    await phoneEventually("talking") { talk.phase == .talking }
    let part = try #require(talk.part)
    talk.setMuted(true, part: part)
    #expect(sound.refreshes == 0)
    talk.setMuted(false, part: part)
    sound.chunk?(Data([7, 8]))
    #expect(sound.refreshes == 1 && line.box.pieces == [Data(count: 2)])
    #expect(line.box.stops == 1 && talk.end?.isError == true)
    #expect(talk.part == nil && !talk.isMuted && talk.startedAt == nil)
}
