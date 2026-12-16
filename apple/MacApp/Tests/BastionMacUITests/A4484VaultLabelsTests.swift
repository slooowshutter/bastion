import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

@MainActor private final class VaultHost4484 {
    let token = BastionID.make()
    var exposed: String { "Lab " + token.uppercased() + " old" }
    let owner = BastionID.make()
    var vault = BNVault()
    var provider = BNVoiceProvider.with {
        $0.providerID = "azure"
        $0.name = "Microsoft Azure"
        $0.needsEndpoint = true
    }
    var writes = 0
    var answer: BNCommandResult.OneOf_Result?

    func open() -> VaultFeed {
        let feed = VaultFeed(source: .init(hosts: { [.init(id: "a", name: "Office", isReady: true)] },
            current: { "a" }, send: { [self] _, command, done in
                switch command {
                case .listVault: done(.success(.vault(vault)))
                case .readXAccount: done(.success(.xAccount(.init())))
                case .listVoiceProviders: done(.success(.voiceProviders(.with { $0.providers = [provider] })))
                case .changeVaultPool, .setVaultKey, .setVoiceProvider:
                    writes += 1
                    done(.success(answer ?? .vault(vault)))
                default: Issue.record("Unexpected Vault command")
                }
            }))
        feed.appeared()
        return feed
    }

    func add(_ feed: VaultFeed, name: String, value: String) {
        feed.add()
        feed.type(name, row: VaultFeed.newName, hostID: "a")
        feed.type(value, row: VaultFeed.newValue, hostID: "a")
        feed.saveNew(hostID: "a")
    }
}

@MainActor @Test func a4484_publicNamesUseTheStoredValueScalarBoundary() {
    let exact = String(BastionID.make().prefix(Limits.vaultMaskMinChars - 2)) + "e\u{301}"
    let short = String(exact.unicodeScalars.dropLast())
    let inside = VaultFeed.nameMatchesValue("Lab " + exact.uppercased() + " old", exact)
    let ordinary = !VaultFeed.nameMatchesValue("Lab " + short + " old", short)
    let stillExact = VaultFeed.nameMatchesValue(" " + short.uppercased() + " ", short)
    let middle = "••••"
    let masked = String(exact.unicodeScalars.prefix(middle.count)) + middle + String(exact.unicodeScalars.suffix(middle.count))
    let safe = !VaultFeed.nameMatchesValue(masked, exact)
    let redacted = VaultFeed.redactedFailure("Error " + exact.uppercased(), value: exact) == "Error ••••"
    #expect(inside && ordinary && stillExact && safe && redacted)
}

@MainActor @Test func a4484_unsafeNewAndSpeechBackupLabelsClearBeforeSubmission() throws {
    let host = VaultHost4484()
    host.vault.keys = [.with {
        $0.keyID = host.owner; $0.name = "Azure Speech"; $0.masked = "••••"; $0.setMs = 1
    }]
    host.vault.pools = [.with {
        $0.providerID = host.owner; $0.name = "Azure Speech"; $0.checkedEdits = true
        $0.keys = [.with { $0.keyID = "primary"; $0.name = "Original"; $0.builtin = true; $0.masked = "••••"; $0.setMs = 1 }]
    }]
    let feed = host.open()
    host.add(feed, name: host.exposed, value: host.token)
    #expect(host.writes == 0 && feed.drafts.isEmpty && feed.facts.addError != nil)
    feed.cancelAdd()
    let pool = try #require(feed.facts.pools.first)
    feed.editPool(.add, in: pool, hostID: "a")
    let edit = try #require(feed.facts.poolEdit)
    feed.typePool(host.exposed, secure: false, edit: edit)
    feed.typePool("area:" + host.token, secure: true, edit: edit)
    feed.savePoolEdit(edit)
    #expect(host.writes == 0 && feed.drafts.isEmpty && feed.facts.poolErrors[host.owner] != nil)
}

@MainActor @Test func a4484_existingLabelBlocksReplacementButCustomColonValuesStayOpaque() {
    let host = VaultHost4484()
    host.vault.keys = [.with { $0.keyID = host.owner; $0.name = host.exposed; $0.masked = "••••"; $0.setMs = 1 }]
    let feed = host.open()
    feed.replace(host.owner, hostID: "a")
    feed.type(host.token, row: host.owner, hostID: "a")
    feed.save(host.owner, hostID: "a")
    #expect(host.writes == 0 && feed.drafts.isEmpty && feed.facts.row(host.owner)?.error != nil)
    feed.cancelEdit(host.owner, hostID: "a")
    host.add(feed, name: "Translation", value: "other:" + host.token)
    #expect(host.writes == 1)
}

@MainActor @Test func a4484_rejectsNestedPublicLabelEchoesIncludingBareSpeechKeys() {
    for speech in [true, false] {
        let host = VaultHost4484()
        let name = speech ? "Azure Speech" : "Office"
        var answer = BNVault()
        answer.keys = [.with { $0.keyID = host.owner; $0.name = name; $0.masked = "••••"; $0.setMs = 1 }]
        answer.inactivePools = [.with {
            $0.providerID = "openrouter"; $0.name = "OpenRouter"
            $0.keys = [.with { $0.keyID = BastionID.make(); $0.name = host.exposed; $0.masked = "••••"; $0.setMs = 1 }]
        }]
        host.answer = .vault(answer)
        let feed = host.open()
        host.add(feed, name: name, value: speech ? "area:" + host.token : host.token)
        #expect(host.writes == 1 && feed.facts.keys.isEmpty && feed.facts.inactivePools.isEmpty)
        #expect(feed.facts.savedKeyRow == nil && feed.facts.addError != nil)
    }
}

@MainActor @Test func a4484_providerEndpointAndBothReconciliationListsRejectEchoes() {
    for checked in [false, true] {
        let host = VaultHost4484()
        host.vault.checkedProviderEdits = checked
        let feed = host.open()
        let providers = feed.providers
        providers.read("a")
        providers.edit("a", provider: host.provider)
        providers.type("a", endpoint: "https://" + host.token + ".example.com", key: host.token)
        providers.save("a", provider: "azure")
        let state = providers.state("a")
        #expect(host.writes == 0 && state.endpoint.isEmpty && state.key.isEmpty && state.refused["azure"] != nil)

        providers.type("a", endpoint: "https://one.example.com", key: host.token)
        host.provider.found = host.exposed
        host.vault.keys = [.with { $0.keyID = host.owner; $0.name = host.exposed; $0.masked = "••••"; $0.setMs = 1 }]
        if !checked { host.answer = .voiceProviders(.with { $0.providers = [host.provider] }) }
        providers.save("a", provider: "azure")
        let after = providers.state("a")
        let keptPrevious = after.providers.count == 1 && after.providers.first?.found.isEmpty == true
        #expect(host.writes == 1 && after.refused["azure"] != nil && keptPrevious)
        #expect(feed.facts.keys.isEmpty && feed.facts.refreshError != nil)
    }
}
