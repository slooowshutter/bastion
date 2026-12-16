import AVFoundation
import Foundation
import Observation
import BastionKit
import os

// Card A1101 (CONTRACTS-11.md 7.1, 7.2 and 7.4). One talk with the voice
// agent, version 2: the phone is a mic, a speaker and a screen. Talk
// subscribes `talk:<new id>` on the connection of the ideas host, Resume
// `talk:<its id>`; the host runs the agent and its tools, stores every line,
// and sends back the agent's audio, the lines, the interruptions, the ideas
// it saved and the end. The phone never speaks to ElevenLabs.

let voiceLog = Logger(subsystem: "com.marclamy.bastion", category: "voice")

/// What the log of the voice code says of an error.
enum VoiceLog {
    /// Only the domain and the code of `error`. Never its description: the
    /// description of a `URLError` holds the address that failed (a preview
    /// of a voice, or once the signed address of a talk), and what a host
    /// answers may quote what was said. No log of the voice code holds them.
    static func cause(_ error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }
}

/// Where a talk stands.
enum VoiceTalkPhase: Equatable, Sendable {
    /// No talk: the Talk button.
    case idle
    /// Talk was tapped: the mic and the host's answer are on their way.
    case connecting
    /// The agent listens and speaks.
    case talking
}

/// How the last talk ended, when it was not Stop (7.2).
enum VoiceTalkEnd: Equatable, Sendable {
    /// The agent ended it: `end_call`, its silence or its time limit.
    case agent
    /// The connection of the phone ended, or left `ready`, during the talk.
    case lost
    /// Another talk started or resumed on the host.
    case replaced
    /// The engine of the host stopped.
    case hostRestarted
    /// A call, or another app that took the sound.
    case interrupted
    /// Anything else, in one line: the host's message, the mic.
    case failed(String)

    /// The end that the host told, or nil for Stop.
    init?(_ ended: BNTalkEnded) {
        switch ended.reason {
        case .agent: self = .agent
        case .phoneLost: self = .lost
        case .replaced: self = .replaced
        case .engineStopped: self = .hostRestarted
        case .elevenlabsLost:
            self = .failed(ended.message.isEmpty ? "The connection to the voice agent was lost." : ended.message)
        case .failed: self = .failed(ended.message.isEmpty ? "The talk failed." : ended.message)
        case .stopped: return nil
        // A reason this build does not know still ends the talk with a line.
        case .unspecified, .UNRECOGNIZED: self = .failed("The talk ended.")
        }
    }

    /// The line under the Talk button; `host` is the name of the ideas host.
    func text(host: String) -> String {
        let name = host.isEmpty ? "your Mac" : host
        switch self {
        case .agent: return "The voice agent ended the talk."
        case .lost: return "Lost \(name). Everything said until then is saved."
        case .replaced: return "Another talk started."
        case .hostRestarted: return "\(name) restarted. Everything said until then is saved."
        case .interrupted: return "A call ended the talk. Everything said until then is saved."
        case .failed(let reason): return reason
        }
    }

    var isError: Bool {
        if case .failed = self { return true }
        return false
    }
}

@MainActor
@Observable
final class VoiceTalk {
    private(set) var phase = VoiceTalkPhase.idle
    private(set) var startedAt: ContinuousClock.Instant?
    private(set) var isMuted = false
    private(set) var savedIdeaID: String?
    /// The lines of the talk on screen, or of the last one, by `seq`: a
    /// correction replaces its line.
    private(set) var lines: [PhoneTalkLine] = []
    /// How the last talk ended, when it was not Stop.
    private(set) var end: VoiceTalkEnd?
    /// The talk on screen, or the last one; nil before the first.
    private(set) var talkID: String?
    /// The title of a talk that was resumed: the panel shows it while it runs.
    private(set) var title: String?
    /// The talk was asked of the host: every end line but the one of the
    /// microphone's permission gets Resume, which takes it up again or
    /// tries it once more (7.2).
    private(set) var resumable = false

