import Foundation
import Testing
import os

@testable import BastionKit
@testable import BastionPhoneUI

// Card A1101 (CONTRACTS-11.md 7.1 to 7.5): the talk of version 2 on a
// recorded run of `TalkStreamEvent`s (no socket, no mic), its ends and their
// lines, Resume, Stop, the background while a talk runs, the dimmed Talk, the
// voice settings and the move of the music step of version 1.

/// Thread-safe things that a talk link records: the mic comes from the audio thread.
final class A1101Box: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (pieces: [Data](), stops: 0))
    func add(_ piece: Data) { state.withLock { $0.pieces.append(piece) } }
    func stopped() { state.withLock { $0.stops += 1 } }
    var pieces: [Data] { state.withLock { $0.pieces } }
    var stops: Int { state.withLock { $0.stops } }
}

/// One talk on the host, as the test plays it: the test sends the host's
/// events; the link records the mic and Stop. Stop ends the stream, as
/// `Connection` does.
final class A1101Line: Sendable {
    let events: AsyncStream<TalkStreamEvent>
    private let emit: AsyncStream<TalkStreamEvent>.Continuation
    let box = A1101Box()

    init() {
        (events, emit) = AsyncStream.makeStream()
    }

    var link: TalkLink {
        let (box, emit) = (box, emit)
        return TalkLink(
            events: events, send: { box.add($0) },
            stop: {
                box.stopped()
                emit.finish()
            })
    }

    func send(_ event: TalkStreamEvent) { emit.yield(event) }
    func ends() { emit.finish() }

    func reset(part: UInt32 = 1) {
        var reset = BNTalkReset()
        reset.part = part
        reset.conversationID = "conv_\(part)"
        send(.reset(reset))
    }

    func line(_ seq: UInt32, _ who: String, _ text: String, at: Int64 = 0, part: UInt32 = 1) {
        var line = BNTalkLine()
        line.seq = seq
        line.who = who
        line.text = text
        line.atMs = at
        line.part = part
        send(.event(.line(line)))
    }

    func ended(_ reason: BNTalkEndReason, _ message: String = "") {
        var ended = BNTalkEnded()
        ended.reason = reason
        ended.message = message
        send(.event(.ended(ended)))
        emit.finish()
    }
}

/// The ideas host of a test: it records each command and each talk.
@MainActor
final class A1101Host {
    var ready = true
    var name = "charlot"
    var commands: [BNCommand.OneOf_Body] = []
    /// The answer to each command; nil throws `ConnectionError.stopped`.
    var answer: (BNCommand.OneOf_Body) -> BNCommandResult.OneOf_Result? = A1101Host.lists
    private(set) var talkIDs: [String] = []
    private(set) var lines: [A1101Line] = []
    /// A command for which this says true waits until `release`.
    var hold: (BNCommand.OneOf_Body) -> Bool = { _ in false }
    private var held: [CheckedContinuation<Void, Never>] = []
    var holding: Int { held.count }

    func release() {
        let waiting = held
        held = []
        for waiter in waiting { waiter.resume() }
    }

    var seam: IdeasHost {
        IdeasHost(
            run: { [self] body in
                commands.append(body)
                if hold(body) { await withCheckedContinuation { held.append($0) } }
                guard let result = answer(body) else { throw ConnectionError.stopped }
                var answered = BNCommandResult()
                answered.result = result
                return answered
            },
            isReady: { [self] in ready }, name: { [self] in name }, wake: {},
            talk: { [self] talkID in
                talkIDs.append(talkID)
                let line = A1101Line()
                lines.append(line)
                return line.link
            })
    }

    var last: A1101Line? { lines.last }

    var sets: [BNSetVoiceSettings] {
        commands.compactMap { if case .setVoiceSettings(let set) = $0 { return set } else { return nil } }
    }

    /// Empty lists, as a host with nothing yet.
    nonisolated static func lists(_ body: BNCommand.OneOf_Body) -> BNCommandResult.OneOf_Result? {
        switch body {
        case .listIdeas: .ideas(BNIdeaList())
        case .listTalks: .talks(BNTalkList())
        default: nil
        }
    }
}

/// A sound that records what the talk plays, and the music step it is given.
@MainActor
final class A1101Sound: VoiceSound {
    var formats: (input: VoiceAudioFormat, output: VoiceAudioFormat)?
    var played: [Data] = []
    var flushes = 0
    var stopped = false
    var music: [MusicDuck] = []
    var chunk: (@Sendable (Data) -> Void)?
    var ended: (@MainActor (VoiceTalkEnd) -> Void)?
    /// The error that `start` throws, if any.
    var fails: (any Error)?

    func start(
        input: VoiceAudioFormat, output: VoiceAudioFormat, chunk: @escaping @Sendable (Data) -> Void,
        ended: @escaping @MainActor (VoiceTalkEnd) -> Void
    ) throws {
        if let fails { throw fails }
        formats = (input, output)
        self.chunk = chunk
        self.ended = ended
    }

