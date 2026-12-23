import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

@MainActor private final class PoolHost4455 {
    let value = BastionID.make()
    var reads = 0
    var writes = 0
    var vault = BNVault.with {
        $0.checkedOrder = true
        $0.pools = [.with {
            $0.providerID = "azure"
            $0.endpoint = "https://east.example.com"
            $0.name = "Microsoft Azure"
            $0.checkedEdits = true
            $0.keys = [
                .with { $0.keyID = "primary"; $0.builtin = true; $0.name = "Main"; $0.setMs = 1; $0.masked = "••••" },
                .with { $0.keyID = BastionID.make(); $0.name = "Work"; $0.setMs = 2; $0.masked = "••••" },
                .with { $0.keyID = BastionID.make(); $0.name = "Other"; $0.setMs = 3; $0.masked = "••••" }
            ]
        }]
    }
    var answer: BNCommandResult.OneOf_Result?

    func open() -> VaultFeed {
        let feed = VaultFeed(source: .init(hosts: {
            [.init(id: "a", name: "First", isReady: true), .init(id: "b", name: "Second", isReady: true)]
        }, current: { "a" }, send: { [self] _, command, done in
            switch command {
            case .listVault:
                reads += 1
                done(.success(.vault(vault)))
            case .readXAccount: done(.success(.xAccount(.init())))
            case .changeVaultPool:
                writes += 1
                done(.success(answer ?? .vault(vault)))
            default:
                Issue.record("Unexpected command")
                done(.failure(.unexpected))
            }
        }))
        feed.appeared()
        return feed
    }

    func response(adding: Bool) -> BNVault {
        var reply = vault
        if adding {
            reply.pools[0].keys.append(.with { $0.keyID = BastionID.make(); $0.name = "New" })
        }
        let index = adding ? reply.pools[0].keys.count - 1 : 1
        reply.pools[0].keys[index].setMs = 4
        reply.pools[0].keys[index].masked = String(value.prefix(4)) + "••••" + String(value.suffix(4))
        return reply
    }

    func save(_ feed: VaultFeed, adding: Bool) throws {
        let pool = try #require(feed.facts.pools.first)
        feed.editPool(adding ? .add : .replace, keyID: adding ? "" : pool.keys[1].keyID, in: pool, hostID: "a")
        let edit = try #require(feed.facts.poolEdit)
        if adding { feed.typePool("New", secure: false, edit: edit) }
        feed.typePool(value, secure: true, edit: edit)
        feed.savePoolEdit(edit)
    }
}

@MainActor @Test(arguments: [true, false])
func a4455_verifyTheSingleChangedBackupBeforeShowingIt(_ adding: Bool) throws {
    let host = PoolHost4455()
    let feed = host.open()
    let saved = host.response(adding: adding)
    host.answer = .vault(saved)
    try host.save(feed, adding: adding)
    #expect(feed.facts.pools == saved.pools && feed.facts.poolErrors.isEmpty)
    #expect(feed.facts.poolBusy == nil && feed.facts.poolEdit == nil && feed.drafts.isEmpty)
    #expect(host.reads == 1 && host.writes == 1)
}

@MainActor @Test(arguments: [true, false])
func a4455_malformedOrLeakingBackupRepliesStayOutOfThePage(_ adding: Bool) throws {
    let host = PoolHost4455()
    let feed = host.open()
    let saved = host.response(adding: adding)
    let index = adding ? saved.pools[0].keys.count - 1 : 1
    let other = saved.pools[0].keys[2]
    let selected = saved.pools[0].keys[index]
    let invalid: [(inout BNVault) -> Void] = [
        { $0 = host.vault }, { $0.pools = [] }, { $0.pools.append(saved.pools[0]) },
        { $0.pools[0].endpoint = "https://west.example.com" }, { $0.pools[0].providerID = "openrouter" },
        { $0.pools[0].checkedEdits = false }, { $0.pools[0].keys[index].keyID = "invalid" },
        { $0.pools[0].keys[index].keyID = other.keyID }, { $0.pools[0].keys[index].setMs = adding ? 0 : 2 },
        { $0.inactivePools = [.with { $0.providerID = "elevenlabs"; $0.keys = [selected] }] },
        { $0.pools[0].keys[index].name = "Changed" }, { $0.pools[0].keys[index].masked = "••••" },
        { $0.pools[0].keys[index].masked = "xxxx••••yyyy" }, { $0.pools[0].keys.swapAt(index, 2) },
        { $0.pools[0].keys[2].setMs += 1 }, { $0.keys = [.with { $0.name = "Hidden " + host.value }] },
        { $0.inactivePools = [.with { $0.name = host.value.uppercased() }] }
    ]
    for edit in invalid {
        var bad = saved
        edit(&bad)
        host.answer = .vault(bad)
        try host.save(feed, adding: adding)
        let safe = feed.facts.pools == host.vault.pools && !String(describing: feed.facts).contains(host.value)
        #expect(safe && feed.drafts.isEmpty && feed.facts.poolBusy == nil)
        #expect(feed.facts.poolErrors["azure"] == "This Mac didn’t confirm the change. Refresh the Vault.")
    }
    #expect(host.reads == 1 && host.writes == invalid.count)
}

