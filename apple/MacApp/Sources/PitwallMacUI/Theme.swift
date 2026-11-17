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
            chat = style == nil ? .design15 : .web
        }
    }

    /// Card A912. The lengths of the chat for one style: design 15's with
    /// no style, the web's (`ChatLook.web`) with one. Written only on the
    /// main actor, by `style`.
    nonisolated(unsafe) private static var chat = ChatLook.design15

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
        /// Card A912. The colors of the web's chat that the views read in
        /// both looks: design 15's value is the one its views use today.
        let agentText, composerBorder, sendOff, toolBox, approvalBoxFill: NSColor
        let approvalWarm, approvalWarmSoft: NSColor
        /// Card A914. The web's `mute` and `faint` for the list of
        /// workspaces (`Theme.List`). Design 15's list never reads them.
        let listMute, listFaint: NSColor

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
            composerPlaceholder: NSColor(srgbHex: 0x55555b),
            agentText: NSColor(srgbHex: 0xd0d0d4),
            composerBorder: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14),
            sendOff: NSColor(srgbHex: 0x131314),
            toolBox: .clear,
            approvalBoxFill: NSColor(srgbHex: 0x000000),
            approvalWarm: NSColor(srgbHex: 0xf5894d),
            approvalWarmSoft: NSColor(srgbHex: 0xa0a0a6),
            listMute: NSColor(srgbHex: 0x6c6c73),
            listFaint: NSColor(srgbHex: 0x3f3f45))
    }

    /// Card A912. `a` at the share `t` over `b`, in sRGB.
    static func mix(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
        guard let a = a.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) else { return a }
        func part(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x * t + y * (1 - t) }
        return NSColor(
            srgbRed: part(a.redComponent, b.redComponent), green: part(a.greenComponent, b.greenComponent),
            blue: part(a.blueComponent, b.blueComponent), alpha: part(a.alphaComponent, b.alphaComponent))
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
        /// Card A916. With a style, the sides stay 16 and not the web's
        /// `px-5`: a test of card A910 holds a narrower terminal of the dock
        /// at 42 columns, which 20 at each side would cut to 41.
        public static let terminalPaddingX: CGFloat = 16
        /// Card A916: with a style, the web's (`Theme.Code.Web.terminalPaddingTop`).
        public static var terminalPaddingTop: CGFloat { chat.isWeb ? Code.Web.terminalPaddingTop : 8 }
        public static let terminalPaddingBottom: CGFloat = 16
    }

    /// The chat of the middle pane: the list, the blocks of an answer, the
    /// composer, the queue, the attachments and the chat tabs. Lengths are in
    /// points. A text size goes to `Theme.Font.ui` or `Theme.Font.mono`. A
    /// line height is the full height of one line of text: a view sets it as
    /// the minimum and the maximum line height of its paragraph style. The
    /// number after each value is its line in `v15-focus-peek.tsx`. "Ours"
    /// marks a part that design 15 does not draw.
    ///
    /// Card A912. A value that is a `var` follows `Theme.style`: with no
    /// style it is design 15's, as written here; with one it is the web's
    /// Graphite Dock chat, in `ChatLook.web` with the web's line for each.
    public enum Chat {
        /// True while the chat wears the web's look: a style is set (the
        /// dock window). A view draws a block of another shape then (the
        /// owner's message in a bubble, the meta line as one sentence).
        public static var webLook: Bool { chat.isWeb }

        // MARK: The column

        /// The column of the chat with its side padding. 395.
        public static var columnWidth: CGFloat { chat.columnWidth }
        /// Inside the column, at each side. So text is at most 648 wide. 395.
        public static var sidePadding: CGFloat { chat.sidePadding }
        /// Above the first row. 395.
        public static var topPadding: CGFloat { chat.topPadding }
        /// Under the last row. 395.
        public static var bottomPadding: CGFloat { chat.bottomPadding }
        /// `ChatGap.message`: above a message of the owner and above the answer after it. 395.
        public static var gapMessage: CGFloat { chat.gapMessage }
        /// `ChatGap.block`: between the blocks of one answer. 414.
        public static var gapBlock: CGFloat { chat.gapBlock }
        /// `ChatGap.paragraph`: between the blocks of one text. 306.
        public static var gapParagraph: CGFloat { chat.gapParagraph }
        /// `ChatGap.listItem`: between the items of one list. 311.
        public static var gapListItem: CGFloat { chat.gapListItem }
        /// The list counts as "at the bottom" within this distance. Ours.
        public static let stickDistance: CGFloat = 24
        /// The text of an empty chat: its size, in `mute`, centered. 397.
        public static var emptySize: CGFloat { chat.emptySize }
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
        public static var userTextSize: CGFloat { chat.userTextSize }
        public static var userTextWeight: NSFont.Weight { chat.userTextWeight }
        /// 19 times 1.5. 409.
        public static var userTextLineHeight: CGFloat { chat.userTextLineHeight }
        /// Inline code in a message of the owner. 409.
        public static var userCodeSize: CGFloat { chat.userCodeSize }
        /// "Restore to here": size, in `mute`, `text` under the pointer. Ours.
        public static let restoreSize: CGFloat = 12

        // MARK: A text of the agent

        /// The text of the agent, in `body`. 306.
        public static var textSize: CGFloat { chat.textSize }
        /// 16 times 1.7. 306.
        public static var textLineHeight: CGFloat { chat.textLineHeight }
        /// Bold text: this weight, in `text`. 309.
        public static var boldWeight: NSFont.Weight { chat.boldWeight }
        /// Inline code: monospaced, in `text`. 307.
        public static var codeSize: CGFloat { chat.codeSize }
        /// Behind inline code: white at 9 percent. 307.
        public static var codeBackground: NSColor { palette.codeBackground }
        /// Behind inline code: the radius, and the space around the text. 307.
        public static var codeRadius: CGFloat { chat.codeRadius }
        public static var codePaddingX: CGFloat { chat.codePaddingX }
        public static var codePaddingY: CGFloat { chat.codePaddingY }
        /// A link is `text` with a line under it: white at 35 percent. 308.
        public static var linkUnderline: NSColor { palette.linkUnderline }
        /// Headings of level 1, 2, and 3 or more: semibold, in `text`. Ours, on the scale of 306.
        public static var heading1Size: CGFloat { chat.heading1Size }
        public static var heading2Size: CGFloat { chat.heading2Size }
        public static var heading3Size: CGFloat { chat.heading3Size }
        public static let headingWeight = NSFont.Weight.semibold
        /// The line height of a heading is its size times this. Ours.
        public static let headingLineHeightFactor: CGFloat = 1.4
        /// The bullet "•" or the number "1." of a list item, in `faint`. 310.
        /// The text of the item starts this far after the mark starts. `parts.tsx` 254.
        public static var listIndent: CGFloat { chat.listIndent }
        /// Each level of a nested list is this much more to the right. Ours.
        public static var listLevelIndent: CGFloat { chat.listLevelIndent }
        /// A quote: a bar of this width in `line` at the left, the text in `soft`. Ours.
        public static let quoteBarWidth: CGFloat = 2
        /// From the left edge of the bar to the text of the quote. Ours.
        public static var quoteIndent: CGFloat { chat.quoteIndent }
        /// A rule: a line of this height in `line`, with `ruleSpace` above and under it. Ours.
        public static let ruleHeight: CGFloat = 1
        public static let ruleSpace: CGFloat = 8

        // MARK: A code block (ours, in the language of the approval box, 361)

        /// The code: monospaced, in `body`, on `surface`, with a border of 1 in `line`.
        public static var codeBlockSize: CGFloat { chat.codeBlockSize }
        public static var codeBlockLineHeight: CGFloat { chat.codeBlockLineHeight }
        public static var codeBlockRadius: CGFloat { chat.codeBlockRadius }
        public static var codeBlockPaddingX: CGFloat { chat.codeBlockPaddingX }
        public static var codeBlockPaddingY: CGFloat { chat.codeBlockPaddingY }
        /// The head line: the language at the left and "Copy" at the right,
        /// both in `mute`, with a line of 1 in `line` under it.
        public static let codeBlockHeadHeight: CGFloat = 28
        public static let codeBlockHeadSize: CGFloat = 11.5

        // MARK: A table (ours)

        /// A cell: this much space at each side of its text, and half of it
        /// above and under. Lines of 1 in `line` between rows and columns and
        /// around the table. The head row is semibold in `text`.
        public static let tableCellPadding: CGFloat = 12
        public static var tableTextSize: CGFloat { chat.tableTextSize }
        public static var tableLineHeight: CGFloat { chat.tableLineHeight }
        public static let tableRadius: CGFloat = 10

        // MARK: The end of a turn, a notice, "Working"

        /// The line at the end of a turn, in `faint`. 418.
        public static var turnEndSize: CGFloat { chat.turnEndSize }
        /// The height of that line. 418.
        public static var turnEndLineHeight: CGFloat { chat.turnEndLineHeight }
        /// Between its parts. 418.
        public static let turnEndGap: CGFloat = 10
        /// A notice, and "Files restored": size and line height. Info is
        /// `mute`, a warning is `amber`, an error is `del`. Ours.
        public static var noticeSize: CGFloat { chat.noticeSize }
        public static let noticeLineHeight: CGFloat = 20
        /// "Working": the text size, in `mute`. 427.
        public static var workingSize: CGFloat { chat.workingSize }
        /// The height of the row of "Working". 427.
        public static let workingLineHeight: CGFloat = 20
        /// The dot before "Working", in `amber`. It pulses. 428.
        public static var workingDot: CGFloat { chat.workingDot }
        /// Between the dot and "Working". 427.
        public static let workingGap: CGFloat = 10

        // MARK: A group of tool calls

        /// The head of a group and each line of it: text size and line height. 273, 331.
        public static var toolSize: CGFloat { chat.toolSize }
        public static var toolLineHeight: CGFloat { chat.toolLineHeight }
        /// The head of a group: its height (26 and 4 above and under). 331.
        public static var toolHeadHeight: CGFloat { chat.toolHeadHeight }
        public static let toolHeadRadius: CGFloat = 8
        /// Behind the head while the pointer is over it: white at 5 percent. 331.
        public static var toolHeadHover: NSColor { palette.toolHeadHover }
        /// The chevron of a group. 332.
        public static var toolChevron: CGFloat { chat.toolChevron }
        /// Between the chevron and the title, and between the parts of a line. 273, 331.
        public static var toolGap: CGFloat { chat.toolGap }
        /// The check at the right of a group of one call that is done. 336.
        public static var toolCheck: CGFloat { chat.toolCheck }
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
        public static var toolVerbWidth: CGFloat { chat.toolVerbWidth }
        /// The name of a call: monospaced, in `body`. 278.
        public static var toolNameSize: CGFloat { chat.toolNameSize }
        /// The status at the right of a line: monospaced. 286.
        public static var toolMetaSize: CGFloat { chat.toolMetaSize }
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
        public static var reasoningSize: CGFloat { chat.reasoningSize }
        public static var reasoningLineHeight: CGFloat { chat.reasoningLineHeight }
        /// The icon before the title, in `mute`. 318.
        public static var reasoningIcon: CGFloat { chat.reasoningIcon }
        /// Between the icon, the title and the first line. 317.
        public static var reasoningGap: CGFloat { chat.reasoningGap }
        /// The open text, in `mute`: its line height. Ours.
        public static var reasoningTextLineHeight: CGFloat { chat.reasoningTextLineHeight }

        // MARK: An approval card

        /// The card: `surface`, a border of 1. 353.
        public static var approvalRadius: CGFloat { chat.approvalRadius }
        public static var approvalPadding: CGFloat { chat.approvalPadding }
        /// The border of a card that waits: `orange` at 50 percent. Else `line`. 353.
        public static let approvalWaitingBorder = NSColor(srgbRed: 245 / 255, green: 137 / 255, blue: 77 / 255, alpha: 0.5)
        /// The title line, in `soft`. The name of the machine is medium, in `text`. 354.
        public static var approvalTitleSize: CGFloat { chat.approvalTitleSize }
        public static let approvalTitleHeight: CGFloat = 20
        /// The icon before the title, in `orange`. 355.
        public static var approvalIcon: CGFloat { chat.approvalIcon }
        /// Between the icon, the title and the machine. 354.
        public static let approvalTitleGap: CGFloat = 10
        /// The dot of the machine, and the space between it and the name. 357, 358.
        public static let approvalHostDot: CGFloat = 8
        public static let approvalHostGap: CGFloat = 6
        /// The detail under the title line, in `soft`: one line. Ours.
        public static let approvalDetailTop: CGFloat = 4
        public static var approvalDetailSize: CGFloat { chat.approvalDetailSize }
        public static var approvalDetailHeight: CGFloat { chat.approvalDetailHeight }
        /// The box under the title: monospaced, in `text`, on `bg`, with a
        /// line of 1 in `line` inside its edge. "$ " is in `mute`. The body
        /// after the first text (a file, a change) is in `soft`. 361.
        public static var approvalBoxTop: CGFloat { chat.approvalBoxTop }
        public static var approvalBoxSize: CGFloat { chat.approvalBoxSize }
        public static let approvalBoxLineHeight: CGFloat = 20
        public static let approvalBoxRadius: CGFloat = 8
        public static var approvalBoxPaddingX: CGFloat { chat.approvalBoxPaddingX }
        public static var approvalBoxPaddingY: CGFloat { chat.approvalBoxPaddingY }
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
        public static var approvalButtonsTop: CGFloat { chat.approvalButtonsTop }
        /// "Allow" and "Deny": a pill of this height. 367.
        public static var approvalButtonHeight: CGFloat { chat.approvalButtonHeight }
        public static var approvalButtonSize: CGFloat { chat.approvalButtonSize }
        /// Between the two buttons. 366.
        public static let approvalButtonGap: CGFloat = 8
        /// "Allow": `text` behind, the word semibold in `bg`. 367.
        public static var approvalAllowPaddingX: CGFloat { chat.approvalAllowPaddingX }
        public static var approvalAllowWeight: NSFont.Weight { chat.approvalAllowWeight }
        /// "Deny": nothing behind, the word medium in `soft`. 373.
        public static var approvalDenyPaddingX: CGFloat { chat.approvalDenyPaddingX }
        public static var approvalDenyWeight: NSFont.Weight { chat.approvalDenyWeight }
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
        public static var composerMaxWidth: CGFloat { chat.composerMaxWidth }
        /// At each side of the box when the pane is narrow. 442.
        public static var composerSidePadding: CGFloat { chat.composerSidePadding }
        /// Under the box. 442.
        public static var composerBottomPadding: CGFloat { chat.composerBottomPadding }
        /// The box: `surface`, a border of 1 in `lineStrong`. 443.
        public static var composerRadius: CGFloat { chat.composerRadius }
        /// The border while the text has the keyboard: white at 25 percent. 443.
        public static var composerFocusBorder: NSColor { palette.composerFocusBorder }
        /// The text, in `text`. 455.
        public static var composerTextSize: CGFloat { chat.composerTextSize }
        /// 16 times 1.5. 455.
        public static var composerLineHeight: CGFloat { chat.composerLineHeight }
        /// At each side of the text, and above it. 455.
        public static var composerPaddingX: CGFloat { chat.composerPaddingX }
        public static var composerPaddingTop: CGFloat { chat.composerPaddingTop }
        /// The text is at least this many lines high. 453.
        public static let composerMinLines = 2
        /// The text grows to this many lines, then it scrolls. Ours.
        public static let composerMaxLines = 10
        /// The placeholder. 455.
        public static var composerPlaceholder: NSColor { palette.composerPlaceholder }
        /// The row of controls under the text: its height (the send button),
        /// the space above it, under it and at its sides, and between two controls. 458.
        public static var controlRowHeight: CGFloat { chat.controlRowHeight }
        public static let controlRowTop: CGFloat = 4
        public static var controlRowBottom: CGFloat { chat.controlRowBottom }
        public static var controlRowPaddingX: CGFloat { chat.controlRowPaddingX }
        public static var controlGap: CGFloat { chat.controlGap }
        /// The text of the controls. The model is medium in `text`, the effort is `soft`. 458, 459, 463.
        public static var controlSize: CGFloat { chat.controlSize }
        /// A pill of the row: the model, the effort. 459.
        public static let pillHeight: CGFloat = 28
        public static var pillPaddingX: CGFloat { chat.pillPaddingX }
        /// The small arrow of a pill, in `mute`, and the space before it. 459, 461.
        public static var pillChevron: CGFloat { chat.pillChevron }
        public static var pillGap: CGFloat { chat.pillGap }
        /// The model pill is at most this wide, its name cut with "…": the
        /// name of a model of an ACP agent can be long
        /// ("OpenCode/DeepSeek V4.1 Flash Free"). Card A42.
        public static let modelPillMaxWidth: CGFloat = 160
        /// The attach button: round, with an icon of 16 in `mute`. 467, 468.
        public static let attachButton: CGFloat = 28
        public static var attachIcon: CGFloat { chat.attachIcon }
        /// The dictation button: round, with an icon of 18 in `mute`, 8 after "Runs on". 473, 474.
        public static var micButton: CGFloat { chat.micButton }
        public static var micIcon: CGFloat { chat.micIcon }
        public static var micLeft: CGFloat { chat.micLeft }
        /// The send button: round. With something to send: `text` behind and
        /// the arrow in `bg`. Else `raised` behind and the arrow in `mute`. 476.
        public static var sendButton: CGFloat { chat.sendButton }
        public static var sendIcon: CGFloat { chat.sendIcon }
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

        // MARK: Card A912: parts that only the web's chat draws

        /// The title of an empty chat above `emptyText`: its size, weight,
        /// tracking (a share of the size) and the space under it.
        public static var emptyTitleSize: CGFloat { chat.emptyTitleSize }
        public static var emptyTitleWeight: NSFont.Weight { chat.emptyTitleWeight }
        public static var emptyTitleTracking: CGFloat { chat.emptyTitleTracking }
        public static var emptyTitleGap: CGFloat { chat.emptyTitleGap }
        /// The owner's message: a bubble on `raised` at the right, at most
        /// this share of the column wide, with these corners and paddings.
        public static var bubbleRadius: CGFloat { chat.bubbleRadius }
        public static var bubblePaddingX: CGFloat { chat.bubblePaddingX }
        public static var bubblePaddingY: CGFloat { chat.bubblePaddingY }
        public static var bubbleMaxShare: CGFloat { chat.bubbleMaxShare }
        /// The time under the bubble, in `mute`, right aligned: its size,
        /// the line it sits in, the space above it and at its right.
        public static var userTimeSize: CGFloat { chat.userTimeSize }
        public static var userTimeLineHeight: CGFloat { chat.userTimeLineHeight }
        public static var userTimeTop: CGFloat { chat.userTimeTop }
        public static var userTimeRight: CGFloat { chat.userTimeRight }
        /// Inline code keeps this much room at each side of its text, so
        /// its background does not touch the words around it.
        public static var codeSideSpace: CGFloat { chat.codeSideSpace }
        /// The weight of a link of the agent's text.
        public static var linkWeight: NSFont.Weight { chat.linkWeight }
        /// The head of a tool group reaches this far out of the column at
        /// its left, so its chevron stands in line with the text.
        public static var toolHeadInset: CGFloat { chat.toolHeadInset }
        /// Between the verb, the name and the status of a tool line.
        public static var toolLineGap: CGFloat { chat.toolLineGap }
        /// The word at the right end of a group's head ("done").
        public static var toolStatusSize: CGFloat { chat.toolStatusSize }
        /// The name of a file in a tool line: the interface font.
        public static var toolPathSize: CGFloat { chat.toolPathSize }
        /// The lines of an open group sit in a box on `toolBox`.
        public static var toolBoxRadius: CGFloat { chat.toolBoxRadius }
        public static var toolBoxPaddingX: CGFloat { chat.toolBoxPaddingX }
        public static var toolBoxPaddingY: CGFloat { chat.toolBoxPaddingY }
        /// An approval card is at most this wide.
        public static var approvalMaxWidth: CGFloat { chat.approvalMaxWidth }
        /// The ring around the dot before the title of a card.
        public static var approvalDotRing: CGFloat { chat.approvalDotRing }
        /// The corners of a button of a card.
        public static var approvalButtonRadius: CGFloat { chat.approvalButtonRadius }
        /// A second button of the style "allow" (the web's "Always allow"):
        /// `hover` behind, the title in `text`.
        public static var approvalSecondaryPaddingX: CGFloat { chat.approvalSecondaryPaddingX }
        /// The weight of the model's name in its picker.
        public static var modelWeight: NSFont.Weight { chat.modelWeight }
        /// A picker: the space at the right of its chevron, and its corners.
        public static var pillPaddingRight: CGFloat { chat.pillPaddingRight }
        public static var pillRadius: CGFloat { chat.pillRadius }
        /// The corners of attach and dictate: round when it is above half
        /// their size.
        public static var iconButtonRadius: CGFloat { chat.iconButtonRadius }
        /// More space before the send button.
        public static var sendLeft: CGFloat { chat.sendLeft }
        /// The menu of a picker, drawn in the window above the box: its
        /// corners, its padding, the space between it and the box, and how
        /// far left of its picker it starts, so their texts line up.
        public static var menuRadius: CGFloat { chat.menuRadius }
        public static var menuPadding: CGFloat { chat.menuPadding }
        public static var menuGap: CGFloat { chat.menuGap }
        public static var menuShift: CGFloat { chat.menuShift }
        /// The width of the model menu and of the other menus.
        public static var modelMenuWebWidth: CGFloat { chat.modelMenuWebWidth }
        public static var menuWidth: CGFloat { chat.menuWidth }
        /// A row of a menu: its height, corners, side padding, the space
        /// between its parts, its text, its note in `mute`, its check.
        public static var menuRowHeight: CGFloat { chat.menuRowHeight }
        public static var menuRowRadius: CGFloat { chat.menuRowRadius }
        public static var menuRowPaddingX: CGFloat { chat.menuRowPaddingX }
        public static var menuRowGap: CGFloat { chat.menuRowGap }
        public static var menuRowSize: CGFloat { chat.menuRowSize }
        public static var menuNoteSize: CGFloat { chat.menuNoteSize }
        public static var menuCheck: CGFloat { chat.menuCheck }
        /// The head of a group of a menu (the agent), in `mute`: its size,
        /// and the space above and under it.
        public static var menuHeadSize: CGFloat { chat.menuHeadSize }
        public static var menuHeadTop: CGFloat { chat.menuHeadTop }
        public static var menuHeadBottom: CGFloat { chat.menuHeadBottom }
        /// Above and under a line between two parts of a menu.
        public static var menuSeparatorSpace: CGFloat { chat.menuSeparatorSpace }
        /// The colors of the web's chat, from the tokens (`Palette`).
        public static var agentText: NSColor { palette.agentText }
        public static var composerBorder: NSColor { palette.composerBorder }
        public static var sendOff: NSColor { palette.sendOff }
        public static var toolBox: NSColor { palette.toolBox }
        public static var approvalBoxFill: NSColor { palette.approvalBoxFill }
        /// The warm color of a waiting approval card, and its quiet words.
        public static var approvalWarm: NSColor { palette.approvalWarm }
        public static var approvalWarmSoft: NSColor { palette.approvalWarmSoft }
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

        /// Card A916. A file's tab and the terminals of the dock, as the web
        /// draws them (`testing-ui/app/variants/v11-graphite-dock.tsx`:
        /// `codeChrome` 95, `FilePanel` 809 to 862, `TerminalPanel` 1169 to
        /// 1219; `CodeView` of `shared/parts.tsx` 156). The editor, its code
        /// and the dock's terminals read these only while `isOn`: design
        /// 15's keep the values above. The code is at the web's "Font size",
        /// 12.5, on a line 1.6 times it, rounded (`v11-settings.ts` 342,
        /// `v11-palette.tsx` 181); the terminal at its size, 12.5 (360).
        /// Tailwind's units: `h-8` is 32, `px-5` 20. The web's `faint` is
        /// `Theme.List.faint`; white is the theme's `text`.
        public enum Web {
            /// True while a style is set (the dock's window lives).
            public static var isOn: Bool { chat.isWeb }

            // MARK: The code (854, parts.tsx 224 to 247)

            public static let size: CGFloat = 12.5
            public static let lineHeight: CGFloat = 20
            /// `gutterWidth={58}`; a number stands `pr-6` from the code.
            public static let gutterWidth: CGFloat = 58
            public static let gutterPaddingRight: CGFloat = 24
            /// `padTop={6}`.
            public static let paddingTop: CGFloat = 6
            /// The numbers in `faint`, the cursor's in `soft`; the cursor's
            /// line on white at 3.5 percent; a jump's flash at 16 percent
            /// (95); a selection at 20 percent (`--selection`, 83).
            public static var gutter: NSColor { palette.listFaint }
            public static var gutterActive: NSColor { palette.soft }
            public static var activeLine: NSColor { palette.text.withAlphaComponent(0.035) }
            public static var flash: NSColor { palette.text.withAlphaComponent(0.16) }
            public static var selection: NSColor { palette.text.withAlphaComponent(0.2) }

            // MARK: The path line (819 to 845)

            /// `h-8 text-[12.5px]`: the folders in `mute`, each "/" `mx-1.5`
            /// in `faint`, the name in `text`. The web's back button has no
            /// action here (the editor keeps no places to go back to), so
            /// the path starts `px-5` from the edge, over the numbers.
            public static let headHeight: CGFloat = 32
            public static let headPaddingX: CGFloat = 20
            public static let pathSize: CGFloat = 12.5
            public static let slashSpace: CGFloat = 6
            /// The close button as the web's `IconButton` (262): `size-7
            /// rounded-lg`, an X of 14 in `mute`, `tint` under the pointer;
            /// 12 from the edge, so its X ends where the path's room ends.
            public static let button: CGFloat = 28
            public static let buttonRadius: CGFloat = 8
            public static let buttonIcon: CGFloat = 14
            public static let buttonRight: CGFloat = 12
            /// "Save", only while there is something to save, as the web's
            /// main button (Allow, 526: `text` behind, the word medium in
            /// the window's ink) at the size of the line: 24 high, corners
            /// of 7, 10 at each side, 12.5; 4 before the close button.
            public static let saveHeight: CGFloat = 24
            public static let saveRadius: CGFloat = 7
            public static let savePaddingX: CGFloat = 10
            public static let saveGap: CGFloat = 4

            // MARK: The foot

            /// As the web's quiet status bar (`statusbar/v02-quiet.tsx`): 28
            /// high, no line above, the words 12 in `mute`, `px-5`, its
            /// parts 16 apart, the machine's dot 6 before the state.
            public static let footHeight: CGFloat = 28
            public static let footSize: CGFloat = 12
            public static let footGap: CGFloat = 16

            // MARK: A terminal (1190)

            /// `text-[length:var(--term-size)]`: 12.5. Its line is 17, not the
            /// web's 20 (`leading-[var(--term-leading)]`): a test of card A910
            /// holds the whole sample of zsh, 11 rows, in the terminals' group
            /// of the first layout, 190 points high, so a row is at most 17.
            public static let terminalSize: CGFloat = 12.5
            public static let terminalLineHeight: CGFloat = 17
            /// `pb-4` and nothing above the text: its top 16 dissolve into
            /// the ground (`fadeTop`, 91). The sides: `Metric.terminalPaddingX`.
            public static let terminalPaddingTop: CGFloat = 0
            public static let terminalFade: CGFloat = 16
        }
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

        /// Card A915. Changes, Files and Checks of the dock, as the web draws
        /// them (`testing-ui/app/variants/v11-graphite-dock.tsx`: `Tree` 863
        /// to 912, `FilesPanel` 913, `ChangesPanel` 925 to 978, `Diff` 979 to
        /// 1061, `Quiet` 1062, `ChecksPanel` 1075 to 1097, `Counts` 305,
        /// `FileGlyph` 317, the field of `SearchPanel` 1113). The drawers read
        /// these only while `isOn`: design 15's drawers keep the values
        /// above. Tailwind's units: `px-2` is 8, `h-8` 32. The web's `press`
        /// and `tint` are `Color.hover` and `Color.hoverWash` in a theme; its
        /// `text` and `soft` are ours; its `mute` and `faint` are `List`'s.
        public enum Web {
            /// True while a style is set (the dock's window lives).
            public static var isOn: Bool { chat.isWeb }

            /// The web's `mute` and `faint` (`p`, 70 and 71), as the list's.
            public static var mute: NSColor { palette.listMute }
            public static var faint: NSColor { palette.listFaint }
            /// The web's green and red (`p`, 68 and 69): every theme has them.
            public static let green = NSColor(srgbHex: 0x7bc58f)
            public static let red = NSColor(srgbHex: 0xe5857b)
            /// Behind an added and a removed line of the diff (1043).
            public static let addWash = NSColor(srgbRed: 123 / 255, green: 197 / 255, blue: 143 / 255, alpha: 0.085)
            public static let delWash = NSColor(srgbRed: 229 / 255, green: 133 / 255, blue: 123 / 255, alpha: 0.09)
            /// The number of an added or removed line: its color at 60 percent (1030).
            public static let toneAlpha: CGFloat = 0.6

            // MARK: A list (Changes 941, Files 916, Checks 1079)

            /// The list `px-2` at each side; a row `rounded-lg px-3 gap-2`.
            public static let listInset: CGFloat = 8
            public static let rowRadius: CGFloat = 8
            public static let rowPaddingX: CGFloat = 12
            public static let rowGap: CGFloat = 8
            /// A row's text, and the smaller text beside it (a folder, a count, a time).
            public static let textSize: CGFloat = 13
            public static let metaSize: CGFloat = 12
            /// `FileGlyph`: Lucide's `file-code`, `braces` (".json") or
            /// `file-text` (".md", ".txt"), 15 with a line of 1.5, in `mute`.
            public static let glyph: CGFloat = 15
            public static let glyphStroke: CGFloat = 1.5
            /// The other icons' line (`stroke`, 85).
            public static let iconStroke: CGFloat = 1.6
            /// A count or a time: the face of the row with figures of one width (`tabular-nums`).
            public static var metaFont: NSFont { NSFont.monospacedDigitSystemFont(ofSize: metaSize, weight: .regular) }

            // MARK: Changes (925 to 978)

            /// A row `h-8`; the list `pb-2.5`, at most this share of the
            /// panel, with a line under it only when it scrolls.
            public static let changeRowHeight: CGFloat = 32
            public static let changeListBottom: CGFloat = 10
            public static let changeListMaxShare: CGFloat = 0.4
            /// "−3" stands `ml-1.5` after "+12" (`Counts`, 308).
            public static let countGap: CGFloat = 6

            // MARK: The diff (979 to 1061)

            /// The code: the editor's size (`editor.size`, 12.5) and its line,
            /// 1.6 times it, rounded (`v11-palette.tsx` 181).
            public static let codeSize: CGFloat = 12.5
            public static let lineHeight: CGFloat = 20
            /// One column of numbers `w-[46px] text-right`, the mark
            /// `w-7 text-center`, the code `pr-12` (1029 to 1036).
            public static let numberWidth: CGFloat = 46
            public static let signWidth: CGFloat = 28
            public static let codeRight: CGFloat = 48
            /// The name of a hunk's place `pl-5` in `mute` (1022). As in the
            /// web's picture (`v11-wide.png`): 6 under it, and 16 above it
            /// when a hunk comes before.
            public static let placeLeft: CGFloat = 20
            public static let placeBelow: CGFloat = 6
            public static let placeAbove: CGFloat = 16
            /// Under the last line (1015).
            public static let diffBottom: CGFloat = 32
            /// The right end of the diff dissolves over this width (1003).
            public static let fade: CGFloat = 40
            /// A note in place of lines: `px-5 pt-2 text-[12.5px]` in `mute` (996).
            public static let noteSize: CGFloat = 12.5
            public static let noteTop: CGFloat = 8

            // MARK: Files (863 to 913)

            /// A row `h-7 pr-3`, `12 + depth × 16` from the left; the tree `pb-4`.
            public static let treeRowHeight: CGFloat = 28
            public static let treeIndentBase: CGFloat = 12
            public static let treeIndentStep: CGFloat = 16
            public static let treeBottom: CGFloat = 16
            /// A folder's chevron, 14 in `mute`, turned down when it is open.
            public static let chevron: CGFloat = 14
            /// A changed file's mark at the right, `size-[5px]` round.
            public static let markDot: CGFloat = 5
            /// The filter, as the search field (1113): `px-3 pb-2`, `h-8
            /// gap-2.5 rounded-[9px] px-3` on `raised`, an icon of 14 in
            /// `mute`, the text 13 in `text`, its placeholder in `mute`.
            public static let filterInset: CGFloat = 12
            public static let filterHeight: CGFloat = 32
            public static let filterRadius: CGFloat = 9
            public static let filterPaddingX: CGFloat = 12
            public static let filterGap: CGFloat = 10
            public static let filterIcon: CGFloat = 14
            public static let filterBottom: CGFloat = 8

            // MARK: Checks (1075 to 1097)

            /// A row `h-8 gap-3 px-3`; the mark in a slot `w-4`: a check or
            /// a cross of 14 with a line of 2, a circle with a minus of 14,
            /// or `Working` (`List.arc`).
            public static let checkRowHeight: CGFloat = 32
            public static let checkGap: CGFloat = 12
            public static let checkSlot: CGFloat = 16
            public static let checkIcon: CGFloat = 14
            public static let checkStroke: CGFloat = 2

            // MARK: Quiet (1062): what a panel says when it has nothing to show

            /// The title 13 in `soft`; under it, `mt-1`, the line 12.5 in
            /// `mute` with a line height of 1.5. Centred, at most this wide,
            /// `px-5` from the sides.
            public static let quietTitleSize: CGFloat = 13
            public static let quietDetailSize: CGFloat = 12.5
            public static let quietDetailLineHeight: CGFloat = 18.75
            public static let quietGap: CGFloat = 4
            public static let quietSide: CGFloat = 20
            public static let quietWidth: CGFloat = 320
            /// The block stands this share of the free room above it, so it
            /// reads as centred.
            public static let quietRise: CGFloat = 0.42
            /// Its button as the web's quiet button ("Always allow", 526):
            /// `h-[30px] rounded-[8px] px-3 text-[13px]` on `press`, `mt-3`.
            public static let buttonHeight: CGFloat = 30
            public static let buttonRadius: CGFloat = 8
            public static let buttonPaddingX: CGFloat = 12
            public static let buttonSize: CGFloat = 13
            public static let buttonTop: CGFloat = 12

            // MARK: Card A916: the title bar's right side (1667 to 1686)

            /// "Create PR" (1682): `h-7 gap-1.5 rounded-lg px-2.5
            /// text-[12.5px]` on `raised`, Lucide's `git-pull-request` of 14
            /// in `soft` before the words in `text`; under the pointer a
            /// step lighter (`hover:bg-white/[0.1]`). "Push" is drawn alike.
            public static let barHeight: CGFloat = 28
            public static let barRadius: CGFloat = 8
            public static let barPaddingX: CGFloat = 10
            public static let barGap: CGFloat = 6
            public static let barGlyph: CGFloat = 14
            public static let barSize: CGFloat = 12.5
            public static var barHover: NSColor { Theme.mix(palette.text, palette.raised, 0.05) }
            /// A pull request that exists is a quiet chip, as the web's
            /// button of the data beside it (1668): `px-2`, nothing behind,
            /// `tint` under the pointer, the glyph in the color of the
            /// state and "PR #412" in `soft`.
            public static let quietPaddingX: CGFloat = 8
            /// Between two buttons of the bar (`gap-1.5`, 1665).
            public static let barSpacing: CGFloat = 6
        }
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

    /// Card A914. The list of workspaces in the web's look: the tab
    /// Workspaces of the dock (`testing-ui/app/variants/v11-graphite-dock.tsx`,
    /// `WorkspacesPanel` 327 to 409, `StateMark` 297, the arc of `Working`
    /// 277). The list reads these only while `webLook` is true: design 15's
    /// list keeps its own numbers. Tailwind's units: `px-2` is 8, `h-7` 28.
    /// The web's `press` and `tint` are `Color.hover` and `Color.hoverWash`
    /// in a theme; its `text` and `soft` are ours.
    public enum List {
        /// True while a style is set (the dock's window lives).
        public static var webLook: Bool { chat.isWeb }

        /// The web's `mute` and `faint` (`p`, 70 and 71). Graphite's are
        /// #908F89 and #63625E: its `soft` at 83 and 52 percent over its
        /// `window`. Each theme gets the same shares of its own.
        public static var mute: NSColor { palette.listMute }
        public static var faint: NSColor { palette.listFaint }

        /// The list `px-2 pb-3` (342); ours: 8 above the first heading.
        public static let inset: CGFloat = 8
        public static let top: CGFloat = 8
        public static let bottom: CGFloat = 12
        /// The groups `mt-4` apart (346).
        public static let groupGap: CGFloat = 16
        /// Ours: the projects of an organization, 6 apart.
        public static let projectGap: CGFloat = 6

        /// A heading (349): `h-7 gap-2 rounded-lg px-3 text-[12.5px]` in
        /// `mute`, `text` under the pointer; its count in `faint`; at its
        /// right a chevron of 14 that shows under the pointer, and always
        /// when the group is folded.
        public static let headingHeight: CGFloat = 28
        public static let headingPaddingX: CGFloat = 12
        public static let headingSize: CGFloat = 12.5
        public static let headingGap: CGFloat = 8
        public static let chevron: CGFloat = 14
        /// Ours: the buttons of a heading (settings, new workspace), design
        /// 15's icons of 12 on 20, 2 apart, left of the chevron. They show
        /// under the pointer.
        public static let headingButton: CGFloat = 20
        public static let headingIcon: CGFloat = 12
        public static let headingButtonGap: CGFloat = 2

        /// A row (368): `mt-0.5 h-8 gap-2 rounded-[10px] px-3`; the mark in
        /// a slot `w-[10px]`; the name `text-[13px] leading-5`, in `text`
        /// and 500 when selected, in `text` when its agent speaks, else
        /// `soft`; it fades out over its last 28 (`fadeRight`, 87).
        public static let rowGap: CGFloat = 2
        public static let rowHeight: CGFloat = 32
        public static let rowRadius: CGFloat = 10
        public static let rowPaddingX: CGFloat = 12
        public static let markSlot: CGFloat = 10
        public static let rowInnerGap: CGFloat = 8
        public static let nameSize: CGFloat = 13
        public static let fade: CGFloat = 28
        /// Ours, for the step of a workspace that is setting up or failed
        /// (the web's older picture has a second line): 12 in `mute`, the
        /// row 48 high.
        public static let detailSize: CGFloat = 12
        public static let detailRowHeight: CGFloat = 48
        /// Ours: "Try again" and "Discard" of a failed row, 22 high,
        /// `rounded-[7px] px-2.5` on `tint`, 12 in `soft`, 4 apart.
        public static let buttonHeight: CGFloat = 22
        public static let buttonRadius: CGFloat = 7
        public static let buttonPaddingX: CGFloat = 10
        public static let buttonSize: CGFloat = 12
        public static let buttonGap: CGFloat = 4

        /// The machine of a row (390): `rounded-[5px] px-1.5 text-[11px]
        /// leading-[18px]` on `tint`, in `soft`.
        public static let chipSize: CGFloat = 11
        public static let chipHeight: CGFloat = 18
        public static let chipPaddingX: CGFloat = 6
        public static let chipRadius: CGFloat = 5

        /// The marks (297, 277): a dot `size-[7px]`, the one that needs the
        /// owner in apricot with a ring of 3 at 16 percent; the arc of an
        /// agent at work `size-[10px]`, a line of 1.5, `soft` at 28 percent
        /// with a head in `soft`, a turn in 1.6 seconds.
        public static let dot: CGFloat = 7
        public static let dotRing: CGFloat = 3
        public static let dotRingAlpha: CGFloat = 0.16
        public static let arc: CGFloat = 10
        public static let arcLine: CGFloat = 1.5
        public static let arcTrackAlpha: CGFloat = 0.28
        public static let arcTurn: CFTimeInterval = 1.6

        /// The footer (401): `px-2 pb-2`; the button `h-10 gap-2.5
        /// rounded-[10px] px-3`; the initial in `size-6 rounded-[7px]
        /// text-[11.5px] font-medium`, `text` on `press`; the name 13 in
        /// `soft`.
        public static let footerHeight: CGFloat = 40
        public static let footerBottom: CGFloat = 8
        public static let footerGap: CGFloat = 10
        public static let initialSide: CGFloat = 24
        public static let initialRadius: CGFloat = 7
        public static let initialSize: CGFloat = 11.5
        public static let footerNameSize: CGFloat = 13

        /// Ours: the machines in one quiet line at the top, as the web's
        /// tabs of a group: 24 high, 12 at each side, `rounded-lg`, 12.5;
        /// the one shown in `text` on `press`, the others in `mute`.
        public static let machineTop: CGFloat = 8
        public static let machineHeight: CGFloat = 24
        public static let machinePaddingX: CGFloat = 12
        public static let machineRadius: CGFloat = 8
        public static let machineGap: CGFloat = 2
        public static let machineSize: CGFloat = 12.5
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
            composerPlaceholder: tokens.faint.color(),
            // Card A912, the web's chat (v11-graphite-dock.tsx): the agent's
            // text inherits `text` (543); the composer's ring is white at 5
            // percent (670); the send button with nothing to send is white
            // at 7 percent (721); an open tool group sits on white at 3
            // percent (473); the command of an approval on a dark glass,
            // the window at 50 percent (503). White is the theme's `text`.
            agentText: tokens.text.color(),
            composerBorder: tokens.text.color(0.05),
            sendOff: tokens.text.color(0.07),
            toolBox: tokens.text.color(0.03),
            approvalBoxFill: tokens.window.color(0.5),
            // The web's one warm object is apricot (67), between the orange
            // and the amber of the states; its quiet words are a light warm
            // grey (515, 529): apricot at a quarter over `text` and `soft`.
            approvalWarm: Theme.mix(design15.orange, design15.amber, 0.5),
            approvalWarmSoft: Theme.mix(Theme.mix(design15.orange, design15.amber, 0.5), RGB.mix(tokens.text, tokens.soft, 0.5).color(), 0.25),
            // Card A914. The web's `mute` (#908F89) and `faint` (#63625E)
            // are Graphite's `soft` at 83 and 52 percent over its `window`.
            listMute: RGB.mix(tokens.soft, tokens.window, 0.83).color(),
            listFaint: RGB.mix(tokens.soft, tokens.window, 0.52).color())
    }
}

