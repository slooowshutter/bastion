import BastionKit
import Foundation
import Testing

@testable import BastionMacUI

@MainActor private final class A4648Vault {
    var vault = BNVault.with {
        $0.pools = [.with {
            $0.checkedEdits = true
            $0.providerID = "openrouter"
            $0.name = "OpenRouter"
            $0.keys = [
                .with { $0.keyID = "primary"; $0.builtin = true; $0.name = "Main"; $0.masked = "••••"; $0.setMs = 1 },
                .with { $0.keyID = BastionID.make(); $0.name = "Work"; $0.masked = "••••"; $0.setMs = 2 },
            ]
        }]
    }
    var reads = 0
    var writes = 0
    var hold = false
    var pending: (@MainActor (DashboardCommands.Answer) -> Void)?

    func open() -> VaultFeed {
        let feed = VaultFeed(source: .init(
            hosts: { [.init(id: "a", name: "First", isReady: true), .init(id: "b", name: "Second", isReady: true)] },
            current: { "a" }, send: { [self] _, command, reply in
                switch command {
                case .listVault:
                    reads += 1
                    if hold { pending = reply } else { reply(.success(.vault(vault))) }
                case .readXAccount: reply(.success(.xAccount(.init())))
                case .changeVaultPool:
                    writes += 1
                    #expect(pending == nil)
                    pending = reply
                default:
                    Issue.record("Unexpected operation")
                    reply(.failure(.unexpected))
                }
            }))
        feed.appeared()
        return feed
    }

    func finish(_ result: DashboardCommands.Answer) throws {
        let callback = try #require(pending)
        pending = nil
        callback(result)
    }
}

@MainActor @Test(arguments: [false, true])
func a4648_capturedButtonsExpireOnIdenticalRefreshAndReturnToTheSamePool(_ checked: Bool) throws {
    let host = A4648Vault()
    host.vault.pools[0].checkedEdits = checked
    let feed = host.open()
    let pool = try #require(feed.facts.pools.first)
    for mode in [VaultPoolEdit.Mode.add, .replace, .remove, .rename] {
        let id = mode == .add ? "" : pool.keys[1].keyID
        let open = feed.poolEditAction(mode, keyID: id, in: pool, hostID: "a", shown: feed.facts)
        open()
        let old = try #require(feed.facts.poolEdit)
        if old.needsName { feed.typePool("Travel", secure: false, edit: old) }
        if old.needsValue { feed.typePool(UUID().uuidString, secure: true, edit: old) }
        #expect(feed.canSavePoolEdit(old))
        host.hold = true
        feed.reload()
        #expect(feed.facts.poolEdit == nil && feed.facts.poolEditExpired && feed.drafts.isEmpty)
        #expect(!feed.canSavePoolEdit(old))
        host.hold = false
        try host.finish(.success(.vault(host.vault)))
        open()
        #expect(feed.facts.poolEnabled && feed.facts.poolEdit == nil)
        let retained = feed.poolEditAction(mode, keyID: id, in: pool, hostID: "a", shown: feed.facts)
        host.vault.pools[0].keys.reverse()
        feed.reload()
        host.vault.pools[0] = pool
        feed.reload()
        retained()
        #expect(feed.facts.poolEdit == nil)
        feed.poolEditAction(mode, keyID: id, in: pool, hostID: "a", shown: feed.facts)()
        let current = try #require(feed.facts.poolEdit)
        #expect(current.id != old.id && !feed.facts.poolEditExpired)
        feed.typePool("Delayed", secure: false, edit: old)
        feed.typePool(UUID().uuidString, secure: true, edit: old)
        feed.cancelPoolEdit(old)
        feed.savePoolEdit(old)
        #expect(feed.facts.poolEdit == current && feed.draft(VaultFeed.poolValue).isEmpty)
        #expect(feed.draft(VaultFeed.poolName) == (mode == .rename ? "Work" : ""))
        feed.cancelPoolEdit(current)
        #expect(feed.drafts.isEmpty && host.writes == 0)
    }
}

