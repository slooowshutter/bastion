import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

@MainActor private final class A3797Host {
    var vault = BNVault()
    var row: BNVoiceProvider
    var duplicate = false
    var hold = false
    var pending: (@MainActor (DashboardCommands.Answer) -> Void)?
    var vaultReads = 0
    var providerReads = 0
    var checked = 0
    var legacy = 0
    var from: String?
    var destination: String?
    var active: BNVaultPool?
    var dormant: [BNVaultPool] = []

    init(_ id: String = "azure", configured: Bool = false) {
        row = BNVoiceProvider.with {
            $0.providerID = id
            $0.needsEndpoint = id == "azure"
            $0.endpoint = configured && id == "azure" ? "https://one.example.com" : ""
            $0.masked = configured ? "••••" : ""
        }
        vault.checkedProviderEdits = true
        if configured { vault.pools = [pool(row.endpoint, active: true)] }
    }

    func pool(_ endpoint: String, active: Bool = false) -> BNVaultPool {
        .with {
            $0.providerID = row.providerID
            $0.endpoint = endpoint
            $0.checkedEdits = true
            $0.keys = ["First", "Second"].map { name in
                .with { $0.keyID = BastionID.make(); $0.name = name; $0.masked = "••••"; $0.setMs = 8 }
            }
            if active {
                $0.keys.append(.with { $0.keyID = "primary"; $0.builtin = true; $0.name = "Original"; $0.masked = "••••"; $0.setMs = 9 })
            }
        }
    }

    func open() -> VaultFeed {
        let feed = VaultFeed(source: VaultSource(hosts: {
            [VaultHost(id: "desk", name: "Desktop", isReady: true), VaultHost(id: "lab", name: "Lab", isReady: true)]
        }, current: { "desk" }, send: { [self] _, command, reply in
            switch command {
            case .listVault:
                vaultReads += 1
                reply(.success(.vault(vault)))
            case .readXAccount:
                reply(.success(.xAccount(BNXAccount())))
            case .listVoiceProviders:
                providerReads += 1
                reply(.success(.voiceProviders(.with { $0.providers = duplicate ? [row, row] : [row] })))
            case .changeVaultPool(let change):
                guard case .configureProvider(let setup) = change.action, setup.hasSettings,
                      setup.settings.providerID == row.providerID, change.providerID == row.providerID,
                      !setup.settings.key.isEmpty else {
                    Issue.record("Unexpected provider change")
                    return reply(.failure(.unexpected))
                }
                checked += 1
                from = change.endpoint
                destination = setup.settings.endpoint
                active = setup.hasActive ? setup.active : nil
                dormant = setup.inactive
                if hold { pending = reply; return }
                row.endpoint = setup.settings.endpoint
                row.masked = "••••"
                vault.inactivePools.removeAll { $0.endpoint == row.endpoint }
                vault.pools = [pool(row.endpoint, active: true)]
                reply(.success(.vault(vault)))
            case .setVoiceProvider:
                legacy += 1
                reply(.success(.voiceProviders(.with { $0.providers = [row] })))
            default:
                Issue.record("Unexpected command")
                reply(.failure(.unexpected))
            }
        }))
        feed.appeared()
        feed.providers.read("desk")
        return feed
    }

    func save(_ feed: VaultFeed, endpoint: String? = nil, value: String = UUID().uuidString) {
        feed.providers.edit("desk", provider: row)
        feed.providers.type("desk", endpoint: endpoint, key: value)
        feed.providers.save("desk", provider: row.providerID)
    }
}

@MainActor @Test func a3797_firstConfigurationAndReplacementSendOnlyTheExactCheckedSelection() {
    for id in ["azure", "openrouter"] {
        let host = A3797Host(id)
        let feed = host.open()
        let resource = id == "azure" ? "https://one.example.com" : ""
        host.save(feed, endpoint: resource)
        #expect(host.from == "" && host.destination == resource && host.active == nil)
        #expect(host.checked == 1 && host.legacy == 0 && host.vaultReads == 2 && host.providerReads == 2)
        let original = host.vault.pools.first
        host.save(feed)
        #expect(host.from == resource && host.active == original && host.checked == 2 && host.legacy == 0)
        #expect(feed.providers.state("desk").key.isEmpty && feed.providers.state("desk").refused.isEmpty)
    }
}

