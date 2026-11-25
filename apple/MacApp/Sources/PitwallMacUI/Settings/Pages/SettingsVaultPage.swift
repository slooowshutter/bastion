import PitwallKit
import SwiftUI

// Card A1601 (CONTRACTS-16.md 6.1). Settings → Vault: X's Client ID with
// Sign in with X, the ElevenLabs key, and any key of the owner's by name,
// kept on the host and never shown again. The design is
// testing-ui/app/variants/v11-vault.tsx on origin/main. The lead's stub: a
// page not built yet, which the sidebar leaves out until A1601 builds it.

extension SettingsPage {
    static let vault = SettingsPage(id: .vault, label: "Vault", glyph: .key, category: "Vault")
}
