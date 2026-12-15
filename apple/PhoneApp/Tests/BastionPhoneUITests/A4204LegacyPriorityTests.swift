import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private func legacyPriorityVault(azure: Bool, backup: Bool = false) -> BNVault {
    var vault = BNVault()
    vault.checkedOrder = true
    vault.checkedProviderEdits = true
    vault.checkedOriginalEdits = true
    vault.keys = [
        .with { $0.keyID = "x_client_id"; $0.name = "X"; $0.use = "Bookmarks from X"; $0.builtin = true },
        .with { $0.keyID = "elevenlabs"; $0.name = "ElevenLabs"; $0.use = "Talk, the voice agent"; $0.builtin = true },
    ]
    var pool = BNVaultPool()
    pool.checkedEdits = true
    pool.providerID = azure ? "azure" : "openrouter"
    pool.name = azure ? "Microsoft Azure" : "OpenRouter"
    pool.endpoint = azure ? "https://service.example.test" : ""
    let name = pool.name
    if backup {
        pool.keys.append(.with {
            $0.keyID = BastionID.make()
            $0.name = "Studio"
            $0.use = name
            $0.setMs = 1
            $0.masked = "••••"
        })
    }
    pool.keys.append(.with {
        $0.keyID = "primary"
        $0.name = "Home"
        $0.use = name
        $0.builtin = true
        $0.masked = "••••"
    })
    vault.pools = [pool]
    return vault
}

@Test func a4204_undatedVoiceOriginalsKeepTheirActualPriority() throws {
    for azure in [true, false] {
        let report = try #require(PhoneKeyPriorities(legacyPriorityVault(azure: azure)))
        try #require(!report.legacy && report.groups.count == 1)
        #expect(report.groups[0].keys == [.init(name: "Home", original: true)])
    }
    var vault = legacyPriorityVault(azure: true, backup: true)
    vault.pools += legacyPriorityVault(azure: false, backup: true).pools
    var inactive = vault.pools[0]
    inactive.endpoint = "https://other.example.test"
    inactive.keys.removeLast()
    inactive.keys[0].keyID = BastionID.make()
    vault.inactivePools = [inactive]
    let report = try #require(PhoneKeyPriorities(vault))
    #expect(report.groups.map(\.use) == [.provider, .provider, .inactive])
    #expect(report.groups.flatMap(\.keys).map(\.original) == [false, true, false, true, false])
    vault.inactivePools[0].keys[0].setMs = 0
    #expect(PhoneKeyPriorities(vault) == nil)
}

@Test func a4204_onlyTheVerifiedActiveOriginalMayLackATime() {
    let invalid: [(inout BNVault) -> Void] = [
        { $0.pools[0].keys[1].setMs = -1 },
        { $0.pools[0].keys[1].masked = "" },
        { $0.pools[0].keys[1].masked = "•••" },
        { $0.pools[0].keys[1].masked = "ABC\n••••DEFG" },
        { $0.pools[0].keys[1].use = "Another service" },
        { $0.pools[0].keys[1].builtin = false },
        { $0.pools[0].keys[1].keyID = BastionID.make() },
        { $0.pools[0].keys[0].setMs = 0 },
        { $0.pools[0].name = "Another service" },
        { $0.pools[0].endpoint = "https://service.example.test/path" },
        { $0.inactivePools = $0.pools; $0.pools = [] },
        { $0.keys[1].masked = "••••" },
        { $0.keys[0].masked = "••••" },
    ]
    for azure in [true, false] {
        var wrong = legacyPriorityVault(azure: azure)
        wrong.pools[0].endpoint = azure ? "" : "https://service.example.test"
        #expect(PhoneKeyPriorities(wrong) == nil)
        for (index, edit) in invalid.enumerated() {
            var vault = legacyPriorityVault(azure: azure, backup: true)
            edit(&vault)
            let rejected = PhoneKeyPriorities(vault) == nil
            #expect(rejected, "Invalid case \(index) was accepted")
        }
    }
}

@Test func a4204_customOriginalsStillRequireAMatchingTimestamp() {
    var vault = legacyPriorityVault(azure: false)
    let owner = BastionID.make()
    vault.keys.append(.with { $0.keyID = owner; $0.name = "Design"; $0.use = "Added by you"; $0.masked = "••••" })
    vault.pools[0].providerID = owner
    vault.pools[0].name = "Design"
    vault.pools[0].keys[0].use = "Design"
    #expect(PhoneKeyPriorities(vault) == nil)
    vault.keys[2].setMs = 1
    #expect(PhoneKeyPriorities(vault) == nil)
    vault.pools[0].keys[0].setMs = 1
    #expect(PhoneKeyPriorities(vault) != nil)
}
