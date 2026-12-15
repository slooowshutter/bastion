import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class A3878Vault {
    let id: String
    var vault = BNVault()
    var removals = [BNCommand.OneOf_Body]()

    init(voice: Bool) {
        id = voice ? "elevenlabs" : BastionID.make()
        var key = BNVaultKey()
        key.keyID = id
        key.name = voice ? "ElevenLabs" : "Weather"
        key.builtin = voice
        key.masked = "••••"
        key.setMs = 7
        var pool = BNVaultPool()
        pool.providerID = id
        pool.name = key.name
        pool.checkedEdits = true
        var original = key
        original.builtin = true
        original.keyID = "primary"
        pool.keys = [original]
        vault.keys = [key]
        vault.pools = [pool]
        vault.checkedOriginalEdits = true
    }

    func open() -> VaultFeed {
        let feed = VaultFeed(source: VaultSource(
            hosts: { [VaultHost(id: "home", name: "Home", isReady: true)] },
            current: { "home" },
            send: { [self] _, command, reply in
                switch command {
                case .listVault: reply(.success(.vault(vault)))
                case .readXAccount: reply(.success(.xAccount(BNXAccount())))
                case .removeVaultKey, .changeVaultPool:
                    removals.append(command)
                    reply(.success(.vault(vault)))
                default:
                    Issue.record("Unexpected command")
                    reply(.failure(.unexpected))
                }
            }))
        feed.appeared()
        return feed
    }

    func remove(in feed: VaultFeed) {
        feed.askRemove(id, hostID: "home")
        feed.confirmRemove(id, hostID: "home")
    }
}

@MainActor @Test(arguments: [true, false]) func a3878_removalCannotRegressToUncheckedByDroppingAList(_ voice: Bool) {
    let host = A3878Vault(voice: voice)
    let feed = host.open()
    #expect(feed.canRemove(host.id, hostID: "home"))
    feed.askRemove(host.id, hostID: "home")
    host.vault.pools = []
    feed.reload()
    feed.confirmRemove(host.id, hostID: "home")
    host.remove(in: feed)
    host.vault.checkedOriginalEdits = false
    feed.reload()
    host.remove(in: feed)
    #expect(host.removals.isEmpty)
    let legacy = host.open()
    host.remove(in: legacy)
    #expect(host.removals == [.removeVaultKey(.with { $0.keyID = host.id })])
}

@MainActor @Test(arguments: [true, false]) func a3878_incompletePrioritySupportIsNeverLegacy(_ checked: Bool) {
    let host = A3878Vault(voice: true)
    host.vault.checkedOriginalEdits = checked
    host.vault.checkedOrder = !checked
    host.vault.pools = []
    let feed = host.open()
    host.remove(in: feed)
    host.vault.checkedOrder = false
    host.vault.checkedOriginalEdits = false
    feed.reload()
    host.remove(in: feed)
    #expect(host.removals.isEmpty)
}

@MainActor @Test(arguments: [true, false]) func a3878_onlyTheMatchingOriginalCanBeRemoved(_ voice: Bool) throws {
    let host = A3878Vault(voice: voice)
    let feed = host.open()
    let valid = host.vault
    let list = try #require(valid.pools.first)
    host.vault.pools[0].keys[0].masked = "abcd••••wxyz"
    feed.reload()
    host.remove(in: feed)
    host.vault = valid
    host.vault.keys[0].setMs += 1
    feed.reload()
    host.remove(in: feed)
    host.vault = valid
    host.vault.keys += valid.keys
    feed.reload()
    host.remove(in: feed)
    host.vault = valid
    host.vault.checkedOriginalEdits = false
    feed.reload()
    host.remove(in: feed)
    #expect(host.removals.isEmpty)
    host.vault = valid
    feed.reload()
    host.remove(in: feed)
    var change = BNChangeVaultPool()
    change.providerID = host.id
    if voice { change.removeOriginal = list } else { change.removeCustom = list }
    #expect(host.removals == [.changeVaultPool(change)])
}