/// Card A912. The lengths and weights of the chat that differ between
/// design 15 and the web's Graphite Dock chat. A new value is design 15's
/// (the value that `Theme.Chat` documents with its line in
/// `v15-focus-peek.tsx`); `web` holds the web's, each with its line in
/// `testing-ui/app/variants/v11-graphite-dock.tsx`. Tailwind's units: `px-4`
/// is 16 points, `leading-[1.6]` a line 1.6 times the size, and so on. The
/// chat's text size is the web's setting "Chat text size", 13.5 by default
/// (`v11-settings.ts` 227). The web's faces are not bundled: the system font
/// takes their sizes and weights.
struct ChatLook: Sendable {
    var isWeb = false
    var columnWidth: CGFloat = 680
    var sidePadding: CGFloat = 16
    var topPadding: CGFloat = 40
    var bottomPadding: CGFloat = 48
    var gapMessage: CGFloat = 36
    var gapBlock: CGFloat = 16
    var gapParagraph: CGFloat = 12
    var gapListItem: CGFloat = 8
    var emptySize: CGFloat = 16
    var userTextSize: CGFloat = 19
    var userTextWeight: NSFont.Weight = .medium
    var userTextLineHeight: CGFloat = 28.5
    var userCodeSize: CGFloat = 15
    var textSize: CGFloat = 16
    var textLineHeight: CGFloat = 27.2
    var boldWeight: NSFont.Weight = .semibold
    var codeSize: CGFloat = 13.5
    var codeRadius: CGFloat = 6
    var codePaddingX: CGFloat = 6
    var codePaddingY: CGFloat = 2
    var heading1Size: CGFloat = 20
    var heading2Size: CGFloat = 17
    var heading3Size: CGFloat = 16
    var listIndent: CGFloat = 20
    var listLevelIndent: CGFloat = 20
    var quoteIndent: CGFloat = 14
    var codeBlockSize: CGFloat = 13
    var codeBlockLineHeight: CGFloat = 20
    var codeBlockRadius: CGFloat = 10
    var codeBlockPaddingX: CGFloat = 14
    var codeBlockPaddingY: CGFloat = 12
    var tableTextSize: CGFloat = 14
    var tableLineHeight: CGFloat = 22
    var turnEndSize: CGFloat = 12
    var turnEndLineHeight: CGFloat = 18
    var noticeSize: CGFloat = 13.5
    var workingSize: CGFloat = 14
    var workingDot: CGFloat = 8
    var toolSize: CGFloat = 13.5
    var toolLineHeight: CGFloat = 26
    var toolHeadHeight: CGFloat = 34
    var toolChevron: CGFloat = 16
    var toolGap: CGFloat = 10
    var toolCheck: CGFloat = 14
    var toolVerbWidth: CGFloat = 62
    var toolNameSize: CGFloat = 12.5
    var toolMetaSize: CGFloat = 11.5
    var reasoningSize: CGFloat = 13.5
    var reasoningLineHeight: CGFloat = 26
    var reasoningIcon: CGFloat = 16
    var reasoningGap: CGFloat = 10
    var reasoningTextLineHeight: CGFloat = 21
    var approvalRadius: CGFloat = 16
    var approvalPadding: CGFloat = 20
    var approvalTitleSize: CGFloat = 14
    var approvalIcon: CGFloat = 18
    var approvalDetailSize: CGFloat = 12.5
    var approvalDetailHeight: CGFloat = 18
    var approvalBoxTop: CGFloat = 12
    var approvalBoxSize: CGFloat = 13.5
    var approvalBoxPaddingX: CGFloat = 14
    var approvalBoxPaddingY: CGFloat = 10
    var approvalButtonsTop: CGFloat = 16
    var approvalButtonHeight: CGFloat = 36
    var approvalButtonSize: CGFloat = 14
    var approvalAllowPaddingX: CGFloat = 20
    var approvalAllowWeight: NSFont.Weight = .semibold
    var approvalDenyPaddingX: CGFloat = 16
    var approvalDenyWeight: NSFont.Weight = .medium
    var composerMaxWidth: CGFloat = 712
    var composerSidePadding: CGFloat = 16
    var composerBottomPadding: CGFloat = 24
    var composerRadius: CGFloat = 20
    var composerTextSize: CGFloat = 16
    var composerLineHeight: CGFloat = 24
    var composerPaddingX: CGFloat = 20
    var composerPaddingTop: CGFloat = 16
    var controlRowHeight: CGFloat = 32
    var controlRowBottom: CGFloat = 12
    var controlRowPaddingX: CGFloat = 12
    var controlGap: CGFloat = 4
    var controlSize: CGFloat = 13
    var pillPaddingX: CGFloat = 10
    var pillChevron: CGFloat = 14
    var pillGap: CGFloat = 6
    var attachIcon: CGFloat = 16
    var micButton: CGFloat = 30
    var micIcon: CGFloat = 18
    var micLeft: CGFloat = 8
    var sendButton: CGFloat = 32
    var sendIcon: CGFloat = 16
    var emptyTitleSize: CGFloat = 0
    var emptyTitleWeight: NSFont.Weight = .regular
    var emptyTitleTracking: CGFloat = 0
    var emptyTitleGap: CGFloat = 0
    var bubbleRadius: CGFloat = 0
    var bubblePaddingX: CGFloat = 0
    var bubblePaddingY: CGFloat = 0
    var bubbleMaxShare: CGFloat = 1
    var userTimeSize: CGFloat = 12
    var userTimeLineHeight: CGFloat = 18
    var userTimeTop: CGFloat = 0
    var userTimeRight: CGFloat = 0
    var codeSideSpace: CGFloat = 0
    var linkWeight: NSFont.Weight = .regular
    var toolHeadInset: CGFloat = 0
    var toolLineGap: CGFloat = 10
    var toolStatusSize: CGFloat = 13.5
    var toolPathSize: CGFloat = 12.5
    var toolBoxRadius: CGFloat = 0
    var toolBoxPaddingX: CGFloat = 0
    var toolBoxPaddingY: CGFloat = 0
    var approvalMaxWidth: CGFloat = .greatestFiniteMagnitude
    var approvalDotRing: CGFloat = 0
    var approvalButtonRadius: CGFloat = 18
    var approvalSecondaryPaddingX: CGFloat = 20
    var modelWeight: NSFont.Weight = .medium
    var pillPaddingRight: CGFloat = 10
    var pillRadius: CGFloat = 0
    var iconButtonRadius: CGFloat = .greatestFiniteMagnitude
    var sendLeft: CGFloat = 0
    var menuRadius: CGFloat = 0
    var menuPadding: CGFloat = 0
    var menuGap: CGFloat = 0
    var menuShift: CGFloat = 0
    var modelMenuWebWidth: CGFloat = 0
    var menuWidth: CGFloat = 0
    var menuRowHeight: CGFloat = 0
    var menuRowRadius: CGFloat = 0
    var menuRowPaddingX: CGFloat = 0
    var menuRowGap: CGFloat = 0
    var menuRowSize: CGFloat = 13
    var menuNoteSize: CGFloat = 12
    var menuCheck: CGFloat = 0
    var menuHeadSize: CGFloat = 12
    var menuHeadTop: CGFloat = 0
    var menuHeadBottom: CGFloat = 0
    var menuSeparatorSpace: CGFloat = 0

