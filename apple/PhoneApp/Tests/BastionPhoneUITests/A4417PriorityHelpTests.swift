import Testing
@testable import BastionPhoneUI

@Test func a4417_priorityHelpDistinguishesProviderAndInactiveOrCustomNames() {
    func help(_ use: PhoneKeyPriorities.Use, _ name: String = "ElevenLabs") -> String {
        PhoneKeyPriorities.Group(name: name, use: use, keys: []).priorityHelp
    }
    #expect(help(.provider).contains("key that listed the voice"))
    #expect(!help(.provider, "OpenRouter").contains("listed the voice"))
    #expect(help(.stored).contains("Storage only"))
    #expect(help(.inactive).contains("won’t be used"))
    #expect(help(.legacySpeech, "Azure Speech").contains("legacy speech"))
}
