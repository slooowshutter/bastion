import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor
private final class LockedAudio {
    let first = A1101Sound()
    let next = A1101Sound()
    let agent = A1101Host()
    let talk: VoiceTalk
    let life: AppLife
    let clock = A721Clock()
    var states: [VoiceActivityState?] = []

    init(_ folder: PhoneTempFolder) async throws {
        let mac = PhoneTestHost()
        let keys = MemoryDeviceKeys()
        try folder.records.save([try await pairedRecord(host: mac, keys: keys)])
        let model = phoneModel(folder, host: mac, keys: keys, life: FakeLife())
        model.loadRecords()
        var host = IdeasHost.firstRecord(of: model)
        host.talk = agent.seam.talk
        let store = IdeasStore(file: PendingIdeasFile(folder: folder.folder), host: host)
        // AVAudioSession.ErrorCode.cannotStartRecording ('!rec') is unavailable on macOS.
        first.fails = NSError(domain: NSOSStatusErrorDomain, code: 0x21726563)
        talk = VoiceTalk(store: store, makeSound: { [first, next] in first.stopped ? next : first })
        life = AppLife(model: model, wait: clock.wait, talk: talk)
        model.ideasReady = { [weak talk] id in talk?.connectShortcut(on: id) }
    }

    func press() async throws {
        try await talk.toggleBackgroundShortcut(life: life) { _ in
            self.states.append(.connecting)
            return { [weak self] in self?.states.append($0) }
        }
    }
}

@MainActor @Test func a1101_lockedAudioRecoversInsideOneRecordingIntent() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let voice = try await LockedAudio(folder)
    let start = Task { try await voice.press() }
    await phoneEventually("initial refusal") { voice.first.stopped }
    voice.clock.fire()
    try await start.value
    #expect(voice.first.stopped && voice.states == [.connecting])
    let mic = try #require(voice.next.chunk)
    await phoneEventually("one talk after recovery") { voice.agent.last != nil }
    let line = try #require(voice.agent.last)
    mic(Data([1, 2]))
    #expect(line.box.pieces.isEmpty)
    line.reset()
    await phoneEventually("listening") { voice.talk.phase == .talking }
    mic(Data([3, 4]))
    #expect(line.box.pieces == [Data([3, 4])])
    line.send(.event(.audio(Data([5, 6]))))
    await phoneEventually("playback") { voice.next.played == [Data([5, 6])] }
    try await voice.press()
    #expect(voice.states == [.connecting, .listening, nil])
    #expect(voice.next.stopped && voice.agent.lines.count == 1 && line.box.stops == 1)
    await voice.clock.endKeep()
    await phoneEventually("disconnected") { voice.life.model.hosts.first?.state == .disconnected }
}

@MainActor @Test func a1101_lockedAudioStopsWhileWaitingForTheMicrophone() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let voice = try await LockedAudio(folder)
    let start = Task { try await voice.press() }
    await phoneEventually("initial refusal") { voice.first.stopped }
    try #require(voice.talk.isRunning)
    try await voice.press()
    voice.clock.fire()
    try await start.value
    #expect(voice.states == [.connecting, nil])
    #expect(voice.next.formats == nil && voice.agent.lines.isEmpty && !voice.talk.isRunning)
}

@MainActor @Test func a1101_lockedAudioCancellationNeverReopensTheMicrophone() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let voice = try await LockedAudio(folder)
    let start = Task { try await voice.press() }
    await phoneEventually("initial refusal") { voice.first.stopped }
    start.cancel()
    await #expect(throws: CancellationError.self) { try await start.value }
    #expect(voice.states == [.connecting, nil])
    #expect(voice.next.formats == nil && voice.agent.lines.isEmpty && !voice.talk.isRunning)
}

@Test func a1101_lockedAudioKeepsOtherPlaybackAndBothRoutes() {
    let plan = VoiceSessionPlan.talk(.more)
    #expect(plan.retryRecording(otherAudioPlaying: true) == plan)
    let retry = plan.retryRecording(otherAudioPlaying: false)
    #expect(retry.options == [.defaultToSpeaker, .allowBluetoothHFP])
    #expect(retry.category == .playAndRecord && retry.voiceProcessing)
}

@MainActor @Test func a1101_lockedAudioStopsAfterASecondRefusal() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let voice = try await LockedAudio(folder)
    voice.next.fails = voice.first.fails
    let start = Task { try await voice.press() }
    await phoneEventually("initial refusal") { voice.first.stopped }
    voice.clock.fire()
    await #expect(throws: NSError.self) { try await start.value }
    #expect(voice.next.stopped && voice.states == [.connecting, nil])
    #expect(!voice.talk.isRunning && voice.agent.lines.isEmpty)
}
