import BastionKit
import Foundation
import Testing

@testable import BastionMacUI

private let nameRefusal4205 = "A public name can’t match the key. Choose a different name or key."

@MainActor private final class VaultHost4205 {
    let group = BastionID.make()
    let backup = BastionID.make()
    let retry = UUID().uuidString
    let provider = BNVoiceProvider.with {
        $0.providerID = "azure"
        $0.name = "Azure"
        $0.needsEndpoint = true
        $0.endpoint = "https://current.example.com"
        $0.masked = "••••"
    }
    var requests = 0
    var accepted = false

    func open() -> VaultFeed {
        let custom = BNVaultKey.with {
            $0.keyID = group; $0.name = "Translation"; $0.masked = "••••"; $0.setMs = 1
        }
        let pool = BNVaultPool.with {
            $0.providerID = group; $0.name = custom.name; $0.checkedEdits = true
            $0.keys = [
                .with { $0.keyID = "primary"; $0.name = "Personal"; $0.masked = "••••"; $0.setMs = 1; $0.builtin = true },
                .with { $0.keyID = backup; $0.name = "Spare"; $0.masked = "••••"; $0.setMs = 2 }
            ]
        }
        var active = pool
        active.providerID = provider.providerID
        active.name = provider.name
        active.endpoint = provider.endpoint
        active.keys.removeLast()
        var dormant = active
        dormant.endpoint = "https://other.example.com"
        dormant.keys = [.with { $0.keyID = BastionID.make(); $0.name = "Dormant"; $0.masked = "••••" }]
        let vault = BNVault.with {
            $0.checkedProviderEdits = true
            $0.checkedOriginalEdits = true
            $0.keys = [custom, .with { $0.keyID = "elevenlabs"; $0.name = "ElevenLabs"; $0.builtin = true }]
            $0.pools = [pool, active]
            $0.inactivePools = [dormant]
        }
        let feed = VaultFeed(source: .init(hosts: { [self] in
            [VaultHost(id: "a", name: "First", isReady: true, localConnection: ObjectIdentifier(self)),
             VaultHost(id: "b", name: "Second", isReady: true)]
        }, current: { "a" }, send: { [self] _, body, done in
            requests += 1
            switch body {
            case .listVault: done(.success(.vault(vault)))
            case .readXAccount: done(.success(.xAccount(.init())))
            case .listVoiceProviders: done(.success(.voiceProviders(.with { $0.providers = [provider] })))
            case .setVaultKey(let set): accepted = set.name == "Account" && set.value == retry
            case .changeVaultPool(let change):
                switch change.action {
                case .save(let add): accepted = add.name == "Work" && add.value == retry
                case .checked(let edit): accepted = edit.save.keyID == backup && edit.save.value == retry
                case .replaceOriginal(let edit): accepted = edit.expected == pool && edit.replacement.value == retry
                case .configureProvider(let edit): accepted = edit.settings.key == retry
                case .configureElevenlabs(let edit): accepted = edit.settings.apiKey == retry
                default: Issue.record("Unexpected priority action")
                }
            default: Issue.record("Unexpected request")
            }
        }))
        feed.appeared()
        feed.providers.read("a")
        requests = 0
        return feed
    }
}

@MainActor @Test func a4205_newKeyAndNewBackupClearBothCopiesOnCollisionAndPermitRetry() throws {
    let host = VaultHost4205()
    let feed = host.open()
    let sample = UUID().uuidString
    feed.add()
    feed.type(sample.uppercased(), row: VaultFeed.newName, hostID: "a")
    feed.type(sample, row: VaultFeed.newValue, hostID: "a")
    feed.saveNew(hostID: "a")
    let safe = feed.drafts.isEmpty && feed.facts.addError == nameRefusal4205
    #expect(safe && host.requests == 0 && feed.facts.adding)
    feed.type("Account", row: VaultFeed.newName, hostID: "a")
    feed.type(host.retry, row: VaultFeed.newValue, hostID: "a")
    feed.saveNew(hostID: "a")
    #expect(host.requests == 1 && host.accepted)

    let other = VaultHost4205()
    let vault = other.open()
    let pool = try #require(vault.facts.pools.first)
    vault.editPool(.add, in: pool, hostID: "a")
    let add = try #require(vault.facts.poolEdit)
    vault.typePool("  \(sample) ", secure: false, edit: add)
    vault.typePool("\(sample)\n", secure: true, edit: add)
    vault.savePoolEdit(add)
    let cleared = vault.drafts.isEmpty && vault.facts.poolErrors[other.group] == nameRefusal4205
    #expect(cleared && other.requests == 0 && !vault.canSavePoolEdit(add))
    vault.typePool("Work", secure: false, edit: add)
    vault.typePool(other.retry, secure: true, edit: add)
    vault.savePoolEdit(add)
    #expect(other.requests == 1 && other.accepted)
}

