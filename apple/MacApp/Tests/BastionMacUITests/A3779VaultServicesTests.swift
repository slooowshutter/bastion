import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class ServiceVault {
    var writes: [(String, String)] = []

    func make() -> VaultFeed {
        let source = VaultSource(hosts: {
            [VaultHost(id: "one", name: "Desktop", isReady: true), VaultHost(id: "two", name: "Laptop", isReady: true)]
        }, current: { "one" }, send: { [self] id, body, done in
            var vault = BNVault()
            vault.keys = [.with { $0.keyID = UUID().uuidString.lowercased(); $0.name = "gItHuB"; $0.masked = "••••" }]
            switch body {
            case .listVault: done(.success(.vault(vault)))
            case .readXAccount: done(.success(.xAccount(.init())))
            case .setVaultKey(let add):
                #expect(add.keyID.isEmpty && !add.value.isEmpty)
                writes.append((id, add.name))
                vault.keys.append(.with { $0.keyID = UUID().uuidString.lowercased(); $0.name = add.name; $0.masked = "••••" })
                done(.success(.vault(vault)))
            default: Issue.record("Unexpected request"); done(.failure(.unexpected))
            }
        })
        let feed = VaultFeed(source: source)
        feed.appeared()
        return feed
    }
}

@MainActor @Test func a3779_serviceSuggestionsOnlyFillTheNameAndCreateOrdinaryKeysOnSave() {
    let source = ServiceVault()
    let feed = source.make()
    feed.add()
    let shown = feed.facts
    #expect(VaultServiceName.allCases.map(\.rawValue) == ["OpenAI", "GitHub", "Vercel", "Supabase"])
    #expect(VaultServiceName.gitHub.taken(in: shown))
    VaultServiceName.gitHub.choose(in: feed, shown: shown)
    #expect(feed.draft(VaultFeed.newName).isEmpty)
    VaultServiceName.openAI.choose(in: feed, shown: shown)
    VaultServiceName.vercel.choose(in: feed, shown: shown)
    #expect(feed.draft(VaultFeed.newName) == "OpenAI")
    #expect(feed.draft(VaultFeed.newValue).isEmpty && source.writes.isEmpty)
    feed.type(UUID().uuidString, row: VaultFeed.newValue, hostID: "one")
    feed.saveNew(hostID: "one")
    #expect(source.writes.count == 1 && source.writes.first?.0 == "one" && source.writes.first?.1 == "OpenAI")
    #expect(VaultServiceName.openAI.taken(in: feed.facts))
    #expect(feed.facts.keys.last?.masked == "••••")
    #expect(!feed.facts.adding && feed.draft(VaultFeed.newValue).isEmpty)
}

@MainActor @Test func a3779_staleVisitorsAndExistingDraftsNeverReceiveASuggestedName() {
    let source = ServiceVault()
    let feed = source.make()
    feed.add()
    let original = feed.facts
    feed.type(UUID().uuidString, row: VaultFeed.newValue, hostID: "one")
    VaultServiceName.supabase.choose(in: feed, shown: original)
    #expect(feed.draft(VaultFeed.newName).isEmpty && !feed.draft(VaultFeed.newValue).isEmpty)
    feed.cancelAdd()
    VaultServiceName.vercel.choose(in: feed, shown: original)
    #expect(feed.draft(VaultFeed.newName).isEmpty)
    feed.chooseHost("two")
    feed.add()
    VaultServiceName.openAI.choose(in: feed, shown: original)
    #expect(feed.draft(VaultFeed.newName).isEmpty && feed.draft(VaultFeed.newValue).isEmpty)
    feed.chooseHost("one")
    feed.add()
    VaultServiceName.vercel.choose(in: feed, shown: original)
    #expect(feed.draft(VaultFeed.newName).isEmpty)
    VaultServiceName.supabase.choose(in: feed, shown: feed.facts)
    #expect(feed.draft(VaultFeed.newName) == "Supabase" && source.writes.isEmpty)
}

@MainActor @Test func a3779_addKeyAtBothVaultWidths() throws {
    _ = NSApplication.shared
    let source = ServiceVault()
    let feed = source.make()
    let style = StyleModel(defaults: MemoryDefaults())
    let pages = SettingsPage.groups.map { group in group.map { $0.id == .vault ? SettingsPage.vaultPage { _ in feed } : $0 } }
    let controller = SettingsWindowController(style: style, drawsLights: true, groups: pages)
    defer { controller.window?.close() }
    controller.model.page = .vault
    let root = try #require(controller.window?.contentView)
    root.layoutSubtreeIfNeeded()
    feed.add()
    for width in [SettingsMetrics.width, 720] {
        let size = NSSize(width: width, height: 900)
        controller.window?.setContentSize(size)
        root.layoutSubtreeIfNeeded()
        let png = try controller.picture(size: size)
        #expect(!png.isEmpty && feed.facts.adding && source.writes.isEmpty)
        Attachment.record(png, named: "a3779-services-\(Int(width)).png")
    }
}
