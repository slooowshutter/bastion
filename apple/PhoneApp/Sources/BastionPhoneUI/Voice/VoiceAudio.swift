import AVFoundation
import AudioToolbox
import BastionKit
import Foundation
import QuartzCore

// Card A1001 (CONTRACTS-10.md 5.3 to 5.5), kept by card A1101
// (CONTRACTS-11.md 7.1). The sound of a talk: the mic, resampled to 16 kHz
// and sent in pieces of 100 ms, and the agent's speech played as it comes.
// The music of another app keeps playing, the talk goes on with the screen
// off, and a call ends it.

/// The audio session of a talk (5.4), as values that a test on the Mac can
/// read. `VoiceAudio` applies it on the phone.
struct VoiceSessionPlan: Equatable, Sendable {
    enum Category: Sendable {
        case playAndRecord
    }

    enum Option: Hashable, Sendable {
        /// The music of another app keeps playing: the talk never stops it.
        case mixWithOthers
        /// AirPods and other headsets: their mic and their speaker.
        case allowBluetoothHFP
        /// With no headset the agent speaks from the speaker, not the earpiece.
        case defaultToSpeaker
    }

    var category: Category
    var options: Set<Option>
    /// Echo cancelling of the mic, so that the agent does not hear itself
    /// from the speaker.
    var voiceProcessing: Bool
    /// While voice processing is on, iOS ducks the audio of other apps: to
    /// the least it can.
    var advancedDucking: Bool
    var duckingLevel: AVAudioVoiceProcessingOtherAudioDuckingConfiguration.Level

    static let talk = VoiceSessionPlan(
        category: .playAndRecord, options: [.mixWithOthers, .allowBluetoothHFP, .defaultToSpeaker], voiceProcessing: true,
        advancedDucking: false, duckingLevel: .min)

    /// The talk with the owner's choice for the music (22 Nov): with
    /// advanced ducking iOS lowers other apps only while someone speaks.
    static func talk(_ music: MusicDuck) -> VoiceSessionPlan {
        var plan = talk
        switch music {
        case .keep: (plan.advancedDucking, plan.duckingLevel) = (false, .min)
        case .little: (plan.advancedDucking, plan.duckingLevel) = (true, .min)
        case .more: (plan.advancedDucking, plan.duckingLevel) = (true, .mid)
        case .most: (plan.advancedDucking, plan.duckingLevel) = (true, .max)
        }
        return plan
    }

    var ducking: AVAudioVoiceProcessingOtherAudioDuckingConfiguration {
        AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: ObjCBool(advancedDucking), duckingLevel: duckingLevel)
    }

    // iOS can reject a mixable recording started in the background (!rec).
    // Only take the route alone when no other app is playing.
    func retryRecording(otherAudioPlaying: Bool) -> VoiceSessionPlan {
        var plan = self
        if !otherAudioPlaying { plan.options.remove(.mixWithOthers) }
        return plan
    }

    // A locked start can fail either at session activation (!pla) or at
    // the voice-processing unit ('what'). Use ordinary two-way audio on
    // the retry, keeping the route and any other app's playback.
    func retryStartup(after error: NSError, otherAudioPlaying: Bool) -> VoiceSessionPlan {
        if error.code == VoiceAudioError.cannotStartPlaying || error.code == kAudioFormatUnspecifiedError {
            var plan = retryRecording(otherAudioPlaying: otherAudioPlaying)
            plan.voiceProcessing = false
            return plan
        }
        #if os(iOS)
        if error.code == AVAudioSession.ErrorCode.cannotStartRecording.rawValue {
            return retryRecording(otherAudioPlaying: otherAudioPlaying)
        }
        #endif
        return self
    }

    #if os(iOS)
    var sessionCategory: AVAudioSession.Category {
        switch category {
        case .playAndRecord: .playAndRecord
        }
    }

    var sessionOptions: AVAudioSession.CategoryOptions {
        var set: AVAudioSession.CategoryOptions = []
        for option in options {
            switch option {
            case .mixWithOthers: set.insert(.mixWithOthers)
            case .allowBluetoothHFP: set.insert(.allowBluetoothHFP)
            case .defaultToSpeaker: set.insert(.defaultToSpeaker)
            }
        }
        return set
    }
    #endif
}

/// How far the music of other apps goes down while the agent or the owner
/// speaks. iOS gives three steps, not a volume. The step is a setting of the
/// host (CONTRACTS-11.md 7.5); its raw value is the `music` of the settings.
enum MusicDuck: String, CaseIterable, Sendable {
    case keep, little, more, most

