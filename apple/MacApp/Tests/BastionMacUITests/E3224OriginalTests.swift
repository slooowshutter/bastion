import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private final class E3224Machine {
    var provider = BNVoiceProvider.with {
        $0.providerID = "azure"
        $0.name = "Azure"
        $0.needsEndpoint = true
        $0.endpoint = "https://first.example.com"
        $0.masked = "••••"
    }
    var vault = BNVault.with {
        $0.pools = ["azure", "elevenlabs"].map { id in
            .with {
                $0.providerID = id
                if id == "azure" { $0.endpoint = "https://first.example.com" }
                $0.checkedEdits = true
                $0.keys = [
                    .with { $0.keyID = "primary"; $0.builtin = true; $0.name = "Original"; $0.masked = "••••"; $0.setMs = 7 },
                    .with { $0.keyID = "second"; $0.name = "Second"; $0.masked = "••••"; $0.setMs = 4 }
                ]
            }
        }
        $0.keys = [.with { $0.keyID = "elevenlabs"; $0.builtin = true; $0.masked = "••••"; $0.name = "ElevenLabs"; $0.setMs = 7 }]
    }
    var changes: [BNChangeVaultPool] = []
    var legacy: [String] = []
    var refusal = false

    func make() -> VaultFeed {
        let feed = VaultFeed(source: VaultSource(hosts: {
            [VaultHost(id: "a", name: "One", isReady: true), VaultHost(id: "b", name: "Two", isReady: true)]
        }, current: { "a" }, send: { [self] _, command, reply in
            switch command {
            case .listVault:
                reply(.success(.vault(vault)))
            case .readXAccount:
                reply(.success(.xAccount(BNXAccount())))
            case .listVoiceProviders:
                reply(.success(.voiceProviders(.with { $0.providers = [provider] })))
            case .removeVoiceProvider(let request):
                legacy.append(request.providerID)
                reply(.success(.voiceProviders(.with { $0.providers = [provider] })))
            case .changeVaultPool(let change):
                changes.append(change)
                if refusal {
                    reply(.failure(DashboardCommandFailure("Refresh the Vault.")))
                    return
                }
                vault.pools.removeAll { $0.providerID == change.providerID }
                if provider.providerID == change.providerID { provider.masked = "" }
                reply(.success(.vault(vault)))
            default:
                Issue.record("Unexpected Vault request")
                reply(.failure(.unexpected))
            }
        }))
        feed.appeared()
        feed.providers.read("a")
        return feed
    }
}

@MainActor @Test func e3224_providerRemovalBindsTheOriginalAndReconcilesBothLists() {
    let host = E3224Machine()
    let shown = host.vault.pools[0]
    let vault = host.make()
    let providers = vault.providers
    providers.askRemove("a", provider: "azure")
    providers.remove("a", provider: "azure")
    #expect(host.changes == [.with { $0.providerID = "azure"; $0.endpoint = shown.endpoint; $0.removeOriginal = shown }])
    #expect(host.legacy.isEmpty)
    #expect(providers.state("a").providers.first?.masked == "")
    #expect(vault.facts.pools == host.vault.pools)
    #expect(vault.facts.poolEnabled)
}

@MainActor @Test func e3224_refreshAfterAReplacementCannotDeleteANewerKey() {
    let host = E3224Machine()
    let feed = host.make()
    let providers = feed.providers
    providers.askRemove("a", provider: "azure")
    host.vault.pools[0].keys[0].setMs += 1
    feed.reload()
    providers.remove("a", provider: "azure")
    providers.askRemove("a", provider: "azure")
    host.provider.endpoint = "https://second.example.com"
    providers.read("a")
    providers.remove("a", provider: "azure")
    providers.askRemove("a", provider: "azure")
    providers.remove("a", provider: "azure")
    #expect(host.changes.isEmpty && host.legacy.isEmpty)
}

@MainActor @Test func e3224_elevenLabsRemovalCannotFallBackWhenAHostRejectsTheNewAction() {
    let host = E3224Machine()
    host.refusal = true
    let feed = host.make()
    let shown = host.vault.pools[1]
    feed.askRemove("elevenlabs", hostID: "a")
    feed.confirmRemove("elevenlabs", hostID: "a")
    #expect(host.changes == [.with { $0.providerID = "elevenlabs"; $0.removeOriginal = shown }])
    #expect(feed.facts.row("elevenlabs")?.error != nil)
    #expect(feed.facts.row("elevenlabs")?.isSet == true)
}

@MainActor @Test func e3224_legacyHostKeepsOneConfirmationOnTheSelectedMac() {
    let host = E3224Machine()
    host.vault.pools = []
    let feed = host.make()
    feed.providers.askRemove("a", provider: "azure")
    feed.chooseHost("b")
    feed.providers.remove("a", provider: "azure")
    #expect(host.legacy.isEmpty)
    feed.chooseHost("a")
    feed.providers.read("a")
    feed.providers.askRemove("a", provider: "azure")
    feed.providers.remove("a", provider: "azure")
    #expect(host.legacy == ["azure"] && host.changes.isEmpty)
}
