import Foundation
import SwiftUI
import Testing

#if os(macOS)
import AppKit
#endif

@testable import BastionKit
@testable import BastionPhoneUI

// Card A2803 (CONTRACTS-28.md 1, 4.1 to 4.3): the mic of the composer of a
// chat on the phone. Its mic is the sound of a talk (a recorder here), its
// words land in the draft of the chat of the tap, a dictation holds the app
// awake as a talk does, the phone has one mic, and the Voice sheet sets the
// speech to text on the ideas host.

/// The permission of the mic, answered when the test says so: until then a
/// dictation stays at its start, with no stream. A question asked after the
/// answer gets it at once.
@MainActor
final class A2803Permission {
    private var waiting: [CheckedContinuation<Bool, Never>] = []
    private var answered: Bool?

    func ask() async -> Bool {
        if let answered { return answered }
        return await withCheckedContinuation { waiting.append($0) }
    }

    func answer(_ granted: Bool) {
        answered = granted
        let open = waiting
        waiting = []
        for continuation in open { continuation.resume(returning: granted) }
    }
}

/// The drafts of a composer, as the `@State` of its view holds them.
@MainActor
final class A2803Drafts {
    var composer = ChatComposer()

    func target(_ chat: String) -> DictationTarget {
        ChatComposer.dictationTarget(chat: chat, in: Binding(get: { self.composer }, set: { self.composer = $0 }))
    }
}

/// A talk on a recorded ideas host, and the dictation of the app beside it.
@MainActor
private func a2803_parts(
    _ host: A1101Host, permission: @escaping @MainActor () async -> Bool = { true }, mic: A1101Sound = A1101Sound()
) throws -> (VoiceTalk, Dictation, IdeasStore, PhoneTempFolder) {
    let temp = try PhoneTempFolder().make()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    let talk = VoiceTalk(store: store, permission: { true }, makeSound: { A1101Sound() })
    let dictation = PhoneRoot.dictation(of: talk, permission: permission, makeSound: { _ in mic })
    return (talk, dictation, store, temp)
}

private func a2803_event(_ handle: UInt32, _ fill: (inout BNTalkEvent) -> Void) -> BNHostMessage {
    var message = BNHostMessage()
    message.talkEvent.handle = handle
    fill(&message.talkEvent)
    return message
}

private func a2803_line(_ handle: UInt32, seq: UInt32, _ who: String, _ text: String) -> BNHostMessage {
    a2803_event(handle) { event in
        var line = BNTalkLine()
        line.seq = seq
        line.who = who
        line.text = text
        line.part = 1
        event.line = line
    }
}

// MARK: The mic (4.3)

@MainActor @Test func a2803_theMicIsTheSoundOfATalkAndACallEndsItAsDone() throws {
    var step = MusicDuck.little
    var made: [MusicDuck] = []
    let sounds = [A1101Sound(), A1101Sound(), A1101Sound()]
    let mic = DictationSound(music: { step }) { music in
        made.append(music)
        return sounds[made.count - 1]
    }
    var ends: [String?] = []

    try mic.start(chunk: { _ in }, ended: { ends.append($0) })
    #expect(made == [.little], "the music step of the voice settings")
    #expect(sounds[0].formats?.input == .standard && sounds[0].formats?.output == .standard, "16 kHz, 100 ms a piece")
    mic.setMusic(.most)
    #expect(sounds[0].music == [.most], "a new step applies at once")
    // A call: the words until then come, as with ✓.
    sounds[0].ended?(.interrupted)
    #expect(ends == [nil])

    // Each start reads the step of now. Any other end of the sound is its line.
    step = .keep
    try mic.start(chunk: { _ in }, ended: { ends.append($0) })
    #expect(made == [.little, .keep])
    sounds[1].ended?(.failed("The sound stopped when the audio route changed. Tap the mic again."))
    #expect(ends == [nil, "The sound stopped when the audio route changed. Tap the mic again."])

    // Stop: the sound stops, and it says nothing more.
    try mic.start(chunk: { _ in }, ended: { ends.append($0) })
    mic.stop()
    #expect(sounds[2].stopped)
    sounds[2].ended?(.interrupted)
    #expect(ends.count == 2)

    // A sound that does not start leaves nothing behind.
    let broken = A1101Sound()
    broken.fails = VoiceAudioError.noMicrophone
    let failing = DictationSound(music: { .more }) { _ in broken }
    #expect(throws: VoiceAudioError.self) { try failing.start(chunk: { _ in }, ended: { _ in }) }

    // The sound of the app: the session of a talk, at the step.
    let audio = DictationSound.audio(.more)
    #expect(audio.plan == .talk(.more))
    #expect(audio.plan.category == .playAndRecord && audio.plan.voiceProcessing)
    #expect(audio.plan.options.isSuperset(of: [.mixWithOthers, .allowBluetoothHFP]))
    #expect(DictationSound.line(of: .interrupted) == nil)
    #expect(DictationSound.line(of: .failed("The phone gives no microphone.")) == "The phone gives no microphone.")
}