    func play(_ data: Data) { played.append(data) }
    func flush() { flushes += 1 }
    func stop() { stopped = true }
    func setMusic(_ music: MusicDuck) { self.music.append(music) }
}

@MainActor
private func a1101_talk(_ host: A1101Host, sound: A1101Sound = A1101Sound(), permission: Bool = true) throws -> (VoiceTalk, IdeasStore, PhoneTempFolder) {
    let temp = try PhoneTempFolder().make()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    let talk = VoiceTalk(store: store, permission: { permission }, makeSound: { sound })
    return (talk, store, temp)
}

/// Starts a talk and waits until its part runs.
@MainActor
private func a1101_running(_ talk: VoiceTalk, _ host: A1101Host) async -> A1101Line? {
    let before = host.lines.count
    talk.start()
    await phoneEventually("the talk is subscribed") { host.lines.count == before + 1 }
    host.last?.reset()
    await phoneEventually("the part runs") { talk.phase == .talking }
    return host.last
}

// MARK: A recorded run

@MainActor @Test func a1101_aRecordedTalkFromItsResetToItsEnd() async throws {
    let host = A1101Host()
    let sound = A1101Sound()
    let (talk, store, temp) = try a1101_talk(host, sound: sound)
    defer { temp.remove() }

    talk.start()
    #expect(talk.phase == .connecting)
    await phoneEventually("the talk is subscribed") { host.talkIDs.count == 1 }
    let talkID = try #require(host.talkIDs.first)
    #expect(BastionID.isValid(talkID), "a new talk is a UUID in lower case")
    #expect(talk.talkID == talkID)
    let line = try #require(host.last)

    // Nothing plays before the reset: the part has not started.
    line.send(.event(.audio(Data([9, 9]))))
    line.reset()
    await phoneEventually("the part runs") { talk.phase == .talking }
    #expect(sound.played.isEmpty)
    #expect(sound.formats?.input == .pcm(rate: 16_000) && sound.formats?.output == .pcm(rate: 16_000))

    // The mic goes up as talk_audio, from the audio thread.
    let chunk = try #require(sound.chunk)
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
        DispatchQueue.global().async {
            chunk(Data(repeating: 1, count: 3200))
            done.resume()
        }
    }
    #expect(line.box.pieces == [Data(repeating: 1, count: 3200)])

    line.send(.event(.audio(Data([1, 0]))))
    line.line(1, "owner", "Weekly leagues in FitFight.", at: 10)
    line.line(2, "agent", "Who is it for? And why now", at: 20)
    line.send(.event(.interruption(BNTalkInterruption())))
    line.send(.event(.audio(Data([3, 0]))))
    // ElevenLabs corrected the line that the owner cut off: the same seq.
    line.line(2, "agent", "Who is it for?", at: 20)
    var idea = BNIdea()
    idea.ideaID = BastionID.make()
    idea.title = "Weekly leagues"
    idea.source = "voice"
    idea.createdMs = 4_000_000_000_000
    idea.talkID = talkID
    line.send(.event(.ideaSaved(idea)))
    await phoneEventually("the idea is in the list") { store.all.first?.ideaID == idea.ideaID }
    #expect(sound.played == [Data([1, 0]), Data([3, 0])])
    #expect(sound.flushes == 1, "an interruption empties the playback")
    #expect(talk.transcript == ["Owner: Weekly leagues in FitFight.", "Agent: Who is it for?"])
    #expect(talk.lines.map(\.seq) == [1, 2])
    #expect(store.all.first?.talkID == talkID && store.all.first?.title == "Weekly leagues", "at the top of the list")

    // The panel shows the last two lines.
    let values = PhoneRoot.ideasValues(ideas: store, talk: talk, hosts: [], now: Date())
    #expect(values.talk.lastTwo.map(\.who) == ["You", "Bastion"])

    line.ended(.agent)
    await phoneEventually("the talk ends") { talk.phase == .idle }
    #expect(talk.end == .agent)
    #expect(talk.end?.text(host: "charlot") == "The voice agent ended the talk.")
    #expect(talk.resumable)
    #expect(sound.stopped)
    #expect(talk.lines.count == 2, "the lines stay under the button")
    let ended = PhoneRoot.ideasValues(ideas: store, talk: talk, hosts: [], now: Date())
    #expect(ended.talk.resumable && ended.talk.end == .agent)
    await phoneEventually("the lists are read again after the talk") {
        host.commands.contains { if case .listTalks = $0 { true } else { false } }
    }

    // Resume takes up the talk that ended, under its own ID.
    PhoneRoot.resumeLast(talk: talk, ideas: store)
    await phoneEventually("the resume is subscribed") { host.talkIDs.count == 2 }
    #expect(host.talkIDs == [talkID, talkID])
    #expect(talk.end == nil && talk.lines.isEmpty, "a new part starts a new panel")
    talk.stop()
}

