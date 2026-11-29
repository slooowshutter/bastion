import AppKit

// Card A1801. The lengths of the Vault page, each with the web's value
// (testing-ui/app/variants/v11-vault.tsx on origin/main). Its colors are the
// theme's: the text, `soft`, the web's `mute`, and the washes of the tokens.

enum VaultMetrics {
    /// A row: `-mx-3 flex h-[56px] items-center gap-3 rounded-[10px] px-3`.
    static let rowHeight: CGFloat = 56
    static let rowSpacing: CGFloat = 12
    /// The mark's square: `size-8 rounded-[9px]` on `press`, the mark in the text's color.
    static let tile: CGFloat = 32
    static let tileRadius: CGFloat = 9
    /// The marks: X at 13, ElevenLabs and a key of the owner's at 15, the key stroked at the web's `stroke` (1.6).
    static let xMark: CGFloat = 13
    static let elevenLabsMark: CGFloat = 15
    static let keyMark: CGFloat = 15
    static let markStroke: CGFloat = 1.6
    /// What sits under a row's name starts at its name: the tile and the gap.
    static let textColumn: CGFloat = tile + rowSpacing
    /// The name (`text-[13.5px] leading-5`), and what it is for (`text-[12.5px] leading-[18px]` in `mute`).
    static let useFont: CGFloat = 12.5
    static let useLeading: CGFloat = 18
    /// The masked value: `font-mono text-[12px]` in `soft`, in a column as wide as the engine's longest mask (12
    /// characters, CONTRACTS-18.md 2.2), not the web's 150: its status column is not drawn here.
    static let maskedWidth: CGFloat = 96
    static let maskedFont: CGFloat = 12
    /// The field of a key: `h-[30px] w-[220px] rounded-[8px] px-3`, the value in mono at 12.5, its placeholder in
    /// the interface's face; Save beside it, `h-[30px]` in the blue.
    static let fieldWidth: CGFloat = 220
    static let fieldHeight: CGFloat = 30
    static let fieldRadius: CGFloat = 8
    static let fieldPadding: CGFloat = 12
    static let fieldFont: CGFloat = 12.5
    /// The space between the controls at the right of a row (`gap-2`).
    static let controlSpacing: CGFloat = 8
    /// "Add a key": `mt-1 h-10 gap-3 text-[13.5px]` in `soft`, its plus at 16 in a square of 32.
    static let addHeight: CGFloat = 40
    static let addTop: CGFloat = 4
    static let addGlyph: CGFloat = 16
    /// The name of a new key fills what the field and Save leave.
    static let nameMinWidth: CGFloat = 120
    /// The lines under a row (its account, its question, its error): `pb-3`, each `mt-1.5`.
    static let underBottom: CGFloat = 12
    static let underSpacing: CGFloat = 6
    /// The account's photo, round, before "Signed in as".
    static let photo: CGFloat = 24
    static let photoSpacing: CGFloat = 10
    static let photoFont: CGFloat = 11
    /// A row's How: the space between its word and its chevron.
    static let howSpacing: CGFloat = 4
    /// The steps of a row's How: a wash as the web's open form (`rounded-[10px] p-3`), the numbers
    /// in a column of 18, `space-y-2`.
    static let stepsPadding: CGFloat = 12
    static let stepsRadius: CGFloat = 10
    static let stepsAlpha = 0.04
    static let stepNumber: CGFloat = 18
    static let stepSpacing: CGFloat = 8
    /// The Callback URI: a field's look in mono, Copy beside it.
    static let uriHeight: CGFloat = 26
    static let uriRadius: CGFloat = 7
    static let uriPadding: CGFloat = 10
    static let uriFont: CGFloat = 12
    /// How long Copy says "Copied".
    static let copiedTime: Duration = .milliseconds(1500)
    /// The note under the list (`pt-4`).
    static let noteTop: CGFloat = 16
}
