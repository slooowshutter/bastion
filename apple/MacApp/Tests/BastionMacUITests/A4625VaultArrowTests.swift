import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private final class ArrowHost4625 {
    var vault = BNVault.with {
        $0.checkedOrder = true
        $0.pools = [.with {
            $0.providerID = "openrouter"
            $0.name = "Studio"
            $0.keys = [
                .with { $0.keyID = "primary"; $0.name = "Main"; $0.masked = "••••"; $0.setMs = 1 },
                .with { $0.keyID = BastionID.make(); $0.name = "Work"; $0.masked = "••••"; $0.setMs = 2 }
            ]
        }]
    }
    var reads = 0
    var writes = 0
    var pending: (@MainActor (DashboardCommands.Answer) -> Void)?

    func open() -> VaultFeed {
        let feed = VaultFeed(source: .init(hosts: {
            [.init(id: "a", name: "First", isReady: true)]
        }, current: { "a" }, send: { [self] _, body, reply in
            switch body {
            case .listVault:
                reads += 1
                reply(.success(.vault(vault)))
            case .readXAccount: reply(.success(.xAccount(.init())))
            case .changeVaultPool(let change):
                writes += 1
                let pool = vault.pools[0]
                #expect(change.providerID == pool.providerID && change.endpoint == pool.endpoint)
                let order: BNVaultKeyOrder
                switch change.action {
                case .checkedOrder(let checked) where vault.checkedOrder:
                    #expect(checked.expected == pool)
                    order = checked.order
                case .order(let legacy) where !vault.checkedOrder:
                    order = legacy
                default:
                    Issue.record("Unexpected priority action")
                    reply(.failure(.unexpected))
                    return
                }
                #expect(order.previousIds == pool.keys.map(\.keyID))
                #expect(order.keyIds == pool.keys.reversed().map(\.keyID))
                pending = reply
            default:
                Issue.record("Unexpected command")
                reply(.failure(.unexpected))
            }
        }))
        feed.appeared()
        return feed
    }
}

@MainActor @Test func a4625_arrowsExpireWhenARefreshRestoresTheSamePool() throws {
    for checked in [true, false] {
        let owner = ArrowHost4625()
        owner.vault.checkedOrder = checked
        let feed = owner.open()
        let shown = try #require(feed.facts.pools.first)
        let listing = feed.facts.listing
        @MainActor func moveBoth(_ listing: Int) {
            feed.movePoolKey(shown.keys[0].keyID, move: .down, in: shown, hostID: "a", listing: listing)
            feed.movePoolKey(shown.keys[1].keyID, move: .up, in: shown, hostID: "a", listing: listing)
        }
        owner.vault.pools[0].keys.reverse()
        feed.reload()
        owner.vault.pools[0] = shown
        feed.reload()
        #expect(feed.facts.pools == [shown] && feed.facts.listing != listing)
        moveBoth(listing)
        feed.disappeared()
        moveBoth(feed.facts.listing)
        #expect(owner.writes == 0 && owner.reads == 3)
        feed.appeared()
        let current = feed.facts.listing
        feed.lostSession("a")
        moveBoth(current)
        #expect(owner.writes == 0 && !feed.facts.poolEnabled)
    }
}

@MainActor @Test func a4625_mountedArrowsSendOnceAndRejectAnUnchangedReply() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    for checked in [true, false] {
        let owner = ArrowHost4625()
        owner.vault.checkedOrder = checked
        let feed = owner.open()
        let rows = VaultPools(feed: feed, hostID: "a", tokens: Theme.defaultStyle)
        let root = NSHostingView(rootView: rows.frame(width: VaultMetrics.fieldWidth * 2).fixedSize(horizontal: false, vertical: true))
        let window = host(root, size: root.fittingSize)
        defer { window.close() }
        @MainActor func arrow(_ label: String) -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [root]
            var seen = [ObjectIdentifier: AnyObject]()
            while let node = stack.popLast() {
                guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
                if node.accessibilityLabel?() == label { return node }
                stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        let label = checked ? "Move Main down" : "Move Work up"
        try await a923Until("current priority controls") { arrow(label)?.isAccessibilityEnabled?() == true }
        #expect(arrow("Move Main up")?.isAccessibilityEnabled?() == false)
        #expect(arrow("Move Work down")?.isAccessibilityEnabled?() == false)
        let shown = try #require(feed.facts.pools.first)
        let listing = feed.facts.listing
        try #require(arrow(label)?.accessibilityPerformPress?() == true)
        try await a923Until("one priority request") { owner.pending != nil }
        feed.movePoolKey("primary", move: .down, in: shown, hostID: "a", listing: listing)
        owner.pending?(.success(.vault(owner.vault)))
        #expect(owner.writes == 1 && owner.reads == 1)
        #expect(feed.facts.pools == [shown] && feed.facts.listing == listing)
        #expect(feed.facts.poolBusy == nil && feed.facts.poolErrors[shown.statusID] != nil)
    }
}
