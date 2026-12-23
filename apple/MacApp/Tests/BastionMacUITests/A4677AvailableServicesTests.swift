import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private final class ServiceHost4677 {
    var ready = true
    var vault = BNVault()
    var reads = 0
    var writes = 0
    var hold = false
    var pending: (@MainActor (DashboardCommands.Answer) -> Void)?

    func addOwner(_ name: String) {
        let row = BNVaultKey.with {
            $0.name = name
            $0.keyID = BastionID.make()
            $0.masked = "••••"
            $0.setMs = 1
        }
        vault.keys.append(row)
        vault.checkedOriginalEdits = true
        vault.pools.append(.with {
            $0.providerID = row.keyID
            $0.name = row.name
            $0.checkedEdits = true
            $0.keys = [.with {
                $0.keyID = "primary"
                $0.builtin = true
                $0.name = "Main"
                $0.masked = row.masked
                $0.setMs = row.setMs
            }]
        })
    }

    func feed() -> VaultFeed {
        VaultFeed(source: .init(hosts: { [self] in
            [.init(id: "one", name: "First", isReady: ready), .init(id: "two", name: "Second", isReady: true)]
        }, current: { "one" }, send: { [self] _, command, done in
            switch command {
            case .listVault:
                reads += 1
                if hold { pending = done } else { done(.success(.vault(vault))) }
            case .readXAccount: done(.success(.xAccount(.init())))
            default:
                writes += 1
                Issue.record("A service shortcut sent an unexpected command")
                done(.failure(.unexpected))
            }
        }))
    }
}

@MainActor @Test func a4677_mountedRowsShowOnlyUnusedNamesAndOpenTheOrdinaryForm() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: previous), with: key) }

    let source = ServiceHost4677()
    let feed = source.feed()
    let model = SettingsModel(style: StyleModel(defaults: MemoryDefaults()))
    let content = VaultContent(model: model, feed: feed, found: nil)
    let root = NSHostingView(rootView: content.frame(width: SettingsMetrics.width).fixedSize(horizontal: false, vertical: true))
    let window = host(root, size: NSSize(width: SettingsMetrics.width, height: SettingsMetrics.height))
    defer { window.close() }
    @MainActor func buttons() -> [String: AnyObject] {
        root.layoutSubtreeIfNeeded()
        var nodes: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        var result = [String: AnyObject]()
        while let node = nodes.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityRole?() == NSAccessibility.Role.button, let title = node.accessibilityLabel?() {
                result[title] = node
            }
            nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return result
    }
    let labels = VaultServiceName.allCases.map { "Add \($0.rawValue) key" }
    @MainActor func choices() -> [String] {
        let items = buttons()
        return labels.filter { items[$0]?.isAccessibilityEnabled?() == true }
    }
    try await a923Until("all four available names") { choices() == labels }
    let reads = source.reads
    let control = try #require(buttons()["Add GitHub key"])
    try #require(control.accessibilityPerformPress?() == true)
    try await a923Until("a named Add form") { feed.facts.adding && buttons()["Cancel"] != nil && choices().isEmpty }
    #expect(feed.drafts == [VaultFeed.newName: "GitHub"])
    #expect(buttons()["Save"]?.isAccessibilityEnabled?() == false)
    try #require(buttons()["Cancel"]?.accessibilityPerformPress?() == true)
    try await a923Until("available names after cancelling") { choices() == labels }
    _ = control.accessibilityPerformPress?()
    await Task.yield()
    #expect(feed.drafts.isEmpty && !feed.facts.adding && source.reads == reads && source.writes == 0)

    source.addOwner("gItHuB")
    source.addOwner("Vercel")
    feed.reload()
    try await a923Until("only unmatched service names") { choices() == ["Add OpenAI key", "Add Supabase key"] }
    #expect(feed.facts.keys.map(\.name) == ["gItHuB", "Vercel"])
    #expect(feed.facts.keys.allSatisfy { $0.masked == "••••" })
    #expect(feed.facts.pools == source.vault.pools)
    source.addOwner("openAI")
    source.addOwner("Supabase")
    feed.reload()
    try await a923Until("ordinary Add remains when every name is taken") { choices().isEmpty && buttons()["Add a key"] != nil }
    #expect(feed.facts.keys.map(\.name) == ["gItHuB", "Vercel", "openAI", "Supabase"])
    #expect(feed.facts.pools == source.vault.pools && source.writes == 0 && !window.isVisible)
}

