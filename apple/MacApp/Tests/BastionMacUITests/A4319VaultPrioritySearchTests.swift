import BastionKit
@testable import BastionMacUI
import Testing

private func a4319Pool(_ provider: String, inactive: Bool = false) -> BNVaultPool {
    var pool = BNVaultPool()
    pool.providerID = provider
    pool.name = "PrivateGroup"
    pool.endpoint = provider == "azure" ? "https://privatehost.example" : ""
    pool.keys = [.with {
        $0.keyID = inactive ? "privateID" : "primary"
        $0.name = "PrivateLabel"
        $0.masked = "••••"
    }]
    return pool
}

@MainActor @Test func a4319_inactiveBackupsAreSearchableWithoutAnActiveProvider() throws {
    var facts = VaultPageFacts()
    facts.inactivePools = [a4319Pool("azure", inactive: true)]
    let rows = VaultPageRows.rows(facts)
    let vault = SettingsPage.vault
    let page = SettingsPage(id: vault.id, label: vault.label, glyph: vault.glyph, category: vault.category,
                            rows: { _ in rows }, view: vault.view, results: vault.results)
    let model = SettingsModel(style: StyleModel(defaults: MemoryDefaults()), groups: [[page]])
    for query in ["inactive keys", "Microsoft Azure backups", "vault fallback", "API key priority"] {
        model.query = query
        #expect(model.results?.first?.rows.map(\.id) == [VaultPageRows.priorities])
    }
    let row = try #require(rows.first { $0.id == VaultPageRows.priorities })
    #expect(!row.keywords.split(separator: " ").contains("active"))
    for query in ["PrivateGroup", "PrivateLabel", "privatehost", "privateID", "••••", "OpenRouter"] {
        model.query = query
        #expect(model.results?.isEmpty == true)
    }
}

@MainActor @Test func a4319_onePriorityRowTracksTheVisibleGroupsAndKeepsOtherRowsInPlace() throws {
    var facts = VaultPageFacts()
    let empty = VaultPageRows.rows(facts)
    #expect(empty == VaultPageRows.rows(nil))
    #expect(!empty.contains { $0.id == VaultPageRows.priorities })

    facts.pools = [a4319Pool("openrouter"), a4319Pool("customID")]
    let active = VaultPageRows.rows(facts)
    let row = try #require(active.last)
    #expect(active == empty + [row])
    #expect(row.id == VaultPageRows.priorities)
    #expect(row.keywords.contains("OpenRouter"))
    #expect(row.keywords.contains("active") && !row.keywords.contains("inactive"))
    #expect(!row.keywords.contains("customID") && !row.keywords.contains("PrivateGroup"))

    facts.inactivePools = [a4319Pool("elevenlabs", inactive: true), a4319Pool("azure", inactive: true)]
    let mixed = VaultPageRows.rows(facts)
    #expect(mixed.map(\.id) == active.map(\.id))
    let words = try #require(mixed.last).keywords.split(separator: " ").map(String.init)
    for word in ["active", "inactive", "OpenRouter", "ElevenLabs", "Azure"] {
        #expect(words.contains(word))
    }
}