    @ObservationIgnored let store: IdeasStore
    /// The voice settings of the host: the music step of the sound (7.5).
    @ObservationIgnored let settings: VoiceSettingsStore
    @ObservationIgnored private let permission: @MainActor () async -> Bool
    @ObservationIgnored private let makeSound: (@MainActor () -> any VoiceSound)?

    private var number = 0
    private var talkOwner: Int?
    @ObservationIgnored private var input: TalkInput?
    @ObservationIgnored private var link: TalkLink?
    @ObservationIgnored private var sound: (any VoiceSound)?
    @ObservationIgnored private var whenIdle: [@MainActor () -> Void] = []
    /// A shortcut can arrive before the first scene or its connection.
    private(set) var shortcutHostID: String?
    @ObservationIgnored private var shortcutTimeout: Task<Void, Never>?
    typealias ActivityUpdate = @MainActor (VoiceActivityState?) -> Void
    @ObservationIgnored private var activity: ActivityUpdate?
    var hasVoiceActivity: Bool { activity != nil }
    var shortcutToShow: String? {
        guard isRunning, hasVoiceActivity || shortcutHostID != nil else { return nil }
        return talkID
    }
    /// Part 28 (CONTRACTS-28.md 4.3): a dictation holds the mic. Talk and
    /// Resume do nothing then: one mic.
    @ObservationIgnored var micInUse: @MainActor () -> Bool = { false }

    /// - `settings`: the voice settings of the host; a new store on the
    ///   host of `store` when not given.
    /// - `permission`: asks for the mic once; false when the owner refused.
    /// - `makeSound`: the sound of one talk; `VoiceAudio` at the music step
    ///   of the settings when not given.
    init(
        store: IdeasStore, settings: VoiceSettingsStore? = nil,
        permission: @escaping @MainActor () async -> Bool = VoiceTalk.microphonePermission,
        makeSound: (@MainActor () -> any VoiceSound)? = nil
    ) {
        self.store = store
        self.settings = settings ?? VoiceSettingsStore(host: store.host)
        self.permission = permission
        self.makeSound = makeSound
        self.settings.talking = { [weak self] in self?.phase != .idle }
        self.settings.musicChanged = { [weak self] music in self?.sound?.setMusic(music) }
    }

    /// A talk runs or starts: the app keeps its connections in the
    /// background (7.4).
    var isRunning: Bool { phase != .idle }

    /// Resume keeps the host's talk ID but always has fresh controls.
    var lastPart: Int? { talkOwner == store.x.hostVersion ? number : nil }
    var part: Int? { isRunning ? lastPart : nil }

    /// The talk until now, one "Owner: …" or "Agent: …" line for each.
    var transcript: [String] { lines.map(\.spoken) }

    /// Talk: a new talk. Nothing while one runs, while the ideas host is
    /// not ready (the button is dimmed, 7.3), or while a dictation runs.
    func start() {
        begin(talkID: BastionID.make(), title: nil)
    }

    /// Resume: a new part of a past talk (7.7). Its title shows on the panel
    /// while it runs; its new lines take the next numbers of the talk.
    func resume(talkID: String, title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        begin(talkID: talkID, title: title.isEmpty ? nil : title)
    }

    /// Stop: the stream is unsubscribed and the sound stops; the lines stay.
    func stop() {
        finish(number, nil)
    }

    private func reserveShortcut(hostID: String?) throws -> String? {
        if isRunning {
            stop()
            return nil
        }
        guard let hostID else { throw VoiceShortcutError(IdeasError.noHost.description) }
        guard !micInUse() else { throw VoiceShortcutError(PhoneRoot.talkWaitsForDictation) }

        // Reserve the same talk as the on-screen button before yielding.
        // A second press can stop it even while the phone is unlocking.
        prepare(talkID: BastionID.make(), title: nil)
        return hostID
    }

    func toggleFromShortcut(hostID: String?, foreground: @MainActor () async throws -> Void) async throws {
        guard let hostID = try reserveShortcut(hostID: hostID) else { return }
        let current = number
        do {
            try await foreground()
            try Task.checkCancellation()
        } catch {
            finish(current, nil)
            throw error
        }
        guard current == number, phase == .connecting else { return }
        shortcutHostID = hostID
        startShortcutTimeout(current)
    }

