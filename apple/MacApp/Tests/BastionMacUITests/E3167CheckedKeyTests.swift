import BastionKit
import Foundation
import Testing

@testable import BastionMacUI

@MainActor private final class E3167Host {
    var pool: BNVaultPool = .with {
        $0.checkedEdits = true
        $0.providerID = "elevenlabs"
        $0.name = "ElevenLabs"
        $0.keys = [
            .with { $0.keyID = "primary"; $0.name = "Original"; $0.masked = "••••"; $0.setMs = 10 },
            .with { $0.keyID = "second"; $0.name = "Weekend"; $0.masked = "••••"; $0.setMs = 11 },
        ]
    }
    var inactive = false
    var last: BNChangeVaultPool?
    var reads = 0

    func make() -> VaultFeed {
        let feed = VaultFeed(source: VaultSource(hosts: {
            [VaultHost(id: "a", name: "First", isReady: true)]
        }, current: { "a" }, send: { [self] _, command, done in
            switch command {
            case .listVault:
                reads += 1
                var vault = BNVault()
                if inactive { vault.inactivePools = [pool] } else { vault.pools = [pool] }
                done(.success(.vault(vault)))
            case .readXAccount:
                done(.success(.xAccount(BNXAccount())))
            case .changeVaultPool(let change):
                last = change
                done(.failure(DashboardCommandFailure("Denied " + change.checked.save.value)))
            default:
                Issue.record("Unexpected Vault command")
                done(.failure(.unexpected))
            }
        }))
        feed.appeared()
        return feed
    }
}

@MainActor @Test func e3167_replacementChecksThePreviousIdentityAndRedactsFailures() throws {
    let host = E3167Host()
    let feed = host.make()
    let pool = try #require(feed.facts.pools.first)
    feed.editPool(.replace, keyID: "second", in: pool, hostID: "a")
    let edit = try #require(feed.facts.poolEdit)
    feed.typePool(UUID().uuidString, secure: true, edit: edit)
    feed.savePoolEdit(edit)
    let change = try #require(host.last?.checked)
    #expect(change.previousSetMs == 11 && change.previousName == "Weekend")
    #expect(change.save.keyID == "second" && !change.save.value.isEmpty)
    #expect(feed.facts.poolErrors[pool.statusID] == "Denied ••••")
    #expect(host.reads == 2 && feed.draft(VaultFeed.poolValue).isEmpty)
}

@MainActor @Test func e3167_checkedDeletionDistinguishesActiveAndInactivePools() throws {
    for inactive in [false, true] {
        let host = E3167Host()
        host.inactive = inactive
        if inactive { host.pool.keys.removeFirst() }
        let feed = host.make()
        let pools = inactive ? feed.facts.inactivePools : feed.facts.pools
        let pool = try #require(pools.first)
        feed.editPool(inactive ? .removeInactive : .remove, keyID: "second", in: pool, hostID: "a")
        feed.savePoolEdit(try #require(feed.facts.poolEdit))
        let edit = try #require(host.last?.checked)
        #expect(edit.previousSetMs == 11 && edit.previousName == "Weekend")
        #expect(edit.removeInactiveID == (inactive ? "second" : ""))
        #expect(edit.removeID == (inactive ? "" : "second"))
    }
}