@MainActor @Test func a4455_legacySpeechDoesNotEchoTheBareCredentialInAnotherRow() throws {
    let host = PoolHost4455()
    host.vault.pools[0].name = "Azure Speech"
    host.vault.pools[0].providerID = BastionID.make()
    host.vault.pools[0].endpoint = ""
    let pool = host.vault.pools[0]
    let feed = host.open()
    let value = "region:" + host.value
    var reply = host.response(adding: false)
    reply.pools[0].keys[1].masked = String(value.prefix(4)) + "••••" + String(value.suffix(4))
    reply.keys = [.with { $0.use = "Account " + host.value }]
    host.answer = .vault(reply)
    feed.editPool(.replace, keyID: pool.keys[1].keyID, in: pool, hostID: "a")
    let edit = try #require(feed.facts.poolEdit)
    feed.typePool(value, secure: true, edit: edit)
    feed.savePoolEdit(edit)
    #expect(feed.facts.poolErrors[pool.statusID] != nil && feed.facts.keys.isEmpty)
    #expect(host.reads == 1 && host.writes == 1)
}

@MainActor @Test(arguments: [true, false])
func a4455_priorityRequiresTheRequestedPermutationWithoutSubstitutions(_ checked: Bool) throws {
    let host = PoolHost4455()
    host.vault.checkedOrder = checked
    let feed = host.open()
    let shown = host.vault.pools[0]
    var moved = host.vault
    moved.pools[0].keys.swapAt(0, 1)
    var duplicate = moved
    duplicate.pools[0].keys[2] = shown.keys[1]
    var changed = moved
    changed.pools[0].keys[2].keyID = BastionID.make()
    var stale = moved
    stale.pools[0].keys[2].setMs += 1
    let rejected: [BNCommandResult.OneOf_Result] = [.vault(host.vault), .vault(duplicate), .vault(changed), .vault(stale), .done(.init())]
    for result in rejected {
        host.answer = result
        feed.movePoolKey("primary", up: false, in: shown, hostID: "a")
        #expect(feed.facts.poolErrors["azure"] != nil && feed.facts.pools == [shown])
    }
    host.answer = .vault(moved)
    feed.movePoolKey("primary", up: false, in: shown, hostID: "a")
    #expect(feed.facts.pools == moved.pools && feed.facts.poolErrors.isEmpty)
    #expect(host.reads == 1 && host.writes == rejected.count + 1)
}

@MainActor @Test func a4455_checkedEditsCannotDowngradeWithinTheSameResourceAndVisit() throws {
    let host = PoolHost4455()
    let feed = host.open()
    host.vault.pools[0].checkedEdits = false
    feed.reload()
    try host.save(feed, adding: true)
    try host.save(feed, adding: false)
    #expect(host.writes == 0 && feed.drafts.isEmpty)
    var inactive = host.vault.pools[0]
    inactive.keys.removeFirst()
    host.vault.inactivePools = [inactive]
    host.vault.pools[0].endpoint = "https://west.example.com"
    feed.reload()
    feed.editPool(.removeInactive, keyID: inactive.keys[0].keyID, in: inactive, hostID: "a")
    feed.savePoolEdit(try #require(feed.facts.poolEdit))
    #expect(host.writes == 0 && feed.facts.poolErrors[inactive.statusID] != nil)
    try host.save(feed, adding: true)
    #expect(host.writes == 1)
    host.vault.pools[0].endpoint = inactive.endpoint
    host.vault.inactivePools = []
    feed.chooseHost("b")
    feed.chooseHost("a")
    var legacy = host.response(adding: true)
    legacy.pools[0].keys[3].setMs = 0
    legacy.pools[0].keys[3].masked = "••••"
    host.answer = .vault(legacy)
    try host.save(feed, adding: true)
    #expect(host.writes == 2 && host.reads == 5)
    #expect(feed.facts.poolErrors.isEmpty && feed.facts.pools == legacy.pools)
}

@MainActor @Test func a4455_providersWithoutEndpointsHaveSeparateCapabilities() throws {
    let host = PoolHost4455()
    host.vault.pools[0].providerID = "openrouter"
    host.vault.pools[0].name = "OpenRouter"
    host.vault.pools[0].endpoint = ""
    let feed = host.open()
    host.vault.pools[0].providerID = "elevenlabs"
    host.vault.pools[0].name = "ElevenLabs"
    host.vault.pools[0].checkedEdits = false
    feed.reload()
    host.answer = .vault(host.response(adding: false))
    try host.save(feed, adding: false)
    #expect(host.reads == 2 && host.writes == 1 && feed.facts.poolErrors.isEmpty)
}