@MainActor @Test func a2803_aMicThatIsRefusedSaysWhyUnderItsChat() async throws {
    let (_, dictation, _, temp) = try a2803_parts(A1101Host(), permission: { false })
    defer { temp.remove() }
    let drafts = A2803Drafts()
    dictation.start(key: "chat-a", target: drafts.target("chat-a"), connect: { nil })
    await phoneEventually("refused") { dictation.phase == .idle }
    #expect(dictation.failure(of: "chat-a") == "Bastion needs the microphone. Turn it on in Settings, Privacy, Microphone.")
    #expect(dictation.failure(of: "chat-b") == nil)
}

// MARK: The words in the chat of the tap (4.1, 4.2)

@MainActor @Test func a2803_theWordsGoIntoTheDraftOfTheChatOfTheTap() async throws {
    let phone = PhoneTestHost()
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: phone, keys: keys)
    try folder.records.save([record])
    let model = phoneModel(folder, host: phone, keys: keys)
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    let mic = A1101Sound()
    let ideasHost = A1101Host()
    ideasHost.answer = { body in
        guard case .setVoiceSettings(let set) = body else { return A1101Host.lists(body) }
        var settings = BNVoiceSettings()
        (settings.music, settings.voiceID, settings.voiceName, settings.stored) = (set.music, set.voiceID, set.voiceName, true)
        return .voiceSettings(settings)
    }
    let (talk, dictation, _, temp) = try a2803_parts(ideasHost, mic: mic)
    defer { temp.remove() }
    let actions = PhoneRoot.chatActions(
        of: model, recordID: record.id, back: {}, openTerminal: {}, dictation: dictation, talking: { talk.isRunning })
    var values = ChatValues.sample
    values.chatID = "chat-a"
    let drafts = A2803Drafts()
    drafts.composer.edit("Fix the build.", chat: "chat-a")

    // The mic of chat-a: `dictate:<new id>` on the connection of its host.
    #expect(ChatScreen.micOff(values: values, actions: actions) == nil)
    ChatScreen.dictate(values: values, actions: actions, target: drafts.target("chat-a"))
    #expect(dictation.key == "chat-a")
    await phoneEventually("subscribed") { await phone.subscribes.contains { $0.hasPrefix("dictate:") } }
    let stream = try #require(await phone.subscribes.first { $0.hasPrefix("dictate:") })
    #expect(BastionID.isValid(String(stream.dropFirst("dictate:".count))))
    let handle = try #require(await phone.handles.values.compactMap { $0[stream] }.first)
    var reset = BNHostMessage()
    reset.resumeReset.handle = handle
    reset.resumeReset.talk = BNTalkReset()
    try await phone.push(reset)
    await phoneEventually("listening") { dictation.phase == .listening }

    // The mic goes up as talk_audio, from the audio thread.
    let chunk = try #require(mic.chunk)
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
        DispatchQueue.global().async {
            chunk(Data(repeating: 1, count: 3200))
            done.resume()
        }
    }
    await phoneEventually("the piece reached the host") {
        await phone.messages.contains { if case .talkAudio(let audio)? = $0.body { audio.pcm.count == 3200 } else { false } }
    }

    // The owner lowers his music more in the Voice sheet: the mic takes it at once.
    talk.settings.setMusic(.most)
    #expect(mic.music == [.most])

    // Another chat comes on screen and the owner types there: the words
    // still go to chat-a, where the tap was.
    drafts.composer.edit("Another chat", chat: "chat-b")
    try await phone.push(a2803_line(handle, seq: 1, "partial", "and the tests"))
    await phoneEventually("the partial words") { drafts.composer.text(of: "chat-a") == "Fix the build. and the tests" }
    #expect(drafts.composer.text(of: "chat-b") == "Another chat")
    // While it runs, the mic of chat-b is off: one dictation at a time.
    var other = values
    other.chatID = "chat-b"
    #expect(ChatScreen.micOff(values: other, actions: actions) == "Off while you dictate in another chat.")

    // ✓, as the composer does when the chat changes: the mic stops, done goes up.
    dictation.finish()
    #expect(dictation.phase == .finishing && mic.stopped)
    await phoneEventually("done") {
        await phone.messages.contains { if case .talkAudio(let audio)? = $0.body { audio.pcm.isEmpty } else { false } }
    }
    try await phone.push(a2803_line(handle, seq: 1, "owner", "And the tests."))
    try await phone.push(a2803_event(handle) { $0.ended.reason = .stopped })
    await phoneEventually("ended") { dictation.phase == .idle }
    #expect(drafts.composer.text(of: "chat-a") == "Fix the build. And the tests.")
    #expect(drafts.composer.text(of: "chat-b") == "Another chat")
    #expect(dictation.failure == nil)
    #expect(ChatScreen.micOff(values: other, actions: actions) == nil)
    await model.stop()
}

