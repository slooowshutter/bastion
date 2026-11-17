import AppKit
import PitwallKit

// Card A26b. The code view of the app (PLAN.md B18): an `NSTextView` with
// line numbers, the colors of `Theme.Code` from `SyntaxRules`, "find" and
// "go to line". The peek (card A25b) shows it read-only, the editor (card
// A26c) lets the owner write in it. CONTRACTS-6.md 3.6.

/// What the owner did in a code view.
public enum CodeViewAction: Equatable, Sendable {
    /// The text changed by the hand of the owner (a key, a paste, a cut,
    /// an undo). The owner of the view reads `text`.
    case textChanged
    /// cmd-S, in a view that can be edited.
    case save
}

/// The identifiers of the views of a code view.
public enum CodeViewID {
    /// The `NSTextView` with the code.
    public static let text = "code.text"
    /// The column of the line numbers.
    public static let gutter = "code.gutter"
    /// The bar of "find", its text field, its count ("2 of 7"), and its
    /// three buttons.
    public static let findBar = "code.find"
    public static let findField = "code.find.field"
    public static let findCount = "code.find.count"
    public static let findPrevious = "code.find.previous"
    public static let findNext = "code.find.next"
    public static let findClose = "code.find.close"
    /// The bar of "go to line" and its text field.
    public static let lineBar = "code.line"
    public static let lineField = "code.line.field"
}

/// A code view.
///
/// **The parts.** The view fills its bounds with `Theme.Color.bg` and holds
/// a scroll view (both scrollers, of the overlay style, no border). The
/// document of the scroll view is an `NSTextView` (a subclass, for the
/// keys) with the identifier `CodeViewID.text`:
/// - plain text only (`isRichText` false), no background of its own, undo
///   allowed, and none of the helpers of AppKit that change what is typed:
///   no automatic quotes, dashes, text replacement, spelling correction,
///   link detection or data detection;
/// - `Theme.Font.mono(Theme.Code.size)` in `Theme.Code.fg`, every line
///   `Theme.Code.lineHeight` high (the minimum and the maximum line height
///   of the paragraph style), tab stops every `Theme.Code.tabColumns`
///   columns of that font;
/// - lines never wrap: the text container is as wide as the longest line,
///   and the view scrolls sideways;
/// - a line fragment padding of 0, and around the text
///   `Theme.Code.paddingTop` above, `paddingBottom` under and
///   `paddingRight` at the right;
/// - a white insertion point (`Theme.Color.text`), and a selection in
///   white at 18 percent.
///
/// **The gutter** is at the left of the scroll view and does not scroll
/// sideways: a view (an `NSRulerView` of the scroll view, or a view beside
/// the clip view) with the identifier `CodeViewID.gutter`,
/// `Theme.Code.gutterWidth` wide, on `bg`. It draws the number of each
/// line that is on the screen, beside the first row of that line, right
/// aligned with `Theme.Code.gutterPaddingRight` to the code, in the font
/// of the code: `Theme.Code.gutter`, and `Theme.Code.gutterActive` for the
/// line of the cursor. A line is what ends at "\n"; an empty text has the
/// line 1; a text that ends with "\n" has one more, empty, line. The
/// gutter draws again when the text, the scroll place or the cursor changes.
///
/// **The line of the cursor** has `Theme.Code.activeLine` behind it, over
/// the whole width of the text, while the selection is empty.
///
/// **The colors.** After every change of the text and of `language`, the
/// view asks `SyntaxRules.spans(text, language:)` and sets the foreground
/// color of the whole text: `Theme.Code.fg`, and for each span the color of
/// `color(of:)`. It does this before the change returns to its caller (no
/// timer), inside one `beginEditing` and `endEditing` of the text storage,
/// and it is not an undo step and sends no action.
///
/// **Keys** go through `handleKey` first.
///
/// **Find.** A bar with the identifier `CodeViewID.findBar` at the top
/// right of the view, `Theme.Code.barInset` from the top and from the
/// right, over the code: `barWidth` by `barHeight`, `raised`, corners of
/// `barRadius`, a border of 1 in `lineStrong`. From the left, with
/// `barPaddingX` at the sides and `barGap` between the parts: a text field
/// (`CodeViewID.findField`, no border, no background, no focus ring,
/// `Theme.Font.ui(barTextSize)` in `text`, the placeholder "Find"), the
/// count (`CodeViewID.findCount`, `Theme.Font.ui(barMetaSize)`, `mute`),
/// and three buttons with the SF Symbols `chevron.up`
/// (`CodeViewID.findPrevious`), `chevron.down` (`CodeViewID.findNext`) and
/// `xmark` (`CodeViewID.findClose`), in `soft`. The bar is hidden until
/// `openFind()`.
/// - The matches are the places of the text of the field in the code,
///   with no regard to case, taken from the start, never overlapping. An
///   empty field has no match.
/// - Each change of the field (by its notification and by its action, as
///   in every field of part 6) searches again and makes the first match at
///   or after the cursor the current one (with none after it: the first of
///   the text).
/// - Every match has `Theme.Code.findMatch` behind it (a temporary
///   attribute of the layout manager: it is no change of the text). The
///   current match is also the selection of the text view and is scrolled
///   into the view.
/// - The count reads "<n> of <count>" (the current match from 1), "No
///   results" for a field with text and no match, and nothing for an
///   empty field.
/// - Return in the field and the button `findNext` go to the next match,
///   Shift+Return and `findPrevious` to the one before; both go around the
///   ends. With no match they do nothing.
/// - `closeFind()` (the button `findClose`, and Escape) hides the bar,
///   removes the backgrounds and gives the keyboard back to the code.
///
/// **Go to line.** A bar with the identifier `CodeViewID.lineBar` at the
/// same place and of the same look, with one text field
/// (`CodeViewID.lineField`, the placeholder "Go to line"). Return in the
/// field calls `goToLine` with its text and, when that answers true, hides
/// the bar and gives the keyboard back to the code. Escape hides it. Only
/// one of the two bars shows at a time.
///
/// The view lays out with no window on the screen, and a test reads and
/// drives it with no key window.
///
/// Card A916. A view made while the dock's window lives has the web's
/// lengths and the web's colors of these parts instead (`Theme.Code.Web`),
/// and takes the colors of a new theme with `applyColors()`.
@MainActor
public final class CodeView: NSView {
    private let scrollView = NSScrollView()
    private let gutter = GutterView()
    private let textView: CodeTextView
    /// Card A916. True for a view made while the dock's window lives
    /// (`Theme.Code.Web.isOn`): it has the web's lengths and colors.
    private let web: Bool
    /// The lengths of the code in the look of this view.
    let metrics: CodeMetrics
    private let findBar = CodeBarView()
    private let lineBar = CodeBarView()
    private let findField = CodeBarView.makeField(placeholder: "Find", id: CodeViewID.findField)
    private let lineField = CodeBarView.makeField(placeholder: "Go to line", id: CodeViewID.lineField)
    private let findCount = NSTextField(labelWithString: "")
    private let findPrevious = CodeBarView.makeIconButton("chevron.up", id: CodeViewID.findPrevious)
    private let findNext = CodeBarView.makeIconButton("chevron.down", id: CodeViewID.findNext)
    private let findClose = CodeBarView.makeIconButton("xmark", id: CodeViewID.findClose)

