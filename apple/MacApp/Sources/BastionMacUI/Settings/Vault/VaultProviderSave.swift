import BastionKit
import SwiftUI

/// The masked selection at the start of an edit. Typed values stay in the secure field's state.
struct VaultProviderSave: Equatable {
    let hostID: String
    let visit: Int
    let listing: Int
    let provider: BNVoiceProvider
    let checked: Bool
    let active: BNVaultPool?
    let inactive: [BNVaultPool]

    struct Confirmation: Equatable {
        let id = UUID()
        let resource: String
        let count: Int

        var note: String {
            let alternatives = count == 1 ? "one saved alternative" : "\(count) saved alternatives"
            return "Saving this key reactivates \(alternatives) for \(resource) in the saved priority order. An alternative may be used before the new original."
        }
    }

    init?(hostID: String, visit: Int, listing: Int, row: BNVoiceProvider, vault: BNVault) {
        let id = row.providerID
        guard !row.builtIn, id == "azure" || id == "openrouter", row.needsEndpoint == (id == "azure"),
              row.masked.isEmpty || VaultKeyCheck.masked(row.masked),
              !vault.keys.contains(where: { $0.keyID == id }) else { return nil }
        if id == "openrouter" {
            guard row.endpoint.isEmpty else { return nil }
        } else if !row.endpoint.isEmpty {
            guard Self.azureEndpoint(row.endpoint) == row.endpoint else { return nil }
        }

        let pools = vault.pools.filter { $0.providerID == id }
        let dormant = vault.inactivePools.filter { $0.providerID == id }
        let checked = vault.checkedProviderEdits
        guard pools.count <= 1, Set(dormant.map(\.endpoint)).count == dormant.count else { return nil }
        for pool in dormant {
            guard pool.isInactiveBackupList, pool.endpoint != pools.first?.endpoint,
                  Self.validBackups(pool.keys, checked: checked) else { return nil }
        }
        if let pool = pools.first {
            let originals = pool.keys.filter { $0.keyID == "primary" }
            guard originals.count == 1, let original = originals.first, !row.masked.isEmpty,
                  pool.endpoint == row.endpoint, id != "azure" || pool.azureResource != nil,
                  Self.validBackups(pool.keys.filter { $0.keyID != "primary" }, checked: checked) else { return nil }
            // Older hosts can omit the original mask in their priority list. The provider row still identifies it.
            if checked || pool.checkedEdits || !original.masked.isEmpty {
                guard vault.supportsCheck(pool), original.masked.utf8.elementsEqual(row.masked.utf8) else { return nil }
            }
        } else if !row.masked.isEmpty {
            // Azure Speech predates resource endpoints and has a separate owner key.
            let speech = id == "azure" && row.endpoint.isEmpty && vault.keys.contains {
                !$0.builtin && $0.name.caseInsensitiveCompare("Azure Speech") == .orderedSame && VaultKeyCheck.masked($0.masked)
            }
            guard speech || (!checked && vault.pools.isEmpty && vault.inactivePools.isEmpty) else { return nil }
        } else if !row.endpoint.isEmpty {
            return nil
        }
        self.hostID = hostID
        self.visit = visit
        self.listing = listing
        self.provider = row
        self.checked = checked
        active = pools.first
        inactive = dormant
    }

    private static func validBackups(_ keys: [BNVaultKey], checked: Bool) -> Bool {
        var ids = Set<String>()
        return keys.allSatisfy {
            !$0.keyID.isEmpty && !$0.builtin && ids.insert($0.keyID).inserted &&
                (!checked || BastionID.isValid($0.keyID)) && VaultKeyCheck.masked($0.masked)
        }
    }

    /// Match the host's Azure resource normalization before deciding which saved list is affected.
    private static func azureEndpoint(_ input: String) -> String? {
        guard !input.contains(where: { "@?#\\".contains($0) || $0.isNewline }),
              !input.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        let address = input.contains("://") ? input : "https://" + input
        guard address.hasPrefix("https://") else { return nil }
        let authority = address.dropFirst("https://".count).prefix { $0 != "/" }
        let pool = BNVaultPool.with {
            $0.providerID = "azure"
            $0.endpoint = "https://" + String(authority)
        }
        return pool.azureResource == nil ? nil : pool.endpoint
    }

    func destination(_ input: String) -> String? {
        if provider.providerID == "openrouter" { return input.isEmpty ? "" : nil }
        return Self.azureEndpoint(input)
    }

    func requiresUpdate(for endpoint: String) -> Bool {
        guard !checked else { return false }
        if inactive.contains(where: { $0.endpoint == endpoint }) { return true }
        return active.map { $0.endpoint != endpoint && $0.keys.count > 1 } ?? false
    }

    func confirmation(for endpoint: String) -> Confirmation? {
        guard let pool = inactive.first(where: { $0.endpoint == endpoint }) else { return nil }
        let resource = pool.azureResource.map { "Azure at \($0)" } ?? "OpenRouter"
        return Confirmation(resource: resource, count: pool.keys.count)
    }

    func command(endpoint: String, key: String) -> BNCommand.OneOf_Body {
        let settings = BNSetVoiceProvider.with {
            $0.providerID = provider.providerID
            $0.endpoint = endpoint
            $0.key = key
        }
        guard checked else { return .setVoiceProvider(settings) }
        return .changeVaultPool(.with {
            $0.providerID = provider.providerID
            $0.endpoint = active?.endpoint ?? ""
            $0.configureProvider.settings = settings
            if let active { $0.configureProvider.active = active }
            $0.configureProvider.inactive = inactive
        })
    }
}

struct VaultProviderReactivation: View {
    let feed: VoiceProvidersFeed
    let hostID: String
    let provider: String
    let visit: Int
    let prompt: VaultProviderSave.Confirmation
    let tokens: StyleTokens

    var body: some View {
        VStack(alignment: .leading, spacing: VaultMetrics.controlSpacing) {
            Text(prompt.note)
                .text(tokens, SettingsMetrics.descriptionFont)
                .foregroundStyle(Color(tokens.text))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: VaultMetrics.controlSpacing) {
                AgentsButton(title: "Save and reactivate", kind: .main, tokens: tokens) {
                    feed.during(visit) { feed.confirmSave(hostID, provider: provider, confirmation: prompt.id) }
                }
                AgentsButton(title: "Cancel", tokens: tokens) {
                    feed.during(visit) {
                        if feed.state(hostID).reactivation == prompt { feed.cancel(hostID) }
                    }
                }
            }
        }
    }
}