/// A talk that ElevenLabs refused shows the cause that the host found
/// (CONTRACTS-11.md 3.2), as it came, never the agent's "not available".
@MainActor @Test func a1101_aRefusedTalkShowsItsCause() async throws {
    let host = A1101Host()
    let (talk, _, temp) = try a1101_talk(host, sound: A1101Sound())
    defer { temp.remove() }
    let credits = "ElevenLabs credits ran out: 123 of 10,000 left this month. Add credits in ElevenLabs."
    talk.start()
    await phoneEventually("subscribed") { host.last != nil }
    host.last?.send(.failed(code: .toolFailed, message: credits))
    await phoneEventually("refused") { talk.phase == .idle }
    #expect(talk.end == .failed(credits))
    #expect(talk.end?.text(host: "charlot") == credits)
    #expect(talk.end?.isError == true && talk.resumable)
    // Credits that run out during a talk end it with the same words.
    let line = try #require(await a1101_running(talk, host))
    line.ended(.elevenlabsLost, credits)
    await phoneEventually("ended") { talk.phase == .idle }
    #expect(talk.end?.text(host: "charlot") == credits && talk.resumable)
}

@MainActor @Test func a1101_eachEndHasItsLineAndItsResume() async throws {
    let cases: [(BNTalkEndReason, String, VoiceTalkEnd?, String?)] = [
        (.agent, "", .agent, "The voice agent ended the talk."),
        (.phoneLost, "", .lost, "Lost charlot. Everything said until then is saved."),
        (.elevenlabsLost, "The connection to the voice agent was lost.", .failed("The connection to the voice agent was lost."),
         "The connection to the voice agent was lost."),
        (.failed, "The voice agent must use pcm_16000. Run deploy/voice-agent/apply.sh.",
         .failed("The voice agent must use pcm_16000. Run deploy/voice-agent/apply.sh."),
         "The voice agent must use pcm_16000. Run deploy/voice-agent/apply.sh."),
        (.replaced, "", .replaced, "Another talk started."),
        (.engineStopped, "", .hostRestarted, "charlot restarted. Everything said until then is saved."),
        (.unspecified, "", .failed("The talk ended."), "The talk ended."),
        (.stopped, "", nil, nil),
    ]
    let host = A1101Host()
    let sound = A1101Sound()
    let (talk, _, temp) = try a1101_talk(host, sound: sound)
    defer { temp.remove() }
    for (reason, message, end, text) in cases {
        let line = try #require(await a1101_running(talk, host))
        line.ended(reason, message)
        await phoneEventually("the end of \(reason)") { talk.phase == .idle }
        #expect(talk.end == end, "\(reason)")
        #expect(talk.end?.text(host: "charlot") == text, "\(reason)")
        #expect(talk.resumable, "every end of a part that ran offers Resume")
        #expect((talk.end?.isError ?? false) == [.failed, .elevenlabsLost, .unspecified].contains(reason))
    }

    // The connection of the host left ready during the talk.
    let lost = try #require(await a1101_running(talk, host))
    lost.send(.lost)
    await phoneEventually("lost") { talk.phase == .idle }
    #expect(talk.end?.text(host: "charlot") == "Lost charlot. Everything said until then is saved.")
    // A stream that ends with no word at all is the same.
    let silent = try #require(await a1101_running(talk, host))
    silent.ends()
    await phoneEventually("lost with no word") { talk.phase == .idle }
    #expect(talk.end == .lost && talk.resumable)

    // A call ends the talk; the stream is unsubscribed.
    let called = try #require(await a1101_running(talk, host))
    sound.ended?(.interrupted)
    #expect(talk.phase == .idle && talk.end == .interrupted)
    #expect(talk.end?.text(host: "charlot") == "A call ended the talk. Everything said until then is saved.")
    #expect(called.box.stops == 1)

    // A stream_error before the reset: its message, and Resume tries it again.
    talk.start()
    await phoneEventually("subscribed") { host.lines.count == 12 }
    host.last?.send(.failed(code: .notFound, message: "Voice is off on this host. Run: bastion voice key"))
    await phoneEventually("refused") { talk.phase == .idle }
    #expect(talk.end == .failed("Voice is off on this host. Run: bastion voice key"))
    #expect(talk.resumable)
    // So does a talk that ElevenLabs ended before the part ran.
    talk.start()
    await phoneEventually("subscribed again") { host.lines.count == 13 }
    host.last?.ended(.failed, "ElevenLabs could not be reached.")
    await phoneEventually("failed before the reset") { talk.phase == .idle }
    #expect(talk.end == .failed("ElevenLabs could not be reached.") && talk.resumable)

    // The sound does not start: a line for the owner, never a system description.
    sound.fails = VoiceAudioError.noMicrophone
    talk.start()
    await phoneEventually("subscribed for the sound") { host.lines.count == 14 }
    host.last?.reset()
    await phoneEventually("no sound") { talk.phase == .idle }
    #expect(talk.end == .failed("The phone gives no microphone.") && talk.resumable)
    #expect(host.last?.box.stops == 1, "the stream is unsubscribed")
    sound.fails = URLError(.cannotLoadFromNetwork)
    talk.start()
    await phoneEventually("subscribed for the sound again") { host.lines.count == 15 }
    host.last?.reset()
    await phoneEventually("no sound again") { talk.phase == .idle }
    #expect(talk.end == .failed("The microphone did not start."))
    sound.fails = nil

    // No mic: nothing is subscribed, and no Resume.
    let (denied, _, other) = try a1101_talk(A1101Host(), permission: false)
    defer { other.remove() }
    denied.start()
    await phoneEventually("no mic") { denied.phase == .idle }
    #expect(denied.end?.text(host: "charlot").contains("microphone") == true)
    #expect(!denied.resumable)
}

