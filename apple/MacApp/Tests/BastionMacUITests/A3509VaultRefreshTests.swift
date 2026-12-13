import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private final class A3509VaultHost {
    var vault = BNVault.with {
        $0.keys = [.with { $0.keyID = "elevenlabs"; $0.name = "ElevenLabs"; $0.masked = "••••"; $0.builtin = true }]
        $0.pools = [.with {
            $0.providerID = "elevenlabs"
            $0.checkedEdits = true
            $0.keys = [.with { $0.keyID = "primary"; $0.name = "Default"; $0.masked = "••••" }]
        }]
    }
    var ready = true
    var deferred = false
    var reply: (@MainActor (DashboardCommands.Answer) -> Void)?
    var removed: [String] = []
    var checked: [BNVaultPool] = []

    func make() -> VaultFeed {
        let feed = VaultFeed(source: VaultSource(hosts: { [self] in
            [VaultHost(id: "home", name: "Home", isReady: ready)]
        }, current: { "home" }, send: { [self] _, command, done in
            switch command {
            case .listVault:
                if deferred { reply = done } else { done(.success(.vault(vault))) }
            case .readXAccount:
                done(.success(.xAccount(BNXAccount())))
            case .removeVaultKey(let removal):
                removed.append(removal.keyID)
                done(.success(.vault(vault)))
            case .changeVaultPool(let change):
                checked.append(change.removeOriginal)
                done(.success(.vault(vault)))
            default:
                Issue.record("Unexpected Vault command")
                done(.failure(.unexpected))
            }
        }))
        feed.appeared()
        return feed
    }
}

@MainActor @Test func a3509_pendingOrFailedKeyRefreshNeverBecomesLegacyRemoval() throws {
    let host = A3509VaultHost()
    let feed = host.make()
    let row = "elevenlabs"
    func attempt() {
        feed.askRemove(row, hostID: "home")
        feed.confirmRemove(row, hostID: "home")
    }

    feed.askRemove(row, hostID: "home")
    #expect(feed.facts.row(row)?.question != nil)
    host.deferred = true
    feed.providerChanged(on: "home", refresh: true)
    #expect(feed.facts.row(row)?.question == nil)
    feed.confirmRemove(row, hostID: "home")
    attempt()
    let fail = try #require(host.reply)
    fail(.failure(.unexpected))
    attempt()
    #expect(host.removed.isEmpty && host.checked.isEmpty)

    host.vault.pools[0].keys[0].name = "Replacement"
    host.deferred = false
    feed.reload()
    feed.confirmRemove(row, hostID: "home")
    #expect(host.removed.isEmpty && host.checked.isEmpty)
    attempt()
    #expect(host.removed.isEmpty && host.checked == host.vault.pools)
}

@MainActor @Test func a3509_badPoolsAndLostConnectionsBlockRemovalButARealLegacyListWorks() {
    let host = A3509VaultHost()
    host.vault.pools[0].keys = []
    let feed = host.make()
    func attempt() {
        feed.askRemove("elevenlabs", hostID: "home")
        feed.confirmRemove("elevenlabs", hostID: "home")
    }
    attempt()
    #expect(host.removed.isEmpty && host.checked.isEmpty)
    host.vault.pools = []
    feed.reload()
    feed.askRemove("elevenlabs", hostID: "home")
    host.ready = false
    feed.hostsChanged()
    attempt()
    host.ready = true
    feed.hostsChanged()
    feed.confirmRemove("elevenlabs", hostID: "home")
    #expect(host.removed.isEmpty && host.checked.isEmpty)
    attempt()
    #expect(host.removed == ["elevenlabs"] && host.checked.isEmpty)
}
