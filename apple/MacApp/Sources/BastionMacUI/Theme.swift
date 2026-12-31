import AppKit
import BastionKit

/// The look of the app as numbers: the web's Graphite Dock (v11,
/// `testing-ui/app/variants/v11-graphite-dock.tsx`), in the theme in front
/// (`style`). Card A921: one set of values; design 15's ("Focus",
/// `design/explorer/app/test/ide/variants/v15-focus-peek.tsx`) stay only
/// where the web's look kept them. A view never writes a color, a size or a
/// font of its own: it takes it from here.
public enum Theme {
    /// The theme in front, whose values every view reads. Card A921: it is
    /// never nil. The dock window sets it from its `StyleModel` when the app
    /// starts and at each change; anything made before, and a test with no
    /// style model, reads `defaultStyle`.
    @MainActor public static var style: StyleTokens = defaultStyle {
        didSet {
            guard style != oldValue else { return }
            palette = Palette(style)
        }
    }

    /// The first theme of `Themes.all` with no change of the owner: what a
    /// `StyleModel` with nothing saved has in front.
    public static let defaultStyle = StyleTokens(StyleSettings().look)

    /// The colors that `Color` gives, made once for each style: a read
    /// makes no color. Written only on the main actor, by `style`.
    nonisolated(unsafe) private static var palette = Palette(defaultStyle)

    /// Every color of `Color`, for one style.
    struct Palette: Sendable {
        let bg, surface, raised, hover, line, lineStrong, hoverWash: NSColor
        let text, body, soft, mute, faint: NSColor
        let add, del, amber, orange, blue: NSColor
        /// Card A909. The colors of `Theme.Chat` that follow the theme.
        let codeBackground, linkUnderline, toolHeadHover: NSColor
        let composerFocusBorder, composerPlaceholder: NSColor
        /// Card A912. The colors of the web's chat.
        let agentText, composerBorder, sendOff, toolBox, approvalBoxFill: NSColor
        let approvalWarm, approvalWarmSoft: NSColor
        /// Card A914. The web's `mute` and `faint` (`Theme.List`).
        let listMute, listFaint: NSColor
        /// Card A926. The ground of a dialog (`Theme.Dialog`).
        let dialog: NSColor
    }