@MainActor @Test func a1101_stopUnsubscribesAndKeepsTheLines() async throws {
    let host = A1101Host()
    let sound = A1101Sound()
    let (talk, _, temp) = try a1101_talk(host, sound: sound)
    defer { temp.remove() }
    let line = try #require(await a1101_running(talk, host))
    line.line(1, "owner", "One idea.")
    await phoneEventually("the line") { talk.lines.count == 1 }
    talk.stop()
    #expect(talk.phase == .idle && talk.end == nil, "Stop has no line")
    #expect(line.box.stops == 1 && sound.stopped)
    #expect(talk.lines.count == 1)
    // What comes late on the old talk changes nothing.
    line.line(2, "agent", "Late.")
    try await Task.sleep(for: .milliseconds(30))
    #expect(talk.lines.count == 1 && talk.phase == .idle)

    // Stop while it connects: nothing is subscribed afterwards.
    talk.start()
    talk.stop()
    try await Task.sleep(for: .milliseconds(30))
    #expect(talk.phase == .idle && host.lines.count == 1)
}

@MainActor @Test func a1101_resumeSubscribesWithTheTalksIDAndShowsItsTitle() async throws {
    let host = A1101Host()
    let (talk, store, temp) = try a1101_talk(host)
    defer { temp.remove() }
    let pricing = PhoneTalksSample.pricingID
    talk.resume(talkID: pricing, title: "Pricing per seat")
    await phoneEventually("subscribed") { host.talkIDs == [pricing] }
    let values = PhoneRoot.ideasValues(ideas: store, talk: talk, hosts: [], now: Date())
    #expect(values.talk.title == "Pricing per seat", "the panel shows the talk's title while it runs")
    let line = try #require(host.last)
    line.reset(part: 2)
    await phoneEventually("part 2 runs") { talk.phase == .talking }
    // The new lines take the next numbers of the talk.
    line.line(15, "owner", "Back to pricing.", part: 2)
    await phoneEventually("the line") { talk.lines.map(\.seq) == [15] }
    talk.stop()
    #expect(PhoneRoot.ideasValues(ideas: store, talk: talk, hosts: [], now: Date()).talk.title == nil)

    // Resume from a talk screen: the screen says whether it can.
    #expect(PhoneRoot.talkResume(ideas: store, talk: talk) == .ready)
    _ = await a1101_running(talk, host)
    #expect(PhoneRoot.talkResume(ideas: store, talk: talk) == .talking)
    talk.stop()
    host.ready = false
    #expect(PhoneRoot.talkResume(ideas: store, talk: talk) == .needsHost("charlot"))
    // A resume while the host is not ready does nothing.
    talk.resume(talkID: pricing, title: "Pricing per seat")
    #expect(talk.phase == .idle)
}

// MARK: The background (7.4)

