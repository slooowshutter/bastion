import AppKit
import CoreText
import BastionKit
import QuartzCore

/// The mark of an inline code run. The text view draws its rounded background
/// from the glyph rects: an `.backgroundColor` attribute paints the line
/// fragment, which sits above the text of the line.
private let inlineCodeKey = NSAttributedString.Key("bastion.inlineCode")

// Card A19. The list of a chat: one table row for each `ChatRow`, in the
// look of design 15. Every size, font and color is in `Theme.Chat` and
// `Theme.Color`. The method is the one of candidate A of test D2
// (`tests/chatlist/Sources/CandidateA/`).

/// What the owner did in the list. The list changes nothing by itself: its
/// owner (card A23) acts and gives the list its new values.
public enum ChatListAction: Equatable, Sendable {
    /// The top row is on the screen and the chat has older events.
    case loadOlder
    /// A click on a link. The owner opens it with `NSWorkspace`.
    case openLink(URL)
    /// Open or close a part. The text is a key of `expanded`: the owner
    /// adds it to the set when it is not in it, and removes it else.
    case toggle(String)
    /// "Restore to here" of a message of the owner.
    case restore(n: UInt32)
    /// "Allow" or "Deny" of an approval card.
    case answer(requestID: String, allow: Bool)
    /// Card A38. A button of an approval card of part 5. Its owner sends
    /// `answer_approval` with the decision, or with `choice_id` and the
    /// kind of the choice.
    case choose(requestID: String, answer: ApprovalAnswer)
    /// Card A41. A button under a notice (the ID of the `.notice` row).
    case notice(rowID: String, NoticeButtonAction)
    /// A button of the card of an engine question (CONTRACTS-4.md 11.5):
    /// the option of the request that it names.
    case decide(requestID: String, option: BNApprovalOption)
    /// A click on the row of a nested run: the nested chat to open.
    case openChat(String)
    /// Card A1201. The head of the steps of a start that runs: the owner
    /// opens or closes them. Its owner keeps the choice in the app's
    /// settings, for the next starts (CONTRACTS-12.md 8.4).
    case startSteps(open: Bool)
    /// Card A1201. "MCP servers…" of the cause of a slow start: Settings at
    /// the Agents page, for the host of the chat (CONTRACTS-12.md 8.6).
    case mcpServers
    /// Card A1205. "Full log" of the open steps of a start (CONTRACTS-12.md
    /// 10.5 point 3): the newest Claude debug file of the chat, opened as the
    /// page "Files and logs" opens it. Bound to the host and the chat that
    /// the list was drawn for; `start` is the `StartRow.key` of the steps
    /// clicked, where "No log for this start" shows.
    case fullLog(hostID: String, chatID: String, start: String)
}

/// The identifiers of the views of the list: `view.identifier?.rawValue`.
public enum ChatListID {
    /// The `NSTableView`.
    public static let table = "chat.table"
    /// The text of an empty chat.
    public static let empty = "chat.empty"
    /// The cell view of a row (`ChatRow.id`): what the table shows for it.
    public static func row(_ id: String) -> String { "chat.row.\(id)" }
    /// "Restore to here" of a `.user` row.
    public static func restore(_ id: String) -> String { "chat.restore.\(id)" }
    /// "Copy" of a `.text` row with a code block.
    public static func copy(_ id: String) -> String { "chat.copy.\(id)" }
    /// Card A41. The button at `index` under a `.notice` row: an `NSControl`.
    public static func noticeButton(_ id: String, _ index: Int) -> String { "chat.noticeButton.\(id).\(index)" }
    /// Card A41. The text of a `.notice` row with buttons: an `NSTextView`.
    public static func noticeText(_ id: String) -> String { "chat.noticeText.\(id)" }
    /// Card A912. The title of an empty chat in the web's look.
    public static let emptyTitle = "chat.emptyTitle"
}

/// What one `applyPending` did to the table, as the IDs of the rows.
public struct ChatListChange: Equatable, Sendable {
    /// Rows that the table did not have. The first time: every row.
    public var inserted: [String] = []
    /// Rows that the table had and that are gone.
    public var removed: [String] = []
    /// Rows that stayed and were drawn again: their value changed, or a key
    /// of `expanded` or `host` changed for them.
    public var reloaded: [String] = []

    public init(inserted: [String] = [], removed: [String] = [], reloaded: [String] = []) {
        self.inserted = inserted
        self.removed = removed
        self.reloaded = reloaded
    }
}

/// The list of a chat.
///
/// **The parts.** The view is filled by an `NSScrollView` with `Theme.Color.bg`
/// behind, no border, a vertical scroller of the overlay style that hides
/// by itself, and no horizontal one. Its document is `tableView`: view
/// based, one column as wide as the view, no header, no selection, no grid,
/// `intercellSpacing` zero, `usesAutomaticRowHeights` false, the identifier
/// `ChatListID.table`. The content insets of the scroll view are
/// `Theme.Chat.topPadding` at the top and `Theme.Chat.bottomPadding` at the
/// bottom, set by hand. The view lays out with no window on the screen.
///
/// **The column.** The content of every row is in one column in the middle
/// of the view: `min(Theme.Chat.columnWidth, width of the view)` wide, with
/// `Theme.Chat.sidePadding` inside it at each side. So at 1512 points the
/// content starts at x 432 and is 648 wide. Nothing is drawn outside it.
///
/// **A table row** is one `ChatRow`. Its cell view has the identifier
/// `ChatListID.row(row.id)`. Its height is the gap above it plus the height
/// of its content, and the content is at the bottom of the row. The gap of
/// `row.gapAbove`: `.none` 0, `.message` `gapMessage`, `.block` `gapBlock`,
/// `.paragraph` `gapParagraph`, `.listItem` `gapListItem`.
///
/// **Heights** are cached by row ID, width and the value of the row. Only
/// the rows on the screen are measured. A row that was never on the screen
/// has an estimated height. A new width measures the rows on the screen
/// again.
///
/// **Text.** Every text of the chat can be selected and copied: it is an
/// `NSTextView` that is not editable, draws no background, and has a line
/// fragment padding of 0 and no inset. Its paragraph style sets the line
/// height of `Theme.Chat` as the minimum and the maximum line height. The
/// inline runs of a block (`InlineRun`):
/// - `.bold`: the weight `boldWeight`, in `Theme.Color.text`.
/// - `.italic`: the italic font.
/// - `.code`: `Theme.Font.mono(codeSize)`, in `text`, with `codeBackground`
///   behind it in a shape with corners of `codeRadius`, as high as the line
///   of the code font plus `codePaddingY` above and under, and centered on
///   the text. The text view draws it in `drawBackground(in:)` around the
///   baseline of each run marked `inlineCodeKey`, so it sits behind the text
///   on the line. The space at the sides of the design is left out.
/// - `.strike`: a line through it.
/// - `link`, when `URL(string:)` takes it and the scheme of the URL is
///   `http`, `https` or `mailto` (in any case of letters): the attribute
///   `.link` with that `URL`, the attribute `.toolTip` with the whole URL
///   as text, the color `text`, and a single line under it in
///   `linkUnderline` (set `linkTextAttributes` of the text view). Every
///   other URL (`file:`, `javascript:`, the scheme of an app, a relative
///   URL) is plain text with no web link: the list checks this again,
///   whatever made the row.
///
///   The delegate of each text view answers
///   `textView(_:clickedOnLink:at:)` with true, always, so AppKit never
///   opens a link by itself. It sends `.openLink(url)` when the link is a
///   `URL` of one of the three schemes. A3129 routes a known file separately
///   as a `ChatFileReference` to the workspace editor.
///
/// A label of one line is as wide as its `fittingSize`: its
/// `intrinsicContentSize` is some points too narrow, and the text is then cut.
///
/// **The look of each row.**
/// - `.user`: a bubble on `raised` at the right, at most `bubbleMaxShare`
///   of the row wide, corners of `bubbleRadius`, `bubblePaddingX` and
///   `bubblePaddingY` inside; under it, `userTimeTop` lower, the time in
///   `userTimeSize`, `mute`, `userTimeRight` from the right, on a line
///   `userTimeLineHeight` high. In the bubble, the
///   blocks in `Theme.Font.ui(userTextSize, userTextWeight)`, in `text`,
///   centered in each line of height `userTextLineHeight` with inline code of
///   `userCodeSize`. Its blocks are drawn as the blocks of a text of the
///   agent are, with `gapParagraph` between two blocks and `gapListItem`
///   between two list items. A verified Data chip of this visit goes above
///   the blocks. Under the blocks, when it has ordinary attachments:
///   `chipsSpace`, then one chip for each, from the left, `chipGap` apart. A
///   chip that does not fit starts a new line `chipGap` lower. A chip is
///   `chipHeight` high with corners of `chipRadius`, `raised` behind,
///   `chipPaddingX` at each side, an SF Symbol of `chipIcon` in `soft`
///   (`photo` when the media type starts with "image/", else `doc`),
///   `chipInnerGap`, and the name (`chipNameSize`, `body`, sized to its own
///   text up to `chipNameMaxWidth` wide, cut with "…" in the middle when it
///   is longer).
///
///   **"Restore to here"**: when `restorePoint` is not `nil`, a button
///   without a border on the time's line, `turnEndGap` before the time,
///   with that title in `userTimeSize`, `mute` (`text` while the pointer is over it), and
///   the identifier `ChatListID.restore(row.id)`. A click sends
///   `.restore(n: restorePoint)`. Its `alphaValue` is 1 while the pointer
///   is over the row and 0 else. It is never hidden, so a click of a test
///   and VoiceOver reach it. With no restore point there is no such button.
/// - `.text`, by its block:
///   - `.paragraph`: `Theme.Font.ui(textSize)`, in `body`, line height
///     `textLineHeight`.
///   - `.heading`: `heading1Size` for level 1, `heading2Size` for level 2,
///     `heading3Size` for every other level, `headingWeight`, in `text`.
///     The line height is the size times `headingLineHeightFactor`.
///   - `.listItem`: the mark, in `faint`, starts at `depth` times
///     `listLevelIndent`: "•" for a bullet, "<ordinal>." for a number, in
///     the font of the text, on its first line. The text is as a paragraph
///     and starts `listIndent` after the start of the mark.
///   - `.quote`: a bar of `quoteBarWidth` in `line` at the left, as high as
///     the text. The text is as a paragraph, in `soft`, `quoteIndent` from
///     the left.
///   - `.code`: a box with `surface` behind, a border of 1 in `line` and
///     corners of `codeBlockRadius`. Its head is `codeBlockHeadHeight`
///     high: the language at the left (`Theme.Font.mono(codeBlockHeadSize)`,
///     `mute`, nothing when it is empty) and the button "Copy" at the right
///     (the same font and color, no border, the identifier
///     `ChatListID.copy(row.id)`), both `codeBlockPaddingX` from the edge.
///     Under the head a line of 1 in `line`. Then the code in
///     `Theme.Font.mono(codeBlockSize)`, in `body`, line height
///     `codeBlockLineHeight`, with `codeBlockPaddingX` at the sides and
///     `codeBlockPaddingY` above and under. A line of code never wraps: the
///     code scrolls sideways inside its box, with no scroller shown. So the
///     row is `codeBlockHeadHeight` + 1 + 2 times `codeBlockPaddingY` + the
///     count of lines times `codeBlockLineHeight` high, plus 2 for the
///     border. "Copy" clears `pasteboard` and puts the code on it as a
///     string. It sends no action. Its title is "Copied" for 1.5 seconds
///     after a click.
///   - `.table`: a grid with a border of 1 in `line`, corners of
///     `tableRadius`, and lines of 1 in `line` between its rows and its
///     columns. A cell is `Theme.Font.ui(tableTextSize)` on one line of the
///     height `tableLineHeight`, with `tableCellPadding` at each side and
///     half of it above and under. The head is semibold in `text`, the
///     other rows are `body`. A column is as wide as its widest cell. A
///     table that is wider than the column scrolls sideways inside its row.
///   - `.rule`: a line of `ruleHeight` in `line` across the column, with
///     `ruleSpace` above and under it.
/// - `.turnEnd`: one line of the height `turnEndLineHeight`, in
///   `turnEndSize`, digits of one width, in `mute`: one sentence of the
///   model, the time and the duration ("Opus 5.5 at 2:15 PM, worked for
///   48s"), then the status, in `del` when `isError`. Empty parts are left
///   out. Card A925: a line wider than the column is cut with "…" at its
///   end, with the whole line as its tooltip.
/// - `.notice`: its text in `noticeSize`, line height `noticeLineHeight`:
///   `info` and every unknown level in `mute`, `warning` in `amber`, `error`
///   in `del`. A notice with a `nestedRun` is a `NestedRunRowView` instead,
///   `approvalDetailHeight` high; its click sends `.openChat(chatID)`.
///   **Card A41.** A notice whose `action` is not empty also has buttons:
///   its text is an `NSTextView` with the identifier
///   `ChatListID.noticeText(row.id)` (as above), then, unless
///   `keptNotices` holds the ID of the row, `noticeButtonsTop` under the
///   text, one button for each of `NoticeActions.buttons(action:subject:
///   text:context:)` with `noticeContext`, in order, from the left,
///   `noticeButtonGap` apart (a button that would reach past the right
///   edge of the column starts a new row, `noticeButtonGap` under).
///   A button has the identifier `ChatListID.noticeButton(row.id, index)`,
///   is `noticeButtonHeight` high with corners of `noticeButtonRadius` and
///   `noticeButtonPaddingX` at each side of its title (card A925: less in
///   a column narrower than that, down to none), in
///   `Theme.Font.ui(noticeButtonSize, .medium)`, never cut; the first one
///   has `Theme.Color.text` behind and its title in `bg`, the others
///   `raised` behind and their title in `text`. A click sends
///   `.notice(rowID: row.id, button.action)`. So the row is the height of
///   its text + `noticeButtonsTop` + the rows of buttons times
///   `noticeButtonHeight` + (rows - 1) times `noticeButtonGap`; with the
///   ID in `keptNotices`, or with no button, the height of its text.
/// - `.restored`: its text, as a notice of the level `info`.
/// - `.working`: a row of the height `workingLineHeight`: an arc of
///   `workingDot` in `soft` that turns once in 1.6 seconds (still when the
///   person asked for less motion), `workingGap`, the text in
///   `workingSize`, `soft`. Card A1201: a row with a `start` is the view
///   and the height of `StartStepsView`. It is open while the start runs
///   when `settings` says so (`ChatSettings.opensStartSteps`), and once it
///   ended when `expanded` holds the ID of the row. A change of that
///   setting draws those rows again, and only them.
/// - `.tools`, `.reasoning`, `.approval`: the view and the height that
///   `ChatBlockViews` gives for the row, the content width, `expanded` and
///   `host`. Its actions go to `onAction` as they are.
///
/// **The Chat page (card A939).** `settings` changes the rows: with "What
/// the agent thought" off, no `.reasoning` row is in the table; with "Open
/// tool groups" on, a group is open unless `expanded` holds its ID (a
/// click closes it, as the web's `openTools.has(id) !== toolsOpen`); with
/// "Times and durations" off, a `.user` row has no time (its line stays
/// for "Restore to here", at the right, when it has one), and a
/// `.turnEnd` row shows its status alone, or is not in the table when it
/// has none. A row that is not in the table gives its gap to the next one
/// when that is larger (`.none` the largest, then `.message`, `.block`,
/// `.paragraph`, `.listItem`), so the rows keep their spaces. A change of
/// `settings` measures and draws the rows again once, at once, and keeps
/// the place of the scroll as `applyPending` does.
///
/// **A stream.** `setRows` only keeps the rows. `applyPending` puts them in
/// the table, and the list calls it one time for each display frame while
/// rows wait. So a text that changes many times in one frame is drawn one
/// time.
///
/// **The bottom.** The list is "at the bottom" when the end of its content
/// is at most `Theme.Chat.stickDistance` under the visible part. When it is
/// at the bottom before an `applyPending`, it is at the bottom after it:
/// new rows and a row that grows push the content up. When the owner
/// scrolled up, nothing moves under his eyes: the first row on the screen
/// stays where it is, also when rows are added above it. The first rows of
/// a list that had none are shown from the bottom.
@MainActor
public final class ChatListView: NSView {
    /// Every click and every wish of the list. Never called from `setRows`
    /// or from a setter, except for `.loadOlder`.
    public var onAction: (@MainActor (ChatListAction) -> Void)?

