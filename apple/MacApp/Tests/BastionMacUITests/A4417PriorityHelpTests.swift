import BastionKit
import Testing
@testable import BastionMacUI

@Test func a4417_voiceKeyPreferenceAppliesOnlyToActiveElevenLabsLists() {
    var pool = BNVaultPool.with {
        $0.providerID = "elevenlabs"
        $0.name = "ElevenLabs"
        $0.keys = [.with { $0.keyID = "primary" }]
    }
    #expect(pool.scope.contains("key that listed the voice"))
    pool.keys = [.with { $0.keyID = BastionID.make(); $0.masked = "••••" }]
    #expect(pool.isInactiveBackupList && !pool.scope.contains("listed the voice"))
    pool.providerID = BastionID.make()
    #expect(pool.scope.contains("does not use these keys automatically"))
    pool.providerID = "openrouter"
    pool.name = "OpenRouter"
    pool.keys = []
    #expect(!pool.scope.contains("listed the voice"))
}