@MainActor @Test func a4205_originalAndBackupReplacementRespectExistingNamesAndStaleEditors() throws {
    let host = VaultHost4205()
    let feed = host.open()
    feed.replace(host.group, hostID: "a")
    for label in ["Translation", "Personal", "Spare"] {
        feed.type("  \(label)\n", row: host.group, hostID: "a")
        feed.save(host.group, hostID: "a")
        let safe = feed.drafts.isEmpty && feed.facts.row(host.group)?.error == nameRefusal4205
        #expect(safe && host.requests == 0 && feed.facts.row(host.group)?.editing == true)
    }
    feed.type(host.retry, row: host.group, hostID: "a")
    feed.save(host.group, hostID: "a")
    #expect(host.requests == 1 && host.accepted)

    let other = VaultHost4205()
    let vault = other.open()
    let pool = try #require(vault.facts.pools.first)
    vault.editPool(.replace, keyID: other.backup, in: pool, hostID: "a")
    let edit = try #require(vault.facts.poolEdit)
    vault.typePool(" Spare ", secure: true, edit: edit)
    vault.savePoolEdit(edit)
    let cleared = vault.drafts.isEmpty && vault.facts.poolErrors[other.group] == nameRefusal4205
    #expect(cleared && other.requests == 0)
    vault.cancelPoolEdit(edit)
    vault.typePool(other.retry, secure: true, edit: edit)
    vault.savePoolEdit(edit)
    #expect(other.requests == 0 && vault.drafts.isEmpty)
    vault.editPool(.replace, keyID: other.backup, in: pool, hostID: "a")
    let current = try #require(vault.facts.poolEdit)
    vault.typePool(other.retry, secure: true, edit: current)
    vault.savePoolEdit(current)
    #expect(other.requests == 1 && other.accepted)
}

@MainActor @Test func a4205_providerRejectsVisibleNamesBeforeReactivationAndKeepsEditor() throws {
    let host = VaultHost4205()
    let feed = host.open()
    let providers = feed.providers
    providers.edit("a", provider: host.provider)
    for label in ["Personal", "Dormant", "other.example.com"] {
        providers.type("a", endpoint: "other.example.com", key: " \(label) ")
        providers.save("a", provider: "azure")
        let state = providers.state("a")
        let safe = state.key.isEmpty && state.endpoint != label && state.refused["azure"] == nameRefusal4205
        #expect(safe && host.requests == 0 && state.reactivation == nil && state.editing == "azure")
    }
    providers.type("a", endpoint: "other.example.com", key: host.retry)
    providers.save("a", provider: "azure")
    let prompt = try #require(providers.state("a").reactivation)
    #expect(host.requests == 0)
    providers.confirmSave("a", provider: "azure", confirmation: prompt.id)
    #expect(host.requests == 1 && host.accepted)
}

@MainActor @Test func a4205_localSetupRefusesTheShownNameAndAllowsAValidRetry() throws {
    let host = VaultHost4205()
    let feed = host.open()
    let setup = try #require(feed.facts.voiceSetup)
    for value in [" ElevenLabs ", host.retry] {
        feed.typeVoice(UUID().uuidString, agent: true, setup: setup)
        feed.typeVoice(value, agent: false, setup: setup)
        feed.setUpVoice(setup)
        if value != host.retry {
            let safe = feed.drafts.isEmpty && feed.facts.row("elevenlabs")?.error == nameRefusal4205
            #expect(safe && host.requests == 0)
        }
    }
    #expect(host.requests == 1 && host.accepted)
}
