import BastionKit
import Testing

@testable import BastionMacUI

private func a3153Resource(_ endpoint: String) -> BNVaultPool {
    var key = BNVaultKey()
    key.keyID = "secondary"
    key.name = "Spare"
    key.masked = "••••"
    var pool = BNVaultPool()
    pool.providerID = "azure"
    pool.name = "Azure"
    pool.endpoint = endpoint
    pool.keys = [key]
    return pool
}

@Test func a3153_removeLabelsDistinguishResourcesAtTheSameHost() {
    for resource in ["east.example.com", "east.example.com:443", "east.example.com:8443"] {
        let pool = a3153Resource("https://\(resource)")
        #expect(pool.isInactiveBackupList)
        #expect(pool.scope.contains(resource))
        #expect(pool.removalLabel(for: "Spare") == "Remove Spare from Azure at \(resource)")
    }
    for authority in ["user@east.example.com", "user%40east.example.com", "east.example.com:bad", "east.example.com/path"] {
        let pool = a3153Resource("https://\(authority)")
        #expect(!pool.isInactiveBackupList)
        #expect(!pool.scope.contains(authority))
        #expect(pool.removalLabel(for: "Spare") == "Remove Spare from Azure")
    }
}

@MainActor @Test(arguments: [false, true])
func a3153_refreshCancelsTheInactiveRemovalEvenWhenTheListIsUnchanged(fails: Bool) throws {
    let pool = a3153Resource("https://east.example.com:8443")
    var vault = BNVault()
    vault.inactivePools = [pool]
    var reads = 0
    let feed = VaultFeed(source: VaultSource(
        hosts: { [VaultHost(id: "one", name: "First", isReady: true)] },
        current: { "one" },
        send: { _, command, reply in
            switch command {
            case .listVault:
                reads += 1
                reply(fails && reads == 2 ? .failure(.unexpected) : .success(.vault(vault)))
            case .readXAccount:
                reply(.success(.xAccount(BNXAccount())))
            default:
                Issue.record("A stale removal must not send a command")
                reply(.failure(.unexpected))
            }
        }))
    feed.appeared()
    feed.editPool(.removeInactive, keyID: "secondary", in: pool, hostID: "one")
    let edit = try #require(feed.facts.poolEdit)
    feed.reload()
    #expect(feed.facts.poolEdit == nil)
    #expect((feed.facts.refreshError != nil) == fails)
    if fails { feed.reload() }
    #expect(feed.facts.poolEnabled)
    #expect(feed.facts.inactivePools == [pool])
    feed.savePoolEdit(edit)
}