    /// Where version 1 kept the step on the phone. Read once, to move it to
    /// the host, then removed.
    static let key = "voice.music"
    static let standard: MusicDuck = .more

    var title: String {
        switch self {
        case .keep: "Keep its volume"
        case .little: "Lower it a little"
        case .more: "Lower it more"
        case .most: "Lower it a lot"
        }
    }
}

/// Why the sound of a talk could not start.
enum VoiceAudioError: Error, CustomStringConvertible {
    case noMicrophone
    case noConverter

    #if os(iOS)
    static let cannotStartPlaying = AVAudioSession.ErrorCode.cannotStartPlaying.rawValue
    #else
    // AVAudioSession is unavailable to the Mac tests.
    static let cannotStartPlaying = 0x21706C61 // '!pla'
    #endif

    static func isStartupError(_ error: NSError) -> Bool {
        // AVFAudio can report Core Audio status codes in its own domain.
        error.domain == NSOSStatusErrorDomain || error.code == kAudioFormatUnspecifiedError || error.code == cannotStartPlaying
    }

    var description: String {
        switch self {
        case .noMicrophone: "The phone gives no microphone."
        case .noConverter: "The sound of the microphone cannot be converted for the voice agent."
        }
    }
}

/// What a talk drives: the sound. The app gives `VoiceAudio`; tests record.
@MainActor
protocol VoiceSound: AnyObject {
    /// Starts the mic in `input` (each piece goes to `chunk`, on the audio
    /// thread) and the player in `output`. `ended` is called when the
    /// system ends the sound: a call, or a restart that failed.
    func start(
        input: VoiceAudioFormat, output: VoiceAudioFormat, chunk: @escaping @Sendable (Data) -> Void,
        ended: @escaping @MainActor (VoiceTalkEnd) -> Void) throws
    /// Plays a piece of the agent's speech after those that wait.
    func play(_ data: Data)
    /// Drops the speech that waits, at once (an interruption).
    func flush()
    func stop()
    /// Before unmuting, discard buffered input without touching playback.
    func refreshInput() throws
    /// The owner changed the music's step during the talk.
    func setMusic(_ music: MusicDuck)
}

extension VoiceSound {
    func setMusic(_ music: MusicDuck) {}
    func refreshInput() throws {}
}

/// The sound of the phone, on `AVAudioEngine`.
@MainActor
final class VoiceAudio: VoiceSound {
    let plan: VoiceSessionPlan
    private let waitingFor: TalkInput?
    /// What the owner taps to try again, at the end of the lines of a failure.
    private let again: String
    private lazy var engine = AVAudioEngine()
    private lazy var player = AVAudioPlayerNode()
    private var input = VoiceAudioFormat.standard
    private var output = VoiceAudioFormat.standard
    private var playFormat: AVAudioFormat?
    private var chunk: (@Sendable (Data) -> Void)?
    private var installed: TalkInput?
    private var unmutedAt: UInt64?
    private var ended: (@MainActor (VoiceTalkEnd) -> Void)?
    private var observers: [any NSObjectProtocol] = []
    private var running = false

    /// `again` ends the line of a sound that stopped: Talk, or the mic of a
    /// chat (part 28).
    init(plan: VoiceSessionPlan = .talk(.standard), again: String = "Tap Talk again.", waitingFor: TalkInput? = nil) {
        self.plan = plan
        self.again = again
        self.waitingFor = waitingFor
    }

    func setMusic(_ music: MusicDuck) {
        guard running, plan.voiceProcessing else { return }
        engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration = VoiceSessionPlan.talk(music).ducking
    }

