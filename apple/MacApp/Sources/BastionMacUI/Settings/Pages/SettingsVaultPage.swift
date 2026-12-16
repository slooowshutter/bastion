import BastionKit
import SwiftUI

// Card A1801 (CONTRACTS-18.md 6.1). Settings → Vault, after Agents: X's
// Client ID with Sign in with X, the ElevenLabs key, and any key of the
// owner's by name, kept on the host chosen at the top and never shown
// again. The design is testing-ui/app/variants/v11-vault.tsx on origin/main;
// what it reads and asks is `VaultFeed`, what it draws `VaultViews.swift`.

extension SettingsPage {
    static let vault = vaultPage { model in model.app.map(VaultFeed.of) }

    /// The page, with the feed of `feed` (nil: a picture with no app). A test gives its own.
    static func vaultPage(feed: @escaping @MainActor @Sendable (SettingsModel) -> VaultFeed?) -> SettingsPage {
        SettingsPage(
            id: .vault, label: "Vault", glyph: .key, category: "Vault",
            rows: { model in VaultPageRows.rows(feed(model)?.facts) },
            view: { model in
                AnyView(SettingsPane(model: model, title: "Vault") { VaultContent(model: model, feed: feed(model), found: nil) })
            },
            results: { model, found in AnyView(VaultContent(model: model, feed: feed(model), found: Set(found.map(\.id)))) })
    }
}

/// The rows of the page for the window's search and the command bar ("Vault: X").
enum VaultPageRows {
    static let add = "vault.add"
    static let priorities = "vault.priorities"

    /// The row of a key, by its `key_id`.
    static func key(_ id: String) -> String { "vault.key.\(id)" }

    /// X and ElevenLabs, the owner's keys of the host shown, and "Add a key".
    static func rows(_ facts: VaultPageFacts?) -> [SettingsPage.Row] {
        let keys = (facts?.keys ?? []).map { row in
            SettingsPage.Row(id: key(row.id), label: row.name, description: row.use, keywords: "vault key api secret token")
        }
        var rows = [
            SettingsPage.Row(
                id: key(VaultX.keyID), label: "X", description: "Bookmarks from X",
                keywords: "vault key client id sign in sign out twitter bookmarks account oauth callback"),
            SettingsPage.Row(
                id: key(VaultX.elevenLabsID), label: "ElevenLabs", description: "Talk, the voice agent", keywords: "vault key api voice talk"),
        ] + keys + [SettingsPage.Row(id: add, label: "Add a key", description: "A key of yours, by name", keywords: "vault new api key secret token")]
        if let facts, !facts.pools.isEmpty || !facts.inactivePools.isEmpty {
            // Only index public service names. Pool and key labels can be private.
            let providers = Set(facts.pools.map(\.providerID) + facts.inactivePools.map(\.providerID))
            var words = "vault priorities fallback backups"
            if !facts.pools.isEmpty { words += " active" }
            if !facts.inactivePools.isEmpty { words += " inactive" }
            if providers.contains("azure") { words += " Microsoft Azure" }
            if providers.contains("openrouter") { words += " OpenRouter" }
            if providers.contains(VaultX.elevenLabsID) { words += " ElevenLabs" }
            rows.append(SettingsPage.Row(id: priorities, label: "API key priority", description: "Order and manage alternative keys",
                                        keywords: words))
        }
        return rows
    }
}