    /// Card A912. `a` at the share `t` over `b`, in sRGB.
    static func mix(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
        guard let a = a.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) else { return a }
        func part(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x * t + y * (1 - t) }
        return NSColor(
            srgbRed: part(a.redComponent, b.redComponent), green: part(a.greenComponent, b.greenComponent),
            blue: part(a.blueComponent, b.blueComponent), alpha: part(a.alphaComponent, b.alphaComponent))
    }

    /// The colors of the chat and the shell, from the tokens of the theme in
    /// front (`Palette.init(_:)`). "White" is the theme's `text`.
    public enum Color {
        /// The ground of a chat, a file, a list: the theme's `work`.
        public static var bg: NSColor { palette.bg }
        /// The panels around the work, cards and sheets: the theme's `frame`.
        public static var surface: NSColor { palette.surface }
        /// Menus, the selected pill, small buttons.
        public static var raised: NSColor { palette.raised }
        /// A selected or pressed row: the web's `press`.
        public static var hover: NSColor { palette.hover }
        /// Thin lines: the theme's line color.
        public static var line: NSColor { palette.line }
        /// Borders of floating panels: white at 14 percent.
        public static var lineStrong: NSColor { palette.lineStrong }
        /// The pointer is over a row or a button: the web's `tint`.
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

        // Card A920: what only design 15's shell used went with it; card
        // A921: so did what only tests read (the header's height, the
        // rail's and the icon bar's widths, the drawer's sizes). The values
        // below are still read by views: sheets, panels and labels that
        // took design 15's sizes.
        public static let headerPadding: CGFloat = 16
        public static let headerTitleSize: CGFloat = 13
        public static let headerMetaSize: CGFloat = 12

        /// The dot of a machine or of a state beside a name.
        public static let railDot: CGFloat = 8

        /// The width of the pairing sheet and of a device's card.
        public static let drawerWidth: CGFloat = 440
        public static let drawerTitleSize: CGFloat = 15
        public static let drawerTitleLeft: CGFloat = 20

        public static let tabDot: CGFloat = 6
        public static let tabTitleSize: CGFloat = 12.5

        /// The terminal's text size until a terminal of the dock takes the
        /// web's (`Theme.Code.terminalSize`, `SwiftTermSurface.setLook`).
        public static let terminalFontSize: CGFloat = 12
        /// The room around a terminal's text in its tab: the web's `px-5
        /// pb-4` (`TerminalPanel`, 1190), nothing above the text, whose top
        /// dissolves into the ground (`Theme.Code.terminalFade`).
        public static let terminalPaddingX: CGFloat = 20
        public static let terminalPaddingTop: CGFloat = 0
        public static let terminalPaddingBottom: CGFloat = 16
    }

    /// The chat of a chat tab: the list, the blocks of an answer, the
    /// composer, the queue, the attachments and the chat tabs. Lengths are in
    /// points. A text size goes to `Theme.Font.ui` or `Theme.Font.mono`. A
    /// line height is the full height of one line of text: a view sets it as
    /// the minimum and the maximum line height of its paragraph style.
    ///
    /// Card A912, and A921 for one set of values: the web's Graphite Dock
    /// chat. The number after a value is its line in
    /// `testing-ui/app/variants/v11-graphite-dock.tsx`; "d15 <n>" is a value
    /// the web's look kept from design 15 (its line in `v15-focus-peek.tsx`);
    /// "Ours" marks a part that neither draws. Tailwind's units: `px-4` is
    /// 16 points, `leading-[1.6]` a line 1.6 times the size, and so on. The
    /// chat's text size is the web's setting "Chat text size", 13.5 by
    /// default (`v11-settings.ts` 227). The web's faces are not bundled:
    /// the system font takes their sizes and weights.
    public enum Chat {
        // MARK: The column

        /// The column of the chat with its side padding: `mx-auto w-full
        /// max-w-[1080px] px-7` (93). So text is at most 1024 wide.
        public static let columnWidth: CGFloat = 1080
        public static let sidePadding: CGFloat = 28
        /// Above the first row and under the last: `pb-6 pt-5` (609).
        public static let topPadding: CGFloat = 20
        public static let bottomPadding: CGFloat = 24
        /// `ChatGap.message`: above a message of the owner and above the
        /// answer after it, `space-y-6` (618).
        public static let gapMessage: CGFloat = 24
        /// `ChatGap.block`: between the blocks of one answer, `space-y-3` (583).
        public static let gapBlock: CGFloat = 12
        /// `ChatGap.paragraph`: between the blocks of one text, `space-y-2.5` (543).
        public static let gapParagraph: CGFloat = 10
        /// `ChatGap.listItem`: between the items of one list, `space-y-1.5` (548).
        public static let gapListItem: CGFloat = 6
        /// The list counts as "at the bottom" within this distance. Ours.
        public static let stickDistance: CGFloat = 24
        /// A part that opens or closes (a tool group, a thought) grows or
        /// shrinks in this time, eased out. Ours.
        public static let toggleDuration: CFTimeInterval = 0.2
        /// The rows of a chat that opens fade in, at once, in this time. Ours.
        public static let fadeInDuration: CFTimeInterval = 0.16
        /// The text of an empty chat: its size, in `mute`, centered, `mt-1.5`
        /// under its title (613).
        public static let emptySize: CGFloat = 13.5

        // MARK: A message of the owner

        /// The text of the owner, in `text`, at the chat size with
        /// `leading-[1.55]`; its code `text-[0.87em]` (569 to 577).
        public static let userTextSize: CGFloat = 13.5
        public static let userTextWeight: NSFont.Weight = .regular
        public static let userTextLineHeight: CGFloat = 13.5 * 1.55
        public static let userCodeSize: CGFloat = 13.5 * 0.87

        // MARK: A text of the agent

        /// The text of the agent, in `agentText`: the chat size,
        /// `leading-[1.6]` (543).
        public static let textSize: CGFloat = 13.5
        public static let textLineHeight: CGFloat = 13.5 * 1.6
        /// Bold text: `font-medium`, in `text` (543).
        public static let boldWeight: NSFont.Weight = .medium
        /// Inline code: monospaced, in `text`, `text-[0.87em]` (544).
        public static let codeSize: CGFloat = 13.5 * 0.87
        /// Behind inline code: white at 7 percent, `bg-white/[0.07]` (544).
        public static var codeBackground: NSColor { palette.codeBackground }
        /// Behind inline code: `rounded-[5px] px-[5px] py-[2px]` (544).
        public static let codeRadius: CGFloat = 5
        public static let codePaddingX: CGFloat = 5
        public static let codePaddingY: CGFloat = 2
        /// A link is `text` with a line under it: white at 25 percent,
        /// `decoration-white/25` (545).
        public static var linkUnderline: NSColor { palette.linkUnderline }
        /// Headings of level 1, 2, and 3 or more: semibold, in `text`. Ours, on the scale of the chat size.
        public static let heading1Size: CGFloat = 17
        public static let heading2Size: CGFloat = 15
        public static let heading3Size: CGFloat = 13.5
        public static let headingWeight = NSFont.Weight.semibold
        /// The line height of a heading is its size times this. Ours.
        public static let headingLineHeightFactor: CGFloat = 1.4
        /// The bullet "•" or the number "1." of a list item, in `faint`. The
        /// text of the item starts this far after the mark starts: `gap-2.5`
        /// (548), and room for "1." (ours).
        public static let listIndent: CGFloat = 16
        /// Each level of a nested list is this much more to the right. Ours.
        public static let listLevelIndent: CGFloat = 16
        /// A quote: a bar of this width in `line` at the left, the text in `soft`. Ours.
        public static let quoteBarWidth: CGFloat = 2
        /// From the left edge of the bar to the text of the quote. Ours.
        public static let quoteIndent: CGFloat = 12
        /// A rule: a line of this height in `line`, with `ruleSpace` above and under it. Ours.
        public static let ruleHeight: CGFloat = 1
        public static let ruleSpace: CGFloat = 8

        // MARK: A code block (ours, at the editor's size, 12.5 on lines of 20)

        /// The code: monospaced, in `body`, on `surface`, with a border of 1 in `line`.
        public static let codeBlockSize: CGFloat = 12.5
        public static let codeBlockLineHeight: CGFloat = 20
        public static let codeBlockRadius: CGFloat = 10
        public static let codeBlockPaddingX: CGFloat = 12
        public static let codeBlockPaddingY: CGFloat = 10
        /// The head line: the language at the left and "Copy" at the right,
        /// both in `mute`, with a line of 1 in `line` under it.
        public static let codeBlockHeadHeight: CGFloat = 28
        public static let codeBlockHeadSize: CGFloat = 11.5

        // MARK: Open Rows

        public static let tableTextSize: CGFloat = 13
        public static let tableLineHeight: CGFloat = 20
        public static let tableCellPadding: CGFloat = 15
        public static let tableRadius: CGFloat = 0
        static let tableHeaderSize: CGFloat = 11.5
        static let tableHeaderLineHeight: CGFloat = 18
        static let tableHeaderTop: CGFloat = 7
        static let tableHeaderBottom: CGFloat = 12
        static let tableColumnGap: CGFloat = 16
        static let tableFirstColumnWidth: CGFloat = 158
        static let tableWrapWidth: CGFloat = 96
        static var tableDetail: NSColor { Theme.mix(Color.body, Color.soft, 0.6) }

        // MARK: The end of a turn, a notice, "Working"

        /// The meta line under an answer, one sentence in `mute`:
        /// `text-[11.5px]` (588), in the line of the agent's face (20).
        public static let turnEndSize: CGFloat = 11.5
        public static let turnEndLineHeight: CGFloat = 20
        /// Between "Restore to here" and the time under a bubble. d15 418.
        public static let turnEndGap: CGFloat = 10
        /// A notice, and "Files restored": size and line height. Info is
        /// `mute`, a warning is `amber`, an error is `del`. Ours.
        public static let noticeSize: CGFloat = 13
        public static let noticeLineHeight: CGFloat = 20
        /// The working sign (623): the text 13 in `soft`, on a row of 20.
        public static let workingSize: CGFloat = 13
        public static let workingLineHeight: CGFloat = 20
        /// The arc before it, `size-[10px]`, that turns (284), `gap-2.5` before the text.
        public static let workingDot: CGFloat = 10
        public static let workingGap: CGFloat = 10

        // MARK: A group of tool calls

        /// The head of a group, `h-7 gap-2 px-2 -mx-2 rounded-lg
        /// text-[13px]` (456), and each line of it, `h-7 gap-3 text-[13px]`
        /// (414): text size and line height.
        public static let toolSize: CGFloat = 13
        public static let toolLineHeight: CGFloat = 28
        static let activityHeight: CGFloat = 34
        public static let toolHeadHeight: CGFloat = 28
        public static let toolHeadRadius: CGFloat = 8
        /// Behind the head while the pointer is over it: the web's `tint`.
        public static var toolHeadHover: NSColor { palette.toolHeadHover }
        /// The chevron of a group, and between it and the title (456).
        public static let toolChevron: CGFloat = 14
        public static let toolGap: CGFloat = 8
        /// The check of a group of one call that is done, 13, `gap-1.5`
        /// before its word (461).
        public static let toolCheck: CGFloat = 13
        public static let toolCheckGap: CGFloat = 6
        /// The spinner of a group or a line that runs. Ours.
        public static let toolSpinner: CGFloat = 12
        /// Between the head and the box of the lines, `mt-1` (470).
        public static let toolLinesTop: CGFloat = 4
        /// The column of the verb, in `mute`, `w-[58px]` (415).
        public static let toolVerbWidth: CGFloat = 58
        /// The name of a command, `text-[12px]` monospaced, in `text`, and
        /// the status at the right of a line, `text-[12px]` (420 to 427).
        public static let toolNameSize: CGFloat = 12
        public static let toolMetaSize: CGFloat = 12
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

        /// The thought (555): "Thought." in `soft`, then its first line in
        /// `mute`, the chat size less 0.5, `leading-[1.55]`.
        public static let reasoningSize: CGFloat = 13
        public static let reasoningLineHeight: CGFloat = 20
        /// Between the title and the first line: the labels' own insets
        /// make the space.
        public static let reasoningGap: CGFloat = 0
        /// The open text, in `mute`: its line height. Ours.
        public static let reasoningTextLineHeight: CGFloat = 20

        // MARK: An approval card

        /// The card (503 to 531): `max-w-[720px] rounded-[12px] p-3.5`.
        public static let approvalRadius: CGFloat = 12
        public static let approvalPadding: CGFloat = 14
        /// The border of the account's limit line while it waits: `orange`
        /// at 50 percent. d15 353.
        public static let approvalWaitingBorder = NSColor(srgbRed: 245 / 255, green: 137 / 255, blue: 77 / 255, alpha: 0.5)
        /// The title line, `text-[13.5px]`, medium, in `text`.
        public static let approvalTitleSize: CGFloat = 13.5
        public static let approvalTitleHeight: CGFloat = 20
        /// The dot before the title, `size-[7px]`, in `approvalWarm`.
        public static let approvalIcon: CGFloat = 7
        /// Between the dot, the title and "on <machine>": `gap-2.5`.
        public static let approvalTitleGap: CGFloat = 10
        /// The detail under the title line, in `soft`: one line. Ours.
        public static let approvalDetailTop: CGFloat = 4
        public static let approvalDetailSize: CGFloat = 13
        public static let approvalDetailHeight: CGFloat = 20
        /// The box under the title: `mt-2.5 rounded-[8px] px-3 py-2
        /// text-[12.5px] leading-5`, monospaced, in `text`, on
        /// `approvalBoxFill`. "$ " is in `approvalWarm` at 75 percent (518).
        /// The body after the first text (a file, a change) is in `soft`.
        public static let approvalBoxTop: CGFloat = 10
        public static let approvalBoxSize: CGFloat = 12.5
        public static let approvalBoxLineHeight: CGFloat = 20
        public static let approvalBoxRadius: CGFloat = 8
        public static let approvalBoxPaddingX: CGFloat = 12
        public static let approvalBoxPaddingY: CGFloat = 8
        /// The box is at most this many lines high. A longer text scrolls inside it. Ours.
        public static let approvalBoxMaxLines = 8
        /// A note under the box: its text size, the height of one note, and
        /// the space between the box and the first note. Ours.
        public static let approvalNoteSize: CGFloat = 12
        public static let approvalNoteHeight: CGFloat = 18
        public static let approvalNoteTop: CGFloat = 6
        /// The opacity of "Allow" while it is off. Ours.
        public static let approvalOffOpacity: CGFloat = 0.4
        /// The buttons, `mt-3 gap-2`, `h-[30px] rounded-[8px] text-[13px]`.
        public static let approvalButtonsTop: CGFloat = 12
        public static let approvalButtonHeight: CGFloat = 30
        public static let approvalButtonSize: CGFloat = 13
        public static let approvalButtonGap: CGFloat = 8
        /// "Allow": `text` behind, the word `px-3.5 font-medium` in `bg`.
        public static let approvalAllowPaddingX: CGFloat = 14
        public static let approvalAllowWeight: NSFont.Weight = .medium
        /// "Deny": nothing behind, `px-3`, in `approvalWarmSoft`, at the right end (529).
        public static let approvalDenyPaddingX: CGFloat = 12
        public static let approvalDenyWeight: NSFont.Weight = .regular

        // MARK: The composer

        /// The box, in the column (688 to 745): as wide as the column's
        /// text, centered, `pb-4` under it.
        public static let composerMaxWidth: CGFloat = 1080 - 2 * 28
        public static let composerSidePadding: CGFloat = 28
        public static let composerBottomPadding: CGFloat = 16
        /// The box: `raised`, `rounded-[14px]`, a ring of 1 in `composerBorder` (691).
        public static let composerRadius: CGFloat = 14
        /// The ring while the text has the keyboard: white at 16 percent (691).
        public static var composerFocusBorder: NSColor { palette.composerFocusBorder }
        /// The text, in `text`: `px-3.5 pt-3 text-[13.5px] leading-[21px]`.
        public static var composerTextSize: CGFloat { Quiet.on ? 14.5 : 13.5 }
        public static let composerLineHeight: CGFloat = 21
        public static let composerPaddingX: CGFloat = 14
        public static let composerPaddingTop: CGFloat = 12
        /// The text is at least this many lines high. d15 453.
        public static let composerMinLines = 2
        /// The text grows to this many lines, then it scrolls. Ours.
        public static let composerMaxLines = 10
        /// The placeholder, in `faint`.
        public static var composerPlaceholder: NSColor { palette.composerPlaceholder }
        /// The row of controls under the text, `gap-0.5 px-1.5 pb-1.5 pt-1`:
        /// its height (the send button), the space above it, under it and
        /// at its sides, and between two controls.
        public static let controlRowHeight: CGFloat = 28
        public static let controlRowTop: CGFloat = 4
        public static let controlRowBottom: CGFloat = 6
        public static let controlRowPaddingX: CGFloat = 6
        public static let controlGap: CGFloat = 2
        /// The text of the controls, `text-[12.5px]`: the model in `text`, the effort in `soft`.
        public static let controlSize: CGFloat = 12.5
        /// A picker, `h-7 gap-1 rounded-lg pl-2 pr-1.5`: the model, the effort.
        public static let pillHeight: CGFloat = 28
        public static let pillPaddingX: CGFloat = 8
        /// The chevron of a picker, 13 in `mute`, and the space before it.
        public static let pillChevron: CGFloat = 13
        public static let pillGap: CGFloat = 4
        /// The model pill is at most this wide, its name cut with "…": the
        /// name of a model of an ACP agent can be long
        /// ("OpenCode/DeepSeek V4.1 Flash Free"). Card A42.
        public static let modelPillMaxWidth: CGFloat = 160
        /// Attach and dictate, `size-7 rounded-lg` (270), with icons of 14
        /// in `mute`; dictate `mr-1.5` after "Runs on".
        public static let attachButton: CGFloat = 28
        public static let attachIcon: CGFloat = 14
        public static let micButton: CGFloat = 28
        public static let micIcon: CGFloat = 14
        public static let micLeft: CGFloat = 6
        /// The send button, `size-7 rounded-full` with an arrow of 15: with
        /// something to send, `text` behind and the arrow in `bg`; else
        /// `sendOff` behind and the arrow in `mute` (742).
        public static let sendButton: CGFloat = 28
        public static let sendIcon: CGFloat = 15
        /// "Runs on <machine>", `text-[12px]` in `mute`, with no dot (729).
        public static let runsOnSize: CGFloat = 12

        // MARK: Part 28: the mic of the composer (ours)

        /// While it listens the row is the dictation bar: ✕ as attach, the
        /// level of the mic, the time since the tap, ✓ in the place of send;
        /// this far apart.
        public static let dictationGap: CGFloat = 10
        /// The level: a bar for each step, `dictationBarWidth` wide with
        /// `dictationBarSpace` between two, from a dot (silence) up to
        /// `dictationBarMax` high, in `text`. The newest comes in at the
        /// right; the oldest fade out over `dictationFade` at the left.
        public static let dictationBarWidth: CGFloat = 2
        public static let dictationBarSpace: CGFloat = 2
        public static let dictationBarMax: CGFloat = 18
        public static let dictationFade: CGFloat = 48
        /// One bar a step: the mic sends a piece each 100 ms.
        public static let dictationStep: TimeInterval = 0.1
        /// A level (0 to 1, -50 to 0 dB) under `dictationQuiet` is a dot;
        /// at `dictationLoud` and above the bar is whole. Speech into a
        /// Mac's mic is about -35 to -15 dB.
        public static let dictationQuiet: Float = 0.12
        public static let dictationLoud: Float = 0.72
        /// A level narrower than this is not shown.
        public static let dictationLevelMinWidth: CGFloat = 24
        /// The time ("0:12") in `controlSize`, digits of one width, in `soft`;
        /// "Transcribing…" after ✓, in `mute`, after a spinner of `modelSpinnerSize`.
        public static let dictationStatusGap: CGFloat = 8
        /// Why a dictation ended early, under the text: 12 in `del`, at
        /// most `dictationErrorMaxLines` lines, `dictationErrorTop` under the text.
        public static let dictationErrorSize: CGFloat = 12
        public static let dictationErrorTop: CGFloat = 2
        public static let dictationErrorMaxLines = 3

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

        /// The chat's own tab bar (`ChatTabsView`, still made, not shown in
        /// the dock: its chats are dock tabs). d15 961 to 978.
        /// A tab: a pill. Selected: `raised` behind, the title in `text`.
        /// Not selected: nothing behind, the title in `mute`.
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

        // MARK: Card A912: parts that design 15 did not draw

        /// The title of an empty chat above `emptyText` (612): "What should
        /// we change?" 19, medium, `tracking-[-0.015em]`, `mt-1.5` above the text.
        public static let emptyTitleSize: CGFloat = 19
        public static let emptyTitleWeight: NSFont.Weight = .medium
        public static let emptyTitleTracking: CGFloat = -0.015
        public static let emptyTitleGap: CGFloat = 6
        /// The owner's message: a bubble `max-w-[80%] rounded-[14px] px-3.5
        /// py-2` on `raised` at the right (569).
        public static let bubbleRadius: CGFloat = 14
        public static let bubblePaddingX: CGFloat = 14
        public static let bubblePaddingY: CGFloat = 8
        public static let bubbleMaxShare: CGFloat = 0.8
        /// The time under the bubble, `mt-1 pr-1 text-[11.5px]` in `mute`,
        /// right aligned, on a line of 16 (576).
        public static let userTimeSize: CGFloat = 11.5
        public static let userTimeLineHeight: CGFloat = 16
        public static let userTimeTop: CGFloat = 4
        public static let userTimeRight: CGFloat = 4
        /// Inline code keeps this much room at each side of its text, so
        /// its background does not touch the words around it.
        public static let codeSideSpace: CGFloat = 5
        /// The weight of a link of the agent's text.
        public static let linkWeight: NSFont.Weight = .medium
        /// The head of a tool group reaches this far out of the column at
        /// its left, so its chevron stands in line with the text.
        public static let toolHeadInset: CGFloat = 8
        /// Between the verb, the name and the status of a tool line.
        public static let toolLineGap: CGFloat = 12
        /// The word at the right end of a group's head ("done").
        public static let toolStatusSize: CGFloat = 12.5
        /// The name of a file in a tool line: the interface font.
        public static let toolPathSize: CGFloat = 13
        /// The lines of an open group sit in a box `rounded-[10px] px-3
        /// py-1` on `toolBox` (470).
        public static let toolBoxRadius: CGFloat = 10
        public static let toolBoxPaddingX: CGFloat = 12
        public static let toolBoxPaddingY: CGFloat = 4
        /// An approval card is at most this wide.
        public static let approvalMaxWidth: CGFloat = 720
        /// The ring around the dot before the title of a card.
        public static let approvalDotRing: CGFloat = 3
        /// The corners of a button of a card.
        public static let approvalButtonRadius: CGFloat = 8
        /// A second button of the style "allow" (the web's "Always allow"):
        /// `hover` behind, the title in `text`.
        public static let approvalSecondaryPaddingX: CGFloat = 12
        /// The weight of the model's name in its picker.
        public static let modelWeight: NSFont.Weight = .regular
        /// A picker: the space at the right of its chevron, and its corners.
        public static let pillPaddingRight: CGFloat = 6
        public static let pillRadius: CGFloat = 8
        /// The corners of attach and dictate: round when it is above half
        /// their size.
        public static let iconButtonRadius: CGFloat = 8
        /// More space before the send button.
        public static let sendLeft: CGFloat = 4
        /// The menu of a picker, drawn in the window above the box (645 to
        /// 660, 746 to 787): `bottom-[calc(100%+8px)] rounded-[12px] p-1.5`,
        /// at the picker's left less 8 (683), so their texts line up.
        public static let menuRadius: CGFloat = 12
        public static let menuPadding: CGFloat = 6
        public static let menuGap: CGFloat = 8
        public static let menuShift: CGFloat = 8
        /// The model's menu `w-[348px]`, the effort's `w-[176px]`.
        public static let modelMenuWebWidth: CGFloat = 348
        public static let menuWidth: CGFloat = 176
        /// A row of a menu, `h-8 gap-2.5 rounded-lg px-2.5 text-[13px]`, its
        /// note `text-[12px]` in `mute`, its check 14.
        public static let menuRowHeight: CGFloat = 32
        public static let menuRowRadius: CGFloat = 8
        public static let menuRowPaddingX: CGFloat = 10
        public static let menuRowGap: CGFloat = 10
        public static let menuRowSize: CGFloat = 13
        public static let menuNoteSize: CGFloat = 12
        public static let menuCheck: CGFloat = 14
        /// The head of a group of a menu (the agent), `px-2.5 pb-1 pt-1.5
        /// text-[12px]` in `mute`; groups `mt-1.5` apart.
        public static let menuHeadSize: CGFloat = 12
        public static let menuHeadTop: CGFloat = 6
        public static let menuHeadBottom: CGFloat = 4
        /// Above and under a line between two parts of a menu.
        public static let menuSeparatorSpace: CGFloat = 6
        /// The colors of the web's chat, from the tokens (`Palette`): the
        /// agent's text in `text` (543), the composer's ring white at 5
        /// percent (670), send with nothing to send white at 7 percent
        /// (721), an open tool group on white at 3 percent (473), the
        /// command of an approval on the window at 50 percent (503).
        public static var agentText: NSColor { palette.agentText }
        public static var composerBorder: NSColor { palette.composerBorder }
        public static var sendOff: NSColor { palette.sendOff }
        public static var toolBox: NSColor { palette.toolBox }
        public static var approvalBoxFill: NSColor { palette.approvalBoxFill }
        /// The warm color of a waiting approval card, and its quiet words.
        public static var approvalWarm: NSColor { palette.approvalWarm }
        public static var approvalWarmSoft: NSColor { palette.approvalWarmSoft }
    }

    /// The colors and sizes of code: the editor and its file's tab (cards
    /// A26b, A26c, A916), and the dock's terminals. Card A916: a file's tab
    /// and the terminals of the dock, as the web draws them
    /// (`testing-ui/app/variants/v11-graphite-dock.tsx`: `codeChrome` 95,
    /// `FilePanel` 809 to 862, `TerminalPanel` 1169 to 1219; `CodeView` of
    /// `shared/parts.tsx` 156). The code is at the web's "Font size", 12.5,
    /// on a line 1.6 times it, rounded (`v11-settings.ts` 342,
    /// `v11-palette.tsx` 181); the terminal at its size, 12.5 (360).
    /// Tailwind's units: `h-8` is 32, `px-5` 20. The web's `faint` is
    /// `Theme.List.faint`; white is the theme's `text`. The colors of the
    /// syntax are the code colors in front (card A2208); "Ours" marks a part
    /// that the web does not draw.
    /// Card A958. The colors of the Get started tab (testing-ui/app/onboarding/parts.tsx) that the web
    /// writes by hand, each from the theme. The others are the theme's tokens (`GS`).
    public enum GetStarted {
        /// The words of a tool that waits for its login (the web's #E9C29C, a warm light grey): the web's one
        /// warm object, apricot (`Chat.approvalWarm`), at half over the theme's `text`.
        public static var warm: NSColor { Theme.mix(Chat.approvalWarm, Color.text, 0.5) }
    }

    public enum Code {
        // Part 22, card A2208. The colors of code are the code colors in front (`style.code`, Settings → Theme →
        // Code colors), which go with every theme; the editor and the diff draw each kind of code in its color
        // (`CodeKind`). These five are the colors of their roles.

        /// Plain code.
        @MainActor public static var fg: NSColor { style.code[CodeRole.text].color() }
        /// A comment.
        @MainActor public static var comment: NSColor { style.code[CodeRole.comments].color() }
        /// A keyword (`export`, `return`).
        @MainActor public static var keyword: NSColor { style.code[CodeRole.keywords].color() }
        /// A string.
        @MainActor public static var string: NSColor { style.code[CodeRole.strings].color() }
        /// A number.
        @MainActor public static var number: NSColor { style.code[CodeRole.numbers].color() }
        /// The numbers in `faint`, the cursor's in `soft`; the cursor's
        /// line on white at 3.5 percent; a jump's flash at 16 percent (95);
        /// a selection at 20 percent (`--selection`, 83).
        public static var gutter: NSColor { palette.listFaint }
        public static var gutterActive: NSColor { palette.soft }
        public static var activeLine: NSColor { palette.text.withAlphaComponent(0.035) }
        public static var flash: NSColor { palette.text.withAlphaComponent(0.16) }
        public static var selection: NSColor { palette.text.withAlphaComponent(0.2) }
        /// Behind a match of "find": `amber` at 30 percent. Ours.
        public static let findMatch = NSColor(srgbRed: 240 / 255, green: 181 / 255, blue: 69 / 255, alpha: 0.30)
        /// Behind the current match of "find" (the selection while the bar
        /// is open): `amber` at 60 percent, so it stands out from the others. Ours.
        public static let findCurrent = NSColor(srgbRed: 240 / 255, green: 181 / 255, blue: 69 / 255, alpha: 0.60)

        // MARK: The code (854, parts.tsx 224 to 247)

        /// The code: monospaced, on `bg`, and the full height of one line.
        public static let size: CGFloat = 12.5
        public static let lineHeight: CGFloat = 20
        /// The face of the code: the system's monospaced one.
        public static var font: NSFont { Theme.Font.mono(size) }
        /// `gutterWidth={58}`; a number stands `pr-6` from the code.
        public static let gutterWidth: CGFloat = 58
        public static let gutterPaddingRight: CGFloat = 24
        /// `padTop={6}`.
        public static let paddingTop: CGFloat = 6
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
        /// under it, the text 12.5, `headPaddingX` from the left, its
        /// button `noticeGap` after the text. Ours.
        public static let noticeHeight: CGFloat = 32
        public static let noticeSize: CGFloat = 12.5
        public static let noticeGap: CGFloat = 12
        /// The two halves of a conflict: the title line of each ("Yours",
        /// "On disk"), its text in `mute`, this far from the left. Ours.
        public static let conflictTitleHeight: CGFloat = 28
        public static let conflictTitleSize: CGFloat = 11
        public static let conflictTitlePaddingX: CGFloat = 16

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
        /// parts 16 apart, the machine's dot of 6, 6 before the state.
        public static let footHeight: CGFloat = 28
        public static let footSize: CGFloat = 12
        public static let footGap: CGFloat = 16
        public static let footDot: CGFloat = 6
        public static let footDotGap: CGFloat = 6

        // MARK: A terminal (1190)

        /// `text-[length:var(--term-size)]`: 12.5, on lines of 20
        /// (`leading-[var(--term-leading)]`). The top 16 of the text
        /// dissolve into the ground (`fadeTop`, 91). Its room:
        /// `Metric.terminalPadding…`.
        public static let terminalSize: CGFloat = 12.5
        public static let terminalLineHeight: CGFloat = 20
        public static let terminalFade: CGFloat = 16
    }

    /// The review views of part 6, card A915: Changes, Files and Checks of
    /// the dock as the web draws them (`testing-ui/app/variants/v11-graphite-dock.tsx`:
    /// `Tree` 863 to 912, `FilesPanel` 913, `ChangesPanel` 925 to 978,
    /// `Diff` 979 to 1061, `Quiet` 1062, `ChecksPanel` 1075 to 1097,
    /// `Counts` 305, `FileGlyph` 317, the field of `SearchPanel` 1113), the
    /// title bar's right side (card A916), and the parts that kept design
    /// 15's sizes ("Ours": the header's chips, the Tools tab, the archived
    /// rows). Lengths are in points. Tailwind's units: `px-2` is 8, `h-8`
    /// 32. The web's `press` and `tint` are `Color.hover` and
    /// `Color.hoverWash`; its `text` and `soft` are ours; its `mute` and
    /// `faint` are `List`'s.
    public enum Review {
        // MARK: Ours: what a list and a tab share

        /// Under the last row of the Tools tab.
        public static let bodyPaddingBottom: CGFloat = 16
        /// A row of the Tools tab, and the space between the parts of its row.
        public static let toolRowHeight: CGFloat = 29.5
        public static let treeGap: CGFloat = 8
        /// A note under or above a list ("The list is cut"): its row.
        public static let noteHeight: CGFloat = 28
        /// The text of the filter of Files, in `text`.
        public static let filterTextSize: CGFloat = 13
        /// "+12 -3" of the title bar: monospaced, "+12" in `add`, a space, "-3" in `del`.
        public static let countSize: CGFloat = 11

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

        // MARK: Design 15's archived list (`ArchivedListView`; 177 to 262 of
        // `v15-focus-peek.tsx`). The dock draws its archived group in the
        // list (`WorkspaceListView`, card A919).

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

        // MARK: The web's colors (`p`, 67 to 71)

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
        /// `h-[30px] rounded-[8px] px-3 text-[13px]` on `press`, `mt-3`, the
        /// same as the second button of a chat's approval card.
        public static let buttonHeight = Chat.approvalButtonHeight
        public static let buttonRadius = Chat.approvalButtonRadius
        public static let buttonPaddingX = Chat.approvalSecondaryPaddingX
        public static let buttonSize = Chat.approvalButtonSize
        public static let buttonTop = Chat.approvalButtonsTop

        // MARK: Card A916: the title bar's right side (1667 to 1686)

        /// "Create PR" (1682): `h-7 gap-1.5 rounded-lg px-2.5
        /// text-[12.5px]` on `raised`, Lucide's `git-pull-request` of 14
        /// in `soft` before the words in `text`; under the pointer a
        /// step lighter (`hover:bg-white/[0.1]`). Card A28c: the action
        /// button, at each of its steps, is drawn alike.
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

    /// Card A923. The Search tab of the dock as the web draws it
    /// (`testing-ui/app/variants/v11-graphite-dock.tsx`: `SearchPanel`
    /// 1098 to 1162, `FileGlyph` 317; `MatchText` of `shared/parts.tsx`
    /// 417). The field is the one that the filter of Files copied
    /// (`Review.filter…`); its colors are `raised`, `mute` and `text`, the
    /// rows' `tint` is `Color.hoverWash`, and `mute` and `faint` are the
    /// web's (`Review.mute`, `Review.faint`).
    public enum Search {
        // MARK: The field and the line under it (1110 to 1129)

        /// While it has the keyboard, a ring of 1 outside it in white at
        /// this alpha (`focus-within:shadow-[0_0_0_1px_rgba(255,255,255,0.18)]`).
        public static let ringWidth: CGFloat = 1
        public static let ringAlpha: CGFloat = 0.18
        /// The text of the field: 13 in `text`, the placeholder in `mute`.
        public static let fieldTextSize: CGFloat = 13
        /// The line of the counts (or of an error): `mt-2.5 px-2
        /// text-[12px]` in `mute`, on the body's line of 1.5.
        public static let statusTop: CGFloat = 10
        public static let statusInset: CGFloat = 8
        public static let statusSize: CGFloat = 12
        public static let statusLineHeight: CGFloat = 18

        // MARK: The list (1131 to 1159)

        /// The list `px-2 pb-4`; a file `mt-2.5`, the first `mt-0.5`.
        public static let listInset: CGFloat = 8
        public static let listBottom: CGFloat = 16
        public static let fileTop: CGFloat = 10
        public static let firstFileTop: CGFloat = 2
        /// A file's head `h-7 gap-2 px-3`: its `FileGlyph` (15, a line of
        /// 1.5, `mute`), its name 13 in `text`, its folder 12 in `mute`.
        public static let fileHeight: CGFloat = 28
        public static let fileGap: CGFloat = 8
        public static let filePaddingX: CGFloat = 12
        public static let nameSize: CGFloat = 13
        public static let folderSize: CGFloat = 12
        /// A line `h-[26px] gap-3 rounded-lg pl-3 pr-3`, `tint` under the pointer.
        public static let lineHeight: CGFloat = 26
        public static let lineGap: CGFloat = 12
        public static let linePaddingX: CGFloat = 12
        public static let lineRadius: CGFloat = 8
        /// Its number: the code font 11.5 in `faint`, right-aligned in as
        /// many widths of "0" as the file's last number has figures, never
        /// under 15 (`min-w-[15px]`).
        public static let numberSize: CGFloat = 11.5
        public static let numberMinWidth: CGFloat = 15
        /// Its text: the code font 12 in `soft`, its leading spaces left
        /// out, cut with "…"; each match on a wash of white at this alpha,
        /// corners of 3, in `text` (`rounded-[3px] bg-white/[0.14]`).
        public static let codeSize: CGFloat = 12
        public static let markAlpha: CGFloat = 0.14
        public static let markRadius: CGFloat = 3
        /// "<n> more lines match…": `px-3 pt-4 text-[12px]` in `mute`.
        public static let noteTop: CGFloat = 16
        public static let notePaddingX: CGFloat = 12
        public static let noteSize: CGFloat = 12

        /// The ring and the wash: white, at their alpha.
        public static var ring: NSColor { NSColor(white: 1, alpha: ringAlpha) }
        public static var markWash: NSColor { NSColor(white: 1, alpha: markAlpha) }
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

        // MARK: Part 5 (ours): the sheets of a blocked chat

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
    /// 277). Tailwind's units: `px-2` is 8, `h-7` 28.
    /// The web's `press` and `tint` are `Color.hover` and `Color.hoverWash`
    /// in a theme; its `text` and `soft` are ours.
    public enum List {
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

    /// Card A926. The dialogs of part 8 over the dock window (the move, the
    /// old copy, "Add a machine"). The web draws none of them: they speak
    /// the language of its Settings window (`SettingsDialog` and its parts
    /// in `testing-ui/app/variants/v11-palette.tsx`; the number after a
    /// value is its line there), as the Mac's Settings window of card A906
    /// does (`SettingsMetrics`, whose values are taken where it has them).
    /// "Ours" marks a part that the web does not draw. The web's `mute` and
    /// `soft` are both the theme's `soft` (`--theme-mute`, theme-explorer
    /// 316), its `faint` the theme's `faint`; "white" is the theme's `text`.
    public enum Dialog {
        // MARK: The card (1840)

        /// `rounded-[14px]`, a ring of white at 9 percent, and the shadow
        /// `0 40px 90px -20px` of black at 75 percent.
        public static let radius: CGFloat = 14
        public static let ringAlpha: CGFloat = 0.09
        static let shadow = Shadow(inset: false, x: 0, y: 40, blur: 90, spread: -20, color: RGB(red: 0, green: 0, blue: 0), alpha: 0.75)
        /// Ours: the room kept around a dialog in a small window.
        public static let margin: CGFloat = 24

        // MARK: The header (1845)

        /// `h-[46px] px-4`, its line under it, the title 14.5 medium: the
        /// Settings window's (`SettingsMetrics.header`, `titleFont`), with
        /// this padding.
        public static let headerPadding: CGFloat = 16
        /// The close button (1847): `size-7 rounded-lg`, an X of 17 in
        /// `soft`; under the pointer `text` on `tint`.
        public static let close: CGFloat = 28
        public static let closeRadius: CGFloat = 8
        public static let closeGlyph: CGFloat = 17

        // MARK: The page (1910)

        /// `px-6 pt-[18px]`: the Settings page's (`SettingsMetrics.pageInset`,
        /// `pageTop`), which the dialogs read. The tests read `inset` here.
        public static let inset = SettingsMetrics.pageInset
        /// Ours: a paragraph of the dialog, 13 in `soft`, lines of 20.
        public static let textSize: CGFloat = 13
        public static let textLine: CGFloat = 20

        // MARK: A heading (1259) and a row (1203)

        /// A heading (`text-[14px] font-medium`, `mt-7 pb-1`, its aside 12.5
        /// in `mute`) and a row (`py-3 gap-6`, the label 13.5 with lines of
        /// 20 in `text`, what it does 12.5 in `mute`, `mt-0.5`) are the
        /// Settings page's (`SettingsMetrics`); ours, their line heights.
        public static let headingLine: CGFloat = 20
        public static let detailLine: CGFloat = 19
        /// Code in a row (a path, a check's name), as the web's code
        /// colors' rows: 12.5.
        public static let codeSize: CGFloat = 12.5
        /// The machine of a row (`MachinesSection`, 1550): `gap-3.5 py-3`,
        /// the tile `size-9 rounded-[10px]` on `press` with a glyph of 17 in
        /// `soft`; the model `ml-2` after the name.
        public static let tile: CGFloat = 36
        public static let tileRadius: CGFloat = 10
        public static let tileGlyph: CGFloat = 17
        public static let tileGap: CGFloat = 14
        public static let modelGap: CGFloat = 8
        /// A state's dot (`size-[7px]`, 1566).
        public static let dot: CGFloat = 7
        /// Ours: the mark of a check or a step, a line glyph of 15 in a slot
        /// of 16, 10 before its name; the name's column 92 wide.
        public static let mark: CGFloat = 15
        public static let markSlot: CGFloat = 16
        public static let markGap: CGFloat = 10
        public static let nameWidth: CGFloat = 92

        // MARK: The controls

        /// `Button` (1003): `h-[30px] rounded-[8px] px-3` as the Settings
        /// page's (`SettingsMetrics`), `text-[13px]` on white at 8 percent,
        /// 12 under the pointer. Ours, as card A906's
        /// question: the main button in the blue of the switches with its
        /// words white and medium, a button that destroys in `del` with its
        /// words in the window's color; a button that is off at 40 percent.
        public static let buttonSize: CGFloat = 13
        public static let buttonAlpha: CGFloat = 0.08
        public static let buttonHoverAlpha: CGFloat = 0.12
        /// The one blue of the Claude app's settings (44). The web's own
        /// white and black (a knob, the main button's words, shadows) are
        /// `SettingsMetrics.white` and `black`. The tests read `blue` here.
        public static let blue = SettingsMetrics.blue
        /// Ours: under the pointer, the main button is white at this share over its color.
        public static let mainHoverShare: CGFloat = 0.1
        /// Card A958. The scrim of the dock's sheets, under a dialog: the web's own dark at 60 percent, as
        /// `SheetOverlay` draws it (the web's dialog backdrop is a near black at 72 percent, 2028).
        public static let scrimAlpha: CGFloat = 0.6
        public static var scrim: NSColor { SettingsMetrics.black.color(scrimAlpha) }
        /// `TextField` (980): `h-8 w-[264px] rounded-[8px] px-3`, 13 (code
        /// 12.5) in `text` on `tint`, an inner ring of `line`, and of white
        /// at 22 percent while it has the keyboard; the placeholder `mute`.
        public static let fieldHeight: CGFloat = 32
        public static let fieldWidth: CGFloat = 264
        public static let fieldRadius: CGFloat = 8
        public static let fieldPadding: CGFloat = 12
        public static let fieldSize: CGFloat = 13
        /// `Select` (902): `h-8 rounded-[8px] pl-3 pr-2 gap-2`, 13, on white
        /// at 6 percent, the arrows 14 in `mute`, as the Settings page's
        /// (`SettingsMetrics`); ours wider than its `min-w-[132px]`.
        public static let menuWidth: CGFloat = 220
        /// `Switch` (861): the Settings page's (`SettingsMetrics`), 34 by 20,
        /// blue when on, white at 16 percent when off, its knob 16 white with
        /// a shadow; off and still at 50 percent.
        public static let switchDisabledAlpha: CGFloat = 0.5
        /// `Bar` (1011): `h-[5px] rounded-full` on white at 8 percent, the
        /// blue at least 1.5 percent wide once it moved.
        public static let barHeight: CGFloat = 5
        public static let barTrackAlpha: CGFloat = 0.08
        public static let barLeast: CGFloat = 0.015
        /// Ours: a list that scrolls inside the page (what stays in the old
        /// copy) sits on `tint`, `rounded-[10px]`, 12 at its sides.
        public static let boxRadius: CGFloat = 10
        public static let boxPadding: CGFloat = 12
        /// Ours: the "Copy" of a command, in the approval card's box (A912):
        /// 12 in `soft` on white at 6 percent, `h-[22px] rounded-[6px] px-2`.
        public static let copyHeight: CGFloat = 22
        public static let copyRadius: CGFloat = 6
        public static let copyPadding: CGFloat = 8
        public static let copySize: CGFloat = 12

        // MARK: The buttons at the foot (ours)

        /// The buttons' row, at the right, `SettingsMetrics.pageInset` from
        /// the edges, 16 under the page; a line over it while the page
        /// scrolls under it.
        public static let footTop: CGFloat = 16

        /// The ground of a dialog: the web's `--theme-sheet`.
        public static var ground: NSColor { palette.dialog }
        /// "White" at `alpha`: the theme's text.
        public static func white(_ alpha: CGFloat) -> NSColor { Color.text.withAlphaComponent(alpha) }
    }

    /// Card A922. The command bar (⌘P, ⇧⌘P): the web's `CommandPalette`
    /// and its `Keys`, `Marked` and `FileMark`; the number after a value is
    /// its line in `testing-ui/app/variants/v11-palette.tsx`. Its colors
    /// are the web's as the themes give them: the ground is `--theme-menu`
    /// (the theme's `raised`), and the web's `mute` is `--theme-mute` (the
    /// theme's `soft`), as the reference pictures draw them. "White" is the
    /// theme's `text`. The faces are the system's at the web's sizes.
    public enum Bar {
        // MARK: The card (818)

        /// `fixed top-[52px] w-[640px] max-w-[calc(100vw-48px)] rounded-[14px]`.
        public static let top: CGFloat = 52
        public static let width: CGFloat = 640
        public static let sideRoom: CGFloat = 48
        public static let radius: CGFloat = 14
        /// The shadow (49): a ring of 1 in white at 8 percent, then
        /// `0 32px 64px -20px` and `0 8px 18px -8px` in (8, 8, 6) at 92 and
        /// 60 percent.
        public static let ringAlpha: CGFloat = 0.08
        static let shadows = [
            Shadow(inset: false, x: 0, y: 32, blur: 64, spread: -20, color: RGB(red: 8, green: 8, blue: 6), alpha: 0.92),
            Shadow(inset: false, x: 0, y: 8, blur: 18, spread: -8, color: RGB(red: 8, green: 8, blue: 6), alpha: 0.6),
        ]
        /// How far the drawing of the shadow reaches past the card.
        public static let shadowRoom: CGFloat = 96
        /// It comes in over 0.14 s (`ease`, 0.2 0 0 1) from 6 higher and a
        /// scale of 0.985; with "Reduce motion", at once.
        public static let appear: CFTimeInterval = 0.14
        public static let rise: CGFloat = 6
        public static let startScale: CGFloat = 0.985

        // MARK: The heading of a step and the field (825, 834)

        /// The heading of a second step: `h-8 px-4 pt-2 text-[12px]` in
        /// `mute`, with "⌫ back" at its right (`gap-1.5`).
        public static let stepHeight: CGFloat = 32
        public static let stepTop: CGFloat = 8
        public static let paddingX: CGFloat = 16
        public static let smallSize: CGFloat = 12
        public static let keysTextGap: CGFloat = 6
        /// `h-[46px] gap-3 px-4`; the search glyph 16 in `mute`; the text
        /// `text-[14.5px]` in `text`, its placeholder in `mute`.
        public static let fieldHeight: CGFloat = 46
        public static let fieldGap: CGFloat = 12
        public static let searchGlyph: CGFloat = 16
        public static let fieldSize: CGFloat = 14.5
        /// AppKit draws a field's text this far in: the field starts this
        /// much before the web's text.
        public static let fieldTextInset: CGFloat = 2
        /// The line under the field: 1 in the theme's line.
        public static let rule: CGFloat = 1

        // MARK: The list (857)

        /// `max-h-[min(440px,calc(100dvh-200px))] p-1.5`.
        public static let listMax: CGFloat = 440
        public static let listWindowRoom: CGFloat = 200
        public static let listPadding: CGFloat = 6
        /// A note in place of rows (859): `min-h-9 gap-2.5 px-2.5
        /// text-[13px]` in `mute`, after a return glyph of 14 in a step
        /// that asks for a value.
        public static let noteHeight: CGFloat = 36
        public static let noteSize: CGFloat = 13
        public static let returnGlyph: CGFloat = 14
        /// A group's heading (871): `px-2.5 pb-1 text-[12px]` in `mute`,
        /// `pt-1.5` first and `pt-3` after rows; its line is 18 (1.5).
        public static let headingTopFirst: CGFloat = 6
        public static let headingTop: CGFloat = 12
        public static let headingBottom: CGFloat = 4
        public static let headingLine: CGFloat = 18
        /// A row (875): `h-[34px] gap-2.5 rounded-[9px] px-2.5
        /// text-[13.5px]`, on `press` when selected. Its name in `text`, at
        /// most 62 percent of the row with a detail; the detail
        /// `text-[12.5px]` in `mute`; at its right `gap-2 pl-3
        /// text-[12.5px]` in `mute`.
        public static let rowHeight: CGFloat = 34
        public static let rowRadius: CGFloat = 9
        public static let rowPaddingX: CGFloat = 10
        public static let rowGap: CGFloat = 10
        public static let labelSize: CGFloat = 13.5
        public static let labelShare: CGFloat = 0.62
        public static let detailSize: CGFloat = 12.5
        public static let asideLead: CGFloat = 12
        public static let asideGap: CGFloat = 8
        public static let asideMax: CGFloat = 180
        /// The glyphs of a row: a file 15 (a stroke of 1.5), a line `#` 15,
        /// a symbol `@` 14, the check 15; a mode's sign `w-[15px]
        /// text-[13px]` in the code face, in `soft`.
        public static let fileGlyph: CGFloat = 15
        public static let fileStroke: CGFloat = 1.5
        public static let hashGlyph: CGFloat = 15
        public static let atGlyph: CGFloat = 14
        public static let checkGlyph: CGFloat = 15
        public static let modeSize: CGFloat = 13
        /// "Open in Settings" (895): `size-6 rounded-md -mr-1`, a glyph of
        /// 14, white at 8 percent and `text` under the pointer.
        public static let gear: CGFloat = 24
        public static let gearRadius: CGFloat = 6
        public static let gearGlyph: CGFloat = 14
        public static let gearOverlap: CGFloat = 4
        public static let gearHoverAlpha: CGFloat = 0.08

        // MARK: Values at the right of a setting (530)

        /// On and Off: `rounded-[5px] px-1.5 text-[11.5px] leading-[18px]`,
        /// On in the match blue on that blue at 22 percent, Off in `mute`
        /// on white at 7 percent.
        public static let chipHeight: CGFloat = 18
        public static let chipPaddingX: CGFloat = 6
        public static let chipRadius: CGFloat = 5
        public static let chipSize: CGFloat = 11.5
        public static let chipOn = RGB(red: 0x4F, green: 0x86, blue: 0xEC)
        public static let chipOnAlpha: CGFloat = 0.22
        public static let chipOffAlpha: CGFloat = 0.07
        /// A color: a swatch `size-3 rounded-[3px]` with a ring of 1 in
        /// white at 14 percent, `gap-1.5`, its hex 11.5 in the code face.
        public static let swatch: CGFloat = 12
        public static let swatchRadius: CGFloat = 3
        public static let swatchRingAlpha: CGFloat = 0.14
        public static let codeSize: CGFloat = 11.5

        /// The letters that the search found (49, 272): semibold, `#9DBDFF`.
        public static let match = RGB(red: 0x9D, green: 0xBD, blue: 0xFF)

        // MARK: Keys (255)

        /// `h-[20px] min-w-[20px] rounded-[5px] px-1.5 font-system
        /// text-[11.5px]` in `soft`, on white at 8 percent (5 when quiet),
        /// `gap-1` between keys.
        public static let keyHeight: CGFloat = 20
        public static let keyMinWidth: CGFloat = 20
        public static let keyPaddingX: CGFloat = 6
        public static let keyRadius: CGFloat = 5
        public static let keySize: CGFloat = 11.5
        public static let keyGap: CGFloat = 4
        public static let keyAlpha: CGFloat = 0.08
        public static let quietKeyAlpha: CGFloat = 0.05

        // MARK: The foot (914)

        /// `h-9 gap-4 px-4 text-[12px]` in `mute`, a line of 1 over it; the
        /// help glyph 13.
        public static let footHeight: CGFloat = 36
        public static let footGap: CGFloat = 16
        public static let helpGlyph: CGFloat = 13

        // MARK: The confirmation (2011)

        /// `bottom-6 h-9 gap-2.5 rounded-[10px] px-3.5 text-[13px]` on the
        /// menu's ground with the card's shadow, a check of 14 (a stroke of
        /// 2) in the web's green; 2.4 s on the screen, in over 0.16 s from 6
        /// lower, out over 0.12 s.
        public static let toastBottom: CGFloat = 24
        public static let toastHeight: CGFloat = 36
        public static let toastRadius: CGFloat = 10
        public static let toastPaddingX: CGFloat = 14
        public static let toastGap: CGFloat = 10
        public static let toastSize: CGFloat = 13
        public static let toastCheck: CGFloat = 14
        public static let toastStroke: CGFloat = 2
        public static let green = RGB(red: 0x7B, green: 0xC5, blue: 0x8F)
        public static let toastTime: TimeInterval = 2.4
        /// Fix wave "mac", 25 Nov 2026. The toast of a problem: a
        /// `circle-alert` in the web's red, on the screen long enough to
        /// read a sentence.
        public static let red = RGB(red: 0xE5, green: 0x85, blue: 0x7B)
        public static let problemTime: TimeInterval = 6
        /// From the check of the "mac" work: a problem wraps, at most this
        /// many lines and this wide, so a long one can be read whole.
        public static let problemLines = 3
        public static let problemMaxWidth: CGFloat = 560
        public static let toastIn: CFTimeInterval = 0.16
        public static let toastOut: CFTimeInterval = 0.12

        // MARK: Colors of the theme in front

        /// The card's ground: the web's `--theme-menu`.
        static func ground(_ tokens: StyleTokens) -> NSColor { tokens.raised.color() }
        /// Details, headings, notes and glyphs: the web's `--theme-mute`.
        static func mute(_ tokens: StyleTokens) -> NSColor { tokens.soft.color() }
        /// The selected row: the web's `press`.
        static func press(_ tokens: StyleTokens) -> NSColor { tokens.text.color(tokens.pressAlpha) }
        /// "White" at `alpha`: the theme's text.
        static func white(_ tokens: StyleTokens, _ alpha: CGFloat) -> NSColor { tokens.text.color(alpha) }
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
    /// (`add`, `del`, `amber`, `orange`) are the same in every theme.
    init(_ tokens: StyleTokens) {
        let add = NSColor(srgbHex: tokens.isLight ? 0x1b7355 : 0x74d39a)
        let del = NSColor(srgbHex: tokens.isLight ? 0xb24739 : 0xf0766b)
        let amber = NSColor(srgbHex: tokens.isLight ? 0x915e11 : 0xf0b545)
        let orange = NSColor(srgbHex: tokens.isLight ? 0xa14e22 : 0xf5894d)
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
            add: add,
            del: del,
            amber: amber,
            orange: orange,
            blue: tokens.accent.color(),
            // Card A921, the web's alphas: inline code on white at 7 percent
            // (544), a link's line at 25 (545), the composer's ring at 16
            // while it has the keyboard (691).
            codeBackground: tokens.text.color(0.07),
            linkUnderline: tokens.text.color(0.25),
            toolHeadHover: tokens.text.color(tokens.tintAlpha),
            composerFocusBorder: tokens.text.color(0.16),
            composerPlaceholder: Quiet.on ? tokens.soft.color() : tokens.faint.color(),
            // Card A912, the web's chat (v11-graphite-dock.tsx): the agent's
            // text inherits `text` (543); the composer's ring is white at 5
            // percent (670); the send button with nothing to send is white
            // at 7 percent (721); an open tool group sits on white at 3
            // percent (473); the command of an approval on a dark glass,
            // the window at 50 percent (503). White is the theme's `text`.
            agentText: tokens.text.color(),
            composerBorder: tokens.text.color(Quiet.on ? 0.14 : 0.05),
            sendOff: tokens.text.color(0.07),
            toolBox: tokens.text.color(0.03),
            approvalBoxFill: tokens.window.color(0.5),
            // The web's one warm object is apricot (67), between the orange
            // and the amber of the states; its quiet words are a light warm
            // grey (515, 529): apricot at a quarter over `text` and `soft`.
            approvalWarm: Theme.mix(orange, amber, 0.5),
            // The quiet design's words beside a request are plain quiet words.
            approvalWarmSoft: Quiet.on ? tokens.soft.color() : Theme.mix(Theme.mix(orange, amber, 0.5), RGB.mix(tokens.text, tokens.soft, 0.5).color(), 0.25),
            // Card A914. The web's `mute` (#908F89) and `faint` (#63625E)
            // are Graphite's `soft` at 83 and 52 percent over its `window`.
            listMute: RGB.mix(tokens.soft, tokens.window, 0.83).color(),
            listFaint: RGB.mix(tokens.soft, tokens.window, 0.52).color(),
            // Card A926. The web's dialog sits on `--theme-sheet` (44).
            dialog: tokens.sheet.color())
    }
}