@MainActor @Test func a2803_cancelGivesTheChatOfTheTapItsTextBack() async throws {
    let gate = A2803Permission()
    let (_, dictation, _, temp) = try a2803_parts(A1101Host(), permission: { await gate.ask() })
    defer { temp.remove() }
    let drafts = A2803Drafts()
    drafts.composer.edit("Keep this", chat: "chat-a")
    dictation.start(key: "chat-a", target: drafts.target("chat-a"), connect: { nil })
    drafts.composer.edit("Typed meanwhile", chat: "chat-b")
    dictation.cancel()
    #expect(drafts.composer.text(of: "chat-a") == "Keep this")
    #expect(drafts.composer.text(of: "chat-b") == "Typed meanwhile")
    #expect(dictation.phase == .idle && dictation.failure == nil)
    gate.answer(true)
}

@MainActor @Test func a2803_aFailureShowsUnderItsChatUntilTheNextEditOrDictation() {
    var composer = ChatComposer()
    composer.edit("Fix the build.", chat: "a")
    composer.dictationFailed(chat: "a", "OpenRouter has no credits left.")
    #expect(composer.dictationFailure(chat: "a") == "OpenRouter has no credits left.")
    #expect(composer.dictationFailure(chat: "b") == nil)
    #expect(composer.text(of: "a") == "Fix the build.", "the words stay")
    composer.edit("Fix the build!", chat: "a")
    #expect(composer.dictationFailure(chat: "a") == nil, "an edit takes the line away")
    composer.dictationFailed(chat: "a", "OpenRouter refused its key.")
    composer.dictationStarted(chat: "a")
    #expect(composer.dictationFailure(chat: "a") == nil, "so does the next dictation")
}

@MainActor @Test func a2803_theMicIsOffWhileTheComposerIsOff() async throws {
    let gate = A2803Permission()
    let (_, dictation, _, temp) = try a2803_parts(A1101Host(), permission: { await gate.ask() })
    defer { temp.remove() }
    var actions = ChatActions.none
    #expect(ChatScreen.micOff(values: .sample, actions: actions) != nil, "no dictation: the mic only shows")
    actions.dictation = dictation
    var values = ChatValues.sample
    #expect(ChatScreen.micOff(values: values, actions: actions) == nil)
    values.catchingUp = true
    #expect(ChatScreen.micOff(values: values, actions: actions) == "Off while the chat catches up.")
    let drafts = A2803Drafts()
    ChatScreen.dictate(values: values, actions: actions, target: drafts.target(values.chatID))
    #expect(dictation.phase == .idle)
    values.catchingUp = false
    values.hostRow = PairedHostRow(recordID: "r", name: "Home Mac", row: .unreachable)
    #expect(ChatScreen.micOff(values: values, actions: actions) == "Off until Home Mac is connected.")
    // A chat whose host has no connection: the line says so under its text.
    values.hostRow = nil
    ChatScreen.dictate(values: values, actions: actions, target: drafts.target(values.chatID))
    gate.answer(true)
    await phoneEventually("ended") { dictation.phase == .idle }
    #expect(dictation.failure(of: values.chatID) == "No connection to the host of this chat.")
}

// MARK: One mic (4.3)

