import AppKit
import PitwallKit

/// The look of design 15, "Focus", as numbers. The source is
/// `design/explorer/app/test/ide/variants/v15-focus-peek.tsx`, and
/// `design/reference/SHEET.md` shows the same values with the line of the
/// source for each. A view never writes a color, a size or a font of its
/// own: it takes it from here.
public enum Theme {
    /// Card A907. The theme of the dock window, set by the window from its
    /// `StyleModel`: while it is set, `Color` gives the colors of these
    /// tokens (`Palette.init(_:)`). `nil`, the default: `Color` gives design
    /// 15's colors, as before.
    @MainActor public static var style: StyleTokens? {
        didSet {
            guard style != oldValue else { return }
            palette = style.map(Palette.init) ?? .design15
        }
    }

    /// The colors that `Color` gives, made once for each style: a read
    /// makes no color. Written only on the main actor, by `style`.
    nonisolated(unsafe) private static var palette = Palette.design15

    /// Every color of `Color`, for one style.
    struct Palette: Sendable {
        let bg, surface, raised, hover, line, lineStrong, hoverWash: NSColor
        let text, body, soft, mute, faint: NSColor
        let add, del, amber, orange, blue: NSColor
        /// Card A909. The six colors of `Theme.Chat` that follow the theme.
        let codeBackground, linkUnderline, toolHeadHover, keyCapBackground: NSColor
        let composerFocusBorder, composerPlaceholder: NSColor

