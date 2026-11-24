import AppKit
import PitwallKit

// Card A1301. Every value of the `.env` view, from the web's testing-ui/app/variants/v11-env.tsx (its `p` 12 to
// 22, its `css` 70 to 83 and its classes) and the switch of the file's head (v11-graphite-dock.tsx 836 to 840).
// Every color is drawn from the theme in front (`Theme`), as card A953's check asks; only the families' dots keep
// the web's fixed colors, which `EnvFile` holds as data.

enum EnvLook {
    // MARK: Colors (`p`)

    static var text: NSColor { Theme.Color.text }
    static var soft: NSColor { Theme.Color.soft }
    /// The web's `mute` (#908F89) and `faint` (#63625E).
    static var mute: NSColor { Theme.List.mute }
    static var faint: NSColor { Theme.List.faint }
    /// The web's `tint`: a row under the pointer, the ground of the filter, the switches and the draft.
    static var tint: NSColor { Theme.Color.hoverWash }
    /// The web's `press`: a button under the pointer, the segment that is on, "Add".
    static var press: NSColor { Theme.Color.hover }
    static var line: NSColor { Theme.Color.line }
    /// The ground of the file's tab (`var(--surface)` of a work panel): the sticky bar and the draft's fields.
    static var surface: NSColor { Theme.Color.bg }
    /// The web's one warm color, apricot: the count of missing keys, a warm tag, a problem of the draft. The app's
    /// apricot is the chat's (`Theme.Chat.approvalWarm`), as every other port of the web's apricot.
    static var apricot: NSColor { Theme.Chat.approvalWarm }
    /// A warm tag's ground: apricot at 12 percent.
    static var warmWash: NSColor { apricot.withAlphaComponent(0.12) }
    /// A draft field with the keyboard: `--focus`, the text at 60 percent.
    static var focus: NSColor { Theme.Color.text.withAlphaComponent(0.6) }
    /// A line just added or opened lights up (`--flash-color`, the text at 16 percent), then fades out in `flashTime`.
    static var flash: NSColor { Theme.Color.text.withAlphaComponent(0.16) }
    static let flashTime: TimeInterval = 1.2
    /// The shadow of the segment that is on: `0 1px 2px rgba(0,0,0,0.22)`, a shadow's black, in the style's color type.
    static var segmentShadow: NSColor { RGB(red: 0, green: 0, blue: 0).color(0.22) }

    /// The dot of a family: the web's fixed color of the family (data of `EnvFile`, the same in every theme, as in
    /// the web), or the theme's `soft` or `faint`.
    static func color(_ color: EnvColor) -> NSColor {
        switch color {
        case .hex(let hex): RGB(red: UInt8(hex >> 16 & 0xFF), green: UInt8(hex >> 8 & 0xFF), blue: UInt8(hex & 0xFF)).color()
        case .soft: soft
        case .faint: faint
        }
    }

    // MARK: Fonts

    /// The code font of the keys, the values and the draft (`--code-font`, 12.5).
    static let codeSize: CGFloat = 12.5
    static var code: NSFont { Theme.Font.mono(codeSize) }
    /// A field of the form: the key and the value in the code font, the heading in the interface's (12.5).
    static func codeFieldFont(ui: Bool) -> NSFont { ui ? Theme.Font.ui(codeSize) : code }
    /// The bar, its summary, its filter (12.5).
    static let barTextSize: CGFloat = 12.5
    /// A note under a key, "N chars", "· in .env.example", a tag (11.5).
    static let smallSize: CGFloat = 11.5
    /// A line number (`text-[11.5px]`, the code font).
    static var number: NSFont { Theme.Font.mono(smallSize) }
    /// A segment, a group's family and count, the draft's words (12).
    static let segmentSize: CGFloat = 12
    /// A group's name (`text-[13px] font-medium`).
    static let groupSize: CGFloat = 13
    /// The rows' own font, whose "0" is the `ch` of the key column.
    static let rowSize: CGFloat = 13

    // MARK: The bar (`h-10 gap-3 pl-5 pr-2.5`, 168 to 195)

    static let barHeight: CGFloat = 40
    static let barGap: CGFloat = 12
    static let barLeft: CGFloat = 20
    static let barRight: CGFloat = 10
    /// The filter: `h-[26px] w-[168px] rounded-[8px] px-2.5 gap-2`, its glyph 13 (stroke 1.6).
    static let filterWidth: CGFloat = 168
    static let filterHeight: CGFloat = 26
    static let filterRadius: CGFloat = 8
    static let filterPaddingX: CGFloat = 10
    static let filterGap: CGFloat = 8
    static let filterIcon: CGFloat = 13
    /// From the switch "Organized | Raw" to "Save" or the close button of the path line.
    static let switchGap: CGFloat = 8
    /// The "+" of the bar: 26 square.
    static let barAdd: CGFloat = 26

