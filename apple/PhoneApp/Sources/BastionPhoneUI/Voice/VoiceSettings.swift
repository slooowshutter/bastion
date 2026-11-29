import AVFoundation
import Foundation
import Observation
import BastionKit

// Card A1101 (CONTRACTS-11.md 7.5 and 7.6). The voice settings live on the
// ideas host: read at each `ready`, kept in memory, written whole at each
// change. The music step of version 1 moves from the phone to the host once.
// The voices of the host's account, and the preview of one when it is chosen.

/// The voice settings of the ideas host.
struct PhoneVoiceSettings: Equatable, Sendable {
    var music: MusicDuck
    var voiceID: String
    var voiceName: String
    /// False: nothing stored on the host yet, these are its defaults.
    var stored: Bool

    /// What a host answers before anything is stored (CONTRACTS-11.md 1).
    static let defaults = PhoneVoiceSettings(
        music: MusicDuck(rawValue: Limits.voiceDefaultMusic) ?? .standard, voiceID: Limits.voiceDefaultID, voiceName: Limits.voiceDefaultName,
        stored: false)

    init(music: MusicDuck, voiceID: String, voiceName: String, stored: Bool) {
        self.music = music
        self.voiceID = voiceID
        self.voiceName = voiceName
        self.stored = stored
    }

    /// The answer of a host. A step this build does not know is the standard one.
    init(_ settings: BNVoiceSettings) {
        self.init(
            music: MusicDuck(rawValue: settings.music) ?? .standard, voiceID: settings.voiceID, voiceName: settings.voiceName,
            stored: settings.stored)
    }

    /// `set_voice_settings` with all three.
    var command: BNSetVoiceSettings {
        var set = BNSetVoiceSettings()
        set.music = music.rawValue
        set.voiceID = voiceID
        set.voiceName = voiceName
        return set
    }
}

/// One voice of `list_voices`.
struct PhoneVoice: Equatable, Sendable, Identifiable {
    var voiceID: String
    var name: String
    var description: String
    /// A public MP3 that plays with no key; may be empty.
    var preview: String

    var id: String { voiceID }

    init(voiceID: String, name: String, description: String, preview: String) {
        self.voiceID = voiceID
        self.name = name
        self.description = description
        self.preview = preview
    }

    init(_ voice: BNVoice) {
        self.init(voiceID: voice.voiceID, name: voice.name, description: voice.description_p, preview: voice.previewURL)
    }
}

extension MusicDuck {
    /// The step inside a sentence: "lower it more".
    var inLine: String { title.prefix(1).lowercased() + title.dropFirst() }
}

@MainActor
@Observable
final class VoiceSettingsStore {
    /// The last settings read or written; the defaults before the first.
    private(set) var settings = PhoneVoiceSettings.defaults
    /// The host answered `read_voice_settings` in this run of the app.
    private(set) var read = false
    /// The voices of the host, in ElevenLabs' order.
    private(set) var voices: [PhoneVoice] = []
    private(set) var voicesList: IdeasListState = .notLoaded
    /// Why the last change was not stored; nil once one was.
    private(set) var failure: String?

    @ObservationIgnored let host: IdeasHost
    @ObservationIgnored private let defaults: UserDefaults
    /// A talk runs: its sound owns the audio session (set by `VoiceTalk`).
    @ObservationIgnored var talking: @MainActor () -> Bool = { false }
    /// The music step changed: the talk that runs takes it at once.
    @ObservationIgnored var musicChanged: @MainActor (MusicDuck) -> Void = { _ in }
    @ObservationIgnored private var reading = false
    @ObservationIgnored private var listing = false
    @ObservationIgnored private var writes = 0
    @ObservationIgnored private let preview = VoicePreview()

    /// `defaults` holds the step of version 1, if any.
    init(host: IdeasHost, defaults: UserDefaults = .standard) {
        self.host = host
        self.defaults = defaults
    }

    var music: MusicDuck { settings.music }

    /// The ideas host became ready: its settings are read again. Once, when
    /// it has none stored and the phone still has the step of version 1,
    /// that step goes to the host with the defaults for the rest, and the
    /// phone forgets it.
    func connected() async {
        guard !reading, host.isReady() else { return }
        reading = true
        defer { reading = false }
        // A change that the owner makes while the read is on its way is newer than its answer.
        let before = writes
        let answer: PhoneVoiceSettings
        do {
            answer = try Self.settings(of: try await host.run(.readVoiceSettings(BNReadVoiceSettings())))
        } catch {
            voiceLog.error("read_voice_settings failed: \(VoiceLog.cause(error), privacy: .public)")
            return
        }
        read = true
        guard writes == before else { return }
        apply(answer)
        guard !answer.stored, let old = defaults.string(forKey: MusicDuck.key).flatMap(MusicDuck.init(rawValue:)) else { return }
        var moved = answer
        moved.music = old
        // Shown at once, so that a change made meanwhile carries the old step too.
        apply(moved)
        writes += 1
        let mine = writes
        do {
            let stored = try await write(moved)
            // Only once the host holds it: a failure tries again at the next connection.
            defaults.removeObject(forKey: MusicDuck.key)
            guard mine == writes else { return }
            apply(stored)
        } catch {
            voiceLog.error("the music step of version 1 did not move to the host: \(VoiceLog.cause(error), privacy: .public)")
            guard mine == writes else { return }
            apply(answer)
        }
    }

