import BastionKit
import Foundation
import Testing

@testable import BastionMacUI

@MainActor private final class A3166Host {
    var vault: BNVault = .with {
        $0.pools = [.with {
            $0.providerID = "elevenlabs"
            $0.name = "ElevenLabs"
            $0.keys = [
                .with { $0.keyID = "primary"; $0.name = "Original"; $0.masked = "••••" },
                .with { $0.keyID = "other"; $0.name = "Other"; $0.masked = "••••" },
            ]
        }]
    }
    let value = UUID().uuidString
    var reads: [String] = []
    private var pending: (@MainActor (DashboardCommands.Answer) -> Void)?

    func finish(_ answer: DashboardCommands.Answer) throws {
        let reply = try #require(pending)
        pending = nil
        reply(answer)
    }

    func make() -> VaultFeed {
        let feed = VaultFeed(source: VaultSource(hosts: {
            [VaultHost(id: "a", name: "First", isReady: true), VaultHost(id: "b", name: "Second", isReady: true)]
        }, current: { "a" }, send: { [self] host, command, done in
            switch command {
            case .listVault:
                reads.append(host)
                done(.success(.vault(host == "a" ? vault : BNVault())))
            case .readXAccount:
                done(.success(.xAccount(BNXAccount())))
            case .changeVaultPool:
                #expect(pending == nil)
                pending = done
            default:
                Issue.record("Unexpected Vault command")
                done(.failure(.unexpected))
            }
        }))
        feed.appeared()
        return feed
    }

    func saving() throws -> VaultFeed {
        let feed = make()
        let pool = try #require(feed.facts.pools.first)
        feed.editPool(.add, in: pool, hostID: "a")
        let edit = try #require(feed.facts.poolEdit)
        feed.typePool("New", secure: false, edit: edit)
        feed.typePool(value, secure: true, edit: edit)
        feed.savePoolEdit(edit)
        #expect(feed.draft(VaultFeed.poolValue).isEmpty)
        feed.disappeared()
        feed.appeared()
        #expect(feed.facts.poolBusy == pool.providerID)
        #expect(reads == ["a"])
        return feed
    }
}

@MainActor @Test func a3166_reopeningDuringValidationRefreshesOnceAfterTheSave() throws {
    let host = A3166Host()
    let feed = try host.saving()
    feed.disappeared()
    feed.appeared()
    feed.hostsChanged()
    #expect(host.reads == ["a"])
    host.vault.pools[0].keys.append(.with { $0.keyID = "new"; $0.name = "New"; $0.masked = "••••" })
    try host.finish(.success(.vault(host.vault)))
    #expect(host.reads == ["a", "a"])
    #expect(feed.facts.pools == host.vault.pools)
    #expect(feed.facts.poolEdit == nil && feed.facts.poolEnabled && feed.drafts.isEmpty)
}

@MainActor @Test func a3166_reopeningDoesNotHideTheRedactedValidationError() throws {
    let host = A3166Host()
    let feed = try host.saving()
    try host.finish(.failure(DashboardCommandFailure("Denied \(host.value)")))
    #expect(host.reads == ["a", "a"])
    #expect(feed.facts.poolErrors["elevenlabs"] == "Denied ••••")
    #expect(feed.facts.poolEdit?.mode == .add && feed.facts.poolEnabled)
    #expect(feed.draft(VaultFeed.poolValue).isEmpty)
}

@MainActor @Test func a3166_aPendingRefreshBelongsToOneVisit() throws {
    let host = A3166Host()
    let feed = try host.saving()
    feed.chooseHost("b")
    feed.chooseHost("a")
    try host.finish(.success(.vault(BNVault())))
    #expect(feed.facts.pools == host.vault.pools && feed.drafts.isEmpty)
    let pool = try #require(feed.facts.pools.first)
    feed.movePoolKey("other", up: true, in: pool, hostID: "a")
    host.vault.pools[0].keys.reverse()
    try host.finish(.success(.vault(host.vault)))
    #expect(host.reads == ["a", "b", "a"])
}

@MainActor @Test func a3166_orderConflictAndReappearanceShareOneRefresh() throws {
    let host = A3166Host()
    let feed = host.make()
    let pool = try #require(feed.facts.pools.first)
    feed.movePoolKey("other", up: true, in: pool, hostID: "a")
    feed.disappeared()
    feed.appeared()
    host.vault.pools[0].keys.reverse()
    try host.finish(.failure(DashboardCommandFailure("Order changed")))
    #expect(host.reads == ["a", "a"])
    #expect(feed.facts.pools == host.vault.pools)
    #expect(feed.facts.poolErrors[pool.statusID] == "Order changed")
}

@MainActor @Test func a3166_elevenLabsDistinguishesTalkFromDirectSpeech() {
    let steps = VaultElevenLabs.steps.joined(separator: " ")
    #expect(steps.contains("only for Talk") && steps.contains("Text to Speech"))
    let pool = A3166Host().vault.pools[0]
    #expect(pool.scope.contains("Text to Speech") && pool.scope.contains("alternative"))
}