    private var storedLanguage: CodeLanguage?
    private var matches: [NSRange] = []
    private var current: Int?
    private var isColoring = false
    private var isApplyingText = false
    private var flashWork: DispatchWorkItem?

    /// The whole text. Setting it replaces the text, empties the undo
    /// stack, puts the cursor at the start, scrolls to the top, closes no
    /// bar, and sends no action. Setting the text that the view has
    /// already changes nothing (the cursor and the scroll place stay).
    public var text: String {
        get { textView.string }
        set {
            guard newValue != textView.string else { return }
            isApplyingText = true
            clearFlash()
            textView.undoManager?.removeAllActions()
            textView.string = newValue
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            isApplyingText = false
            updateActiveLine()
            recolor()
            needsLayout = true
        }
    }

    /// The language of the colors. `nil`: one color.
    public var language: CodeLanguage? {
        get { storedLanguage }
        set {
            guard newValue != storedLanguage else { return }
            storedLanguage = newValue
            recolor()
        }
    }

    /// False: the owner can select and copy, and cannot change the text.
    /// cmd-S then sends nothing.
    public var isEditable: Bool {
        get { textView.isEditable }
        set { textView.isEditable = newValue }
    }

    public var onAction: (@MainActor (CodeViewAction) -> Void)?

    /// An empty view that can be edited, with no language.
    public init() {
        web = Theme.Code.Web.isOn
        metrics = web ? .web : .design15
        textView = CodeTextView.make(metrics, selection: web ? Theme.Code.Web.selection : Theme.Code.selection)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.bg.cgColor
        build()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("CodeView is made in code")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// The color of a span: `Theme.Code.comment`, `.keyword`, `.string`
    /// or `.number`.
    public static func color(of color: CodeColor) -> NSColor {
        switch color {
        case .comment: Theme.Code.comment
        case .keyword: Theme.Code.keyword
        case .string: Theme.Code.string
        case .number: Theme.Code.number
        }
    }

    /// Card A916. The colors of the parts of the view in its look: design
    /// 15's (`Theme.Code`), or the web's (`Theme.Code.Web`), which follow
    /// the theme.
    var gutterColor: NSColor { web ? Theme.Code.Web.gutter : Theme.Code.gutter }
    var gutterActiveColor: NSColor { web ? Theme.Code.Web.gutterActive : Theme.Code.gutterActive }
    var activeLineColor: NSColor { web ? Theme.Code.Web.activeLine : Theme.Code.activeLine }
    var flashColor: NSColor { web ? Theme.Code.Web.flash : Theme.Code.flash }
    private var selectionColor: NSColor { web ? Theme.Code.Web.selection : Theme.Code.selection }

    /// Card A916. The colors of a new theme, which `Theme.style` holds
    /// already: the ground, the cursor, the selection, the numbers, the
    /// line of the cursor and the bars. The colors of the code stay.
    /// Design 15 never calls it.
    func applyColors() {
        layer?.backgroundColor = Theme.Color.bg.cgColor
        textView.insertionPointColor = Theme.Color.text
        textView.selectedTextAttributes = [.backgroundColor: findBar.isHidden ? selectionColor : Theme.Code.findCurrent]
        findCount.textColor = Theme.Color.mute
        for field in [findField, lineField] { field.textColor = Theme.Color.text }
        for button in [findPrevious, findNext, findClose] { button.contentTintColor = Theme.Color.soft }
        for bar in [findBar, lineBar] { bar.applyColors() }
        textView.needsDisplay = true
        gutter.needsDisplay = true
    }

    /// The count of lines: 1 for an empty text, and one more for each "\n".
    public var lineCount: Int {
        var count = 1
        for unit in textView.string.utf16 where unit == 0x0A { count += 1 }
        return count
    }

    /// The line of the cursor (of the start of the selection), from 1.
    public var cursorLine: Int {
        let location = textView.selectedRange().location
        guard location > 0 else { return 1 }
        let text = (textView.string as NSString).substring(to: min(location, (textView.string as NSString).length))
        var count = 1
        for unit in text.utf16 where unit == 0x0A { count += 1 }
        return count
    }

    /// The foreground color of the character at this place (in UTF-16
    /// units) of the text, as the text storage has it. `nil` outside the
    /// text. A test reads the colors with it.
    public func textColor(at offset: Int) -> NSColor? {
        guard let storage = textView.textStorage, offset >= 0, offset < storage.length else { return nil }
        return storage.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor
    }

    /// Puts the cursor at the start of a line (from 1; a number outside
    /// the text counts as the nearest line) and scrolls so that the line
    /// is in the middle of the view. With `flash`, `Theme.Code.flash` is
    /// behind the line and fades out in 1.2 seconds (the peek calls it for
    /// a line of a diff).
    public func show(line: Int, flash: Bool) {
        let number = min(max(line, 1), lineCount)
        let range = characterRange(ofLine: number)
        textView.setSelectedRange(NSRange(location: range.location, length: 0))
        updateActiveLine()
        scrollLineToCenter(number)
        if flash {
            setFlash(number)
        } else {
            clearFlash()
        }
    }

    /// A key that goes to the text view. The text view calls it first in
    /// `keyDown(with:)` and in `performKeyEquivalent(with:)`, and passes
    /// the event on to `super` only when the answer is false. A test calls
    /// it with an event that it made. With exactly the Command key held
    /// (and Shift only where it is named), by `charactersIgnoringModifiers`
    /// in lower case:
    /// - "f": `openFind()`. True.
    /// - "l": `openGoToLine()`. True.
    /// - "g": the next match; with Shift the one before. True.
    /// - "s": in a view that can be edited, sends `.save`. True in both cases.
    ///
    /// Escape (the key code 53) with a bar open: closes it. True. Every
    /// other key, and Escape with no bar: false.
    public func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command), flags.subtracting([.command, .shift]).isEmpty {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "f":
                openFind()
                return true
            case "l":
                openGoToLine()
                return true
            case "g":
                moveMatch(next: !flags.contains(.shift))
                return true
            case "s":
                if isEditable { onAction?(.save) }
                return true
            default:
                break
            }
        }
        if event.keyCode == 53 {
            if !findBar.isHidden {
                closeFind()
                return true
            }
            if !lineBar.isHidden {
                closeGoToLine()
                return true
            }
        }
        return false
    }

    /// Shows the bar of "find", with the keyboard in its field and the
    /// text of the field selected. A selection of the code on one line
    /// becomes the text of the field.
    public func openFind() {
        lineBar.isHidden = true
        findBar.isHidden = false
        updateBarInset()
        let selected = textView.selectedRange()
        if selected.length > 0 {
            let piece = (textView.string as NSString).substring(with: selected)
            if !piece.contains("\n") {
                findField.stringValue = piece
            }
        }
        search()
        needsLayout = true
        if window != nil {
            window?.makeFirstResponder(findField)
            findField.currentEditor()?.selectAll(nil)
        }
    }

    /// Hides the bar of "find" (see the type).
    public func closeFind() {
        guard !findBar.isHidden else { return }
        findBar.isHidden = true
        updateBarInset()
        clearMatchBackgrounds()
        matches = []
        current = nil
        giveKeyboardBack()
    }

    /// The matches of the bar of "find", in the order of the text. Empty
    /// while the bar is hidden.
    public var findMatches: [NSRange] { findBar.isHidden ? [] : matches }

    /// The place of the current match in `findMatches`. `nil`: none.
    public var currentMatch: Int? { findBar.isHidden ? nil : current }

    /// Shows the bar of "go to line", with the keyboard in its field.
    public func openGoToLine() {
        findBar.isHidden = true
        lineBar.isHidden = false
        updateBarInset()
        needsLayout = true
        if window != nil {
            window?.makeFirstResponder(lineField)
            lineField.currentEditor()?.selectAll(nil)
        }
    }

    /// Goes to the line that `input` names: a whole number in decimal
    /// digits, with white space around it allowed. A number below 1 goes
    /// to line 1, one above `lineCount` to the last line, as
    /// `show(line:flash:)` with no flash. Any other text: false, and
    /// nothing moves.
    public func goToLine(_ input: String) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        for scalar in trimmed.unicodeScalars where !(scalar.value >= 0x30 && scalar.value <= 0x39) {
            return false
        }
        guard let number = Int(trimmed) else { return false }
        show(line: number, flash: false)
        return true
    }

    // MARK: - Build

    private func build() {
        scrollView.identifier = NSUserInterfaceItemIdentifier("code.scroll")
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.scrollerStyle = .overlay
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.documentView = textView

        textView.identifier = NSUserInterfaceItemIdentifier(CodeViewID.text)
        textView.code = self

        gutter.identifier = NSUserInterfaceItemIdentifier(CodeViewID.gutter)
        gutter.code = self

        findCount.identifier = NSUserInterfaceItemIdentifier(CodeViewID.findCount)
        findCount.font = Theme.Font.ui(Theme.Code.barMetaSize)
        findCount.textColor = Theme.Color.mute
        findCount.lineBreakMode = .byClipping

        findBar.identifier = NSUserInterfaceItemIdentifier(CodeViewID.findBar)
        findBar.addParts([findField, findCount, findPrevious, findNext, findClose])
        findBar.isHidden = true
        lineBar.identifier = NSUserInterfaceItemIdentifier(CodeViewID.lineBar)
        lineBar.addParts([lineField])
        lineBar.isHidden = true

        addSubview(scrollView)
        addSubview(gutter)
        addSubview(findBar)
        addSubview(lineBar)

        findField.delegate = self
        findField.target = self
        findField.action = #selector(findFieldAction)
        lineField.delegate = self
        lineField.target = self
        lineField.action = #selector(lineFieldAction)

        findPrevious.target = self
        findPrevious.action = #selector(findPreviousAction)
        findNext.target = self
        findNext.action = #selector(findNextAction)
        findClose.target = self
        findClose.action = #selector(findCloseAction)

        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollBoundsChanged), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        NotificationCenter.default.addObserver(
            self, selector: #selector(selectionChanged), name: NSTextView.didChangeSelectionNotification, object: textView)
        NotificationCenter.default.addObserver(
            self, selector: #selector(findFieldNotified), name: NSControl.textDidChangeNotification, object: findField)
    }

    // MARK: - Layout

    public override func layout() {
        super.layout()
        gutter.frame = NSRect(x: 0, y: 0, width: metrics.gutterWidth, height: bounds.height)
        scrollView.frame = NSRect(
            x: metrics.gutterWidth, y: 0, width: max(0, bounds.width - metrics.gutterWidth), height: bounds.height)
        let barY = bounds.height - Theme.Code.barInset - Theme.Code.barHeight
        for bar in [findBar, lineBar] {
            bar.frame = NSRect(
                x: max(0, bounds.width - Theme.Code.barInset - Theme.Code.barWidth), y: barY, width: Theme.Code.barWidth,
                height: Theme.Code.barHeight)
            bar.needsLayout = true
        }
        updateDocumentSize()
        updateActiveLine()
    }

    private func updateDocumentSize() {
        guard let container = textView.textContainer, let manager = textView.layoutManager else { return }
        let clip = scrollView.contentSize
        let content = contentSize()
        let documentHeight = content.height + metrics.paddingTop + Theme.Code.paddingBottom
        container.containerSize = NSSize(width: max(1, content.width + Theme.Code.paddingRight + 1), height: max(1, documentHeight))
        // Lay out only what is on the screen, as drawing would: a file of
        // the largest size must open fast, and its whole text is never laid
        // out to count lines or to size the document.
        let end = visibleEndOffset(clipHeight: clip.height)
        if end > 0 { manager.ensureLayout(forCharacterRange: NSRange(location: 0, length: end)) }
        let width = max(clip.width, content.width + Theme.Code.paddingRight + 1)
        let height = max(clip.height, documentHeight)
        let frame = NSRect(x: 0, y: 0, width: ceil(width), height: ceil(height))
        if textView.frame != frame { textView.frame = frame }
    }

    /// The character offset just after the last line that the screen shows.
    private func visibleEndOffset(clipHeight: CGFloat) -> Int {
        let offset = scrollView.contentView.bounds.origin.y
        let total = lineCount
        let first = max(1, Int(floor((offset - metrics.paddingTop) / metrics.lineHeight)) + 1)
        let last = min(total, first + Int(ceil(clipHeight / metrics.lineHeight)) + 1)
        let range = characterRange(ofLine: last)
        return min((textView.string as NSString).length, range.location + range.length + 1)
    }

    /// The size of the text, with no layout of the whole text: the longest
    /// line's width and one `lineHeight` for each line. The font is
    /// monospaced, so a line's width is its columns: a tab is
    /// `Theme.Code.tabColumns` columns.
    private func contentSize() -> NSSize {
        let font = metrics.font
        let column = ("0" as NSString).size(withAttributes: [.font: font]).width
        let lines = textView.string.split(separator: "\n", omittingEmptySubsequences: false)
        var columns = 0
        for line in lines {
            var count = 0
            for character in line { count += character == "\t" ? Theme.Code.tabColumns : 1 }
            if count > columns { columns = count }
        }
        return NSSize(width: CGFloat(columns) * column, height: CGFloat(max(1, lines.count)) * metrics.lineHeight)
    }

    // MARK: - The colors

    /// Colors the whole text again. It changes attributes only, never the
    /// characters, so it is no undo step and sends no action.
    private func recolor() {
        guard !isColoring, let storage = textView.textStorage else { return }
        isColoring = true
        let base = baseAttributes()
        let full = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        if full.length > 0 { storage.setAttributes(base, range: full) }
        for span in SyntaxRules.spans(storage.string, language: storedLanguage) {
            let range = NSRange(location: span.start, length: span.length)
            guard range.location >= 0, range.location + range.length <= storage.length else { continue }
            storage.addAttribute(.foregroundColor, value: CodeView.color(of: span.color), range: range)
        }
        storage.endEditing()
        textView.typingAttributes = base
        isColoring = false
        gutter.needsDisplay = true
        if !findBar.isHidden { search() }
    }

    private func baseAttributes() -> [NSAttributedString.Key: Any] {
        let font = metrics.font
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = metrics.lineHeight
        style.maximumLineHeight = metrics.lineHeight
        let column = (" " as NSString).size(withAttributes: [.font: font]).width
        style.defaultTabInterval = column * CGFloat(Theme.Code.tabColumns)
        style.tabStops = [NSTextTab(textAlignment: .left, location: column * CGFloat(Theme.Code.tabColumns))]
        return [
            .font: font,
            .foregroundColor: Theme.Code.fg,
            .paragraphStyle: style,
            .baselineOffset: (metrics.lineHeight - (font.ascender - font.descender)) / 2,
        ]
    }

    // MARK: - The text changes

    fileprivate func textViewDidChange() {
        guard !isApplyingText else { return }
        recolor()
        updateActiveLine()
        needsLayout = true
        onAction?(.textChanged)
    }

    // MARK: - The cursor

    private func updateActiveLine() {
        textView.activeLine = cursorLine
        textView.showsActiveLine = textView.selectedRange().length == 0
        textView.needsDisplay = true
        gutter.needsDisplay = true
    }

    private func scrollLineToCenter(_ number: Int) {
        let clip = scrollView.contentView
        let lineTop = metrics.paddingTop + CGFloat(number - 1) * metrics.lineHeight
        let viewHeight = clip.bounds.height
        var target = lineTop - (viewHeight - metrics.lineHeight) / 2
        let maxY = max(0, textView.frame.height - viewHeight)
        target = min(max(0, target), maxY)
        clip.scroll(to: NSPoint(x: 0, y: target))
        scrollView.reflectScrolledClipView(clip)
    }

    private func characterRange(ofLine number: Int) -> NSRange {
        let ns = textView.string as NSString
        var start = 0
        var line = 1
        while line < number {
            let found = ns.range(of: "\n", options: [], range: NSRange(location: start, length: ns.length - start))
            if found.location == NSNotFound { return NSRange(location: ns.length, length: 0) }
            start = found.location + found.length
            line += 1
        }
        let found = ns.range(of: "\n", options: [], range: NSRange(location: start, length: ns.length - start))
        let end = found.location == NSNotFound ? ns.length : found.location
        return NSRange(location: start, length: end - start)
    }

    // MARK: - The flash

    private func setFlash(_ number: Int) {
        clearFlash()
        flashWork?.cancel()
        guard let manager = textView.layoutManager else { return }
        let range = characterRange(ofLine: number)
        if range.length > 0 {
            manager.addTemporaryAttribute(.backgroundColor, value: flashColor, forCharacterRange: range)
        }
        textView.flashLine = number
        textView.needsDisplay = true
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.clearFlash() }
        }
        flashWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    private func clearFlash() {
        flashWork?.cancel()
        flashWork = nil
        if let manager = textView.layoutManager, let line = textView.flashLine {
            let range = characterRange(ofLine: line)
            if range.length > 0 {
                manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
            }
        }
        textView.flashLine = nil
        textView.needsDisplay = true
    }

    // MARK: - Find

    /// The height that the find bar takes at the top of the code while it is
    /// open: the bar and its margin from the top. Zero when it is hidden.
    /// The scroll view and the gutter move down by it, so the bar never
    /// covers the first line, and the current match is scrolled below it.
    private var findBarInset: CGFloat {
        findBar.isHidden ? 0 : Theme.Code.barHeight + Theme.Code.barInset
    }

    private func updateBarInset() {
        let top = findBarInset
        if scrollView.contentInsets.top != top {
            scrollView.contentInsets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: 0)
        }
        // While find is open the selection is the current match.
        textView.selectedTextAttributes = [.backgroundColor: findBar.isHidden ? selectionColor : Theme.Code.findCurrent]
        gutter.needsDisplay = true
    }

    private func search() {
        guard !findBar.isHidden else {
            matches = []
            current = nil
            updateCount()
            return
        }
        let needle = findField.stringValue
        clearMatchBackgrounds()
        guard !needle.isEmpty else {
            matches = []
            current = nil
            updateCount()
            return
        }
        let ns = textView.string as NSString
        var found: [NSRange] = []
        var start = 0
        while start < ns.length {
            let range = ns.range(of: needle, options: [.caseInsensitive], range: NSRange(location: start, length: ns.length - start))
            if range.location == NSNotFound { break }
            found.append(range)
            start = range.location + max(1, range.length)
        }
        matches = found
        if found.isEmpty {
            current = nil
        } else {
            let cursor = textView.selectedRange().location
            current = found.firstIndex(where: { $0.location >= cursor }) ?? 0
        }
        for range in found {
            textView.layoutManager?.addTemporaryAttribute(.backgroundColor, value: Theme.Code.findMatch, forCharacterRange: range)
        }
        updateCount()
        selectCurrentMatch(scroll: true)
    }

    private func clearMatchBackgrounds() {
        guard let manager = textView.layoutManager, let storage = textView.textStorage else { return }
        manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
    }

    private func updateCount() {
        if findField.stringValue.isEmpty {
            findCount.stringValue = ""
        } else if matches.isEmpty {
            findCount.stringValue = "No results"
        } else {
            findCount.stringValue = "\( (current ?? 0) + 1) of \(matches.count)"
        }
        findBar.needsLayout = true
    }

    private func selectCurrentMatch(scroll: Bool) {
        guard let current, current < matches.count else { return }
        let range = matches[current]
        textView.setSelectedRange(range)
        if scroll { textView.scrollRangeToVisible(range) }
        updateActiveLine()
    }

    private func moveMatch(next: Bool) {
        guard !matches.isEmpty, let current else { return }
        let count = matches.count
        self.current = next ? (current + 1) % count : (current - 1 + count) % count
        updateCount()
        selectCurrentMatch(scroll: true)
    }

    private func closeGoToLine() {
        guard !lineBar.isHidden else { return }
        lineBar.isHidden = true
        giveKeyboardBack()
    }

    private func giveKeyboardBack() {
        if window != nil { window?.makeFirstResponder(textView) }
    }

    // MARK: - The actions of the field and the buttons

    @objc private func findFieldAction() {
        search()
    }

    @objc private func lineFieldAction() {
        if goToLine(lineField.stringValue) { closeGoToLine() }
    }

    @objc private func findFieldNotified(_ note: Notification) {
        if (note.object as? NSTextField) === findField { search() }
    }

    @objc private func findPreviousAction() {
        moveMatch(next: false)
    }

    @objc private func findNextAction() {
        moveMatch(next: true)
    }

    @objc private func findCloseAction() {
        closeFind()
    }

    @objc private func scrollBoundsChanged(_ note: Notification) {
        gutter.needsDisplay = true
    }

    @objc private func selectionChanged(_ note: Notification) {
        updateActiveLine()
    }

    // MARK: - The gutter

    fileprivate var visibleLines: ClosedRange<Int> {
        let offset = scrollView.contentView.bounds.origin.y
        let clipHeight = scrollView.contentView.bounds.height
        let total = lineCount
        let first = max(1, Int(floor((offset - metrics.paddingTop) / metrics.lineHeight)) + 1)
        let last = min(total, Int(ceil((offset + clipHeight - metrics.paddingTop) / metrics.lineHeight)) + 1)
        return first...max(first, last)
    }

    /// The top of the line `number` in the gutter. The scroll offset already
    /// holds the find bar's inset (it is minus the inset at the top), so the
    /// inset is not added again.
    func gutterLineTop(_ number: Int) -> CGFloat {
        let offset = scrollView.contentView.bounds.origin.y
        return metrics.paddingTop + CGFloat(number - 1) * metrics.lineHeight - offset
    }
}

