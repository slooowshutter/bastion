import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4119_vaultBlocksPreviewTheBuiltInRowsAndRevealOnlyOnConfirmation() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let bar = scene.controller.palette
    let feed = VaultFeed(source: VaultSource(
        hosts: { [VaultHost(id: "fixture", name: "Mac", isReady: true)] },
        current: { "fixture" },
        send: { _, _, done in
            Issue.record("A palette link sent a Vault command")
            done(.failure(.unexpected))
        }))
    feed.actions.open = { _ in Issue.record("A palette link opened a browser") }
    feed.actions.listen = { _ in Issue.record("A palette link started sign-in") }
    bar.settingsGroups = [[.vaultPage { _ in feed }]]
    let settings = SettingsModel(style: scene.style, groups: bar.settingsGroups)
    // Keep Settings off screen while exercising its linked-row selection and highlight.
    bar.openSettingsPage = { page, row in
        settings.show(page: page, row: row, ring: ShowLinkRing(moves: false))
    }
    let recent = bar.recentCommands
    let layout = AppearanceSettings.current.layout
    bar.open(">", animated: false)
    let focus = scene.window.firstResponder
    bar.setText("> /?show=settings:vault/elevenlabs&layout=" + layout.rawValue)
    #expect(bar.items.map(\.label) == ["Open Settings · Vault · ElevenLabs"])
    let stale = try #require(bar.items.first)
    #expect(stale.focus == nil && stale.gear == nil && !bar.waitingForFiles)
    bar.setText("?show=settings:vault/x")
    stale.run()
    #expect(bar.items.map(\.label) == ["Open Settings · Vault · X"])
    #expect(scene.window.firstResponder === focus && settings.flash == nil && bar.isOpen)
    bar.runSelected()
    #expect(!bar.isOpen && settings.page == .vault && settings.linkRing != nil)
    #expect(settings.flash == VaultPageRows.key(VaultX.keyID))
    let visit = settings.flashes
    bar.open("/?show=settings:vault/elevenlabs", animated: false)
    stale.run()
    #expect(bar.isOpen && settings.flashes == visit)
    bar.run(0)
    #expect(settings.flashes > visit && settings.linkRing != nil && !bar.isOpen)
    #expect(settings.flash == VaultPageRows.key(VaultX.elevenLabsID))
    #expect(settings.current.rows(settings).filter { $0.id == settings.flash }.map(\.label) == ["ElevenLabs"])
    #expect(bar.recentCommands == recent && feed.drafts.isEmpty && feed.facts.hostID == nil)
}

@MainActor @Test func a4119_vaultBlocksRejectUnknownNamesExternalLinksAndStaleOrAmbiguousRegistrations() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let bar = scene.controller.palette
    defer { bar.close() }
    bar.openSettingsPage = { _, _ in Issue.record("Unexpected Vault navigation") }
    let page = SettingsPage.vaultPage { _ in nil }
    bar.settingsGroups = [[page]]
    let layout = AppearanceSettings.current.layout
    let mismatch = layout == .classic ? "notion" : "classic"
    let x = "?show=settings:vault/x"
    bar.open(x, animated: false)
    for query in [
        "?show=settings:vault/", "?show=settings:vault/private-label", "?show=settings:vault/x_client_id",
        "?show=settings:vault/\(BastionID.make())", "?show=settings:vault%2Fx", "?show=settings:vault/%78",
        "?show=settings:vault/X", x + "/extra", x + "#fragment", "https://example.invalid/" + x,
        "bastion://show" + x, x + "&layout=", x + "&layout=" + mismatch, x + "&layout=notion&layout=classic"
    ] {
        bar.setText(query)
        #expect(bar.items.isEmpty && !bar.waitingForFiles && bar.fileWorkspace == nil)
        #expect(bar.note != nil && bar.note?.contains("private-label") == false)
        bar.runSelected()
        #expect(bar.isOpen)
    }
    #expect(AppearanceSettings.current.layout == layout)
    bar.setText(x)
    let stale = try #require(bar.items.first)
    bar.settingsGroups = []
    stale.run()
    #expect(bar.isOpen)
    bar.setText("/" + x)
    #expect(bar.items.isEmpty && bar.note != nil)
    bar.settingsGroups = [[page, page]]
    bar.setText(">" + x)
    #expect(bar.items.isEmpty && bar.note != nil)
}

@MainActor @Test func a4119_retainedVaultLinkCannotFollowAWorkspaceSwitch() throws {
    let scene = try FixtureDock.chat(defaults: MemoryDefaults())
    defer { scene.dock.window?.close() }
    let bar = scene.dock.controller.palette
    defer { bar.close() }
    bar.settingsGroups = [[.vaultPage { _ in nil }]]
    bar.openSettingsPage = { _, _ in Issue.record("A retained link followed a new workspace") }
    let previous = try #require(scene.work.selected)
    bar.open("?show=settings:vault/x", animated: false)
    let stale = try #require(bar.items.first)
    scene.work.show(workspaceID: "ws-f1", onHost: Fixture.workHostID)
    try #require(scene.work.selected != previous)
    stale.run()
}
