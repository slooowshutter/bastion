import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class A4069Vault {
    var pool: BNVaultPool = .with {
        $0.providerID = "azure"
        $0.endpoint = "https://resource.example.com"
        $0.name = "Azure"
        $0.keys = [
            .with { $0.keyID = "primary"; $0.name = "Main"; $0.masked = "••••" },
            .with { $0.keyID = "second"; $0.name = "Backup"; $0.masked = "••••" }
        ]
    }
    var vault: BNVault { .with { $0.pools = [pool] } }
    var pending: [@MainActor (DashboardCommands.Answer) -> Void] = []
    var edits = 0
    var fail = false

    func open() -> VaultFeed {
        let feed = VaultFeed(source: VaultSource(
            hosts: { [VaultHost(id: "a", name: "First", isReady: true), VaultHost(id: "b", name: "Second", isReady: true)] },
            current: { "a" },
            send: { [self] _, command, reply in
                switch command {
                case .listVault: reply(.success(.vault(vault)))
                case .readXAccount: reply(.success(.xAccount(BNXAccount())))
                case .listVoiceProviders: pending.append(reply)
                case .changeVaultPool(let change):
                    edits += 1
                    if fail { reply(.failure(.unexpected)); return }
                    switch change.action {
                    case .order: pool.keys.reverse()
                    case .save(let key): pool.keys[0].name = key.name
                    default: Issue.record("Unexpected operation")
                    }
                    reply(.success(.vault(vault)))
                default:
                    Issue.record("Unexpected command")
                    reply(.failure(.unexpected))
                }
            }))
        feed.appeared()
        return feed
    }

    func answer(_ found: String) throws {
        let reply = try #require(pending.first)
        pending.removeFirst()
        let row: BNVoiceProvider = .with {
            $0.providerID = "azure"
            $0.name = "Azure"
            $0.endpoint = pool.endpoint
            $0.found = found
        }
        reply(.success(.voiceProviders(.with { $0.providers = [row] })))
    }
}

@MainActor @Test func a4069_poolChangesRefreshProviderFactsAndDiscardEarlierReplies() throws {
    let source = A4069Vault()
    let feed = source.open()
    let providers = feed.providers
    providers.read("a")
    try source.answer("First deployment")
    #expect(providers.state("a").providers.first?.found == "First deployment")
    feed.movePoolKey("second", up: true, in: source.pool, hostID: "a")
    #expect(source.edits == 1)
    #expect(providers.state("a").providers.first?.found == "")
    #expect(source.pending.count == 1)
    feed.movePoolKey("second", up: false, in: source.pool, hostID: "a")
    #expect(source.edits == 2)
    #expect(source.pending.count == 1)
    try source.answer("Obsolete")
    #expect(providers.state("a").providers.first?.found == "")
    try source.answer("Current")
    #expect(providers.state("a").providers.first?.found == "Current")
    #expect(source.pending.isEmpty)
    feed.movePoolKey("second", up: true, in: source.pool, hostID: "a")
    feed.chooseHost("b")
    try source.answer("From another Mac")
    #expect(providers.state("a").providers.isEmpty && providers.state("b").providers.isEmpty)
    #expect(source.pending.isEmpty)
    feed.disappeared()
}

@MainActor @Test func a4069_aRenameARefusalAndAnUnopenedSectionNeedNoProviderRead() throws {
    let source = A4069Vault()
    let feed = source.open()
    feed.movePoolKey("second", up: true, in: source.pool, hostID: "a")
    #expect(source.pending.isEmpty)
    feed.providers.read("a")
    try source.answer("Original")
    feed.editPool(.rename, keyID: "second", in: source.pool, hostID: "a")
    let edit = try #require(feed.facts.poolEdit)
    feed.typePool("Fallback", secure: false, edit: edit)
    feed.savePoolEdit(edit)
    #expect(source.pending.isEmpty)
    source.fail = true
    feed.movePoolKey("primary", up: true, in: source.pool, hostID: "a")
    #expect(source.edits == 3)
    #expect(source.pending.isEmpty)
    #expect(feed.providers.state("a").providers.first?.found == "Original")
    feed.disappeared()
}
