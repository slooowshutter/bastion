import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@Test func a4238_keepInactiveAzureBackupsSeparateAfterACaseOnlyEndpointChange() throws {
    var vault = BNVault()
    vault.checkedOrder = true
    vault.keys = [
        .with { $0.keyID = "x_client_id"; $0.builtin = true; $0.name = "X"; $0.use = "Bookmarks from X" },
        .with { $0.keyID = "elevenlabs"; $0.builtin = true; $0.name = "ElevenLabs"; $0.use = "Talk, the voice agent" },
    ]
    let azure = BNVaultPool.with {
        $0.providerID = "azure"
        $0.name = "Microsoft Azure"
        $0.endpoint = "https://Voice.example.test"
        $0.keys = [.with {
            $0.keyID = "primary"
            $0.builtin = true
            $0.name = "Studio"
            $0.use = "Microsoft Azure"
            $0.masked = "••••"
            $0.setMs = 1
        }]
    }
    var old = azure
    old.endpoint = "https://voice.example.test"
    old.keys[0].keyID = BastionID.make()
    old.keys[0].builtin = false
    vault.pools = [azure]
    vault.inactivePools = [old]
    let report = try #require(PhoneKeyPriorities(vault))
    #expect(report.groups.map(\.use) == [.provider, .inactive])
    #expect(report.groups.map { $0.keys.count } == [1, 1])
    vault.inactivePools[0].endpoint = azure.endpoint
    #expect(PhoneKeyPriorities(vault) == nil)
    vault.inactivePools = []
    vault.pools.append(old)
    #expect(PhoneKeyPriorities(vault) == nil)
}