    var onFileReference: ((ChatFileReference) -> Void)?
    var onArtifact: ((ChatArtifactReference, String) -> Void)?
    private let fileViews = NSHashTable<ChatTextView>.weakObjects()
    var fileListing: ChatFileListing? {
        didSet {
            guard oldValue !== fileListing else { return }
            for view in fileViews.allObjects { _ = view.updateFileLinks(fileListing) }
            guard look.notion else { return }
            let changed = IndexSet(tableRows.indices.filter { index in
                let row = tableRows[index]
                return heightCache[cacheKey(row.id)] != nil && row.fileGlyphsChanged(from: oldValue, to: fileListing)
            })
            guard !changed.isEmpty else { return }
            preservingFileSelection {
                let bottom = isAtBottom
                let anchor = currentAnchor()
                for index in changed { heightCache.removeValue(forKey: cacheKey(tableRows[index].id)) }
                table.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integer: 0))
                noteHeights(changed)
                layoutSubtreeIfNeeded()
                if bottom { scrollToBottomStable() } else if let anchor { restoreAnchor(anchor) }
            }
        }
    }

    /// Remember the selected passage within its row, including when a
    /// message contains two identical paragraphs. No range survives a text change.
    private func preservingFileSelection(_ update: () -> Void) {
        func texts(_ root: NSView) -> [ChatTextView] {
            if let text = root as? ChatTextView { return [text] }
            return root.subviews.flatMap { texts($0) }
        }
        func rowTexts(_ index: Int) -> [ChatTextView] {
            guard let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) else { return [] }
            return texts(cell)
        }
        let selection = fileViews.allObjects.compactMap { view -> (Int, String, Int, ChatTextView, [NSValue], Bool)? in
            let focused = window?.firstResponder === view
            guard focused || view.selectedRange().length > 0, view.isDescendant(of: table) else { return nil }
            let index = table.row(for: view)
            guard tableRows.indices.contains(index), let block = rowTexts(index).firstIndex(of: view) else { return nil }
            return (index, tableRows[index].id, block, view, view.selectedRanges, focused)
        }
        update()
        for (index, id, block, old, ranges, focused) in selection where tableRows.indices.contains(index) && tableRows[index].id == id {
            let views = rowTexts(index)
            guard views.indices.contains(block) else { continue }
            let view = views[block]
            guard view !== old, view.string.utf8.elementsEqual(old.string.utf8) else { continue }
            if focused { window?.makeFirstResponder(view) }
            view.selectedRanges = ranges
        }
    }

    /// Where "Copy" of a code block puts the code. A test gives its own.
    public var pasteboard: NSPasteboard = .general

    /// Card A924. A press of the mouse on the table, on a row or under
    /// the rows, before the table handles it: the pane of this list makes
    /// its chat the chat in front.
    var onPress: (@MainActor () -> Void)? {
        didSet { table.onMouseDown = onPress }
    }

    /// The machine of the chat, for the approval cards. A new value reloads
    /// every `.approval` row at the next `applyPending`.
    public var host: HostChip? {
        get { currentHost }
        set {
            guard newValue != currentHost else { return }
            if newValue?.id != currentHost?.id {
                pendingDecisions = [:]
                pendingArtifacts = [:]
                pendingDataChips = [:]
            }
            currentHost = newValue
            hostDirty = true
            // Card A945d: on the screen, only a frame applies it.
            scheduleFrame()
        }
    }

    /// Card A1205. The chat of the list: with `host`, the open steps of a
    /// start show "Full log", which sends `.fullLog` for that host and chat.
    /// `nil`, or no `host`: no link. A new value draws the steps of each
    /// start again at the next `applyPending`, as a new `host` does.
    var chatID: String? {
        get { currentChatID }
        set {
            guard newValue != currentChatID else { return }
            pendingDecisions = [:]
            pendingArtifacts = [:]
            pendingDataChips = [:]
            currentChatID = newValue
            foldedLiveReasoningID = nil
            chatChanged = true
            if tableRows.isEmpty { needsLayout = true }
            hostDirty = true
            scheduleFrame()
        }
    }

    /// Card A945b. Not `nil`: the workspace of the chat moves or moved, and
    /// takes nothing from the app (CONTRACTS-8.md 7.12). The buttons that
    /// would send to the host are off, with this reason as their tooltip:
    /// those of the approval cards (`ChatBlockViews.makeView`), those under
    /// a notice that send (`NoticeButtonAction.sendsForTheWorkspace`), and
    /// "Restore to here". A new value draws those rows again at the next
    /// frame (card A945d), with the heights they had: they are the same.
    public var offReason: String? {
        get { currentOffReason }
        set {
            guard newValue != currentOffReason else { return }
            currentOffReason = newValue
            offDirty = true
            scheduleFrame()
        }
    }

    /// Card A41. What the buttons under a notice need to know of the chat.
    /// A new value reloads every `.notice` row with an action at the next
    /// `applyPending`.
    public var noticeContext: NoticeContext {
        get { currentNoticeContext }
        set {
            guard newValue != currentNoticeContext else { return }
            currentNoticeContext = newValue
            noticeDirty = true
            scheduleFrame()
        }
    }

    /// Card A41. The IDs of the `.notice` rows whose buttons are hidden
    /// ("Keep it" of `nested_repo`). Its owner keeps the set. A new value
    /// reloads the rows that changed at the next `applyPending`.
    public var keptNotices: Set<String> {
        get { currentKept }
        set {
            guard newValue != currentKept else { return }
            keptDirty.formUnion(newValue.symmetricDifference(currentKept))
            currentKept = newValue
            scheduleFrame()
        }
    }

    /// The text of a chat with no row, for example "New chat in ~/code/web.
    /// Ask for a change." It has the identifier `ChatListID.empty`, is in
    /// `Theme.Font.ui(Theme.Chat.emptySize)`, `mute`, centered in the
    /// column, `emptyTitleGap` under the web's title "What should we
    /// change?" (`ChatListID.emptyTitle`); the two lines sit in the middle
    /// of the list above `bottomPadding`. Both are hidden while the list
    /// has a row.
    public var emptyText: String {
        get { emptyLabel.stringValue }
        set {
            guard newValue != emptyLabel.stringValue else { return }
            emptyLabel.stringValue = newValue
            updateEmptyVisibility()
            needsLayout = true
        }
    }

    /// What is open. The keys: the ID of a `.tools` row (the group is open;
    /// closed while `settings` opens tool groups, card A939),
    /// `<item id>#output` (the output of that tool line is open),
    /// `<item id>#all` (that output shows all its lines), the ID of a
    /// `.reasoning` row (its text is open). The list never changes the set:
    /// a click sends `.toggle(key)`, and the owner sets the new set. Card
    /// A1201: the ID of the folded line of a start (its steps show), and
    /// `start-<start_id>#mcp.<status>`: the group `failed` or `needs_auth`
    /// of its servers is open (closed at first), any other group is closed
    /// (open at first). Card A1205: `start-<start_id>#nolog`: its "Full log"
    /// found no log, and says so beside the link.
    ///
    /// A new value reloads, at the next `applyPending`, the rows of each key
    /// that was added or removed: the row with that ID, or the `.tools` row
    /// with a line whose ID is the part of the key before "#".
    public var expanded: Set<String> {
        get { currentExpanded }
        set {
            guard newValue != currentExpanded else { return }
            expandDirty.formUnion(newValue.symmetricDifference(currentExpanded))
            currentExpanded = newValue
            scheduleFrame()
        }
    }

    /// Card A3002 (CONTRACTS-30.md 10.3 rule 4). The list is a thread of
    /// Chief: a wake (a prompt of Bastion with an event on each line) is
    /// drawn folded to its first event, with the count of the others, and
    /// opens on a click (`expanded` holds the ID of its row). A new value
    /// draws every row again at the next `applyPending`.
    var foldsWakes = false {
        didSet {
            guard foldsWakes != oldValue else { return }
            lookDirty = true
            heightCache.removeAll()
            scheduleFrame()
        }
    }

    /// The history of the chat replays, or its stream has not answered yet:
    /// with no row, the list shows nothing rather than the words of an
    /// empty chat.
    public var isCatchingUp = false {
        didSet { if isCatchingUp != oldValue { updateEmptyVisibility() } }
    }

    /// Card A951. The values of the Appearance page whose chat text size the
    /// rows take, at its change, never at each draw. A test gives values of
    /// its own.
    var appearanceSettings: AppearanceSettings {
        didSet {
            guard appearanceSettings !== oldValue else { return }
            NotificationCenter.default.removeObserver(self, name: AppearanceSettings.chatSizeDidChange, object: oldValue)
            NotificationCenter.default.addObserver(
                self, selector: #selector(settingsChanged(_:)), name: AppearanceSettings.chatSizeDidChange, object: appearanceSettings)
            applySettings()
            emptyLayoutChanged()
        }
    }

    /// Card A939. The values of the Chat page that change the rows (see "The
    /// Chat page" above). A test gives a store of its own.
    var settings: ChatSettings {
        didSet {
            guard settings !== oldValue else { return }
            NotificationCenter.default.removeObserver(self, name: ChatSettings.didChange, object: oldValue)
            NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)), name: ChatSettings.didChange, object: settings)
            applySettings()
        }
    }

    /// The table, for tests. Its rows are those of the last `applyPending`.
    public var tableView: NSTableView { table }

    /// Card A1201. Called after an `applyPending` that inserted rows, with
    /// the rows of the table: its owner ends the signpost `firstRow` there.
    var onRowsApplied: (@MainActor ([ChatRow]) -> Void)?

    /// What the last `applyPending` did. A test hook: it counts the rows
    /// that were drawn again.
    public private(set) var lastChange = ChatListChange()

    // MARK: - Private

    private let scroll = NSScrollView()
    private let table = ChatTableView()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("chat.column"))
    private let emptyLabel = NSTextField(labelWithString: "")
    private let emptyMachine = NSTextField(labelWithString: "")
    var emptyMachineName: String? {
        didSet {
            guard oldValue != emptyMachineName else { return }
            emptyMachine.stringValue = emptyMachineName.map { "On \($0)" } ?? ""
            emptyMachine.toolTip = emptyMachineName
            emptyMachine.isHidden = true
            needsLayout = true
        }
    }
    /// Card A912. The web's title of an empty chat, above `emptyText`.
    static let emptyTitle = "What should we change?"
    private let emptyTitleLabel = NSTextField(labelWithString: "")
    private let emptyMark = NSImageView()
    private var starterButtons: [ChatStarterButton] = []

    /// The rows of the last `setRows`: not in the table yet.
    private var pendingRows: [ChatRow] = []
    private var pendingDecisions = ChatApprovalOutcome.Groups()
    private var pendingArtifacts = ChatArtifactReference.Groups()
    private var pendingDataChips: [String: SentDataChip] = [:]
    /// The rows that the table shows.
    private var tableRows: [ChatRow] = []
    private var tableDecisions = ChatApprovalOutcome.Groups()
    private var tableArtifacts = ChatArtifactReference.Groups()
    private var tableDataChips: [String: SentDataChip] = [:]
    private var pendingHasOlder = false
    private var loadOlderSent = false
    private var didReload = false

    /// The cached height of a row, by its ID, the width and (card A951) the
    /// chat text size.
    private struct HeightKey: Hashable {
        var id: String
        var width: Int
        var size: CGFloat
    }
    private var heightCache: [HeightKey: CGFloat] = [:]

    private var currentHost: HostChip?
    private var currentChatID: String?
    private var chatChanged = false
    private let agentMark = ChatAgentMark()
    private var currentExpanded: Set<String> = []
    private var foldedLiveReasoningID: String?
    private var hostDirty = false
    private var currentOffReason: String?
    private var offDirty = false
    private var expandDirty: Set<String> = []
    private var currentNoticeContext = NoticeContext()
    private var currentKept: Set<String> = []
    private var noticeDirty = false
    private var keptDirty: Set<String> = []
    private var currentWidth: CGFloat = 0
    private var displayLink: CADisplayLink?
    /// A part that opens or closes: the rows that grow or shrink, frame by
    /// frame. The table's own animation slides rows while the scroll jumps;
    /// this one moves the heights, so the scroll and the rows stay together.
    private struct Toggle {
        var heights: [String: (from: CGFloat, to: CGFloat)] = [:]
        /// Rows that close keep their open view until the end: it is cut
        /// from the bottom, as a curtain.
        var closing: Set<String> = []
        var start: CFTimeInterval = 0
        var phase: CGFloat = 0

        func height(_ id: String) -> CGFloat? {
            heights[id].map { $0.from + ($0.to - $0.from) * phase }
        }
    }
    private var toggle: Toggle?
    private var toggleLink: CADisplayLink?
    /// The owner clicked a part open or closed since the last `applyPending`.
    private var clickedToggle = false
    /// Card A939. What `settings` said at its last change: read here, never at each draw.
    private var look: RowLook
    /// The rows that stay are drawn again at the next `applyPending`: `look` changed.
    private var lookDirty = false
    /// Card A1201. Only the open state of the steps that run changed: their
    /// rows alone are drawn again.
    private var startDirty = false

    public init() {
        settings = .shared
        appearanceSettings = .current
        look = RowLook(.shared, .current)
        super.init(frame: .zero)
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)), name: ChatSettings.didChange, object: settings)
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)), name: AppearanceSettings.chatSizeDidChange, object: appearanceSettings)
        scroll.drawsBackground = true
        scroll.backgroundColor = Theme.Color.bg
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: Theme.Chat.topPadding, left: 0, bottom: Theme.Chat.bottomPadding, right: 0)

        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.style = .plain
        table.headerView = nil
        table.allowsColumnReordering = false
        table.allowsColumnResizing = false
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.usesAutomaticRowHeights = false
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.backgroundColor = .clear
        table.gridStyleMask = []
        table.focusRingType = .none
        table.identifier = NSUserInterfaceItemIdentifier(ChatListID.table)
        table.delegate = self
        table.dataSource = self
        scroll.documentView = table
        addSubview(scroll)

        emptyLabel.identifier = NSUserInterfaceItemIdentifier(ChatListID.empty)
        emptyLabel.font = Theme.Font.ui(Theme.Chat.emptySize)
        emptyLabel.textColor = Theme.Color.mute
        emptyLabel.alignment = .center
        emptyLabel.maximumNumberOfLines = 1
        emptyLabel.lineBreakMode = .byClipping
        emptyLabel.isEditable = false
        emptyLabel.isSelectable = false
        emptyLabel.isBezeled = false
        emptyLabel.drawsBackground = false
        emptyLabel.cell?.usesSingleLineMode = true
        addSubview(emptyLabel)
        emptyMachine.identifier = NSUserInterfaceItemIdentifier("chat.empty.machine")
        emptyMachine.isHidden = true
        emptyMachine.maximumNumberOfLines = 1
        emptyMachine.lineBreakMode = .byTruncatingMiddle
        addSubview(emptyMachine)
        emptyTitleLabel.identifier = NSUserInterfaceItemIdentifier(ChatListID.emptyTitle)
        emptyTitleLabel.alignment = .center
        emptyTitleLabel.maximumNumberOfLines = 1
        emptyTitleLabel.lineBreakMode = .byClipping
        emptyTitleLabel.drawsBackground = false
        addSubview(emptyTitleLabel)
        emptyMark.isHidden = true
        emptyMark.setAccessibilityElement(false)
        addSubview(emptyMark)
        NotificationCenter.default.addObserver(self, selector: #selector(emptyLayoutChanged), name: AppearanceSettings.layoutDidChange, object: nil)
        applyEmptyTitle()
    }

    @objc private func emptyLayoutChanged() {
        applySettings()
        applyEmptyTitle()
        needsLayout = true
    }

    /// The title in the web's face: medium, a little tighter (612).
    private func applyEmptyTitle() {
        let size = Theme.Chat.emptyTitleSize
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = appearanceSettings.layout == .notion ? .left : .center
        emptyLabel.alignment = paragraph.alignment
        emptyMachine.alignment = paragraph.alignment
        emptyMachine.font = Theme.Font.ui(Theme.Chat.emptySize)
        emptyMachine.textColor = Theme.Color.mute
        emptyTitleLabel.alignment = paragraph.alignment
        emptyTitleLabel.attributedStringValue = NSAttributedString(string: Self.emptyTitle, attributes: [
            .font: Theme.Font.ui(size, Theme.Chat.emptyTitleWeight), .foregroundColor: Theme.Color.text, .kern: size * Theme.Chat.emptyTitleTracking,
            .paragraphStyle: paragraph,
        ])
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ChatListView is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func layout() {
        super.layout()
        scroll.frame = bounds
        let width = scroll.contentView.bounds.width
        if width > 0, width != currentWidth {
            widthChanged(width)
        }
        layoutEmpty()
    }

    // MARK: - The public moves

    /// Card A907. The colors of `Theme.Color` again, after a change of the
    /// theme. A row keeps the colors it was made with, so every row is made
    /// again: their heights and the place of the scroll stay.
    func applyColors() {
        scroll.backgroundColor = Theme.Color.bg
        emptyLabel.textColor = Theme.Color.mute
        applyEmptyTitle()
        for button in starterButtons { button.applyColors() }
        if tableRows.isEmpty { needsLayout = true }
        guard didReload else { return }
        table.reloadData()
    }

    /// The new rows of the chat. They are kept until the next display
    /// frame, or the next `applyPending`: nothing is drawn here.
    ///
    /// - Parameter hasOlder: `ChatState.hasOlder`. While it is true and the
    ///   top row is on the screen after an `applyPending` or a scroll, the
    ///   list sends `.loadOlder`. It sends it one time, and again only after
    ///   an `applyPending` that inserted or removed a row.
    public func setRows(_ rows: [ChatRow], hasOlder: Bool) {
        queueRows(rows, hasOlder: hasOlder, decisions: [:])
    }

    func clearDataChips() {
        guard !pendingDataChips.isEmpty else { return }
        pendingDataChips = [:]
        scheduleFrame()
    }

    func setRows(_ rows: [ChatRow], hasOlder: Bool, state: ChatState, chat: ShownChat, artifacts: ChatArtifactReference.Groups = [:],
                 dataChips: [String: SentDataChip] = [:]) {
        let matches = currentChatID == chat.chatID && (currentHost == nil || currentHost?.id == chat.hostID)
        queueRows(rows, hasOlder: hasOlder, decisions: matches ? ChatApprovalOutcome.groups(rows, state: state, chat: chat) : [:],
                  artifacts: matches ? artifacts : [:], dataChips: matches ? dataChips : [:])
    }

    private func queueRows(_ rows: [ChatRow], hasOlder: Bool, decisions: ChatApprovalOutcome.Groups,
                           artifacts: ChatArtifactReference.Groups = [:], dataChips: [String: SentDataChip] = [:]) {
        pendingRows = rows
        pendingDecisions = decisions
        pendingArtifacts = artifacts
        pendingDataChips = dataChips
        pendingHasOlder = hasOlder
        // Card A945d: also a row that keeps its ID and changes (a streamed
        // answer, a tool that ends): on the screen, only a frame applies it.
        // A frame already asked for applies them all: no need to compare.
        if displayLink == nil, pendingDecisions != tableDecisions || pendingArtifacts != tableArtifacts
            || pendingDataChips != tableDataChips || shown(rows) != tableRows {
            scheduleFrame()
        }
    }

    /// Card A939. A change of the Chat page: the rows that it hides or shows
    /// go out or come in, and every row is measured and drawn again, now.
    @objc private func settingsChanged(_ note: Notification) {
        applySettings()
    }

    private func applySettings() {
        let now = RowLook(settings, appearanceSettings)
        guard now != look else { return }
        var before = look
        before.opensStartSteps = now.opensStartSteps
        look = now
        // Card A1201: only the steps that run open or close.
        if before == now {
            startDirty = true
            guard didReload else { return }
            applyPending()
            return
        }
        heightCache.removeAll()
        lookDirty = true
        guard didReload else { return }
        if before.notion || now.notion {
            preservingFileSelection { applyPending() }
        } else {
            applyPending()
        }
    }

    /// Puts the rows of the last `setRows` in the table now, and reloads
    /// the rows that a new `expanded` or `host` marked. The display frame
    /// calls it. A test calls it after `setRows`.
    ///
    /// The rows are compared by ID with those in the table: a row with a new
    /// ID is inserted, a row whose ID is gone is removed, and a row whose
    /// value is not equal to the one in the table is reloaded with its new
    /// height. Every other row is not touched. Only the first call that has
    /// rows uses `reloadData`. `lastChange` then says what was done. With
    /// nothing to do it is empty.
    public func applyPending() {
        invalidateFrame()

        let oldRows = tableRows
        let newRows = shown(pendingRows)
        if foldedLiveReasoningID != pendingRows.last?.liveSummaryID { foldedLiveReasoningID = nil }
        let wasAtBottom = isAtBottom
        let anchor = currentAnchor()
        let oldDecisions = tableDecisions
        tableDecisions = pendingDecisions
        let oldArtifacts = tableArtifacts
        tableArtifacts = pendingArtifacts
        let oldDataChips = tableDataChips
        tableDataChips = pendingDataChips

        var change = ChatListChange()
        /// The rows of a part that the owner opened or closed in this pass.
        var toggleIDs = Set<String>()
        var fadeIn = false
        var arrivals = IndexSet()
        let clicked = clickedToggle
        clickedToggle = false

        if !didReload, !newRows.isEmpty {
            didReload = true
            tableRows = newRows
            table.reloadData()
            change.inserted = newRows.map(\.id)
            // The rows of a chat that opens come all at once, in a fade.
            fadeIn = window != nil && Motion.moves
        } else if !didReload {
            tableRows = []
        } else {
            let oldIDs = oldRows.map(\.id)
            let oldIndex = Dictionary(uniqueKeysWithValues: oldIDs.enumerated().map { ($1, $0) })
            let newIDSet = Set(newRows.map(\.id))

            var removed = IndexSet()
            for (i, id) in oldIDs.enumerated() where !newIDSet.contains(id) { removed.insert(i) }
            var inserted = IndexSet()
            for (i, row) in newRows.enumerated() where oldIndex[row.id] == nil { inserted.insert(i) }

            // A late summary can split a group again under its original ID.
            for i in removed {
                heightCache.removeValue(forKey: cacheKey(oldRows[i].id))
            }
            if !inserted.isEmpty, wasAtBottom, !lookDirty, !chatChanged, !isCatchingUp, window != nil, Motion.moves,
               let lastKept = newRows.lastIndex(where: { oldIndex[$0.id] != nil && $0.id != "working" }) {
                for i in inserted where i > lastKept { arrivals.insert(i) }
            }
            tableRows = newRows
            if !removed.isEmpty { table.removeRows(at: removed, withAnimation: []) }
            if !inserted.isEmpty { table.insertRows(at: inserted, withAnimation: []) }

            var reloadIDs = Set<String>()
            if oldRows.last?.liveSummaryID != newRows.last?.liveSummaryID {
                if let id = oldRows.last?.liveSummaryID, newIDSet.contains(id) { reloadIDs.insert(id) }
                if let id = newRows.last?.liveSummaryID, oldIndex[id] != nil { reloadIDs.insert(id) }
            }
            if lookDirty { reloadIDs.formUnion(newRows.map(\.id)) }
            if startDirty {
                for row in newRows { if case .working(let working) = row, working.start?.done == false { reloadIDs.insert(row.id) } }
            }
            for key in expandDirty { toggleIDs.formUnion(affectedIDs(for: key, in: newRows).filter { oldIndex[$0] != nil }) }
            reloadIDs.formUnion(toggleIDs)
            if hostDirty {
                reloadIDs.formUnion(tableDecisions.keys)
                for row in newRows {
                    switch row {
                    case .approval(let a): reloadIDs.insert(a.id)
                    // Card A1205: the "Full log" of a start carries its host and chat.
                    case .working(let working) where working.start != nil: reloadIDs.insert(working.id)
                    default: break
                    }
                }
            }
            // Card A945d: the off state changes the buttons, not the heights:
            // those rows are drawn again with the heights they had.
            var drawIDs = Set<String>()
            if chatChanged {
                for row in newRows {
                    switch row {
                    case .turnEnd where look.showsTimes: drawIDs.insert(row.id)
                    case .working(let work) where work.start == nil && work.retry == nil: drawIDs.insert(row.id)
                    default: break
                    }
                }
            }
            if offDirty {
                for row in newRows {
                    switch row {
                    case .approval: drawIDs.insert(row.id)
                    case .notice(let notice) where !notice.action.isEmpty: drawIDs.insert(row.id)
                    case .user(let user) where user.restorePoint != nil: drawIDs.insert(row.id)
                    default: break
                    }
                }
            }
            var valueChanged = Set<String>()
            for row in newRows {
                if let oldI = oldIndex[row.id], oldRows[oldI] != row || oldDecisions[row.id] != tableDecisions[row.id]
                    || oldArtifacts[row.id] != tableArtifacts[row.id] || oldDataChips[row.id] != tableDataChips[row.id] {
                    reloadIDs.insert(row.id)
                    valueChanged.insert(row.id)
                }
                if case .notice(let notice) = row, !notice.action.isEmpty, noticeDirty || keptDirty.contains(row.id) {
                    reloadIDs.insert(row.id)
                }
            }

            var reload = IndexSet()
            if !reloadIDs.isEmpty {
                // A part that opens or closes grows or shrinks from the height on the screen.
                var onScreen: [String: CGFloat] = [:]
                for id in toggleIDs { onScreen[id] = toggle?.height(id) ?? heightCache[cacheKey(id)] }
                for (i, row) in newRows.enumerated() where reloadIDs.contains(row.id) { reload.insert(i) }
                // The heights at this width and size are the only ones kept (a new one empties the cache).
                for id in reloadIDs { heightCache.removeValue(forKey: cacheKey(id)) }
                if !toggleIDs.isEmpty { reload = startToggle(reload, from: onScreen, changed: valueChanged, clicked: clicked) }
                if !reload.isEmpty {
                    func reloadRows() {
                        table.reloadData(forRowIndexes: reload, columnIndexes: IndexSet(integer: 0))
                        clipToggledRows()
                        noteHeights(reload)
                    }
                    if oldArtifacts != tableArtifacts || oldDataChips != tableDataChips { preservingFileSelection(reloadRows) }
                    else { reloadRows() }
                }
            }
            drawIDs.subtract(reloadIDs)
            var draw = IndexSet()
            for (i, row) in newRows.enumerated() where drawIDs.contains(row.id) && oldIndex[row.id] != nil { draw.insert(i) }
            if !draw.isEmpty { table.reloadData(forRowIndexes: draw, columnIndexes: IndexSet(integer: 0)) }
            change.inserted = inserted.map { newRows[$0].id }
            change.removed = removed.map { oldRows[$0].id }
            change.reloaded = newRows.filter { (reloadIDs.contains($0.id) || drawIDs.contains($0.id)) && oldIndex[$0.id] != nil }.map(\.id)
        }

        expandDirty.removeAll()
        lookDirty = false
        startDirty = false
        hostDirty = false
        chatChanged = false
        offDirty = false
        noticeDirty = false
        keptDirty.removeAll()
        lastChange = change

        let structural = !(change.inserted.isEmpty && change.removed.isEmpty)
        if structural { loadOlderSent = false }

        updateEmptyVisibility()
        layoutSubtreeIfNeeded()

        // A part that the owner opened or closed stays under the pointer:
        // the list does not go to the end for it.
        if wasAtBottom && toggleIDs.isEmpty {
            scrollToBottomStable()
        } else if let anchor {
            restoreAnchor(anchor)
            _ = measureVisibleRows()
        } else {
            scrollToBottomStable()
        }

        _ = measureVisibleRows()
        for index in arrivals {
            guard let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ChatRowCell else { continue }
            cell.animateArrival()
        }
        maybeLoadOlder()
        if !change.inserted.isEmpty { onRowsApplied?(tableRows) }
        // On the layer only: the view is whole at once (a picture taken now has every row).
        if fadeIn, let layer = scroll.layer {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = Theme.Chat.fadeInDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "fadeIn")
        }
    }

    // MARK: - A part that opens or closes

    /// An action of a row, for the owner. A part that the owner opens or
    /// closes with the mouse moves at the next `applyPending`; one that
    /// code opens changes at once.
    private func send(_ action: ChatListAction) {
        // The click being handled now, in this list's window: `currentEvent`
        // keeps the last event long after it was handled.
        if case .toggle = action, let event = NSApp.currentEvent, event.type == .leftMouseDown || event.type == .leftMouseUp,
            event.window === window, ProcessInfo.processInfo.systemUptime - event.timestamp < 1
        {
            clickedToggle = true
        }
        onAction?(action)
    }

    /// The rows of `reload` that a part opened or closed in start to grow or
    /// shrink from `from`, their heights on the screen; a part still moving
    /// goes on from where it is. Returns the rows to make again now: a row
    /// that only closes keeps its open view until the end. With no motion
    /// (the owner's choice, no window, or a part opened by code, not by a
    /// click) the heights change at once.
    private func startToggle(_ reload: IndexSet, from: [String: CGFloat], changed: Set<String>, clicked: Bool) -> IndexSet {
        guard clicked, Motion.moves, window != nil else {
            endToggle()
            return reload
        }
        var next = Toggle(start: CACurrentMediaTime())
        if let running = toggle {
            for (id, height) in running.heights { next.heights[id] = (running.height(id) ?? height.to, height.to) }
            next.closing = running.closing
        }
        var now = reload
        for index in reload {
            let row = tableRows[index]
            guard let old = from[row.id] else { continue }
            let to = height(of: row)
            heightCache[cacheKey(row.id)] = to
            next.closing.remove(row.id)
            guard abs(to - old) >= 1 else {
                next.heights[row.id] = nil
                continue
            }
            next.heights[row.id] = (old, to)
            if to < old, !changed.contains(row.id) {
                next.closing.insert(row.id)
                now.remove(index)
            }
        }
        guard !next.heights.isEmpty else {
            endToggle()
            return now
        }
        toggle = next
        if toggleLink == nil {
            let link = displayLink(target: self, selector: #selector(toggleTick))
            link.add(to: .main, forMode: .common)
            toggleLink = link
        }
        return now
    }

    @objc private func toggleTick() {
        guard var running = toggle else { return endToggle() }
        let t = min(1, CGFloat((CACurrentMediaTime() - running.start) / Theme.Chat.toggleDuration))
        // Eased out: fast at the click, soft at the end.
        running.phase = 1 - pow(1 - t, 3)
        toggle = running
        clipToggledRows()
        noteHeights(toggleRows(running))
        if t >= 1 { endToggle() }
    }

    /// Ends the part that moves: its rows take their heights, and a row that
    /// closed takes its closed view.
    private func endToggle() {
        toggleLink?.invalidate()
        toggleLink = nil
        guard let done = toggle else { return }
        toggle = nil
        let rows = toggleRows(done)
        let closed = IndexSet(rows.filter { done.closing.contains(tableRows[$0].id) })
        if !closed.isEmpty { table.reloadData(forRowIndexes: closed, columnIndexes: IndexSet(integer: 0)) }
        noteHeights(rows)
        for index in rows { table.view(atColumn: 0, row: index, makeIfNecessary: false)?.clipsToBounds = false }
    }

    private func toggleRows(_ running: Toggle) -> IndexSet {
        IndexSet(tableRows.indices.filter { running.heights[tableRows[$0].id] != nil })
    }

    /// A row that moves cuts its view at its height: an open view in a row
    /// that grows or shrinks would draw over the rows under it.
    private func clipToggledRows() {
        guard let toggle else { return }
        for index in toggleRows(toggle) { table.view(atColumn: 0, row: index, makeIfNecessary: false)?.clipsToBounds = true }
    }

    /// Heights change at once. The table would slide its rows for 0.2 s by
    /// itself while the scroll jumps to the end: rows that wobble.
    private func noteHeights(_ rows: IndexSet) {
        guard !rows.isEmpty else { return }
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        table.noteHeightOfRows(withIndexesChanged: rows)
        NSAnimationContext.endGrouping()
    }

    /// True when the end of the content is at most
    /// `Theme.Chat.stickDistance` under the visible part, and when the list
    /// has no row.
    public var isAtBottom: Bool {
        guard !tableRows.isEmpty else { return true }
        let clip = scroll.contentView
        // The bottom content inset is part of the end (card A23 found it lost).
        let docHeight = table.frame.height + scroll.contentInsets.bottom
        let visible = clip.documentVisibleRect
        if docHeight + scroll.contentInsets.top <= clip.bounds.height + 2 { return true }
        return docHeight - visible.maxY <= Theme.Chat.stickDistance
    }

    /// Shows the end of the chat.
    public func scrollToBottom() {
        scrollToBottomStable()
    }

    /// Card A42. "Choose another checkpoint" (CONTRACTS-5.md 18.6): shows
    /// the message of the owner whose "Restore to here" restores the newest
    /// checkpoint before `n`; with none, the oldest one after `n`. False: no
    /// message in the table restores another checkpoint.
    @discardableResult
    public func showRestorePoint(near n: UInt32) -> Bool {
        var before: (index: Int, n: UInt32)?
        var after: (index: Int, n: UInt32)?
        for (index, row) in tableRows.enumerated() {
            guard case .user(let user) = row, let point = user.restorePoint, point != n else { continue }
            if point < n, before.map({ point > $0.n }) ?? true { before = (index, point) }
            if point > n, after.map({ point < $0.n }) ?? true { after = (index, point) }
        }
        guard let index = before?.index ?? after?.index else { return false }
        // The rows above it get their real heights as they come on the screen.
        for _ in 0..<12 {
            table.scrollRowToVisible(index)
            layoutSubtreeIfNeeded()
            if !measureVisibleRows() { break }
        }
        table.scrollRowToVisible(index)
        scroll.reflectScrolledClipView(scroll.contentView)
        return true
    }

    // MARK: - The table

    /// Card A945d. True while a display frame is asked for: on the screen,
    /// that frame applies what changed (`applyPending`). A test reads it.
    var isFrameScheduled: Bool { displayLink != nil }

    private func scheduleFrame() {
        guard displayLink == nil else { return }
        let link = displayLink(target: self, selector: #selector(frameTick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func invalidateFrame() {
        displayLink?.invalidate()
        displayLink = nil
    }

    /// Card A945d. The display link holds the list, and fires only on the
    /// screen: a list taken out of its window with a frame asked for (a chat
    /// that streams, then another chat in its pane) would live on, its rows,
    /// its table, its heights and its observers. Out of a window it lets the
    /// link go; in one again, it asks for a frame when work waits.
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else {
            invalidateFrame()
            endToggle()
            return
        }
        if hasPendingWork { scheduleFrame() }
    }

    /// True when the next `applyPending` has something to do.
    private var hasPendingWork: Bool {
        lookDirty || startDirty || hostDirty || offDirty || noticeDirty || !keptDirty.isEmpty || !expandDirty.isEmpty
            || pendingDecisions != tableDecisions || pendingArtifacts != tableArtifacts
            || pendingDataChips != tableDataChips || shown(pendingRows) != tableRows
    }

    @objc private func frameTick() {
        // A chat that comes in front with its rows can get this frame before its first layout. With no width no row has
        // a height, and AppKit ends the app on such a row: the rows go in after the first width.
        guard currentWidth > 0 else { return invalidateFrame() }
        applyPending()
    }

    /// Set by a change of width, until the next scroll to the end.
    private var viewsAtOldWidth = false

    private func widthChanged(_ width: CGFloat) {
        currentWidth = width
        column.width = width
        table.frame.size.width = width
        endToggle()
        heightCache.removeAll()
        guard !tableRows.isEmpty else {
            if window != nil, hasPendingWork { scheduleFrame() }
            return
        }
        let wasAtBottom = isAtBottom
        noteHeights(IndexSet(integersIn: 0..<tableRows.count))
        let visible = table.rows(in: table.visibleRect)
        if visible.location != NSNotFound, visible.length > 0 {
            let range = visible.location..<(visible.location + visible.length)
            table.reloadData(forRowIndexes: IndexSet(integersIn: range), columnIndexes: IndexSet(integer: 0))
        }
        layoutSubtreeIfNeeded()
        _ = measureVisibleRows()
        if wasAtBottom { scrollToBottomStable() } else { _ = measureVisibleRows() }
        reloadVisibleRows(stickToEnd: wasAtBottom)
        // A scroll to the end that comes next (the pane sets the frame, then
        // scrolls) shows rows that were made at the old width.
        viewsAtOldWidth = true
    }

    /// Card A909. Makes the rows on the screen again at the current width.
    /// After the scroll to the end, the rows that came into view were made
    /// at the old width: they are made again, and measured.
    private func reloadVisibleRows(stickToEnd: Bool) {
        let visible = table.rows(in: table.visibleRect)
        guard visible.location != NSNotFound, visible.length > 0 else { return }
        table.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<(visible.location + visible.length)), columnIndexes: IndexSet(integer: 0))
        layoutSubtreeIfNeeded()
        if measureVisibleRows(), stickToEnd { scrollToBottomStable() }
    }

    /// The width of the content of the column: the column at most
    /// `Theme.Chat.columnWidth` wide, with `sidePadding` inside each side.
    private var contentWidth: CGFloat {
        max(0, min(Theme.Chat.columnWidth, currentWidth) - 2 * Theme.Chat.sidePadding)
    }

    private func cacheKey(_ id: String) -> HeightKey {
        HeightKey(id: id, width: Int(currentWidth.rounded()), size: look.chatSize)
    }

    private func height(of row: ChatRow) -> CGFloat {
        measuredRows += 1
        return gapHeight(row.gapAbove) + contentHeight(of: row, width: contentWidth)
    }

    /// Card A945d. How many times a row was measured. A test reads it.
    private(set) var measuredRows = 0

    /// Measures the rows on the screen and notes the ones that changed.
    @discardableResult
    private func measureVisibleRows() -> Bool {
        guard currentWidth > 0, !tableRows.isEmpty else { return false }
        let range = table.rows(in: table.visibleRect)
        guard range.length > 0 else { return false }
        let lower = max(0, range.location)
        let upper = min(tableRows.count, range.location + range.length)
        guard lower < upper else { return false }
        var changed = IndexSet()
        for index in lower..<upper {
            let row = tableRows[index]
            let key = cacheKey(row.id)
            if heightCache[key] == nil {
                heightCache[key] = height(of: row)
                changed.insert(index)
            }
        }
        guard !changed.isEmpty else { return false }
        noteHeights(changed)
        return true
    }

    // MARK: - Scrolling

    private func scrollToBottomRaw() {
        let clip = scroll.contentView
        // With content insets the clip view scrolls from -top to
        // height + bottom - visible height: the bottom inset stays under the
        // last row (lost before, when the chat was taller than the list).
        let maxY = max(-scroll.contentInsets.top, table.frame.height + scroll.contentInsets.bottom - clip.bounds.height)
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: maxY))
        scroll.reflectScrolledClipView(clip)
    }

    private func scrollToBottomStable() {
        for _ in 0..<12 {
            scrollToBottomRaw()
            layoutSubtreeIfNeeded()
            if !measureVisibleRows() { break }
        }
        scrollToBottomRaw()
        layoutSubtreeIfNeeded()
        if viewsAtOldWidth {
            viewsAtOldWidth = false
            reloadVisibleRows(stickToEnd: false)
        }
    }

    private func currentAnchor() -> (id: String, offset: CGFloat)? {
        guard !tableRows.isEmpty else { return nil }
        let range = table.rows(in: table.visibleRect)
        guard range.location != NSNotFound, range.length > 0, range.location < tableRows.count else { return nil }
        let index = range.location
        return (tableRows[index].id, table.rect(ofRow: index).minY - table.visibleRect.minY)
    }

    private func restoreAnchor(_ anchor: (id: String, offset: CGFloat)) {
        guard let index = tableRows.firstIndex(where: { $0.id == anchor.id }) else { return }
        let y = table.rect(ofRow: index).minY - anchor.offset
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: max(0, y)))
        scroll.reflectScrolledClipView(clip)
    }

    // MARK: - The actions of the list

    private func maybeLoadOlder() {
        guard pendingHasOlder, !loadOlderSent, !tableRows.isEmpty else { return }
        let range = table.rows(in: table.visibleRect)
        guard range.location == 0 else { return }
        loadOlderSent = true
        onAction?(.loadOlder)
    }

    /// The rows that a key of `expanded` touches: the row with that ID, or
    /// the `.tools` row with a line whose ID is the part before "#".
    private func affectedIDs(for key: String, in rows: [ChatRow]) -> [String] {
        let base = key.split(separator: "#").first.map(String.init) ?? key
        var ids: [String] = []
        for row in rows {
            switch row {
            case .tools(let tools) where tools.id == key || tools.lines.contains(where: { $0.id == base }):
                ids.append(tools.id)
            case .reasoning(let reasoning) where reasoning.id == key:
                ids.append(reasoning.id)
            // Card A3002: a wake of a thread, folded or open.
            case .user(let user) where user.id == key:
                ids.append(user.id)
            // Card A1201: the steps of a start: its folded line, and the
            // row of the start that runs (`start-<start_id>#mcp.<status>`).
            // Card A1901: the tries of a retry (`working#<ts_ms>`).
            case .working(let working) where working.id == key || working.id == base || working.start.map({ $0.key == base }) == true:
                ids.append(working.id)
            default:
                break
            }
        }
        return ids
    }

    // MARK: - The Chat page (card A939)

    /// The rows that the table shows: `rows` with those that `look` hides
    /// left out, each giving its gap to the next shown row when larger, and
    /// a turn's end with no times reduced to its status. `rows` itself when
    /// nothing is hidden.
    private func shown(_ rows: [ChatRow]) -> [ChatRow] {
        var rows = rows
        // Running tools show progress on their own row. Keep retry and startup details.
        if case .working(let work) = rows.last, work.start == nil, work.retry == nil, work.text == "Working",
           case .tools(let tools) = rows.dropLast().last, tools.running {
            rows.removeLast()
        }
        guard !look.showsThinking || !look.showsTimes else { return rows }
        var shown: [ChatRow] = []
        shown.reserveCapacity(rows.count)
        var carried: ChatGap?
        for var row in rows {
            switch row {
            case .reasoning where !look.showsThinking:
                carried = Self.larger(carried, row.gapAbove)
                continue
            case .turnEnd(var end) where !look.showsTimes:
                guard let status = end.status, !status.isEmpty else {
                    carried = Self.larger(carried, row.gapAbove)
                    continue
                }
                end.model = ""
                end.time = ""
                end.duration = ""
                row = .turnEnd(end)
            default:
                break
            }
            if let gap = carried {
                carried = nil
                let larger = Self.larger(gap, row.gapAbove)
                if larger != row.gapAbove { row = row.withGap(larger) }
            }
            shown.append(row)
        }
        if !look.showsThinking, case .reasoning(let thought) = rows.last, thought.isStreaming {
            shown.append(.working(WorkingRow(id: "working", gapAbove: shown.isEmpty ? .none : .message, text: "Working")))
        }
        return shown
    }

    /// The larger of two gaps: the first row of the chat has `.none`, which
    /// stays the first row's when the rows before it are hidden.
    private static func larger(_ a: ChatGap?, _ b: ChatGap) -> ChatGap {
        func rank(_ gap: ChatGap) -> Int {
            switch gap {
            case .none: return 4
            case .message: return 3
            case .block: return 2
            case .paragraph: return 1
            case .listItem: return 0
            }
        }
        guard let a else { return b }
        return rank(a) >= rank(b) ? a : b
    }

    /// Card A1201. True when the steps of a row show: while the start runs,
    /// as the app's setting says; once it ended, when `expanded` holds the row.
    private func startIsOpen(_ working: WorkingRow, _ start: StartRow) -> Bool {
        start.done ? currentExpanded.contains(working.id) : look.opensStartSteps
    }

    /// Card A1205. The host and the chat that "Full log" sends, when the list knows both.
    private var logChat: (hostID: String, chatID: String)? {
        guard let host = currentHost, let chatID = currentChatID else { return nil }
        return (host.id, chatID)
    }

    /// A fold during streaming belongs only to that live summary. It must
    /// never turn into a request to expand the completed item.
    func toggleLiveReasoning(_ key: String) -> Bool {
        guard tableRows.last?.liveSummaryID == key else { return false }
        foldedLiveReasoningID = foldedLiveReasoningID == key ? nil : key
        expandDirty.insert(key)
        scheduleFrame()
        return true
    }

    private func shownExpanded(for row: ChatRow) -> Set<String> {
        if let id = row.liveSummaryID, foldedLiveReasoningID != id, tableRows.last?.id == id {
            return currentExpanded.union([id])
        }
        guard look.opensTools, case .tools(let tools) = row else { return currentExpanded }
        return currentExpanded.symmetricDifference([tools.id])
    }

    // MARK: - The empty text

    var emptyForStarters: Bool {
        !isCatchingUp && tableRows.isEmpty && pendingRows.isEmpty && !pendingHasOlder
    }

    func setStarters(_ choices: [ChatStarter], choose: @escaping @MainActor (ChatStarter) -> Void) {
        guard starterButtons.map(\.starter) != choices else { return }
        for button in starterButtons { button.removeFromSuperview() }
        starterButtons = choices.map { ChatStarterButton($0, choose: choose) }
        for button in starterButtons {
            button.isHidden = true
            addSubview(button)
        }
        needsLayout = true
    }

    private func updateEmptyVisibility() {
        let hidden = !tableRows.isEmpty || isCatchingUp || !shown(pendingRows).isEmpty
        emptyLabel.isHidden = hidden
        emptyTitleLabel.isHidden = hidden
        if hidden {
            emptyMark.isHidden = true
            emptyMachine.isHidden = true
        }
        else { needsLayout = true }
        if !starterButtons.isEmpty {
            if hidden { for button in starterButtons { button.isHidden = true } }
            needsLayout = true
        }
    }

    private func layoutEmpty() {
        // Card A912. The web centers the two lines in the list (610).
        let size = emptyLabel.fittingSize
        let titleHeight = ceil(emptyTitleLabel.fittingSize.height)
        var heading = titleHeight + Theme.Chat.emptyTitleGap + size.height
        let available = bounds.height - Theme.Chat.bottomPadding
        let notion = emptyLabel.alignment == .left
        let width = min(bounds.width, max(size.width, emptyTitleLabel.fittingSize.width, starterButtons.map(\.idealWidth).max() ?? 0))
        let x = notion ? ((bounds.width - width) / 2).rounded() : 0
        let column = notion ? width : bounds.width
        let side = DashboardAgentMark.large
        let markHeight = side + Theme.Chat.emptyTitleGap
        let controls = CGFloat(starterButtons.count) * ChatStarterButton.Metrics.height
        let machineHeight = ceil(emptyMachine.fittingSize.height)
        let contextHeight = machineHeight + Theme.Chat.emptyTitleGap
        emptyMachine.isHidden = !emptyForStarters || emptyMachineName == nil || available < heading + controls + contextHeight
        if !emptyMachine.isHidden { heading += contextHeight }
        if notion, emptyForStarters, let id = currentChatID, !id.isEmpty, column >= side,
           available >= heading + controls + markHeight {
            emptyMark.image = agentMark.image(for: id, side: side, scale: window?.backingScaleFactor ?? 1)
            emptyMark.isHidden = emptyMark.image == nil
        } else {
            emptyMark.isHidden = true
        }
        let above = emptyMark.isHidden ? 0 : markHeight
        let extra = layoutStarters(below: heading + above, available: available, column: notion ? column : nil)
        let top = max(0, ((available - heading - above - extra) / 2).rounded())
        if !emptyMark.isHidden { emptyMark.frame = NSRect(x: x, y: top, width: side, height: side) }
        emptyTitleLabel.frame = NSRect(x: x, y: top + above, width: column, height: titleHeight)
        emptyLabel.frame = NSRect(x: x, y: top + above + titleHeight + Theme.Chat.emptyTitleGap, width: column, height: size.height)
        if !emptyMachine.isHidden {
            emptyMachine.frame = NSRect(x: x, y: top + above + heading - machineHeight, width: column, height: machineHeight)
        }
    }

    /// Compress the spacing first. When a full set cannot fit, keep the heading alone.
    private func layoutStarters(below heading: CGFloat, available: CGFloat, column: CGFloat?) -> CGFloat {
        guard !starterButtons.isEmpty else { return 0 }
        typealias M = ChatStarterButton.Metrics
        let count = CGFloat(starterButtons.count)
        let gap = min(M.top, max(0, available - heading - M.height * count))
        let rowHeight = min(M.height, floor((available - heading - gap) / count))
        let width = column ?? min(bounds.width, max(emptyTitleLabel.fittingSize.width, starterButtons.map(\.idealWidth).max() ?? 0))
        let fits = emptyForStarters && rowHeight >= (starterButtons.first?.minimumHeight ?? M.height)
            && width > 2 * M.side + M.symbol + M.gap
        let height = gap + count * rowHeight
        let top = ((available - heading - height) / 2).rounded() + heading + gap
        for (index, button) in starterButtons.enumerated() {
            button.isHidden = !fits
            if fits {
                button.frame = NSRect(x: ((bounds.width - width) / 2).rounded(), y: top + CGFloat(index) * rowHeight, width: width, height: rowHeight)
            }
        }
        return fits ? height : 0
    }

    // MARK: - The heights of the rows

    private func gapHeight(_ gap: ChatGap) -> CGFloat {
        switch gap {
        case .none: return 0
        case .message: return Theme.Chat.gapMessage
        case .block: return Theme.Chat.gapBlock
        case .paragraph: return Theme.Chat.gapParagraph
        case .listItem: return Theme.Chat.gapListItem
        }
    }

    private struct TextSpec {
        var baseFont: NSFont
        var baseSize: CGFloat
        var textColor: NSColor
        var codeSize: CGFloat
        var lineHeight: CGFloat
        var inBubble = false

        func attributes(color: NSColor, paragraph: NSParagraphStyle, font: NSFont? = nil) -> [NSAttributedString.Key: Any] {
            let font = font ?? baseFont
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
            if inBubble {
                // TextKit leaves the extra line height above the text. Split it across both edges.
                attrs[.baselineOffset] = (paragraph.minimumLineHeight - font.pointSize) / 2
            }
            return attrs
        }
    }

    private var agentSpec: TextSpec {
        TextSpec(
            baseFont: Theme.Font.ui(scaled(Theme.Chat.textSize)), baseSize: scaled(Theme.Chat.textSize), textColor: Theme.Chat.agentText,
            codeSize: scaled(Theme.Chat.codeSize), lineHeight: scaled(Theme.Chat.textLineHeight))
    }

    private var userSpec: TextSpec {
        TextSpec(
            baseFont: Theme.Font.ui(scaled(Theme.Chat.userTextSize), Theme.Chat.userTextWeight), baseSize: scaled(Theme.Chat.userTextSize),
            textColor: Theme.Color.text, codeSize: scaled(Theme.Chat.userCodeSize), lineHeight: scaled(Theme.Chat.userTextLineHeight), inBubble: true)
    }

    /// Card A951. A size of the chat's text at the chat text size of the
    /// Appearance page: the theme's own times `look.scale` (1 at the default
    /// size, where nothing moves), as the web's text keeps its ratio to
    /// `--chat-size`.
    private func scaled(_ size: CGFloat) -> CGFloat {
        size * look.scale
    }

    private func contentHeight(of row: ChatRow, width: CGFloat) -> CGFloat {
        switch row {
        case .user(let user): return userContentHeight(user, width: width)
        case .text(let text):
            return textBlockHeight(text.block, spec: agentSpec, width: width) + artifactHeight(row.id)
        case .reasoning, .tools, .approval:
            return ChatBlockViews.height(for: row, width: width, expanded: shownExpanded(for: row), chatSize: look.chatSize)
                + CGFloat(tableDecisions[row.id]?.count ?? 0) * Theme.Chat.toolLineHeight
        case .turnEnd: return scaled(Theme.Chat.turnEndLineHeight)
        case .notice(let notice) where notice.nestedRun != nil: return Theme.Chat.approvalDetailHeight
        case .notice(let notice) where !notice.action.isEmpty: return noticeWithButtonsHeight(notice)
        case .notice(let notice): return noticeHeight(notice.text)
        case .restored(let restored): return noticeHeight(restored.text)
        case .working(let working):
            if let retry = working.retry { return RetryLineView.height(retry, open: currentExpanded.contains(retry.key)) }
            guard let start = working.start else { return Theme.Chat.workingLineHeight }
            return StartStepsView.height(start, width: width, open: startIsOpen(working, start), expanded: currentExpanded, fullLog: logChat != nil)
        }
    }

    private func userContentHeight(_ user: UserRow, width: CGFloat) -> CGFloat {
        bubbleLayout(user, width: width).height
    }

    private func textBlockHeight(_ block: ChatTextBlock, spec: TextSpec, width: CGFloat) -> CGFloat {
        switch block {
        case .paragraph, .heading, .listItem, .quote:
            let indent: CGFloat
            if case .quote = block, look.notion { indent = Theme.Chat.quoteIndent } else { indent = 0 }
            return measuredTextHeight(attributed(for: block, spec: spec), width: width - indent)
        case .code(_, let code):
            return codeBlockHeight(code)
        case .table(let header, let rows):
            return tableHeight(header: header, rows: rows)
        case .rule:
            return 2 * Theme.Chat.ruleSpace + Theme.Chat.ruleHeight
        }
    }

    private func noticeHeight(_ text: String) -> CGFloat {
        let style = paragraphStyle(lineHeight: Theme.Chat.noticeLineHeight)
        let attr = NSAttributedString(string: text, attributes: [.font: Theme.Font.ui(Theme.Chat.noticeSize), .foregroundColor: Theme.Color.mute, .paragraphStyle: style])
        return measuredTextHeight(attr, width: contentWidth)
    }

    private func codeBlockHeight(_ code: String) -> CGFloat {
        let lines = codeLineCount(code)
        return Theme.Chat.codeBlockHeadHeight + 1 + 2 * Theme.Chat.codeBlockPaddingY + CGFloat(lines) * scaled(Theme.Chat.codeBlockLineHeight) + 2
    }

    private func tableHeight(header: [[InlineRun]], rows: [[[InlineRun]]]) -> CGFloat {
        let total = 1 + rows.count
        return 2 + CGFloat(total) * scaled(Theme.Chat.tableLineHeight) + CGFloat(total - 1)
    }

    private func codeLineCount(_ code: String) -> Int {
        max(1, code.split(separator: "\n", omittingEmptySubsequences: false).count)
    }

    // MARK: - The content of a row

    private func contentView(of row: ChatRow, width: CGFloat) -> NSView {
        switch row {
        case .user(let user): return makeUserContent(user, width: width, rowID: row.id)
        case .text(let text): return makeTextContent(text, width: width, rowID: row.id)
        case .tools(let tools):
            return ChatBlockViews.makeTools(
                tools, width: width, expanded: shownExpanded(for: row), scale: look.chatSize / Theme.Chat.textSize, notion: look.notion,
                fileView: stepFileView, decisions: tableDecisions[row.id], host: currentHost, showsTimes: look.showsTimes
            ) { [weak self] action in
                self?.send(action)
            }
        case .reasoning, .approval:
            return ChatBlockViews.makeView(
                for: row, width: width, expanded: shownExpanded(for: row), host: currentHost, off: currentOffReason, chatSize: look.chatSize, notion: look.notion
            ) { [weak self] action in
                self?.send(action)
            }
        case .turnEnd(let turnEnd): return makeTurnEnd(turnEnd, width: width)
        case .notice(let notice):
            if let run = notice.nestedRun {
                let view = NestedRunRowView(row: run)
                view.frame = NSRect(x: 0, y: 0, width: width, height: Theme.Chat.approvalDetailHeight)
                view.onOpen = { [weak self] chatID in self?.onAction?(.openChat(chatID)) }
                return view
            }
            if !notice.action.isEmpty { return makeNoticeWithButtons(notice) }
            return makeNotice(notice.text, level: notice.level)
        case .restored(let restored): return makeNotice(restored.text, level: .info)
        case .working(let working):
            if let retry = working.retry {
                // Card A1901: the retry line, in place of "Working".
                let view = RetryLineView(retry: retry, open: currentExpanded.contains(retry.key), width: width)
                view.onToggle = { [weak self] in self?.send(.toggle(retry.key)) }
                return view
            }
            guard let start = working.start else { return makeWorking(working) }
            return StartStepsView.make(
                working, start: start, width: width, open: startIsOpen(working, start), expanded: currentExpanded, fullLog: logChat
            ) { [weak self] action in
                self?.send(action)
            }
        }
    }

    // MARK: - A message of the owner

    /// Card A912. Where the parts of the owner's message go in the web's
    /// look: the bubble at the right, as wide as its longest line and at
    /// most `bubbleMaxShare` of the column, its blocks one under the other,
    /// the chips under them, and the time line under the bubble.
    private struct BubbleLayout {
        /// The width of the text inside the bubble.
        var inner: CGFloat = 0
        /// Card A3002. The blocks that the bubble draws: the row's, or the events of a wake in a thread.
        var shown: [ChatTextBlock] = []
        /// The top of each block inside the bubble, and its height.
        var blocks: [(top: CGFloat, height: CGFloat)] = []
        var dataChip: SentDataChip?
        var files: [AttachmentChip] = []
        var chipsTop: CGFloat = 0
        /// Card A3002. The line of the author above the bubble: its height with its gap, 0 for the owner.
        var authorTop: CGFloat = 0
        /// Card A3002. The line that opens or closes a wake, at this top inside the bubble. `nil`: none.
        var foldTop: CGFloat?
        var bubble = NSSize.zero
        var height: CGFloat = 0
    }

    /// Card A3002. A wake that the list folds: a prompt of Bastion with more than one event, in a thread.
    private func folds(_ user: UserRow) -> Bool {
        foldsWakes && user.author == .bastion && user.events.count > 1
    }

    /// Card A3002. The blocks that a bubble draws: a folded wake its first event, an open one each event on its
    /// own line; any other prompt its blocks.
    private func shownBlocks(_ user: UserRow, rowID: String) -> [ChatTextBlock] {
        guard folds(user) else { return user.blocks }
        return currentExpanded.contains(rowID) ? user.events.flatMap { $0 } : user.events[0]
    }

    /// Card A3002. The head of a voice message: its first blocks, smaller and quiet.
    private var voiceHeadSpec: TextSpec {
        let size = scaled(Theme.ChiefChat.voiceHeadSize)
        return TextSpec(baseFont: Theme.Font.ui(size), baseSize: size, textColor: Theme.Color.soft, codeSize: size, lineHeight: (size * 1.5).rounded(), inBubble: true)
    }

    /// Card A3002. A fenced block of a voice message is speech, not code: the owner's words as the ears heard
    /// them, then the voice agent's reading of them (CONTRACTS-30.md 2.1). Each is drawn as a quoted passage in
    /// the text of the bubble, with an accent bar at its left and no header; the owner's own words, the first
    /// block, a little stronger than the agent's. `nil`: any other block, of any other prompt, as it is.
    private func voicePassage(_ user: UserRow, at index: Int) -> NSAttributedString? {
        guard user.author == .voice, user.blocks.indices.contains(index), case .code(_, let code) = user.blocks[index] else { return nil }
        var words = code
        while words.last?.isNewline == true { words.removeLast() }
        let color = isOwnersWords(user, at: index) ? Theme.Color.text : Theme.Color.soft
        let spec = userSpec
        return NSAttributedString(string: words, attributes: spec.attributes(color: color, paragraph: paragraphStyle(lineHeight: spec.lineHeight)))
    }

    /// The first fenced block of a voice message: the owner's own words.
    private func isOwnersWords(_ user: UserRow, at index: Int) -> Bool {
        !user.blocks.prefix(index).contains { if case .code = $0 { true } else { false } }
    }

    private func makeVoicePassage(_ attr: NSAttributedString, strong: Bool, height: CGFloat, width: CGFloat) -> NSView {
        let textWidth = max(1, width - Theme.Chat.quoteIndent)
        let container = ChatFlipView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let bar = ChatFlipView(frame: NSRect(x: 0, y: 0, width: Theme.Chat.quoteBarWidth, height: height))
        bar.wantsLayer = true
        bar.layer?.cornerRadius = Theme.Chat.quoteBarWidth / 2
        bar.layer?.backgroundColor = ChiefChatColors.accent.withAlphaComponent(strong ? 1 : Theme.ChiefChat.voiceReadingBar).cgColor
        container.addSubview(bar)
        let view = makeTextView(attr, width: textWidth, height: height, wrap: true)
        view.frame.origin = NSPoint(x: Theme.Chat.quoteIndent, y: 0)
        container.addSubview(view)
        return container
    }

    private func spec(of user: UserRow, block index: Int) -> TextSpec {
        index < user.headBlocks ? voiceHeadSpec : userSpec
    }

    private func bubbleLayout(_ user: UserRow, width: CGFloat, rowID: String? = nil) -> BubbleLayout {
        let padX = Theme.Chat.bubblePaddingX
        let padY = Theme.Chat.bubblePaddingY
        let widest = max(1, floor(width * Theme.Chat.bubbleMaxShare) - 2 * padX)
        let shown = shownBlocks(user, rowID: rowID ?? user.id)
        let folding = folds(user)
        // The bubble hugs its longest line: the text is laid out at the
        // widest width, and then at the width it used, which wraps it the same.
        var used: CGFloat = 0
        for (index, block) in shown.enumerated() {
            if let passage = voicePassage(user, at: index) {
                used = max(used, Theme.Chat.quoteIndent + measuredUsedWidth(passage, width: max(1, widest - Theme.Chat.quoteIndent)))
                continue
            }
            used = max(used, blockUsedWidth(block, spec: folding ? userSpec : spec(of: user, block: index), width: widest))
        }
        var layout = BubbleLayout()
        layout.files = user.attachments
        if user.author == .owner, let chip = tableDataChips[user.id],
           let index = layout.files.firstIndex(where: { $0.path.utf8.elementsEqual(chip.display.path.utf8) &&
               $0.mediaType.utf8.elementsEqual(chip.display.mediaType.utf8) }) {
            layout.dataChip = chip
            layout.files.remove(at: index)
            used = max(used, chipWidth(chip.display, maxWidth: widest))
        }
        if !layout.files.isEmpty {
            let row = layout.files.reduce(-Theme.Chat.chipGap) { $0 + chipWidth($1, maxWidth: widest) + Theme.Chat.chipGap }
            used = max(used, row)
        }
        if folding { used = max(used, foldWidth(user, open: currentExpanded.contains(rowID ?? user.id))) }
        layout.shown = shown
        layout.inner = min(widest, ceil(used) + 1)
        var y = padY
        if layout.dataChip != nil {
            y += Theme.Chat.chipHeight
            if !shown.isEmpty { y += Theme.Chat.chipsSpace }
        }
        var previousListItem = false
        for (index, block) in shown.enumerated() {
            if index > 0 {
                y += (isListItem(block) && previousListItem) || (folding && !isListItem(block)) ? Theme.Chat.gapListItem : Theme.Chat.gapParagraph
            }
            let height =
                voicePassage(user, at: index).map { measuredTextHeight($0, width: max(1, layout.inner - Theme.Chat.quoteIndent)) }
                ?? textBlockHeight(block, spec: folding ? userSpec : spec(of: user, block: index), width: layout.inner)
            layout.blocks.append((y, height))
            y += height
            previousListItem = isListItem(block)
        }
        if folding {
            y += Theme.ChiefChat.foldTop
            layout.foldTop = y
            y += Theme.ChiefChat.foldLine
        }
        if !layout.files.isEmpty {
            if !shown.isEmpty || layout.dataChip != nil { y += Theme.Chat.chipsSpace }
            layout.chipsTop = y
            y += chipsHeight(layout.files, width: layout.inner)
        }
        layout.authorTop = user.author == .owner ? 0 : Theme.ChiefChat.authorLine + Theme.ChiefChat.authorGap
        layout.bubble = NSSize(width: layout.inner + 2 * padX, height: y + padY)
        layout.height =
            layout.authorTop + layout.bubble.height + (hasTimeLine(user) ? Theme.Chat.userTimeTop + scaled(Theme.Chat.userTimeLineHeight) : 0)
        return layout
    }

    /// Card A3002. The words of the line that opens a folded wake, or closes an open one.
    private func foldTitle(_ user: UserRow, open: Bool) -> String {
        let more = user.events.count - 1
        return open ? "Show less" : (more == 1 ? "1 more event" : "\(more) more events")
    }

    private func foldWidth(_ user: UserRow, open: Bool) -> CGFloat {
        let look = Theme.ChiefChat.self
        return labelFittingWidth(foldTitle(user, open: open), font: Theme.Font.ui(look.foldSize, .medium)) + 6 + look.foldChevron
    }

    /// Card A939. The line under the bubble holds the time, and "Restore to
    /// here": with no times, only a message that can be restored keeps it.
    private func hasTimeLine(_ user: UserRow) -> Bool {
        look.showsTimes || user.restorePoint != nil
    }

    /// The width that the lines of a block use at `width`: a text is as wide
    /// as its longest line, another block as wide as it can be.
    private func blockUsedWidth(_ block: ChatTextBlock, spec: TextSpec, width: CGFloat) -> CGFloat {
        switch block {
        case .paragraph, .heading, .listItem:
            return measuredUsedWidth(attributed(for: block, spec: spec), width: width)
        case .quote:
            return Theme.Chat.quoteIndent + measuredUsedWidth(attributed(for: block, spec: spec), width: max(0, width - Theme.Chat.quoteIndent))
        case .code, .table, .rule:
            return width
        }
    }

    /// Card A912. The owner's message in the web's look (569 to 577 of the
    /// web): a bubble on `raised` at the right, and the time under it at the
    /// right, in `mute`. "Restore to here" sits before the time, shown while
    /// the pointer is over the row.
    private func makeUserBubble(_ user: UserRow, width: CGFloat, rowID: String) -> NSView {
        let layout = bubbleLayout(user, width: width, rowID: rowID)
        let container = ChatFlipView(frame: NSRect(x: 0, y: 0, width: width, height: layout.height))
        container.identifier = NSUserInterfaceItemIdentifier(ChatListID.row(rowID))

        if user.author != .owner { container.addSubview(makeAuthorLine(user.author, width: width, rowID: rowID)) }
        let bubble = ChatFlipView(
            frame: NSRect(x: width - layout.bubble.width, y: layout.authorTop, width: layout.bubble.width, height: layout.bubble.height))
        bubble.wantsLayer = true
        bubble.layer?.cornerRadius = Theme.Chat.bubbleRadius
        paintBubble(bubble, author: user.author)
        container.addSubview(bubble)
        if let data = layout.dataChip {
            let chip = makeChip(data.display, maxWidth: layout.inner, symbol: data.symbol)
            chip.identifier = NSUserInterfaceItemIdentifier("chat.data.chip")
            chip.toolTip = data.description
            chip.setAccessibilityElement(true)
            chip.setAccessibilityRole(.staticText)
            chip.setAccessibilityLabel(data.description)
            chip.frame.origin = NSPoint(x: Theme.Chat.bubblePaddingX, y: Theme.Chat.bubblePaddingY)
            bubble.addSubview(chip)
        }
        let folding = folds(user)
        for (index, (block, place)) in zip(layout.shown, layout.blocks).enumerated() {
            let view =
                voicePassage(user, at: index).map { makeVoicePassage($0, strong: isOwnersWords(user, at: index), height: place.height, width: layout.inner) }
                ?? makeTextBlock(block, spec: folding ? userSpec : spec(of: user, block: index), width: layout.inner)
            if voicePassage(user, at: index) != nil {
                view.identifier = NSUserInterfaceItemIdentifier(ChiefStripID.voicePassage(rowID, isOwnersWords(user, at: index) ? 0 : 1))
            }
            view.frame.origin = NSPoint(x: Theme.Chat.bubblePaddingX, y: place.top)
            if index < user.headBlocks, !folding {
                view.identifier = NSUserInterfaceItemIdentifier(ChiefStripID.voiceHead(rowID))
            }
            bubble.addSubview(view)
        }
        if let foldTop = layout.foldTop {
            bubble.addSubview(makeFoldLine(user, rowID: rowID, origin: NSPoint(x: Theme.Chat.bubblePaddingX, y: foldTop), width: layout.inner))
        }
        if !layout.files.isEmpty {
            let chips = ChatFlipView(frame: NSRect(x: Theme.Chat.bubblePaddingX, y: 0, width: layout.inner, height: layout.bubble.height))
            makeChips(layout.files, width: layout.inner, into: chips, at: layout.chipsTop)
            bubble.addSubview(chips)
        }

        let lineTop = layout.authorTop + layout.bubble.height + Theme.Chat.userTimeTop
        let lineHeight = scaled(Theme.Chat.userTimeLineHeight)
        // Card A939: with no times, "Restore to here" takes the time's place at the right.
        var restoreRight = width - Theme.Chat.userTimeRight
        if look.showsTimes {
            let time = timeLabel(user.time, size: scaled(Theme.Chat.userTimeSize), color: Theme.Color.mute)
            time.frame.origin = NSPoint(x: width - Theme.Chat.userTimeRight - time.frame.width, y: lineTop + (lineHeight - time.frame.height) / 2)
            container.addSubview(time)
            restoreRight = time.frame.minX - Theme.Chat.turnEndGap
        }
        if let restorePoint = user.restorePoint {
            let restore = ListButton(id: ChatListID.restore(rowID))
            restore.attributedTitle = NSAttributedString(string: "Restore to here", attributes: [.font: Theme.Font.ui(scaled(Theme.Chat.userTimeSize)), .foregroundColor: Theme.Color.mute])
            restore.frame.size = restore.fittingSize
            restore.frame.origin = NSPoint(x: restoreRight - restore.frame.width, y: lineTop + (lineHeight - restore.frame.height) / 2)
            restore.alphaValue = 0
            restore.onClick = { [weak self] in self?.onAction?(.restore(n: restorePoint)) }
            if let off = currentOffReason {
                restore.isEnabled = false
                restore.toolTip = off
            }
            container.addSubview(restore)
        }
        return container
    }

    private func makeUserContent(_ user: UserRow, width: CGFloat, rowID: String) -> NSView {
        makeUserBubble(user, width: width, rowID: rowID)
    }

    // MARK: - Who wrote a prompt (card A3002)

    /// The sign of an author that is not Chief, before its name. Chief has its mark.
    static func authorSymbol(_ author: PromptAuthor) -> String {
        switch author {
        case .bastion: "gearshape"
        case .cli: "terminal"
        case .agent: "cpu"
        case .voice: "waveform"
        case .owner, .chief, .other: "questionmark.circle"
        }
    }

    /// The line above a bubble that the owner did not write (CONTRACTS-30.md 10.3 rule 4): Chief's mark and
    /// "Chief" in the accent, or a mark and the author's name at the bubble's right.
    private func makeAuthorLine(_ author: PromptAuthor, width: CGFloat, rowID: String) -> NSView {
        let look = Theme.ChiefChat.self
        let chief = author == .chief
        let name = oneLineLabel(
            author.name, font: Theme.Font.ui(scaled(look.authorSize), .medium), color: chief ? ChiefChatColors.accent : Theme.Color.soft)
        let icon: NSView
        if chief {
            icon = ChiefMarkGlyph(side: look.authorIcon)
        } else if author == .bastion, let bastionMark {
            let mark = NSImageView(image: bastionMark)
            mark.imageScaling = .scaleProportionallyUpOrDown
            mark.frame.size = NSSize(width: look.authorIcon, height: look.authorIcon)
            icon = mark
        } else {
            icon = symbolView(Self.authorSymbol(author), size: look.authorIcon, color: Theme.Color.soft)
        }
        let nameWidth = min(ceil(name.fittingSize.width) + 2, max(0, width - look.authorIcon - look.authorIconGap))
        let total = look.authorIcon + look.authorIconGap + nameWidth
        let line = ChatFlipView(frame: NSRect(x: width - Theme.Chat.userTimeRight - total, y: 0, width: total, height: look.authorLine))
        line.identifier = NSUserInterfaceItemIdentifier(ChiefStripID.author(rowID))
        line.setAccessibilityElement(true)
        line.setAccessibilityRole(.staticText)
        line.setAccessibilityLabel("From \(author.name)")
        icon.frame.origin = NSPoint(x: 0, y: ((look.authorLine - look.authorIcon) / 2).rounded())
        name.frame = NSRect(x: look.authorIcon + look.authorIconGap, y: ((look.authorLine - name.frame.height) / 2).rounded(), width: nameWidth, height: name.frame.height)
        line.addSubview(icon)
        line.addSubview(name)
        return line
    }

    /// The owner's bubble is `raised`. Chief's sits on a wash of the accent with a ring of it, and any other
    /// author's on `surface` with a ring of `line`: no prompt of another looks like the owner's own.
    private func paintBubble(_ bubble: NSView, author: PromptAuthor) {
        let look = Theme.ChiefChat.self
        switch author {
        case .owner:
            bubble.layer?.backgroundColor = Theme.Color.raised.cgColor
        case .chief:
            let accent = ChiefChatColors.accent
            bubble.layer?.backgroundColor = Theme.mix(accent, Theme.Color.bg, look.chiefFill).cgColor
            bubble.layer?.borderWidth = 1
            bubble.layer?.borderColor = accent.withAlphaComponent(look.chiefRing).cgColor
        default:
            bubble.layer?.backgroundColor = Theme.Color.surface.cgColor
            bubble.layer?.borderWidth = 1
            bubble.layer?.borderColor = Theme.Color.line.cgColor
        }
    }

    /// The line under a wake that opens it ("3 more events") or closes it ("Show less"), with its chevron.
    private func makeFoldLine(_ user: UserRow, rowID: String, origin: NSPoint, width: CGFloat) -> NSView {
        let look = Theme.ChiefChat.self
        let open = currentExpanded.contains(rowID)
        let title = foldTitle(user, open: open)
        let button = ListButton(id: ChiefStripID.fold(rowID))
        let font = Theme.Font.ui(look.foldSize, .medium)
        button.attributedTitle = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: Theme.Color.soft])
        button.image = NSImage(systemSymbolName: open ? "chevron.up" : "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: look.foldChevron, weight: .semibold))
        button.imagePosition = .imageTrailing
        button.contentTintColor = Theme.Color.soft
        button.alignment = .left
        button.setAccessibilityLabel(open ? "Show the first event only" : "Show every event of this wake")
        button.frame = NSRect(x: origin.x, y: origin.y, width: min(width, foldWidth(user, open: open) + 4), height: look.foldLine)
        button.onClick = { [weak self] in self?.send(.toggle(rowID)) }
        return button
    }

    private func makeChips(_ attachments: [AttachmentChip], width: CGFloat, into container: NSView, at top: CGFloat) {
        var x: CGFloat = 0
        var y = top
        for attachment in attachments {
            let chip = makeChip(attachment, maxWidth: width)
            if x > 0, x + chip.frame.width > width {
                x = 0
                y += Theme.Chat.chipHeight + Theme.Chat.chipGap
            }
            chip.frame.origin = NSPoint(x: x, y: y)
            container.addSubview(chip)
            x += chip.frame.width + Theme.Chat.chipGap
        }
    }

    private func chipsHeight(_ attachments: [AttachmentChip], width: CGFloat) -> CGFloat {
        var x: CGFloat = 0
        var rows: CGFloat = 1
        for attachment in attachments {
            let chip = chipWidth(attachment, maxWidth: width)
            if x > 0, x + chip > width {
                x = 0
                rows += 1
            }
            x += chip + Theme.Chat.chipGap
        }
        return rows * Theme.Chat.chipHeight + (rows - 1) * Theme.Chat.chipGap
    }

    /// The width of the name of a chip: its own text, cut when it passes
    /// `chipNameMaxWidth` or the width of the column.
    private func chipNameWidth(_ attachment: AttachmentChip, maxWidth: CGFloat) -> CGFloat {
        let fixed = 2 * Theme.Chat.chipPaddingX + Theme.Chat.chipIcon + Theme.Chat.chipInnerGap
        let fitted = labelFittingWidth(attachment.name, font: Theme.Font.ui(Theme.Chat.chipNameSize))
        return min(min(Theme.Chat.chipNameMaxWidth, fitted), max(0, maxWidth - fixed))
    }

    private func chipWidth(_ attachment: AttachmentChip, maxWidth: CGFloat) -> CGFloat {
        Theme.Chat.chipPaddingX + Theme.Chat.chipIcon + Theme.Chat.chipInnerGap + chipNameWidth(attachment, maxWidth: maxWidth) + Theme.Chat.chipPaddingX
    }

    private func makeChip(_ attachment: AttachmentChip, maxWidth: CGFloat, symbol: String? = nil) -> NSView {
        let width = chipWidth(attachment, maxWidth: maxWidth)
        let chip = ChatFlipView(frame: NSRect(x: 0, y: 0, width: width, height: Theme.Chat.chipHeight))
        chip.wantsLayer = true
        chip.layer?.backgroundColor = Theme.Color.raised.cgColor
        chip.layer?.cornerRadius = Theme.Chat.chipRadius

        let symbolName = symbol ?? (attachment.mediaType.hasPrefix("image/") ? "photo" : "doc")
        let icon = symbolView(symbolName, size: Theme.Chat.chipIcon, color: Theme.Color.soft)
        icon.frame.origin = NSPoint(x: Theme.Chat.chipPaddingX, y: (Theme.Chat.chipHeight - Theme.Chat.chipIcon) / 2)
        chip.addSubview(icon)

        let nameX = Theme.Chat.chipPaddingX + Theme.Chat.chipIcon + Theme.Chat.chipInnerGap
        let nameWidth = chipNameWidth(attachment, maxWidth: maxWidth)
        let name = oneLineLabel(attachment.name, font: Theme.Font.ui(Theme.Chat.chipNameSize), color: Theme.Color.body, truncating: true)
        name.lineBreakMode = .byTruncatingMiddle
        name.frame = NSRect(x: nameX, y: (Theme.Chat.chipHeight - name.fittingSize.height) / 2, width: nameWidth, height: name.fittingSize.height)
        chip.addSubview(name)
        return chip
    }

    // MARK: - A text of the agent

    private func artifactHeight(_ rowID: String) -> CGFloat {
        guard let reference = tableArtifacts[rowID] else { return 0 }
        return CGFloat(reference.paths.count) * (Theme.Chat.noticeButtonsTop + Theme.Chat.noticeButtonHeight)
    }

    private func makeTextContent(_ text: TextRow, width: CGFloat, rowID: String) -> NSView {
        let blockView = makeTextBlock(text.block, spec: agentSpec, width: width, copyRowID: rowID)
        guard let reference = tableArtifacts[rowID] else { return blockView }
        var y = blockView.frame.height
        blockView.frame.size.height += artifactHeight(rowID)
        for (index, bytes) in reference.paths.enumerated() {
            let path = String(decoding: bytes, as: UTF8.self)
            let label = "Open artifact · " + (path as NSString).lastPathComponent
            let button = ListButton(id: "chat.artifact.\(rowID).\(index)")
            button.attributedTitle = NSAttributedString(string: label, attributes: [.font: noticeButtonFont, .foregroundColor: Theme.Color.text])
            button.cell?.lineBreakMode = .byTruncatingMiddle
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.focusRingType = .exterior
            button.wantsLayer = true
            button.layer?.cornerRadius = Theme.Chat.noticeButtonRadius
            button.layer?.backgroundColor = Theme.Color.raised.cgColor
            let fit = ceil(measuredLabelWidth(label, font: noticeButtonFont)) + 2 * Theme.Chat.noticeButtonPaddingX
            button.frame = NSRect(x: 0, y: y + Theme.Chat.noticeButtonsTop, width: min(width, fit), height: Theme.Chat.noticeButtonHeight)
            y = button.frame.maxY
            button.onClick = { [weak self, weak button] in
                guard let self, let button, button.window != nil, button.isDescendant(of: self.table),
                      !button.isHiddenOrHasHiddenAncestor, !button.visibleRect.isEmpty, !PageCover.isCovered(button),
                      !self.isCatchingUp, self.currentOffReason == nil,
                      self.pendingArtifacts[rowID] == reference, self.tableArtifacts[rowID] == reference else { return }
                self.onArtifact?(reference, path)
            }
            blockView.addSubview(button)
        }
        return blockView
    }

    private func makeTextBlock(_ block: ChatTextBlock, spec: TextSpec, width: CGFloat, copyRowID: String? = nil) -> NSView {
        switch block {
        case .paragraph, .heading, .listItem:
            let attr = attributed(for: block, spec: spec)
            let height = measuredTextHeight(attr, width: width)
            let view = makeTextView(attr, width: width, height: height, wrap: true)
            let container = ChatFlipView(frame: NSRect(x: 0, y: 0, width: width, height: height))
            container.addSubview(view)
            return container
        case .quote(let runs):
            let attr = attributed(for: .quote(runs), spec: spec)
            let textWidth = max(0, width - Theme.Chat.quoteIndent)
            let height = measuredTextHeight(attr, width: textWidth)
            let container = ChatFlipView(frame: NSRect(x: 0, y: 0, width: width, height: height))
            let bar = ChatFlipView(frame: NSRect(x: 0, y: 0, width: Theme.Chat.quoteBarWidth, height: height))
            bar.wantsLayer = true
            bar.layer?.backgroundColor = Theme.Color.line.cgColor
            container.addSubview(bar)
            let view = makeTextView(attr, width: textWidth, height: height, wrap: true)
            view.frame.origin = NSPoint(x: Theme.Chat.quoteIndent, y: 0)
            container.addSubview(view)
            return container
        case .rule:
            let height = 2 * Theme.Chat.ruleSpace + Theme.Chat.ruleHeight
            let container = ChatFlipView(frame: NSRect(x: 0, y: 0, width: width, height: height))
            let line = ChatFlipView(frame: NSRect(x: 0, y: Theme.Chat.ruleSpace, width: width, height: Theme.Chat.ruleHeight))
            line.wantsLayer = true
            line.layer?.backgroundColor = Theme.Color.line.cgColor
            container.addSubview(line)
            return container
        case .code(let language, let code):
            return makeCodeBlock(language: language, code: code, width: width, copyRowID: copyRowID)
        case .table(let header, let rows):
            return makeTable(header: header, rows: rows, width: width)
        }
    }

    private func makeCodeBlock(language: String, code: String, width: CGFloat, copyRowID: String?) -> NSView {
        let height = codeBlockHeight(code)
        let box = ChatFlipView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        box.wantsLayer = true
        box.layer?.backgroundColor = Theme.Color.surface.cgColor
        box.layer?.cornerRadius = Theme.Chat.codeBlockRadius
        box.layer?.borderWidth = 1
        box.layer?.borderColor = Theme.Color.line.cgColor

        if !language.isEmpty {
            let label = oneLineLabel(language, font: Theme.Font.mono(Theme.Chat.codeBlockHeadSize), color: Theme.Color.mute)
            label.frame.origin = NSPoint(x: Theme.Chat.codeBlockPaddingX, y: (Theme.Chat.codeBlockHeadHeight - label.frame.height) / 2 + 1)
            box.addSubview(label)
        }

        if let copyRowID {
            let copy = ListButton(id: ChatListID.copy(copyRowID))
            copy.attributedTitle = NSAttributedString(string: "Copy", attributes: [.font: Theme.Font.mono(Theme.Chat.codeBlockHeadSize), .foregroundColor: Theme.Color.mute])
            copy.frame.size = copy.fittingSize
            copy.frame.origin = NSPoint(x: width - Theme.Chat.codeBlockPaddingX - copy.frame.width, y: (Theme.Chat.codeBlockHeadHeight - copy.frame.height) / 2 + 1)
            copy.onClick = { [weak self] in self?.copyCode(code, button: copy) }
            box.addSubview(copy)
        }

        let separator = ChatFlipView(frame: NSRect(x: 1, y: 1 + Theme.Chat.codeBlockHeadHeight, width: max(0, width - 2), height: 1))
        separator.wantsLayer = true
        separator.layer?.backgroundColor = Theme.Color.line.cgColor
        box.addSubview(separator)

        let attr = codeAttributed(code)
        let lines = codeLineCount(code)
        let textHeight = CGFloat(lines) * scaled(Theme.Chat.codeBlockLineHeight)
        let innerWidth = max(0, width - 2 * Theme.Chat.codeBlockPaddingX)
        let textWidth = max(innerWidth, measuredTextWidth(attr) + 1)
        let text = makeTextView(attr, width: textWidth, height: textHeight, wrap: false)
        let codeTop = 1 + Theme.Chat.codeBlockHeadHeight + 1
        let scroll = makeHorizontalScroll(frame: NSRect(x: Theme.Chat.codeBlockPaddingX, y: codeTop, width: innerWidth, height: 2 * Theme.Chat.codeBlockPaddingY + textHeight), document: text)
        box.addSubview(scroll)
        return box
    }

    private func copyCode(_ code: String, button: NSButton) {
        pasteboard.clearContents()
        _ = pasteboard.setString(code, forType: .string)
        button.title = "Copied"
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            button.title = "Copy"
        }
    }

    private func makeTable(header: [[InlineRun]], rows: [[[InlineRun]]], width: CGFloat) -> NSView {
        let columns = max(1, header.count)
        var widths = [CGFloat](repeating: 0, count: columns)
        for c in 0..<columns {
            widths[c] = max(widths[c], cellWidth(header[c], bold: true))
        }
        for row in rows {
            for c in 0..<columns where c < row.count {
                widths[c] = max(widths[c], cellWidth(row[c], bold: false))
            }
        }
        let tableWidth = 2 + widths.reduce(0, +) + CGFloat(columns - 1)
        let total = 1 + rows.count
        let height = 2 + CGFloat(total) * scaled(Theme.Chat.tableLineHeight) + CGFloat(total - 1)

        let grid = ChatFlipView(frame: NSRect(x: 0, y: 0, width: tableWidth, height: height))
        grid.wantsLayer = true
        grid.layer?.borderWidth = 1
        grid.layer?.borderColor = Theme.Color.line.cgColor
        grid.layer?.cornerRadius = Theme.Chat.tableRadius
        grid.layer?.masksToBounds = true

        // Column separators.
        var x: CGFloat = 1
        for c in 0..<columns {
            x += widths[c]
            if c < columns - 1 {
                let line = ChatFlipView(frame: NSRect(x: x, y: 0, width: 1, height: height))
                line.wantsLayer = true
                line.layer?.backgroundColor = Theme.Color.line.cgColor
                grid.addSubview(line)
                x += 1
            }
        }
        // Row separators.
        var y: CGFloat = 1 + scaled(Theme.Chat.tableLineHeight)
        for _ in 0..<(total - 1) {
            let line = ChatFlipView(frame: NSRect(x: 0, y: y, width: tableWidth, height: 1))
            line.wantsLayer = true
            line.layer?.backgroundColor = Theme.Color.line.cgColor
            grid.addSubview(line)
            y += 1 + scaled(Theme.Chat.tableLineHeight)
        }
        // Cells.
        func addCell(_ cell: [InlineRun], column: Int, top: CGFloat, bold: Bool) {
            let x = 1 + widths.prefix(column).reduce(0, +) + CGFloat(column)
            let text = cellText(cell)
            let label = oneLineLabel(text, font: Theme.Font.ui(scaled(Theme.Chat.tableTextSize), bold ? .semibold : .regular), color: bold ? Theme.Color.text : Theme.Color.body, truncating: false)
            label.frame = NSRect(x: x + Theme.Chat.tableCellPadding, y: top + (scaled(Theme.Chat.tableLineHeight) - label.fittingSize.height) / 2, width: label.fittingSize.width, height: label.fittingSize.height)
            grid.addSubview(label)
        }
        var top: CGFloat = 1
        for c in 0..<columns { addCell(c < header.count ? header[c] : [], column: c, top: top, bold: true) }
        top += scaled(Theme.Chat.tableLineHeight) + 1
        for row in rows {
            for c in 0..<columns { addCell(c < row.count ? row[c] : [], column: c, top: top, bold: false) }
            top += scaled(Theme.Chat.tableLineHeight) + 1
        }

        if tableWidth > width + 0.5 {
            return makeHorizontalScroll(frame: NSRect(x: 0, y: 0, width: width, height: height), document: grid)
        }
        // The cell forces the width of the content, so the grid sits in a
        // full-width container: the border hugs the columns.
        let container = ChatFlipView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        container.addSubview(grid)
        return container
    }

    private func cellText(_ cell: [InlineRun]) -> String {
        cell.map(\.text).joined()
    }

    private func cellWidth(_ cell: [InlineRun], bold: Bool) -> CGFloat {
        let font = Theme.Font.ui(scaled(Theme.Chat.tableTextSize), bold ? .semibold : .regular)
        return measuredLabelWidth(cellText(cell), font: font) + 2 * Theme.Chat.tableCellPadding
    }

    // MARK: - The end of a turn, a notice, "Working"

    /// Card A912. The meta line of the web (590): one sentence in `mute`,
    /// "Opus 5.5 at 2:15 PM, worked for 48s", then the status after a
    /// period, in `del` when it is an error.
    static func turnEndSentence(_ turnEnd: TurnEndRow) -> (text: String, status: String?) {
        var text = [turnEnd.model, turnEnd.time].filter { !$0.isEmpty }.joined(separator: " at ")
        if !turnEnd.duration.isEmpty {
            text += text.isEmpty ? "Worked for \(turnEnd.duration)" : ", worked for \(turnEnd.duration)"
        }
        guard let status = turnEnd.status, !status.isEmpty else { return (text, nil) }
        return (text, text.isEmpty ? status : ". " + status)
    }

    private func makeTurnEnd(_ turnEnd: TurnEndRow, width: CGFloat) -> NSView {
        let height = scaled(Theme.Chat.turnEndLineHeight)
        let container = ChatFlipView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let sentence = Self.turnEndSentence(turnEnd)
        let font = NSFont.monospacedDigitSystemFont(ofSize: scaled(Theme.Chat.turnEndSize), weight: .regular)
        // Card A925. An attributed text is cut as its paragraph style says,
        // not as the label does: without this its end is clipped in the
        // middle of a glyph, with no "…".
        let cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byTruncatingTail
        let text = NSMutableAttributedString(string: sentence.text, attributes: [.font: font, .foregroundColor: Theme.Color.mute, .paragraphStyle: cut])
        if let status = sentence.status {
            text.append(NSAttributedString(string: status, attributes: [.font: font, .foregroundColor: turnEnd.isError ? Theme.Color.del : Theme.Color.mute, .paragraphStyle: cut]))
        }
        let label = oneLineLabel("", font: font, color: Theme.Color.mute, truncating: true)
        label.attributedStringValue = text
        let size = label.fittingSize
        let x = agentMark.place(in: container, chat: look.showsTimes ? currentChatID : nil,
                                gap: Theme.Chat.turnEndGap, scale: window?.backingScaleFactor ?? 1)
        label.frame = NSRect(x: x, y: (height - size.height) / 2, width: min(width - x, size.width), height: size.height)
        label.toolTip = text.string
        container.addSubview(label)
        return container
    }

    /// Card A41. The height of a notice with an action: see `.notice` in
    /// the doc comment of the view.
    private func noticeWithButtonsHeight(_ notice: NoticeRow) -> CGFloat {
        let text = measuredTextHeight(noticeAttributed(notice), width: contentWidth)
        return text + noticeButtonsHeight(shownNoticeButtons(notice))
    }

    /// Card A41. The view of a notice with an action, of that height.
    private func makeNoticeWithButtons(_ notice: NoticeRow) -> NSView {
        let attr = noticeAttributed(notice)
        let textHeight = measuredTextHeight(attr, width: contentWidth)
        let buttons = shownNoticeButtons(notice)
        let height = textHeight + noticeButtonsHeight(buttons)
        let container = NoticeBlockView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: height))
        let view = makeTextView(attr, width: contentWidth, height: textHeight, wrap: true)
        view.identifier = NSUserInterfaceItemIdentifier(ChatListID.noticeText(notice.id))
        container.addSubview(view)

        let rowID = notice.id
        for (index, place) in noticeButtonPlaces(buttons).enumerated() {
            let first = index == 0
            let label = oneLineLabel(buttons[index].title, font: noticeButtonFont, color: first ? Theme.Color.bg : Theme.Color.text)
            let frame = NSRect(x: place.x, y: textHeight + Theme.Chat.noticeButtonsTop + place.y, width: place.width, height: Theme.Chat.noticeButtonHeight)
            let button = NoticeButtonControl(id: ChatListID.noticeButton(rowID, index), frame: frame, label: label, fill: first ? Theme.Color.text : Theme.Color.raised)
            let action = buttons[index].action
            button.onClick = { [weak self] in self?.onAction?(.notice(rowID: rowID, action)) }
            if let off = currentOffReason, action.sendsForTheWorkspace {
                button.isEnabled = false
                button.alphaValue = Theme.Chat.approvalOffOpacity
                button.toolTip = off
            }
            container.addSubview(button)
        }
        return container
    }

    private var noticeButtonFont: NSFont { Theme.Font.ui(Theme.Chat.noticeButtonSize, .medium) }

    private func noticeAttributed(_ notice: NoticeRow) -> NSAttributedString {
        let color: NSColor
        switch notice.level {
        case .warning: color = Theme.Color.amber
        case .error: color = Theme.Color.del
        default: color = Theme.Color.mute
        }
        return NSAttributedString(string: notice.text, attributes: [
            .font: Theme.Font.ui(Theme.Chat.noticeSize), .foregroundColor: color, .paragraphStyle: paragraphStyle(lineHeight: Theme.Chat.noticeLineHeight),
        ])
    }

    /// The buttons of a notice, none when its owner keeps it.
    private func shownNoticeButtons(_ notice: NoticeRow) -> [NoticeButton] {
        guard !currentKept.contains(notice.id) else { return [] }
        return NoticeActions.buttons(action: notice.action, subject: notice.subject, text: notice.text, context: currentNoticeContext)
    }

    /// Where each button goes, from the left of the buttons block and its
    /// top: a button that would pass the right edge starts a new row.
    private func noticeButtonPlaces(_ buttons: [NoticeButton]) -> [(x: CGFloat, y: CGFloat, width: CGFloat)] {
        var places: [(x: CGFloat, y: CGFloat, width: CGFloat)] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        for button in buttons {
            // Card A925. In a narrow column the padding gives way, down to
            // none; the title is never cut.
            let title = ceil(measuredLabelWidth(button.title, font: noticeButtonFont))
            let width = max(title, min(title + 2 * Theme.Chat.noticeButtonPaddingX, contentWidth))
            if x > 0, x + width > contentWidth {
                x = 0
                y += Theme.Chat.noticeButtonHeight + Theme.Chat.noticeButtonGap
            }
            places.append((x, y, width))
            x += width + Theme.Chat.noticeButtonGap
        }
        return places
    }

    private func noticeButtonsHeight(_ buttons: [NoticeButton]) -> CGFloat {
        guard let last = noticeButtonPlaces(buttons).last else { return 0 }
        return Theme.Chat.noticeButtonsTop + last.y + Theme.Chat.noticeButtonHeight
    }

    private func makeNotice(_ text: String, level: BNNoticeLevel) -> NSView {
        let color: NSColor
        switch level {
        case .warning: color = Theme.Color.amber
        case .error: color = Theme.Color.del
        default: color = Theme.Color.mute
        }
        let style = paragraphStyle(lineHeight: Theme.Chat.noticeLineHeight)
        let attr = NSAttributedString(string: text, attributes: [.font: Theme.Font.ui(Theme.Chat.noticeSize), .foregroundColor: color, .paragraphStyle: style])
        let height = measuredTextHeight(attr, width: contentWidth)
        let container = ChatFlipView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: height))
        let view = makeTextView(attr, width: contentWidth, height: height, wrap: true)
        container.addSubview(view)
        return container
    }

    private func makeWorking(_ working: WorkingRow) -> NSView {
        let height = Theme.Chat.workingLineHeight
        let container = ChatFlipView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: height))
        // Card A912. The web's sign (284, 623): a small arc that turns
        // slowly, still when the person asked for less motion, then the
        // text in `soft`.
        let size = Theme.Chat.workingDot
        let x = agentMark.place(in: container, chat: currentChatID, gap: Theme.Chat.workingGap,
                                scale: window?.backingScaleFactor ?? 1, working: true)
        let arc = ChatFlipView(frame: NSRect(x: x, y: ((height - size) / 2).rounded(), width: size, height: size))
        arc.wantsLayer = true
        let ring = CAShapeLayer()
        let line: CGFloat = 1.5
        ring.frame = arc.bounds
        ring.path = CGPath(ellipseIn: arc.bounds.insetBy(dx: line / 2, dy: line / 2), transform: nil)
        ring.fillColor = nil
        ring.lineWidth = line
        ring.strokeColor = Theme.Color.soft.withAlphaComponent(ChatAgentMark.trackAlpha).cgColor
        let head = CAShapeLayer()
        head.frame = arc.bounds
        head.path = ring.path
        head.fillColor = nil
        head.lineWidth = line
        head.strokeColor = Theme.Color.soft.cgColor
        head.strokeStart = 0
        head.strokeEnd = 0.25
        head.lineCap = .round
        if Motion.moves {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = -2 * CGFloat.pi
            turn.duration = ChatAgentMark.turnDuration
            turn.repeatCount = .infinity
            head.add(turn, forKey: "turn")
        }
        arc.layer?.addSublayer(ring)
        arc.layer?.addSublayer(head)
        container.addSubview(arc)
        let label = oneLineLabel(working.text, font: Theme.Font.ui(Theme.Chat.workingSize), color: Theme.Color.soft, truncating: true)
        let start = arc.frame.maxX + Theme.Chat.workingGap
        label.frame.origin = NSPoint(x: start, y: (height - label.frame.height) / 2)
        if label.frame.width > contentWidth - start {
            label.frame.size.width = max(0, contentWidth - start)
            label.toolTip = working.text
        }
        container.addSubview(label)
        ChatBlockViews.animateActivity(label)
        return container
    }

    // MARK: - Inline text

    private func attributed(for block: ChatTextBlock, spec: TextSpec) -> NSAttributedString {
        switch block {
        case .paragraph(let runs):
            return makeAttributed(runs, spec: spec, color: spec.textColor, paragraph: paragraphStyle(lineHeight: spec.lineHeight))
        case .heading(let level, let runs):
            let size: CGFloat
            switch level {
            case 1: size = scaled(Theme.Chat.heading1Size)
            case 2: size = scaled(Theme.Chat.heading2Size)
            default: size = scaled(Theme.Chat.heading3Size)
            }
            let style = paragraphStyle(lineHeight: size * Theme.Chat.headingLineHeightFactor)
            return makeAttributed(runs, spec: spec, color: Theme.Color.text, font: Theme.Font.ui(size, Theme.Chat.headingWeight), baseSize: size, paragraph: style)
        case .listItem(let ordinal, let depth, let runs):
            let indent = CGFloat(depth) * Theme.Chat.listLevelIndent
            let textIndent = indent + Theme.Chat.listIndent
            let style = NSMutableParagraphStyle()
            style.minimumLineHeight = spec.lineHeight
            style.maximumLineHeight = spec.lineHeight
            style.firstLineHeadIndent = indent
            style.headIndent = textIndent
            style.tabStops = [NSTextTab(textAlignment: .left, location: textIndent)]
            let mark = ordinal.map { "\($0)." } ?? "•"
            let result = NSMutableAttributedString(string: mark + "\t", attributes: spec.attributes(color: Theme.Color.faint, paragraph: style))
            result.append(makeAttributed(runs, spec: spec, color: spec.textColor, paragraph: style))
            return result
        case .quote(let runs):
            return makeAttributed(runs, spec: spec, color: Theme.Color.soft, paragraph: paragraphStyle(lineHeight: spec.lineHeight))
        case .code, .table, .rule:
            return NSAttributedString()
        }
    }

    private func makeAttributed(_ runs: [InlineRun], spec: TextSpec, color: NSColor, font: NSFont? = nil, baseSize: CGFloat? = nil, paragraph: NSParagraphStyle) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for run in runs {
            var runFont = font ?? spec.baseFont
            let size = baseSize ?? spec.baseSize
            if run.style.contains(.bold) { runFont = Theme.Font.ui(size, Theme.Chat.boldWeight) }
            if run.style.contains(.italic) { runFont = italicFont(runFont) }
            var attrs = spec.attributes(color: color, paragraph: paragraph, font: runFont)
            if run.style.contains(.code) {
                attrs[.font] = Theme.Font.mono(spec.codeSize)
                // The quiet design keeps code in the text color: red is for what failed.
                attrs[.foregroundColor] = look.notion && !Quiet.on ? Theme.Color.del : Theme.Color.text
                attrs[inlineCodeKey] = true
            }
            if run.style.contains(.strike) { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link, let url = webURL(link) {
                attrs[.link] = url
                attrs[.toolTip] = link
                attrs[.foregroundColor] = Theme.Color.text
                if Theme.Chat.linkWeight != .regular, !run.style.contains(.code) { attrs[.font] = Theme.Font.ui(size, Theme.Chat.linkWeight) }
            } else if let source = run.chatFileSource {
                attrs[.chatFileSource] = source
            }
            let start = result.length
            result.append(NSAttributedString(string: run.text, attributes: attrs))
            // Card A912. The web's code has its padding inside it: the words
            // around it step aside by that much, so its background never
            // touches them. A kern after a character widens the space after it.
            let side = Theme.Chat.codeSideSpace
            if side > 0, run.style.contains(.code), !run.text.isEmpty {
                // On whole characters: an emoji is two units of UTF-16.
                let text = result.string as NSString
                if start > 0 { result.addAttribute(.kern, value: side, range: text.rangeOfComposedCharacterSequence(at: start - 1)) }
                result.addAttribute(.kern, value: side, range: text.rangeOfComposedCharacterSequence(at: result.length - 1))
            }
        }
        if look.notion, let fileListing { result.reserveFileGlyphs(fileListing) }
        return result
    }

    private func webURL(_ text: String) -> URL? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return nil }
        return ["http", "https", "mailto"].contains(scheme) ? url : nil
    }

    private func codeAttributed(_ code: String) -> NSAttributedString {
        NSAttributedString(string: code, attributes: [
            .font: Theme.Font.mono(scaled(Theme.Chat.codeBlockSize)),
            .foregroundColor: Theme.Color.body,
            .paragraphStyle: paragraphStyle(lineHeight: scaled(Theme.Chat.codeBlockLineHeight)),
        ])
    }

    private func paragraphStyle(lineHeight: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        return style
    }

    private func italicFont(_ font: NSFont) -> NSFont {
        NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
    }

    // MARK: - Text views

    private func stepFileView(_ source: String, name: NSTextField) -> NSView {
        let attr = NSMutableAttributedString(attributedString: name.attributedStringValue)
        attr.addAttribute(.chatFileSource, value: source, range: NSRange(location: 0, length: attr.length))
        var space: CGFloat = 0
        if look.notion, fileListing?.reference(source) != nil, attr.length > 0 {
            let side = min(Theme.Bar.fileGlyph, name.frame.height)
            if name.frame.width >= side + Theme.Chat.codeSideSpace {
                space = side + Theme.Chat.codeSideSpace
                let style = NSMutableParagraphStyle()
                style.firstLineHeadIndent = space
                attr.addAttributes([.chatFileGlyph: side, .paragraphStyle: style], range: NSRange(location: 0, length: attr.length))
            }
        }
        let view = makeTextView(attr, width: min(name.frame.width, name.fittingSize.width + space), height: name.frame.height, wrap: true)
        view.textContainer?.maximumNumberOfLines = 1
        view.textContainer?.lineBreakMode = .byTruncatingTail
        view.toolTip = source
        view.isStepName = true
        return view
    }

    private func makeTextView(_ attr: NSAttributedString, width: CGFloat, height: CGFloat, wrap: Bool) -> ChatTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: wrap ? max(width, 1) : CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = wrap
        container.heightTracksTextView = false
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        storage.setAttributedString(attr)

        let view = ChatTextView(frame: NSRect(x: 0, y: 0, width: width, height: height), textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isRichText = true
        view.focusRingType = .none
        view.delegate = self
        view.linkTextAttributes = [
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: Theme.Chat.linkUnderline,
            .foregroundColor: Theme.Color.text,
        ]
        view.textStorage?.setAttributedString(attr)
        if view.updateFileLinks(fileListing) {
            view.drawsFileGlyphs = look.notion
            fileViews.add(view)
        }
        if !wrap {
            view.isHorizontallyResizable = true
            view.isVerticallyResizable = false
            view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        } else {
            view.isHorizontallyResizable = false
            view.isVerticallyResizable = false
        }
        return view
    }

    private func makeHorizontalScroll(frame: NSRect, document: NSView) -> NSScrollView {
        let scroll = NSScrollView(frame: frame)
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.contentView.drawsBackground = false
        scroll.documentView = document
        return scroll
    }

    // MARK: - Measuring

    private func measuredTextHeight(_ attr: NSAttributedString, width: CGFloat) -> CGFloat {
        guard attr.length > 0 else { return 0 }
        let storage = NSTextStorage(attributedString: attr)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: max(width, 1), height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        return layout.usedRect(for: container).height
    }

    /// A space at a soft wrap belongs to the text but shouldn't widen the bubble.
    private func measuredUsedWidth(_ attr: NSAttributedString, width: CGFloat) -> CGFloat {
        guard attr.length > 0 else { return 0 }
        let storage = NSTextStorage(attributedString: attr)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: max(width, 1), height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let all = layout.glyphRange(for: container)
        var widest: CGFloat = 0
        layout.enumerateLineFragments(forGlyphRange: all) { _, used, _, glyphs, _ in
            guard used.maxX > widest else { return }
            var right = used.maxX
            if NSMaxRange(glyphs) < NSMaxRange(all) {
                var visible = glyphs
                while visible.length > 0, layout.propertyForGlyph(at: NSMaxRange(visible) - 1).contains(.elastic) {
                    visible.length -= 1
                }
                if visible != glyphs, visible.length > 0 {
                    right = min(right, layout.boundingRect(forGlyphRange: visible, in: container).maxX)
                }
            }
            widest = max(widest, right)
        }
        return widest
    }

    private func measuredTextWidth(_ attr: NSAttributedString) -> CGFloat {
        guard attr.length > 0 else { return 0 }
        let storage = NSTextStorage(attributedString: attr)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 1_000_000, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        return layout.usedRect(for: container).width
    }

    private func measuredLabelWidth(_ text: String, font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    /// The width a one-line label needs for its whole text. Its
    /// `intrinsicContentSize` is some points too narrow.
    private func labelFittingWidth(_ text: String, font: NSFont) -> CGFloat {
        oneLineLabel(text, font: font, color: Theme.Color.body).fittingSize.width
    }

    private func isListItem(_ block: ChatTextBlock) -> Bool {
        if case .listItem = block { return true }
        return false
    }

    // MARK: - Small views

    private func oneLineLabel(_ text: String, font: NSFont, color: NSColor, truncating: Bool = false) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        field.maximumNumberOfLines = 1
        field.lineBreakMode = truncating ? .byTruncatingTail : .byClipping
        field.isEditable = false
        field.isSelectable = false
        field.isBezeled = false
        field.drawsBackground = false
        field.cell?.usesSingleLineMode = true
        field.frame.size = field.fittingSize
        return field
    }

    private func timeLabel(_ text: String, size: CGFloat, color: NSColor) -> NSTextField {
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
        let field = oneLineLabel(text, font: font, color: color)
        return field
    }

    private func symbolView(_ name: String, size: CGFloat, color: NSColor) -> NSImageView {
        let view = NSImageView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .regular))
        view.contentTintColor = color
        view.imageScaling = .scaleProportionallyDown
        return view
    }
}

