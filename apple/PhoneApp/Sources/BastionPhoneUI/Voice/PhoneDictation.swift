import BastionKit
import Foundation

// Card A2803 (CONTRACTS-28.md 4.3). The mic of every chat on the phone: one
// `Dictation` for the app, made next to the talk, on the sound of a talk.
// A dictation holds the app and its connections awake as a talk does, and
// the two never run at once: the phone has one mic.

/// What holds the app and its connections awake while it runs
/// (CONTRACTS-11.md 7.4): the talk, a dictation, or both as one.
@MainActor
protocol PhoneMicUse: AnyObject {
    var isRunning: Bool { get }
    /// `action` runs once when this does not run: at once when it does not.
    func onIdle(_ action: @escaping @MainActor () -> Void)
}

extension VoiceTalk: PhoneMicUse {}
extension Dictation: PhoneMicUse {}

/// Several uses of the mic as one: it runs while any of them runs, and is
/// idle once all of them are.
@MainActor
final class PhoneMicUses: PhoneMicUse {
    private let uses: [any PhoneMicUse]

    init(_ uses: [any PhoneMicUse]) {
        self.uses = uses
    }

    var isRunning: Bool { uses.contains { $0.isRunning } }

    func onIdle(_ action: @escaping @MainActor () -> Void) {
        guard let running = uses.first(where: { $0.isRunning }) else { return action() }
        // Another may have started by the time this one ends: all are asked again then.
        running.onIdle { [self] in onIdle(action) }
    }
}

/// The mic of a dictation on the phone: the sound of a talk
/// (CONTRACTS-11.md 7.1), at the music step of the voice settings when it
/// starts. The music of another app keeps playing, AirPods work, and the
/// dictation goes on with the screen locked. A call ends it as ✓ does.
@MainActor
final class DictationSound: DictationMic {
    private let music: @MainActor () -> MusicDuck
    private let makeSound: @MainActor (MusicDuck) -> any VoiceSound
    private var sound: (any VoiceSound)?

    /// `music` is read at each start; `makeSound` makes the sound of one
    /// dictation (`audio` in the app, a recorder in the tests).
    init(music: @escaping @MainActor () -> MusicDuck, makeSound: @escaping @MainActor (MusicDuck) -> any VoiceSound = DictationSound.audio) {
        self.music = music
        self.makeSound = makeSound
    }

    /// The sound of a talk at the step `music`: `playAndRecord` with
    /// `mixWithOthers` and AirPods, and voice processing.
    static func audio(_ music: MusicDuck) -> VoiceAudio {
        VoiceAudio(plan: .talk(music), again: "Tap the mic again.")
    }

    func start(chunk: @escaping @Sendable (Data) -> Void, ended: @escaping @MainActor (String?) -> Void) throws {
        stop()
        let sound = makeSound(music())
        self.sound = sound
        do {
            // A dictation plays nothing: only the mic of the sound is used.
            try sound.start(input: .standard, output: .standard, chunk: chunk) { [weak self] end in
                guard let self, self.sound === sound else { return }
                self.sound = nil
                ended(Self.line(of: end))
            }
        } catch {
            self.sound = nil
            throw error
        }
    }

    func stop() {
        let sound = sound
        self.sound = nil
        sound?.stop()
    }

    /// The owner changed the music step during a dictation: it applies at once.
    func setMusic(_ music: MusicDuck) {
        sound?.setMusic(music)
    }

    /// What `DictationMic` says of an end of the sound: nil for a call (the
    /// words until then come, as with ✓), else its line for the owner.
    static func line(of end: VoiceTalkEnd) -> String? {
        if case .interrupted = end { return nil }
        return end.text(host: "")
    }
}

extension PhoneRoot {
    /// The dictation of the app, next to `talk`: its mic is the sound of a
    /// talk at the music step of the talk's settings. One mic: Talk does
    /// nothing while it runs, a preview of a voice plays mixed in its sound,
    /// and a change of the music step applies to it at once.
    static func dictation(
        of talk: VoiceTalk, permission: @escaping @MainActor () async -> Bool = VoiceTalk.microphonePermission,
        makeSound: @escaping @MainActor (MusicDuck) -> any VoiceSound = DictationSound.audio
    ) -> Dictation {
        let settings = talk.settings
        let sound = DictationSound(music: { settings.music }, makeSound: makeSound)
        let dictation = Dictation(permission: permission, denied: VoiceTalk.microphoneDenied, makeMic: { sound })
        talk.micInUse = { [weak dictation] in dictation?.isRunning == true }
        let talking = settings.talking
        settings.talking = { [weak dictation] in talking() || dictation?.isRunning == true }
        let musicChanged = settings.musicChanged
        settings.musicChanged = { music in
            musicChanged(music)
            sound.setMusic(music)
        }
        return dictation
    }
}
