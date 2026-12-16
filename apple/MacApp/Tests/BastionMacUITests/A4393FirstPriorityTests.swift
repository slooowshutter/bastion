import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private final class A4393Priority {
    var vault = BNVault.with {
        $0.checkedOrder = true
        $0.pools = [.with {
            $0.providerID = "openrouter"
            $0.name = "Studio"
            $0.checkedEdits = true
            $0.keys = [
                .with { $0.keyID = BastionID.make(); $0.name = "Work"; $0.masked = "••••"; $0.setMs = 1 },
                .with { $0.keyID = "primary"; $0.name = "Original"; $0.masked = "••••"; $0.setMs = 2 },
                .with { $0.keyID = BastionID.make(); $0.name = "Travel"; $0.masked = "••••"; $0.setMs = 3 },
            ]
        }]
    }
    var changes: [BNChangeVaultPool] = []
    var pending: (@MainActor (DashboardCommands.Answer) -> Void)?

    func feed() -> VaultFeed {
        let source = VaultSource(hosts: {
            [.init(id: "a", name: "First", isReady: true), .init(id: "b", name: "Second", isReady: true)]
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
        })
        let feed = VaultFeed(source: source)
        feed.appeared()
        return feed
    }

    var headers: BNMcpHeaderList {
        .with {
            $0.revision = BastionID.make()
            $0.target.serverID = BastionID.make()
            $0.target.createdMs = 1
            $0.target.url = "https://example.invalid/tools"
            $0.target.headerName = "Authorization"
            $0.keys = vault.pools[0].keys.map { key in
                .with { $0.keyID = key.keyID; $0.name = key.name }
            }
        }
    }
}

@MainActor @Test func a4393_mountedArrowsSendOneCheckedPermutationAndOnlyPublicLabels() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    @MainActor func pressFirst<V: View>(_ view: V) async throws {
        let root = NSHostingView(rootView: view.frame(width: VaultMetrics.fieldWidth * 2).fixedSize(horizontal: false, vertical: true))
        let window = host(root, size: root.fittingSize)
        defer { window.close() }
        @MainActor func button(_ label: String) -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var nodes: [AnyObject] = [root]
            var seen = [ObjectIdentifier: AnyObject]()
            while let node = nodes.popLast() {
                guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
                if node.accessibilityLabel?() == label { return node }
                nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a923Until("enabled first priority control") { button("Move Travel to first")?.isAccessibilityEnabled?() == true }
        #expect(button("Move Work to first") == nil)
        #expect(button("Move Original to first") != nil)
        #expect(button("Move Original up") != nil && button("Move Original down") != nil)
        try #require(button("Move Travel to first")?.accessibilityPerformPress?() == true)
    }

    let owner = A4393Priority()
    let feed = owner.feed()
    let shown = try #require(feed.facts.pools.first)
    let listing = try #require(feed.facts.checkedOrderListing)
    let ids = shown.keys.map(\.keyID)
    let expected = [ids[2], ids[0], ids[1]]
    try await pressFirst(VaultPools(feed: feed, hostID: "a", tokens: Theme.defaultStyle))
    try await a923Until("one checked write") { owner.pending != nil }
    feed.movePoolKey(ids[1], move: .first, in: shown, hostID: "a", listing: listing)
    #expect(owner.changes.count == 1)
    let change = try #require(owner.changes.first)
    #expect(change.providerID == shown.providerID && change.endpoint == shown.endpoint)
    #expect(change.checkedOrder.expected == shown)
    #expect(change.checkedOrder.order.previousIds == ids && change.checkedOrder.order.keyIds == expected)
    owner.pending?(.failure(.unexpected))
    #expect(owner.changes.count == 1)

    let list = owner.headers
    var moves = [[String]]()
    try await pressFirst(McpHeaderKeyEditor(list: list, busy: false) { revision, action in
        #expect(revision == list.revision)
        guard case .order(let order) = action else { Issue.record("Unexpected MCP change"); return }
        moves.append(order.keyIds)
    })
    try await a923Until("one revision-bound order") { !moves.isEmpty }
    #expect(moves == [expected])
}

@MainActor @Test func a4393_vaultRejectsStaleInactiveAmbiguousAndUncheckedLists() throws {
    let owner = A4393Priority()
    let feed = owner.feed()
    let initial = try #require(feed.facts.pools.first)
    let listing = try #require(feed.facts.checkedOrderListing)
    let visit = feed.facts.visit
    let last = initial.keys[2].keyID
    @MainActor func attempt(_ pool: BNVaultPool) {
        feed.movePoolKey(last, move: .first, in: pool, hostID: "a", listing: feed.facts.checkedOrderListing)
    }
    feed.movePoolKey(initial.keys[0].keyID, move: .first, in: initial, hostID: "a", listing: listing)
    feed.reload()
    feed.movePoolKey(last, move: .first, in: initial, hostID: "a", listing: listing)
    feed.chooseHost("b")
    attempt(initial)
    feed.chooseHost("a")
    feed.during(visit) { attempt(initial) }
    owner.vault.pools[0].keys.swapAt(0, 1)
    feed.reload()
    attempt(initial)
    owner.vault.pools[0].keys[0].keyID = last
    feed.reload()
    attempt(owner.vault.pools[0])
    var inactive = initial
    inactive.keys.remove(at: 1)
    owner.vault.pools = []
    owner.vault.inactivePools = [inactive]
    feed.reload()
    attempt(try #require(feed.facts.inactivePools.first))
    owner.vault.inactivePools = []
    owner.vault.pools = [initial]
    owner.vault.checkedOrder = false
    feed.reload()
    #expect(feed.facts.checkedOrderListing == nil)
    attempt(initial)
    #expect(owner.changes.isEmpty)
}

@MainActor @Test func a4393_headerRejectsOldVisitDuplicateIDsAndOpenEdits() {
    var list = A4393Priority().headers
    let draft = McpHeaderKeyDraft()
    let ids = list.keys.map(\.keyID)
    var moves = [[String]]()
    let submit: McpHeaderKeyDraft.Submit = { revision, action in
        #expect(revision == list.revision)
        guard case .order(let order) = action else { Issue.record("Unexpected MCP action"); return }
        moves.append(order.keyIds)
    }
    draft.present(list)
    let old = draft.visit
    list.revision = BastionID.make()
    draft.present(list)
    draft.move(ids[2], move: .first, visit: old, submit: submit)
    draft.move(ids[0], move: .first, visit: draft.visit, submit: submit)
    draft.begin(.rename, keyID: ids[1], visit: draft.visit)
    draft.move(ids[2], move: .first, visit: draft.visit, submit: submit)
    var duplicate = list
    duplicate.keys[0].keyID = ids[1]
    draft.present(duplicate)
    draft.move(ids[2], move: .first, visit: draft.visit, submit: submit)
    #expect(moves.isEmpty)
    draft.present(list)
    let visit = draft.visit
    draft.move("primary", move: .first, visit: visit, submit: submit)
    draft.move(ids[2], move: .first, visit: visit, submit: submit)
    #expect(moves == [[ids[1], ids[0], ids[2]]])
}
