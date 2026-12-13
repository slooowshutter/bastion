import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private final class E3190Machine {
    var pool: BNVaultPool? = .with {
        $0.checkedEdits = true
        $0.providerID = "weather"
        $0.name = "Weather"
        $0.keys = [
            .with { $0.keyID = "backup"; $0.name = "Quiet"; $0.setMs = 7; $0.masked = "••••" },
            .with { $0.keyID = "primary"; $0.name = "Daily"; $0.setMs = 8; $0.masked = "••••" },
        ]
    }
    var sent: [BNCommand.OneOf_Body] = []
    var reads = 0

    func make() -> VaultFeed {
        let feed = VaultFeed(source: VaultSource(hosts: {
            [VaultHost(id: "a", name: "One", isReady: true), VaultHost(id: "b", name: "Two", isReady: true)]
        }, current: { "a" }, send: { [self] _, command, reply in
            switch command {
            case .listVault:
                reads += 1
                var vault = BNVault()
                vault.keys = [.with { $0.keyID = "weather"; $0.name = "Weather"; $0.masked = "••••" }]
                if let pool { vault.pools = [pool] }
                reply(.success(.vault(vault)))
            case .readXAccount:
                reply(.success(.xAccount(BNXAccount())))
            default:
                sent.append(command)
                reply(.failure(DashboardCommandFailure("Refresh the Vault.")))
            }
        }))
        feed.appeared()
        return feed
    }
}

@MainActor @Test func e3190_removeChecksTheWholeDisplayedPoolAndRefreshesOnConflict() throws {
    let host = E3190Machine()
    let feed = host.make()
    let original = try #require(host.pool)
    feed.askRemove("weather", hostID: "a")
    #expect(feed.facts.row("weather")?.question?.contains("deletes its alternatives") == true)
    host.pool?.keys.reverse()
    let before = host.reads
    feed.confirmRemove("weather", hostID: "a")
    #expect(host.sent == [.changeVaultPool(.with { $0.providerID = "weather"; $0.removeCustom = original })])
    #expect(host.reads == before + 1)
    #expect(feed.facts.pools.first == host.pool)
    #expect(feed.facts.row("weather")?.error != nil)
    #expect(feed.facts.row("weather")?.question == nil)
}

@MainActor @Test func e3190_refreshCloseOrChangingMachinesCancelsConfirmation() {
    let host = E3190Machine()
    let feed = host.make()
    feed.askRemove("weather", hostID: "a")
    host.pool?.keys[0].setMs += 1
    feed.disappeared()
    feed.appeared()
    feed.confirmRemove("weather", hostID: "a")
    feed.askRemove("weather", hostID: "a")
    feed.windowWillClose()
    feed.confirmRemove("weather", hostID: "a")
    feed.askRemove("weather", hostID: "a")
    feed.chooseHost("b")
    feed.confirmRemove("weather", hostID: "b")
    #expect(host.sent.isEmpty)
    host.pool = nil
    feed.chooseHost("a")
    feed.askRemove("weather", hostID: "a")
    feed.confirmRemove("weather", hostID: "a")
    #expect(host.sent == [.removeVaultKey(.with { $0.keyID = "weather" })])
}