@MainActor @Test func a2803_oneMicForTheTalkAndTheComposer() async throws {
    let host = A1101Host()
    let gate = A2803Permission()
    let (talk, dictation, store, temp) = try a2803_parts(host, permission: { await gate.ask() })
    defer { temp.remove() }
    var actions = ChatActions.none
    actions.dictation = dictation
    actions.talking = { talk.isRunning }
    let values = ChatValues.sample
    let drafts = A2803Drafts()

    // A talk runs: the mic of the composer is off, and a tap does nothing.
    talk.start()
    await phoneEventually("the talk is subscribed") { host.lines.count == 1 }
    host.last?.reset()
    await phoneEventually("the talk runs") { talk.phase == .talking }
    #expect(ChatScreen.micOff(values: values, actions: actions) == "Off while a talk runs.")
    ChatScreen.dictate(values: values, actions: actions, target: drafts.target(values.chatID))
    #expect(dictation.phase == .idle)
    talk.stop()
    #expect(ChatScreen.micOff(values: values, actions: actions) == nil)

    // A dictation runs: Talk and Resume do nothing, and both are dimmed.
    ChatScreen.dictate(values: values, actions: actions, target: drafts.target(values.chatID))
    #expect(dictation.isRunning && dictation.key == values.chatID)
    talk.start()
    talk.resume(talkID: BastionID.make(), title: "Pricing")
    try await Task.sleep(for: .milliseconds(20))
    #expect(talk.phase == .idle && host.talkIDs.count == 1)
    let dimmed = PhoneRoot.ideasValues(ideas: store, talk: talk, hosts: [], now: Date(), dictating: dictation.isRunning)
    #expect(!dimmed.talk.available)
    #expect(dimmed.talk.unavailable == "Talk is off while you dictate in a chat.")
    #expect(PhoneRoot.talkResume(ideas: store, talk: talk, dictating: dictation.isRunning) == .dictating)
    // A preview of a voice plays mixed in the sound of the dictation.
    #expect(talk.settings.talking())

    // ✕: Talk is back.
    dictation.cancel()
    #expect(!talk.settings.talking())
    #expect(PhoneRoot.ideasValues(ideas: store, talk: talk, hosts: [], now: Date(), dictating: dictation.isRunning).talk.available)
    talk.start()
    await phoneEventually("a second talk") { host.lines.count == 2 }
    talk.stop()
    gate.answer(true)
}

// MARK: Background and lock screen (4.3)

