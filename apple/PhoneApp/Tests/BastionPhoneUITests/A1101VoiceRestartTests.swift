import AVFoundation
import AudioToolbox
import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@Test func a1101_unspecifiedAudioFailureRetriesWithoutVoiceProcessingOrRouteChanges() {
    let plan = VoiceSessionPlan.talk(.more)
    let error = NSError(domain: "com.apple.coreaudio.avfaudio", code: Int(kAudioFormatUnspecifiedError))
    let retry = plan.retryStartup(after: error, otherAudioPlaying: true)
    #expect(!retry.voiceProcessing)
    #expect(retry.category == plan.category && retry.options == plan.options)
    #expect(VoiceShortcutError(startFailure: error).errorDescription?.contains("microphone") == true)
    #expect(!VoiceAudioError.isStartupError(CancellationError() as NSError))
    #expect(!VoiceAudioError.isStartupError(VoiceAudioError.noMicrophone as NSError))
}

@Test func a1101_sameTapDeliversSpeechAfterConnectingWithEitherAudioClock() throws {
    let rate = VoiceAudioFormat.standard.sampleRate
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1))
    let frames = AVAudioFrameCount(rate / 10)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    buffer.frameLength = frames
    let channels = try #require(buffer.floatChannelData)
    for index in 0..<Int(frames) { channels[0][index] = 0.5 }
    for timed in [false, true] {
        let sent = A1101Box()
        let input = TalkInput(send: nil, metered: true)
        let route = TalkInput(send: input.chunk)
        let converter = try #require(MicConverter(from: format, rate: rate))
        let tap = VoiceAudio.tap(converter, route, unmutedAt: nil, waitingFor: input)
        let before = timed ? AVAudioTime(hostTime: 1) : AVAudioTime(sampleTime: 0, atRate: Double(rate))
        let after = timed ? AVAudioTime(hostTime: 3) : AVAudioTime(sampleTime: AVAudioFramePosition(frames), atRate: Double(rate))
        tap(buffer, before)
        input.connect(sent.add, at: 2)
        tap(buffer, before)
        #expect(sent.pieces.isEmpty && input.takeLevel() == 0)
        tap(buffer, after)
        #expect(sent.pieces.count == 1 && input.takeLevel() > 0)
        let pcm = try #require(sent.pieces.first)
        #expect(pcm.contains { $0 != 0 })
        input.close()
        tap(buffer, after)
        #expect(sent.pieces.count == 1)
    }
}

@MainActor
@Test func a1101_lockedShortcutRetriesCoreAudioStartupAndCanImmediatelyRestart() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let mac = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    try folder.records.save([try await pairedRecord(host: mac, keys: keys)])
    let model = phoneModel(folder, host: mac, keys: keys, life: FakeLife())
    model.loadRecords()
    let agent = A1101Host()
    var host = IdeasHost.firstRecord(of: model)
    host.talk = agent.seam.talk
    let store = IdeasStore(file: PendingIdeasFile(folder: folder.folder), host: host)
    let failed = A1101Sound()
    let error = NSError(domain: "com.apple.coreaudio.avfaudio", code: Int(kAudioFormatUnspecifiedError))
    failed.fails = error
    let first = A1101Sound()
    let second = A1101Sound()
    let talk = VoiceTalk(store: store, makeSound: {
        if !failed.stopped { return failed }
        return first.stopped ? second : first
    })
    let clock = A721Clock()
    let life = AppLife(model: model, wait: clock.wait, talk: talk)
    model.ideasReady = { [weak talk] id in talk?.connectShortcut(on: id) }
    var states: [VoiceActivityState?] = []
    func press() async throws {
        try await talk.toggleBackgroundShortcut(life: life) { _ in
            states.append(.connecting)
            return { states.append($0) }
        }
    }
    let start = Task { try await press() }
    await phoneEventually("first engine stopped") { failed.stopped }
    clock.fire()
    try await start.value
    await phoneEventually("host received the retry") { agent.last != nil }
    let line = try #require(agent.last)
    line.reset()
    await phoneEventually("connected") { talk.phase == .talking }
    let old = try #require(first.chunk)
    old(Data([1, 2]))
    #expect(line.box.pieces == [Data([1, 2])])
    try await press()
    try await press()
    await phoneEventually("second subscription") { agent.lines.count == 2 }
    let next = try #require(agent.last)
    next.reset()
    await phoneEventually("reconnected") { talk.phase == .talking }
    old(Data([3, 4]))
    second.chunk?(Data([5, 6]))
    #expect(next.box.pieces == [Data([5, 6])])
    next.send(.event(.audio(Data([7, 8]))))
    await phoneEventually("the agent answered on the new route") { second.played == [Data([7, 8])] }
    try await press()
    #expect(states == [.connecting, .listening, nil, .connecting, .listening, nil])
    await clock.endKeep()
    await phoneEventually("disconnected") { model.hosts.first?.state == .disconnected }
}
