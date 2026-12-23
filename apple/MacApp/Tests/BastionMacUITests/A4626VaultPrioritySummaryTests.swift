import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private final class A4626Host {
    var vault = BNVault()
    var providers = BNVoiceProviders()
    var ready = true
    var requests = 0
    var pending: (@MainActor (DashboardCommands.Answer) -> Void)?

    init() {
        vault.checkedOrder = true
        vault.checkedProviderEdits = true
        vault.checkedOriginalEdits = true
        for id in ["azure", "openrouter", "elevenlabs"] {
            let pool = BNVaultPool.with {
                $0.providerID = id
                $0.name = id
                $0.checkedEdits = true
                $0.endpoint = id == "azure" ? "https://sample.example" : ""
                $0.keys = [
                    .with { $0.keyID = "primary"; $0.name = "An alias"; $0.builtin = true; $0.setMs = 1; $0.masked = "••••" },
                    .with { $0.keyID = BastionID.make(); $0.name = "Spare"; $0.setMs = 2; $0.masked = "••••" }
                ]
            }
            vault.pools.append(pool)
            if id == "elevenlabs" {
                var original = pool.keys[0]
                original.keyID = id
                original.name = pool.name
                vault.keys.append(original)
            } else {
                providers.providers.append(.with {
                    $0.providerID = id
                    $0.name = id
                    $0.masked = pool.keys[0].masked
                    $0.needsEndpoint = id == "azure"
                    $0.endpoint = pool.endpoint
                })
            }
        }
    }

    func make() -> VaultFeed {
        VaultFeed(source: .init(hosts: { [self] in
            [.init(id: "a", name: "First", isReady: ready), .init(id: "b", name: "Second", isReady: true)]
        }, current: { "a" }, send: { [self] _, body, done in
            requests += 1
            switch body {
            case .listVault: done(.success(.vault(vault)))
            case .readXAccount: done(.success(.xAccount(.init())))
            case .listVoiceProviders: done(.success(.voiceProviders(providers)))
            case .changeVaultPool(let action):
                guard case .verify? = action.action else {
                    Issue.record("Unexpected Vault mutation")
                    return
                }
                pending = done
            default: Issue.record("Unexpected Vault request")
            }
        }, canCheck: { _ in true }))
    }
}

@MainActor @Test func a4626_configuredOrderIsIndependentOfTheAliasAndTheCheckedKey() throws {
    let owner = A4626Host()
    owner.vault.pools[1].keys.removeLast()
    owner.vault.pools[2].keys.append(.with { $0.keyID = BastionID.make(); $0.name = "Other"; $0.masked = "••••"; $0.setMs = 3 })
    owner.vault.pools[2].keys.swapAt(0, 2)
    let feed = owner.make()
    feed.appeared()
    feed.providers.read("a")
    let tokens = StyleModel(defaults: MemoryDefaults()).tokens
    let before = owner.requests
    let voice = try #require(feed.facts.row("elevenlabs"))
    let eleven = VaultPrioritySummary(feed: feed, row: .elevenLabs(voice), tokens: tokens)
    let first = VaultPrioritySummary(feed: feed, row: .voice("a", owner.providers.providers[0]), tokens: tokens)
    let single = VaultPrioritySummary(feed: feed, row: .voice("a", owner.providers.providers[1]), tokens: tokens)
    #expect(first.detail == "2 keys configured · Original priority 1 · 1 backup")
    #expect(single.detail == "1 key configured · Original priority 1 · No backups")
    let words = "3 keys configured · Original priority 3 · 2 backups"
    #expect(eleven.detail == words)
    #expect(owner.requests == before)

    let pool = owner.vault.pools[2]
    feed.checkKey("primary", in: pool, hostID: "a", listing: feed.facts.listing)
    #expect(eleven.detail == nil && first.detail == nil)
    let confirmed = try #require(owner.pending)
    confirmed(.success(.vault(owner.vault)))
    #expect(eleven.detail == words + "\nPriority 3 check · Key accepted for ElevenLabs Text to Speech only.")
    feed.checkKey(pool.keys[0].keyID, in: pool, hostID: "a", listing: feed.facts.listing)
    let refused = try #require(owner.pending)
    refused(.failure(DashboardCommandFailure("The provider refused this key.")))
    #expect(eleven.detail?.contains("Priority 1 check · Key refused for ElevenLabs Text to Speech only.") == true)
    #expect(owner.requests == before + 2)
    feed.reload()
    #expect(eleven.detail == nil)
    let renewed = try #require(feed.facts.row("elevenlabs"))
    let current = VaultPrioritySummary(feed: feed, row: .elevenLabs(renewed), tokens: tokens)
    #expect(current.detail == words)
    feed.chooseHost("b")
    #expect(first.detail == nil && single.detail == nil && current.detail == nil)
}