@MainActor @Test func a3797_reactivatingUsesASeparateConfirmationAndTheOldAndNewAzureEndpoints() throws {
    let host = A3797Host(configured: true)
    let target = "https://two.example.com"
    host.vault.inactivePools = [host.pool("https://three.example.com"), host.pool(target)]
    let old = host.vault
    let feed = host.open()
    let providers = feed.providers
    let value = UUID().uuidString
    host.save(feed, endpoint: "two.example.com/", value: value)
    let first = try #require(providers.state("desk").reactivation)
    let safe = !first.note.contains(value) && first.note.contains("two.example.com") && first.count == 2
    #expect(safe && host.checked == 0 && host.legacy == 0)
    providers.save("desk", provider: "azure")
    #expect(host.checked == 0)
    providers.cancel("desk")
    #expect(providers.state("desk").key.isEmpty)
    host.save(feed, endpoint: target)
    let second = try #require(providers.state("desk").reactivation)
    providers.confirmSave("desk", provider: "azure", confirmation: first.id)
    #expect(host.checked == 0)
    providers.confirmSave("desk", provider: "azure", confirmation: second.id)
    providers.confirmSave("desk", provider: "azure", confirmation: second.id)
    #expect(host.checked == 1 && host.legacy == 0)
    #expect(host.active == old.pools.first && host.dormant == old.inactivePools)
    #expect(host.from == old.pools.first?.endpoint && host.destination == target)
}

@MainActor @Test func a3797_reorderingChangingAFieldOrLeavingTheHostExpiresAConfirmation() throws {
    let host = A3797Host("openrouter")
    host.vault.inactivePools = [host.pool("")]
    let feed = host.open()
    for change in 0...3 {
        host.save(feed)
        let prompt = try #require(feed.providers.state("desk").reactivation)
        switch change {
        case 0:
            host.vault.inactivePools[0].keys.reverse()
            feed.reload()
        case 1:
            feed.providers.type("desk", key: UUID().uuidString)
        case 2:
            feed.providers.read("desk")
        default:
            feed.chooseHost("lab")
        }
        feed.providers.confirmSave("desk", provider: "openrouter", confirmation: prompt.id)
        #expect(feed.providers.state("desk").key.isEmpty && host.checked == 0 && host.legacy == 0)
    }
}

@MainActor @Test func a3797_ambiguousMalformedAndMissingCheckedListsCannotBecomeLegacyWrites() {
    let variations: [(A3797Host) -> Void] = [
        { $0.duplicate = true },
        { $0.vault.pools = [] },
        { $0.vault.pools[0].keys[0].masked = "" },
        { $0.vault.pools[0].endpoint = "https://changed.example.com" },
        { $0.vault.inactivePools = [$0.pool($0.row.endpoint)] },
        { $0.vault.inactivePools = [$0.pool("https://two.example.com"), $0.pool("https://two.example.com")] },
        { $0.vault.inactivePools = [$0.pool("https://two.example.com")]; $0.vault.inactivePools[0].keys[0].masked = "" }
    ]
    for (index, vary) in variations.enumerated() {
        let host = A3797Host(configured: true)
        vary(host)
        let feed = host.open()
        host.save(feed)
        #expect(host.checked == 0 && host.legacy == 0 && feed.providers.state("desk").key.isEmpty, "Invalid listing \(index)")
    }
    let host = A3797Host("openrouter")
    let feed = host.open()
    host.vault.checkedProviderEdits = false
    feed.reload()
    host.save(feed)
    #expect(host.legacy == 0 && host.checked == 0)
}

@MainActor @Test func a3797_olderHostsKeepSafeSavesWithoutActivatingDormantAlternatives() {
    let host = A3797Host("openrouter")
    host.vault.checkedProviderEdits = false
    let feed = host.open()
    host.save(feed)
    #expect(host.legacy == 1 && host.checked == 0)
    host.vault.inactivePools = [host.pool("")]
    feed.reload()
    host.save(feed)
    #expect(host.legacy == 1 && host.checked == 0 && feed.providers.state("desk").key.isEmpty)
}

@MainActor @Test func a3797_unconfirmedSaveClearsTheEntryAndRefreshesBothListsWithoutEchoOrRetry() throws {
    let host = A3797Host("openrouter", configured: true)
    host.hold = true
    let feed = host.open()
    let value = UUID().uuidString
    host.save(feed, value: value)
    let finish = try #require(host.pending)
    #expect(feed.providers.state("desk").key.isEmpty && !feed.facts.poolEnabled)
    finish(.failure(DashboardCommandFailure("Private response " + value)))
    let message = try #require(feed.providers.state("desk").refused["openrouter"])
    let safe = !message.contains(value) && !message.contains("Private response")
    #expect(safe && host.checked == 1 && host.legacy == 0)
    #expect(host.providerReads == 2 && host.vaultReads == 2 && feed.facts.poolEnabled)
}
