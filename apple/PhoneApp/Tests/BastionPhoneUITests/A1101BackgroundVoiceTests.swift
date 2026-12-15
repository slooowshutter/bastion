import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor
private final class BackgroundVoice {
    let model: PhoneModel
    let phone = FakeLife()
    let clock = A721Clock()
    let agent = A1101Host()
    let sound = A1101Sound()
    let talk: VoiceTalk
    let life: AppLife
    var states: [VoiceActivityState?] = []
    var dismiss: (@MainActor () -> Void)?

    init(_ folder: PhoneTempFolder) async throws {
        let mac = PhoneTestHost()
        let keys = MemoryDeviceKeys()
        try folder.records.save([try await pairedRecord(host: mac, keys: keys)])
        model = phoneModel(folder, host: mac, keys: keys, life: phone)
        model.loadRecords()
        var host = IdeasHost.firstRecord(of: model)
        host.talk = agent.seam.talk
        let ideas = IdeasStore(file: PendingIdeasFile(folder: folder.folder), host: host)
        talk = VoiceTalk(store: ideas, permission: {
            Issue.record("The locked shortcut must not prompt for permission")
            return false
        }, makeSound: { [sound] in sound })
        life = AppLife(model: model, wait: clock.wait, talk: talk)
        model.recordsChanged = { [weak ideas, weak talk] records in
            ideas?.x.selectHost(records.first?.id)
            talk?.ownerChanged()
        }
        model.ideasReady = { [weak talk] id in talk?.connectShortcut(on: id) }
    }

    func press() async throws {
        try await talk.toggleBackgroundShortcut(life: life) { stop in
            self.dismiss = stop
            self.states.append(.connecting)
            return { [weak self] in self?.states.append($0) }
        }
    }
}

@MainActor @Test func a1101_lockedShortcutRunsWithoutASceneAndDropsAudioUntilReset() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let voice = try await BackgroundVoice(folder)
    try await voice.press()
    #expect(voice.sound.formats != nil)
    #expect(!voice.model.presence.active)
    await phoneEventually("subscribed without a scene") { voice.agent.last != nil }
    let line = try #require(voice.agent.last)
    let chunk = try #require(voice.sound.chunk)
    chunk(Data([1, 2]))
    #expect(line.box.pieces.isEmpty)
    line.reset()
    await phoneEventually("ready for speech") { voice.talk.phase == .talking }
    chunk(Data([3, 4]))
    #expect(line.box.pieces == [Data([3, 4])])
    line.send(.event(.audio(Data([5, 6]))))
    await phoneEventually("the agent spoke") { voice.sound.played == [Data([5, 6])] }
    let part = try #require(voice.talk.part)
    voice.talk.setMuted(true, part: part)
    try await voice.press()
    #expect(voice.states == [.connecting, .listening, .muted, nil])
    #expect(voice.sound.stopped && !voice.talk.isRunning && line.box.stops == 1)
    chunk(Data([7, 8]))
    #expect(line.box.pieces.count == 1)
    await voice.clock.endKeep()
    await phoneEventually("background connection closed") { voice.phone.ended == 1 }
    #expect(voice.model.hosts.first?.state == .disconnected)
}

@MainActor @Test func a1101_lockedShortcutCancelsTheOldKeepAndRestartsAStoppedHost() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let voice = try await BackgroundVoice(folder)
    let runner = Task { await voice.life.run() }
    voice.phone.send(.active)
    await phoneEventually("ready") { voice.model.hosts.first?.state == .ready }
    voice.phone.send(.background)
    await phoneEventually("waiting for idle disconnect") { voice.clock.waiting == 1 }
    try await voice.press()
    await phoneEventually("cancelled the old timer") { voice.clock.waiting == 0 && voice.agent.last != nil }
    voice.clock.fire()
    let first = try #require(voice.agent.last)
    let dismissFirst = try #require(voice.dismiss)
    dismissFirst()
    first.reset()
    #expect(!voice.talk.isRunning && first.box.stops == 1 && voice.sound.stopped)
    await voice.clock.endKeep()
    await phoneEventually("stopped") { voice.model.hosts.first?.state == .disconnected }

    try await voice.press()
    dismissFirst()
    await phoneEventually("reconnected in the background") { voice.agent.lines.count == 2 }
    let second = try #require(voice.agent.last)
    second.reset()
    await phoneEventually("the new talk survived the old dismissal") { voice.talk.phase == .talking }
    voice.phone.send(.active)
    await phoneEventually("app opened") { voice.model.presence.active }
    #expect(voice.agent.lines.count == 2 && second.box.stops == 0)
    second.ended(.agent)
    await phoneEventually("activity ended with the agent") { !voice.talk.hasVoiceActivity }
    #expect(voice.states == [.connecting, nil, .connecting, .listening, nil])
    voice.phone.finish()
    await runner.value
    await voice.model.stop()
}

@MainActor @Test func a1101_lockedShortcutFailsClosedWithoutAnIndicatorOrMicrophone() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let voice = try await BackgroundVoice(folder)
    await #expect(throws: PhoneTestFailure.self) {
        try await voice.talk.toggleBackgroundShortcut(life: voice.life) { _ in
            throw PhoneTestFailure("Live Activities disabled")
        }
    }
    #expect(voice.sound.formats == nil && !voice.talk.isRunning)
    voice.sound.fails = VoiceAudioError.noMicrophone
    await #expect(throws: VoiceAudioError.self) { try await voice.press() }
    #expect(voice.sound.stopped && !voice.talk.hasVoiceActivity)
    #expect(voice.states == [.connecting, nil])
    #expect(voice.agent.lines.isEmpty && voice.phone.begun == 0)
}

@MainActor @Test func a1101_lockedShortcutCanStopBeforeConnectingAndCannotInterruptDictation() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let voice = try await BackgroundVoice(folder)
    voice.talk.micInUse = { true }
    await #expect(throws: VoiceShortcutError.self) { try await voice.press() }
    #expect(voice.states.isEmpty)
    voice.talk.micInUse = { false }
    try await voice.press()
    try await voice.press()
    await phoneEventually("late connection") { voice.model.hosts.first?.state == .ready }
    #expect(!voice.talk.isRunning && voice.sound.stopped)
    #expect(voice.agent.lines.isEmpty && voice.states == [.connecting, nil])
    await voice.clock.endKeep()
    await phoneEventually("released background task") { voice.phone.ended == 1 }
}
