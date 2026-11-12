import AppKit

/// The look of design 15, "Focus", as numbers. The source is
/// `design/explorer/app/test/ide/variants/v15-focus-peek.tsx`, and
/// `design/reference/SHEET.md` shows the same values with the line of the
/// source for each. A view never writes a color, a size or a font of its
/// own: it takes it from here.
public enum Theme {
    public enum Color {
        /// The window. Pure black.
        public static let bg = NSColor(srgbHex: 0x000000)
        /// Drawers, cards, the peek window.
        public static let surface = NSColor(srgbHex: 0x0b0b0c)
        /// Menus, the selected pill, small buttons.
        public static let raised = NSColor(srgbHex: 0x131314)
        /// A selected or pressed row.
        public static let hover = NSColor(srgbHex: 0x19191b)
        /// Thin lines: white at 8 percent.
        public static let line = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.08)
        /// Borders of floating panels: white at 14 percent.
        public static let lineStrong = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14)
        /// The pointer is over a row or a button: white at 6 percent.
        public static let hoverWash = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.06)
        public static let text = NSColor(srgbHex: 0xf4f4f5)
        public static let body = NSColor(srgbHex: 0xd0d0d4)
        public static let soft = NSColor(srgbHex: 0xa0a0a6)
        public static let mute = NSColor(srgbHex: 0x6c6c73)
        public static let faint = NSColor(srgbHex: 0x3f3f45)
        public static let add = NSColor(srgbHex: 0x74d39a)
        public static let del = NSColor(srgbHex: 0xf0766b)
        public static let amber = NSColor(srgbHex: 0xf0b545)
        public static let orange = NSColor(srgbHex: 0xf5894d)
        public static let blue = NSColor(srgbHex: 0x6ea8ff)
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
        public static let codeBackground = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.09)
        /// Behind inline code: the radius, and the space around the text. 307.
        public static let codeRadius: CGFloat = 6
        public static let codePaddingX: CGFloat = 6
        public static let codePaddingY: CGFloat = 2
        /// A link is `text` with a line under it: white at 35 percent. 308.
        public static let linkUnderline = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.35)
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
        public static let toolHeadHover = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.05)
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
        public static let keyCapBackground = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.04)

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
        public static let composerFocusBorder = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.25)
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
        public static let composerPlaceholder = NSColor(srgbHex: 0x55555b)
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
