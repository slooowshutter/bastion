import BastionKit

/// The masked row and priority list at the moment Replace was pressed.
struct VaultOriginalEdit: Equatable {
    static let review = "Refresh the Vault and review the saved key before replacing it."

    let host: VaultHost
    let visit: Int
    let listing: Int
    let row: BNVaultKey
    let pool: BNVaultPool?
    let checked: Bool

    init?(_ id: String, host: VaultHost, visit: Int, listing: Int, vault: BNVault) {
        let matches = vault.keys.filter { $0.keyID == id }
        let voice = id == VaultX.elevenLabsID
        guard matches.count == 1, let row = matches.first, row.keyID.utf8.elementsEqual(id.utf8),
              row.builtin == voice, voice || BastionID.isValid(id),
              VaultKeyCheck.masked(row.masked), !row.name.isEmpty,
              !vault.inactivePools.contains(where: { $0.providerID == id }) else { return nil }

        let pool = vault.pools.first(where: { $0.providerID == id })
        if let pool {
            guard pool.endpoint.isEmpty, vault.matchesActive(pool),
                  pool.name.utf8.elementsEqual(row.name.utf8),
                  let primary = pool.keys.first(where: { $0.keyID == "primary" }),
                  primary.builtin, primary.setMs == row.setMs,
                  primary.masked.utf8.elementsEqual(row.masked.utf8),
                  pool.keys.allSatisfy({ key in
                      (key.keyID == "primary" || (!key.builtin && BastionID.isValid(key.keyID)))
                          && !key.name.isEmpty && key.name.utf8.count <= Limits.vaultNameMaxBytes
                          && !key.name.unicodeScalars.contains { $0.properties.generalCategory == .control }
                          && (!vault.checkedOriginalEdits || key.setMs > 0)
                  }) else { return nil }
        } else if vault.checkedOriginalEdits || !vault.pools.isEmpty || !vault.inactivePools.isEmpty {
            return nil
        }

        self.host = host
        self.visit = visit
        self.listing = listing
        self.row = row
        self.pool = pool
        checked = vault.checkedOriginalEdits
    }

    /// The host can replace the original value and advance its revision. All
    /// aliases, backup revisions and the order still belong to the same list.
    func accepts(_ vault: BNVault) -> Bool {
        guard checked else { return true }
        guard vault.checkedOriginalEdits, var expected = pool,
              let index = expected.keys.firstIndex(where: { $0.keyID == "primary" }),
              let next = Self(row.keyID, host: host, visit: visit, listing: listing, vault: vault),
              next.row.setMs > row.setMs, next.row.name.utf8.elementsEqual(row.name.utf8),
              next.row.use.utf8.elementsEqual(row.use.utf8) else { return false }
        expected.keys[index].setMs = next.row.setMs
        expected.keys[index].masked = next.row.masked
        return vault.matchesActive(expected)
    }
}