    func toggleBackgroundShortcut(
        life: AppLife, beginActivity: (@escaping @MainActor () -> Void) throws -> ActivityUpdate
    ) async throws {
        guard let hostID = try reserveShortcut(hostID: life.model.hosts.first?.id) else { return }
        let current = number
        do {
            try Task.checkCancellation()
            activity = try beginActivity { [weak self] in self?.finish(current, nil) }
            // Activate audio inside the recording intent, while iOS grants access.
            // No audio leaves the phone until the Mac accepts this talk.
            do {
                try openSound(current, input: TalkInput(send: nil, metered: true))
            } catch let error as NSError where VoiceAudioError.isStartupError(error) {
                guard current == number, phase == .connecting,
                    let delay = Limits.reconnectDelays.first(where: { $0 > 0 })
                else { throw error }
                voiceLog.notice("retrying shortcut audio: \(VoiceLog.cause(error), privacy: .public)")
                input?.close()
                input = nil
                sound?.stop()
                sound = nil

                // Keep the indicator up while iOS hands off the audio route.
                try await life.wait(delay)
                try Task.checkCancellation()
                guard current == number, phase == .connecting else { return }
                guard life.model.hosts.first?.id == hostID, !micInUse() else {
                    finish(current, nil)
                    return
                }
                try openSound(current, input: TalkInput(send: nil, metered: true), retrying: error)
            }
            guard number == current, phase == .connecting else { return }
            startShortcutTimeout(current)
            await life.startForVoice()
            try Task.checkCancellation()
            guard number == current, phase == .connecting else { return }
            shortcutHostID = hostID
            connectShortcut(on: life.model.hosts.first?.id)
        } catch {
            voiceLog.error("voice shortcut start failed: \(VoiceLog.cause(error), privacy: .public)")
            finish(current, nil)
            throw error
        }
    }

