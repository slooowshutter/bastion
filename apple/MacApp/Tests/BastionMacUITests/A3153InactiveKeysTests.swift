import BastionKit
import Testing

@testable import BastionMacUI

private func a3153Pool(_ resource: String, active: Bool = false) -> BNVaultPool {
    var pool = BNVaultPool()
    pool.name = "Azure"
    pool.providerID = "azure"
    pool.endpoint = "https://\(resource).example.com"
    var backup = BNVaultKey()
    backup.keyID = "backup"
    backup.name = "Secondary"
    backup.masked = "••••"
    pool.keys = [backup]
    if active {
        var original = backup
        original.keyID = "primary"
        original.name = "Original"
        pool.keys.insert(original, at: 0)
    }
    return pool
}

@MainActor private final class A3153Host {
    var vault = BNVault()
    var changes: [BNChangeVaultPool] = []
    var ready = true
    var refuse = false

    func make() -> VaultFeed {
        let source = VaultSource(hosts: { [self] in
            [VaultHost(id: "one", name: "First", isReady: ready)]
        }, current: { "one" }, send: { [self] _, command, reply in
            switch command {
            case .listVault: reply(.success(.vault(vault)))
            case .readXAccount: reply(.success(.xAccount(BNXAccount())))
            case .listVoiceProviders: reply(.success(.voiceProviders(BNVoiceProviders())))
            case .changeVaultPool(let change):
                changes.append(change)
                if refuse { reply(.failure(.unexpected)); return }
                vault.inactivePools.removeAll { $0.endpoint == change.endpoint }
                reply(.success(.vault(vault)))
            default:
                Issue.record("Unexpected command")
                reply(.failure(.unexpected))
            }
        })
        let feed = VaultFeed(source: source)
        feed.appeared()
        return feed
    }
}

@MainActor @Test func a3153_onlyExplicitRemovalOfInactiveAlternatives() throws {
    let host = A3153Host()
    let old = a3153Pool("old")
    let other = a3153Pool("other")
    host.vault.inactivePools = [old, other]
    let feed = host.make()
    #expect(feed.facts.pools.isEmpty && feed.facts.inactivePools == [old, other])
    for mode in [VaultPoolEdit.Mode.rename, .replace, .remove] {
        feed.editPool(mode, keyID: "backup", in: old, hostID: "one")
    }
    feed.editPool(.add, in: old, hostID: "one")
    feed.editPool(.removeInactive, keyID: "backup", in: old, hostID: "two")
    #expect(feed.facts.poolEdit == nil)
    feed.editPool(.removeInactive, keyID: "backup", in: old, hostID: "one")
    let first = try #require(feed.facts.poolEdit)
    feed.cancelPoolEdit(first)
    feed.savePoolEdit(first)
    #expect(host.changes.isEmpty)
    feed.editPool(.removeInactive, keyID: "backup", in: old, hostID: "one")
    feed.savePoolEdit(try #require(feed.facts.poolEdit))
    #expect(host.changes.count == 1)
    let change = try #require(host.changes.first)
    #expect(change.endpoint == old.endpoint && change.providerID == old.providerID)
    #expect(change.action == .removeInactiveID("backup"))
    #expect(feed.facts.inactivePools == [other])
}

@MainActor @Test func a3153_reactivationInvalidatesConfirmationAndFailureStaysInItsResource() throws {
    let host = A3153Host()
    let old = a3153Pool("old")
    let active = a3153Pool("new", active: true)
    host.vault.pools = [active]
    host.vault.inactivePools = [old, a3153Pool("new"), active]
    let feed = host.make()
    #expect(feed.facts.inactivePools == [old])
    #expect(old.statusID != active.statusID)
    host.refuse = true
    feed.editPool(.removeInactive, keyID: "backup", in: old, hostID: "one")
    let edit = try #require(feed.facts.poolEdit)
    feed.savePoolEdit(edit)
    #expect(feed.facts.poolErrors[old.statusID] != nil)
    #expect(feed.facts.poolErrors[active.statusID] == nil)
    host.vault.pools = [a3153Pool("old", active: true)]
    host.vault.inactivePools = []
    feed.reload()
    #expect(feed.facts.poolEdit == nil)
    feed.savePoolEdit(edit)
    #expect(host.changes.count == 1)
}

@MainActor @Test func a3153_excludesUnknownAndUnsafeInactiveScopes() {
    var pool = a3153Pool("old")
    for address in ["file:///tmp", "https://someone@example.com", "https://example.com?x=y", ""] {
        pool.endpoint = address
        #expect(!pool.isInactiveBackupList)
    }
    pool.providerID = "x"
    #expect(!pool.isInactiveBackupList)
    pool.providerID = "openrouter"
    #expect(pool.isInactiveBackupList)
    pool.keys[0].masked = ""
    #expect(!pool.isInactiveBackupList)
}
