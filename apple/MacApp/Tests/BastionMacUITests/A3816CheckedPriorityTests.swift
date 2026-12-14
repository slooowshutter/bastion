import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class OrderHost3816 {
    var vault: BNVault
    var reads = 0
    var changes: [BNChangeVaultPool] = []
    var pending: (@MainActor (DashboardCommands.Answer) -> Void)?

    init(provider: String = "azure") {
        var pool = BNVaultPool()
        pool.providerID = provider
        pool.name = "Work"
        pool.checkedEdits = true
        if provider == "azure" { pool.endpoint = "https://studio.example.com" }
        pool.keys = [
            .with { $0.keyID = "primary"; $0.name = "First"; $0.masked = "••••"; $0.setMs = 1; $0.builtin = true },
            .with { $0.keyID = BastionID.make(); $0.name = "Second"; $0.masked = "••••"; $0.setMs = 2 }
        ]
        vault = BNVault()
        vault.pools = [pool]
        vault.checkedOrder = true
    }

    func make() -> VaultFeed {
        let source = VaultSource(hosts: {
            [VaultHost(id: "a", name: "First", isReady: true), VaultHost(id: "b", name: "Second", isReady: true)]
        }, current: { "a" }, send: { [self] id, body, done in
            switch body {
            case .listVault:
                reads += 1
                done(.success(.vault(vault)))
            case .readXAccount: done(.success(.xAccount(.init())))
            case .changeVaultPool(let change):
                #expect(pending == nil && id == "a")
                changes.append(change)
                pending = done
            default:
                Issue.record("Unexpected command")
                done(.failure(.unexpected))
            }
        })
        let feed = VaultFeed(source: source)
        feed.appeared()
        return feed
    }

    func finish(_ result: DashboardCommands.Answer) throws {
        let done = try #require(pending)
        pending = nil
        done(result)
    }
}

@MainActor @Test func a3816_prioritySendsTheDisplayedListAndCheckedReverseMove() throws {
    for id in ["azure", "elevenlabs", "openrouter", BastionID.make()] {
        let host = OrderHost3816(provider: id)
        let feed = host.make()
        let shown = try #require(feed.facts.pools.first)
        feed.movePoolKey("primary", up: false, in: shown, hostID: "a")
        let change = try #require(host.changes.first)
        guard case .checkedOrder(let checked) = change.action else {
            Issue.record("Unchecked priority change")
            return
        }
        #expect(change.providerID == id && change.endpoint == shown.endpoint)
        #expect(checked.hasExpected && checked.hasOrder)
        #expect(checked.expected == shown && checked.order.previousIds == shown.keys.map(\.keyID))
        #expect(checked.order.keyIds == Array(checked.order.previousIds.reversed()))
        host.vault.pools[0].keys.reverse()
        try host.finish(.success(.vault(host.vault)))
        feed.movePoolKey("primary", up: false, in: shown, hostID: "a")
        #expect(host.changes.count == 1)
        let updated = try #require(feed.facts.pools.first)
        feed.movePoolKey("primary", up: true, in: updated, hostID: "a")
        #expect(host.changes.count == 2)
        let inverse = try #require(host.changes.last?.checkedOrder)
        #expect(inverse.expected == updated && inverse.order.keyIds == checked.order.previousIds)
        try host.finish(.success(.vault(host.vault)))
    }
}

@MainActor @Test func a3816_concurrentReplacementRefreshesWithoutRetryOrDowngrade() throws {
    let host = OrderHost3816()
    let feed = host.make()
    let shown = try #require(feed.facts.pools.first)
    feed.movePoolKey("primary", up: false, in: shown, hostID: "a")
    host.vault.pools[0].keys[1].setMs += 1
    let before = host.reads
    try host.finish(.failure(.unexpected))
    #expect(host.reads == before + 1)
    #expect(feed.facts.pools.first == host.vault.pools.first)
    feed.movePoolKey("primary", up: false, in: shown, hostID: "a")
    #expect(host.changes.count == 1)
    host.vault.checkedOrder = false
    feed.reload()
    let changed = try #require(feed.facts.pools.first)
    feed.movePoolKey("primary", up: false, in: changed, hostID: "a")
    #expect(host.changes.count == 1)
    #expect(feed.facts.poolErrors[changed.statusID] != nil)
}

@MainActor @Test func a3816_legacyHostKeepsItsOwnPriorityCommandAndSwitchDropsOldReply() throws {
    let host = OrderHost3816()
    host.vault.checkedOrder = false
    let feed = host.make()
    let shown = try #require(feed.facts.pools.first)
    feed.movePoolKey("primary", up: false, in: shown, hostID: "a")
    let command = try #require(host.changes.first)
    guard case .order(let old) = command.action else {
        Issue.record("Legacy host received a new action")
        return
    }
    #expect(old.previousIds == shown.keys.map(\.keyID))
    host.vault.pools[0].keys.reverse()
    feed.chooseHost("b")
    try host.finish(.success(.vault(.init())))
    feed.movePoolKey("primary", up: false, in: shown, hostID: "a")
    #expect(host.changes.count == 1)
    #expect(feed.facts.pools.first == host.vault.pools.first)
}

@MainActor @Test func a3816_ambiguousOrIncompleteCheckedListsDoNotSend() throws {
    for mode in 0...4 {
        let host = OrderHost3816()
        let shown = host.vault.pools[0]
        switch mode {
        case 0: host.vault.pools.append(shown)
        case 1: host.vault.pools[0].keys[1].keyID = "primary"
        case 2: host.vault.pools[0].keys[0].keyID = "missing"
        case 3: host.vault.inactivePools.append(shown)
        default: host.vault.pools[0].keys[1].masked = ""
        }
        let feed = host.make()
        feed.movePoolKey("primary", up: false, in: host.vault.pools[0], hostID: "a")
        #expect(host.changes.isEmpty)
    }
}
