import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class A3795Host {
    var vault = BNVault()
    var rows: [BNVoiceProvider]
    var providersFail = false
    var vaultFails = false
    var delayProviders = false
    var pending: (@MainActor (DashboardCommands.Answer) -> Void)?
    var checked: [BNChangeVaultPool] = []
    var legacy: [String] = []

    init(_ id: String = "azure") {
        let row = BNVoiceProvider.with {
            $0.providerID = id
            $0.needsEndpoint = id == "azure"
            $0.endpoint = id == "azure" ? "https://resource.example.com" : ""
            $0.masked = "••••"
        }
        rows = [row]
        vault.checkedProviderEdits = true
        vault.pools = [.with {
            $0.providerID = id
            $0.endpoint = row.endpoint
            $0.checkedEdits = true
            $0.keys = [
                .with { $0.keyID = "second"; $0.name = "Backup"; $0.masked = "••••"; $0.setMs = 7 },
                .with { $0.keyID = "primary"; $0.name = "Original"; $0.masked = row.masked; $0.builtin = true; $0.setMs = 5 }
            ]
        }]
    }

    func open() -> VaultFeed {
        let feed = VaultFeed(source: VaultSource(hosts: {
            [VaultHost(id: "desk", name: "Desktop", isReady: true)]
        }, current: { "desk" }, send: { [self] _, command, reply in
            switch command {
            case .listVault:
                reply(vaultFails ? .failure(.unexpected) : .success(.vault(vault)))
            case .readXAccount:
                reply(.success(.xAccount(BNXAccount())))
            case .listVoiceProviders:
                if delayProviders { pending = reply }
                else { reply(providersFail ? .failure(.unexpected) : .success(.voiceProviders(.with { $0.providers = rows }))) }
            case .changeVaultPool(let command):
                checked.append(command)
                reply(.failure(.unexpected))
            case .removeVoiceProvider(let command):
                legacy.append(command.providerID)
                reply(.failure(.unexpected))
            default:
                Issue.record("Unexpected Vault command")
                reply(.failure(.unexpected))
            }
        }))
        feed.appeared()
        feed.providers.read("desk")
        return feed
    }

    func attempt(_ feed: VaultFeed) {
        let id = rows[0].providerID
        feed.providers.askRemove("desk", provider: id)
        feed.providers.remove("desk", provider: id)
    }
}

@MainActor @Test func a3795_malformedMissingAndAmbiguousListsNeverFallBackToLegacyRemoval() {
    let variations: [(A3795Host) -> Void] = [
        { $0.vault.pools = [] },
        { $0.vault.pools[0].keys[1].masked = "" },
        { $0.vault.pools[0].keys[1].masked = "invalid mask" },
        { $0.vault.pools[0].keys[0].keyID = "primary" },
        { $0.vault.pools[0].keys[0].masked = "" },
        { $0.vault.pools[0].endpoint = "https://another.example.com" },
        { $0.vault.pools[0].providerID = "openrouter" },
        { $0.vault.pools += $0.vault.pools },
        { $0.rows += $0.rows },
        { $0.rows[0].masked = "invalid mask" },
        { $0.vault.inactivePools = $0.vault.pools },
        { $0.vault.inactivePools = $0.vault.pools; $0.vault.pools = [] }
    ]
    for (index, vary) in variations.enumerated() {
        let host = A3795Host()
        host.vault.checkedProviderEdits = index == 0
        vary(host)
        let feed = host.open()
        host.attempt(feed)
        #expect(host.checked.isEmpty && host.legacy.isEmpty, "Invalid listing \(index)")
    }
}

@MainActor @Test func a3795_eachListRefreshCancelsEvenAnIdenticalConfirmationAndFailureBlocksTheOldRows() throws {
    let host = A3795Host()
    let feed = host.open()
    let providers = feed.providers
    providers.askRemove("desk", provider: "azure")
    try #require(providers.state("desk").confirming == "azure")
    feed.reload()
    providers.remove("desk", provider: "azure")
    providers.askRemove("desk", provider: "azure")
    providers.read("desk")
    providers.remove("desk", provider: "azure")
    host.providersFail = true
    providers.read("desk")
    host.attempt(feed)
    host.providersFail = false
    providers.read("desk")
    host.vaultFails = true
    feed.reload()
    host.attempt(feed)
    #expect(host.checked.isEmpty && host.legacy.isEmpty)
    host.vaultFails = false
    feed.reload()
    host.attempt(feed)
    #expect(host.checked.count == 1 && host.legacy.isEmpty)
}

@MainActor @Test func a3795_modernRemovalEchoesTheExactMaskedOrderAndNeverRetriesARefusal() throws {
    for id in ["azure", "openrouter"] {
        let host = A3795Host(id)
        let pool = try #require(host.vault.pools.first)
        let feed = host.open()
        host.attempt(feed)
        #expect(host.checked == [.with {
            $0.providerID = id
            $0.endpoint = pool.endpoint
            $0.removeOriginal = pool
        }])
        host.vault = BNVault()
        feed.reload()
        host.attempt(feed)
        #expect(host.checked.count == 1 && host.legacy.isEmpty)
    }
}

@MainActor @Test func a3795_legacyNeedsSuccessfulProviderReadBeforeConfirming() throws {
    let host = A3795Host("openrouter")
    host.vault = BNVault()
    host.delayProviders = true
    let feed = host.open()
    host.attempt(feed)
    #expect(host.legacy.isEmpty)
    let finish = try #require(host.pending)
    finish(.success(.voiceProviders(.with { $0.providers = host.rows })))
    host.attempt(feed)
    #expect(host.legacy == ["openrouter"] && host.checked.isEmpty)
}