@MainActor @Test func a1101_aTalkKeepsTheConnectionsInTheBackgroundUntilItEnds() async throws {
    let phone = PhoneTestHost()
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    try folder.records.save([try await pairedRecord(host: phone, keys: keys)])
    let life = FakeLife()
    let model = phoneModel(folder, host: phone, keys: keys, life: life)
    let host = A1101Host()
    let (talk, _, temp) = try a1101_talk(host)
    defer { temp.remove() }
    let clock = A721Clock()
    let runner = Task { await AppLife(model: model, keep: 0.3, wait: clock.wait, talk: talk).run() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }

    let line = try #require(await a1101_running(talk, host))
    life.send(.background)
    await phoneEventually("a background task") { life.begun == 1 }
    try await Task.sleep(for: .milliseconds(30))
    #expect(clock.waiting == 0, "no keep while the talk runs")
    // iOS ends the task: the sound of the talk holds the app, nothing stops.
    life.expireNow()
    await phoneEventually("the task ended") { life.ended == 1 }
    try await Task.sleep(for: .milliseconds(30))
    #expect(model.hosts.first?.state == .ready, "the connection lives while the talk runs")

    // The talk ends: the keep starts now, on a new task.
    line.ended(.agent)
    await phoneEventually("the keep waits") { clock.waiting == 1 }
    #expect(life.begun == 2)
    #expect(model.hosts.first?.state == .ready)
    clock.fire()
    await phoneEventually("stopped after the keep") { model.hosts.first?.state == .disconnected }
    await phoneEventually("the task ended after the stop") { life.ended == 2 }

    // Back, then away again with no talk: the keep starts at once.
    life.send(.active)
    await phoneEventually("ready again") { model.hosts.first?.state == .ready }
    life.send(.background)
    await phoneEventually("the keep waits at once") { clock.waiting == 1 && life.begun == 3 }
    life.send(.active)
    await phoneEventually("the return ends the task") { life.ended == 3 }
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a1101_aTripThatEndsBeforeTheTalkBeginsNoKeep() async throws {
    let phone = PhoneTestHost()
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    try folder.records.save([try await pairedRecord(host: phone, keys: keys)])
    let life = FakeLife()
    let model = phoneModel(folder, host: phone, keys: keys, life: life)
    let host = A1101Host()
    let (talk, _, temp) = try a1101_talk(host)
    defer { temp.remove() }
    let clock = A721Clock()
    let runner = Task { await AppLife(model: model, keep: 0.3, wait: clock.wait, talk: talk).run() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    let line = try #require(await a1101_running(talk, host))
    life.send(.background)
    await phoneEventually("a background task") { life.begun == 1 }
    life.send(.active)
    await phoneEventually("the return ends the task") { life.ended == 1 }
    line.ended(.agent)
    await phoneEventually("idle") { talk.phase == .idle }
    try await Task.sleep(for: .milliseconds(30))
    #expect(clock.waiting == 0 && life.begun == 1, "the trip of before begins nothing at the end of the talk")
    #expect(model.hosts.first?.state == .ready)
    life.finish()
    await runner.value
    await model.stop()
}

/// A life whose background task iOS may end before `beginBackground` returns.
@MainActor
final class A1101Life: PhoneLife {
    let phases: AsyncStream<PhoneScenePhase>
    private let emit: AsyncStream<PhoneScenePhase>.Continuation
    private(set) var begun = 0
    private(set) var ended = 0
    /// The next `beginBackground` calls its handler before it returns.
    var expireAtOnce = false

    init() {
        (phases, emit) = AsyncStream.makeStream(of: PhoneScenePhase.self)
    }

    func send(_ phase: PhoneScenePhase) { emit.yield(phase) }
    func finish() { emit.finish() }

    func beginBackground(_ expired: @escaping @MainActor @Sendable () -> Void) -> @MainActor @Sendable () -> Void {
        begun += 1
        if expireAtOnce {
            expireAtOnce = false
            expired()
        }
        return { [weak self] in self?.ended += 1 }
    }
}

@MainActor @Test func a1101_aTaskThatIOSEndsAtOnceDuringATalkIsNotKept() async throws {
    let phone = PhoneTestHost()
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    try folder.records.save([try await pairedRecord(host: phone, keys: keys)])
    let life = A1101Life()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: life, names: FakeName(), colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { PhoneTestDialer(host: phone, url: $0) }, hasTailnet: { true }, timing: phoneTestTiming)
    let host = A1101Host()
    let (talk, _, temp) = try a1101_talk(host)
    defer { temp.remove() }
    let clock = A721Clock()
    let runner = Task { await AppLife(model: model, keep: 0.3, wait: clock.wait, talk: talk).run() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    let line = try #require(await a1101_running(talk, host))

    // iOS gives no time at all: the task ends at once, the talk holds the app.
    life.expireAtOnce = true
    life.send(.background)
    await phoneEventually("the task began and ended") { life.begun == 1 && life.ended == 1 }
    try await Task.sleep(for: .milliseconds(30))
    #expect(model.hosts.first?.state == .ready && talk.phase == .talking)

    // The talk ends: the keep takes a new task, not the one that is over.
    line.ended(.agent)
    await phoneEventually("a new task and the keep") { life.begun == 2 && clock.waiting == 1 }
    clock.fire()
    await phoneEventually("stopped after the keep") { model.hosts.first?.state == .disconnected }
    await phoneEventually("the new task ended") { life.ended == 2 }
    life.finish()
    await runner.value
    await model.stop()
}

// MARK: A host that cannot be reached (7.3)

@MainActor @Test func a1101_talkIsDimmedWhileTheHostIsNotReady() async throws {
    var record = HostRecord(id: "r1", name: "charlot", shortName: "charlot", colorHex: "#4ade80", endpoint: .local(socketPath: ""), deviceID: "d")
    record.firstHostID = "h"
    var away = PhoneHost(record: record, state: .connecting, row: .unreachable, host: HostState(), work: WorkState(), catchingUp: false)
    #expect(PhoneRoot.talkUnavailable(away) == "Talk needs charlot. Can't reach charlot. Check that charlot is awake and on Tailscale.")
    away.row = nil
    #expect(PhoneRoot.talkUnavailable(away) == "Talk needs charlot. Connecting to charlot…")
    away.state = .disconnected
    #expect(PhoneRoot.talkUnavailable(away) == "Talk needs charlot. charlot is not connected.")
    away.state = .ready
    #expect(PhoneRoot.talkUnavailable(away) == nil)
    #expect(PhoneRoot.talkUnavailable(nil) == nil)

    // The button does nothing; the lists stay, not up to date.
    let host = A1101Host()
    let (talk, store, temp) = try a1101_talk(host)
    defer { temp.remove() }
    await store.refreshAll()
    #expect(store.list == .loaded && store.talksList == .loaded)
    host.ready = false
    away.state = .disconnected
    away.row = .unreachable
    talk.start()
    try await Task.sleep(for: .milliseconds(20))
    #expect(talk.phase == .idle && host.talkIDs.isEmpty)
    let values = PhoneRoot.ideasValues(ideas: store, talk: talk, hosts: [away], now: Date())
    #expect(!values.talk.available)
    #expect(values.talk.unavailable?.hasPrefix("Talk needs charlot. ") == true)
    #expect(values.stale && values.note == nil && values.talksNote == nil)
    // A list asked now keeps the last one.
    await store.refreshAll()
    #expect(store.list == .loaded && store.talksList == .loaded)
    // The button comes back by itself.
    host.ready = true
    away.state = .ready
    away.row = nil
    let back = PhoneRoot.ideasValues(ideas: store, talk: talk, hosts: [away], now: Date())
    #expect(back.talk.available && !back.stale)
}

// MARK: The settings (7.5)

@MainActor
private func a1101_settings(_ settings: BNVoiceSettings) -> BNCommandResult.OneOf_Result {
    .voiceSettings(settings)
}

private func a1101_stored(_ music: String, _ id: String, _ name: String, stored: Bool = true) -> BNVoiceSettings {
    var settings = BNVoiceSettings()
    settings.music = music
    settings.voiceID = id
    settings.voiceName = name
    settings.stored = stored
    return settings
}

@MainActor @Test func a1101_theSettingsAreReadOnReadyAndWrittenWholeOnEachChange() async throws {
    let suite = "a1101.\(BastionID.make())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let host = A1101Host()
    var held = a1101_stored("little", "JBFqnCBsd6RMkjVDRZzb", "George")
    host.answer = { body in
        switch body {
        case .readVoiceSettings: return .voiceSettings(held)
        case .setVoiceSettings(let set):
            held = a1101_stored(set.music, set.voiceID, set.voiceName)
            return .voiceSettings(held)
        default: return A1101Host.lists(body)
        }
    }
    let store = VoiceSettingsStore(host: host.seam, defaults: defaults)
    var applied: [MusicDuck] = []
    store.musicChanged = { applied.append($0) }
    #expect(store.settings == .defaults && !store.read)

    await store.connected()
    #expect(store.read)
    #expect(store.settings == PhoneVoiceSettings(music: .little, voiceID: "JBFqnCBsd6RMkjVDRZzb", voiceName: "George", stored: true))
    #expect(applied == [.little], "the step read applies to the sound")
    #expect(host.sets.isEmpty, "a read sends nothing back")

    store.setMusic(.most)
    #expect(store.settings.music == .most, "at once")
    #expect(applied == [.little, .most])
    await phoneEventually("written") { host.sets.count == 1 }
    let set = try #require(host.sets.first)
    #expect(set.music == "most" && set.voiceID == "JBFqnCBsd6RMkjVDRZzb" && set.voiceName == "George", "all three")

    let emma = PhoneVoice(voiceID: Limits.voiceDefaultID, name: "Emma", description: "", preview: "")
    store.choose(emma)
    await phoneEventually("written again") { host.sets.count == 2 }
    #expect(host.sets.last?.music == "most" && host.sets.last?.voiceID == Limits.voiceDefaultID && host.sets.last?.voiceName == "Emma")
    store.choose(emma)
    try await Task.sleep(for: .milliseconds(20))
    #expect(host.sets.count == 2, "the same voice again writes nothing")

    // Each ready reads again.
    let reads = host.commands.filter { if case .readVoiceSettings = $0 { true } else { false } }.count
    await store.connected()
    #expect(host.commands.filter { if case .readVoiceSettings = $0 { true } else { false } }.count == reads + 1)

    // A refusal says why. The host cannot say what it holds either: the
    // settings of before the change come back.
    host.answer = { body in
        var error = BNError()
        error.code = .invalidArgument
        error.message = "voice_name is empty."
        return .error(error)
    }
    store.setMusic(.keep)
    await phoneEventually("refused") { store.failure == "voice_name is empty." }
    await phoneEventually("the step of before") { store.settings.music == .most }
    #expect(applied.last == .most, "the sound takes the step back too")

    // Not ready: the sheet is dimmed and nothing is sent.
    host.ready = false
    let count = host.commands.count
    store.setMusic(.little)
    await store.connected()
    #expect(host.commands.count == count && store.settings.music == .most)

    // The music step reaches the sound of a talk that runs, at once.
    host.ready = true
    host.answer = { body in
        if case .setVoiceSettings(let set) = body { return .voiceSettings(a1101_stored(set.music, set.voiceID, set.voiceName)) }
        return A1101Host.lists(body)
    }
    let sound = A1101Sound()
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let ideas = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    let talk = VoiceTalk(store: ideas, settings: store, permission: { true }, makeSound: { sound })
    _ = await a1101_running(talk, host)
    store.setMusic(.little)
    #expect(sound.music == [.little])
    talk.stop()
}

@MainActor @Test func a1101_aRefusedChangeShowsWhatTheHostHolds() async throws {
    let host = A1101Host()
    host.answer = { body in
        switch body {
        case .readVoiceSettings: return .voiceSettings(a1101_stored("little", "JBFqnCBsd6RMkjVDRZzb", "George"))
        case .setVoiceSettings:
            var error = BNError()
            error.code = .invalidArgument
            error.message = "voice_id is not printable ASCII."
            return .error(error)
        default: return nil
        }
    }
    let store = VoiceSettingsStore(host: host.seam, defaults: .standard)
    await store.connected()
    let emma = PhoneVoice(voiceID: Limits.voiceDefaultID, name: "Emma", description: "", preview: "")
    store.choose(emma)
    #expect(store.settings.voiceName == "Emma", "shown at once")
    await phoneEventually("refused") { store.failure != nil }
    await phoneEventually("read again") { store.settings.voiceName == "George" }
    #expect(store.settings == PhoneVoiceSettings(music: .little, voiceID: "JBFqnCBsd6RMkjVDRZzb", voiceName: "George", stored: true))
    #expect(IdeasVoiceValues(voiceName: store.settings.voiceName, music: store.settings.music).text == "Voice: George · music lower it a little")
}

@MainActor @Test func a1101_anOlderAnswerNeverOverwritesANewerChange() async throws {
    let host = A1101Host()
    host.answer = { body in
        switch body {
        case .readVoiceSettings: return .voiceSettings(a1101_stored("little", "JBFqnCBsd6RMkjVDRZzb", "George"))
        case .setVoiceSettings(let set): return .voiceSettings(a1101_stored(set.music, set.voiceID, set.voiceName))
        default: return nil
        }
    }
    let store = VoiceSettingsStore(host: host.seam, defaults: .standard)
    await store.connected()

    // A read whose answer comes after a change.
    host.hold = { if case .readVoiceSettings = $0 { true } else { false } }
    let reading = Task { await store.connected() }
    await phoneEventually("the read waits") { host.holding == 1 }
    host.hold = { _ in false }
    store.setMusic(.most)
    await phoneEventually("the change is stored") { host.sets.count == 1 }
    host.release()
    await reading.value
    #expect(store.settings.music == .most, "the read was asked before the change")

    // The move of the old step, answered after a change.
    let suite = "a1101.\(BastionID.make())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("keep", forKey: MusicDuck.key)
    let fresh = A1101Host()
    fresh.answer = { body in
        switch body {
        case .readVoiceSettings: return .voiceSettings(a1101_stored("more", Limits.voiceDefaultID, "Emma", stored: false))
        case .setVoiceSettings(let set): return .voiceSettings(a1101_stored(set.music, set.voiceID, set.voiceName))
        default: return nil
        }
    }
    fresh.hold = { if case .setVoiceSettings = $0 { true } else { false } }
    let moving = VoiceSettingsStore(host: fresh.seam, defaults: defaults)
    let connecting = Task { await moving.connected() }
    await phoneEventually("the move waits") { fresh.holding == 1 }
    #expect(moving.settings.music == .keep, "the old step shows at once")
    fresh.hold = { _ in false }
    moving.choose(PhoneVoice(voiceID: "JBFqnCBsd6RMkjVDRZzb", name: "George", description: "", preview: ""))
    await phoneEventually("the choice is stored") { fresh.sets.count == 2 }
    #expect(fresh.sets.last?.music == "keep", "the change carries the old step")
    fresh.release()
    await connecting.value
    #expect(moving.settings.voiceName == "George" && moving.settings.music == .keep)
    #expect(defaults.string(forKey: MusicDuck.key) == nil)
}

@MainActor @Test func a1101_theMusicStepOfVersionOneMovesToTheHostOnce() async throws {
    let suite = "a1101.\(BastionID.make())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("keep", forKey: MusicDuck.key)
    let host = A1101Host()
    var held = a1101_stored(Limits.voiceDefaultMusic, Limits.voiceDefaultID, Limits.voiceDefaultName, stored: false)
    host.answer = { body in
        switch body {
        case .readVoiceSettings: return .voiceSettings(held)
        case .setVoiceSettings(let set):
            held = a1101_stored(set.music, set.voiceID, set.voiceName)
            return .voiceSettings(held)
        default: return nil
        }
    }
    let store = VoiceSettingsStore(host: host.seam, defaults: defaults)
    await store.connected()
    let moved = try #require(host.sets.first)
    #expect(host.sets.count == 1)
    #expect(moved.music == "keep" && moved.voiceID == Limits.voiceDefaultID && moved.voiceName == Limits.voiceDefaultName, "with the defaults for the rest")
    #expect(defaults.string(forKey: MusicDuck.key) == nil, "the phone forgets it")
    #expect(store.settings.music == .keep && store.settings.stored)

    // Never again: the host has it now.
    await store.connected()
    #expect(host.sets.count == 1)

    // A host with nothing stored and a phone with no old step: nothing is sent.
    let empty = A1101Host()
    empty.answer = { _ in .voiceSettings(a1101_stored("more", Limits.voiceDefaultID, "Emma", stored: false)) }
    let fresh = VoiceSettingsStore(host: empty.seam, defaults: defaults)
    await fresh.connected()
    #expect(empty.sets.isEmpty && fresh.settings == .defaults)

    // A move that fails keeps the old step for the next connection.
    let suite2 = "a1101.\(BastionID.make())"
    let kept = try #require(UserDefaults(suiteName: suite2))
    defer { kept.removePersistentDomain(forName: suite2) }
    kept.set("most", forKey: MusicDuck.key)
    let refusing = A1101Host()
    refusing.answer = { body in
        if case .readVoiceSettings = body { return .voiceSettings(a1101_stored("more", Limits.voiceDefaultID, "Emma", stored: false)) }
        return nil
    }
    await VoiceSettingsStore(host: refusing.seam, defaults: kept).connected()
    #expect(refusing.sets.count == 1 && kept.string(forKey: MusicDuck.key) == "most")
}

@MainActor @Test func a1101_theVoicesAndTheVoiceRow() async throws {
    let host = A1101Host()
    host.answer = { body in
        guard case .listVoices = body else { return nil }
        var list = BNVoiceList()
        list.voices = FixtureContent.voices
        return .voices(list)
    }
    let store = VoiceSettingsStore(host: host.seam, defaults: .standard)
    await store.loadVoices()
    #expect(store.voicesList == .loaded)
    #expect(store.voices.first == PhoneVoice(voiceID: Limits.voiceDefaultID, name: "Emma", description: "Warm, clear and calm. American English.", preview: ""))
    #expect(IdeasVoiceValues(voiceName: "Emma", music: .more).text == "Voice: Emma · music lower it more")
    #expect(IdeasVoiceValues.standard.text == "Voice: Emma · music lower it more")
    host.answer = { _ in nil }
    await store.loadVoices()
    #expect(store.voices.count == PhoneVoicesSample.voices.count, "a failure keeps the last voices")
}

// MARK: The log

/// A preview that fails carries its address in its error: the log of the
/// voice code says only the domain and the code (the check of
/// `a1001_theVoiceLogNeverHoldsTheSignedAddress`, on the code of version 2).
@Test func a1101_theVoiceLogHoldsNoAddress() throws {
    let address = try #require(URL(string: "https://storage.googleapis.com/eleven-public-prod/premade/voices/x/preview_secret.mp3"))
    let error = URLError(.networkConnectionLost, userInfo: [NSURLErrorFailingURLErrorKey: address, NSURLErrorFailingURLStringErrorKey: address.absoluteString])
    #expect(String(describing: error).contains("preview_secret"))
    let cause = VoiceLog.cause(error)
    #expect(cause == "NSURLErrorDomain -1005")
    #expect(!cause.contains("preview_secret") && !cause.contains("https"))
    // The code of version 1 is gone.
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/BastionPhoneUI/Voice")
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    #expect(!files.contains("VoiceProtocol.swift") && !files.contains("VoiceTools.swift"))
    for file in files where file.hasSuffix(".swift") {
        let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
        #expect(!text.contains("URLSessionWebSocketTask"), "\(file) speaks to ElevenLabs")
    }
}