@MainActor @Test func a4677_retainedShortcutsCannotCrossARefreshOrReplaceDrafts() throws {
    let source = ServiceHost4677()
    source.addOwner("sUpAbAsE")
    let feed = source.feed()
    feed.appeared()
    defer { feed.disappeared() }
    let first = feed.facts
    VaultServiceName.supabase.start(in: feed, shown: first)
    #expect(!feed.facts.adding)
    source.hold = true
    feed.reload()
    VaultServiceName.openAI.start(in: feed, shown: first)
    #expect(!feed.facts.adding)
    source.hold = false
    let reply = try #require(source.pending)
    source.pending = nil
    reply(.success(.vault(source.vault)))
    VaultServiceName.openAI.start(in: feed, shown: first)
    #expect(!feed.facts.adding && first.listing != feed.facts.listing)
    let shown = feed.facts
    VaultServiceName.gitHub.start(in: feed, shown: shown)
    feed.type(BastionID.make(), row: VaultFeed.newValue, hostID: "one")
    let drafted = feed.draft(VaultFeed.newValue)
    VaultServiceName.vercel.start(in: feed, shown: shown)
    let preserved = !drafted.isEmpty && feed.draft(VaultFeed.newValue) == drafted
    #expect(preserved && feed.draft(VaultFeed.newName) == "GitHub")
    feed.cancelAdd()
    let pool = try #require(feed.facts.pools.first)
    feed.editPool(.add, in: pool, hostID: "one")
    let edit = try #require(feed.facts.poolEdit)
    feed.typePool(BastionID.make(), secure: true, edit: edit)
    VaultServiceName.openAI.start(in: feed, shown: feed.facts)
    #expect(!feed.facts.adding && feed.facts.poolEdit == edit && !feed.draft(VaultFeed.poolValue).isEmpty)
    feed.cancelPoolEdit(edit)
    feed.chooseHost("two")
    VaultServiceName.vercel.start(in: feed, shown: shown)
    feed.chooseHost("one")
    VaultServiceName.vercel.start(in: feed, shown: shown)
    #expect(!feed.facts.adding && feed.drafts.isEmpty && source.writes == 0)
}

@MainActor @Test func a4677_shortcutsRequireUnambiguousGroupsAndTheVisibleReadyHost() {
    let source = ServiceHost4677()
    source.addOwner("Work")
    let feed = source.feed()
    feed.appeared()
    let shown = feed.facts
    source.ready = false
    VaultServiceName.openAI.start(in: feed, shown: shown)
    #expect(!feed.facts.adding)
    source.ready = true
    source.vault.pools[0].name = "OpenAI"
    feed.reload()
    #expect(VaultServiceName.available(in: feed, shown: feed.facts).isEmpty)
    source.vault.pools[0].name = "Work"
    source.vault.pools.append(source.vault.pools[0])
    feed.reload()
    #expect(VaultServiceName.available(in: feed, shown: feed.facts).isEmpty)
    source.vault.pools.removeLast()
    feed.reload()
    #expect(VaultServiceName.available(in: feed, shown: feed.facts) == VaultServiceName.allCases)
    source.vault.inactivePools = [.with {
        $0.providerID = "openrouter"
        $0.keys = (1..<Limits.vaultKeysMax).map { _ in
            .with { $0.keyID = BastionID.make(); $0.masked = "••••" }
        }
    }]
    feed.reload()
    #expect(VaultServiceName.available(in: feed, shown: feed.facts).isEmpty)
    source.vault.inactivePools = []
    feed.reload()
    let current = feed.facts
    feed.disappeared()
    VaultServiceName.openAI.start(in: feed, shown: current)
    #expect(!feed.facts.adding && source.writes == 0)
}