// MARK: - The table

extension ChatListView: NSTableViewDataSource, NSTableViewDelegate {
    public func numberOfRows(in tableView: NSTableView) -> Int {
        tableRows.count
    }

    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row >= 0, row < tableRows.count, currentWidth > 0 else { return 0 }
        if let moving = toggle?.height(tableRows[row].id) { return moving }
        return finalHeight(row)
    }

    /// The height of a row once nothing moves.
    private func finalHeight(_ row: Int) -> CGFloat {
        let chatRow = tableRows[row]
        let key = cacheKey(chatRow.id)
        if let cached = heightCache[key] { return cached }
        let value = height(of: chatRow)
        heightCache[key] = value
        return value
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < tableRows.count else { return nil }
        let chatRow = tableRows[row]
        let cell = ChatRowCell()
        cell.identifier = NSUserInterfaceItemIdentifier(ChatListID.row(chatRow.id))
        // A row that grows is made at its full height: it is cut while it moves.
        let rowHeight = currentWidth > 0 ? finalHeight(row) : 0
        let gap = gapHeight(chatRow.gapAbove)
        let content = contentView(of: chatRow, width: contentWidth)
        cell.install(content, gap: gap, contentHeight: max(0, rowHeight - gap))
        if case .user(let user) = chatRow, user.restorePoint != nil {
            cell.restoreButton = findRestore(in: content, id: ChatListID.restore(chatRow.id))
        }
        return cell
    }

    private func findRestore(in root: NSView, id: String) -> NSButton? {
        if let button = root as? NSButton, button.identifier?.rawValue == id { return button }
        for child in root.subviews {
            if let hit = findRestore(in: child, id: id) { return hit }
        }
        return nil
    }
}

