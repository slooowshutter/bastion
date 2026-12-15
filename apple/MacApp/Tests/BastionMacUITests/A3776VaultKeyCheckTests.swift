import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private func vault3776() -> BNVault {
    var vault = BNVault()
    for (provider, name) in [("azure", "Azure"), ("elevenlabs", "ElevenLabs"), ("openrouter", "OpenRouter")] {
        var pool = BNVaultPool()
        pool.providerID = provider
        pool.name = name
        pool.checkedEdits = true
        if provider == "azure" { pool.endpoint = "https://studio.example.com" }
        pool.keys = [
            .with { $0.keyID = "secondary"; $0.name = "Studio"; $0.masked = "••••"; $0.setMs = 7 },
            .with { $0.keyID = "primary"; $0.name = "Personal"; $0.masked = "••••"; $0.setMs = 8; $0.builtin = true }
        ]
        vault.pools.append(pool)
    }
    return vault
}

@MainActor private final class VaultHost3776 {
    var vault = vault3776()
    var ready = true
    var approver = true
    var calls: [BNChangeVaultPool] = []
    var pending: (@MainActor (DashboardCommands.Answer) -> Void)?

    func make() -> VaultFeed {
        let source = VaultSource(hosts: { [self] in
            [VaultHost(id: "a", name: "First", isReady: ready), VaultHost(id: "b", name: "Second", isReady: true)]
        }, current: { "a" }, send: { [self] id, body, done in
            switch body {
            case .listVault: done(.success(.vault(vault)))
            case .readXAccount: done(.success(.xAccount(.init())))
            case .changeVaultPool(let change):
                #expect(pending == nil && id == "a")
                calls.append(change)
                pending = done
            default:
                Issue.record("Unexpected request")
                done(.failure(.unexpected))
            }
        }, canCheck: { [self] _ in approver })
        let feed = VaultFeed(source: source)
        feed.appeared()
        return feed
    }

    func finish(_ answer: DashboardCommands.Answer) throws {
        let callback = try #require(pending)
        pending = nil
        callback(answer)
    }
}