    /// Design 15's chat, as it was before this card.
    static let design15 = ChatLook()

    /// The web's chat.
    static let web: ChatLook = {
        var look = ChatLook()
        look.isWeb = true
        // The column: `mx-auto w-full max-w-[1080px] px-7` (93), `pb-6 pt-5` (609).
        look.columnWidth = 1080
        look.sidePadding = 28
        look.topPadding = 20
        look.bottomPadding = 24
        // Messages `space-y-6` (618); the blocks of an answer `space-y-3`
        // (583); the paragraphs of a text `space-y-2.5` (543); a list
        // `space-y-1.5` (548).
        look.gapMessage = 24
        look.gapBlock = 12
        look.gapParagraph = 10
        look.gapListItem = 6
        // An empty chat (612, 613): "What should we change?" 19, medium,
        // `tracking-[-0.015em]`; under it, `mt-1.5`, the text at 13.5 in `mute`.
        look.emptySize = 13.5
        look.emptyTitleSize = 19
        look.emptyTitleWeight = .medium
        look.emptyTitleTracking = -0.015
        look.emptyTitleGap = 6
        // The owner's message (569 to 577): a bubble `max-w-[80%]
        // rounded-[14px] px-3.5 py-2` on `raised`, its text at the chat
        // size with `leading-[1.55]`, its code `text-[0.87em]`; the time
        // under it, `mt-1 pr-1 text-[11.5px]` in `mute`.
        look.userTextSize = 13.5
        look.userTextWeight = .regular
        look.userTextLineHeight = 13.5 * 1.55
        look.userCodeSize = 13.5 * 0.87
        look.bubbleRadius = 14
        look.bubblePaddingX = 14
        look.bubblePaddingY = 8
        look.bubbleMaxShare = 0.8
        look.userTimeSize = 11.5
        look.userTimeLineHeight = 16
        look.userTimeTop = 4
        look.userTimeRight = 4
        // The agent's text (543 to 548): the chat size, `leading-[1.6]`,
        // bold `font-medium`, links `font-medium`; inline code
        // `rounded-[5px] px-[5px] py-[2px] text-[0.87em]`; a bullet and its
        // text `gap-2.5` apart, 16 from the bullet's start (ours, for the
        // width of "1." too).
        look.textSize = 13.5
        look.textLineHeight = 13.5 * 1.6
        look.boldWeight = .medium
        look.linkWeight = .medium
        look.codeSize = 13.5 * 0.87
        look.codeRadius = 5
        look.codePaddingX = 5
        look.codePaddingY = 2
        look.codeSideSpace = 5
        look.listIndent = 16
        look.listLevelIndent = 16
        // Ours, on the scale of the chat size: headings, quotes, code
        // blocks (the editor's code is 12.5, `leading` 1.6) and tables.
        look.heading1Size = 17
        look.heading2Size = 15
        look.heading3Size = 13.5
        look.quoteIndent = 12
        look.codeBlockSize = 12.5
        look.codeBlockLineHeight = 20
        look.codeBlockPaddingX = 12
        look.codeBlockPaddingY = 10
        look.tableTextSize = 13
        look.tableLineHeight = 21
        // The meta line under an answer (588): `text-[11.5px]` in `mute`,
        // in the line of the agent's face (20).
        look.turnEndSize = 11.5
        look.turnEndLineHeight = 20
        look.noticeSize = 13
        // The working sign (623, and the arc of `Working`, 284): 13 in
        // `soft`, `gap-2.5` after an arc of `size-[10px]`.
        look.workingSize = 13
        look.workingDot = 10
        // A tool group (456 to 476): the head `h-7 gap-2 px-2 -mx-2
        // rounded-lg text-[13px]`, its chevron 14; one call's status
        // `gap-1.5 text-[12.5px]` with a check of 13; the open lines in a
        // box `mt-1 rounded-[10px] px-3 py-1` on white at 3 percent.
        look.toolSize = 13
        look.toolHeadHeight = 28
        look.toolHeadInset = 8
        look.toolChevron = 14
        look.toolGap = 8
        look.toolCheck = 13
        look.toolStatusSize = 12.5
        look.toolBoxRadius = 10
        look.toolBoxPaddingX = 12
        look.toolBoxPaddingY = 4
        // A tool line (414 to 433): `h-7 gap-3 text-[13px]`, the verb
        // `w-[58px]`, a file at 13, a command `text-[12px]` monospaced,
        // the status `text-[12px]`.
        look.toolLineHeight = 28
        look.toolLineGap = 12
        look.toolVerbWidth = 58
        look.toolPathSize = 13
        look.toolNameSize = 12
        look.toolMetaSize = 12
        // The thought (555): the chat size less 0.5, `leading-[1.55]`;
        // "Thought." in `soft`, the text in `mute`, a space apart.
        look.reasoningSize = 13
        look.reasoningLineHeight = 20
        look.reasoningIcon = 0
        // The labels' own insets make the space between "Thought." and the text.
        look.reasoningGap = 0
        look.reasoningTextLineHeight = 20
        // The approval card (503 to 531): `max-w-[720px] rounded-[12px]
        // p-3.5`; the title `gap-2.5
        // text-[13.5px]` after a dot `size-[7px]` with a ring of 3; the box
        // `mt-2.5 rounded-[8px] px-3 py-2 text-[12.5px] leading-5`; the
        // buttons `mt-3 gap-2`, `h-[30px] rounded-[8px] text-[13px]`:
        // Allow `px-3.5 font-medium`, Always allow `px-3`, Deny `px-3`.
        look.approvalMaxWidth = 720
        look.approvalRadius = 12
        look.approvalPadding = 14
        look.approvalTitleSize = 13.5
        look.approvalIcon = 7
        look.approvalDotRing = 3
        look.approvalDetailSize = 13
        look.approvalDetailHeight = 20
        look.approvalBoxTop = 10
        look.approvalBoxSize = 12.5
        look.approvalBoxPaddingX = 12
        look.approvalBoxPaddingY = 8
        look.approvalButtonsTop = 12
        look.approvalButtonHeight = 30
        look.approvalButtonRadius = 8
        look.approvalButtonSize = 13
        look.approvalAllowPaddingX = 14
        look.approvalAllowWeight = .medium
        look.approvalSecondaryPaddingX = 12
        look.approvalDenyPaddingX = 12
        look.approvalDenyWeight = .regular
        // The composer (688 to 745): in the column, `pb-4`; the box
        // `rounded-[14px]`; the text `px-3.5 pt-3 text-[13.5px]
        // leading-[21px]`, two rows; the row `gap-0.5 px-1.5 pb-1.5 pt-1`;
        // a picker `h-7 gap-1 rounded-lg pl-2 pr-1.5 text-[12.5px]` with a
        // chevron of 13, the model in the regular weight; attach and dictate
        // `size-7 rounded-lg` (270) with icons of 14; "Runs on" `mr-1.5
        // text-[12px]`; send `ml-1 size-7 rounded-full` with an arrow of 15.
        look.composerMaxWidth = 1080 - 2 * 28
        look.composerSidePadding = 28
        look.composerBottomPadding = 16
        look.composerRadius = 14
        look.composerTextSize = 13.5
        look.composerLineHeight = 21
        look.composerPaddingX = 14
        look.composerPaddingTop = 12
        look.controlRowHeight = 28
        look.controlRowBottom = 6
        look.controlRowPaddingX = 6
        look.controlGap = 2
        look.controlSize = 12.5
        look.modelWeight = .regular
        look.pillPaddingX = 8
        look.pillPaddingRight = 6
        look.pillRadius = 8
        look.pillChevron = 13
        look.pillGap = 4
        look.attachIcon = 14
        look.micButton = 28
        look.micIcon = 14
        look.micLeft = 6
        look.iconButtonRadius = 8
        look.sendButton = 28
        look.sendIcon = 15
        look.sendLeft = 4
        // A picker's menu (645 to 660, 746 to 787): `bottom-[calc(100%+8px)]
        // rounded-[12px] p-1.5`, at the picker's left less 8 (683); the
        // model's `w-[348px]`, the effort's `w-[176px]`; a row `h-8 gap-2.5
        // rounded-lg px-2.5 text-[13px]`, its note `text-[12px]`, its check
        // 14; the head of a group `px-2.5 pb-1 pt-1.5 text-[12px]`, groups
        // `mt-1.5` apart.
        look.menuRadius = 12
        look.menuPadding = 6
        look.menuGap = 8
        look.menuShift = 8
        look.modelMenuWebWidth = 348
        look.menuWidth = 176
        look.menuRowHeight = 32
        look.menuRowRadius = 8
        look.menuRowPaddingX = 10
        look.menuRowGap = 10
        look.menuRowSize = 13
        look.menuNoteSize = 12
        look.menuCheck = 14
        look.menuHeadSize = 12
        look.menuHeadTop = 6
        look.menuHeadBottom = 4
        look.menuSeparatorSpace = 6
        return look
    }()
}