// MARK: - Text view delegate

extension ChatListView: NSTextViewDelegate {
    public func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let file = link as? ChatFileReference, file.workspace == fileListing?.workspace, textView.isDescendant(of: self),
           let storage = textView.textStorage, (0..<storage.length).contains(charIndex),
           storage.attribute(.link, at: charIndex, effectiveRange: nil) as? ChatFileReference === file {
            onFileReference?(file)
        } else if let url = link as? URL, let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) {
            onAction?(.openLink(url))
        }
        return true
    }
}

// MARK: - The Chat page (card A939)

/// What the Chat page changes in the rows, as `ChatSettings` said at its last change.
private struct RowLook: Equatable {
    var notion: Bool
    var showsThinking: Bool
    var opensTools: Bool
    var showsTimes: Bool
    /// Card A951. The chat text size of the Appearance page.
    var chatSize: CGFloat
    /// Card A1201. The steps of a start that runs show open.
    var opensStartSteps: Bool

    @MainActor
    init(_ settings: ChatSettings, _ appearance: AppearanceSettings) {
        notion = appearance.layout == .notion
        showsThinking = settings.showsThinking
        opensTools = settings.opensTools
        showsTimes = settings.showsTimes
        chatSize = appearance.chatSize
        opensStartSteps = settings.opensStartSteps
    }

