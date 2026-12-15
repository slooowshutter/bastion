import BastionKit
import Foundation

/// Keep only labels and order. The Vault reply, identifiers, masks and Azure
/// endpoints are needed for validation, never for presentation.
struct PhoneKeyPriorities: CustomReflectable {
    enum Use: Equatable {
        case provider, legacySpeech, stored, inactive
    }

    struct Key: Equatable {
        let name: String
        let original: Bool
    }

    struct Group {
        let name: String
        let use: Use
        let keys: [Key]
    }

    let groups: [Group]
    let legacy: Bool

    func heading(for group: Group, at index: Int) -> String {
        switch group.use {
        case .provider: return group.name
        case .stored: return "Custom · " + group.name
        case .legacySpeech: return "Legacy · " + group.name
        case .inactive:
            let preceding = groups.prefix(index).count { $0.use == .inactive && $0.name == group.name }
            return "Inactive · \(group.name) · \(preceding + 1)"
        }
    }

    var customMirror: Mirror { Mirror(self, children: ["groups": groups.count]) }

    init?(_ vault: BNVault) {
        let builtins = ["x_client_id": ("X", "Bookmarks from X"), "elevenlabs": ("ElevenLabs", "Talk, the voice agent")]
        guard vault.unknownFields.data.isEmpty, vault.keys.first?.keyID == "x_client_id",
              vault.keys.dropFirst().first?.keyID == "elevenlabs",
              vault.keys.count <= Limits.vaultKeysMax + builtins.count else { return nil }

        var owners = [String: BNVaultKey]()
        var names = Set<String>()
        var ids = Set<String>()
        for key in vault.keys {
            guard key.unknownFields.data.isEmpty, Self.label(key.name), names.insert(key.name.lowercased()).inserted,
                  owners[key.keyID] == nil else { return nil }
            if let (name, purpose) = builtins[key.keyID] {
                guard key.builtin, key.name == name, key.use == purpose,
                      Self.configured(key) || (key.setMs == 0 && key.masked.isEmpty)
                else { return nil }
            } else {
                guard !key.builtin, key.use == "Added by you", BastionID.isValid(key.keyID),
                      ids.insert(key.keyID).inserted, Self.configured(key)
                else { return nil }
            }
            owners[key.keyID] = key
        }

        // A pre-pool host and an up-to-date host with no keys both omit pools.
        legacy = vault.pools.isEmpty && vault.inactivePools.isEmpty
            && !vault.checkedOrder && !vault.checkedProviderEdits && !vault.checkedOriginalEdits
        if legacy {
            groups = []
            return
        }

        var active = Set<String>()
        var scopes = [String: Set<String>]()
        var result = [Group]()
        for inactive in [false, true] {
            for pool in inactive ? vault.inactivePools : vault.pools {
                let provider = pool.providerID
                let original = owners[provider]
                // The Mac keeps Azure backups scoped to the exact saved endpoint spelling.
                guard pool.unknownFields.data.isEmpty, !pool.keys.isEmpty,
                      scopes[provider, default: []].insert(pool.endpoint).inserted,
                      inactive || active.insert(provider).inserted else { return nil }
                let use: Use
                switch provider {
                case "azure":
                    guard pool.name == "Microsoft Azure", Self.azure(pool.endpoint) else { return nil }
                    use = .provider
                case "openrouter":
                    guard pool.name == "OpenRouter", pool.endpoint.isEmpty else { return nil }
                    use = .provider
                case "elevenlabs":
                    guard pool.name == "ElevenLabs", pool.endpoint.isEmpty,
                          let original, Self.configured(original) != inactive else { return nil }
                    use = .provider
                default:
                    guard !inactive, let original, !original.builtin, pool.endpoint.isEmpty,
                          pool.name.utf8.elementsEqual(original.name.utf8) else { return nil }
                    use = pool.name.lowercased() == "azure speech" ? .legacySpeech : .stored
                }
                var labels = Set<String>()
                var keys = [Key]()
                var primary = false
                // Older voice provider files omit set_ms on the active original.
                let legacyProvider = !inactive && (provider == "azure" || provider == "openrouter")
                for key in pool.keys {
                    guard key.unknownFields.data.isEmpty, Self.configured(key, legacyProvider: legacyProvider), Self.label(key.name),
                          labels.insert(key.name.lowercased()).inserted, key.use.utf8.elementsEqual(pool.name.utf8)
                    else { return nil }
                    if key.keyID == "primary" {
                        guard !inactive, key.builtin, !primary else { return nil }
                        if let original {
                            guard original.setMs == key.setMs, original.masked.utf8.elementsEqual(key.masked.utf8)
                            else { return nil }
                        }
                        primary = true
                    } else {
                        guard !key.builtin, BastionID.isValid(key.keyID), ids.insert(key.keyID).inserted,
                              ids.count <= Limits.vaultKeysMax else { return nil }
                    }
                    keys.append(Key(name: key.name, original: key.builtin))
                }
                guard primary != inactive else { return nil }
                result.append(Group(name: pool.name, use: inactive ? .inactive : use, keys: keys))
            }
        }
        guard owners.values.allSatisfy({ $0.keyID == "x_client_id" || $0.setMs == 0 || active.contains($0.keyID) })
        else { return nil }
        groups = result
    }

    private static func label(_ name: String) -> Bool {
        name.utf8.count <= Limits.vaultNameMaxBytes && OrganizationAccounts.display(name) == name
            && !ToolCallText.hasPrivateContent(name)
            && !containsIdentifier(name)
    }

    static func containsIdentifier(_ text: String) -> Bool {
        text.firstMatch(of: /[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}/) != nil
    }

    private static func configured(_ key: BNVaultKey, legacyProvider: Bool = false) -> Bool {
        guard key.setMs > 0 || (legacyProvider && key.setMs == 0 && key.builtin && key.keyID == "primary") else { return false }
        let dots = "••••"
        let mask = key.masked.unicodeScalars
        return key.masked == dots || String(mask.dropFirst(dots.count).dropLast(dots.count)) == dots
            && !mask.contains { $0.properties.isBidiControl || $0.properties.generalCategory == .control }
    }

    private static func azure(_ endpoint: String) -> Bool {
        guard endpoint.hasPrefix("https://") else { return false }
        let parts = endpoint.dropFirst("https://".count).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard let host = parts.first, host.contains("."),
              host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else { return false }
        if let port = parts.dropFirst().first, UInt16(port) == nil { return false }
        return true
    }
}