@MainActor @Test func a3776_explicitSingleCheckEchoesOnlyTheMaskedSelectionAndDelaysEdits() throws {
    let host = VaultHost3776()
    let feed = host.make()
    let revision = feed.facts.listing
    #expect(host.calls.isEmpty && feed.facts.checks.isEmpty)
    var requests = 0
    for pool in host.vault.pools {
        for entry in pool.keys {
            let check = VaultKeyCheck(providerID: pool.providerID, keyID: entry.keyID)
            feed.checkKey(entry.keyID, in: pool, hostID: "a", listing: revision)
            #expect(feed.facts.checks[check] == .checking && !feed.facts.poolEnabled)
            feed.checkKey("primary", in: pool, hostID: "a", listing: revision)
            feed.movePoolKey("primary", up: true, in: pool, hostID: "a")
            feed.editPool(.add, in: pool, hostID: "a")
            feed.add()
            requests += 1
            #expect(host.calls.count == requests && feed.facts.poolEdit == nil && !feed.facts.adding)
            let expected = BNChangeVaultPool.with {
                $0.providerID = pool.providerID
                $0.endpoint = pool.endpoint
                $0.verify.keyID = entry.keyID
                $0.verify.expected = pool
            }
            #expect(host.calls.last == expected)
            try host.finish(.success(.vault(host.vault)))
            #expect(feed.facts.checks[check] == .accepted && feed.facts.poolEnabled)
            if pool.providerID == "elevenlabs" { #expect(check.accepted.contains("Text to Speech only")) }
        }
    }
    #expect(feed.facts.checks.count == requests && feed.facts.pools == host.vault.pools)
    feed.reload()
    #expect(feed.facts.checks.isEmpty && host.calls.count == requests)
    feed.checkKey("primary", in: host.vault.pools[0], hostID: "a", listing: revision)
    #expect(host.calls.count == requests)
}

@MainActor @Test func a3776_refusalsAndOtherResultsCannotConfirmAnOldSelection() throws {
    let host = VaultHost3776()
    let feed = host.make()
    let pool = host.vault.pools[0]
    let check = VaultKeyCheck(providerID: pool.providerID, keyID: "primary")
    let marker = UUID().uuidString
    func tryReply(_ answer: DashboardCommands.Answer, _ problem: VaultKeyCheck.Problem) throws {
        feed.checkKey("primary", in: pool, hostID: "a", listing: feed.facts.listing)
        try host.finish(answer)
        #expect(feed.facts.checks[check] == .failed(problem))
        #expect(feed.facts.pools == host.vault.pools && feed.facts.poolErrors.isEmpty)
        #expect(!String(describing: feed.facts).contains(marker))
    }
    try tryReply(.failure(DashboardCommandFailure(marker)), .unconfirmed)
    try tryReply(.failure(DashboardCommandFailure("The provider rate-limited the check.")), .rateLimited)
    try tryReply(.failure(DashboardCommandFailure("Could not reach the provider.")), .unavailable)
    try tryReply(.failure(DashboardCommandFailure("The provider refused this key.")), .refused)
    try tryReply(.failure(DashboardCommandFailure("ElevenLabs refused Text to Speech access.")), .refused)
    try tryReply(.failure(DashboardCommandFailure("The provider refused this key." + marker)), .unconfirmed)
    try tryReply(.success(.done(.init())), .unconfirmed)
    feed.checkKey("secondary", in: pool, hostID: "a", listing: feed.facts.listing)
    try host.finish(.success(.vault(host.vault)))
    #expect(feed.facts.checks.values.contains(.accepted))
    try tryReply(.failure(DashboardCommandFailure("This key changed. Refresh the Vault and try again.")), .changed)
    #expect(!feed.facts.checks.values.contains(.accepted))
    let changes: [(inout BNVault) -> Void] = [
        { $0.pools[0].keys.swapAt(0, 1) },
        { $0.pools[0].keys[1].setMs += 1 },
        { $0.pools[0].keys[0].masked = marker },
        { $0.pools[0].endpoint = "" },
        { $0.pools[0].keys[1].name = "Changed" },
        { $0.pools.append(pool) },
        { _ = $0.pools.removeFirst() }
    ]
    for change in changes {
        var vault = host.vault
        change(&vault)
        try tryReply(.success(.vault(vault)), .changed)
    }
}

@MainActor @Test func a3776_unsupportedListsEditsAndStaleOrOfflineHostsNeverCheck() throws {
    let host = VaultHost3776()
    let feed = host.make()
    let pool = host.vault.pools[0]
    func run(_ selected: BNVaultPool) {
        feed.checkKey("primary", in: selected, hostID: "a", listing: feed.facts.listing)
    }
    host.approver = false
    run(pool)
    host.approver = true
    feed.editPool(.rename, keyID: "primary", in: pool, hostID: "a")
    run(pool)
    feed.cancelPoolEdit(try #require(feed.facts.poolEdit))
    feed.checkKey("gone", in: pool, hostID: "a", listing: feed.facts.listing)
    for id in ["custom", "x_client_id", "azure", "other"] {
        var other = pool
        other.providerID = id
        other.endpoint = ""
        host.vault.pools = [other]
        feed.reload()
        run(other)
    }
    var duplicate = pool
    duplicate.keys.append(pool.keys[0])
    host.vault.pools = [duplicate]
    feed.reload()
    run(duplicate)
    host.vault.pools = []
    host.vault.inactivePools = [pool]
    feed.reload()
    run(pool)
    #expect(host.calls.isEmpty)
    host.vault = vault3776()
    feed.reload()
    run(pool)
    feed.chooseHost("b")
    feed.chooseHost("a")
    try host.finish(.success(.vault(host.vault)))
    #expect(feed.facts.checks.isEmpty)
    run(pool)
    feed.reload()
    try host.finish(.success(.vault(host.vault)))
    #expect(feed.facts.checks.isEmpty && feed.facts.poolEnabled)
    run(pool)
    host.ready = false
    feed.hostsChanged()
    try host.finish(.success(.vault(host.vault)))
    run(pool)
    #expect(feed.facts.checks.isEmpty && host.calls.count == 3)
}

@MainActor @Test func a3776_leavingVaultDiscardsEvenPendingCheckResults() throws {
    let host = VaultHost3776()
    let feed = host.make()
    let pool = host.vault.pools[0]
    feed.checkKey("primary", in: pool, hostID: "a", listing: feed.facts.listing)
    try host.finish(.success(.vault(host.vault)))
    #expect(feed.facts.checks.values.contains(.accepted))
    feed.disappeared()
    #expect(feed.facts.checks.isEmpty)
    feed.appeared()
    feed.checkKey("primary", in: pool, hostID: "a", listing: feed.facts.listing)
    feed.disappeared()
    feed.appeared()
    #expect(feed.facts.checks.isEmpty && !feed.facts.poolEnabled)
    try host.finish(.success(.vault(host.vault)))
    #expect(feed.facts.checks.isEmpty && feed.facts.poolEnabled)
    feed.checkKey("secondary", in: pool, hostID: "a", listing: feed.facts.listing)
    feed.windowWillClose()
    try host.finish(.success(.vault(host.vault)))
    #expect(feed.facts.checks.isEmpty && host.calls.count == 3)
}

@MainActor @Test func a3776_changedGenerationCannotCheckAnOlderListingOnTheSameConnection() async throws {
    try await withFixApp { app, _ in
        let id = "rec-box"
        let initial = try #require(app.hosts[id])
        let local = A923Host()
        await local.set { request in
            if case .readXAccount = request.body { return .xAccount(.init()) }
            return .vault(vault3776())
        }
        let socket = try await a923Connect(local)
        var host = initial
        host.connection = socket
        host.record.endpoint = .local(socketPath: "fixture")
        host.record.firstHostID = nil
        host.welcomeHostID = ""
        app.hosts[id] = host
        defer { app.hosts[id] = initial }
        let feed = VaultFeed(source: .app(app))
        feed.appeared()
        try await a35Until("Checkable provider") { feed.facts.checkable.contains("azure") }
        let pool = try #require(feed.facts.pools.first)
        let generation = try #require(await socket.chatActionGeneration)
        await local.cut(1)
        try await a35Until("Replacement socket") {
            guard let next = await socket.chatActionGeneration else { return false }
            return next != generation
        }
        feed.checkKey("secondary", in: pool, hostID: id, listing: feed.facts.listing)
        try await a35Until("Refuse an old listing") { feed.facts.phase == .notConnected }
        let commands = await local.commands
        #expect(!commands.contains { if case .changeVaultPool = $0.command.body { true } else { false } })
        #expect(feed.facts.checks.isEmpty)
        await socket.stop()
    }
}

@MainActor @Test func a3776_checkResultsWrapInNarrowAndWideVaultRows() throws {
    _ = NSApplication.shared
    let host = VaultHost3776()
    let feed = host.make()
    let style = StyleModel(defaults: MemoryDefaults())
    let groups = SettingsPage.groups.map { group in group.map { $0.id == .vault ? SettingsPage.vaultPage { _ in feed } : $0 } }
    let controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
    defer { controller.window?.close() }
    controller.model.page = .vault
    let root = try #require(controller.window?.contentView)
    root.layoutSubtreeIfNeeded()
    let pool = host.vault.pools[1]
    feed.checkKey("primary", in: pool, hostID: "a", listing: feed.facts.listing)
    try host.finish(.success(.vault(host.vault)))
    feed.checkKey("secondary", in: pool, hostID: "a", listing: feed.facts.listing)
    try host.finish(.failure(.unexpected))
    for width in [SettingsMetrics.width, 720] {
        let size = NSSize(width: width, height: 1100)
        controller.window?.setContentSize(size)
        root.layoutSubtreeIfNeeded()
        let png = try controller.picture(size: size)
        #expect(!png.isEmpty)
        Attachment.record(png, named: "a3776-vault-\(Int(width)).png")
    }
}