    /// The chat's sizes against the theme's: 1 at the default size.
    var scale: CGFloat { chatSize / Theme.Chat.textSize }
}

extension ChatRow {
    fileprivate var liveSummaryID: String? {
        guard case .reasoning(let thought) = self, thought.isStreaming, !thought.redacted, !thought.text.isEmpty else { return nil }
        return thought.id
    }

    /// The same row with another gap above it.
    fileprivate func withGap(_ gap: ChatGap) -> ChatRow {
        switch self {
        case .user(var row): row.gapAbove = gap; return .user(row)
        case .text(var row): row.gapAbove = gap; return .text(row)
        case .reasoning(var row): row.gapAbove = gap; return .reasoning(row)
        case .tools(var row): row.gapAbove = gap; return .tools(row)
        case .approval(var row): row.gapAbove = gap; return .approval(row)
        case .turnEnd(var row): row.gapAbove = gap; return .turnEnd(row)
        case .notice(var row): row.gapAbove = gap; return .notice(row)
        case .restored(var row): row.gapAbove = gap; return .restored(row)
        case .working(var row): row.gapAbove = gap; return .working(row)
        }
    }
}

// MARK: - The private views

/// A view whose y grows downwards.
private final class ChatFlipView: NSView {
    override var isFlipped: Bool { true }
}