    private func startShortcutTimeout(_ current: Int) {
        shortcutTimeout = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(Limits.voiceStartTimeout))
            } catch is CancellationError {
                return
            } catch {
                voiceLog.error("voice shortcut wait failed: \(VoiceLog.cause(error), privacy: .public)")
            }
            guard let self, self.number == current, self.phase == .connecting else { return }
            self.finish(current, .failed(IdeasError.notConnected(host: self.store.hostName).description))
        }
    }

    /// Either the scene or the background connection can be first to see ready.
    func connectShortcut(on hostID: String?) {
        guard let shortcutHostID, let talkID else { return }
        guard shortcutHostID == hostID, !micInUse() else {
            stop()
            return
        }
        talkOwner = store.x.hostVersion
        guard store.hostReady else { return }
        if hasVoiceActivity {
            self.shortcutHostID = nil
        } else {
            clearShortcut()
        }
        connect(talkID: talkID)
    }

    private func clearShortcut() {
        shortcutTimeout?.cancel()
        shortcutTimeout = nil
        shortcutHostID = nil
    }

    /// Pairing can change while permission or the stream is still pending.
    /// Drop the old part before idle callbacks can start another one.
    func ownerChanged() {
        guard let talkOwner, talkOwner != store.x.hostVersion else { return }
        self.talkOwner = nil
        talkID = nil
        title = nil
        lines = []
        savedIdeaID = nil
        resumable = false
        end = nil
        finish(number, nil)
    }

    func stop(part: Int) {
        guard part == self.part else { return }
        finish(part, nil)
    }

    func takeLevel(part: Int) -> Float {
        guard self.part == part, phase == .talking, !isMuted else { return 0 }
        return input?.takeLevel() ?? 0
    }

    func setMuted(_ muted: Bool, part: Int) {
        guard part == self.part, phase == .talking, isMuted != muted, let input, let sound else { return }
        if !muted {
            // The old converter can hold samples captured during mute.
            do {
                try sound.refreshInput()
            } catch {
                voiceLog.error("the microphone did not restart: \(VoiceLog.cause(error), privacy: .public)")
                finish(part, .failed("The microphone did not restart. Tap Talk again."))
                return
            }
            guard part == self.part, phase == .talking else { return }
        }
        input.setMuted(muted)
        clearShortcut()
        isMuted = muted
        activity?(muted ? .muted : .listening)
    }

    /// `action` runs once when no talk runs: at once when none does.
    func onIdle(_ action: @escaping @MainActor () -> Void) {
        if phase == .idle { action() } else { whenIdle.append(action) }
    }

    private func begin(talkID: String, title: String?) {
        guard phase == .idle, store.hostReady, !micInUse() else { return }
        prepare(talkID: talkID, title: title)
        talkOwner = store.x.hostVersion
        connect(talkID: talkID)
    }

    private func prepare(talkID: String, title: String?) {
        number += 1
        self.talkID = talkID
        talkOwner = nil
        self.title = title
        lines = []
        savedIdeaID = nil
        end = nil
        resumable = false
        phase = .connecting
    }

    private func connect(talkID: String) {
        let current = number
        Task { await self.run(current, talkID: talkID) }
    }

    /// The mic, then the stream of the talk until its end.
    private func run(_ current: Int, talkID: String) async {
        guard part == current else { return }
        if !hasVoiceActivity, !(await permission()) {
            finish(current, .failed(Self.microphoneDenied))
            return
        }
        guard part == current, phase == .connecting else { return }
        guard store.hostReady else {
            finish(current, .lost)
            return
        }
        let link = await store.host.talk(talkID)
        guard part == current, phase == .connecting else {
            link.stop()
            return
        }
        self.link = link
        resumable = true
        for await event in link.events {
            received(event, talk: current)
        }
        // The stream ended with no word of an end: its connection is gone.
        finish(current, .lost)
    }

    private func received(_ event: TalkStreamEvent, talk current: Int) {
        guard part == current else { return }
        switch event {
        case .reset:
            startSound(current)
        case .event(.audio(let pcm)):
            if phase == .talking { sound?.play(pcm) }
        case .event(.line(let line)):
            add(PhoneTalkLine(line))
        case .event(.interruption):
            sound?.flush()
        case .event(.ideaSaved(let idea)):
            let isNew = store.version(idea.ideaID) == nil
            store.keep(talkIdea: idea)
            if isNew, let talkOwner, talkOwner == store.x.hostVersion, let saved = store.version(idea.ideaID) {
                if phase == .talking, let talkID, !talkID.isEmpty, BastionID.isValid(idea.ideaID),
                   saved.ideaID.utf8.elementsEqual(idea.ideaID.utf8), saved.source == PhoneIdea.Source.voice,
                   saved.talkID.utf8.elementsEqual(talkID.utf8) {
                    savedIdeaID = saved.ideaID
                    clearShortcut()
                }
                store.notices.fromTalk(saved, talkID: talkID, owner: talkOwner)
            }
        case .event(.ended(let ended)):
            finish(current, VoiceTalkEnd(ended))
        case .failed(_, let message):
            finish(current, .failed(message))
        case .lost:
            finish(current, .lost)
        }
    }

    private func openSound(_ current: Int, input: TalkInput, retrying error: NSError? = nil) throws {
        var plan = VoiceSessionPlan.talk(settings.music)
        #if os(iOS)
        if let error {
            plan = plan.retryStartup(after: error, otherAudioPlaying: AVAudioSession.sharedInstance().isOtherAudioPlaying)
        }
        #endif
        let sound = makeSound?() ?? VoiceAudio(plan: plan, waitingFor: hasVoiceActivity ? input : nil)
        self.sound = sound
        self.input = input
        try sound.start(
            input: .standard, output: .standard, chunk: input.chunk,
            ended: { [weak self, weak input] reason in
                guard let self, let input, self.input === input else { return }
                self.finish(current, reason)
            })
    }

    /// On reset, start sending fresh samples (16 kHz both ways).
    private func startSound(_ current: Int) {
        guard phase == .connecting, let link else { return }
        clearShortcut()
        do {
            if sound != nil, let input {
                // Keep the microphone iOS granted during the recording intent.
                // The tap starts converting only once this stream is connected.
                input.connect(link.send, opening: watchForFirstWords(current))
            } else {
                try openSound(current, input: TalkInput(send: link.send, metered: true))
            }
            guard part == current, phase == .connecting else { return }
            startedAt = .now
            phase = .talking
            activity?(.listening)
        } catch {
            voiceLog.error("the sound of the talk did not start: \(VoiceLog.cause(error), privacy: .public)")
            // A system error describes itself for developers: the owner gets a line of his own.
            finish(current, .failed((error as? VoiceAudioError)?.description ?? "The microphone did not start."))
        }
    }

    // Only a shortcut has an open mic before the stream is ready. Give the
    // owner five seconds from ready to speak, then never time a thinking pause.
    private func watchForFirstWords(_ current: Int) -> AsyncStream<Data>.Continuation {
        let (audio, feed) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingNewest(Limits.talkAudioQueue))
        shortcutTimeout = Task { [weak self] in
            async let speech = OpeningSpeech.detected(in: audio)
            defer { feed.finish() }
            do {
                try await Task.sleep(for: .seconds(5))
            } catch is CancellationError {
                return
            } catch {
                voiceLog.error("opening speech timer failed: \(VoiceLog.cause(error), privacy: .public)")
                return
            }
            feed.finish()
            let heard = await speech
            guard !Task.isCancelled, !heard else { return }
            self?.stop(part: current)
        }
        return feed
    }

    /// A new line, or a correction of one (the same `seq`).
    private func add(_ line: PhoneTalkLine) {
        guard !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if line.owner && phase == .talking { clearShortcut() }
        if let index = lines.firstIndex(where: { $0.seq == line.seq }) {
            lines[index] = line
        } else {
            lines.insert(line, at: lines.firstIndex { $0.seq > line.seq } ?? lines.endIndex)
        }
    }

    /// Ends talk `current` once: the stream and the sound stop, the lines
    /// stay. `reason` nil is Stop. The lists then show what the talk saved.
    private func finish(_ current: Int, _ reason: VoiceTalkEnd?) {
        guard current == number, phase != .idle else { return }
        clearShortcut()
        input?.close()
        input = nil
        startedAt = nil
        isMuted = false
        phase = .idle
        end = reason
        let (link, sound) = (self.link, self.sound)
        self.link = nil
        self.sound = nil
        link?.stop()
        sound?.stop()
        activity?(nil)
        activity = nil
        let store = store
        if let talkOwner {
            Task {
                guard talkOwner == store.x.hostVersion else { return }
                await store.refreshAll()
            }
        }
        let waiting = whenIdle
        whenIdle = []
        for action in waiting { action() }
    }

    /// The line when the owner refused the mic, for a talk and a dictation.
    static let microphoneDenied = "Bastion needs the microphone. Turn it on in Settings, Privacy, Microphone."

    /// The permission of the mic: asked once, then the answer of Settings.
    static func microphonePermission() async -> Bool {
        #if os(iOS)
        await AVAudioApplication.requestRecordPermission()
        #else
        false
        #endif
    }
}

struct VoiceShortcutError: LocalizedError, CustomLocalizedStringResourceConvertible {
    private let message: String
    var errorDescription: String? { message }
    var localizedStringResource: LocalizedStringResource { "\(message)" }

    init(_ message: String) {
        self.message = message
    }

    // App Intents replaces raw audio errors with "unknown error". The iOS
    // code identifies the refusal without displaying system error details.
    init(startFailure error: any Error) {
        switch error {
        case let shortcut as VoiceShortcutError: self = shortcut
        case let audio as VoiceAudioError: self.init(audio.description)
        default:
            let cause = error as NSError
            let step = cause.code == VoiceAudioError.cannotStartPlaying
                ? "background audio"
                : (VoiceAudioError.isStartupError(cause) ? "the microphone" : "voice")
            self.init("Bastion couldn't start \(step) (iOS \(cause.code)).")
        }
    }
}