@MainActor @Test func a4648_failedRefreshAndMachineSwitchInvalidateSecureCallbacks() throws {
    let host = A4648Vault()
    let feed = host.open()
    let pool = try #require(feed.facts.pools.first)
    let add = feed.poolEditAction(.add, in: pool, hostID: "a", shown: feed.facts)
    add()
    let old = try #require(feed.facts.poolEdit)
    feed.typePool(UUID().uuidString, secure: true, edit: old)
    host.hold = true
    feed.reload()
    try host.finish(.failure(.unexpected))
    add()
    #expect(feed.drafts.isEmpty && !feed.facts.poolEnabled && feed.facts.poolEdit == nil)
    host.hold = false
    feed.reload()
    let before = feed.poolEditAction(.add, in: pool, hostID: "a", shown: feed.facts)
    feed.chooseHost("b")
    feed.chooseHost("a")
    before()
    #expect(feed.facts.poolEdit == nil && !feed.facts.poolEditExpired)
    let current = feed.poolEditAction(.add, in: pool, hostID: "a", shown: feed.facts)
    current()
    let edit = try #require(feed.facts.poolEdit)
    feed.typePool(UUID().uuidString, secure: true, edit: edit)
    feed.disappeared()
    current()
    feed.typePool(UUID().uuidString, secure: true, edit: edit)
    feed.savePoolEdit(edit)
    #expect(feed.facts.poolEdit == nil && feed.drafts.isEmpty && host.writes == 0)
}

@MainActor @Test func a4648_pendingAddFailureKeepsTheReasonButStartsWithFreshBindings() throws {
    let host = A4648Vault()
    let feed = host.open()
    let pool = try #require(feed.facts.pools.first)
    feed.editPool(.add, in: pool, hostID: "a")
    let edit = try #require(feed.facts.poolEdit)
    feed.typePool("Travel", secure: false, edit: edit)
    feed.typePool(UUID().uuidString, secure: true, edit: edit)
    feed.savePoolEdit(edit)
    feed.disappeared()
    feed.appeared()
    #expect(host.reads == 1 && host.writes == 1 && feed.facts.poolBusy != nil)
    try host.finish(.failure(DashboardCommandFailure("Could not verify this key.")))
    let current = try #require(feed.facts.poolEdit)
    #expect(current.mode == .add && current.id != edit.id && !feed.facts.poolEditExpired)
    #expect(feed.facts.poolErrors[pool.statusID] == "Could not verify this key.")
    feed.typePool(UUID().uuidString, secure: true, edit: edit)
    feed.typePool("Late", secure: false, edit: edit)
    feed.savePoolEdit(edit)
    #expect(feed.drafts.isEmpty && !feed.canSavePoolEdit(current) && host.writes == 1 && host.reads == 2)
    feed.typePool("Travel", secure: false, edit: current)
    feed.typePool(UUID().uuidString, secure: true, edit: current)
    #expect(feed.canSavePoolEdit(current))
    feed.cancelPoolEdit(current)
    #expect(feed.drafts.isEmpty && feed.facts.poolErrors.isEmpty && host.writes == 1)
}

@MainActor @Test func a4648_freshRenameUsesTheNewListingExactlyOnce() throws {
    let host = A4648Vault()
    let feed = host.open()
    feed.reload()
    let pool = try #require(feed.facts.pools.first)
    feed.poolEditAction(.rename, keyID: pool.keys[1].keyID, in: pool, hostID: "a", shown: feed.facts)()
    let edit = try #require(feed.facts.poolEdit)
    feed.typePool("Other", secure: false, edit: edit)
    feed.savePoolEdit(edit)
    feed.savePoolEdit(edit)
    host.vault.pools[0].keys[1].name = "Other"
    try host.finish(.success(.vault(host.vault)))
    #expect(host.writes == 1 && host.reads == 2 && feed.facts.pools == host.vault.pools)
    #expect(feed.facts.poolEdit == nil && feed.drafts.isEmpty && !feed.facts.poolEditExpired)
}