@MainActor @Test func a2803_aDictationKeepsTheConnectionsInTheBackgroundUntilItEnds() async throws {
    let phone = PhoneTestHost()
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    try folder.records.save([try await pairedRecord(host: phone, keys: keys)])
    let life = FakeLife()
    let model = phoneModel(folder, host: phone, keys: keys, life: life)
    let gate = A2803Permission()
    let (talk, dictation, _, temp) = try a2803_parts(A1101Host(), permission: { await gate.ask() })
    defer { temp.remove() }
    let clock = A721Clock()
    let runner = Task { await AppLife(model: model, keep: 0.3, wait: clock.wait, talk: PhoneMicUses([talk, dictation])).run() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }

    // The mic of a composer runs (here it still waits for the question of the mic).
    let drafts = A2803Drafts()
    dictation.start(key: "chat-a", target: drafts.target("chat-a"), connect: { nil })
    #expect(dictation.isRunning)
    life.send(.background)
    await phoneEventually("a background task") { life.begun == 1 }
    try await Task.sleep(for: .milliseconds(30))
    #expect(clock.waiting == 0, "no keep while the dictation runs")
    // iOS ends the task: the sound of the dictation holds the app, nothing stops.
    life.expireNow()
    await phoneEventually("the task ended") { life.ended == 1 }
    try await Task.sleep(for: .milliseconds(30))
    #expect(model.hosts.first?.state == .ready, "the connection lives while the dictation runs")

    // ✓ ends it: the keep starts now, on a new task.
    dictation.finish()
    #expect(!dictation.isRunning)
    await phoneEventually("the keep waits") { clock.waiting == 1 }
    #expect(life.begun == 2)
    #expect(model.hosts.first?.state == .ready)
    clock.fire()
    await phoneEventually("stopped after the keep") { model.hosts.first?.state == .disconnected }
    await phoneEventually("the task ended after the stop") { life.ended == 2 }
    gate.answer(true)
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a2803_theTalkAndTheDictationAreIdleOnceBothAre() async throws {
    let host = A1101Host()
    let gate = A2803Permission()
    let (talk, dictation, _, temp) = try a2803_parts(host, permission: { await gate.ask() })
    defer { temp.remove() }
    let uses = PhoneMicUses([talk, dictation])
    var idle = 0
    uses.onIdle { idle += 1 }
    #expect(idle == 1 && !uses.isRunning, "at once when nothing runs")

    talk.start()
    #expect(uses.isRunning)
    uses.onIdle { idle += 1 }
    // The dictation starts before the talk ends (no composer between them here).
    let drafts = A2803Drafts()
    dictation.start(key: "chat-a", target: drafts.target("chat-a"), connect: { nil })
    talk.stop()
    #expect(idle == 1 && uses.isRunning, "the dictation still runs")
    dictation.cancel()
    #expect(idle == 2 && !uses.isRunning)
    gate.answer(true)
}

// MARK: The setting (1)

@MainActor @Test func a2803_theDictationSettingIsReadAndChangedOnTheIdeasHost() async throws {
    let mai = "openrouter:microsoft/mai-transcribe-2"
    let gpt = "openrouter:openai/gpt-transcribe"
    let host = A1101Host()
    var held = PhoneDictationSample.agent(dictation: "")
    host.answer = { body in
        switch body {
        case .readVoiceAgent:
            return .voiceAgent(held)
        case .setVoiceAgent(let set) where set.dictation == gpt:
            var error = BNError()
            error.code = .invalidArgument
            error.message = "GPT Transcribe is not offered now."
            return .error(error)
        case .setVoiceAgent(let set):
            held = PhoneDictationSample.agent(dictation: set.dictation)
            return .voiceAgent(held)
        default:
            return A1101Host.lists(body)
        }
    }
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let ideas = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    let talk = VoiceTalk(store: ideas, permission: { true }, makeSound: { A1101Sound() })
    let store = talk.settings
    let sets: () -> [BNSetVoiceAgent] = {
        host.commands.compactMap { if case .setVoiceAgent(let set) = $0 { return set } else { return nil } }
    }

    // The sheet opens: read_voice_agent on the ideas host.
    #expect(store.dictationList == .notLoaded)
    await PhoneRoot.voiceSheetActions(talk: talk).loadDictation()
    #expect(host.commands.contains { if case .readVoiceAgent = $0 { true } else { false } })
    var values = PhoneRoot.voiceSheetValues(talk: talk, ideas: ideas)
    #expect(values.dictationList == .loaded)
    #expect(values.dictation.inUse?.id == "azure", "an empty choice is the first of the menu")
    #expect(values.dictation.groups.map(\.name) == ["Microsoft Azure", "OpenRouter"])
    #expect(values.dictation.groups.map(\.choices.count) == [1, 6])
    #expect(values.dictation.inUse?.noteLine == "Words as you speak, English and French, about $1 an hour")

    // A tap: shown at once, then set_voice_agent with the dictation alone.
    PhoneRoot.voiceSheetActions(talk: talk).chooseDictation(mai)
    #expect(store.dictation.inUse?.id == mai)
    await phoneEventually("stored") { held.dictation == mai }
    let set = try #require(sets().first)
    #expect(set.hasDictation && set.dictation == mai)
    #expect(!set.hasEars && !set.hasBrain && !set.hasPrompt, "nothing else of the voice agent changes")
    await phoneEventually("the answer applied") { store.dictation.chosen == mai }

    // The same choice again, or one off the menu, sends nothing.
    store.chooseDictation(mai)
    store.chooseDictation("openrouter:nobody/nothing")
    try await Task.sleep(for: .milliseconds(20))
    #expect(sets().count == 1)

    // A refusal says why, and the menu goes back to what it was.
    store.chooseDictation(gpt)
    #expect(store.dictation.inUse?.id == gpt)
    await phoneEventually("refused") { store.failure != nil }
    #expect(store.failure == "GPT Transcribe is not offered now.")
    #expect(store.dictation.inUse?.id == mai)
    values = PhoneRoot.voiceSheetValues(talk: talk, ideas: ideas)
    #expect(values.failure == "GPT Transcribe is not offered now." && values.dictation.inUse?.id == mai)

    // Not ready: nothing is read or sent; the last menu stays.
    host.ready = false
    let before = host.commands.count
    store.chooseDictation("azure")
    await store.loadDictation()
    #expect(host.commands.count == before)
    #expect(store.dictation.inUse?.id == mai && store.dictationList == .loaded)

    // A host with no provider: an empty menu.
    host.ready = true
    held = BNVoiceAgent()
    await store.loadDictation()
    #expect(store.dictation.choices.isEmpty && store.dictation.inUse == nil && store.dictationList == .loaded)
}

// MARK: The look (4.2)

@Test func a2803_theTimeAndWhatVoiceOverSays() {
    #expect(DictationBar.time(0) == "0:00")
    #expect(DictationBar.time(12) == "0:12")
    #expect(DictationBar.time(65) == "1:05")
    #expect(DictationBar.time(600) == "10:00")
    #expect(DictationBar.spoken(0) == "Listening, 0 seconds")
    #expect(DictationBar.spoken(1) == "Listening, 1 second")
    #expect(DictationBar.spoken(12) == "Listening, 12 seconds")
    #expect(DictationBar.spoken(60) == "Listening, 1 minute")
    #expect(DictationBar.spoken(125) == "Listening, 2 minutes 5 seconds")
    let start = Date(timeIntervalSince1970: 1_000)
    #expect(DictationBar.seconds(from: start, to: start.addingTimeInterval(12.9)) == 12)
    #expect(DictationBar.seconds(from: nil, to: start) == 0)
    #expect(DictationBar.seconds(from: start, to: start.addingTimeInterval(-3)) == 0)
}

@MainActor @Test func a2803_theBarsOfTheLevel() {
    typealias Z = PhoneTheme.Composer
    #expect(DictationWave.height(of: 0) == Z.waveLow, "silence is a dot")
    #expect(DictationWave.height(of: Z.waveQuiet) == Z.waveLow)
    #expect(DictationWave.height(of: 1) == Z.waveHigh)
    #expect(DictationWave.height(of: 0.5) > Z.waveLow && DictationWave.height(of: 0.5) < Z.waveHigh)
    #expect(DictationWave.height(of: 0.6) > DictationWave.height(of: 0.5))
    let padded = DictationWave.padded([0.5, 0.7])
    #expect(padded.count == Z.waveBars && padded.suffix(2) == [0.5, 0.7] && padded.first == 0)
    #expect(DictationWave.padded(Array(repeating: 0.4, count: Z.waveBars + 5)).count == Z.waveBars)
}

#if os(macOS)
/// The pictures of the mic: the row of a dictation has ✓ in the place of
/// Send, and the line of a failure is drawn in `del`.
@MainActor @Test func a2803_thePicturesOfTheMic() throws {
    for screen in [PhoneScreen.chatDictating, .chatTranscribing, .chatDictateError] {
        #expect(PhoneDictationSample.picture(of: screen) != nil, "\(screen)")
        let bitmap = try #require(NSBitmapImageRep(data: try PhoneSnapshot.png(of: screen)))
        #expect(bitmap.pixelsWide == 1206 && bitmap.pixelsHigh == 2622, "\(screen) is as large as the phone")
        expectThemePicture(bitmap, "\(screen)")
        // The line of the failure, in `del`, only in the picture of a failure.
        let red = a2803_pixels(bitmap, near: drawnColor(PhoneTheme.Color.del))
        #expect(screen == .chatDictateError ? red > 1_000 : red < 50, "\(screen) has \(red) pixels of del")
    }
    #expect(PhoneDictationSample.picture(of: .chat) == nil)
    #expect(PhoneRoot.path(for: ["--screen", "chat-dictating"]) == [.chat(PhoneSample.chatWorkspace.id)])
}

/// The pixels of the composer (the lowest 200 points) near `color`.
@MainActor private func a2803_pixels(_ bitmap: NSBitmapImageRep, near color: (r: Int, g: Int, b: Int)) -> Int {
    let top = bitmap.pixelsHigh - Int(200 * PhoneSnapshot.scale)
    var count = 0
    for y in stride(from: top, to: bitmap.pixelsHigh, by: 2) {
        for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
            guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            let drawn = (r: Int(pixel.redComponent * 255), g: Int(pixel.greenComponent * 255), b: Int(pixel.blueComponent * 255))
            if phoneNear(drawn, color, 8) { count += 1 }
        }
    }
    return count
}
#endif
