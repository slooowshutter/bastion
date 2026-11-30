import AppKit

/// Card A936. The numbers of the editor that the Editor page of Settings
/// changes or adds (`EditorSettings`), each with the web's value: its
/// `useLook` (v11-palette.tsx: `--code-size`, `--code-leading`), its
/// `FilePanel` (v11-graphite-dock.tsx, the hint of ⌘-click) and its
/// `CodeView` (shared/parts.tsx, the indent guides and the links). Every
/// other length and color of the editor is in `Theme.Code`.
enum CodeLook {
    /// A line of code is the size times this, in whole points (`leading`:
    /// `Math.round(size * 1.6)`): 19, 20, 21 and 22 for 12, 12.5, 13 and 14.
    static let leading: CGFloat = 1.6

    /// The indent guides: a line of 1 at each step of `tabSize` columns of
    /// the indent, from the code's left edge, in white at this alpha (the
    /// web's guides of its other variants, between 4.5 and 5.5 percent). An
    /// empty line takes the indent of the next line with text, as VS Code's.
    static let guideAlpha: CGFloat = 0.05
    static let guideWidth: CGFloat = 1
    /// How far down a blank line looks for the next line with text.
    static let guideLookAhead = 400

    /// The hint in the path line (843): "Hold ⌘ and click a name to open
    /// its definition", `text-[12px]` in `mute`, `pl-4` from the path; it
    /// shows only while the editor is at least 620 wide (`@[620px]`).
    static let hint = "Hold ⌘ and click a name to open its definition"
    static let hintSize: CGFloat = 12
    static let hintGap: CGFloat = 16
    static let hintMinWidth: CGFloat = 620

    /// A name that ⌘ arms (the pointer over it, ⌘ held): underlined, in
    /// `text` (`chrome.link`), `textUnderlineOffset: 3`.
    static let linkUnderline = NSUnderlineStyle.single
    /// The longest line that the search for declarations reads (ours, not a
    /// limit of the contract): a declaration is a short line, and a longer
    /// one, which an agent may write, is never handed to the pattern.
    static let declarationLineMax = 1_000
    /// Card A936b. How long the text rests before its names are read off
    /// the main thread: a pause in typing, so that each key does not start
    /// a reading.
    static let declarationDelay: Duration = .milliseconds(150)
}
