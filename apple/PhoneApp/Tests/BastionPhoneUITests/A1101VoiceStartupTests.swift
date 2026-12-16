import AudioToolbox
import Foundation
import Testing

@testable import BastionPhoneUI

// The iPhone reports AVAudioSession.cannotStartPlaying even for a talk
// that has not sent or received a single sample.
private let playbackRefused = NSError(
    domain: NSOSStatusErrorDomain, code: 561015905,
    userInfo: [NSLocalizedDescriptionKey: "private details"])

@Test func a1101_shortcutAudioChangesSetupOnBackgroundRefusal() {
    let talk = VoiceSessionPlan.talk(.more)
    let unspecified = NSError(domain: "com.apple.coreaudio.avfaudio", code: Int(kAudioFormatUnspecifiedError))
    for cause in [playbackRefused, unspecified] {
        let quiet = talk.retryStartup(after: cause, otherAudioPlaying: false)
        #expect(quiet.options == [.allowBluetoothHFP, .defaultToSpeaker])
        #expect(quiet.category == .playAndRecord && !quiet.voiceProcessing)

        let music = talk.retryStartup(after: cause, otherAudioPlaying: true)
        #expect(music.options == talk.options)
        #expect(music.category == .playAndRecord && !music.voiceProcessing)
    }
}

@Test func a1101_shortcutAudioExplainsBackgroundRefusalWithoutBlamingMicPermission() {
    let failure = VoiceShortcutError(startFailure: playbackRefused)
    let message = String(localized: failure.localizedStringResource)
    #expect(message.contains("background audio"))
    #expect(message.contains(String(playbackRefused.code)))
    #expect(!message.contains("microphone"))
    #expect(!message.contains("private details"))
}