    /// The owner picked a step: the talk that runs takes it at once, and
    /// the host stores it with the voice.
    func setMusic(_ music: MusicDuck) {
        guard change({ $0.music = music }) else { return }
        musicChanged(music)
    }

    /// The owner picked a voice: stored for the next talk, and its preview plays.
    func choose(_ voice: PhoneVoice) {
        play(voice)
        change {
            $0.voiceID = voice.voiceID
            $0.voiceName = voice.name
        }
    }

    /// The voices of the host, when it is ready; the last ones stay while it is not.
    func loadVoices() async {
        guard !listing, host.isReady() else { return }
        listing = true
        defer { listing = false }
        if voicesList != .loaded { voicesList = .loading }
        do {
            let result = try await host.run(.listVoices(BNListVoices()))
            switch result.result {
            case .voices(let list)?:
                voices = list.voices.map(PhoneVoice.init)
                voicesList = .loaded
            case .error(let error)?:
                voicesList = .failed(error.message)
            default:
                voicesList = .failed(IdeasError.unexpected.description)
            }
        } catch {
            // The sheet went: the command was dropped, as when the host is not ready.
            if Task.isCancelled {
                if voicesList == .loading { voicesList = .notLoaded }
                return
            }
            voiceLog.error("list_voices failed: \(VoiceLog.cause(error), privacy: .public)")
            voicesList = .failed(IdeasStore.reason(error, host: host.name()))
        }
    }

    /// Plays the preview of `voice`; nothing is shown when it does not play.
    func play(_ voice: PhoneVoice) {
        preview.play(voice.preview, sessionFree: !talking())
    }

    /// The sheet closed: a preview that plays stops.
    func stopPreview() {
        preview.stop()
    }

    /// Applies `edit` at once and writes the whole settings. Nothing while
    /// the host is not ready: the sheet is dimmed then (7.3).
    @discardableResult
    private func change(_ edit: (inout PhoneVoiceSettings) -> Void) -> Bool {
        guard host.isReady() else { return false }
        let previous = settings
        var new = settings
        edit(&new)
        guard new != settings else { return false }
        settings = new
        writes += 1
        let mine = writes
        Task {
            do {
                let stored = try await write(new)
                // The last write wins: an older answer changes nothing.
                guard mine == writes else { return }
                apply(stored)
                failure = nil
            } catch {
                voiceLog.error("set_voice_settings failed: \(VoiceLog.cause(error), privacy: .public)")
                guard mine == writes else { return }
                failure = IdeasStore.reason(error, host: host.name())
                await restore(previous)
            }
        }
        return true
    }

    /// After the last write failed, the sheet shows what the host holds:
    /// read again, else the settings of before the change.
    private func restore(_ previous: PhoneVoiceSettings) async {
        let mine = writes
        guard host.isReady() else {
            apply(previous)
            return
        }
        do {
            let held = try Self.settings(of: try await host.run(.readVoiceSettings(BNReadVoiceSettings())))
            guard mine == writes else { return }
            apply(held)
        } catch {
            voiceLog.error("read_voice_settings failed after a refused change: \(VoiceLog.cause(error), privacy: .public)")
            guard mine == writes else { return }
            apply(previous)
        }
    }

    private func write(_ settings: PhoneVoiceSettings) async throws -> PhoneVoiceSettings {
        try Self.settings(of: try await host.run(.setVoiceSettings(settings.command)))
    }

    private func apply(_ answer: PhoneVoiceSettings) {
        let step = settings.music
        settings = answer
        if answer.music != step { musicChanged(answer.music) }
    }

    private static func settings(of result: BNCommandResult) throws -> PhoneVoiceSettings {
        switch result.result {
        case .voiceSettings(let settings)?: return PhoneVoiceSettings(settings)
        case .error(let error)?: throw IdeasError.refused(error.message)
        default: throw IdeasError.unexpected
        }
    }
}

/// The preview of a voice: a public MP3 played with `AVPlayer`. With no
/// talk, it lowers the music of other apps while it plays, then gives the
/// sound back; during a talk the sound of the talk already mixes it in.
@MainActor
final class VoicePreview {
    private var player: AVPlayer?
    private var observers: [any NSObjectProtocol] = []
    private var status: NSKeyValueObservation?
    private var ownsSession = false

    /// Starts `address`, a public https address. Nothing for any other.
    func play(_ address: String, sessionFree: Bool) {
        stop()
        guard let source = URL(string: address), source.scheme == "https" else { return }
        #if os(iOS)
        if sessionFree {
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
                try AVAudioSession.sharedInstance().setActive(true)
                ownsSession = true
            } catch {
                voiceLog.error("the audio session of a preview did not start: \(VoiceLog.cause(error), privacy: .public)")
            }
        }
        #endif
        let item = AVPlayerItem(url: source)
        let center = NotificationCenter.default
        for name in [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification] {
            observers.append(
                center.addObserver(forName: name, object: item, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.stop() }
                })
        }
        // A preview that cannot load gives the sound back at once.
        status = item.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in self?.stop() }
        }
        let player = AVPlayer(playerItem: item)
        self.player = player
        player.play()
    }

    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        status?.invalidate()
        status = nil
        player?.pause()
        player = nil
        releaseSession()
    }

    private func releaseSession() {
        guard ownsSession else { return }
        ownsSession = false
        #if os(iOS)
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            voiceLog.error("the audio session of a preview did not end: \(VoiceLog.cause(error), privacy: .public)")
        }
        #endif
    }
}