        /// Design 15's colors: `Color` with no style.
        static let design15 = Palette(
            bg: NSColor(srgbHex: 0x000000),
            surface: NSColor(srgbHex: 0x0b0b0c),
            raised: NSColor(srgbHex: 0x131314),
            hover: NSColor(srgbHex: 0x19191b),
            line: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.08),
            lineStrong: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14),
            hoverWash: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.06),
            text: NSColor(srgbHex: 0xf4f4f5),
            body: NSColor(srgbHex: 0xd0d0d4),
            soft: NSColor(srgbHex: 0xa0a0a6),
            mute: NSColor(srgbHex: 0x6c6c73),
            faint: NSColor(srgbHex: 0x3f3f45),
            add: NSColor(srgbHex: 0x74d39a),
            del: NSColor(srgbHex: 0xf0766b),
            amber: NSColor(srgbHex: 0xf0b545),
            orange: NSColor(srgbHex: 0xf5894d),
            blue: NSColor(srgbHex: 0x6ea8ff),
            codeBackground: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.09),
            linkUnderline: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.35),
            toolHeadHover: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.05),
            keyCapBackground: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.04),
            composerFocusBorder: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.25),
            composerPlaceholder: NSColor(srgbHex: 0x55555b))
    }

    /// The colors of the chat and the shell. With no `style`, design 15's.
    public enum Color {
        /// The window: pure black in design 15, the work color in a theme.
        public static var bg: NSColor { palette.bg }
        /// Drawers, cards, the peek window.
        public static var surface: NSColor { palette.surface }
        /// Menus, the selected pill, small buttons.
        public static var raised: NSColor { palette.raised }
        /// A selected or pressed row.
        public static var hover: NSColor { palette.hover }
        /// Thin lines: white at 8 percent.
        public static var line: NSColor { palette.line }
        /// Borders of floating panels: white at 14 percent.
        public static var lineStrong: NSColor { palette.lineStrong }
        /// The pointer is over a row or a button: white at 6 percent.
        public static var hoverWash: NSColor { palette.hoverWash }
        public static var text: NSColor { palette.text }
        public static var body: NSColor { palette.body }
        public static var soft: NSColor { palette.soft }
        public static var mute: NSColor { palette.mute }
        public static var faint: NSColor { palette.faint }
        public static var add: NSColor { palette.add }
        public static var del: NSColor { palette.del }
        public static var amber: NSColor { palette.amber }
        public static var orange: NSColor { palette.orange }
        public static var blue: NSColor { palette.blue }
    }

    /// Lengths in points.
    public enum Metric {
        /// The window is never narrower or lower than this.
        public static let windowMinWidth: CGFloat = 1180
        public static let windowMinHeight: CGFloat = 640
        /// The size of the reference screenshots.
        public static let referenceSize = NSSize(width: 1512, height: 945)

        public static let headerHeight: CGFloat = 48
        public static let headerPadding: CGFloat = 16
        /// The left edge of the title: after the three window buttons.
        public static let headerTitleLeft: CGFloat = 84
        public static let headerTitleSize: CGFloat = 13
        public static let headerMetaSize: CGFloat = 12

        public static let railWidth: CGFloat = 44
        public static let railRowHeight: CGFloat = 28
        public static let railTopPadding: CGFloat = 8
        public static let railBottomPadding: CGFloat = 12
        /// Space above and below the line between two groups of the rail.
        public static let railGroupGap: CGFloat = 8
        public static let railDot: CGFloat = 8
        /// The white mark at the left of the selected row.
        public static let railMarkWidth: CGFloat = 2
        public static let railMarkHeight: CGFloat = 16
        public static let railButton: CGFloat = 28
        public static let railButtonRadius: CGFloat = 8

        public static let iconBarWidth: CGFloat = 44
        public static let toolButton: CGFloat = 32
        public static let toolButtonRadius: CGFloat = 8
        public static let toolIcon: CGFloat = 17
        public static let toolGap: CGFloat = 4
        public static let iconBarTopPadding: CGFloat = 8
        public static let toolDividerWidth: CGFloat = 20

        public static let drawerWidth: CGFloat = 440
        public static let drawerRadius: CGFloat = 12
        /// The drawer ends this far above the bottom of the window.
        public static let drawerBottomInset: CGFloat = 8
        public static let drawerHeaderHeight: CGFloat = 48
        public static let drawerTitleSize: CGFloat = 15
        public static let drawerTitleLeft: CGFloat = 20
        public static let drawerMetaSize: CGFloat = 12

        /// The row of terminal tabs at the top of the middle pane.
        public static let tabBarHeight: CGFloat = 40
        public static let tabBarPadding: CGFloat = 10
        public static let tabHeight: CGFloat = 28
        public static let tabPaddingX: CGFloat = 10
        public static let tabRadius: CGFloat = 8
        public static let tabGap: CGFloat = 4
        public static let tabDot: CGFloat = 6
        public static let tabInnerGap: CGFloat = 8
        public static let tabTitleSize: CGFloat = 12.5
        public static let tabHostSize: CGFloat = 11.5
        public static let tabAddIcon: CGFloat = 16

        /// The terminal: text size, and the space around the text.
        public static let terminalFontSize: CGFloat = 12
        public static let terminalPaddingX: CGFloat = 16
        public static let terminalPaddingTop: CGFloat = 8
        public static let terminalPaddingBottom: CGFloat = 16
    }

    /// The chat of the middle pane: the list, the blocks of an answer, the
    /// composer, the queue, the attachments and the chat tabs. Lengths are in
    /// points. A text size goes to `Theme.Font.ui` or `Theme.Font.mono`. A
    /// line height is the full height of one line of text: a view sets it as
    /// the minimum and the maximum line height of its paragraph style. The
    /// number after each value is its line in `v15-focus-peek.tsx`. "Ours"
    /// marks a part that design 15 does not draw.
    public enum Chat {
        // MARK: The column

        /// The column of the chat with its side padding. 395.
        public static let columnWidth: CGFloat = 680
        /// Inside the column, at each side. So text is at most 648 wide. 395.
        public static let sidePadding: CGFloat = 16
        /// Above the first row. 395.
        public static let topPadding: CGFloat = 40
        /// Under the last row. 395.
        public static let bottomPadding: CGFloat = 48
        /// `ChatGap.message`: above a message of the owner and above the answer after it. 395.
        public static let gapMessage: CGFloat = 36
        /// `ChatGap.block`: between the blocks of one answer. 414.
        public static let gapBlock: CGFloat = 16
        /// `ChatGap.paragraph`: between the blocks of one text. 306.
        public static let gapParagraph: CGFloat = 12
        /// `ChatGap.listItem`: between the items of one list. 311.
        public static let gapListItem: CGFloat = 8
        /// The list counts as "at the bottom" within this distance. Ours.
        public static let stickDistance: CGFloat = 24
        /// The text of an empty chat: its size, in `mute`, centered. 397.
        public static let emptySize: CGFloat = 16
        /// The text of an empty chat starts this far under the top padding. 397.
        public static let emptyTop: CGFloat = 128

        // MARK: A message of the owner

        /// "You" and the time: size, "You" in `mute`, the time in `faint`. 404.
        public static let userNameSize: CGFloat = 12
        /// The height of the line of "You". 404.
        public static let userNameLineHeight: CGFloat = 18
        /// Between "You" and the time. 404.
        public static let userNameGap: CGFloat = 8
        /// Between the name line and the text. 404.
        public static let userNameBelow: CGFloat = 6
        /// The text of the owner: medium, in `text`. 409.
        public static let userTextSize: CGFloat = 19
        public static let userTextWeight = NSFont.Weight.medium
        /// 19 times 1.5. 409.
        public static let userTextLineHeight: CGFloat = 28.5
        /// Inline code in a message of the owner. 409.
        public static let userCodeSize: CGFloat = 15
        /// "Restore to here": size, in `mute`, `text` under the pointer. Ours.
        public static let restoreSize: CGFloat = 12

        // MARK: A text of the agent

        /// The text of the agent, in `body`. 306.
        public static let textSize: CGFloat = 16
        /// 16 times 1.7. 306.
        public static let textLineHeight: CGFloat = 27.2
        /// Bold text: this weight, in `text`. 309.
        public static let boldWeight = NSFont.Weight.semibold
        /// Inline code: monospaced, in `text`. 307.
        public static let codeSize: CGFloat = 13.5
        /// Behind inline code: white at 9 percent. 307.
        public static var codeBackground: NSColor { palette.codeBackground }
        /// Behind inline code: the radius, and the space around the text. 307.
        public static let codeRadius: CGFloat = 6
        public static let codePaddingX: CGFloat = 6
        public static let codePaddingY: CGFloat = 2
        /// A link is `text` with a line under it: white at 35 percent. 308.
        public static var linkUnderline: NSColor { palette.linkUnderline }
        /// Headings of level 1, 2, and 3 or more: semibold, in `text`. Ours, on the scale of 306.
        public static let heading1Size: CGFloat = 20
        public static let heading2Size: CGFloat = 17
        public static let heading3Size: CGFloat = 16
        public static let headingWeight = NSFont.Weight.semibold
        /// The line height of a heading is its size times this. Ours.
        public static let headingLineHeightFactor: CGFloat = 1.4
        /// The bullet "•" or the number "1." of a list item, in `faint`. 310.
        /// The text of the item starts this far after the mark starts. `parts.tsx` 254.
        public static let listIndent: CGFloat = 20
        /// Each level of a nested list is this much more to the right. Ours.
        public static let listLevelIndent: CGFloat = 20
        /// A quote: a bar of this width in `line` at the left, the text in `soft`. Ours.
        public static let quoteBarWidth: CGFloat = 2
        /// From the left edge of the bar to the text of the quote. Ours.
        public static let quoteIndent: CGFloat = 14
        /// A rule: a line of this height in `line`, with `ruleSpace` above and under it. Ours.
        public static let ruleHeight: CGFloat = 1
        public static let ruleSpace: CGFloat = 8

        // MARK: A code block (ours, in the language of the approval box, 361)

        /// The code: monospaced, in `body`, on `surface`, with a border of 1 in `line`.
        public static let codeBlockSize: CGFloat = 13
        public static let codeBlockLineHeight: CGFloat = 20
        public static let codeBlockRadius: CGFloat = 10
        public static let codeBlockPaddingX: CGFloat = 14
        public static let codeBlockPaddingY: CGFloat = 12
        /// The head line: the language at the left and "Copy" at the right,
        /// both in `mute`, with a line of 1 in `line` under it.
        public static let codeBlockHeadHeight: CGFloat = 28
        public static let codeBlockHeadSize: CGFloat = 11.5

        // MARK: A table (ours)

        /// A cell: this much space at each side of its text, and half of it
        /// above and under. Lines of 1 in `line` between rows and columns and
        /// around the table. The head row is semibold in `text`.
        public static let tableCellPadding: CGFloat = 12
        public static let tableTextSize: CGFloat = 14
        public static let tableLineHeight: CGFloat = 22
        public static let tableRadius: CGFloat = 10

        // MARK: The end of a turn, a notice, "Working"

        /// The line at the end of a turn, in `faint`. 418.
        public static let turnEndSize: CGFloat = 12
        /// The height of that line. 418.
        public static let turnEndLineHeight: CGFloat = 18
        /// Between its parts. 418.
        public static let turnEndGap: CGFloat = 10
        /// A notice, and "Files restored": size and line height. Info is
        /// `mute`, a warning is `amber`, an error is `del`. Ours.
        public static let noticeSize: CGFloat = 13.5
        public static let noticeLineHeight: CGFloat = 20
        /// "Working": the text size, in `mute`. 427.
        public static let workingSize: CGFloat = 14
        /// The height of the row of "Working". 427.
        public static let workingLineHeight: CGFloat = 20
        /// The dot before "Working", in `amber`. It pulses. 428.
        public static let workingDot: CGFloat = 8
        /// Between the dot and "Working". 427.
        public static let workingGap: CGFloat = 10

        // MARK: A group of tool calls

        /// The head of a group and each line of it: text size and line height. 273, 331.
        public static let toolSize: CGFloat = 13.5
        public static let toolLineHeight: CGFloat = 26
        /// The head of a group: its height (26 and 4 above and under). 331.
        public static let toolHeadHeight: CGFloat = 34
        public static let toolHeadRadius: CGFloat = 8
        /// Behind the head while the pointer is over it: white at 5 percent. 331.
        public static var toolHeadHover: NSColor { palette.toolHeadHover }
        /// The chevron of a group. 332.
        public static let toolChevron: CGFloat = 16
        /// Between the chevron and the title, and between the parts of a line. 273, 331.
        public static let toolGap: CGFloat = 10
        /// The check at the right of a group of one call that is done. 336.
        public static let toolCheck: CGFloat = 14
        /// Between the check and its word. 335.
        public static let toolCheckGap: CGFloat = 6
        /// The spinner of a group or a line that runs. Ours.
        public static let toolSpinner: CGFloat = 12
        /// The open group: the line of 1 in `line` is this far from the left. 341.
        public static let toolRuleLeft: CGFloat = 7
        /// From that line to the lines of the group. 341.
        public static let toolRuleIndent: CGFloat = 20
        /// Between the head and the first line. 341.
        public static let toolLinesTop: CGFloat = 4
        /// The column of the verb, in `mute`. 274.
        public static let toolVerbWidth: CGFloat = 62
        /// The name of a call: monospaced, in `body`. 278.
        public static let toolNameSize: CGFloat = 12.5
        /// The status at the right of a line: monospaced. 286.
        public static let toolMetaSize: CGFloat = 11.5
        /// The command and the output of a call: monospaced, the command in
        /// `body`, the output in `soft`. Ours.
        public static let outputSize: CGFloat = 12
        public static let outputLineHeight: CGFloat = 18
        /// Above and under the output of a line. Ours.
        public static let outputSpace: CGFloat = 6
        /// An output shows this many lines until "Show all". Ours.
        public static let outputPreviewLines = 12
        /// "Show all <n> lines" and "The output was cut by the host.": size. Ours.
        public static let outputNoteSize: CGFloat = 12

        // MARK: Reasoning

        /// The line of a reasoning: the title in `mute`, then the first line
        /// of the text in `faint`. 317.
        public static let reasoningSize: CGFloat = 13.5
        public static let reasoningLineHeight: CGFloat = 26
        /// The icon before the title, in `mute`. 318.
        public static let reasoningIcon: CGFloat = 16
        /// Between the icon, the title and the first line. 317.
        public static let reasoningGap: CGFloat = 10
        /// The open text, in `mute`: its line height. Ours.
        public static let reasoningTextLineHeight: CGFloat = 21

        // MARK: An approval card

        /// The card: `surface`, a border of 1. 353.
        public static let approvalRadius: CGFloat = 16
        public static let approvalPadding: CGFloat = 20
        /// The border of a card that waits: `orange` at 50 percent. Else `line`. 353.
        public static let approvalWaitingBorder = NSColor(srgbRed: 245 / 255, green: 137 / 255, blue: 77 / 255, alpha: 0.5)
        /// The title line, in `soft`. The name of the machine is medium, in `text`. 354.
        public static let approvalTitleSize: CGFloat = 14
        public static let approvalTitleHeight: CGFloat = 20
        /// The icon before the title, in `orange`. 355.
        public static let approvalIcon: CGFloat = 18
        /// Between the icon, the title and the machine. 354.
        public static let approvalTitleGap: CGFloat = 10
        /// The dot of the machine, and the space between it and the name. 357, 358.
        public static let approvalHostDot: CGFloat = 8
        public static let approvalHostGap: CGFloat = 6
        /// The detail under the title line, in `soft`: one line. Ours.
        public static let approvalDetailTop: CGFloat = 4
        public static let approvalDetailSize: CGFloat = 12.5
        public static let approvalDetailHeight: CGFloat = 18
        /// The box under the title: monospaced, in `text`, on `bg`, with a
        /// line of 1 in `line` inside its edge. "$ " is in `mute`. The body
        /// after the first text (a file, a change) is in `soft`. 361.
        public static let approvalBoxTop: CGFloat = 12
        public static let approvalBoxSize: CGFloat = 13.5
        public static let approvalBoxLineHeight: CGFloat = 20
        public static let approvalBoxRadius: CGFloat = 8
        public static let approvalBoxPaddingX: CGFloat = 14
        public static let approvalBoxPaddingY: CGFloat = 10
        /// The box is at most this many lines high. A longer text scrolls inside it. Ours.
        public static let approvalBoxMaxLines = 8
        /// A note under the box: its text size, the height of one note, and
        /// the space between the box and the first note. Ours.
        public static let approvalNoteSize: CGFloat = 12
        public static let approvalNoteHeight: CGFloat = 18
        public static let approvalNoteTop: CGFloat = 6
        /// The opacity of "Allow" while it is off. Ours.
        public static let approvalOffOpacity: CGFloat = 0.4
        /// Between the box and the buttons. 366.
        public static let approvalButtonsTop: CGFloat = 16
        /// "Allow" and "Deny": a pill of this height. 367.
        public static let approvalButtonHeight: CGFloat = 36
        public static let approvalButtonSize: CGFloat = 14
        /// Between the two buttons. 366.
        public static let approvalButtonGap: CGFloat = 8
        /// "Allow": `text` behind, the word semibold in `bg`. 367.
        public static let approvalAllowPaddingX: CGFloat = 20
        public static let approvalAllowWeight = NSFont.Weight.semibold
        /// "Deny": nothing behind, the word medium in `soft`. 373.
        public static let approvalDenyPaddingX: CGFloat = 16
        public static let approvalDenyWeight = NSFont.Weight.medium
        /// The hint at the right of the buttons, in `mute`. 376.
        public static let hintSize: CGFloat = 12
        /// Between the parts of the hint. 376.
        public static let hintGap: CGFloat = 6
        /// A key cap: medium, in `soft`, a border of 1 in `line`. 125.
        public static let keyCapSize: CGFloat = 10.5
        public static let keyCapRadius: CGFloat = 5
        public static let keyCapPaddingX: CGFloat = 6
        public static let keyCapPaddingY: CGFloat = 1
        /// Behind a key cap: white at 4 percent. 125.
        public static var keyCapBackground: NSColor { palette.keyCapBackground }

        // MARK: The composer

        /// The box is at most this wide, centered. 443.
        public static let composerMaxWidth: CGFloat = 712
        /// At each side of the box when the pane is narrow. 442.
        public static let composerSidePadding: CGFloat = 16
        /// Under the box. 442.
        public static let composerBottomPadding: CGFloat = 24
        /// The box: `surface`, a border of 1 in `lineStrong`. 443.
        public static let composerRadius: CGFloat = 20
        /// The border while the text has the keyboard: white at 25 percent. 443.
        public static var composerFocusBorder: NSColor { palette.composerFocusBorder }
        /// The text, in `text`. 455.
        public static let composerTextSize: CGFloat = 16
        /// 16 times 1.5. 455.
        public static let composerLineHeight: CGFloat = 24
        /// At each side of the text, and above it. 455.
        public static let composerPaddingX: CGFloat = 20
        public static let composerPaddingTop: CGFloat = 16
        /// The text is at least this many lines high. 453.
        public static let composerMinLines = 2
        /// The text grows to this many lines, then it scrolls. Ours.
        public static let composerMaxLines = 10
        /// The placeholder. 455.
        public static var composerPlaceholder: NSColor { palette.composerPlaceholder }
        /// The row of controls under the text: its height (the send button),
        /// the space above it, under it and at its sides, and between two controls. 458.
        public static let controlRowHeight: CGFloat = 32
        public static let controlRowTop: CGFloat = 4
        public static let controlRowBottom: CGFloat = 12
        public static let controlRowPaddingX: CGFloat = 12
        public static let controlGap: CGFloat = 4
        /// The text of the controls. The model is medium in `text`, the effort is `soft`. 458, 459, 463.
        public static let controlSize: CGFloat = 13
        /// A pill of the row: the model, the effort. 459.
        public static let pillHeight: CGFloat = 28
        public static let pillPaddingX: CGFloat = 10
        /// The small arrow of a pill, in `mute`, and the space before it. 459, 461.
        public static let pillChevron: CGFloat = 14
        public static let pillGap: CGFloat = 6
        /// The model pill is at most this wide, its name cut with "…": the
        /// name of a model of an ACP agent can be long
        /// ("OpenCode/DeepSeek V4.1 Flash Free"). Card A42.
        public static let modelPillMaxWidth: CGFloat = 160
        /// The attach button: round, with an icon of 16 in `mute`. 467, 468.
        public static let attachButton: CGFloat = 28
        public static let attachIcon: CGFloat = 16
        /// The dictation button: round, with an icon of 18 in `mute`, 8 after "Runs on". 473, 474.
        public static let micButton: CGFloat = 30
        public static let micIcon: CGFloat = 18
        public static let micLeft: CGFloat = 8
        /// The send button: round. With something to send: `text` behind and
        /// the arrow in `bg`. Else `raised` behind and the arrow in `mute`. 476.
        public static let sendButton: CGFloat = 32
        public static let sendIcon: CGFloat = 16
        /// "Runs on <machine>", in `mute`, with the dot of the machine before it. 470, 471.
        public static let runsOnSize: CGFloat = 12
        public static let runsOnDot: CGFloat = 6
        public static let runsOnGap: CGFloat = 6

        // MARK: The queue above the composer (ours)

        /// A prompt that waits: `surface`, a border of 1 in `line`.
        public static let queueRowHeight: CGFloat = 32
        public static let queueRowRadius: CGFloat = 10
        public static let queueRowPaddingX: CGFloat = 12
        /// Between the parts of a row.
        public static let queueRowInnerGap: CGFloat = 8
        /// "Queued" or "Sending", in `mute`.
        public static let queueLabelSize: CGFloat = 12
        /// The text of the prompt, in `body`, on one line.
        public static let queueTextSize: CGFloat = 13
        /// The "x" that cancels, in `mute`.
        public static let queueCancelIcon: CGFloat = 14
        /// Between two rows.
        public static let queueGap: CGFloat = 6
        /// Between the last row and the box.
        public static let queueBottom: CGFloat = 8

        // MARK: An attachment (ours)

        /// A chip: `raised`, with an icon in `soft`, the name in `body`, the
        /// size in `mute` and an "x" in `mute`.
        public static let chipHeight: CGFloat = 28
        public static let chipRadius: CGFloat = 8
        public static let chipPaddingX: CGFloat = 8
        public static let chipIcon: CGFloat = 13
        public static let chipNameSize: CGFloat = 12.5
        public static let chipMetaSize: CGFloat = 11.5
        /// The name of a chip is at most this wide, then it is cut with "…".
        public static let chipNameMaxWidth: CGFloat = 180
        /// Between the parts of a chip, and between two chips.
        public static let chipInnerGap: CGFloat = 6
        public static let chipGap: CGFloat = 6
        /// Between the chips and the text under or above them.
        public static let chipsSpace: CGFloat = 8

        // MARK: The chat tabs of the header

        /// A tab: a pill. Selected: `raised` behind, the title in `text`.
        /// Not selected: nothing behind, the title in `mute`. 969, 970.
        public static let tabHeight: CGFloat = 32
        public static let tabRadius: CGFloat = 16
        public static let tabPaddingX: CGFloat = 14
        public static let tabTitleSize: CGFloat = 13
        /// A longer title is cut with "…". 972.
        public static let tabTitleMaxWidth: CGFloat = 160
        /// The state dot after the title, and the space before it. 969, 973.
        public static let tabDot: CGFloat = 6
        public static let tabInnerGap: CGFloat = 8
        /// Between two tabs, and between the last tab and "+". 961.
        public static let tabGap: CGFloat = 4
        /// "+": round, with an icon of 16 in `mute`. 977, 978.
        public static let tabAddButton: CGFloat = 28
        public static let tabAddIcon: CGFloat = 16

        // MARK: Part 5 (ours): the agent of a chat, cards A37 to A41

        /// The arrow after "+" that opens the agent menu: this wide, as
        /// high as "+", a `chevron.down` of 10 in `mute`, corners of 8
        /// under the wash of the pointer. Card A37.
        public static let tabAgentArrowWidth: CGFloat = 16
        public static let tabAgentArrowIcon: CGFloat = 10
        public static let tabAgentArrowRadius: CGFloat = 8
        /// The note under a line of the agent menu: 12. Card A37.
        public static let agentNoteSize: CGFloat = 12
        /// The agent chip of the composer: a pill of `pillHeight` on
        /// `raised` with corners of 8, its name at most 140 wide. Card A37.
        public static let agentChipRadius: CGFloat = 8
        public static let agentChipMaxWidth: CGFloat = 140
        /// The line "This agent ends its turn after a deny." under the
        /// buttons of an approval card of an ACP agent, this far under
        /// them. Card A38.
        public static let approvalDenyNoteTop: CGFloat = 6
        /// The buttons under a notice of a blocked chat: 8 under its text,
        /// 26 high, corners of 8, 12 at each side of the title, 12.5
        /// medium, 8 apart. Card A41.
        public static let noticeButtonsTop: CGFloat = 8
        public static let noticeButtonHeight: CGFloat = 26
        public static let noticeButtonRadius: CGFloat = 8
        public static let noticeButtonPaddingX: CGFloat = 12
        public static let noticeButtonSize: CGFloat = 12.5
        public static let noticeButtonGap: CGFloat = 8
        /// The line above the login terminal: 32 high, 16 from the left,
        /// 12.5. Card A41.
        public static let loginBarHeight: CGFloat = 32
        public static let loginBarPaddingX: CGFloat = 16
        public static let loginBarSize: CGFloat = 12.5
        /// The menu of the model picker with the list of the engine: its
        /// rows that are views are this wide, and its spinner this big.
        /// Card A39.
        public static let modelMenuWidth: CGFloat = 280
        public static let modelSpinnerSize: CGFloat = 14
    }

    /// The colors and sizes of code: the peek and the editor (cards A25,
    /// A26b, A26c). The colors are `codeTheme` of `v15-focus-peek.tsx`,
    /// lines 77 to 95. The number after each value is its line there.
    public enum Code {
        /// Plain code. 78.
        public static let fg = NSColor(srgbHex: 0xd0d0d4)
        /// A comment. 79.
        public static let comment = NSColor(srgbHex: 0x5c5c63)
        /// A keyword. 80.
        public static let keyword = NSColor(srgbHex: 0x9db4ff)
        /// A string. 81.
        public static let string = NSColor(srgbHex: 0x9ed6b1)
        /// A number. 82.
        public static let number = NSColor(srgbHex: 0xf0c078)
        /// A line number. 87.
        public static let gutter = NSColor(srgbHex: 0x3f3f45)
        /// The number of the line of the cursor. 88.
        public static let gutterActive = NSColor(srgbHex: 0xf4f4f5)
        /// Behind the line of the cursor: white at 4.5 percent. 89.
        public static let activeLine = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.045)
        /// Behind a line that the owner jumped to, for a moment: `blue` at 28 percent. 90.
        public static let flash = NSColor(srgbRed: 110 / 255, green: 168 / 255, blue: 1, alpha: 0.28)
        /// Behind a match of "find": `amber` at 30 percent. Ours.
        public static let findMatch = NSColor(srgbRed: 240 / 255, green: 181 / 255, blue: 69 / 255, alpha: 0.30)
        /// Behind the current match of "find" (the selection while the bar
        /// is open): `amber` at 60 percent, so it stands out from the others. Ours.
        public static let findCurrent = NSColor(srgbRed: 240 / 255, green: 181 / 255, blue: 69 / 255, alpha: 0.60)
        /// Behind selected code: white at 18 percent. Ours.
        public static let selection = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.18)
        /// The code: monospaced, on `bg`. 592.
        public static let size: CGFloat = 13
        /// The full height of one line. 592.
        public static let lineHeight: CGFloat = 22
        /// The column of the line numbers, at the left. 592.
        public static let gutterWidth: CGFloat = 60
        /// Between a line number (right aligned) and the code. `parts.tsx` 133.
        public static let gutterPaddingRight: CGFloat = 20
        /// Above the first line. 592.
        public static let paddingTop: CGFloat = 10
        /// Under the last line. `parts.tsx` 114.
        public static let paddingBottom: CGFloat = 120
        /// At the right of the longest line. `parts.tsx` 138.
        public static let paddingRight: CGFloat = 40
        /// A tab is this many columns wide. Ours.
        public static let tabColumns = 4
        /// The bar of "find" and of "go to line", at the top right of the
        /// code: `raised`, a border of 1 in `lineStrong`. Ours.
        public static let barHeight: CGFloat = 36
        public static let barWidth: CGFloat = 320
        public static let barRadius: CGFloat = 8
        public static let barInset: CGFloat = 8
        public static let barPaddingX: CGFloat = 10
        public static let barGap: CGFloat = 8
        /// The text of the bar, in `text`, and its count, in `mute`. Ours.
        public static let barTextSize: CGFloat = 13
        public static let barMetaSize: CGFloat = 11.5
        /// The line above the code of the editor: why it is read-only, or
        /// that the file changed on disk. `raised`, a line of 1 in `line`
        /// under it, the text 12.5. Ours.
        public static let noticeHeight: CGFloat = 32
        public static let noticeSize: CGFloat = 12.5
        public static let noticePaddingX: CGFloat = 16
        public static let noticeGap: CGFloat = 12
    }

    /// The review views of part 6: the bodies of the Files, Changes and
    /// Checks drawers, the peek, and the parts of the header. Lengths are
    /// in points. The number after each value is its line in
    /// `v15-focus-peek.tsx`. "Ours" marks a part that design 15 does not draw.
    public enum Review {
        // MARK: The body of a drawer

        /// At each side of the rows of a drawer. 830.
        public static let bodyPaddingX: CGFloat = 10
        /// Under the last row of the tree. 830.
        public static let bodyPaddingBottom: CGFloat = 16
        /// The corners of a row, and of every small button of these views. 621.
        public static let rowRadius: CGFloat = 8
        /// A note under or above a list ("The list is cut"), in `mute`. Ours.
        public static let noteSize: CGFloat = 12
        public static let noteHeight: CGFloat = 28
        /// The text of a drawer with nothing to show, in `mute`, centered,
        /// this far under the top of the body. Ours.
        public static let emptySize: CGFloat = 13
        public static let emptyTop: CGFloat = 48

        // MARK: The Files drawer

        /// The filter field at the top of the body: `raised`, corners of
        /// `rowRadius`, the text 13 in `text`, the placeholder in `mute`,
        /// an icon of 14 in `mute` before it. Ours.
        public static let filterHeight: CGFloat = 30
        public static let filterPaddingX: CGFloat = 10
        public static let filterIcon: CGFloat = 14
        public static let filterGap: CGFloat = 8
        public static let filterBottom: CGFloat = 8
        public static let filterTextSize: CGFloat = 13
        /// A row of the tree: 13 with 5 above and under. 621.
        public static let treeRowHeight: CGFloat = 29.5
        public static let treeTextSize: CGFloat = 13
        /// The left padding of a row at depth 0, and what each depth adds. 622.
        public static let treeIndentBase: CGFloat = 8
        public static let treeIndentStep: CGFloat = 14
        /// The right padding of a row. 621.
        public static let treeRowPaddingRight: CGFloat = 10
        /// Between the parts of a row. 621.
        public static let treeGap: CGFloat = 8
        /// The chevron of a folder, in `faint`. A file has an empty place
        /// of the same width. 626, 632.
        public static let treeChevron: CGFloat = 14
        /// The icon of a folder (in `mute`) or of a file (in `soft`). 627, 633.
        public static let treeIcon: CGFloat = 16
        /// The letter of the state at the right end: monospaced. 637.
        public static let treeMarkSize: CGFloat = 10.5
        /// The folder of a row of the filter, after its name, in `mute`. 668.
        public static let treeDirSize: CGFloat = 11.5

        // MARK: The peek

        /// The share of the middle pane that the peek covers. 547.
        public static let peekWidthShare: CGFloat = 0.80
        public static let peekHeightShare: CGFloat = 0.76
        /// The peek: `surface`, a border of 1 in `lineStrong`. 547.
        public static let peekRadius: CGFloat = 16
        /// Behind the peek, over the chat: black at 62 percent. 545.
        public static let peekScrim = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.62)
        /// The head: its height, its left and right padding, and the space
        /// between its parts. A line of 1 in `line` under it. 551.
        public static let peekHeadHeight: CGFloat = 44
        public static let peekHeadPaddingLeft: CGFloat = 12
        public static let peekHeadPaddingRight: CGFloat = 8
        public static let peekHeadGap: CGFloat = 8
        /// The back button: an icon of 16 in `soft`, 6 around it, 30 percent when it is off. 552, 553.
        public static let peekIcon: CGFloat = 16
        public static let peekIconPadding: CGFloat = 6
        public static let peekOffOpacity: CGFloat = 0.3
        /// The path: monospaced, the folder in `mute`, the name in `text`. 556.
        public static let peekPathSize: CGFloat = 12.5
        /// "Open full" and the close button: 12.5 in `soft`, an icon of 14,
        /// 6 between icon and text, 10 at each side, 28 high. 561.
        public static let peekButtonSize: CGFloat = 12.5
        public static let peekButtonIcon: CGFloat = 14
        public static let peekButtonGap: CGFloat = 6
        public static let peekButtonPaddingX: CGFloat = 10
        public static let peekButtonHeight: CGFloat = 28
        /// Between "Open full" and the close button. 560.
        public static let peekButtonsGap: CGFloat = 4
        /// The row of the open files: its height, its side padding. A line
        /// of 1 in `line` under it. 571.
        public static let peekTabsHeight: CGFloat = 36
        public static let peekTabsPaddingX: CGFloat = 8
        /// A tab of that row: monospaced 12, corners of 6, 10 at the left,
        /// 4 at the right, 4 before its "x" of 12, 2 between two tabs.
        /// Selected: `hover` behind, `text`. Else `mute`. 574, 576, 577, 581.
        public static let peekTabSize: CGFloat = 12
        public static let peekTabHeight: CGFloat = 26
        public static let peekTabRadius: CGFloat = 6
        public static let peekTabPaddingLeft: CGFloat = 10
        public static let peekTabPaddingRight: CGFloat = 4
        public static let peekTabInnerGap: CGFloat = 4
        public static let peekTabClose: CGFloat = 12
        public static let peekTabGap: CGFloat = 2
        /// The foot: its height, its side padding, the space between its
        /// parts, its text in `mute`. A line of 1 in `line` above it. 594.
        public static let peekFootHeight: CGFloat = 28
        public static let peekFootPaddingX: CGFloat = 16
        public static let peekFootGap: CGFloat = 16
        public static let peekFootSize: CGFloat = 11
        /// The dot of the machine in the foot, and the space after it. 599.
        public static let peekFootDot: CGFloat = 6
        public static let peekFootDotGap: CGFloat = 6

        // MARK: The Changes drawer

        /// A row of the list of changed files: 13 with 8 above and under,
        /// 10 at each side, 8 between its parts. Selected: `hover` behind. 661.
        public static let changeRowHeight: CGFloat = 35.5
        public static let changeRowPaddingX: CGFloat = 10
        public static let changeGap: CGFloat = 8
        /// The icon of the file, in `soft`. 104.
        public static let changeIcon: CGFloat = 14
        /// The name, in `text`, and the folder after it, in `mute`. 661, 668.
        public static let changeNameSize: CGFloat = 13
        public static let changeDirSize: CGFloat = 11.5
        /// Under the list, above the line over the diff. 659.
        public static let changeListBottom: CGFloat = 10
        /// The list is at most this share of the body. Then it scrolls. Ours.
        public static let changeListMaxShare: CGFloat = 0.4
        /// "+12 -3": monospaced, "+12" in `add`, a space, "-3" in `del`. 133.
        public static let countSize: CGFloat = 11
        /// The diff: monospaced on `bg`, 8 above and under. 677.
        public static let diffSize: CGFloat = 11.5
        public static let diffLineHeight: CGFloat = 20
        public static let diffPaddingY: CGFloat = 8
        /// The head line of a hunk, in `mute`: 16 at each side, 4 above and
        /// under, so a row of 28. 681.
        public static let hunkPaddingX: CGFloat = 16
        public static let hunkRowHeight: CGFloat = 28
        /// The two columns of line numbers (the old side, then the new
        /// side), each this wide, right aligned with 8 at the right, in
        /// `faint`. 696, and CONTRACTS-6.md 4.3 for the two sides.
        public static let diffNumberWidth: CGFloat = 40
        public static let diffNumberPaddingRight: CGFloat = 8
        /// The column of "+", "-" or " ". 699.
        public static let diffSignWidth: CGFloat = 16
        /// At the right of the text of a line. 702.
        public static let diffPaddingRight: CGFloat = 16
        /// Behind an added and a removed line: `add` and `del` at 12
        /// percent (CONTRACTS-6.md 4.3). 692.
        public static let diffAddBackground = NSColor(srgbRed: 116 / 255, green: 211 / 255, blue: 154 / 255, alpha: 0.12)
        public static let diffDelBackground = NSColor(srgbRed: 240 / 255, green: 118 / 255, blue: 107 / 255, alpha: 0.12)
        /// The text of an added and of a removed line. A line of context is `soft`. 693.
        public static let diffAddText = NSColor(srgbHex: 0xc3ecd2)
        public static let diffDelText = NSColor(srgbHex: 0xf6c0ba)

        // MARK: The Checks drawer

        /// A row: 14 with 10 above and under, 10 at each side, 12 between
        /// its parts. 716.
        public static let checkRowHeight: CGFloat = 41
        public static let checkRowPaddingX: CGFloat = 10
        public static let checkGap: CGFloat = 12
        /// The icon of the state. 718.
        public static let checkIcon: CGFloat = 16
        /// The name, in `text` (`mute` when skipped or cancelled). 716, 726.
        public static let checkNameSize: CGFloat = 14
        /// The word of the state at the right: monospaced, in `mute`. 727.
        public static let checkMetaSize: CGFloat = 11.5

        // MARK: The parts of the header (981)

        /// Between two parts at the right of the header. 981.
        public static let headerGap: CGFloat = 12
        /// The text of a part of the header. 981.
        public static let headerSize: CGFloat = 12
        /// A chip or a small button of the header (the PR chip, "Push",
        /// "Rebase", a port link): this high, corners of 6, 8 at each
        /// side, `raised` behind, `hover` under the pointer. Ours.
        public static let chipHeight: CGFloat = 22
        public static let chipRadius: CGFloat = 6
        public static let chipPaddingX: CGFloat = 8
        /// Between a text of the header and the button that belongs to it. Ours.
        public static let chipGap: CGFloat = 8
        /// The text of a chip: monospaced for "#412" and "localhost:3000",
        /// the interface font, medium, for "Push" and "Rebase". Ours.
        public static let chipSize: CGFloat = 11.5

        // MARK: The archived list of the open rail (177 to 262)

        /// The head of a group ("Archived", and its count in `faint` at
        /// the right): 11 medium in `mute`, 8 at each side, 4 under it,
        /// 12 above it. 218, 220.
        public static let groupHeadSize: CGFloat = 11
        public static let groupHeadHeight: CGFloat = 16.5
        public static let groupHeadPaddingX: CGFloat = 8
        public static let groupHeadBottom: CGFloat = 4
        public static let groupTop: CGFloat = 12
        /// A row: 13 in `soft` with 7 above and under, 8 at each side, 10
        /// between its parts. 235.
        public static let railRowHeight: CGFloat = 33.5
        public static let railRowPaddingX: CGFloat = 8
        public static let railRowGap: CGFloat = 10
        public static let railRowSize: CGFloat = 13
        /// The dot of a row. An archived workspace: `faint`. 237.
        public static let railRowDot: CGFloat = 7
        /// The small text at the right of a row: when it was archived, and
        /// its two buttons. Ours, on the scale of 243.
        public static let railRowMetaSize: CGFloat = 11
        /// The count beside the button of the rail: at least 14 wide and
        /// 14 high, round, 4 at each side, 9 semibold in `bg` on `blue`. 1018.
        public static let countBadge: CGFloat = 14
        public static let countBadgePaddingX: CGFloat = 4
        public static let countBadgeSize: CGFloat = 9
    }

    /// The sheets of part 6: the pull request, the push with force, the
    /// archive, the delete, the change of account and the usage. They
    /// follow the sheets of part 2 (`OrganizationSettingsSheet`): `surface`
    /// behind, and these values. Ours: design 15 draws no sheet.
    public enum Sheet {
        /// Inside the sheet, at each side, above and under.
        public static let padding: CGFloat = 24
        /// The title of the sheet: 15 semibold in `text`, a line of 20.
        public static let titleSize: CGFloat = 15
        public static let titleHeight: CGFloat = 20
        /// Under the title.
        public static let titleBottom: CGFloat = 16
        /// Body text of the sheet: 13 in `body`, line height 19.
        public static let textSize: CGFloat = 13
        public static let textLineHeight: CGFloat = 19
        /// A label above a field: 13 in `soft`, a line of 16, 4 above the field.
        public static let labelHeight: CGFloat = 16
        public static let labelGap: CGFloat = 4
        /// A field: `raised`, corners of 8, 10 at each side of its text, the text 13 in `text`.
        public static let fieldHeight: CGFloat = 28
        public static let fieldRadius: CGFloat = 8
        public static let fieldPaddingX: CGFloat = 10
        /// Between two parts of the sheet, one under the other.
        public static let gap: CGFloat = 12
        /// A button: `raised`, corners of 8, the title 13 medium in `text`
        /// (`mute` when it is off) with 14 at each side. The main button
        /// has `text` behind and its title in `bg` (off: `raised` and `mute`).
        /// A button that destroys has `del` behind and its title in `bg`.
        public static let buttonHeight: CGFloat = 28
        public static let buttonPaddingX: CGFloat = 14
        public static let buttonRadius: CGFloat = 8
        public static let buttonSize: CGFloat = 13
        /// Between two buttons of the row at the bottom right.
        public static let buttonGap: CGFloat = 8
        /// A row of a list in a sheet: this high, 13.
        public static let rowHeight: CGFloat = 32
        /// A row with a second line under its first (a lost entry of the
        /// archive sheet): this high. The first line is 12.5 monospaced or
        /// 13, the second `metaSize`, 2 between them.
        public static let tallRowHeight: CGFloat = 44
        public static let rowLineGap: CGFloat = 2
        /// The menu at the right of such a row: this wide, `fieldHeight` high.
        public static let rowMenuWidth: CGFloat = 200
        /// A small second text of a row or under a field: 11.5 in `mute`.
        public static let metaSize: CGFloat = 11.5
        /// The line of a problem: 13 in `del`.
        public static let problemSize: CGFloat = 13

        // MARK: Part 5 (ours): the agents sheet and the sheets of a blocked chat

        /// A row of the agents sheet: 10 above and under its lines, lines
        /// of 16, 8 between the name and the kind, the command 12
        /// monospaced, and the line of small buttons 22 high. Card A40.
        public static let agentRowPaddingY: CGFloat = 10
        public static let agentLineHeight: CGFloat = 16
        public static let agentRowGap: CGFloat = 8
        public static let agentRowButtonHeight: CGFloat = 22
        public static let agentCommandSize: CGFloat = 12
        /// The variables of the form of an agent: a box of 4 lines, 6 above
        /// and under them. Card A40.
        public static let agentVariablesLines = 4
        public static let agentVariablesPaddingY: CGFloat = 6
        /// A file in the confirmation of "Start anyway": its path 12.5
        /// monospaced, its text 12 monospaced with lines of 17, 8 above
        /// and under the block. Card A41.
        public static let configPathSize: CGFloat = 12.5
        public static let configTextSize: CGFloat = 12
        public static let configTextLineHeight: CGFloat = 17
        public static let configBlockPaddingY: CGFloat = 8
        /// The question of a restore that needs the owner: 560 wide, so
        /// the three buttons of a damaged checkpoint fit in one row
        /// between the paddings; 220 high. Card A41.
        public static let checkpointCheckSize = NSSize(width: 560, height: 220)
    }

    /// The usage sheet (card A32b). Ours: design 15 draws no usage view.
    public enum Usage {
        /// The size of the sheet.
        public static let size = NSSize(width: 960, height: 640)
        /// The row of the five tabs under the title: a tab is a pill of 28
        /// with 12 at each side, 13, 4 apart. Selected: `raised` behind,
        /// `text`. Else `mute`.
        public static let tabHeight: CGFloat = 28
        public static let tabPaddingX: CGFloat = 12
        public static let tabGap: CGFloat = 4
        public static let tabSize: CGFloat = 13
        /// Under the row of tabs and the row of pickers.
        public static let rowBottom: CGFloat = 12
        /// The text of an axis and of a legend: 11 in `mute`.
        public static let axisSize: CGFloat = 11
        /// The colors of the five token buckets, in the order input,
        /// cache read, cache write, output, reasoning.
        public static let bucketColors: [NSColor] = [Color.blue, Color.faint, Color.mute, Color.add, Color.amber]
        /// The colors of series that are not buckets (accounts, models,
        /// limit windows), used in turn.
        public static let seriesColors: [NSColor] = [Color.blue, Color.add, Color.amber, Color.orange, Color.del, Color.soft]
        /// A cell of the grid of hours and weekdays: `blue` from 0 to 100
        /// percent of opacity on `raised`, corners of 3, 2 apart.
        public static let gridCellRadius: CGFloat = 3
        public static let gridCellGap: CGFloat = 2
        /// A row of the table of turns and of tools: 28 high, 12 monospaced
        /// for numbers, the head 11 medium in `mute`.
        public static let tableRowHeight: CGFloat = 28
        public static let tableSize: CGFloat = 12
        public static let tableHeadSize: CGFloat = 11
    }

    public enum Font {
        /// Text of the interface. Design 15 uses Inter. The app uses the
        /// system font (CONTRACTS.md section 13, item 13).
        public static func ui(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
            NSFont.systemFont(ofSize: size, weight: weight)
        }

        /// Code, paths and terminals. Design 15 uses JetBrains Mono. The app
        /// uses the system monospaced font.
        public static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
            NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        }
    }
}

