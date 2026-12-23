import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private final class A4438Vault {
    var vault = BNVault.with {
        $0.checkedOrder = true
        $0.pools = [.with {
            $0.providerID = "openrouter"
            $0.name = "Studio"
            $0.checkedEdits = true
            $0.keys = [
                .with { $0.keyID = "primary"; $0.name = "Original"; $0.masked = "••••"; $0.setMs = 1 },
                .with { $0.keyID = BastionID.make(); $0.name = "Work"; $0.masked = "••••"; $0.setMs = 2 },
                .with { $0.keyID = BastionID.make(); $0.name = "Travel"; $0.masked = "••••"; $0.setMs = 3 },
            ]
        }]
    }
    var changes: [BNChangeVaultPool] = []
    var pending: (@MainActor (DashboardCommands.Answer) -> Void)?

    func feed() -> VaultFeed {
        let feed = VaultFeed(source: VaultSource(hosts: {
            [.init(id: "a", name: "First", isReady: true)]
        }, current: { "a" }, send: { [self] id, body, done in
            switch body {
            case .listVault: done(.success(.vault(vault)))
            case .readXAccount: done(.success(.xAccount(.init())))
            case .changeVaultPool(let change):
                #expect(id == "a" && pending == nil)
                changes.append(change)
                pending = done
            default:
                Issue.record("Unexpected command")
                done(.failure(.unexpected))
            }
        }))
        feed.appeared()
        return feed
    }
}

@MainActor @Test func a4438_originalMovesToLastInOneCheckedWrite() throws {
    let owner = A4438Vault()
    let feed = owner.feed()
    let pool = try #require(feed.facts.pools.first)
    let ids = pool.keys.map(\.keyID)
    let listing = try #require(feed.facts.checkedOrderListing)
    for id in [ids[2], BastionID.make()] {
        feed.movePoolKey(id, move: .last, in: pool, hostID: "a", listing: listing)
    }
    #expect(owner.changes.isEmpty)
    for id in ["primary", "primary", ids[1]] {
        feed.movePoolKey(id, move: .last, in: pool, hostID: "a", listing: listing)
    }
    let change = try #require(owner.changes.first)
    #expect(change.providerID == pool.providerID && change.checkedOrder.expected == pool)
    #expect(change.checkedOrder.order.previousIds == ids)
    #expect(change.checkedOrder.order.keyIds == [ids[1], ids[2], ids[0]])
    owner.pending?(.failure(.unexpected))
    #expect(owner.changes.count == 1)
}

@MainActor @Test func a4438_lastRejectsStaleHiddenInactiveAndUncheckedVaultLists() throws {
    let owner = A4438Vault()
    let feed = owner.feed()
    let pool = try #require(feed.facts.pools.first)
    let id = pool.keys[1].keyID
    let listing = try #require(feed.facts.checkedOrderListing)
    feed.disappeared()
    feed.movePoolKey(id, move: .last, in: pool, hostID: "a", listing: listing)
    feed.appeared()
    feed.movePoolKey(id, move: .last, in: pool, hostID: "a", listing: listing)
    feed.movePoolKey(id, move: .last, in: pool, hostID: "a")
    var inactive = pool
    inactive.keys.removeFirst()
    owner.vault.pools = []
    owner.vault.inactivePools = [inactive]
    feed.reload()
    feed.movePoolKey(id, move: .last, in: inactive, hostID: "a", listing: feed.facts.checkedOrderListing)
    #expect(owner.changes.isEmpty)

    let legacy = A4438Vault()
    legacy.vault.checkedOrder = false
    let oldFeed = legacy.feed()
    let oldPool = try #require(oldFeed.facts.pools.first)
    #expect(oldFeed.facts.checkedOrderListing == nil)
    oldFeed.movePoolKey("primary", move: .last, in: oldPool, hostID: "a")
    #expect(legacy.changes.isEmpty)
}

@MainActor @Test func a4438_headerDemotesTheMiddleBackupOnlyForTheCurrentRevision() {
    var list = BNMcpHeaderList.with {
        $0.revision = BastionID.make()
        $0.keys = A4438Vault().vault.pools[0].keys.map { key in
            .with { $0.keyID = key.keyID; $0.name = key.name }
        }
    }
    let ids = list.keys.map(\.keyID)
    let draft = McpHeaderKeyDraft()
    var moves = [[String]]()
    let submit: McpHeaderKeyDraft.Submit = { revision, action in
        #expect(revision == list.revision)
        guard case .order(let order) = action else { Issue.record("Unexpected header change"); return }
        moves.append(order.keyIds)
    }
    draft.present(list)
    let old = draft.visit
    list.revision = BastionID.make()
    draft.present(list)
    draft.move(ids[1], move: .last, visit: old, submit: submit)
    draft.move(ids[2], move: .last, visit: draft.visit, submit: submit)
    draft.move(BastionID.make(), move: .last, visit: draft.visit, submit: submit)
    draft.begin(.rename, keyID: ids[1], visit: draft.visit)
    draft.move(ids[1], move: .last, visit: draft.visit, submit: submit)
    var duplicate = list
    duplicate.keys[0].keyID = ids[2]
    draft.present(duplicate)
    draft.move(ids[1], move: .last, visit: draft.visit, submit: submit)
    #expect(moves.isEmpty)
    draft.present(list)
    let visit = draft.visit
    draft.move(ids[1], move: .last, visit: visit, submit: submit)
    draft.move(ids[1], move: .last, visit: visit, submit: submit)
    #expect(moves == [[ids[0], ids[2], ids[1]]])
}

@MainActor @Test func a4438_lastMenuActionIsHiddenAtTheEnd() {
    _ = NSApplication.shared
    @MainActor func height(_ index: Int, _ count: Int) -> CGFloat {
        NSHostingView(rootView: KeyPriorityLastButton(name: "Work", index: index, count: count) {
            Issue.record("Mounting must not reorder keys")
        }).fittingSize.height
    }
    #expect(height(0, 3) > 0 && height(1, 3) > 0)
    #expect(height(2, 3) == 0 && height(0, 1) == 0)
}