    func start(
        input: VoiceAudioFormat, output: VoiceAudioFormat, chunk: @escaping @Sendable (Data) -> Void,
        ended: @escaping @MainActor (VoiceTalkEnd) -> Void
    ) throws {
        self.input = input
        self.output = output
        self.chunk = chunk
        unmutedAt = nil
        self.ended = ended
        var step = "category"
        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            // Select the voice-processing route before activating from the
            // lock screen so the I/O unit needn't change modes mid-start.
            let mode: AVAudioSession.Mode = waitingFor != nil && plan.voiceProcessing ? .voiceChat : .default
            try session.setCategory(plan.sessionCategory, mode: mode, options: plan.sessionOptions)
            step = "activation"
            try session.setActive(true)
            #endif
            // Only deactivate a session we actually started.
            running = true
            if plan.voiceProcessing {
                step = "voice processing"
                try engine.inputNode.setVoiceProcessingEnabled(true)
                engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration = plan.ducking
            }
            step = "engine"
            playFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(output.sampleRate), channels: 1, interleaved: false)
            engine.attach(player)
            try wire()
            #if os(iOS)
            if !plan.options.contains(.mixWithOthers) {
                // The mic is running now. Let other apps play alongside the talk again.
                do {
                    try session.setCategory(plan.sessionCategory, mode: session.mode, options: plan.sessionOptions.union(.mixWithOthers))
                } catch {
                    voiceLog.error("could not restore audio mixing: \(VoiceLog.cause(error), privacy: .public)")
                }
            }
            #endif
        } catch {
            voiceLog.error("voice audio failed at \(step, privacy: .public): \(VoiceLog.cause(error), privacy: .public)")
            stop()
            throw error
        }
        observe()
    }

    func play(_ data: Data) {
        guard running, let format = playFormat else { return }
        let samples = output.samples(data)
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
            let channel = buffer.floatChannelData
        else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { channel[0].update(from: base, count: samples.count) }
        }
        player.scheduleBuffer(buffer, completionHandler: nil)
        if engine.isRunning, !player.isPlaying { player.play() }
    }

    func flush() {
        guard running else { return }
        player.stop()
        if engine.isRunning { player.play() }
    }

    func stop() {
        guard running else { return }
        running = false
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        removeInput()
        player.stop()
        engine.stop()
        #if os(iOS)
        do {
            // Another app whose sound waited for this one takes it back.
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            voiceLog.error("the audio session did not end: \(VoiceLog.cause(error), privacy: .public)")
        }
        #endif
    }

    /// The tap of the mic in the format of the hardware now, the player,
    /// and the engine started. Called again after each change of the route
    /// (AirPods in or out): the hardware format changes with it, and a tap
    /// in an old format stops the app.
    private func wire() throws {
        try installInput()
        engine.connect(player, to: engine.mainMixerNode, format: playFormat)
        engine.prepare()
        try engine.start()
        player.play()
    }

    func refreshInput() throws {
        guard running else { throw VoiceAudioError.noMicrophone }
        unmutedAt = AVAudioTime.hostTime(forSeconds: CACurrentMediaTime())
        removeInput()
        try installInput()
    }

    private func removeInput() {
        guard let installed else { return }
        installed.close()
        self.installed = nil
        engine.inputNode.removeTap(onBus: 0)
    }

    private func installInput() throws {
        let hardware = engine.inputNode.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0 else { throw VoiceAudioError.noMicrophone }
        guard let mic = MicConverter(from: hardware, rate: input.sampleRate, ulaw: input == .ulaw8000) else { throw VoiceAudioError.noConverter }
        guard let chunk else { throw VoiceAudioError.noMicrophone }
        let installed = TalkInput(send: chunk)
        self.installed = installed
        // A tenth of a second for each piece: the agent hears soon, and the socket is not flooded.
        engine.inputNode.installTap(
            onBus: 0, bufferSize: AVAudioFrameCount(hardware.sampleRate / 10), format: hardware,
            block: Self.tap(mic, installed, unmutedAt: unmutedAt, waitingFor: waitingFor))
    }

    /// Made outside the main actor: the engine calls it on its own thread.
    nonisolated static func tap(
        _ mic: MicConverter, _ input: TalkInput, unmutedAt: UInt64?, waitingFor: TalkInput? = nil
    ) -> AVAudioNodeTapBlock {
        { buffer, time in
            if let waitingFor, !waitingFor.canConvert(hostTime: time.isHostTimeValid ? time.hostTime : nil) { return }
            // A buffer crossing Unmute must never prime the new converter.
            if let unmutedAt, !time.isHostTimeValid || time.hostTime < unmutedAt { return }
            if let data = mic.convert(buffer) { input.chunk(data) }
        }
    }

    private func observe() {
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.routeChanged() }
            })
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        observers.append(
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
                let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                guard raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began else { return }
                MainActor.assumeIsolated { self?.end(.interrupted) }
            })
        observers.append(
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.restarted() }
            })
        #endif
    }

    /// The route changed (AirPods in or out, a speaker): the engine stopped
    /// itself; it starts again on the new hardware.
    private func routeChanged() {
        guard running else { return }
        removeInput()
        engine.stop()
        do {
            try wire()
        } catch {
            voiceLog.error("the sound did not start again after a route change: \(VoiceLog.cause(error), privacy: .public)")
            end(.failed("The sound stopped when the audio route changed. \(again)"))
        }
    }

    /// The sound services of iOS restarted: everything of this sound is gone.
    private func restarted() {
        end(.failed("The sound of the phone restarted. \(again)"))
    }

    private func end(_ reason: VoiceTalkEnd) {
        guard running else { return }
        let ended = ended
        stop()
        ended?(reason)
    }
}