/// The content of a notice with buttons. Its buttons are controls that a
/// person can press at once, so its cell is laid out as soon as it is in a
/// window, not at the next pass of the table.
private final class NoticeBlockView: NSView {
    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, let cell = superview else { return }
        cell.layoutSubtreeIfNeeded()
    }
}

/// A button under a notice: a control with a label, a rounded fill and no
/// border. A click calls `onClick` and changes nothing.
private final class NoticeButtonControl: NSControl {
    var onClick: (@MainActor () -> Void)?

    init(id: String, frame: NSRect, label: NSTextField, fill: NSColor) {
        super.init(frame: frame)
        identifier = NSUserInterfaceItemIdentifier(id)
        wantsLayer = true
        layer?.cornerRadius = Theme.Chat.noticeButtonRadius
        layer?.backgroundColor = fill.cgColor
        label.frame.origin = NSPoint(x: ((frame.width - label.frame.width) / 2).rounded(), y: ((frame.height - label.frame.height) / 2).rounded())
        addSubview(label)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label.stringValue)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("NoticeButtonControl is made in code") }

    override var isFlipped: Bool { true }

    /// The label never takes the click: the control does.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    /// The control keeps the mouse-down. The one of `NSControl` (there is
    /// no cell) passes it on to the table, whose tracking loop then takes
    /// the mouse-up, and `mouseUp` never comes.
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?()
    }

    override func performClick(_ sender: Any?) {
        guard isEnabled else { return }
        onClick?()
    }
}