extension NSColor {
    /// An opaque sRGB color from 0xRRGGBB.
    public convenience init(srgbHex hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255,
            alpha: 1
        )
    }

    /// An opaque sRGB color from "#rrggbb". `nil` for any other text.
    public convenience init?(hexString: String) {
        guard hexString.count == 7, hexString.hasPrefix("#"), let value = UInt32(hexString.dropFirst(), radix: 16) else {
            return nil
        }
        self.init(srgbHex: value)
    }
}

extension Theme.Palette {
    /// Card A907, the one table of the chat's colors in a theme. The chat
    /// sits on the work color. The colors of the diff and of the states
    /// (`add`, `del`, `amber`, `orange`) stay design 15's.
    init(_ tokens: StyleTokens) {
        let design15 = Theme.Palette.design15
        self.init(
            bg: tokens.work.color(),
            surface: tokens.frame.color(),
            raised: tokens.raised.color(),
            hover: tokens.text.color(tokens.pressAlpha),
            line: tokens.lineColor,
            lineStrong: tokens.text.color(0.14),
            hoverWash: tokens.text.color(tokens.tintAlpha),
            text: tokens.text.color(),
            body: RGB.mix(tokens.text, tokens.soft, 0.6).color(),
            soft: tokens.soft.color(),
            mute: tokens.faint.color(),
            faint: RGB.mix(tokens.soft, tokens.window, 0.3).color(),
            add: design15.add,
            del: design15.del,
            amber: design15.amber,
            orange: design15.orange,
            blue: tokens.accent.color(),
            codeBackground: tokens.text.color(0.09),
            linkUnderline: tokens.text.color(0.35),
            toolHeadHover: tokens.text.color(tokens.tintAlpha),
            keyCapBackground: tokens.text.color(0.04),
            composerFocusBorder: tokens.text.color(0.25),
            composerPlaceholder: tokens.faint.color())
    }
}
