import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor
private final class PocketTalk {
    let agent = A1101Host()
    let sound = A1101Sound()
    let clock = A721Clock()
    let talk: VoiceTalk
    let life: AppLife
    var states: [VoiceActivityState?] = []
    var dismiss: (@MainActor () -> Void)?

    init(_ folder: PhoneTempFolder) async throws {
        let mac = PhoneTestHost()
        let keys = MemoryDeviceKeys()
        try folder.records.save([try await pairedRecord(host: mac, keys: keys)])
        let model = phoneModel(folder, host: mac, keys: keys, life: FakeLife())
        model.loadRecords()
        var host = IdeasHost.firstRecord(of: model)
        host.talk = agent.seam.talk
        let store = IdeasStore(file: PendingIdeasFile(folder: folder.folder), host: host)
        talk = VoiceTalk(store: store, makeSound: { [sound] in sound })
        life = AppLife(model: model, wait: clock.wait, talk: talk)
        model.ideasReady = { [weak talk] id in talk?.connectShortcut(on: id) }
    }

    func start() async throws -> A1101Line {
        try await talk.toggleBackgroundShortcut(life: life) { stop in
            dismiss = stop
            states.append(.connecting)
            return { [weak self] in self?.states.append($0) }
        }
        await phoneEventually("subscribed") { self.agent.last != nil }
        let line = try #require(agent.last)
        line.reset()
        await phoneEventually("ready for speech") { self.talk.phase == .talking }
        return line
    }

    func disconnected() async {
        await clock.endKeep()
        await phoneEventually("background connection closed") { self.life.model.hosts.first?.state == .disconnected }
    }
}

@MainActor @Test func a1101_pocketVoiceStopsOnlyAnUnusedMicAndKeepsListeningAfterSaving() async throws {
    let one = try PhoneTempFolder().make()
    defer { one.remove() }
    let two = try PhoneTempFolder().make()
    defer { two.remove() }
    let conversation = try await PocketTalk(one)
    let pocket = try await PocketTalk(two)
    let live = try await conversation.start()
    let mic = try #require(conversation.sound.chunk)
    let talk = conversation.talk
    let talkID = try #require(talk.talkID)
    live.line(1, "owner", "Remember this idea")
    var idea = BNIdea()
    idea.ideaID = BastionID.make()
    idea.source = PhoneIdea.Source.voice
    idea.title = "First idea"
    idea.talkID = talkID
    live.send(.event(.ideaSaved(idea)))
    await phoneEventually("first idea saved") { talk.savedIdeaID == idea.ideaID }

    let idle = try await pocket.start()
    let began = try #require(pocket.talk.startedAt)
    idle.line(1, "agent", "Hello")
    idle.line(2, "owner", "  ")
    let silent = try #require(pocket.sound.chunk)
    silent(Data(count: VoiceAudioFormat.standard.sampleRate * MemoryLayout<Int16>.size))
    await phoneEventually("unused microphone switched off") { !pocket.talk.isRunning }
    #expect(began.duration(to: .now) >= .seconds(5))
    #expect(pocket.states == [.connecting, .listening, nil])
    #expect(idle.box.stops == 1 && pocket.sound.stopped)
    silent(Data([1, 0]))
    #expect(idle.box.pieces.count == 1)
    if pocket.talk.isRunning { pocket.talk.stop() }
    await pocket.disconnected()

    // The same pause after an idea leaves both directions open.
    #expect(talk.phase == .talking && !conversation.sound.stopped)
    mic(Data([2, 0]))
    #expect(live.box.pieces == [Data([2, 0])])
    live.send(.event(.audio(Data([3, 0]))))
    idea.ideaID = BastionID.make()
    idea.title = "Second idea"
    live.send(.event(.ideaSaved(idea)))
    await phoneEventually("second idea saved") { talk.savedIdeaID == idea.ideaID }
    #expect(conversation.sound.played == [Data([3, 0])])
    let stop = try #require(conversation.dismiss)
    stop()
    stop()
    #expect(!talk.isRunning && live.box.stops == 1 && conversation.sound.stopped)
    await conversation.disconnected()
}
