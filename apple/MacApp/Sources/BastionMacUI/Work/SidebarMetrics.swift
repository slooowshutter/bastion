import AppKit

// Part 22, card A2205 (CONTRACTS-22.md 5). The Sidebar's lengths and times: the web's
// (`testing-ui/app/variants/v11-sidebar.tsx`; the number after a value is its line there). "Ours" marks a length
// the web does not draw. Corners of buttons are the theme's (`ShapeSpec.buttonRadius`), as the web's
// `--theme-button-radius` rounds every button; colors are the theme's (`SidebarColors`).

enum SidebarMetrics {
    // MARK: Project icons

    /// Notion's colors of a page icon (grey, brown, orange, yellow, green, blue, purple, pink, red): Notion's own,
    /// the same in every theme, as the contract keeps Notion's tones.
    static let iconColors: [UInt32] = [0x9B9B9B, 0xBA856F, 0xE99A5C, 0xCA9849, 0x64B886, 0x5E9BDD, 0xA57BD9, 0xD46A9F, 0xE0675F]

    /// One of `iconColors` as a color.
    static func iconColor(_ hex: UInt32) -> NSColor { NSColor(srgbHex: hex) }

    // MARK: The top (213-242)

    /// `px-2 pt-2`: the top and the side of everything, the list and the footer too.
    static let inset: CGFloat = 8
    static let top: CGFloat = 8

    /// The search (220): `h-8 gap-2 px-2.5 text-[13px]`, its glyph 15, "⇧⌘F" at 11.5, a ring of 1 in the line color.
    static let searchHeight: CGFloat = 32
    static let searchPaddingX: CGFloat = 10
    static let searchGap: CGFloat = 8
    static let searchSize: CGFloat = 13
    static let searchGlyph: CGFloat = 15
    static let keysSize: CGFloat = 11.5
    static let ring: CGFloat = 1

    /// Home, Needs you and New workspace (176, 231): `mt-2 space-y-px`, each `h-[30px] gap-2 px-2 text-[13.5px]
    /// font-medium`, its glyph 16 in a box of 20.
    static let navTop: CGFloat = 8

    /// The pill of Needs you (236): `h-[18px] min-w-[18px] px-1 text-[11px] font-semibold`.
    static let pillHeight: CGFloat = 18
    static let pillPaddingX: CGFloat = 4
    static let pillSize: CGFloat = 11

    // MARK: The list (243-299)

    /// `mt-3 … px-2 pb-3`; a group `mt-3` after the one before.
    static let listTop: CGFloat = 12
    static let listBottom: CGFloat = 12
    static let groupGap: CGFloat = 12

    /// A group's heading (256): `h-[26px] gap-1.5 px-2 text-[12px] font-medium`, its chevron 13 with a line of 2.
    static let headingHeight: CGFloat = 26
    static let headingPaddingX: CGFloat = 8
    static let headingGap: CGFloat = 6
    static let headingSize: CGFloat = 12
    static let chevron: CGFloat = 13

    /// A row (275): `mt-px space-y-px`, `h-[30px] gap-2 px-2`; the icon's box `size-5` with its glyph 16; the name
    /// `text-[13.5px] font-medium`; the lines `text-[11.5px]`, `ml-1.5` between added and removed.
    static let rowGap: CGFloat = 1
    static let rowHeight: CGFloat = 30
    static let rowPaddingX: CGFloat = 8
    static let rowInnerGap: CGFloat = 8
    static let nameSize: CGFloat = 13.5
    static let iconBox: CGFloat = 20
    static let glyph: CGFloat = 16
    static let linesSize: CGFloat = 11.5
    static let linesGap: CGFloat = 6
    /// Ours: the step of a workspace that sets up or failed, as the old list has it (`Theme.List.detailSize`), on a
    /// second line under the name: the row 16 higher.
    static let detailSize: CGFloat = 12
    static let detailHeight: CGFloat = 46
    static let detailTop: CGFloat = 1

    // MARK: The project's icon (139-151)

    /// The agent's mark on the icon's corner: `-bottom-[3px] -right-[4px]`, on a disc of the panel's color with
    /// `p-[2px]` around it; a dot `size-[7px]`, the arc at work `size-[10px]` with a line of 1.5, its track the
    /// soft text at 30 percent, its head the text, one turn in 1.4 s (`Working`, 121).
    static let markBelow: CGFloat = 3
    static let markRight: CGFloat = 4
    static let markPad: CGFloat = 2
    static let dot: CGFloat = 7
    static let arc: CGFloat = 10
    static let arcLine: CGFloat = 1.5
    static let arcTrackAlpha: CGFloat = 0.3
    static let arcTurn: CFTimeInterval = 1.4

    // MARK: The footer (306-322)

    /// `px-2 pb-2`; the button `h-10 gap-2 px-2`; the initial `size-[22px] rounded-[6px] text-[11.5px]
    /// font-semibold`; the name 13.5 medium; "21% used" 12.
    static let footerHeight: CGFloat = 40
    static let initialSide: CGFloat = 22
    static let initialRadius: CGFloat = 6
    static let initialSize: CGFloat = 11.5
    static let usageSize: CGFloat = 12

    // MARK: The hover (67-73, 207-262)

    /// The one background that slides from row to row: a `div` `rounded-lg`, so 8 in every theme.
    static let slabRadius: CGFloat = 8
    /// The name shrinks toward its end (95 percent while pressed), in 150 ms; the icon grows (96 percent while
    /// pressed), in 200 ms; both `ease-out`.
    static let shrink: CGFloat = 0.97
    static let shrinkPressed: CGFloat = 0.95
    static let grow: CGFloat = 1.04
    static let growPressed: CGFloat = 0.96
    static let shrinkTime: CFTimeInterval = 0.15
    static let growTime: CFTimeInterval = 0.2
    /// The background slides as a spring with no bounce in 0.25 s, and fades in or out in 0.15 s on
    /// `[0.2, 0, 0, 1]`.
    static let slideTime: CFTimeInterval = 0.25
    static let fadeTime: CFTimeInterval = 0.15
}