    // MARK: The switches (`Segmented`, 45 to 66)

    static let segmentPadding: CGFloat = 2
    static let segmentRadius: CGFloat = 8
    static let segmentHeight: CGFloat = 22
    static let segmentInnerRadius: CGFloat = 6
    static let segmentPaddingX: CGFloat = 10

    // MARK: The list (`px-2 pb-28 pt-1`, 196)

    static let listInset: CGFloat = 8
    static let listTop: CGFloat = 4
    static let listBottom: CGFloat = 112
    /// A group: `pt-4`, its head `h-7 gap-2.5 pl-[19px] pr-[10px]` with a dot of 7 (285 to 300).
    static let groupTop: CGFloat = 16
    static let groupHeight: CGFloat = 28
    static let groupGap: CGFloat = 10
    static let groupLeft: CGFloat = 19
    static let groupRight: CGFloat = 10
    static let groupDot: CGFloat = 7
    /// The "+" of a group, and the room it keeps when there is none: 22.
    static let groupAdd: CGFloat = 22

    // MARK: A row (`.env-row`, 71 to 82, and `Row`, 404 to 514)

    /// The columns: the number 44, the key at most `keyShare` of the row, the value, the tags, the button 28; 16
    /// apart. The key column is as wide as the longest key plus one, in `ch`, between `keyMinChars` and
    /// `keyMaxChars`.
    static let numberColumn: CGFloat = 44
    static let keyShare: CGFloat = 0.36
    static let keyMinChars = 12
    static let keyMaxChars = 38
    static let buttonColumn: CGFloat = 28
    static let columnGap: CGFloat = 16
    static let rowMinHeight: CGFloat = 32
    static let rowPaddingY: CGFloat = 3
    static let rowPaddingRight: CGFloat = 8
    static let rowRadius: CGFloat = 8
    /// The key's line and the note's (`leading-4`).
    static let keyLineHeight: CGFloat = 19
    static let noteLineHeight: CGFloat = 16
    /// The number: `h-6 rounded-md px-1.5`.
    static let numberHeight: CGFloat = 24
    static let numberPaddingX: CGFloat = 6
    static let buttonRadius: CGFloat = 6
    /// The masked value's count, `ml-2`.
    static let countGap: CGFloat = 8
    /// The end of a value fades out over 28 (`fadeRight`).
    static let fade: CGFloat = 28
    /// A value that is off (commented out, replaced) at 55 percent.
    static let offOpacity: CGFloat = 0.55
    /// A tag: `rounded-[6px] px-1.5 py-[1px]`, 6 apart.
    static let tagPaddingX: CGFloat = 6
    static let tagHeight: CGFloat = 19
    static let tagRadius: CGFloat = 6
    static let tagGap: CGFloat = 6
    /// Copy and Set: 24 square, the glyph 13.
    static let rowButton: CGFloat = 24
    static let rowIcon: CGFloat = 13
    /// "Copied" shows for this long.
    static let copiedTime: TimeInterval = 1.2

    // MARK: The draft (`DraftRow`, 329 to 402)

    static let draftRadius: CGFloat = 10
    static let draftPaddingY: CGFloat = 4
    static let draftTop: CGFloat = 16
    static let fieldHeight: CGFloat = 26
    static let fieldRadius: CGFloat = 6
    static let fieldPaddingX: CGFloat = 8
    static let draftDot: CGFloat = 6
    static let draftWordsGap: CGFloat = 6
    static let addHeight: CGFloat = 26
    static let addPaddingX: CGFloat = 10
    static let addOffOpacity: CGFloat = 0.4
    static let cancelSize: CGFloat = 24

    // MARK: Glyph strokes (Lucide's `strokeWidth`)

    static let plusStroke: CGFloat = 1.7
    static let searchStroke: CGFloat = 1.6
    static let copyStroke: CGFloat = 1.6
    static let checkStroke: CGFloat = 1.8
    static let plusIcon: CGFloat = 14

    // MARK: The empty list (`px-3 pt-6`)

    static let quietPaddingX: CGFloat = 12
    static let quietTop: CGFloat = 24

    /// The `ch` of the key column: the width of "0" in the rows' font.
    @MainActor static var ch: CGFloat {
        ("0" as NSString).size(withAttributes: [.font: Theme.Font.ui(rowSize)]).width
    }
}
