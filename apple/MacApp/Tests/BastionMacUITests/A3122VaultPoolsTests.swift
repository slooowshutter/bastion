import AppKit
import BastionKit
@testable import BastionMacUI
import Testing

private func vaultPool(_ id: String = "azure", _ name: String = "Azure") -> BNVaultPool {
    var pool = BNVaultPool()
    pool.name = name
    pool.providerID = id
    pool.endpoint = id == "azure" ? "https://resource.example.com" : ""
    pool.keys = [
        .with { $0.keyID = "primary"; $0.name = "Work"; $0.masked = "••••" },
        .with { $0.keyID = "second"; $0.name = "Personal"; $0.masked = "••••" },
        .with { $0.keyID = "third"; $0.name = "Spare"; $0.masked = "••••" },
    ]
    return pool
}

@MainActor
private final class VaultPriorityHost {
    var vault: BNVault = .with { $0.pools = [vaultPool()] }
    var ready = true
    var reads = 0
    var poolChanges: [BNChangeVaultPool] = []
    var pending: [@MainActor (DashboardCommands.Answer) -> Void] = []
    let provider: BNVoiceProvider = .with {
        $0.providerID = "azure"
        $0.name = "Azure"
        $0.masked = "••••"
        $0.needsEndpoint = true
        $0.endpoint = "https://resource.example.com"
    }

    func make() -> VaultFeed {
        let source = VaultSource(hosts: { [self] in
            [VaultHost(id: "a", name: "First", isReady: ready), VaultHost(id: "b", name: "Second", isReady: true)]
        }, current: { "a" }, send: { [self] host, command, done in
            switch command {
            case .listVault:
                reads += 1
                done(.success(.vault(host == "a" ? vault : BNVault())))
            case .readXAccount:
                done(.success(.xAccount(BNXAccount())))
            case .changeVaultPool(let change):
                poolChanges.append(change)
                pending.append(done)
            case .listVoiceProviders:
                done(.success(.voiceProviders(.with { $0.providers = [provider] })))
            case .setVoiceProvider, .removeVoiceProvider:
                pending.append(done)
            default:
                Issue.record("Unexpected Vault request")
                done(.failure(.unexpected))
            }
        })
        let feed = VaultFeed(source: source)
        feed.appeared()
        return feed
    }

    func finish(_ answer: DashboardCommands.Answer) throws {
        let reply = try #require(pending.first)
        pending.removeFirst()
        reply(answer)
    }
}

@MainActor @Test func a3122_priorityAndOriginalKeyCommandsUseTheDrawnList() throws {
    let host = VaultPriorityHost()
    let feed = host.make()
    let pool = try #require(feed.facts.pools.first)
    feed.movePoolKey("primary", up: true, in: pool, hostID: "a")
    feed.movePoolKey("third", up: false, in: pool, hostID: "a")
    feed.editPool(.remove, keyID: "primary", in: pool, hostID: "a")
    feed.editPool(.replace, keyID: "primary", in: pool, hostID: "a")
    #expect(host.poolChanges.isEmpty && feed.facts.poolEdit == nil)
    feed.movePoolKey("primary", up: false, in: pool, hostID: "a")
    #expect(!feed.facts.poolEnabled)
    feed.movePoolKey("third", up: true, in: pool, hostID: "a")
    #expect(host.poolChanges.count == 1)
    let change = try #require(host.poolChanges.first)
    #expect(change.providerID == "azure" && change.endpoint == pool.endpoint)
    #expect(change.order.previousIds == pool.keys.map(\.keyID))
    #expect(change.order.keyIds == ["second", "primary", "third"])
    host.vault.pools[0].keys.swapAt(0, 1)
    try host.finish(.success(.vault(host.vault)))
    let current = try #require(feed.facts.pools.first)
    #expect(current.keys.map(\.keyID) == change.order.keyIds)
    feed.editPool(.add, in: pool, hostID: "a")
    #expect(feed.facts.poolEdit == nil)
    feed.editPool(.rename, keyID: "primary", in: current, hostID: "a")
    let edit = try #require(feed.facts.poolEdit)
    #expect(feed.draft(VaultFeed.poolName) == "Work")
    feed.typePool("  New name  ", secure: false, edit: edit)
    feed.savePoolEdit(edit)
    let renamed = try #require(host.poolChanges.last?.save)
    #expect(renamed.keyID == "primary" && renamed.name == "New name" && renamed.value.isEmpty)
    try host.finish(.success(.vault(host.vault)))
    #expect(feed.facts.poolEdit == nil && feed.drafts.isEmpty)
}

