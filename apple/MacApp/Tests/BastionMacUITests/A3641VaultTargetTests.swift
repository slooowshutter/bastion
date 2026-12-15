import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

private let host41 = "rec-box"

private struct VaultScript41: Sendable {
    let calls = Shared<[String]>([])
    var vault: BNVault {
        var vault = BNVault()
        vault.keys = [.with { $0.keyID = "custom"; $0.masked = "••••" },
                      .with { $0.keyID = VaultX.elevenLabsID; $0.builtin = true }]
        vault.pools = [.with {
            $0.providerID = "custom"
            $0.keys = [.with { $0.keyID = "primary"; $0.masked = "••••" },
                       .with { $0.keyID = "backup"; $0.masked = "••••" }]
        }]
        return vault
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .listVault:
            calls.change { $0.append("read") }
            return .vault(vault)
        case .readXAccount:
            return .xAccount(.init())
        case .listVoiceProviders:
            return .voiceProviders(.with { $0.providers = [.with { $0.providerID = "openrouter" }] })
        case .setVaultKey, .changeVaultPool, .removeVaultKey:
            calls.change { $0.append("write") }
            return .vault(vault)
        case .setVoiceProvider, .removeVoiceProvider:
            calls.change { $0.append("voice") }
            return .voiceProviders(.init())
        default: return nil
        }
    }
}

@MainActor private func vaultBench41(
    _ test: @MainActor (AppModel, VaultFeed, VaultScript41) async throws -> Void
) async throws {
    let script = VaultScript41()
    try await withFixApp(answer: { script.answer($0) }) { app, _ in
        let feed = VaultFeed(source: .app(app))
        feed.appeared()
        defer { feed.disappeared() }
        try await a35Until("Vault list") { feed.facts.phase == .shown }
        try await test(app, feed, script)
    }
}

@MainActor @Test func a3641_remoteChangesUseThePinnedConnectionAndLocalSetupStaysLocal() async throws {
    try await vaultBench41 { app, feed, script in
        #expect(feed.facts.voiceSetup == nil)
        let pool = try #require(feed.facts.pools.first)
        feed.movePoolKey("backup", up: true, in: pool, hostID: host41)
        try await a35Until("Pool saved") { feed.facts.poolBusy == nil && script.calls.value.contains("write") }
        let original = try #require(app.hosts[host41])
        defer { app.hosts[host41] = original }
        app.hosts[host41]?.record.endpoint = .local(socketPath: "fixture")
        app.hosts[host41]?.record.firstHostID = nil
        feed.hostsChanged()
        try await a35Until("Local setup") { feed.facts.voiceSetup != nil }
        #expect(feed.facts.host?.isReady == true)
        #expect(script.calls.value == ["read", "write", "read"])
    }
}

@MainActor @Test func a3641_sameIDReplacementClearsFormsAndRejectsLateEdits() async throws {
    try await vaultBench41 { app, feed, script in
        let original = try #require(app.hosts[host41])
        defer { app.hosts[host41] = original }
        feed.providers.read(host41)
        try await a35Until("Providers") { !feed.providers.state(host41).reading }
        let provider = try #require(feed.providers.state(host41).providers.first)
        feed.providers.edit(host41, provider: provider)
        feed.providers.type(host41, key: UUID().uuidString)
        feed.askRemove("custom", hostID: host41)
        let pool = try #require(feed.facts.pools.first)
        feed.editPool(.add, in: pool, hostID: host41)
        let edit = try #require(feed.facts.poolEdit)
        feed.typePool(UUID().uuidString, secure: true, edit: edit)
        let old = feed.facts.visit
        #expect(feed.facts.row("custom")?.question != nil)
        #expect(!feed.providers.state(host41).key.isEmpty && !feed.drafts.isEmpty)
        app.hosts[host41]?.record.deviceID = BastionID.make()
        feed.providers.save(host41, provider: provider.providerID)
        #expect(feed.facts.phase == .notConnected && feed.facts.host?.needsReview == true)
        #expect(feed.drafts.isEmpty && feed.providers.states.isEmpty)
        feed.hostsChanged()
        try await a35Until("Replacement") { feed.facts.phase == .shown }
        feed.confirmRemove("custom", hostID: host41)
        feed.typePool(UUID().uuidString, secure: true, edit: edit)
        feed.during(old) { feed.type(UUID().uuidString, row: "custom", hostID: host41) }
        #expect(feed.drafts.isEmpty && feed.facts.poolEdit == nil && feed.facts.row("custom")?.question == nil)
        #expect(script.calls.value == ["read", "read"])
    }
}

