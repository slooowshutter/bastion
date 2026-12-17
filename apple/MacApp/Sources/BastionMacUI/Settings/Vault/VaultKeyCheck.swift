import BastionKit

/// An entry in the current masked listing. No material from a response is used as status text.
struct VaultKeyCheck: Hashable {
    enum Status: Equatable { case checking, accepted, failed(Problem) }

    enum Problem {
        case changed, refused, paymentRequired, rateLimited, unavailable, unconfirmed

        static func reason(_ message: String) -> Self {
            switch message {
            case "This key changed. Refresh the Vault and try again.": .changed
            case "The provider refused this key.", "ElevenLabs refused Text to Speech access.": .refused
            case "The provider requires payment for this key.": .paymentRequired
            case "The provider rate-limited the check.": .rateLimited
            case "Could not reach the provider.": .unavailable
            default: .unconfirmed
            }
        }
    }

    let providerID: String
    let keyID: String

    var scope: String {
        switch providerID {
        case "azure": "Azure’s token service"
        case "elevenlabs": "ElevenLabs Text to Speech only"
        default: "OpenRouter key access"
        }
    }

    var accepted: String { "Key accepted for \(scope)." }

    func message(_ problem: Problem) -> String {
        switch problem {
        case .changed: "The key list changed. Reopen the Vault to refresh it."
        case .refused: "Key refused for \(scope). Check the key and its permissions."
        case .paymentRequired: "Payment required for \(scope). Check billing or move this key to last if another key is available."
        case .rateLimited: "Too many requests. Check \(scope) again later."
        case .unavailable: "The host couldn’t reach the provider to check \(scope)."
        case .unconfirmed: "Couldn’t confirm \(scope). Check the saved key and make sure the host is up to date."
        }
    }

    static func masked(_ text: String) -> Bool {
        let middle = "••••"
        let scalars = text.unicodeScalars
        return text == middle || String(scalars.dropFirst(middle.count).dropLast(middle.count)) == middle
            && !scalars.contains { $0.properties.generalCategory == .control }
    }
}

extension BNVault {
    /// Unknown, dormant and ambiguous entries must not send a check. Include all
    /// active rows here, even ones the page would normally filter out.
    func supportsCheck(_ pool: BNVaultPool) -> Bool {
        switch pool.providerID {
        case "azure": guard pool.azureResource != nil else { return false }
        case "elevenlabs", "openrouter": guard pool.endpoint.isEmpty else { return false }
        default: return false
        }
        return matchesActive(pool)
    }

    /// Check the entire masked list before authorizing an operation from an old row.
    func matchesActive(_ pool: BNVaultPool) -> Bool {
        let current = pools.filter { $0.providerID == pool.providerID }
        guard current.count == 1, let offered = current.first, offered == pool,
              offered.providerID.utf8.elementsEqual(pool.providerID.utf8),
              offered.endpoint.utf8.elementsEqual(pool.endpoint.utf8),
              offered.name.utf8.elementsEqual(pool.name.utf8),
              !inactivePools.contains(where: { $0.providerID == pool.providerID && $0.endpoint == pool.endpoint }),
              pool.keys.contains(where: { $0.keyID == "primary" }) else { return false }
        var seen = Set<String>()
        // Protobuf string equality in Swift normalizes Unicode. The host checks exact bytes.
        return zip(offered.keys, pool.keys).allSatisfy { left, right in
            !left.keyID.isEmpty && seen.insert(left.keyID).inserted && VaultKeyCheck.masked(left.masked)
                && left.keyID.utf8.elementsEqual(right.keyID.utf8) && left.name.utf8.elementsEqual(right.name.utf8)
                && left.masked.utf8.elementsEqual(right.masked.utf8) && left.use.utf8.elementsEqual(right.use.utf8)
        }
    }
}