@MainActor @Test func a3122_addReplaceRefusalAndConfirmedRemoval() throws {
    let host = VaultPriorityHost()
    let feed = host.make()
    let pool = try #require(feed.facts.pools.first)
    feed.editPool(.add, in: pool, hostID: "a")
    let add = try #require(feed.facts.poolEdit)
    feed.typePool("  Travel ", secure: false, edit: add)
    #expect(!feed.canSavePoolEdit(add))
    feed.typePool("  sample input ", secure: true, edit: add)
    feed.savePoolEdit(add)
    let saved = try #require(host.poolChanges.last?.save)
    #expect(saved.keyID.isEmpty && saved.name == "Travel" && saved.value == "sample input")
    #expect(feed.draft(VaultFeed.poolValue).isEmpty)
    try host.finish(.failure(DashboardCommandFailure("Denied sample input")))
    #expect(feed.facts.poolErrors["azure"] == "Denied ••••")
    #expect(!feed.canSavePoolEdit(add))
    feed.cancelPoolEdit(add)
    feed.editPool(.replace, keyID: "second", in: pool, hostID: "a")
    let replace = try #require(feed.facts.poolEdit)
    feed.typePool(String(repeating: "a", count: Limits.vaultValueMaxBytes + 1), secure: true, edit: replace)
    feed.savePoolEdit(replace)
    #expect(host.poolChanges.count == 1 && feed.drafts.isEmpty)
    feed.typePool("replacement", secure: true, edit: replace)
    feed.savePoolEdit(replace)
    #expect(host.poolChanges.last?.save.keyID == "second" && feed.drafts.isEmpty)
    try host.finish(.success(.vault(host.vault)))
    feed.editPool(.remove, keyID: "third", in: pool, hostID: "a")
    let remove = try #require(feed.facts.poolEdit)
    #expect(host.poolChanges.count == 2)
    feed.cancelPoolEdit(remove)
    feed.savePoolEdit(remove)
    #expect(host.poolChanges.count == 2)
    feed.editPool(.remove, keyID: "third", in: pool, hostID: "a")
    feed.savePoolEdit(try #require(feed.facts.poolEdit))
    #expect(host.poolChanges.last?.removeID == "third")
}

@MainActor @Test func a3122_hostChangeCloseAndRefreshInvalidateDraftsAndStaleResults() throws {
    let host = VaultPriorityHost()
    let feed = host.make()
    let pool = try #require(feed.facts.pools.first)
    feed.editPool(.replace, keyID: "second", in: pool, hostID: "a")
    let edit = try #require(feed.facts.poolEdit)
    feed.typePool("sample", secure: true, edit: edit)
    feed.windowWillClose()
    #expect(feed.drafts.isEmpty && feed.facts.poolEdit == nil)
    feed.editPool(.replace, keyID: "second", in: pool, hostID: "a")
    feed.typePool("late", secure: true, edit: edit)
    #expect(feed.drafts.isEmpty)
    feed.typePool("sample", secure: true, edit: try #require(feed.facts.poolEdit))
    feed.chooseHost("b")
    #expect(feed.drafts.isEmpty && feed.facts.poolEdit == nil && feed.facts.pools.isEmpty)
    #expect(!VaultPageRows.rows(feed.facts).contains { $0.id == VaultPageRows.priorities })
    feed.chooseHost("a")
    feed.editPool(.add, in: pool, hostID: "a")
    feed.typePool("sample", secure: true, edit: try #require(feed.facts.poolEdit))
    host.vault.pools[0].endpoint = "https://another.example.com"
    feed.reload()
    #expect(feed.drafts.isEmpty && feed.facts.poolEdit == nil)
    feed.movePoolKey("second", up: true, in: pool, hostID: "a")
    #expect(host.poolChanges.isEmpty)
    feed.movePoolKey("second", up: true, in: try #require(feed.facts.pools.first), hostID: "a")
    feed.chooseHost("b")
    feed.chooseHost("a")
    try host.finish(.success(.vault(BNVault())))
    #expect(feed.facts.pools == host.vault.pools && feed.facts.poolEnabled)
    host.ready = false
    feed.hostsChanged()
    #expect(!feed.facts.poolEnabled)
}

@MainActor @Test func a3122_changingPrimaryRefreshesPoolsAndForgetsProviderSecrets() throws {
    let host = VaultPriorityHost()
    host.vault.pools[0].keys[0].masked = ""
    let feed = host.make()
    #expect(feed.facts.pools.isEmpty)
    let providers = feed.providers
    providers.read("a")
    providers.edit("a", provider: host.provider)
    providers.type("a", key: "sample")
    providers.save("a", provider: "azure")
    #expect(providers.state("a").key.isEmpty && !feed.facts.poolEnabled)
    host.vault.pools = [vaultPool()]
    try host.finish(.success(.voiceProviders(.with { $0.providers = [host.provider] })))
    #expect(host.reads == 2 && feed.facts.pools == host.vault.pools)
    providers.remove("a", provider: "azure")
    #expect(host.pending.isEmpty)
    providers.askRemove("a", provider: "azure")
    #expect(providers.removalQuestion(host.provider).contains("same Azure resource"))
    providers.remove("a", provider: "azure")
    try host.finish(.failure(DashboardCommandFailure("Denied")))
    #expect(providers.state("a").refused["azure"] == "Denied")
    providers.edit("a", provider: host.provider)
    providers.type("a", key: "sample")
    feed.chooseHost("b")
    #expect(providers.state("a").key.isEmpty)
}

@MainActor @Test func a3122_settingsDrawsMaskedKeysAndExplainsCustomRemoval() throws {
    _ = NSApplication.shared
    let host = VaultPriorityHost()
    host.vault.keys = [.with { $0.keyID = "custom"; $0.name = "Weather"; $0.use = "Added by you"; $0.masked = "••••" }]
    host.vault.pools.append(vaultPool("custom", "Weather"))
    let feed = host.make()
    #expect(VaultPageRows.rows(feed.facts).contains { $0.id == VaultPageRows.priorities })
    feed.askRemove("custom", hostID: "a")
    #expect(feed.facts.row("custom")?.question?.contains("deletes its alternatives") == true)
    feed.keep()
    let style = StyleModel(defaults: MemoryDefaults())
    style.select("graphite")
    let groups = SettingsPage.groups.map { group in group.map { $0.id == .vault ? SettingsPage.vaultPage { _ in feed } : $0 } }
    let controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
    controller.model.page = .vault
    let root = try #require(controller.window?.contentView)
    let size = NSSize(width: SettingsMetrics.width, height: 1100)
    controller.window?.setContentSize(size)
    root.layoutSubtreeIfNeeded()
    feed.editPool(.add, in: vaultPool(), hostID: "a")
    root.layoutSubtreeIfNeeded()
    let picture = try controller.picture(size: size)
    #expect(!picture.isEmpty && feed.facts.poolEdit?.mode == .add)
    Attachment.record(picture, named: "a3122-priorities.png")
}