/// One cell of the table: the content of a row, at the bottom of the row.
private final class ChatRowCell: NSView {
    var gap: CGFloat = 0
    var contentHeight: CGFloat = 0
    weak var restoreButton: NSButton?
    private var content: NSView?

    override var isFlipped: Bool { true }

    /// Only the presentation moves. The scroll anchor and hit targets keep
    /// their final positions even when a new row arrives mid-animation.
    func animateArrival() {
        wantsLayer = true
        let rise = CABasicAnimation(keyPath: "transform.translation.y")
        rise.fromValue = Theme.Chat.gapListItem
        rise.toValue = 0
        rise.duration = Theme.Chat.toggleDuration
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = Theme.Chat.fadeInDuration
        let group = CAAnimationGroup()
        group.animations = [rise, fade]
        group.duration = rise.duration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer?.add(group, forKey: "chatArrival")
    }

    func install(_ view: NSView, gap: CGFloat, contentHeight: CGFloat) {
        content?.removeFromSuperview()
        content = view
        self.gap = gap
        self.contentHeight = max(0, contentHeight)
        addSubview(view)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let content else { return }
        let outer = min(Theme.Chat.columnWidth, bounds.width)
        let inset = max(0, (bounds.width - outer) / 2) + Theme.Chat.sidePadding
        let width = max(0, outer - 2 * Theme.Chat.sidePadding)
        content.frame = NSRect(x: inset, y: gap, width: width, height: contentHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { restoreButton?.alphaValue = 1 }
    override func mouseExited(with event: NSEvent) { restoreButton?.alphaValue = 0 }
}

/// A button without a border. A click calls `onClick` and changes nothing.
private final class ListButton: NSButton {
    var onClick: (@MainActor () -> Void)?

    init(id: String) {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(id)
        isBordered = false
        bezelStyle = .regularSquare
        title = ""
        imagePosition = .noImage
        setButtonType(.momentaryChange)
        target = self
        action = #selector(fire)
        focusRingType = .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("ListButton is made in code") }

    @objc private func fire() { onClick?() }

    override var isFlipped: Bool { true }
}

/// Draws the rounded background of inline code behind its text. For each run
/// marked `inlineCodeKey` it builds a box around the code font of the line
/// (`ascender` to `descender`), so the box is centered on the text and not on
/// the taller line fragment, and pads it with `codePaddingX` and
/// `codePaddingY`.
final class ChatTextView: NSTextView {
    var drawsFileGlyphs = false
    var isStepName = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        // A step without a verified file keeps the whole row for disclosure.
        if isStepName, let storage = textStorage, storage.length > 0,
           storage.attribute(.link, at: 0, effectiveRange: nil) == nil { return nil }
        return super.hitTest(point)
    }

    override func drawBackground(in rect: NSRect) {
        Theme.Chat.codeBackground.setFill()
        for box in inlineCodeBoxes() {
            NSBezierPath(roundedRect: box, xRadius: Theme.Chat.codeRadius, yRadius: Theme.Chat.codeRadius).fill()
        }
        for mark in fileGlyphs() where rect.intersects(mark.rect) {
            PaletteGlyph.file(mark.file.path).draw(in: mark.rect, size: mark.rect.width, color: Theme.Color.soft, stroke: Theme.Bar.fileStroke)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 1, event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty,
           let mark = fileGlyphs().first(where: { $0.rect.contains(point) }) {
            clicked(onLink: mark.file, at: mark.index)
        } else {
            super.mouseDown(with: event)
        }
    }

    /// The boxes behind inline code, one for each line that a run covers, in
    /// the coordinates of the view.
    func inlineCodeBoxes() -> [NSRect] {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage else { return [] }
        let origin = textContainerOrigin
        let full = NSRange(location: 0, length: storage.length)
        var boxes: [NSRect] = []
        storage.enumerateAttribute(inlineCodeKey, in: full, options: []) { value, range, _ in
            guard value != nil else { return }
            let font = (storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont) ?? Theme.Font.mono(Theme.Chat.codeSize)
            let glyphRange = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            layout.enumerateLineFragments(forGlyphRange: glyphRange) { fragment, _, _, lineGlyphRange, _ in
                let part = NSIntersectionRange(glyphRange, lineGlyphRange)
                guard part.length > 0 else { return }
                // `location(forGlyphAt:)` is relative to its line fragment: a
                // run that wrapped was drawn on the first line (the lead, after A23).
                let baseline = fragment.minY + layout.location(forGlyphAt: part.location).y
                var span = layout.boundingRect(forGlyphRange: part, in: container)
                // The room after the code (card A912) is a kern on its last
                // character, and the bounding rect holds it: it is the padding.
                let lastCharacter = layout.characterIndexForGlyph(at: NSMaxRange(part) - 1)
                if storage.attribute(.chatFileGlyph, at: lastCharacter, effectiveRange: nil) != nil {
                    span.size.width -= Theme.Chat.codeSideSpace
                } else if lastCharacter == NSMaxRange(range) - 1, let kern = storage.attribute(.kern, at: lastCharacter, effectiveRange: nil) as? CGFloat {
                    span.size.width -= kern
                }
                let top = baseline - font.ascender
                var box = NSRect(x: span.minX, y: top, width: span.width, height: font.ascender - font.descender)
                box = box.insetBy(dx: -Theme.Chat.codePaddingX, dy: -Theme.Chat.codePaddingY)
                boxes.append(box.offsetBy(dx: origin.x, dy: origin.y))
            }
        }
        return boxes
    }
}

/// Card A924. The table of a chat list: it tells a press of the mouse
/// before it handles it (a row, or the room under the rows, takes the
/// press and does not pass it on).
@MainActor
final class ChatTableView: NSTableView {
    var onMouseDown: (@MainActor () -> Void)?

    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
        super.mouseDown(with: event)
    }
}
