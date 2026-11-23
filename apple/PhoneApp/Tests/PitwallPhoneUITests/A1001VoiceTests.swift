import AVFoundation
import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A1001 (CONTRACTS-10.md 5.3 to 5.6): the audio formats, the audio
// session, the music steps, background audio and the logs. Card A1101 removed
// the tests of the socket, the messages of ElevenLabs and the client tools
// with the code they tested (CONTRACTS-11.md 7.1); `a1101_` tests check the
// talk of version 2.

/// A sound that records what the talk plays.
@MainActor
final class A1001Sound: VoiceSound {
    var formats: (input: VoiceAudioFormat, output: VoiceAudioFormat)?
    var played: [Data] = []
    var flushes = 0
    var stopped = false
    var chunk: (@Sendable (Data) -> Void)?
    var ended: (@MainActor (VoiceTalkEnd) -> Void)?
    var fails = false

    func start(
        input: VoiceAudioFormat, output: VoiceAudioFormat, chunk: @escaping @Sendable (Data) -> Void,
        ended: @escaping @MainActor (VoiceTalkEnd) -> Void
    ) throws {
        if fails { throw VoiceAudioError.noMicrophone }
        formats = (input, output)
        self.chunk = chunk
        self.ended = ended
    }

    func play(_ data: Data) { played.append(data) }
    func flush() { flushes += 1 }
    func stop() { stopped = true }
}

@Test func a1001_theAudioFormatsOfATalk() {
    #expect(VoiceAudioFormat(name: "pcm_16000") == .pcm(rate: 16_000))
    #expect(VoiceAudioFormat(name: "pcm_22050")?.sampleRate == 22_050)
    #expect(VoiceAudioFormat(name: "ulaw_8000") == .ulaw8000)
    #expect(VoiceAudioFormat(name: "mp3_44100") == nil)
    #expect(VoiceAudioFormat(name: "pcm_") == nil)
    // Little-endian 16-bit samples.
    #expect(VoiceAudioFormat.standard.samples(Data([0x00, 0x40, 0x00, 0xc0, 0xff, 0x7f])) == [0.5, -0.5, 32_767.0 / 32_768])
    // μ-law (G.711): 0xff and 0x7f are silence, 0x00 and 0x80 the loudest.
    #expect(VoiceAudioFormat.ulaw(0xff) == 0 && VoiceAudioFormat.ulaw(0x7f) == 0)
    #expect(VoiceAudioFormat.ulaw(0x80) == 32_124 && VoiceAudioFormat.ulaw(0x00) == -32_124)
}

// MARK: The audio session and the app bundle

@Test func a1001_theAudioSessionLetsTheMusicPlay() {
    let plan = VoiceSessionPlan.talk
    #expect(plan.category == .playAndRecord)
    #expect(plan.options == [.mixWithOthers, .allowBluetoothHFP, .defaultToSpeaker])
    #expect(plan.voiceProcessing)
    #expect(plan.ducking.enableAdvancedDucking.boolValue == false)
    #expect(plan.ducking.duckingLevel == .min)
}

@Test func a1001_theMusicGoesDownOnlyWhileSomeoneSpeaksAtTheOwnersStep() {
    #expect(MusicDuck.standard == .more)
    #expect(VoiceSessionPlan.talk(.keep) == .talk)
    for (music, level) in [(MusicDuck.little, AVAudioVoiceProcessingOtherAudioDuckingConfiguration.Level.min), (.more, .mid), (.most, .max)] {
        let plan = VoiceSessionPlan.talk(music)
        #expect(plan.options.contains(.mixWithOthers))
        #expect(plan.ducking.enableAdvancedDucking.boolValue)
        #expect(plan.ducking.duckingLevel == level)
    }
}

@Test func a1001_theAppMayRecordAndPlayWithTheScreenOff() throws {
    // apple/PhoneApp/: three folders above this file.
    let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let plist = try #require(
        try PropertyListSerialization.propertyList(from: Data(contentsOf: app.appendingPathComponent("Info.plist")), format: nil) as? [String: Any])
    let text = "Bastion listens while you talk to your voice agent."
    #expect(plist["NSMicrophoneUsageDescription"] as? String == text)
    #expect(plist["UIBackgroundModes"] as? [String] == ["audio"])
    // project.yml makes the plist: both say the same.
    let yml = try String(contentsOf: app.appendingPathComponent("project.yml"), encoding: .utf8)
    #expect(yml.contains("NSMicrophoneUsageDescription: \(text)"))
    #expect(yml.contains("UIBackgroundModes:\n          - audio"))
}

// MARK: The log (security review of A1001b)

/// Every public field of a log line of the voice code is a cause of
/// `VoiceLog.cause`: no description of an error and no address.
@Test func a1001_noLogOfTheVoiceCodeMakesAnErrorOrAnAddressPublic() throws {
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/PitwallPhoneUI/Voice")
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".swift") }
    #expect(files.count >= 4)
    for file in files {
        let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
        for line in text.split(separator: "\n") where line.contains("privacy: .public") {
            #expect(line.contains("VoiceLog.cause("), "\(file): \(line)")
            #expect(!line.contains("String(describing"), "\(file): \(line)")
            #expect(!line.lowercased().contains("url"), "\(file): \(line)")
        }
    }
}
