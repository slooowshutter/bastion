import Foundation
import Testing

@testable import BastionPhoneUI

@Test func a1101_voiceControlExplainsTheAudioRefusalWithoutSystemDetails() {
    let cause = NSError(domain: NSOSStatusErrorDomain, code: 0x21726563,
                        userInfo: [NSLocalizedDescriptionKey: "private details"])
    let error = VoiceShortcutError(startFailure: cause)
    let shown = String(localized: error.localizedStringResource)
    #expect(shown.contains("microphone"))
    #expect(shown.contains(String(cause.code)))
    #expect(!shown.contains("private details"))
    #expect(shown == error.errorDescription)
}

@MainActor @Test func a1101_voiceControlKeepsPermissionAndMicrophoneErrors() {
    let denied = VoiceShortcutError(VoiceTalk.microphoneDenied)
    let permission = VoiceShortcutError(startFailure: denied)
    #expect(String(localized: permission.localizedStringResource) == denied.errorDescription)
    let missing = VoiceShortcutError(startFailure: VoiceAudioError.noMicrophone)
    #expect(String(localized: missing.localizedStringResource) == VoiceAudioError.noMicrophone.description)
}