// MARK: - The text view

/// The `NSTextView` of the code: it gives the keys to `CodeView` first, it
/// pastes plain text only, and it draws the line of the cursor and the
/// flash of a jump.
private final class CodeTextView: NSTextView {
    weak var code: CodeView?
    var activeLine = 1
    var showsActiveLine = true
    var flashLine: Int?
    /// The height of one line of the code (card A916: of the view's look).
    var lineHeight = Theme.Code.lineHeight

    static func make(_ metrics: CodeMetrics, selection: NSColor) -> CodeTextView {
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        manager.addTextContainer(container)

        let view = CodeTextView(frame: .zero, textContainer: container)
        view.isRichText = false
        view.isEditable = true
        view.isSelectable = true
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = true
        view.autoresizingMask = []
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.allowsUndo = true
        view.usesFindBar = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.textContainerInset = NSSize(width: 0, height: metrics.paddingTop)
        view.insertionPointColor = Theme.Color.text
        view.selectedTextAttributes = [.backgroundColor: selection]
        view.font = metrics.font
        view.textColor = Theme.Code.fg
        view.lineHeight = metrics.lineHeight
        return view
    }

    override func keyDown(with event: NSEvent) {
        if code?.handleKey(event) == true { return }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if code?.handleKey(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func didChangeText() {
        super.didChangeText()
        code?.textViewDidChange()
    }

    override func paste(_ sender: Any?) {
        guard let string = NSPasteboard.general.string(forType: .string) else { return }
        insertText(string, replacementRange: selectedRange())
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        let inset = textContainerInset.height
        let width = bounds.width
        if showsActiveLine {
            let y = inset + CGFloat(activeLine - 1) * lineHeight
            (code?.activeLineColor ?? Theme.Code.activeLine).setFill()
            NSRect(x: 0, y: y, width: width, height: lineHeight).fill()
        }
        if let flashLine {
            let y = inset + CGFloat(flashLine - 1) * lineHeight
            (code?.flashColor ?? Theme.Code.flash).setFill()
            NSRect(x: 0, y: y, width: width, height: lineHeight).fill()
        }
    }
}

// MARK: - The gutter

/// The column of the line numbers, at the left of the scroll view, on the
/// black of the code. It does not scroll sideways: a scrolled view would
/// move with the text.
private final class GutterView: NSView {
    weak var code: CodeView?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let code else { return }
        let metrics = code.metrics
        let font = metrics.font
        let active = code.cursorLine
        let lines = code.visibleLines
        let gutterColor = code.gutterColor
        let activeColor = code.gutterActiveColor
        for number in lines {
            let top = code.gutterLineTop(number)
            let text = "\(number)" as NSString
            let color = number == active ? activeColor : gutterColor
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let size = text.size(withAttributes: attributes)
            let x = metrics.gutterWidth - metrics.gutterPaddingRight - size.width
            let y = top + (metrics.lineHeight - size.height) / 2
            text.draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
        }
    }
}

// MARK: - The bars

/// The bar of "find" and of "go to line": `raised`, corners of `barRadius`,
/// a border of 1 in `lineStrong`. Its parts lie from the left, `barGap`
/// apart, with `barPaddingX` at the sides.
private final class CodeBarView: NSView {
    private var parts: [NSView] = []

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.raised.cgColor
        layer?.cornerRadius = Theme.Code.barRadius
        layer?.borderWidth = 1
        layer?.borderColor = Theme.Color.lineStrong.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("CodeBarView is made in code")
    }