@MainActor @Test func a4626_duplicateDormantAndLegacyEntriesCannotProveAnOrder() {
    let changes: [(inout BNVault) -> Void] = [
        { $0.checkedOrder = false },
        { $0.checkedProviderEdits = false },
        { $0.pools[0].checkedEdits = false },
        { $0.pools[0].endpoint = "https://elsewhere.example" },
        { $0.pools[0].keys[1].setMs = 0 },
        { $0.pools[0].keys[1].keyID = "primary" },
        { $0.pools[0].keys[0].masked = "abcd••••wxyz" },
        { $0.pools[0].providerID = "unsupported" },
        { vault in vault.pools = vault.pools + [vault.pools[0]] },
        { $0.inactivePools.append($0.pools[0]) },
        { $0.pools[0].keys.removeFirst() }
    ]
    let tokens = StyleModel(defaults: MemoryDefaults()).tokens
    let owner = A4626Host()
    let feed = owner.make()
    feed.appeared()
    feed.providers.read("a")
    let summary = VaultPrioritySummary(feed: feed, row: .voice("a", owner.providers.providers[0]), tokens: tokens)
    let original = owner.vault
    for change in changes {
        owner.vault = original
        change(&owner.vault)
        feed.reload()
        #expect(summary.detail == nil)
    }
    owner.vault = original
    feed.reload()
    #expect(summary.detail != nil)
    let duplicate = owner.providers.providers[0]
    owner.providers.providers.append(duplicate)
    feed.providers.read("a")
    #expect(summary.detail == nil)
    owner.providers.providers.removeLast()
    owner.providers.providers[0].endpoint = "https://elsewhere.example"
    feed.providers.read("a")
    #expect(summary.detail == nil)
    owner.providers.providers[0] = duplicate
    feed.providers.read("a")
    #expect(summary.detail != nil)
    owner.ready = false
    feed.hostsChanged()
    #expect(summary.detail == nil)
}

@MainActor @Test func a4626_mountedProviderAndVaultSearchExposeOnlyConfiguredCounts() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let owner = A4626Host()
    let feed = owner.make()
    let model = SettingsModel(style: StyleModel(defaults: MemoryDefaults()))
    let search = VaultContent(model: model, feed: feed, found: [VaultPageRows.key("elevenlabs")])
    let searchRoot = NSHostingView(rootView: search.frame(width: SettingsMetrics.width).fixedSize(horizontal: false, vertical: true))
    let size = NSSize(width: SettingsMetrics.width, height: SettingsMetrics.height)
    let window = host(searchRoot, size: size)
    defer { window.close() }
    @MainActor func rows(_ root: NSView) -> [String] {
        root.layoutSubtreeIfNeeded()
        var nodes: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        var labels = [String]()
        while let node = nodes.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            let read: (() -> Any?)? = node.accessibilityValue
            let value = read?()
            let label = node.accessibilityLabel?() ?? ""
            let words = label.isEmpty ? (value as? String ?? (value as? NSAttributedString)?.string ?? "") : label
            if words.contains("Original priority") { labels.append(words) }
            nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return labels
    }
    let first = "2 keys configured · Original priority 1 · 1 backup"
    try await a923Until("The search result shows only the ElevenLabs summary") { rows(searchRoot) == [first] }
    #expect(owner.requests == 2)
    let voice = VaultVoiceProviders(model: model, feed: feed.providers, hostID: "a", hostName: "First")
    let voiceRoot = NSHostingView(rootView: voice.frame(width: SettingsMetrics.width).fixedSize(horizontal: false, vertical: true))
    let second = host(voiceRoot, size: size)
    defer { second.close() }
    try await a923Until("Both verified provider rows expose their order") { rows(voiceRoot) == [first, first] }
    #expect(owner.requests == 3)
    owner.vault.pools[0].keys.swapAt(0, 1)
    owner.vault.pools[1].keys.removeFirst()
    feed.reload()
    try await a923Until("A refreshed order replaces the old one and the dormant row loses its summary") {
        rows(voiceRoot) == ["2 keys configured · Original priority 2 · 1 backup"]
    }
    #expect(owner.requests == 5)
    owner.ready = false
    feed.hostsChanged()
    try await a923Until("Offline priority summaries disappear") { rows(searchRoot).isEmpty && rows(voiceRoot).isEmpty }
    #expect(owner.requests == 5)
}
