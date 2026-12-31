import AppKit

// Part 22, card A2205 (CONTRACTS-22.md 5). The classic sidebar follows the web measurements below
// (`testing-ui/app/variants/v11-sidebar.tsx`; the number after a value is its line there). "Ours" marks a length
// the web does not draw. Corners of buttons are the theme's (`ShapeSpec.buttonRadius`), as the web's
// `--theme-button-radius` rounds every button; colors are the theme's (`SidebarColors`).

enum SidebarMetrics {
    // MARK: Project icons

    /// Notion's colors of a page icon (grey, brown, orange, yellow, green, blue, purple, pink, red): Notion's own,
    /// the same in every theme, as the contract keeps Notion's tones.
    static let namedColors: [(name: String, hex: UInt32)] = [
        ("Grey", 0x9B9B9B), ("Brown", 0xBA856F), ("Orange", 0xE99A5C), ("Yellow", 0xCA9849), ("Green", 0x64B886),
        ("Blue", 0x5E9BDD), ("Purple", 0xA57BD9), ("Pink", 0xD46A9F), ("Red", 0xE0675F),
    ]
    static let iconColors = namedColors.map(\.hex)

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

    /// The workspace drag and drop zone in v11-sidebar.tsx.
    /// The line above or below the destination group (v11-sidebar.tsx).
    static let insertionLine: CGFloat = 2
    static let draggedAlpha: CGFloat = 0.4
    static let dropFill: CGFloat = 0.09
    static let dropRing: CGFloat = 0.5

    /// A group's heading (256): `h-[26px] gap-1.5 px-2 text-[12px] font-medium`, its chevron 13 with a line of 2.
    static var headingHeight: CGFloat { Quiet.on ? 30 : 26 }
    static let headingPaddingX: CGFloat = 8
    static let headingGap: CGFloat = 6
    static var headingSize: CGFloat { Quiet.on ? 13 : 12 }
    static let chevron: CGFloat = 13

    /// A row (275): `mt-px space-y-px`, `h-[30px] gap-2 px-2`; the icon's box `size-5` with its glyph 16; the name
    /// `text-[13.5px] font-medium`; the lines `text-[11.5px]`, `ml-1.5` between added and removed.
    static var rowGap: CGFloat { Quiet.on ? 2 : 1 }
    static var rowHeight: CGFloat { Quiet.on ? 36 : 30 }
    static let rowPaddingX: CGFloat = 8
    static var rowInnerGap: CGFloat { Quiet.on ? 10 : 8 }
    static var workspaceInset: CGFloat { rowPaddingX + (Quiet.on ? 10 : 0) }
    static var nameSize: CGFloat { Quiet.on ? 14.5 : 13.5 }
    static let iconBox: CGFloat = 20
    static var glyph: CGFloat { Quiet.on ? 17 : 16 }
    static let linesSize: CGFloat = 11.5
    /// Ours: the step of a workspace that sets up or failed, as the old list has it (`Theme.List.detailSize`), on a
    /// second line under the name: the row 16 higher.
    static let detailSize: CGFloat = 12
    static var detailHeight: CGFloat { Quiet.on ? 54 : 46 }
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
}