    /// Card A916. The colors of a new theme.
    func applyColors() {
        layer?.backgroundColor = Theme.Color.raised.cgColor
        layer?.borderColor = Theme.Color.lineStrong.cgColor
    }

    func addParts(_ views: [NSView]) {
        parts = views
        for view in views { addSubview(view) }
    }

    static func makeField(placeholder: String, id: String) -> NSTextField {
        let field = NSTextField()
        field.identifier = NSUserInterfaceItemIdentifier(id)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Theme.Font.ui(Theme.Code.barTextSize)
        field.textColor = Theme.Color.text
        field.placeholderString = placeholder
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        return field
    }

    static func makeIconButton(_ symbol: String, id: String) -> NSButton {
        let button = NSButton()
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.isBordered = false
        button.bezelStyle = .inline
        button.imagePosition = .imageOnly
        button.contentTintColor = Theme.Color.soft
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Theme.Code.barMetaSize, weight: .regular))
        return button
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        let paddingX = Theme.Code.barPaddingX
        let gap = Theme.Code.barGap
        let buttons = parts.compactMap { $0 as? NSButton }
        let fields = parts.compactMap { ($0 as? NSTextField).flatMap { $0.isEditable ? $0 : nil } }
        let labels = parts.compactMap { ($0 as? NSTextField).flatMap { $0.isEditable ? nil : $0 } }
        let buttonWidth: CGFloat = 18
        let metaWidth = labels.map { ceil($0.fittingSize.width) }.reduce(0, +)
        let fixed = CGFloat(max(0, parts.count - 1)) * gap + metaWidth + buttonWidth * CGFloat(buttons.count)
        var x = paddingX
        let fieldWidth = max(40, bounds.width - 2 * paddingX - fixed)
        for field in fields {
            let fieldHeight = min(height - 8, ceil(field.fittingSize.height))
            field.frame = NSRect(x: x, y: (height - fieldHeight) / 2, width: fieldWidth, height: fieldHeight)
            x += fieldWidth + gap
        }
        for label in labels {
            let width = ceil(label.fittingSize.width)
            let labelHeight = min(height - 8, ceil(label.fittingSize.height))
            label.frame = NSRect(x: x, y: (height - labelHeight) / 2, width: width, height: labelHeight)
            x += width + gap
        }
        for button in buttons {
            button.frame = NSRect(x: x, y: (height - buttonWidth) / 2, width: buttonWidth, height: buttonWidth)
            x += buttonWidth + gap
        }
    }
}