@MainActor @Test func a3641_missingOrMismatchedIdentitiesAndDuplicateRecordsWithholdTheVault() async throws {
    try await vaultBench41 { app, feed, script in
        let original = try #require(app.hosts[host41])
        let order = app.order
        defer { app.hosts[host41] = original; app.order = order }
        app.hosts[host41]?.record.firstHostID = nil
        feed.hostsChanged()
        #expect(feed.facts.phase == .notConnected)
        app.hosts[host41] = original
        app.hosts[host41]?.welcomeHostID = "wrong"
        feed.hostsChanged()
        #expect(feed.facts.phase == .notConnected)
        app.hosts[host41] = original
        app.order.append(host41)
        feed.hostsChanged()
        #expect(feed.facts.phase == .notConnected)
        app.order = order
        app.hosts[host41]?.connectionState = .disconnected
        feed.hostsChanged()
        #expect(feed.facts.phase == .notConnected)
        app.hosts[host41] = original
        feed.hostsChanged()
        try await a35Until("Reconnected") { feed.facts.phase == .shown }
        #expect(script.calls.value == ["read", "read"])
    }
}

@MainActor @Test func a3641_replacingOnlyTheConnectionInvalidatesAPendingChange() async throws {
    try await vaultBench41 { app, feed, script in
        let original = try #require(app.hosts[host41])
        let pool = try #require(feed.facts.pools.first)
        let replacement = try await a923Connect(A923Host(version: 1))
        feed.movePoolKey("backup", up: true, in: pool, hostID: host41)
        app.hosts[host41]?.connection = replacement
        feed.hostsChanged()
        #expect(feed.facts.phase != .shown && feed.facts.poolBusy == nil)
        app.hosts[host41] = original
        await replacement.stop()
        feed.hostsChanged()
        try await a35Until("Original connection") { feed.facts.phase == .shown }
        #expect(script.calls.value == ["read", "read"])
    }
}

@MainActor @Test func a3641_inFlightRepliesAndRedialsCannotValidateAnotherVisit() async throws {
    try await vaultBench41 { app, feed, script in
        let original = try #require(app.hosts[host41])
        let local = A923Host()
        await local.set { script.answer($0) }
        let socket = try await a923Connect(local)
        var machine = original
        machine.connection = socket
        machine.record.endpoint = .local(socketPath: "fixture")
        machine.record.firstHostID = nil
        machine.welcomeHostID = ""
        app.hosts[host41] = machine
        defer { app.hosts[host41] = original }
        feed.hostsChanged()
        try await a35Until("Local Vault") { feed.facts.phase == .shown }
        let pool = try #require(feed.facts.pools.first)
        await local.hold { if case .changeVaultPool = $0.body { true } else { false } }
        feed.movePoolKey("backup", up: true, in: pool, hostID: host41)
        try await a35Until("Write left for the first socket") {
            await local.commands.contains { if case .changeVaultPool = $0.command.body { true } else { false } }
        }
        // The reply wins the race against the next app render.
        app.hosts[host41] = original
        await local.release()
        try await a35Until("Discard late write") { feed.facts.phase == .notConnected }
        #expect(feed.facts.host?.needsReview == true && feed.facts.pools.isEmpty)
        app.hosts[host41] = machine
        feed.hostsChanged()
        try await a35Until("Fresh list") { feed.facts.phase == .shown }
        let generation = try #require(await socket.chatActionGeneration)
        await local.cut(1)
        try await a35Until("Socket reconnected before the main view changed") {
            guard let next = await socket.chatActionGeneration else { return false }
            return next != generation
        }
        feed.movePoolKey("backup", up: true, in: pool, hostID: host41)
        try await a35Until("Old list rejected") { feed.facts.phase == .notConnected }
        #expect(script.calls.value == ["read", "read", "write", "read"])
        app.hosts[host41] = original
        await socket.stop()
    }
}

@MainActor @Test func a3641_lateScriptedAnswersCannotReplaceANewVisit() {
    var first: (@MainActor (DashboardCommands.Answer) -> Void)?
    let source = VaultSource(hosts: { ["one", "two"].map { VaultHost(id: $0, name: $0, isReady: true) } },
                             current: { "one" }, send: { id, command, done in
        if case .listVault = command, id == "one" { first = done }
        else if case .listVault = command { done(.success(.vault(.init()))) }
        else { done(.success(.xAccount(.init()))) }
    })
    let feed = VaultFeed(source: source)
    feed.appeared()
    feed.chooseHost("two")
    first?(.success(.vault(VaultScript41().vault)))
    #expect(feed.facts.hostID == "two" && feed.facts.phase == .shown && feed.facts.pools.isEmpty)
    feed.disappeared()
}