// MARK: - The fields

extension CodeView: NSTextFieldDelegate {
    public func controlTextDidChange(_ notification: Notification) {
        if (notification.object as? NSTextField) === findField { search() }
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if control === findField {
            if selector == #selector(NSResponder.insertNewline(_:)) {
                moveMatch(next: true)
                return true
            }
            if selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
                moveMatch(next: false)
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                closeFind()
                return true
            }
        }
        if control === lineField {
            if selector == #selector(NSResponder.insertNewline(_:)) {
                if goToLine(lineField.stringValue) { closeGoToLine() }
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                closeGoToLine()
                return true
            }
        }
        return false
    }
}

/// Card A916. The lengths of a code view: design 15's (`Theme.Code`), or
/// the web's (`Theme.Code.Web`) for a view made in the dock.
struct CodeMetrics: Sendable {
    var size: CGFloat
    var lineHeight: CGFloat
    var gutterWidth: CGFloat
    var gutterPaddingRight: CGFloat
    var paddingTop: CGFloat

    static let design15 = CodeMetrics(
        size: Theme.Code.size, lineHeight: Theme.Code.lineHeight, gutterWidth: Theme.Code.gutterWidth,
        gutterPaddingRight: Theme.Code.gutterPaddingRight, paddingTop: Theme.Code.paddingTop)
    static let web = CodeMetrics(
        size: Theme.Code.Web.size, lineHeight: Theme.Code.Web.lineHeight, gutterWidth: Theme.Code.Web.gutterWidth,
        gutterPaddingRight: Theme.Code.Web.gutterPaddingRight, paddingTop: Theme.Code.Web.paddingTop)

    /// The face of the code: the system's monospaced one.
    var font: NSFont { Theme.Font.mono(size) }
}
